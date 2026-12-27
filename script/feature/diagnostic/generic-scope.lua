local guide = require 'parser.guide'
local blockScope = require 'feature.diagnostic.block-scope'
local generic = require 'vm.generic'

---@param ast LuaParser.Ast
---@param group? integer
---@param names? table<string, true>
---@return table<string, true>?
local function parameters(ast, group, names)
    if ast.kind[group] ~= 'cat-generics' and ast.kind[group] ~= 'cat-generic' then return names end
    local entry = ast.first[group]
    while entry and ast.kind[entry] == 'cat-type-parameter' do
        local key = ast.first[entry]
        if ast.kind[key] == 'cat-entry-name' then
            names = names or {}
            names[ast.data[key]] = true
        end
        entry = ast.next[entry]
    end
    return names
end

---@async
---@param param Feature.Diagnostic.Param
---@return async fun(name: string, node: integer): boolean
local function build(param)
    local vm, uri, ast = param.scope.vm, param.uri, param.ast
    local graph = assert(vm:getBindings(uri))
    local parents, declarations, groups, owners = {}, {}, {}, {}
    local checkpoint = ls.await.step(500)
    local assigned = {}
    for target, write in pairs(graph.fieldWritesByNode) do
        checkpoint()
        if ast.kind[write.initializer] == 'function' then
            assigned[write.initializer] = ast.first[target]
        end
    end
    if param.nodes['cat-type-parameter'] then
        for _, node in ipairs(param.nodes['cat-generic'] or {}) do
            checkpoint()
            local group = ast.annotationGroups[node]
            if group then groups[group] = parameters(ast, node, groups[group]) end
        end
        for _, class in ipairs(param.nodes['class'] or {}) do
            checkpoint()
            local group = ast.annotationGroups[class]
            local member = ast.next[class]
            while group and member and ast.annotationGroups[member] == group do
                checkpoint()
                local kind = ast.kind[member]
                if kind == 'class' or kind == 'cat-declareclass' then break end
                if kind == 'cat-field' or kind == 'cat-operator' or kind == 'cat-overload' then
                    owners[member] = class
                end
                member = ast.next[member]
            end
        end
        for literal, binding in pairs(graph.tableClassBindings) do
            checkpoint()
            local field = ast.first[literal]
            while field do
                checkpoint()
                local annotations = ast.tableFieldAnnotations[field]
                if annotations then
                    for _, annotation in ipairs(annotations) do
                        owners[annotation] = graph.classTypes[binding]
                    end
                end
                field = ast.next[field]
            end
        end
    elseif not next(graph.methodOwners) and not next(assigned) then
        return function () return false end
    end
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'class' or kind:sub(1, 4) == 'cat-' then
            local child = ast.first[node]
            while child do
                parents[child] = node
                if ast.kind[child] == 'cat-generics' then
                    declarations[node] = parameters(ast, child)
                end
                child = ast.next[child]
            end
        end
    end
    local methods, bodies = {}, {}
    for fn in pairs(graph.functionParents) do
        checkpoint()
        local group = ast.annotationGroups[graph.signatures[fn]]
        local receiver = graph.methodOwners[fn] or assigned[fn]
        if receiver and group then methods[group] = receiver end
        if receiver or groups[group] then
            local body = ast.next[ast.first[fn]]
            if body then bodies[body] = fn end
        end
    end
    local blocks = next(bodies) and blockScope.get(param)
    ---@type table<integer, table<string, true>|false>
    local receivers = {}
    ---@async
    ---@param receiver? integer
    ---@param name string
    ---@return boolean
    local function methodGeneric(receiver, name)
        if not receiver then return false end
        local names = receivers[receiver]
        if names == nil then
            local source, class = vm:getClassTypeDeclaration(uri, receiver)
            if source and class then
                local target = assert(vm.files[source])
                names = parameters(target, generic.declarationBody(target, class))
            end
            receivers[receiver] = names or false
        end
        return names and names[name] or false
    end
    return function (name, node) ---@async
        local owner = node
        while owner do
            if declarations[owner]?[name] or declarations[owners[owner]]?[name] then return true end
            local group = ast.annotationGroups[owner]
            if group then
                if groups[group]?[name] or methodGeneric(methods[group], name) then return true end
                break
            end
            owner = parents[owner]
        end
        if not blocks then return false end
        local block = blockScope.ownerOf(blocks, guide.getRange(ast, node))
        while block do
            local fn = bodies[block]
            if fn and (groups[ast.annotationGroups[graph.signatures[fn]]]?[name]
                    or methodGeneric(graph.methodOwners[fn] or assigned[fn], name)) then return true end
            block = blocks.parent[block]
        end
        return false
    end
end

--- 首次查询泛型名时建立本轮诊断的注解及方法作用域索引。
---@param param Feature.Diagnostic.Param
---@return async fun(name: string, node: integer): boolean
local function genericScope(param)
    local lookup
    return function (name, node) ---@async
        lookup = lookup or build(param)
        return lookup(name, node)
    end
end

return genericScope
