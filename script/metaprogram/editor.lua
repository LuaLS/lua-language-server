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
        valueType = 'fun(): string?', viewLiteral = 'fun(): string|number|boolean|nil', viewCode = 'fun(): string?', range = 'fun(): Range',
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
local callTip = 'Returns the minimum and maximum argument counts. If the maximum is unknown, max is `math.huge`. Do not use it directly as a loop limit.'

local aliasInputs = {
    value = {
        args = 'table<string|integer, Node>', value = 'fun(value: string|number|boolean|nil): Node?',
        moduleReturn = 'fun(name: string|Node): Node?', fileReturn = 'fun(path: string|Node): Node?',
        fileReturns = 'fun(path: string|Node): Node?',
        type = 'fun(name: string|Node): Node?', tuple = 'fun(nodes: Node[]): Node?',
        table = 'fun(entries?: table<string, Node>): Node?', field = 'fun(name: string, node: Node): Field?',
        record = 'fun(fields: Field[]): Node?',
    },
    hover = { node = 'Node', text = 'string', findModules = 'function', findFiles = 'function' },
    completion = { node = 'Node', text = 'string', prefix = 'string', completeModules = 'function', completeFiles = 'function', kind = 'table' },
    definition = { node = 'Node', text = 'string', findModules = 'function', findFiles = 'function', definition = 'function' },
}
local legacyValueInputs = {
    literal = 'function', raw = 'function', fallback = 'function',
    member = 'function', signature = 'function', array = 'function', fields = 'function',
    optional = 'function', required = 'function', readonly = 'function', matchesKey = 'function',
}
local valueMethods = {
    Node = {
        get = "fun(key: string|integer|Node): (Node?, ('missing'|'unknown')?)",
        valueType = 'fun(): string?', len = 'fun(): integer?', literal = 'fun(): string|number|boolean|nil', maybe = 'fun(): Node', raw = 'fun(): Node?',
        fields = 'fun(): fun(): Field?', parameters = 'fun(): Node?', slice = 'fun(first: integer, last?: integer): Node?',
        signature = 'fun(options?: { omitReceiver?: boolean, returns: Node[] }): Node?',
        fallback = 'fun(base?: Node): Node?', array = 'fun(): Node', every = 'fun(callback: fun(node: Node): Node): Node',
        chain = 'fun(): Chain', addField = 'fun(field: Field): boolean',
    },
    Chain = {
        every = 'fun(): Chain', array = 'fun(): Chain', result = 'fun(): Node',
        eachField = 'fun(callback: fun(field: Field): Field): Chain',
    },
    Field = {
        optional = 'fun(): Field', required = 'fun(): Field', readonly = 'fun(): Field',
        matchesKey = 'fun(key: Node): boolean',
    },
}
local valueResults = {
    lua = {
        value = 'Node', moduleReturn = 'Node', fileReturn = 'Node', fileReturns = 'Node', type = 'Node', tuple = 'Node',
        table = 'Node', field = 'Field', record = 'Node', raw = 'Node', fallback = 'Node', member = 'Node',
        signature = 'Node', array = 'Node', fields = 'iterator', optional = 'Field', required = 'Field', readonly = 'Field',
    },
    Node = {
        get = 'Node', raw = 'Node', signature = 'Node', parameters = 'Node', slice = 'Node', fallback = 'Node', array = 'Node',
        every = 'Node', fields = 'iterator', chain = 'Chain',
    },
    Chain = { every = 'Chain', array = 'Chain', eachField = 'Chain', result = 'Node' },
    Field = { optional = 'Field', required = 'Field', readonly = 'Field' },
}

local function valueReceiver(ast, graph, id, visited, parameters)
    local kind = ast.kind[id]
    if kind == 'read' then
        local name = ast.data[id]
        local declaration = graph.definitions[id]
        if not declaration then
            if parameters?[name] then return 'Node' end
            if name == 'lua' or name == 'args' then return name end
            return nil
        end
        if visited[declaration] or graph.reassignedLocals[declaration] then return nil end
        visited[declaration] = true
        local loop = graph.loopVariables[declaration]
        if loop and loop.index == 1 and loop.iterator and valueReceiver(ast, graph, loop.iterator, visited, parameters) == 'iterator' then
            return 'Field'
        end
        local source = graph.declaredInitializers[declaration]
        if not source then return nil end
        if name == 'lua' and ast.kind[source] == 'varargs' then return 'lua' end
        return valueReceiver(ast, graph, source, visited, parameters)
    end
    local isCall = ls.vm.isCall(kind)
    local access = isCall and ast.first[id] or id
    if ast.kind[access] == 'field' or ast.kind[access] == 'method' or ast.kind[access] == 'index' then
        local base = ast.first[access]
        local owner = valueReceiver(ast, graph, base, visited, parameters)
        local key = ast.data[ast.next[base]]
        if isCall then return valueResults[owner]?[key] end
        if owner == 'lua' and key == 'args' then return 'args' end
        if owner == 'args' then return 'Node' end
    end
    return nil
end

local aliasEditors = setmetatable({}, { __mode = 'k' })

local function aliasEditor(ast, uri, id, event, start, body)
    local editors = aliasEditors[ast] or {}
    aliasEditors[ast] = editors
    editors[start] = editors[start] or { uri = uri, block = {
        kind = 'alias', event = event, finish = start, bodyStart = start, body = body,
        typeParameters = event == 'value' and host.aliasParameters(ast, id) or nil,
    } }
    return editors[start]
end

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
                return aliasEditor(ast, uri, id, event, start, body)
            end
        end
    end
    return nil
end

---@async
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

--- 遍历与请求区间相交的元编程编辑上下文，别名体的位置相对于各自的源码起点。
---@async
---@param vm VM
---@param uri Uri
---@param first integer
---@param last integer
---@param visit async fun(inner: VM, base: integer, body?: string)
function M.eachContext(vm, uri, first, last, visit)
    local ast = vm.files[uri]
    if not ast then return end
    for _, entry in ipairs(vm.meta?.files[uri] or {}) do
        local block = entry.block
        if not block.problem and block.start < last and block.bodyStart + #block.body > first then
            visit(registry.editor(vm).vm, 0)
            break
        end
    end
    for id, sections in pairs(ast.customOffsets or {}) do
        for event, start in pairs(sections) do
            local body = event == 'value' and ast.data[id] or ast.customSections[id]?[event]
            if body and start < last and start + #body > first then
                local inner = context(vm, aliasEditor(ast, uri, id, event, start, body))
                visit(inner, start, body)
            end
        end
    end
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

---@async
local function visible(vm, entry, offset, receiver, includeLegacy)
    local block, uri = entry.block, entry.uri
    local bodyOffset = offset - block.bodyStart
    local options = bodyOffset < 0
    local result = {}
    local function api(values)
        for name, signature in pairs(values or {}) do
            result[name] = { label = name .. ': ' .. signature, detail = name == 'argCount' and ~callTip or nil }
        end
    end
    if receiver then
        if not options and block.kind ~= 'const' then
            if receiver == 'api' then
                api(host.common)
                api(host.inputs(entry))
                if block.event then api { lua = 'table' } end
            elseif host.fields[receiver] then
                api(host.fields[receiver])
            elseif block.event and receiver == 'lua' then
                api(aliasInputs[block.event])
                if block.event == 'value' and includeLegacy then api(legacyValueInputs) end
            elseif fields[receiver] then
                api(fields[receiver])
            elseif block.kind ~= 'alias' then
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
            if block.event == 'value' then
                api { args = 'table', value = 'function', moduleReturn = 'function' }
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
        if block.event then api { lua = 'table' } end
        if block.typeParameters then
            for name, node in pairs(block.typeParameters) do
                local first, last = guide.getRange(vm.files[uri], node)
                result[name] = { label = name .. ': Node', start = first, finish = last }
            end
        end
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

---@async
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

---@async
local function typedSymbols(vm, entry, receiver, first, member)
    local inner, base = context(vm, entry)
    local uri = entry.uri
    local ast = assert(inner.files[uri])
    for id, kind in ipairs(ast.kind) do
        if member and entry.block.event == 'value'
        and (kind == 'read' or kind == 'field' or kind == 'index' or ls.vm.isCall(kind))
        and select(2, guide.getRange(ast, id)) == first - 1 - base then
            local owner = valueReceiver(ast, assert(inner:getBindings(uri)), id, {}, entry.block.typeParameters)
            local methods = valueMethods[owner]
            if methods then
                local result = {}
                for name, signature in pairs(methods) do
                    result[name] = { label = name .. ': ' .. signature, callable = true }
                end
                return result
            end
        end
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

---@async
local function target(param, hover)
    local offset = param.offset
    local entry = active(param.vm, param.uri, offset)
    if not entry then return end
    local text = param.document.text
    local left = text:sub(entry.block.finish + 1, offset)
    local prefix = left:match('[%w_]*$') or ''
    local first = offset - #prefix
    local last = text:match('^[%w_]*()', offset+1) - 1
    local before = left:sub(1, #left-#prefix)
    local receiver = before:match('([%a_][%w_]*)[.:]$')
    local typed = typedSymbols(param.vm, entry, receiver, first, before:match('[.:]$'))
    return typed or visible(param.vm, entry, offset, receiver, hover or prefix ~= ''), first, last, prefix
end

--- 在块内仅补全该入口可见的元编程名字。
---@async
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
---@async
---@param param table
---@return table?
---@return integer?
---@return integer?
function M.symbol(param)
    local symbols, first, last = target(param, true)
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
