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

--- 从类型名查找同一可见声明集合下的引用，也支持尚无声明的名称。
---@param vm VM
---@param uri Uri
---@param node integer
---@param includeDeclaration boolean
---@return table<Uri, integer[]>?
local function references(vm, uri, node, includeDeclaration)
    local ast = assert(vm.files[uri])
    local name = ast.data[node]
    if type(name) ~= 'string' then return nil end
    local hidden = hiddenNodes(ast, name)
    if hidden[node] then return nil end
    local selected = vm:getTypeDeclarations(uri, name)
    local result = {}
    local declared = false
    for _, item in ipairs(selected) do
        local source = assert(vm.files[item.uri])
        local id = nameNode(source, item.node)
        if item.uri == uri and id == node then declared = true end
        if includeDeclaration and id and source.data[id] == name then
            local list = result[item.uri] or {}
            list[#list+1] = id
            result[item.uri] = list
        end
    end
    if not declared and ast.kind[node] ~= 'cat-name' and ast.kind[node] ~= 'cat-see-name' then return nil end
    for source, candidates in pairs(vm:getDeclarations('type-use:' .. name) or {}) do
        if sameBinding(selected, vm:getTypeDeclarations(source, name)) then
            local list = result[source] or {}
            local excluded = source == uri and hidden or hiddenNodes(assert(vm.files[source]), name)
            for _, id in ipairs(candidates) do
                if not excluded[id] then list[#list+1] = id end
            end
            result[source] = list
        end
    end
    return result
end

return references
