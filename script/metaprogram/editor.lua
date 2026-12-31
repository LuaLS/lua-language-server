local registry = require 'metaprogram.registry'
local guide = require 'parser.guide'
local parser = require 'parser'
local M = {}

local host = require 'metaprogram.host'
local library = require 'metaprogram.library'
local docs = require 'feature.documentation'

local aliasEditors = setmetatable({}, { __mode = 'k' })

---@alias Meta.AliasLocals table<string, 'variable'|'typeParameter'>

local function aliasEditor(ast, uri, id, event, start, body)
    local editors = aliasEditors[ast] or {}
    aliasEditors[ast] = editors
    if editors[start] then return editors[start] end
    local parameters = event == 'value' and host.aliasParameters(ast, id) or nil
    ---@type Meta.AliasLocals
    local locals = { lua = 'variable' }
    if parameters then
        for name in pairs(parameters) do
            locals[name] = 'typeParameter'
        end
    end
    editors[start] = { uri = uri, locals = locals, block = {
        kind = 'alias', event = event, finish = start, bodyStart = start, body = body,
        typeParameters = parameters,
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
        local editor = registry.editor(vm)
        return editor.vm, 0, editor.library
    end
    if not entry.editor or entry.library.source ~= library.source() then
        local vm = ls.vm.create(false)
        local ast = parser.parse(entry.block.body, { version = 'Lua 5.5' })
        entry.library = library.install(vm)
        vm:publish(entry.uri, ast)
        entry.library:bindAlias(entry.block)
        entry.editor = vm
    end
    return entry.editor, entry.block.bodyStart, entry.library
end

--- 取得光标所在的独立编辑环境及原文偏移。
---@async
---@param vm VM
---@param uri Uri
---@param offset integer
---@return Meta.Library?
---@return integer?
---@return string?
function M.at(vm, uri, offset)
    local entry = active(vm, uri, offset)
    if not entry then return nil end
    local _, base, api = context(vm, entry)
    return api, base, entry.block.event and entry.block.body or nil
end

--- 遍历与请求区间相交的元编程编辑上下文，别名体的位置相对于各自的源码起点。
---@async
---@param vm VM
---@param uri Uri
---@param first integer
---@param last integer
---@param visit async fun(inner: VM, base: integer, body?: string, locals?: Meta.AliasLocals)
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
                local entry = aliasEditor(ast, uri, id, event, start, body)
                local inner = context(vm, entry)
                visit(inner, start, body, entry.locals)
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
local function describe(api, name, value, field)
    local label = ls.vm.viewBoundValue(value)
    local callable = ls.vm.isFunctionSignature(value)
    local detail
    if callable then
        local signature = ls.vm.isOverloadSet(value) and value.signatures[1] or value
        label = ls.vm.viewSignature(signature, true, nil, docs.signatureTypeView(api, signature))
        detail = docs.signature(api, signature)
    end
    local info = { label = callable and label or name .. ': ' .. label, value = value, vm = api.vm, detail = detail, callable = callable }
    local uri, nodes
    if field?.sources then uri, nodes = next(field.sources) end
    local source = api.documents[uri]
    local target = nodes?[1]
    if source and target then
        info.uri = source.uri
        local ast = source.ast
        info.start, info.finish = guide.getRange(ast, target)
        info.detail = source.notes[target] or detail
    elseif not field then
        local class = ls.vm.asType(value)?.classes?[1]
        if class and api.documents[class.uri] then
            info.uri = class.uri
            info.start, info.finish = guide.getRange(api.documents[class.uri].ast, class.node)
            info.detail = docs.typeDescription(api, class.uri, class.node)
        end
    end
    return info
end

---@async
local function localSymbol(inner, uri, base, declaration, read)
    local ast = assert(inner.files[uri])
    local start, finish = guide.getRange(ast, declaration)
    local value, complete
    if read then
        value, complete = inner:evaluateForNavigation(uri, read, true)
    else
        value, complete = inner:evaluateDeclaration(uri, declaration)
    end
    local label = complete and ls.vm.viewBoundValue(value) or 'unknown?'
    return {
        label = 'local ' .. ast.data[declaration] .. ': ' .. label,
        value = value, vm = inner, start = base + start, finish = base + finish,
    }
end

---@async
local function visible(vm, entry, offset, query)
    local block, uri = entry.block, entry.uri
    local bodyOffset = offset - block.bodyStart
    local options = bodyOffset < 0
    local result = {}
    local inner, base, api = context(vm, entry)
    if block.kind ~= 'const' then
        local all = registry.get(vm)
        if not options then
            local owner = library.hostType(entry)
            for name, kind in pairs(host.common) do
                if not query or name == query then
                    local field = api:global(name)
                    result[name] = field and describe(api, name, field.value, field) or { label = name .. ': ' .. kind }
                end
            end
            for name, field in pairs(api:fields(block.event and 'AliasHost' or owner)) do
                result[name] = describe(api, name, field.value, field)
            end
            result.api = describe(api, 'api', api:type(block.event and 'AliasHost' or owner))
            if block.event == 'value' then
                local fields = api:fields(owner)
                for _, name in ipairs { 'args', 'value', 'moduleReturn' } do
                    result[name] = describe(api, name, fields[name].value, fields[name])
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
        if block.event then
            result.lua = describe(api, 'lua', api:type(library.hostType(entry)))
        end
        if block.typeParameters then
            for name, node in pairs(block.typeParameters) do
                local first, last = guide.getRange(vm.files[uri], node)
                result[name] = describe(api, name, api:type('Node'))
                result[name].uri = uri
                result[name].start, result[name].finish = first, last
            end
        end
        addParameters(block, result)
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
            result[name] = localSymbol(inner, uri, base, id)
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
local function typedSymbols(vm, entry, receiver, first, member, hover, prefix)
    local inner, base, api = context(vm, entry)
    local uri = entry.uri
    local ast = assert(inner.files[uri])
    for id, kind in ipairs(ast.kind) do
        if not member and guide.getRange(ast, id) == first - base then
            if kind == 'cat-name' then return typeSymbols(inner, uri) end
            if hover and (kind == 'name' or kind == 'param' or kind == 'read') then
                local graph = assert(inner:getBindings(uri))
                local declaration = graph.definitions[id] or id
                if graph.localOwners[declaration] then
                    local symbol = localSymbol(inner, uri, base, declaration, kind == 'read' and id or nil)
                    return { [ast.data[id]] = symbol }
                end
            end
        end
        if member and (kind == 'read' or kind == 'field' or kind == 'index' or kind == 'paren'
                    or kind == 'safe-field' or kind == 'safe-index' or ls.vm.isCall(kind))
        and select(2, guide.getRange(ast, id)) == first - 1 - base then
            local result = {}
            local names, records = inner:getFieldCompletionNames(uri, id)
            for name in pairs(names) do
                local field = records[name]?[1]
                if field and field.value ~= nil then
                    result[name] = describe(api, name, field.value, field)
                else
                    result[name] = { label = name }
                end
            end
            local builtin = receiver == 'api' and host.common or host.fields[receiver]
            if builtin and kind == 'read' and entry.block.kind ~= 'const' and not inner:getBindings(uri)?.definitions[id] then
                for name, label in pairs(builtin) do
                    result[name] = result[name] or { label = name .. ': ' .. label }
                end
            end
            if not hover and prefix == '' and api.legacy and result.args then
                for name, field in pairs(api.legacy) do
                    if result[name]?.value == field.value then result[name] = nil end
                end
            end
            return result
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
    local typed = typedSymbols(param.vm, entry, receiver, first, before:match('[.:]$'), hover, prefix)
    local query = hover and text:sub(first+1, last) or nil
    return typed or visible(param.vm, entry, offset, query), first, last, prefix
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
                    if known and value ~= nil and not symbol.callable then
                        symbol.label = ast.data[key] .. ': ' .. ls.vm.viewBoundValue(value)
                    end
                    local declarations = inner:getClassFieldNavigation(param.uri, node)
                    ls.feature.helper.pushNavigationSources(inner, param.uri, node, declarations, function (location)
                        symbol.uri = location.uri
                        local shift = location.uri == param.uri and base or 0
                        symbol.start, symbol.finish = location.range[1] + shift, location.range[2] + shift
                    end)
                    break
                end
            end
        end
    end
    return symbol, first, last
end

return M
