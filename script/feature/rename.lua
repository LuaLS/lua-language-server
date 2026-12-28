local guide = require 'parser.guide'
local identifier = require 'feature.identifier'
local navigation = require 'feature.navigation'

---@class Feature.Rename
local M = {}
ls.feature.rename = M

local symbols = ls.util.arrayToHash { 'name', 'read', 'param', 'field-name', 'table-name', 'class', 'cat-name', 'cat-see-name', 'cat-import-name', 'cat-import-as', 'cat-import-namespace' }

---@param ast LuaParser.Ast
---@param node integer
---@return boolean
local function aliasName(ast, node)
    if ast.kind[node] ~= 'cat-entry-name' then
        return false
    end
    for id, kind in ipairs(ast.kind) do
        if kind == 'cat-alias' then
            local name = ast.first[id]
            if ast.kind[name] == 'cat-attributes' then
                name = ast.next[name]
            end
            if name == node then
                return true
            end
        end
    end
    return false
end

---@alias Feature.Rename.Target { node: integer, name: string, first: integer, last: integer, annotation: boolean, field: boolean }

---@param ast LuaParser.Ast
---@param text string
---@param node integer
---@return Range?
local function keyRange(ast, text, node)
    local key = ast.data[node]
    if type(key) ~= 'string' then return nil end
    local source = ls.feature.sourceNode(ast, text, node)
    local range = source:stringRange(1, #key)
    if range and source:source(range) == key then return range end
end

--- 确认光标在可编辑标识符内，排除运算符和接收者。
---@param scope Scope
---@param ast LuaParser.Ast
---@param text string
---@param offset integer
---@return Feature.Rename.Target?
function M.target(scope, ast, text, offset)
    if guide.unpackFieldAt(ast, offset) then return nil end
    local sources = ls.feature.helper.collectSources(ast, offset)
    for _, node in ipairs(sources) do
        local kind = ast.kind[node]
        if kind == 'string' then
            for _, parent in ipairs(sources) do
                local owner = ast.kind[parent]
                if (navigation.fieldKinds[owner] or owner == 'index') and ast.next[ast.first[parent]] == node
                or owner == 'table-index' and ast.first[parent] == node then
                    local range = keyRange(ast, text, node)
                    if not range or offset < range[1] or offset > range[2] then return nil end
                    return {
                        node = node, name = ast.data[node], first = range[1], last = range[2],
                        annotation = false, field = true,
                    }
                end
            end
        end
        if kind == 'cat-entry-name' and navigation.classFieldOwner(ast, node) then
            local first, last = guide.getRange(ast, node)
            local name = ast.data[node]
            if first <= offset and offset <= last and type(name) == 'string'
            and (scope.vm:getDeclarations('field-write:' .. name) or scope.vm:getDeclarations('method-initializer:' .. name)) then
                return {
                    node = node, name = name, first = first, last = last,
                    annotation = false, field = true,
                }
            end
        end
        if symbols[kind] or aliasName(ast, node) then
            local first, last = guide.getRange(ast, node)
            if kind == 'table-name' or kind == 'class' then
                last = first + #ast.data[node]
            end
            if first <= offset and offset <= last and first < last then
                local name = text:sub(first + 1, last)
                local annotation = kind == 'class' or kind:sub(1, 4) == 'cat-'
                if annotation and not scope.vm:getClassDeclarations(name) and not scope.vm:getAliasDeclarations(name)
                and not scope.vm:getDeclarations('local-type:' .. name) and not scope.vm:getDeclarations('type-import') then
                    return nil
                end
                if kind == 'cat-name' or kind == 'cat-see-name' then
                    local prefix = name:match('^([^.]+)%.')
                    if prefix and scope.vm:getDeclarations('type-import') then
                        for id, tag in ipairs(ast.kind) do
                            if tag == 'cat-import-namespace' and ast.data[id] == prefix then
                                if offset <= first + #prefix then
                                    last, name = first + #prefix, prefix
                                else
                                    first, name = first + #prefix + 1, name:sub(#prefix + 2)
                                end
                                break
                            end
                        end
                    end
                end
                return {
                    node = node, name = name, first = first, last = last, annotation = annotation,
                    field = kind == 'field-name' or kind == 'table-name',
                }
            end
        end
    end
end

---@param ast LuaParser.Ast
---@param name string
---@return table<integer, true>
local function genericUses(ast, name)
    local groups = {}
    for node, group in pairs(ast.annotationGroups) do
        if ast.kind[node] == 'cat-generic' then
            local param = ast.first[node]
            while param do
                if ast.data[ast.first[param]] == name then
                    groups[group] = true
                end
                param = ast.next[param]
            end
        end
    end
    local hidden = {}
    local function visit(node)
        hidden[node] = true
        local child = ast.first[node]
        while child do
            visit(child)
            child = ast.next[child]
        end
    end
    for node, group in pairs(ast.annotationGroups) do
        if groups[group] then
            visit(node)
        end
    end
    return hidden
end

---@param scope Scope
---@param origin Uri
---@param name string
---@param task Task
---@return Location[]
---@async
local function annotations(scope, origin, name, task)
    local selected = scope.vm:getTypeDeclarations(origin, name)
    ---@async
    local function sameBinding(uri)
        local declarations = scope.vm:getTypeDeclarations(uri, name)
        if #declarations ~= #selected then
            return false
        end
        for i, declaration in ipairs(declarations) do
            if declaration.uri ~= selected[i].uri or declaration.node ~= selected[i].node then
                return false
            end
        end
        return true
    end
    local results = {}
    for uri, ast in pairs(scope.vm.files) do
        local document = scope.documents[uri]
        if document and document.text:find(name, 1, true) and sameBinding(uri) then
            local hidden = genericUses(ast, name)
            for node, kind in ipairs(ast.kind) do
                if not hidden[node] and (kind == 'class' or kind == 'cat-name' or kind == 'cat-see-name' or kind == 'cat-entry-name') then
                    local start, finish = guide.getRange(ast, node)
                    if document.text:sub(start + 1, start + #name) == name
                    and (kind == 'class' and ast.data[node] == name or finish == start + #name and kind ~= 'class')
                    and (kind ~= 'cat-entry-name' or aliasName(ast, node)) then
                        results[#results+1] = { uri = uri, range = { start, start + #name } }
                    end
                end
            end
        end
        task:delay()
    end
    return results
end

---@async
---@param scope Scope
---@param uri Uri
---@param ast LuaParser.Ast
---@param offset integer
---@param name string
---@return boolean
local function hasField(scope, uri, ast, offset, name)
    for _, node in ipairs(ls.feature.helper.collectSources(ast, offset)) do
        local kind = ast.kind[node]
        if navigation.fieldKinds[kind] or kind == 'index' then
            local receiver = ast.first[node]
            return receiver and scope.vm:getFieldCompletionNames(uri, receiver)[name] ~= nil or false
        elseif kind == 'cat-entry-name' then
            local owner = navigation.classFieldOwner(ast, node)
            local class = owner and ast.data[owner]
            if type(class) == 'string' then
                local fields = scope.vm:getClassFieldDefinitions(uri, class, name)
                for source, targets in pairs(fields or {}) do
                    local snapshot = assert(scope.vm.files[source])
                    for _, field in ipairs(targets) do
                        if snapshot.data[field] == name then return true end
                    end
                end
            end
        elseif kind == 'table' then
            local field = ast.first[node]
            while field do
                local key = ast.first[field]
                if ast.kind[field] == 'table-name' and ast.data[field] == name
                or ast.kind[field] == 'table-index' and ast.kind[key] == 'string' and ast.data[key] == name then
                    return true
                end
                field = ast.next[field]
            end
            return false
        end
    end
    return false
end

---@param scope Scope
---@param locations Location[]
---@param name string
---@param replacement string
---@return boolean
local function fieldDocs(scope, locations, name, replacement)
    for _, loc in ipairs(locations) do
        local uri = loc.uri
        local ast = scope.vm:getCurrentSnapshot(uri)
        local document = scope.documents[uri]
        if not ast or not document
        or not document:findSnapshotNode(loc.range[1], 'table-name') and not document:findSnapshotNode(loc.range[1], 'table-index') then
            goto continue
        end
        local graph = scope.vm:getBindings(uri)
        local owner = navigation.tableOwner(ast, graph, loc.range[1])
        local class = owner and graph?.classTypes?[owner]
        local group = class and ast.annotationGroups[class]
        if not group then
            goto continue
        end
        for node, id in pairs(ast.annotationGroups) do
            if group == id and ast.kind[node] == 'cat-field' then
                local key = ast.first[ast.first[node]]
                if key and ast.kind[key] == 'cat-entry-name' then
                    if ast.data[key] == replacement then
                        return false
                    end
                    if ast.data[key] == name then
                        locations[#locations+1] = { uri = uri, range = { guide.getRange(ast, key) } }
                    end
                end
            end
        end
        break
        ::continue::
    end
    return true
end

---@param ast LuaParser.Ast
---@param document Document
---@param name string
---@param locations Location[]
local function parameterDocs(ast, document, name, locations)
    local declaration
    for _, loc in ipairs(locations) do
        if loc.uri == document.file.uri then
            declaration = document:findSnapshotNode(loc.range[1], 'param', ast)
            if declaration then
                break
            end
        end
    end
    if not declaration then
        return
    end
    local at = guide.getRange(ast, declaration)
    local converter = document.positionConverter
    local row
    for _, node in ipairs(ls.feature.helper.collectSources(ast, at)) do
        if ast.kind[node] == 'function' then
            row = converter:offsetToPosition((guide.getRange(ast, node)))
            break
        end
    end
    if not row then
        return
    end
    local above = {}
    for node, group in pairs(ast.annotationGroups) do
        local _, finish = guide.getRange(ast, node)
        if converter:offsetToPosition(finish) == row - 1 then
            above[group] = true
        end
    end
    for node, group in pairs(ast.annotationGroups) do
        if above[group] and ast.kind[node] == 'cat-param' then
            local key = ast.first[ast.first[node]]
            if key and ast.data[key] == name then
                locations[#locations+1] = { uri = document.file.uri, range = { guide.getRange(ast, key) } }
            end
        end
    end
end

---@async
---@param scope Scope
---@param uri Uri
---@param target Feature.Rename.Target
---@param replacement string
---@param task Task
---@return Location[]?
local function importedAnnotations(scope, uri, target, replacement, task)
    local vm = scope.vm
    local ast = assert(vm.files[uri])
    local imports = vm.fileDeclarations[uri]?['type-import']
    local kind = ast.kind[target.node]
    local name = target.name
    if imports and kind ~= 'cat-import-name' and kind ~= 'class' and kind ~= 'cat-entry-name' then
        local declaration, namespace
        for _, node in ipairs(imports) do
            local item = ast.first[node]
            while item do
                local alias = ast.first[item]
                if ast.kind[item] == 'cat-import-namespace' and ast.data[item] == name then
                    declaration, namespace = item, true
                elseif alias and ast.data[alias] == name then
                    declaration = alias
                end
                if ast.data[item] == replacement or ast.data[alias] == replacement then return nil end
                item = ast.next[item]
            end
        end
        if declaration then
            if replacement:find('.', 1, true) or #vm:getTypeDeclarations(uri, replacement) > 0 then return nil end
            local results = { { uri = uri, range = { guide.getRange(ast, declaration) } } }
            local hidden = genericUses(ast, name)
            for node, tag in ipairs(ast.kind) do
                if not hidden[node] and (tag == 'cat-name' or tag == 'cat-see-name') then
                    local spelling = ast.data[node]
                    if namespace and spelling:sub(1, #name + 1) == name .. '.'
                    or not namespace and spelling == name then
                        local start = guide.getRange(ast, node)
                        results[#results+1] = { uri = uri, range = { start, start + #name } }
                    end
                end
            end
            return results
        end
    end
    if kind ~= 'cat-import-name' and #vm:getTypeDeclarations(uri, ast.data[target.node]) == 0 then return nil end
    local results = {}
    local references = require 'vm.type-references'
    local complete = references(vm, uri, target.node, true, function (file, view, node, prefix, alias)
        if alias then return end
        local start = guide.getRange(view, node)
        results[#results+1] = { uri = file, range = { start + (prefix or 0), start + #view.data[node] } }
    end, function ()
        task:delay()
        return true
    end)
    if not complete then return nil end
    for _, loc in ipairs(results) do
        if #vm:getTypeDeclarations(loc.uri, replacement) > 0 then return nil end
    end
    return results
end

--- 收集相同绑定的编辑，遇到遮蔽、重名或过期快照时整体放弃。
---@async
---@param scope Scope
---@param uri Uri
---@param target Feature.Rename.Target
---@param name string
---@param task Task
---@return Location[]?
function M.locations(scope, uri, target, name, task)
    local version = scope.config:get(uri, 'Lua.runtime.version')
    local unicodeName = scope.config:get(uri, 'Lua.runtime.unicodeName')
    local locations
    local ast = scope.vm:getCurrentSnapshot(uri)
    if ast?.environment and not target.annotation then
        local graph = scope.vm:getBindings(uri)
        if graph?.definitions[target.node] == ast.environment
        or graph?.environmentBindings[target.node] == ast.environment then
            return nil
        end
        if target.field then
            for _, node in ipairs(ls.feature.helper.collectSources(ast, target.first)) do
                local receiver = ast.first[node]
                if receiver and ast.next[receiver] == target.node
                and graph?.definitions[receiver] == ast.environment then
                    return nil
                end
            end
        end
    end
    if target.annotation then
        for part in (name .. '.'):gmatch('(.-)%.') do
            if not identifier.valid(part, version, unicodeName) then
                return nil
            end
        end
        if scope.vm:getAliasDeclarations(name) or scope.vm:getClassDeclarations(name) then
            return nil
        end
        if scope.vm:getDeclarations('type-import') or scope.vm:getDeclarations('local-type:' .. target.name) then
            locations = importedAnnotations(scope, uri, target, name, task)
            if not locations then return nil end
        else
            locations = annotations(scope, uri, target.name, task)
        end
    else
        if not identifier.valid(name, version, unicodeName) then
            return nil
        end
        locations = ls.feature.helper.renameReferences(scope, uri, target.first)
        local document = scope.documents[uri]
        if target.field then
            local count = #locations
            if not fieldDocs(scope, locations, target.name, name) then return nil end
            if #locations ~= count then
                locations = ls.feature.helper.organizeResultsByRange(locations)
            end
        end
        if not target.field and document and document.ast then
            parameterDocs(document.ast, document, target.name, locations)
        end
        if scope.vm:getDeclarations('global:' .. target.name) and scope.vm:getDeclarations('global:' .. name) then
            return nil
        end
    end
    local selected = false
    for _, loc in ipairs(locations) do
        local other = scope.documents[loc.uri]
        local ast = scope.vm:getCurrentSnapshot(loc.uri)
        if not other or not ast or scope:testUri(loc.uri) ~= 'workspace' and scope:findRoot(loc.uri)?.kind ~= 'shared' then
            return nil
        end
        local first, last = loc.range[1], loc.range[2]
        if ast.unpackings and guide.unpackFieldAt(ast, first) then return nil end
        if other.text:sub(first + 1, last) ~= target.name then
            if not target.field then return nil end
            local node = other:findSnapshotNode(first, 'string', ast)
            if not node or ast.data[node] ~= target.name then return nil end
            local start, finish = guide.getRange(ast, node)
            if start ~= first or finish ~= last then return nil end
            local range = keyRange(ast, other.text, node)
            if not range then return nil end
            loc.range = range
            first = range[1]
        end
        if loc.uri == uri and first == target.first then
            selected = true
        end
        if target.field then
            if hasField(scope, loc.uri, ast, first, name) then
                return nil
            end
        elseif not target.annotation and scope.vm:getVisibleLocals(loc.uri, first)[name] then
            return nil
        end
    end
    return selected and locations or nil
end
