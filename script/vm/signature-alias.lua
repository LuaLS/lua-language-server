---@type VM.AnnotationHelpers
local annotation = require 'vm.annotation'
---@class VM.SignatureInference
local Inference = Class 'VM.SignatureInference'

---@param scope VM.SignatureInferenceScope
---@param nodeId integer
---@param actual? VM.Value
---@param tableLiteral true?
---@param side? VM.CallbackSlot
---@return boolean complete
function Inference:inferGenericAliasArgument(scope, nodeId, actual, tableLiteral, side)
    local vm = self.vm
    local ast = assert(vm.files[scope.uri])
    local nameNode = ast.first[nodeId]
    if not nameNode or ast.kind[nameNode] ~= 'cat-name' then
        return false
    end
    local argumentNodes = {}
    local argument = ast.next[nameNode]
    while argument do
        argumentNodes[#argumentNodes+1] = argument
        argument = ast.next[argument]
    end
    local aliases = annotation.genericAliasDeclarations(vm, scope.uri, ast.data[nameNode], #argumentNodes)
    if not aliases then
        return false
    end
    for _, alias in ipairs(aliases) do
        if #alias.parameters ~= #argumentNodes then
            return false
        end
    end
    for _, alias in ipairs(aliases) do
        local declaration = alias.declaration
        local aliasAst = assert(vm.files[declaration.uri])
        local _, body = annotation.genericAliasBody(aliasAst, declaration.node)
        if not body then
            return false
        end
        local aliasScope = {
            uri = declaration.uri,
            generics = {},
            parent = scope,
            forwardings = {},
        }
        for name, value in pairs(scope.generics) do
            aliasScope.generics[name] = value
        end
        for index, parameter in ipairs(alias.parameters) do
            aliasScope.generics[parameter] = true
            aliasScope.forwardings[parameter] = {
                scope = scope,
                node = argumentNodes[index],
            }
        end
        local key = '{}:{}' % { declaration.uri, declaration.node }
        if self.aliasPath[key] then
            return false
        end
        self.aliasPath[key] = true
        local complete = self:inferCompoundArgument(aliasScope, body, actual, tableLiteral, side)
        self.aliasPath[key] = nil
        if not complete then
            return false
        end
    end
    return true
end
