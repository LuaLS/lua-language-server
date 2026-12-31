---@class VM
local VM = Class 'VM'

---@alias VM.ReturnExitProofs table<VM.ReturnFlow, boolean>

---@type fun(vm: VM, uri: Uri, flow: VM.ReturnFlow, proofs: VM.ReturnExitProofs, depth: integer): boolean
local terminatesFallthrough

---@async
---@param vm VM
---@param signature VM.Signature
---@param proofs VM.ReturnExitProofs
---@param depth integer
---@return boolean
local function noReturnFunction(vm, signature, proofs, depth)
    if signature.noReturn then
        return true
    end
    local uri, node = signature.uri, signature.node
    if not uri or not node or depth == 0 then
        return false
    end
    local flow = vm:getNodeGraph(uri, node)?.returnFlows[node]
    return flow ~= nil and #flow.returns == 0 and terminatesFallthrough(vm, uri, flow, proofs, depth - 1)
end

---@async
---@param vm VM
---@param value? VM.Value
---@param proofs VM.ReturnExitProofs
---@param depth integer
---@return boolean
local function noReturnSignature(vm, value, proofs, depth)
    if ls.vm.isSignature(value) then
        return noReturnFunction(vm, value, proofs, depth)
    end
    if ls.vm.isOverloadSet(value) then
        for _, signature in ipairs(value.signatures) do
            if not noReturnFunction(vm, signature, proofs, depth) then
                return false
            end
        end
        return #value.signatures > 0
    end
    return false
end

---@async
terminatesFallthrough = function (vm, uri, flow, proofs, depth)
    if not flow.fallsThrough then
        return true
    end
    local known = proofs[flow]
    if known ~= nil then
        return known
    end
    proofs[flow] = false
    local ast = vm.files[uri]
    local calls = flow.fallthroughCalls
    if not ast or not calls or #calls == 0 then
        return false
    end
    for _, call in ipairs(calls) do
        local callee = assert(ast.first[call])
        local value, complete = vm:evaluate(uri, callee)
        if not complete or not noReturnSignature(vm, value, proofs, depth) then
            return false
        end
    end
    proofs[flow] = true
    return true
end

--- 复核守卫调用的所有签名是否都不返回。
---@async
---@param vm VM
---@param uri Uri
---@param call integer
---@return boolean
function ls.vm.isTerminalCall(vm, uri, call)
    local ast = assert(vm.files[uri])
    local callee, complete = vm:evaluate(uri, assert(ast.first[call]))
    return complete and noReturnSignature(vm, callee, {}, 32)
end

--- 判断函数是否可能落空，使用调用点的签名复核落空路径。
---@async
---@param uri Uri
---@param node integer
---@return boolean
function VM:canFallThrough(uri, node)
    local flow = self:getNodeGraph(uri, node)?.returnFlows[node]
    return not flow or not terminatesFallthrough(self, uri, flow, {}, 32)
end
