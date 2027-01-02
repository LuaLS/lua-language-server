local guide = require 'parser.guide'
local M = {}

local target = '%[([^%]\r\n]*)%]%(lua://()([%w_\128-\255%.:]*)()'

---@param param Feature.Definition.Param|Feature.Completion.Param
---@return integer? node
---@return string? name
---@return integer? start
---@return integer? finish
local function atCursor(param)
    local ast = param.snapshot
    for _, node in ipairs(param.sources) do
        if ast.kind[node] ~= 'comment' then goto continue end
        local start, finish = guide.getRange(ast, node)
        local line = param.document.text:sub(start + 1, finish)
        if line:sub(1, 3) ~= '---' then return nil end
        for _, first, name, after in line:gmatch(target) do
            local from, to = start + first - 1, start + after - 1
            if from <= param.offset and param.offset <= to and type(name) == 'string' then
                return node, name, from, to
            end
        end
        ::continue::
    end
end

---@async
---@param vm VM
---@param uri Uri
---@param name string
---@param binding? integer
---@return string?
local function className(vm, uri, name, binding)
    if binding then
        local class = vm:getBindings(uri)?.classTypes[binding]
        if class then return vm.files[uri]?.data[class] end
        local value, complete = vm:evaluateDeclaration(uri, binding)
        if complete then return ls.vm.asType(value)?.type end
        return nil
    end
    return name
end

---@param vm VM
---@param uri Uri
---@param offset integer
---@param owner string
---@param locals table<string, integer>
---@param visit fun(field: string, source: Uri, id: integer)
local function visitMembers(vm, uri, offset, owner, locals, visit)
    local parts = {}
    for part in owner:gmatch('[^%.]+') do parts[#parts+1] = part end
    local root = parts[1]
    if not root then return end
    local function member(path, source, id)
        if #path ~= #parts then return end
        for index = 2, #parts do
            if path[index - 1] ~= parts[index] then return end
        end
        local field = path[#parts]
        if type(field) == 'string' then visit(field, source, id) end
    end
    local binding = locals[root]
    if binding then
        local ast, graph = vm.files[uri], vm:getBindings(uri)
        if not graph or not ast then return end
        for _, write in ipairs(graph.fieldWrites or {}) do
            if write.finish <= offset and write.scope == graph.localOwners[binding] then
                local receiver, path = ls.vm.fieldPathRoot(ast, write.target)
                if receiver and path and graph.definitions[receiver] == binding then
                    member(path, uri, write.target)
                end
            end
        end
        return
    end
    if locals._ENV then return end
    for _, key in ipairs { 'global-member:' .. root, 'global:' .. root } do
        for source, nodes in pairs(vm:getDeclarations(key) or {}) do
            local graph = vm:getBindings(source)
            for _, id in ipairs(nodes) do
                local write = graph?.globalFieldWritesByNode?[id]
                if write and write.name == root and (source ~= uri or write.finish <= offset) then
                    member(write.path, source, id)
                end
            end
        end
    end
end

---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param name string
---@return VM.Declarations?
local function resolve(vm, uri, node, name)
    local snapshot = vm.files[uri]
    if not snapshot then return nil end
    local offset = guide.getRange(snapshot, node)
    local locals = vm:getVisibleLocals(uri, offset)
    local binding = locals[name]
    if binding then
        return { [uri] = { binding } }
    end
    local declarations = vm:getTypeDeclarations(uri, name)
    if #declarations > 0 then
        local results = {}
        for _, declaration in ipairs(declarations) do
            local source, id = declaration.uri, declaration.node
            local ast = vm.files[source]
            if not ast then return nil end
            if ast.kind[id] == 'cat-alias' then
                id = ast.first[id]
                if ast.kind[id] == 'cat-attributes' then id = ast.next[id] end
            end
            if id then
                results[source] = results[source] or {}
                results[source][#results[source]+1] = id
            end
        end
        return results
    end
    local owner, field = name:match('^(.+)[%.:]([%w_\128-\255]+)$')
    if owner then
        local class = className(vm, uri, owner, locals[owner])
        local fields = class and vm:getClassFieldDefinitions(uri, class, field)
        if fields then return fields end
        local results = {}
        visitMembers(vm, uri, offset, owner, locals, function (key, source, id)
            if key ~= field then return end
            results[source] = results[source] or {}
            results[source][#results[source]+1] = id
        end)
        return results
    end
    if locals._ENV then return nil end
    local globals = vm:getSharedEnvironmentWrites(uri, node, name)
    if not globals then return nil end
    local results = {}
    for source, id in pairs(globals) do results[source] = { id } end
    return results
end

---@param ast LuaParser.Ast
---@param id integer
---@return integer start
---@return integer finish
local function range(ast, id)
    local kind = ast.kind[id]
    if kind == 'field' or kind == 'method' then
        id = ast.next[ast.first[id]]
    end
    local start, finish = guide.getRange(ast, id)
    if kind == 'class' or kind == 'table-name' then
        finish = start + #ast.data[id]
    end
    return start, finish
end

--- 从文档注释中的链接目标跳转到可见定义。
---@async
---@param param Feature.Definition.Param
---@param action Feature.ProviderActions<Location>
function M.definition(param, action)
    local node, name, start, finish = atCursor(param)
    if not node or not name or name == '' or not start or not finish then return end
    for uri, nodes in pairs(resolve(param.vm, param.uri, node, name) or {}) do
        local ast = param.vm.files[uri]
        if not ast then return end
        for _, id in ipairs(nodes) do
            action.push {
                uri = uri,
                range = { range(ast, id) },
                originUri = param.uri,
                originRange = { start, finish },
            }
        end
    end
end

--- 仅替换链接的符号名，保留显示文本和括号。
---@async
---@param param Feature.Completion.Param
---@param action Feature.ProviderActions<CompletionItem>
function M.completion(param, action)
    if not param.inComment or not param.inLuaDoc then return end
    local node, name, start, finish = atCursor(param)
    if not node or not name or not start or not finish then return end
    local prefix = name:sub(1, param.offset - start)
    local vm, uri = param.vm, param.uri
    local locals = vm:getVisibleLocals(uri, start)
    local seen = {}
    local kind = ls.spec.CompletionItemKind
    local function push(label, itemKind)
        if seen[label] or label:sub(1, #prefix) ~= prefix then return end
        seen[label] = true
        action.push {
            label = label,
            kind = itemKind,
            textEdit = { start = start, finish = finish, newText = label },
        }
    end
    for symbol in pairs(locals) do push(symbol, kind.Variable) end
    for symbol in pairs(vm:getTypeCompletionNames(uri)) do
        if not ls.vm.isBasicType(symbol) then push(symbol, kind.Class) end
    end
    local owner, separator = prefix:match('^(.+)([%.:])[^%.:]*$')
    if not owner or not separator then
        if not locals._ENV then
            for symbol in pairs(vm:getGlobalCompletionNames()) do
                if symbol:sub(1, #prefix) == prefix and vm:getSharedEnvironmentWrites(uri, node, symbol) then
                    push(symbol, kind.Variable)
                end
            end
        end
        return
    end
    local class = className(vm, uri, owner, locals[owner])
    if class then
        local value, complete = ls.vm.evaluateNamedType(vm, uri, class)
        if complete then
            for field in pairs(ls.vm.getTypeFieldCompletionNames(vm, value, uri)) do
                push(owner .. separator .. field, kind.Field)
            end
        end
    end
    visitMembers(vm, uri, start, owner, locals, function (field)
        push(owner .. separator .. field, kind.Field)
    end)
end

---@async
---@param scope Scope
---@param uri Uri
---@param node integer
---@param name string
---@return string?
local function link(scope, uri, node, name)
    if name == '' then return nil end
    local matches = resolve(scope.vm, uri, node, name)
    if not matches then return nil end
    local source, nodes = next(matches)
    if not source or not nodes or #nodes ~= 1 or next(matches, source) then return nil end
    if not ls.uri.isFile(source) or source:find('[%c%s<>%(%)\\]') then return nil end
    local document = scope:getDocument(source)
    local ast = scope.vm.files[source]
    if not ast or not document or document.ast ~= ast then return nil end
    local start = range(ast, nodes[1])
    local line = document.positionConverter:offsetToPosition(start)
    return source .. '#' .. (line + 1)
end

--- 为交叉引用生成可点击的唯一目标，无法定位时保留名称。
---@async
---@param scope Scope
---@param uri Uri
---@param node integer
---@param text string
---@return string
function M.reference(scope, uri, node, text)
    local name, note = text:match('^(%S+)(.*)$')
    if not name or not name:match('^[%a_\128-\255][%w_\128-\255%.:]*$') then return text end
    local targetUri = link(scope, uri, node, name)
    local label = '`' .. name .. '`'
    if targetUri then
        label = '[{}]({})' % { label, targetUri }
    end
    return label .. note
end

--- 将有唯一目标的文档符号链接转换为本地文件和行号。
---@async
---@param scope Scope
---@param uri Uri
---@param node integer
---@param text string
---@return string
function M.render(scope, uri, node, text)
    if not text:find('](lua://', 1, true) then return text end
    local parts, cursor = {}, 1
    for _, first, name, after in text:gmatch(target) do
        local replacement = text:sub(after, after) == ')' and link(scope, uri, node, name)
        if replacement then
            parts[#parts+1] = text:sub(cursor, first - #'lua://' - 1)
            parts[#parts+1] = replacement
            cursor = after
        end
    end
    if cursor == 1 then return text end
    parts[#parts+1] = text:sub(cursor)
    return table.concat(parts)
end

return M
