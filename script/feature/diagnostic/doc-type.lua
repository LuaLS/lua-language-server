local M = {}

--- 收集文件中声明的类名与别名。
---@param ast LuaParser.Ast
---@return table<string, true>
function M.fileTypes(ast)
    local types = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'class' then
            types[ast.data[node]] = true
        elseif kind == 'cat-alias' then
            local name = ast.first[node]
            if ast.kind[name] == 'cat-entry-name' then
                types[ast.data[name]] = true
            end
        end
    end
    return types
end

--- 收集类声明的基础类型表达式。
---@param ast LuaParser.Ast
---@param classNode integer
---@return integer[]
function M.classBases(ast, classNode)
    local bases = {}
    local child = ast.first[classNode]
    while child do
        local kind = ast.kind[child]
        if kind ~= 'cat-attributes' and kind ~= 'cat-generics' then
            bases[#bases+1] = child
        end
        child = ast.next[child]
    end
    return bases
end

--- 判断类型名是否已定义为基础类型、文件类型或已声明的类/别名。
---@param vm VM
---@param uri Uri
---@param types table<string, true>
---@param name string
---@return boolean
function M.isDefined(vm, uri, types, name)
    if ls.vm.isBasicType(name) then
        return true
    end
    if types[name] then
        return true
    end
    local graph = vm:getGraph(uri)
    if graph and graph.localTypes[name] then
        return true
    end
    if vm:getClassDeclarations(name) or vm:getAliasDeclarations(name) then
        return true
    end
    return false
end

return M
