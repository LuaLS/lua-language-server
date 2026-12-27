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

--- 取父类的名称节点，把泛型实参留给普通类型名检查。
---@param ast LuaParser.Ast
---@param node integer
---@return integer?
function M.baseName(ast, node)
    while ast.kind[node] == 'cat-paren' or ast.kind[node] == 'cat-generic' do
        node = ast.first[node]
    end
    if ast.kind[node] == 'cat-name' then return node end
end

--- 判断类型名是否已定义为基础类型、文件类型或已声明的类/别名。
---@async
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
    return #vm:getTypeDeclarations(uri, name) > 0
end

return M
