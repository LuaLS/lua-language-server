local snapshots = require 'parser.shared-snapshot'

local function sameBinding(left, right)
    if #left ~= #right then return false end
    for i, item in ipairs(left) do
        if item.node ~= right[i].node or item.uri ~= right[i].uri then return false end
    end
    return true
end

local function nameNode(ast, node)
    if ast.kind[node] == 'cat-alias' then
        local first = ast.first[node]
        if ast.kind[first] == 'cat-attributes' then first = ast.next[first] end
        return first
    end
    return node
end

local function hiddenNodes(ast, name)
    local groups = {}
    for node, group in pairs(ast.annotationGroups) do
        local params = ast.kind[node] == 'cat-generic' and node or ast.first[node]
        while params do
            if ast.kind[params] == 'cat-generics' or params == node then
                local child = ast.first[params]
                while child do
                    if ast.data[ast.first[child]] == name then groups[group] = true end
                    child = ast.next[child]
                end
                break
            end
            params = ast.next[params]
        end
    end
    local hidden = {}
    if not next(groups) then return hidden end
    local function mark(node)
        if ast.data[node] == name then hidden[node] = true end
        local child = ast.first[node]
        while child do
            mark(child)
            child = ast.next[child]
        end
    end
    for node, group in pairs(ast.annotationGroups) do
        if groups[group] then mark(node) end
    end
    return hidden
end

--- 按可见声明和泛型作用域筛选引用。候选文件的只读视图仅在访问回调内有效。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param includeDeclaration boolean
---@param visit fun(uri: Uri, ast: LuaParser.Ast, node: integer, prefix?: integer, alias?: boolean)
---@param checkpoint? async fun(): boolean
---@return boolean complete
local function references(vm, uri, node, includeDeclaration, visit, checkpoint)
    local ast = assert(vm.files[uri])
    local name = ast.data[node]
    if type(name) ~= 'string' then return true end
    local hidden = hiddenNodes(ast, name)
    if hidden[node] then return true end
    local selected
    local importItem = ast.kind[node] == 'cat-import-name' or ast.kind[node] == 'cat-import-as'
    if importItem then
        local origin, item = vm:findTypeImportNode(uri, node)
        if not origin or not item then return true end
        selected = vm:getImportedDeclarations(uri, origin, ast.data[item], true)
    else
        selected = vm:getTypeDeclarations(uri, name)
    end
    if not importItem and ast.kind[node] ~= 'cat-name' and ast.kind[node] ~= 'cat-see-name' then
        local declared = false
        for _, item in ipairs(selected) do
            if item.uri == uri and nameNode(ast, item.node) == node then
                declared = true
                break
            end
        end
        if not declared then return true end
    end
    if not selected[1] and importItem then return true end
    name = selected[1]?.originalName or name
    if includeDeclaration then
        for _, item in ipairs(selected) do
            local source = snapshots.inspect(assert(vm.files[item.uri]))
            local id = nameNode(source, item.node)
            if id and source.data[id] == name then
                visit(item.uri, source, id)
            end
            if checkpoint and not checkpoint() then return false end
        end
    end
    for source, candidates in pairs(vm:getDeclarations('type-use:' .. name) or {}) do
        if sameBinding(selected, vm:getTypeDeclarations(source, name)) then
            local view = snapshots.inspect(assert(vm.files[source]))
            local excluded = source == uri and hidden or hiddenNodes(view, name)
            for _, id in ipairs(candidates) do
                if not excluded[id] then visit(source, view, id) end
            end
        end
        if checkpoint and not checkpoint() then return false end
    end
    if not selected[1] then return true end
    for source, imports in pairs(vm:getDeclarations('type-import') or {}) do
        local view = snapshots.inspect(assert(vm.files[source]))
        for _, id in ipairs(imports) do
            local origin = vm:getTypeImport(source, id)
            local item = origin.first
            while item do
                local kind = view.kind[item]
                local namespace = kind == 'cat-import-namespace'
                if namespace or kind == 'cat-import-name' and view.data[item] == name then
                    local alias = view.first[item]
                    local used = namespace and view.data[item] .. '.' .. name or view.data[alias]
                    if not namespace and sameBinding(selected, vm:getImportedDeclarations(source, origin, name, true)) then
                        visit(source, view, item)
                        if alias and includeDeclaration then visit(source, view, alias, 0, true) end
                    end
                    local candidates = used and vm.fileDeclarations[source]['type-use:' .. used]
                    if candidates and used ~= name and sameBinding(selected, vm:getTypeDeclarations(source, used)) then
                        local excluded = hiddenNodes(view, used)
                        for _, candidate in ipairs(candidates) do
                            if not excluded[candidate] then
                                visit(source, view, candidate, namespace and #used - #name or 0, alias ~= nil)
                            end
                        end
                    end
                end
                item = view.next[item]
            end
        end
        if checkpoint and not checkpoint() then return false end
    end
    return true
end

return references
