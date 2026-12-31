local guide = require 'parser.guide'
local M = {}

---@alias VM.EditLine { start: integer, finish: integer, comment?: boolean }
---@alias VM.DiagnosticEdit { first: integer, suffix: integer, before?: VM.EditLine, after?: VM.EditLine }

-- 限制每次键入的额外工作。长行、批量修改和不完整的行照常传播失效。
local maxLine = 1024

---@param text string
---@param first integer
---@param last integer
---@return VM.EditLine|false|nil # 空区间、可验证的整行和其他内容分别处理
local function line(text, first, last)
    if first == last then return nil end
    if last < first or last - first > maxLine then return false end
    -- 文件中间的空行能改变注解分组，不能和注释正文一起忽略。
    if last < #text and text:find('\n', first + 1, true) ~= last then return false end
    local part = text:sub(first + 1, last)
    local start = part:find('%S')
    if not start then return false end
    local finish = part:match('^.*()%S')
    if not finish then return false end
    local body = part:sub(start, finish)
    if body:find('[\r\n]') then return false end
    local comment = body:find('^%-%-[ \t]') ~= nil
    if not comment and not body:find('^local[ \t]') then return false end
    return { start = first + start - 1, finish = first + finish, comment = comment }
end

--- 只记录编辑行的新旧字节范围，不保留第二份源码。实际复用由解析和绑定结果决定。
---@param old string
---@param text string
---@param first? integer
---@param inserted string
---@return VM.DiagnosticEdit?
function M.describe(old, text, first, inserted)
    local suffix
    if first then
        suffix = #text - first - #inserted
        if suffix < 0 or first < 0 or first + suffix > #old or #inserted > maxLine then return nil end
    else
        -- 全文同步只认完整的前缀或后缀。
        local short, long = old, text
        if #old > #text then short, long = text, old end
        if #long - #short > maxLine then return nil end
        if long:sub(1, #short) == short then
            first, suffix = #short, 0
        elseif long:sub(#long - #short + 1) == short then
            first, suffix = 0, #short
        else
            return nil
        end
    end
    local cursor = first
    local limit = math.max(0, cursor - maxLine)
    while cursor > limit and old:byte(cursor) ~= 10 do cursor = cursor - 1 end
    if cursor > 0 and old:byte(cursor) ~= 10 then return nil end
    if suffix > 0 and (cursor ~= #old - suffix and old:byte(#old - suffix) ~= 10
                   or cursor ~= #text - suffix and text:byte(#text - suffix) ~= 10) then
        local last = text:find('\n', #text - suffix + 1, true) or #text
        suffix = #text - last
    end
    local before = line(old, cursor, #old - suffix)
    local after = line(text, cursor, #text - suffix)
    if before == false or after == false or not before and not after then return nil end
    if before?.comment or after?.comment then
        if suffix > 0 and not (before?.comment and after?.comment) then return nil end
    end
    return { first = cursor, suffix = suffix, before = before, after = after }
end

--- 中间版本的两侧未变字节数一致，才能用首尾两次的范围校验同一行。
---@param previous? VM.DiagnosticEdit
---@param nextEdit? VM.DiagnosticEdit
---@return VM.DiagnosticEdit?
function M.compose(previous, nextEdit)
    if not previous or not nextEdit
    or previous.first ~= nextEdit.first or previous.suffix ~= nextEdit.suffix then return nil end
    return { first = previous.first, suffix = previous.suffix, before = previous.before, after = nextEdit.after }
end

local literal = { integer = true, float = true, string = true, boolean = true, ['nil'] = true }

---@param ast LuaParser.Ast
---@param item VM.EditLine
---@return integer?
local function findLocal(ast, item)
    local node = ast.first[ast.root]
    local previous
    while node do
        local start, finish = guide.getRange(ast, node)
        if start <= item.start and finish >= item.finish then
            if ast.kind[node] == 'local' and start == item.start and finish == item.finish then
                if ast.annotationGroups[previous] then return nil end
                return node
            end
            previous, node = nil, ast.first[node]
        else
            previous, node = node, ast.next[node]
        end
    end
    return nil
end

--- 返回本行可忽略的节点数。不能省略绑定检查，新增局部名可能遮蔽后文或改变闭包捕获。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param item? VM.EditLine
---@return integer?
local function count(vm, uri, ast, item)
    if #ast.errors > 0 or ast.customOffsets or vm.trustedCustomSnapshots[ast] then return nil end
    if not item then return 0 end
    if item.comment then
        for _, id in ipairs(ast.comments) do
            local start, finish = guide.getRange(ast, id)
            if start == item.start and finish >= item.finish and ast.data[id] == 'line' then
                for _, source in pairs(ast.annotationComments) do
                    if source == id then return nil end
                end
                return 1
            end
        end
        return nil
    end
    local statement = findLocal(ast, item)
    if not statement then return nil end
    local binding = ast.first[statement]
    if ast.first[binding] or ast.data[binding] == '_ENV' then return nil end
    local value = ast.next[binding]
    if not value or ast.next[value] then return nil end
    local nodes = 3
    while ast.kind[value] == 'field' or ast.kind[value] == 'safe-field' do
        value = ast.first[value]
        local field = ast.next[value]
        if ast.kind[field] ~= 'field-name' or ast.next[field] then return nil end
        nodes = nodes + 2
    end
    if ast.kind[value] ~= 'read' and not literal[ast.kind[value]] then return nil end
    -- 发布期间旧树已经不是当前文档版本，但仍是 VM 中的绑定来源。
    local graph = vm.files[uri] == ast and vm:getBindings(uri) or vm:getSyntaxBindings(uri, ast)
    local owner = graph?.localOwners[binding]
    if not graph or not owner or graph.fieldScopeHasJumps[owner] or graph.castTargets[binding]
    or graph.declaredTypes[binding] or graph.classTypes[binding] or next(graph.implicitEnvironmentWrites)
    or ast.kind[value] == 'read' and not ls.vm.sharedGlobalName(graph, ast, value) then return nil end
    for _, target in pairs(graph.definitions) do
        if target == binding then return nil end
    end
    return nodes
end

--- 只复用其他文件的诊断。当前文件和任何依赖旧节点号的求值结果照常更新。
---@param vm VM
---@param uri Uri
---@param old LuaParser.Ast
---@param ast LuaParser.Ast
---@param edit VM.DiagnosticEdit
---@return boolean
function M.isolated(vm, uri, old, ast, edit)
    if old.environment or ast.environment then return false end
    if old.version ~= ast.version or old.optionalChainFalsy ~= ast.optionalChainFalsy then return false end
    local before = count(vm, uri, old, edit.before)
    if not before then return false end
    local after = count(vm, uri, ast, edit.after)
    return after ~= nil and #old.kind - before == #ast.kind - after
end

--- 只接受直接写入本文件顶层新建表的固定字段，表的对外影响由类、全局名和模块依赖传播。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param targets integer[]
---@return boolean
function M.localFields(vm, uri, ast, targets)
    if ast.environment or #ast.errors > 0 or ast.customOffsets or vm.trustedCustomSnapshots[ast] then return false end
    local graph = vm.files[uri] == ast and vm:getBindings(uri) or vm:getSyntaxBindings(uri, ast)
    if not graph or next(graph.implicitEnvironmentWrites) then return false end
    for _, target in ipairs(targets) do
        local receiver = ast.first[target]
        if ast.kind[receiver] ~= 'read' or graph.implicitMethodReads[receiver]
        or graph.globalFieldWritesByNode[target] then return false end
        local owner = graph.definitions[receiver]
        if not owner or graph.localOwners[owner] ~= ast.root or graph.reassignedLocals[owner]
        or graph.capturedWrites[owner] or graph.declaredTypes[owner] or graph.castTargets[owner]
        or ast.kind[graph.declaredInitializers[owner]] ~= 'table' then return false end
    end
    return true
end

return M
