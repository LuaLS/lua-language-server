---@alias VM.SignatureInferCompound fun(vm: VM, uri: Uri, nodeId: integer, generics: table<string, true|integer>, actual: VM.Value?, tableLiteral: true?, addCandidate: VM.AddCandidate, side: VM.CallbackSlot?): boolean

--- 从泛型别名定义体反推调用方的泛型实参。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.AstSnapshot
---@param nameNode integer
---@param generics table<string, true|integer>
---@param actual? VM.Value
---@param tableLiteral true?
---@param addCandidate VM.AddCandidate
---@param side? VM.CallbackSlot
---@param infer VM.SignatureInferCompound
---@return boolean complete
function ls.vm.inferGenericAliasArgument(vm, uri, ast, nameNode, generics, actual, tableLiteral, addCandidate, side, infer)
    local aliases = ls.vm.genericAliasDeclarations(vm, uri, ast.data[nameNode])
    if not aliases then
        return false
    end
    local argumentNodes = {}
    local argument = ast.next[nameNode]
    while argument do
        argumentNodes[#argumentNodes+1] = argument
        argument = ast.next[argument]
    end
    for _, alias in ipairs(aliases) do
        if #alias.parameters ~= #argumentNodes then
            return false
        end
    end
    for _, alias in ipairs(aliases) do
        local declaration = alias.declaration
        local aliasAst = assert(vm.files[declaration.uri])
        local _, body = ls.vm.genericAliasBody(aliasAst, declaration.node)
        if not body then
            return false
        end
        local aliasGenerics, parameterNodes = {}, {}
        for name, value in pairs(generics) do
            aliasGenerics[name] = value
        end
        for index, parameter in ipairs(alias.parameters) do
            aliasGenerics[parameter] = true
            parameterNodes[parameter] = argumentNodes[index]
        end
        ---@param name string
        ---@param candidate? VM.Value
        ---@param candidateSide? VM.CallbackSlot
        ---@return boolean complete
        local function addAliasCandidate(name, candidate, candidateSide)
            local parameterNode = parameterNodes[name]
            if parameterNode then
                return infer(vm, uri, parameterNode, generics, candidate, nil, addCandidate, candidateSide)
            end
            return addCandidate(name, candidate, candidateSide)
        end
        if not infer(vm, declaration.uri, body, aliasGenerics, actual, tableLiteral, addAliasCandidate, side) then
            return false
        end
    end
    return true
end
