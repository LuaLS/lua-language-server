local docs = require 'feature.documentation'
local argumentChoices = require 'feature.argument-choices'
local generic = require 'vm.generic'
local enumKeys = require 'vm.enum-keys'
local code = require 'metaprogram.markup'.inlineCode
local links = require 'feature.symbol-link'

local M = {}

---@alias Hover.Literal string|number|boolean

---@class Hover.Choice
---@field value Hover.Literal
---@field spelling? string
---@field preferred? boolean
---@field append? boolean
---@field notes? { uri: Uri, node: integer }[]

---@class Hover.Choices
---@field rows Hover.Choice[]
---@field literals table<Hover.Literal, Hover.Choice>
---@field snippets table<string, Hover.Choice>
---@field types table<string, Hover.Choice>
---@field aliases table<LuaParser.Ast, table<integer, true>>
---@field descriptions string[]
---@field hasNamedNotes? boolean

---@param list Hover.Choices
---@param value Hover.Literal
---@param uri Uri
---@param note? integer
---@param marker? string
---@param kind? 'snippet'|'type'
local function add(list, value, uri, note, marker, kind)
    local index = kind == 'snippet' and list.snippets
               or kind == 'type' and list.types
               or list.literals
    local row = index[value]
    if not row then
        ---@type Hover.Choice
        local choice = { value = value, spelling = kind and tostring(value) or nil }
        row = choice
        index[value] = choice
        list.rows[#list.rows+1] = choice
    end
    if marker == '>' then row.preferred = true end
    if marker == '+' then row.append = true end
    if note then
        row.notes = row.notes or {}
        row.notes[#row.notes+1] = { uri = uri, node = note }
    end
end

---@async
---@param list Hover.Choices
---@param vm VM
---@param uri Uri
---@param tableNode? integer
---@param useKeys boolean
local function collectEnum(list, vm, uri, tableNode, useKeys)
    if not tableNode then return end
    local value, complete = vm:evaluate(uri, tableNode)
    if not complete or type(value) ~= 'table' then return end
    local source = vm.tableSources[value]
    local ast = vm.files[uri]
    if not source or not ast then return end
    local indices = {}
    local field = ast.first[tableNode]
    while field do
        if ast.kind[field] == 'table-index' then indices[ast.first[field]] = field end
        field = ast.next[field]
    end
    for _, key in ipairs(enumKeys(value, source) or {}) do
        local member = key
        if not useKeys then member = value[key] end
        if type(member) == 'string' or type(member) == 'number' or type(member) == 'boolean' then
            local origin = source.fields[key]
            add(list, member, uri, indices[origin] or origin)
        end
    end
end

---@async
---@param list Hover.Choices
---@param scope Scope
---@param uri Uri
---@param node? integer
---@param generics? table<string, true|integer>
---@param note? integer
local function collect(list, scope, uri, node, generics, note)
    local ast = scope.vm.files[uri]
    if not node or not ast then return end
    local kind = ast.kind[node]
    if kind == 'cat-union' then
        local child = ast.first[node]
        while child do
            collect(list, scope, uri, child, generics)
            child = ast.next[child]
        end
    elseif kind == 'cat-described' or kind == 'cat-paren' or kind == 'cat-optional' or kind == 'cat-maybe' then
        if kind == 'cat-described' then note = node end
        collect(list, scope, uri, ast.first[node], generics, note)
    elseif kind == 'cat-integer' or kind == 'cat-float' or kind == 'cat-string' or kind == 'cat-boolean' then
        local value = ast.data[node]
        if value == nil then return end
        add(list, value, uri, note, ast.candidateMarkers?[node])
        if ast.numberSpellings?[node] then
            list.literals[value].spelling = ast.numberSpellings[node]
        end
    elseif kind == 'cat-name' then
        local name = ast.data[node]
        if not name or generics?[name] then return end
        if ls.vm.isBasicType(name) then
            if name ~= 'nil' then add(list, name, uri, note, nil, 'type') end
            return
        end
        local snippet = name:match('^`([^`]+)`$')
        if snippet then
            if not generics?[snippet] then add(list, snippet, uri, note, ast.candidateMarkers?[node], 'snippet') end
            return
        end
        if note and docs.candidateNote(scope, uri, note) then
            add(list, name, uri, note, nil, 'type')
            list.hasNamedNotes = true
        end
        local declarations, class = scope.vm:getTypeDeclarations(uri, name, false)
        if class or #declarations ~= 1 then return end
        collect(list, scope, declarations[1].uri, declarations[1].node)
    elseif kind == 'cat-alias' then
        if list.aliases[ast]?[node] then return end
        list.aliases[ast] = list.aliases[ast] or {}
        list.aliases[ast][node] = true
        local group, body = generic.genericAliasBody(ast, node)
        if group or not body then return end
        local description = docs.typeDescription(scope, uri, node)
        if description then list.descriptions[#list.descriptions+1] = description end
        collect(list, scope, uri, body)
    elseif kind == 'cat-enum-values' or kind == 'cat-enum-keys' then
        collectEnum(list, scope.vm, uri, ast.data[node], kind == 'cat-enum-keys')
    end
end

---@async
---@param scope Scope
---@param row Hover.Choice
---@return string
local function suffix(scope, row)
    local text = row.preferred and ls.locale.get('hover.choice.preferred')
              or row.append and ls.locale.get('hover.choice.combinable')
              or ''
    if not row.notes then return text end
    local notes, seen = {}, {}
    for _, note in ipairs(row.notes) do
        local body
        if scope.vm.files[note.uri]?.kind[note.node] == 'cat-described' then
            local raw = docs.candidateNote(scope, note.uri, note.node)
            if raw then body = links.render(scope, note.uri, note.node, raw) end
        else
            body = docs.markdown(scope, note.uri, note.node)
        end
        if body and body ~= '' and not seen[body] then
            seen[body] = true
            notes[#notes+1] = body
        end
    end
    if #notes == 0 then return text end
    return text .. ' — ' .. table.concat(notes, '\n'):gsub('\r?\n', '\n  ')
end

---@async
---@param param Feature.Hover.Context
---@param uri? Uri
---@param node? integer|false
---@param generics? table<string, true|integer>
---@return string[]?
---@return string[]?
---@return string[]?
local function alternatives(param, uri, node, generics)
    if not uri or not node or param.preview.types == 0 then return end
    local ast = param.vm.files[uri]
    if not ast or ast.kind[node] == 'cat-name' and ls.vm.isBasicType(ast.data[node]) then return end
    ---@type Hover.Choices
    local list = { rows = {}, literals = {}, snippets = {}, types = {}, aliases = {}, descriptions = {} }
    collect(list, param.scope, uri, node, generics)
    if not list.hasNamedNotes and next(list.literals) == nil and next(list.snippets) == nil then return end
    local count = #list.rows
    local limit = param.preview:count(count, param.preview.types)
    if limit == 0 then return end
    local lines, plain = {}, {}
    for index = 1, limit do
        local row = list.rows[index]
        local tail = suffix(param.scope, row)
        local label = row.spelling or ls.vm.viewValue(row.value, true)
        lines[index] = '- ' .. code(label) .. tail
        plain[index] = '- ' .. label .. tail
    end
    if limit < count then
        lines[limit+1] = '- ...(+{})' % { count - limit }
        plain[limit+1] = lines[limit+1]
    end
    return lines, plain, list.descriptions
end

---@async
---@param scope Scope
---@param uri? Uri
---@param node? integer|false
---@param generics? table<string, true|integer>
---@return Uri?
---@return integer?
local function directAlias(scope, uri, node, generics)
    if not uri or not node then return end
    local ast = scope.vm.files[uri]
    if not ast then return end
    local kind = ast.kind[node]
    while kind == 'cat-optional' or kind == 'cat-maybe' or kind == 'cat-paren' do
        node = ast.first[node]
        kind = ast.kind[node]
    end
    if kind == 'cat-alias' then return uri, node end
    if kind ~= 'cat-name' then return end
    local name = ast.data[node]
    if not name or generics?[name] or ls.vm.isBasicType(name) or name:sub(1, 1) == '`' then return end
    local declarations, class = scope.vm:getTypeDeclarations(uri, name, false)
    if class or #declarations ~= 1 then return end
    return declarations[1].uri, declarations[1].node
end

---@async
---@param item Feature.Hover.Item
---@param param Feature.Hover.Context
---@param name string
---@param uri? Uri
---@param node? integer|false
---@param seen table<string, true>
---@param generics? table<string, true|integer>
---@param note? string
---@param direct? boolean
local function append(item, param, name, uri, node, seen, generics, note, direct)
    local source, alias = directAlias(param.scope, uri, node, generics)
    if source and alias then
        uri, node = source, alias
        if direct then
            item.description = item.description or docs.aliasNote(param.scope, source, alias)
        else
            note = note or docs.aliasNote(param.scope, source, alias)
        end
    end
    local lines, plain, descriptions = alternatives(param, uri, node, generics)
    if not lines and not note then return end
    local text = note or ''
    if lines and note then text = text .. '\n\n' end
    local body = '#### ' .. code(name) .. '\n\n' .. text .. (lines and table.concat(lines, '\n') or '')
    if seen[body] then return end
    seen[body] = true
    local prefix = ''
    for _, description in ipairs(descriptions or {}) do
        if not seen[description] and description ~= item.description then
            seen[description] = true
            prefix = prefix .. description .. '\n\n'
        end
    end
    local previous = item.plaintext or item.description
    item.plaintext = (previous and previous .. '\n\n' or '') .. prefix .. name .. '\n' .. text
                  .. (plain and table.concat(plain, '\n') or '')
    item.description = (item.description and item.description .. '\n\n' or '') .. prefix .. body
end

---@async
---@param item Feature.Hover.Item
---@param param Feature.Hover.Context
---@param signature VM.Signature
---@param seen table<string, true>
local function appendReturns(item, param, signature, seen)
    local uri, node = signature.uri, signature.node
    if not uri or not node or signature.canInferReturns or #signature.returns == 0 then return end
    local ast = param.vm.files[uri]
    if not ast then return end
    if ast.kind[node] == 'function' then
        node = param.vm:getBindings(uri)?.signatures[node]
    end
    if not node then return end
    local group = ast.annotationGroups[node]
    local nested = ast.kind[node] == 'cat-function'
    local annotation = nested and ast.first[node] or node
    local returnKind = nested and 'cat-returns' or 'cat-return'
    local entryKind = nested and 'cat-return' or 'cat-return-entry'
    local index = 0
    while annotation and (nested or group and ast.annotationGroups[annotation] == group) do
        if ast.kind[annotation] == returnKind and not ast.trailingAnnotations[annotation] then
            local entry = ast.first[annotation]
            while entry do
                if ast.kind[entry] == entryKind then
                    index = index + 1
                    local slot = signature.returns[index]
                    if not slot then return end
                    local source = ast.first[entry]
                    if ast.kind[source] == 'cat-entry-name' then source = ast.next[source] end
                    local name = slot.variadic and '...(return)' or slot.name or 'return #' .. index
                    local note
                    if not nested then
                        note = docs.returnHover(param.scope, uri, annotation, entry, source)
                    end
                    append(item, param, name, uri, source, seen, signature.generics, note)
                end
                entry = ast.next[entry]
            end
        end
        annotation = ast.next[annotation]
    end
end

--- 按声明顺序展示每个参数和返回槽的候选，转发参数使用原始声明位置。
---@async
---@param item Feature.Hover.Item
---@param param Feature.Hover.Context
---@param signature VM.Signature
---@param seen table<string, true>
---@param comments? table<string, string>
function M.signature(item, param, signature, seen, comments)
    for index, entry in ipairs(signature.parameters) do
        local name = entry.variadic and '...(param)' or entry.name or 'arg' .. index
        local note
        if entry.name and comments?[entry.name] and signature.uri and signature.node then
            note = docs.parameterHover(param.scope, signature.uri, signature.node, entry.name, comments)
        end
        append(item, param, name, entry.argumentSource?.uri or signature.uri,
            entry.argumentSource?.node or entry.sourceType, seen, signature.generics, note)
    end
    local rest = signature.variadicSource
    if rest then
        local note
        if comments?['...'] and signature.uri and signature.node then
            note = docs.parameterHover(param.scope, signature.uri, signature.node, '...', comments)
        end
        append(item, param, '...(param)', rest.uri, rest.node, seen, signature.generics, note)
    end
    appendReturns(item, param, signature, seen)
end

--- 从类型注解或已解析的别名读取当前变量的候选说明。
---@async
---@param item Feature.Hover.Item
---@param param Feature.Hover.Context
---@param name string
---@param uri Uri
---@param node? integer
---@param value? VM.Value
---@param generics? table<string, true|integer>
function M.value(item, param, name, uri, node, value, generics)
    if not node then
        local aliases = ls.vm.asType(value)?.aliases
        if not aliases or #aliases ~= 1 then return end
        uri, node = aliases[1].uri, aliases[1].node
    end
    append(item, param, name, uri, node, {}, generics, nil, true)
end

--- 查找直接字符串实参在匹配签名中对应的候选说明。
---@async
---@param param Feature.Hover.Param
---@param node integer
---@param value string
---@return string?
function M.argument(param, node, value)
    local ast = param.snapshot
    for _, call in ipairs(param.sources) do
        if ls.vm.isCall(ast.kind[call]) then
            local callee = ast.first[call]
            if not callee then return nil end
            local kind = ast.kind[callee]
            local index = (kind == 'method' or kind == 'safe-method') and 2 or 1
            local argument = ast.next[callee]
            while argument do
                local expression = argument
                while ast.kind[expression] == 'paren' do expression = ast.first[expression] end
                if expression == node then
                    local _, choices = argumentChoices.atCall(param, call, index, false)
                    return argumentChoices.notes(choices?.literals[value])
                end
                index = index + 1
                argument = ast.next[argument]
            end
            return nil
        end
    end
    return nil
end

return M
