---@class VM.SignatureInferenceScope
---@field uri Uri
---@field generics table<string, true|integer>
---@field parent? VM.SignatureInferenceScope
---@field forwardings? table<string, { scope: VM.SignatureInferenceScope, node: integer }>

---@class VM.SignatureInference
---@field vm VM
---@field signature VM.Signature
---@field scope VM.SignatureInferenceScope
---@field bindings table<string, VM.ValuePack?>
---@field packs table<string, VM.ValuePack?>
---@field callbackInputs table<string, VM.ValuePack?>
---@field callbackOutputs table<string, VM.Union>
---@field constraints table<string, VM.ValuePack?>
---@field sameArgumentType fun(self: VM.SignatureInference, left: VM.Value?, right: VM.Value?): boolean
---@field literalFamily fun(self: VM.SignatureInference, value: VM.Value?): string?
---@field usesGeneric fun(self: VM.SignatureInference, scope: VM.SignatureInferenceScope, nodeId: integer): boolean
---@field inferCompoundArgument fun(self: VM.SignatureInference, scope: VM.SignatureInferenceScope, nodeId: integer, actual: VM.Value?, tableLiteral: true?, side: VM.CallbackSlot?): boolean
---@field addCandidate fun(self: VM.SignatureInference, scope: VM.SignatureInferenceScope, name: string, actual: VM.Value?, side: VM.CallbackSlot?): boolean
---@field inferTypeArguments fun(self: VM.SignatureInference, arguments: VM.ValuePack, tableLiterals: table<integer, true?>): table<string, VM.ValuePack?>?, table<string, VM.ValuePack?>?
---@field inferIndexedTableLiteral fun(self: VM.SignatureInference, scope: VM.SignatureInferenceScope, indexFields: VM.IndexFieldNode[], actual: VM.Value?, side: VM.CallbackSlot?): boolean
---@field inferGenericAliasArgument fun(self: VM.SignatureInference, scope: VM.SignatureInferenceScope, nodeId: integer, actual: VM.Value?, tableLiteral: true?, side: VM.CallbackSlot?): boolean
local Inference = Class 'VM.SignatureInference'

---@param vm VM
---@param signature VM.Signature
function Inference:__init(vm, signature)
    self.vm = vm
    self.signature = signature
    self.scope = {
        uri = assert(signature.uri),
        generics = signature.generics,
    }
    self.bindings = {}
    self.packs = {}
    self.callbackInputs = {}
    self.callbackOutputs = {}
    self.constraints = {}
end

---@param left? VM.Value
---@param right? VM.Value
---@return boolean
function Inference:sameArgumentType(left, right)
    if ls.vm.sameTypeMember(left, right) then
        return true
    end
    local leftUnion, rightUnion = ls.vm.asUnion(left), ls.vm.asUnion(right)
    if not leftUnion or not rightUnion or leftUnion.n ~= rightUnion.n then
        return false
    end
    for _, member in leftUnion:each() do
        local found = false
        for _, candidate in rightUnion:each() do
            if ls.vm.sameTypeMember(member, candidate) then
                found = true
                break
            end
        end
        if not found then
            return false
        end
    end
    return true
end

---@param value? VM.Value
---@return string?
function Inference:literalFamily(value)
    local union = ls.vm.asUnion(value)
    if union then
        local family = self:literalFamily(union[1])
        if not family then
            return nil
        end
        for index = 2, union.n do
            if self:literalFamily(union[index]) ~= family then
                return nil
            end
        end
        return family
    end
    local kind = type(value)
    if kind == 'number' then
        return math.type(value)
    end
    if kind == 'string' or kind == 'boolean' then
        return kind
    end
end
