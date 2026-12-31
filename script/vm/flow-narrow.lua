local comparisonFlow = require 'vm.flow-comparison'
local masks = require 'vm.flow-mask'

local truthy = masks.truthy
local falseBit = masks.falseBit
local nilBit = masks.nilBit
local openRead = masks.openRead
local nonNil = masks.nonNil
local falsy = masks.falsy
local all = masks.all

---@param value? VM.Value
---@param fact integer
---@param keepSpeculative? boolean
---@return VM.Value? value
---@return boolean matches
local function narrowMember(value, fact, keepSpeculative)
    local allowed = fact & all
    if ls.vm.isSpeculative(value) then
        local base = ls.vm.speculativeBase(value)
        local narrowed, matches = narrowMember(base, fact)
        if not matches then return value, false end
        if not keepSpeculative and (allowed == nilBit or allowed == falseBit
        or allowed == falsy and (base == nil or base == false)) then
            return narrowed, true
        end
        if narrowed ~= base then return ls.vm.speculate(narrowed), true end
        return value, true
    end
    local name = ls.vm.asType(value)?.type
    if name == 'any' or name == 'unknown' then
        if name == 'unknown' then
            allowed = allowed & nonNil
        end
        if allowed == truthy and fact & openRead ~= 0 then
            local narrowed = ls.vm.createType('truly')
            narrowed.truthyOrigin = name
            return narrowed, true
        end
        if allowed == falsy then
            return ls.vm.falsyValue(), true
        end
        if allowed == falseBit then
            return false, true
        end
        if allowed == nilBit then
            return nil, true
        end
        return value, allowed ~= 0
    end
    if name == 'boolean' then
        allowed = allowed & nonNil
        if allowed == truthy then
            return true, true
        end
        if allowed == falseBit then
            return false, true
        end
        return value, allowed ~= 0
    end
    local mask = value == nil and nilBit or value == false and falseBit or truthy
    return value, name ~= 'never' and allowed & mask ~= 0
end

---@param value? VM.Value
---@param fact integer
---@param keepSpeculative? boolean
---@return VM.Value? narrowed
---@return boolean matches
local function filterExpandedValue(value, fact, keepSpeculative)
    local members = ls.vm.asUnion(value)
    if not members then
        local result, matches = narrowMember(value, fact, keepSpeculative)
        if not matches and ls.vm.isSpeculative(value) then
            result, matches = narrowMember(ls.vm.typeValue('any'), fact)
            if keepSpeculative then result = ls.vm.speculate(result) end
        end
        return result, matches
    end
    local retained = ls.vm.createUnion()
    local changed = false
    for _, member in members:each() do
        local narrowed, matches = narrowMember(member, fact, keepSpeculative)
        if matches then
            retained:add(narrowed)
        end
        changed = changed or not matches or narrowed ~= member
    end
    if retained.n == 0 then
        return value, false
    end
    if not changed then
        return value, true
    end
    return retained:result(), true
end

---@async
---@param value? VM.Value
---@param fact integer
---@param keepSpeculative? boolean
---@return VM.Value? narrowed
---@return boolean? matches # nil 表示展开未完成
local function filterValue(value, fact, keepSpeculative)
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then
        return nil, nil
    end
    local narrowed, matches = filterExpandedValue(expanded, fact, keepSpeculative)
    if rawequal(narrowed, expanded) then
        return value, matches
    end
    return narrowed, matches
end

--- 检查候选位置能否满足同组读点的真假及字面量条件。
---@async
---@param value? VM.Value
---@param condition VM.PackCondition
---@return boolean
function ls.vm.matchesPackCondition(value, condition)
    if condition.fact then
        local narrowed, matches = filterValue(value, condition.fact)
        if matches == false then return false end
        if matches then value = narrowed end
    end
    local restriction = condition.restriction
    if not restriction then return true end
    for literal in pairs(restriction.excluded) do
        local narrowed, complete = comparisonFlow.filter(value, literal, false)
        if complete and ls.vm.asType(narrowed)?.type == 'never' then return false end
    end
    if not restriction.included then return true end
    for literal in pairs(restriction.included) do
        local narrowed, complete = comparisonFlow.filter(value, literal, true)
        if not complete or ls.vm.asType(narrowed)?.type ~= 'never' then return true end
    end
    return false
end

--- 使用已证实不返回的调用排除读点的可空路径。
---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param nodeId integer
---@param value? VM.Value
---@return VM.Value?
function ls.vm.narrowTerminalGuards(vm, uri, graph, nodeId, value)
    for _, guard in ipairs(graph.flowReads[nodeId]?.terminalFacts or {}) do
        local narrowed, matches = filterValue(value, guard.fact)
        if matches ~= nil and (not matches or not rawequal(narrowed, value)) then
            if ls.vm.isTerminalCall(vm, uri, guard.call) then
                if not matches then
                    return ls.vm.typeValue('never')
                end
                value = narrowed
            end
        end
    end
    return value
end

--- 按同一写入到达读点的所有路径筛选可能的值。
---@async
---@param value? VM.Value
---@param fact integer
---@return VM.Value? narrowed
---@return boolean? matches
function ls.vm.filterSourceValue(value, fact)
    return filterValue(value, fact | openRead)
end

--- 筛出可作为指定真假结果的操作数成员。
---@async
---@param value? VM.Value
---@param wantTruthy boolean
---@return VM.Value? narrowed
---@return boolean? matches
function ls.vm.filterTruth(value, wantTruthy)
    return filterValue(value, wantTruthy and (truthy | openRead) or falsy, true)
end

--- 按是否为 nil 筛选空值合并表达式的左值。
---@async
---@param value? VM.Value
---@param wantNil boolean
---@return VM.Value? value
---@return boolean? matches
function ls.vm.filterNil(value, wantNil)
    return filterValue(value, wantNil and nilBit or (nonNil | openRead))
end

--- 判断当前路径是否已排除空值。
---@param fact? integer
---@return boolean
function ls.vm.isNonNilFact(fact)
    return fact ~= nil and fact & nilBit == 0 and fact & nonNil ~= 0
end

--- 判断字段读取是否用于判空，或位于已排除空值的路径上。
---@param graph VM.Graph
---@param node integer
---@return boolean
function ls.vm.isGuardedFieldRead(graph, node)
    local read = graph.flowReads[node]
    if not read then return false end
    if read.fieldTest then return true end
    return ls.vm.isNonNilFact(read.fact)
end

--- 按读点仍有效的流事实收窄类型，冲突时保留原值。
---@async
---@param graph VM.Graph
---@param nodeId integer
---@param value? VM.Value
---@return VM.Value? narrowed
---@return boolean? matches # nil 表示展开未完成
function ls.vm.narrowRead(graph, nodeId, value)
    local read = graph.flowReads[nodeId]
    if not read then
        return value, true
    end
    if read.fact then
        local narrowed, matches = filterValue(value, read.fact)
        if matches == nil then
            return nil, nil
        end
        if not matches then
            return value, false
        end
        value = narrowed
    end
    return value, true
end
