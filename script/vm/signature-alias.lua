---@type VM.AnnotationHelpers
local annotation = require 'vm.annotation'
---@class VM.SignatureInference
local Inference = Class 'VM.SignatureInference'

--- 显式实参在使用点反推，默认表达式只能引用声明中位于它前面的形参。
---@param scope VM.SignatureInferenceScope
---@param uri Uri
---@param parameters string[]
---@param defaults? table<integer, integer>
---@param arguments integer[]
---@return VM.SignatureInferenceScope?
function Inference:genericArgumentScope(scope, uri, parameters, defaults, arguments)
    if #arguments > #parameters then
        return nil
    end
    local target = { uri = uri, generics = {}, forwardings = {} }
    for index, parameter in ipairs(parameters) do
        local node = arguments[index]
        local source = scope
        if not node then
            node = defaults?[index]
            if not node then
                return nil
            end
            source = target
            -- 先固定默认值可见的映射，再加入当前参数，避免自引用递归。
            target = { uri = uri, generics = {}, forwardings = {} }
            for name, forwarding in pairs(source.forwardings) do
                target.generics[name] = true
                target.forwardings[name] = forwarding
            end
        end
        target.generics[parameter] = true
        target.forwardings[parameter] = { scope = source, node = node }
    end
    return target
end

---@async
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
    if not aliases then return false end
    if #aliases > 1 or aliases[1].constraints then
        local arguments = { n = #argumentNodes }
        for index, node in ipairs(argumentNodes) do
            local value, complete = ls.vm.evaluateType(vm, scope.uri, node, nil, scope.bindings)
            if not complete then return false end
            arguments[index] = value
        end
        aliases = annotation.filterAliases(vm, aliases, arguments)
        if not aliases then return false end
    end
    for _, alias in ipairs(aliases) do
        local declaration = alias.declaration
        local aliasAst = assert(vm.files[declaration.uri])
        local _, body = annotation.genericAliasBody(aliasAst, declaration.node)
        if not body then
            return false
        end
        local aliasScope = self:genericArgumentScope(scope, declaration.uri, alias.parameters, alias.defaults, argumentNodes)
        if not aliasScope then
            return false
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
