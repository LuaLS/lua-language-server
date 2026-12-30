local valueCache = require 'vm.value-cache'
---@alias VM.OptionalStep { value?: VM.Value, skipped?: VM.Value, hasValue: boolean }
---@alias VM.OptionalSteps table<Uri, table<integer, VM.OptionalStep>>

--- 记录连续后缀仍需计算的值，区分短路和正常返回的假值。
---@param context VM.Evaluation
---@param uri Uri
---@param node integer
---@param value? VM.Value
---@param hasValue boolean
---@param skipped? VM.Value
function ls.vm.recordOptionalStep(context, uri, node, value, hasValue, skipped)
    local owner = context.fieldQuery or context.cache
    owner.optionalSteps = owner.optionalSteps or {}
    local steps = owner.optionalSteps[uri]
    if not steps then
        steps = {}
        owner.optionalSteps[uri] = steps
    end
    steps[node] = { value = value, hasValue = hasValue, skipped = skipped }
end

---@param active VM.Union
---@param skipped VM.Union
---@param member? VM.Value
local function splitMember(active, skipped, member)
    if ls.vm.isNilMember(member) or ls.vm.speculativeBase(member) == false then
        skipped:add(member)
        return
    end
    local kind = ls.vm.asType(member)?.type
    if kind == 'boolean' then
        if ls.vm.isSpeculative(member) then
            active:add(ls.vm.speculate(true))
            skipped:add(ls.vm.speculate(false))
        else
            active:add(true)
            skipped:add(false)
        end
        return
    end
    active:add(member)
    if kind == 'any' then
        skipped:add(false)
        skipped:add(nil)
    end
end

--- 分离当前后缀的接收者和已短路的分支，普通后缀只继承前一步的短路。
---@async
---@param vm VM
---@param uri Uri
---@param receiver? integer
---@param value? VM.Value
---@param guarded boolean
---@param query? VM.FieldQuery
---@return VM.Value? active
---@return boolean hasValue
---@return boolean hasSkipped
---@return boolean complete
---@return VM.Value? skipped
function ls.vm.splitChain(vm, uri, receiver, value, guarded, query)
    if not receiver then return nil, false, false, false end
    if not vm.files[uri]?.optionalChainFalsy then
        return ls.vm.splitOptional(value)
    end
    local owner = query or valueCache.current(vm)
    local previous = owner.optionalSteps?[uri]?[receiver]
    if previous then
        if not previous.hasValue then
            return nil, false, true, true, previous.skipped
        end
        value = previous.value
    end
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then return nil, false, false, false end
    if not guarded then
        return expanded, true, previous ~= nil, true, previous?.skipped
    end
    local active = ls.vm.createUnion()
    local skipped = ls.vm.createUnion()
    if previous then skipped:add(previous.skipped) end
    local union = ls.vm.asUnion(expanded)
    if union then
        active.speculative = union.speculative
        for _, member in union:each() do
            splitMember(active, skipped, member)
        end
    else
        splitMember(active, skipped, expanded)
    end
    return active:result(), active.n > 0, skipped.n > 0, true, skipped:result()
end
