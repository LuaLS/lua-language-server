local guide = require 'parser.guide'
local identifier = require 'feature.identifier'
local syntax = require 'feature.diagnostic.providers.syntax'

---@class Feature.Edits
local M = {}
ls.feature.edits = M
M.functionAnnotations = require 'feature.function-annotations'
M.conditionalAssignment = require 'feature.conditional-assignment'

---@param value any
---@param depth integer
---@return string?
local function literal(value, depth)
    if depth > 64 then
        return nil
    end
    if value == ls.json.null then
        return 'nil'
    end
    if type(value) == 'string' then
        return '{%q}' % { value }
    end
    if type(value) ~= 'table' then
        return tostring(value)
    end
    local fields = {}
    for _, key in ipairs(ls.util.getTableKeys(value, true)) do
        local item = literal(value[key], depth + 1)
        if not item then
            return nil
        end
        if type(key) == 'string' then
            local label = identifier.valid(key, 'Lua 5.4') and key or '[{%q}]' % { key }
            item = label .. ' = ' .. item
        end
        fields[#fields+1] = item
    end
    return '{ ' .. table.concat(fields, ', ') .. ' }'
end

--- 将选中的 JSON 数据转换为 Lua 字面量。
---@param text string
---@return string?
function M.json(text)
    local ok, value = pcall(ls.json.decode_jsonc, text)
    if ok and type(value) == 'table' and value ~= ls.json.null then
        return literal(value, 0)
    end
end

--- 仅清除非字符串和非注释的行末空白。
---@param ast LuaParser.Ast
---@param text string
---@return Range[]
function M.spaces(ast, text)
    local ranges = {}
    for start, finish in (text .. '\n'):gmatch('()[ \t]+()[\r\n]') do
        if not syntax.isInStringOrComment(ast, start - 1, finish - 1) then
            ranges[#ranges+1] = { start - 1, finish - 1 }
        end
    end
    return ranges
end

local define = require 'feature.diagnostic.define'
local registry = require 'metaprogram.registry'

---@param ast LuaParser.Ast
---@param pc PositionConverter
---@return table<integer, integer> extended
---@return table<integer, true> protected
local function suppressionLines(ast, pc)
    local extended, protected = {}, {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'comment' or kind == 'string' then
            local start, finish = guide.getRange(ast, node)
            local row = pc:offsetToPosition(finish - 1)
            while row > 0 and pc:positionToOffset(row, 0) > start do
                protected[row] = true
                row = row - 1
            end
        elseif kind == 'cat-diagnostic' then
            local mode = ast.first[node]
            if ast.data[mode] == 'disable-next-line' then
                local child = ast.next[mode]
                while child and ast.kind[child] == 'cat-diagnostic-name' do
                    local _, finish = guide.getRange(ast, child)
                    extended[pc:offsetToPosition(finish) + 1] = finish
                    child = ast.next[child]
                end
            end
        end
    end
    return extended, protected
end

--- 为本次代码动作生成去重的单行和文件诊断抑制编辑。
---@param ast LuaParser.Ast
---@param document Document
---@return fun(code: string, start: integer, offer: fun(title: string, offset: integer, text: string))
function M.diagnosticDisables(ast, document)
    local text, pc = document.text, document.positionConverter
    local newline = text:match('\r\n') or text:match('[\r\n]') or '\n'
    local top = text:sub(1, 3) == '\xEF\xBB\xBF' and 3 or 0
    local shebang = text:sub(top + 1, top + 2) == '#!'
    if shebang then top = pc:positionToOffset(1, 0) end
    local vm = document.scope?.vm
    local blocks = vm?.meta?.files[document.file.uri]
    local extended, protected = suppressionLines(ast, pc)
    local seen = {}
    return function (code, start, offer)
        if not code:match('^[%a_][%w_%-]*$') then return end
        code = define.canonicalName(code)
        if not define.diagnosticDatas[code] and not syntax.validCodes[code]
        and not (vm and registry.diagnosticNames(vm)[code]) then return end
        local row = pc:offsetToPosition(start)
        if row == 0 and shebang then return end
        for _, entry in ipairs(blocks or {}) do
            local block = entry.block
            if block.start <= start and start <= block.bodyStart + #block.body then return end
        end
        local rows = seen[code]
        if rows and rows[row] then return end
        local first = row == 0 and top or pc:positionToOffset(row, 0)
        local title = ~'Disable `{}` on this line' % { code }
        if extended[row] then
            offer(title, extended[row], ', ' .. code)
        elseif not protected[row] then
            local indent = text:match('^[ \t]*', first + 1)
            offer(title, first, '{}---@diagnostic disable-next-line: {}{}' % { indent, code, newline })
        end
        if not rows then
            rows = {}
            seen[code] = rows
            offer(~'Disable `{}` in this file' % { code }, top, '---@diagnostic disable: {}{}' % { code, newline })
        end
        rows[row] = true
    end
end

local defaultOperation = require 'feature.default-operation'

--- 找出二元运算与 or 默认值之间可加括号的子表达式。
---@param ast LuaParser.Ast
---@param start integer
---@param finish integer
---@return Range?
function M.solve(ast, start, finish)
    for _, node in ipairs(ls.feature.helper.collectSources(ast, start)) do
        local first, last = guide.getRange(ast, node)
        if first == start and last == finish and ast.kind[node] == 'binary' and ast.data[node] == 'or' then
            local left = ast.first[node]
            local right = ast.next[left]
            local part = defaultOperation(ast, node)
            if part and part == left then
                local operand = ast.next[ast.first[left]]
                if not operand then return nil end
                local at = guide.getRange(ast, operand)
                return { at, last }
            end
            if part and part == right then
                local operand = ast.first[right]
                if not operand then return nil end
                local _, at = guide.getRange(ast, operand)
                return { first, at }
            end
        end
    end
end

--- 构造模块导入，避免覆盖现有局部名。
---@param scope Scope
---@param document Document
---@param data table
---@return integer?
---@return string?
function M.import(scope, document, data)
    local uri = document.file.uri
    if type(data.name) ~= 'string' or type(data.target) ~= 'string'
    or not identifier.valid(data.name, scope.config:get(uri, 'Lua.runtime.version'))
    or scope.vm:getVisibleLocals(uri, #document.text)[data.name] then
        return nil, nil
    end
    local path
    for _, candidate in ipairs(scope:getVisiblePath(data.target, uri)) do
        if not data.requireName or candidate.name == data.requireName then
            if not path or #candidate.name < #path then
                path = candidate.name
            end
        end
    end
    if not path then
        return nil, nil
    end
    local suffix = data.fullKeyPath or ''
    if type(suffix) ~= 'string' or suffix:gsub('%.[%a_][%w_]*', '') ~= '' then
        return nil, nil
    end
    local line = document.text:find('\r\n', 1, true) and '\r\n' or '\n'
    local offset = document.text:match('^#![^\n]*\n()')
    return offset and offset - 1 or 0, 'local {} = require({%q}){}{}' % { data.name, path, suffix, line }
end

--- 合并移动前后的文件清单，兼容磁盘监听先于协议通知的顺序。
---@param scope Scope
---@param files { oldUri: Uri, newUri: Uri }[]
---@return table<Uri, Uri>
function M.moves(scope, files)
    local moves = {}
    for _, file in ipairs(files) do
        local old = ls.uri.normalize(file.oldUri)
        local new = ls.uri.normalize(file.newUri)
        if scope:testUri(old) == 'workspace' and scope:testUri(new) == 'workspace' then
            if scope:isValidUri(old) and scope:isValidUri(new) then
                moves[old] = new
            else
                for uri in pairs(scope.documents) do
                    local before = ls.uri.relativePath(uri, old)
                    local after = ls.uri.relativePath(uri, new)
                    if before then
                        moves[uri] = new / before
                    elseif after then
                        moves[old / after] = uri
                    end
                end
            end
        end
    end
    return moves
end

---@param scope Scope
---@param uri Uri
---@param name string
---@param moves table<Uri, Uri>
---@return string?
---@return Uri?
local function replacement(scope, uri, name, moves)
    local found = scope:searchFiles(name, uri)
    if #found > 1 or found[1] and not moves[found[1]] then
        return nil, nil
    end
    local result, target
    for old, new in pairs(moves) do
        if found[1] and found[1] ~= old then
            goto continue
        end
        for _, before in ipairs(scope:getVisiblePath(old, uri)) do
            if before.name == name then
                if target and target ~= old then
                    return nil, nil
                end
                target = old
                for _, after in ipairs(scope:getVisiblePath(new, uri)) do
                    if not result or before.searcher == after.searcher then
                        result = after.name
                    end
                end
            end
        end
        ::continue::
    end
    return result, target
end

--- 只编辑由实参的定义回调确认指向旧模块的字符串。
---@async
---@param scope Scope
---@param uri Uri
---@param ast LuaParser.Ast
---@param text string
---@param moves table<Uri, Uri>
---@return { range: Range, text: string }[]
function M.modules(scope, uri, ast, text, moves)
    local results = {}
    for call, kind in ipairs(ast.kind) do
        if not ls.vm.isCall(kind) then
            goto continue
        end
        local callee = ast.first[call]
        local arg = ast.next[callee]
        if not arg or ast.kind[arg] ~= 'string' then
            goto continue
        end
        local first, last = guide.getRange(ast, arg)
        local name = ast.data[arg]
        if type(name) ~= 'string' or text:sub(first + 2, last - 1) ~= name then
            goto continue
        end
        local updated, old = replacement(scope, uri, name, moves)
        if not old or not updated or updated == name or updated:find('[\'"\\\r\n]') then
            goto continue
        end
        local _, callback = ls.feature.helper.customArgument(scope, uri, ast, { arg, call }, first + 1, 'definition')
        if not callback then
            goto continue
        end
        local source = ls.feature.sourceNode(ast, text, arg)
        local context = ls.feature.helper.customArgumentContext(scope, uri, name, nil, source)
        local lookup = context.findModules
        context.findModules = function (key)
            if key == name then
                return { { uri = old, path = old, searcher = '' } }
            end
            return lookup(key)
        end
        local locations = callback(context)
        if locations?.uri == old or locations?[1]?.uri == old then
            results[#results+1] = { range = { first + 1, last - 1 }, text = updated }
        end
        ::continue::
    end
    return results
end
