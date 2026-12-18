local registry = require 'metaprogram.registry'
local guide = require 'parser.guide'
local parser = require 'parser'
local M = {}

local host = require 'metaprogram.host'
local fields = {
    workspace = {
        readServerText = 'fun(path: string): string?',
        readDiskBytes = 'fun(path: string): string?',
    },
    document = { dir = 'string', text = 'string', range = 'fun(start: integer, finish: integer): Range?' },
    node = {
        viewLiteral = 'fun(): string|number|boolean|nil', viewCode = 'fun(): string?', range = 'fun(): Range',
        codeRange = 'fun(first: integer, last: integer): Range?', literalRange = 'fun(first: integer, last: integer): Range?',
        literalSource = 'fun(): Node?', asString = 'fun(): Node?', each = 'fun(): fun(): Node', every = 'function',
    },
    markdown = {
        text = 'function', bold = 'function', code = 'function', block = 'function',
        concat = 'function', link = 'function', links = 'table',
    },
    path = { join = 'function', normalize = 'function', dirname = 'function', basename = 'function',
        isAbsolute = 'function', extname = 'function' },
}
local call = { arg = 'fun(key: integer|string): Node?, integer?', argCount = 'fun(): integer, number' }
local callTip = '无法确定上界时，max 为 math.huge，请勿直接用作 for 循环上限。'

local aliasInputs = {
    value = {
        args = 'table', value = 'function', literal = 'function', moduleReturn = 'function', fileReturn = 'function', type = 'function',
        member = 'function', signature = 'function', array = 'function', tuple = 'function', fields = 'function',
        optional = 'function', required = 'function', readonly = 'function',
        matchesKey = 'function', record = 'function',
    },
    hover = { node = 'Node', text = 'string', findModules = 'function', findFiles = 'function' },
    completion = { node = 'Node', text = 'string', prefix = 'string', completeModules = 'function', completeFiles = 'function', kind = 'table' },
    definition = { node = 'Node', text = 'string', findModules = 'function', findFiles = 'function', definition = 'function' },
}
local aliasEditors = setmetatable({}, { __mode = 'k' })

local function active(vm, uri, offset)
    for _, entry in ipairs(vm.meta?.files[uri] or {}) do
        local block = entry.block
        if not block.problem and block.finish <= offset and offset <= block.bodyStart + #block.body then
            return entry
        end
    end
    local ast = vm.files[uri]
    if not ast or not ast.customOffsets then return nil end
    for id, sections in pairs(ast.customOffsets) do
        for event, start in pairs(sections) do
            local body = event == 'value' and ast.data[id] or ast.customSections[id]?[event]
            if body and start <= offset and offset <= start + #body then
                local editors = aliasEditors[ast] or {}
                aliasEditors[ast] = editors
                editors[start] = editors[start] or { uri = uri, block = {
                    kind = 'alias', event = event, finish = start, bodyStart = start, body = body,
                } }
                return editors[start]
            end
        end
    end
    return nil
end

local function context(vm, entry)
    if entry.block.kind ~= 'alias' then
        return registry.editor(vm).vm, 0
    end
    if not entry.editor then
        local vm = ls.vm.create(false)
        local ast = parser.parse(entry.block.body)
        vm:publish(entry.uri, ast)
        entry.editor = vm
    end
    return entry.editor, entry.block.bodyStart
end

local function addParameters(block, result)
    local signature = block.signature
    if not signature then return end
    local cursor = 1
    for _, name in ipairs(block.parameters) do
        local start, finish = signature:find(name, cursor, true)
        if start and finish then
            local declared = signature:match('^%s*%??:%s*([^,]+)', finish+1)
            local pos = block.signatureStart + start - 1
            result[name] = { label = name .. ': ' .. (declared or 'any'), start = pos, finish = pos+#name }
            cursor = finish+1
        end
    end
end

local function visible(vm, entry, offset, receiver)
    local block, uri = entry.block, entry.uri
    local bodyOffset = offset - block.bodyStart
    local options = bodyOffset < 0
    local result = {}
    local function api(values)
        for name, signature in pairs(values or {}) do
            result[name] = { label = name .. ': ' .. signature, detail = name == 'argCount' and callTip or nil }
        end
    end
    if receiver then
        if not options and block.kind ~= 'const' then
            if receiver == 'api' then
                api(host.common)
                api(host.inputs(entry))
            elseif host.fields[receiver] then
                api(host.fields[receiver])
            elseif block.event and receiver == 'c' then
                api(aliasInputs[block.event])
            elseif fields[receiver] then
                api(fields[receiver])
            else
                api(fields.node)
                if block.kind == 'diagnostic' then api(call) end
            end
        end
        return result
    end
    if block.kind ~= 'const' then
        local all = registry.get(vm)
        if not options then
            api(host.common)
            api { api = 'table' }
            api(host.inputs(entry))
            if block.event then
                api { c = 'table' }
                if block.event == 'value' then
                    api { args = 'table', value = 'function', moduleReturn = 'function' }
                end
            end
        end
        local function collect(group)
            for name in pairs(group) do
                local def = registry.lookup(vm, uri, name)
                if def and def.exports then
                    local start = def.block.body:find('%f[%w_]' .. name .. '%f[^%w_]%s*=')
                    local pos = def.block.bodyStart + (start or 1) - 1
                    result[name] = { label = name .. ': ' .. type(def.exports[name]),
                        uri = def.uri, start = pos, finish = pos + #name }
                elseif def and not options then
                    result[name] = { label = 'function ' .. name .. '(' .. def.block.signature .. ')'
                        .. (def.block.returns and ': ' .. def.block.returns or ''),
                        uri = def.uri, start = def.block.start, finish = def.block.finish, callable = true }
                end
            end
        end
        if all then
            collect(all.shared)
        end
    end
    if not options then
        addParameters(block, result)
        local inner, base = context(vm, entry)
        local ast = inner.files[uri]
        if block.kind == 'const' then
            for name in pairs(entry.exports or {}) do
                local start = block.body:find('%f[%w_]' .. name .. '%f[^%w_]%s*=')
                if start and start <= bodyOffset then
                    local pos = block.bodyStart + start - 1
                    result[name] = { label = name, start = pos, finish = pos+#name }
                end
            end
        end
        for name, id in pairs(inner:getVisibleLocals(uri, offset - base)) do
            local start, finish = guide.getRange(ast, id)
            local value, complete = inner:evaluateDeclaration(uri, id)
            local label = complete and ls.vm.viewBoundValue(value) or 'unknown?'
            result[name] = { label = 'local ' .. name .. ': ' .. label,
                start = base + start, finish = base + finish }
        end
    end
    return result
end

local function typeSymbols(inner, uri)
    local result = {}
    for name in pairs(inner:getTypeCompletionNames(uri)) do
        local target = inner:getTypeDeclarations(uri, name)[1]
        if target then
            local ast = assert(inner.files[target.uri])
            local node = target.node
            if ast.kind[node] == 'cat-alias' then
                node = ast.first[node]
                if ast.kind[node] == 'cat-attributes' then node = ast.next[node] end
            end
            local start, finish = guide.getRange(ast, node)
            result[name] = { uri = target.uri, label = name, start = start, finish = finish }
        end
    end
    return result
end

local function typedSymbols(vm, entry, receiver, first)
    local inner, base = context(vm, entry)
    local uri = entry.uri
    local ast = assert(inner.files[uri])
    for id, kind in ipairs(ast.kind) do
        if not receiver and kind == 'cat-name' and guide.getRange(ast, id) == first - base then
            return typeSymbols(inner, uri)
        end
        if receiver and kind == 'read' and ast.data[id] == receiver
        and select(2, guide.getRange(ast, id)) == first - 1 - base then
            local binding = inner:getBindings(uri)?.definitions[id]
            if not binding then return nil end
            local result = {}
            local names, records = inner:getFieldCompletionNames(uri, id)
            for name in pairs(names) do
                local field = records[name]?[1]
                local label = name
                if field and field.value ~= nil then label = name .. ': ' .. ls.vm.viewBoundValue(field.value) end
                result[name] = { label = label }
            end
            if next(result) or receiver == 'api' or host.fields[receiver] then return result end
            return nil
        end
    end
    return nil
end

local function target(param)
    local offset = param.offset
    local entry = active(param.vm, param.uri, offset)
    if not entry then return end
    local text = param.document.text
    local left = text:sub(entry.block.finish + 1, offset)
    local prefix = left:match('[%w_]*$') or ''
    local first = offset - #prefix
    local last = text:match('^[%w_]*()', offset+1) - 1
    local receiver = left:sub(1, #left-#prefix):match('([%a_][%w_]*)[.:]$')
    local typed = typedSymbols(param.vm, entry, receiver, first)
    return typed or visible(param.vm, entry, offset, receiver), first, last, prefix
end

--- 在块内仅补全该入口可见的元编程名字。
---@param param Feature.Completion.Param
---@param action table
function M.complete(param, action)
    local symbols, first, last, prefix = target(param)
    if not symbols then return end
    for name, info in pairs(symbols) do
        if name:sub(1, #prefix) == prefix then
            action.push {
                label = name, detail = info.label, documentation = info.detail,
                kind = info.callable and ls.spec.CompletionItemKind.Function or ls.spec.CompletionItemKind.Variable,
                textEdit = { start = first, finish = last, newText = name },
            }
        end
    end
end

--- 返回当前元编程名字的签名及其在原始文档中的范围。
---@param param table
---@return table?
---@return integer?
---@return integer?
function M.symbol(param)
    local symbols, first, last = target(param)
    if not symbols then return nil end
    local symbol = symbols[param.document.text:sub(first+1, last)]
    if symbol and not symbol.start then
        local entry = active(param.vm, param.uri, param.offset)
        local inner, base = context(param.vm, entry)
        local ast = assert(inner.files[param.uri])
        for node, kind in ipairs(ast.kind) do
            if kind == 'field' or kind == 'method' or kind == 'safe-field' or kind == 'safe-method' then
                local key = ast.next[ast.first[node]]
                if key and guide.getRange(ast, key) == first - base then
                    local value, known = inner:evaluate(param.uri, node)
                    if known and value ~= nil then
                        symbol.label = ast.data[key] .. ': ' .. ls.vm.viewBoundValue(value)
                    end
                    local declarations = inner:getClassFieldNavigation(param.uri, node)
                    ls.feature.helper.pushNavigationSources(inner, param.uri, node, declarations, function (location)
                        symbol.uri = location.uri
                        symbol.start, symbol.finish = location.range[1] + base, location.range[2] + base
                    end)
                    break
                end
            end
        end
    end
    return symbol, first, last
end

return M
