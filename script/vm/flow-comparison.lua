---@alias VM.FlowComparisonRestriction { included?: table<VM.FlowKey, true>, excluded: table<VM.FlowKey, true> }
---@alias VM.FlowComparisonState table<VM.FlowValueSubject, VM.FlowComparisonRestriction>

local M = {}

---@param source table<VM.FlowKey, true>
---@return table<VM.FlowKey, true>
local function copySet(source)
    local result = {}
    for value in pairs(source) do
        result[value] = true
    end
    return result
end

---@param state VM.FlowComparisonState
---@return VM.FlowComparisonState
local function copyState(state)
    local result = {}
    for subject, restriction in pairs(state) do
        result[subject] = {
            included = restriction.included and copySet(restriction.included),
            excluded = copySet(restriction.excluded),
        }
    end
    return result
end

---@param left table<VM.FlowKey, true>?
---@param right table<VM.FlowKey, true>?
---@return boolean
local function sameSet(left, right)
    if not left or not right then
        return left == right
    end
    for value in pairs(left) do
        if not right[value] then
            return false
        end
    end
    for value in pairs(right) do
        if not left[value] then
            return false
        end
    end
    return true
end

---@param left VM.FlowComparisonState
---@param right? VM.FlowComparisonState
---@return boolean
local function sameState(left, right)
    if not right then
        return false
    end
    for subject, restriction in pairs(left) do
        local other = right[subject]
        if  not other
        or  not sameSet(restriction.included, other.included)
        or  not sameSet(restriction.excluded, other.excluded) then
            return false
        end
    end
    return true
end

---@param left VM.FlowComparisonRestriction
---@param right VM.FlowComparisonRestriction
---@return VM.FlowComparisonRestriction
local function mergeRestrictions(left, right)
    local leftIncluded, rightIncluded = left.included, right.included
    if leftIncluded and rightIncluded then
        local included = copySet(leftIncluded)
        for value in pairs(rightIncluded) do
            included[value] = true
        end
        return { included = included, excluded = {} }
    end
    if not leftIncluded and not rightIncluded then
        local excluded = {}
        for value in pairs(left.excluded) do
            if right.excluded[value] then
                excluded[value] = true
            end
        end
        return { excluded = excluded }
    end
    local wide = leftIncluded and right or left
    local included = assert(leftIncluded or rightIncluded)
    local excluded = copySet(wide.excluded)
    for value in pairs(included) do
        excluded[value] = nil
    end
    return { excluded = excluded }
end

---@param state VM.FlowComparisonState
---@param point VM.FlowPoint
---@param edge VM.FlowEdge
---@param invalidates fun(point: VM.FlowPoint, subject: VM.FlowSubject): boolean
---@return VM.FlowComparisonState
local function stateOnEdge(state, point, edge, invalidates)
    local result = copyState(state)
    for subject in pairs(result) do
        if edge.clear or invalidates(point, subject) then
            result[subject] = { excluded = {} }
        end
    end
    local isEqual = edge.comparisonEqual
    local comparison = type(edge.subject) == 'table' and edge.subject.subject and edge.subject
    if comparison then
        local restriction = result[comparison.subject]
        if isEqual then
            result[comparison.subject] = { included = { [comparison.value] = true }, excluded = {} }
        elseif restriction.included then
            restriction.included[comparison.value] = nil
            if not next(restriction.included) then
                result[comparison.subject] = { excluded = { [comparison.value] = true } }
            end
        else
            restriction.excluded[comparison.value] = true
        end
    end
    return result
end

--- 计算各可达读点的字面量比较限制。
---@param graph VM.Graph
---@param entry VM.FlowPoint
---@param predecessors table<VM.FlowPoint, VM.FlowPredecessor[]>
---@param comparisons VM.FlowComparisons
---@param canFollow fun(graph: VM.Graph, point: VM.FlowPoint, edge: VM.FlowEdge): boolean
---@param invalidates fun(point: VM.FlowPoint, subject: VM.FlowSubject): boolean
---@return table<VM.FlowPoint, VM.FlowComparisonState>
function M.solve(graph, entry, predecessors, comparisons, canFollow, invalidates)
    local initial = {}
    for subject in pairs(comparisons) do
        initial[subject] = { excluded = {} }
    end
    if not next(initial) then
        return {}
    end
    local inputs = { [entry] = initial }
    local outputs = {}
    local pending = { entry }
    local queued = { [entry] = true }
    while #pending > 0 do
        local point = table.remove(pending)
        queued[point] = nil
        local output = inputs[point]
        if not sameState(output, outputs[point]) then
            outputs[point] = output
            for _, edge in ipairs(point.edges) do
                local target = edge.target
                if target ~= entry and canFollow(graph, point, edge) then
                    local combined
                    for _, predecessor in ipairs(predecessors[target] or {}) do
                        local previous = outputs[predecessor.point]
                        if previous then
                            local incoming = stateOnEdge(previous, predecessor.point, predecessor.edge, invalidates)
                            if combined then
                                for subject, restriction in pairs(combined) do
                                    combined[subject] = mergeRestrictions(restriction, incoming[subject])
                                end
                            else
                                combined = incoming
                            end
                        end
                    end
                    if combined and inputs[target] then
                        for subject, restriction in pairs(combined) do
                            combined[subject] = mergeRestrictions(restriction, inputs[target][subject])
                        end
                    end
                    if combined and not sameState(combined, inputs[target]) then
                        inputs[target] = combined
                        if not queued[target] then
                            queued[target] = true
                            pending[#pending+1] = target
                        end
                    end
                end
            end
        end
    end
    return inputs
end

---@param value? VM.Value
---@param literal VM.FlowKey
---@param equal boolean
---@return VM.Value? narrowed
---@return boolean? matches
local function filterComparison(value, literal, equal)
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then
        return nil, nil
    end
    local members = ls.vm.asUnion(expanded)
    if not members then
        members = ls.vm.createUnion()
        members:add(expanded)
    end
    local retained = ls.vm.createUnion()
    for _, member in members:each() do
        if equal then
            local compatible = ls.vm.canCast(literal, member)
            if compatible == true then
                retained:add(literal)
            elseif compatible == nil then
                retained:add(member)
            end
        elseif type(member) ~= 'table' then
            if member ~= literal then
                retained:add(member)
            end
        elseif ls.vm.asType(member)?.type == 'boolean' and type(literal) == 'boolean' then
            retained:add(not literal)
        else
            retained:add(member)
        end
    end
    if retained.n == 0 then
        return ls.vm.typeValue('never'), true
    end
    local result = retained:result()
    if ls.vm.sameTypeMember(result, expanded) then
        return value, true
    end
    return result, true
end

--- 按读点仍有效的字面量比较限制收窄类型。
---@param graph VM.Graph
---@param nodeId integer
---@param value? VM.Value
---@return VM.Value? narrowed
---@return boolean? matches # nil 表示展开未完成
function ls.vm.narrowComparisons(graph, nodeId, value)
    local read = graph.flowReads[nodeId]
    if not read or read.root and graph.capturedWrites[read.root] then
        return value, true
    end
    local included = read.comparisons?.included
    if included and #included > 0 then
        local members = ls.vm.createUnion()
        for _, literal in ipairs(included) do
            local narrowed, matches = filterComparison(value, literal, true)
            if matches == nil then
                return nil, nil
            end
            if matches then
                members:add(narrowed)
            end
        end
        if members.n == 0 then
            return value, false
        end
        value = members:result()
    end
    for _, literal in ipairs(read.comparisons?.excluded or {}) do
        local narrowed, matches = filterComparison(value, literal, false)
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

--- 按读点仍有效的字段比较与字段真值事实筛选联合成员。
---@param vm VM
---@param graph VM.Graph
---@param nodeId integer
---@param value? VM.Value
---@return VM.Value? narrowed
---@return boolean complete
function ls.vm.narrowFieldComparisons(vm, graph, nodeId, value)
    local read = graph.flowReads[nodeId]
    local comparisons = read?.fieldComparisons
    local facts = read?.fieldFacts
    if (not comparisons or #comparisons == 0) and (not facts or #facts == 0) then
        return value, true
    end
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then
        return nil, false
    end
    local members = ls.vm.asUnion(expanded)
    local list = {}
    if members then
        for _, member in members:each() do
            list[#list+1] = member
        end
    else
        list[1] = expanded
    end
    ---@param member VM.Value
    ---@param key VM.FlowKey
    ---@return VM.Value? fieldValue
    ---@return boolean? complete
    local function fieldValueOf(member, key)
        local abstract = ls.vm.asType(member)
        local fields = abstract?.fields
        if fields then
            for _, field in ipairs(fields) do
                if field.name == key then
                    return field.value, true
                end
            end
            return nil, true
        end
        if abstract?.classes then
            local fieldValue, fieldComplete, fieldStatus = ls.vm.evaluateTypeField(vm, member, key)
            if fieldStatus == 'missing' then
                return nil, true
            end
            return fieldValue, fieldComplete
        end
        return nil, nil
    end
    local retained = ls.vm.createUnion()
    for _, member in ipairs(list) do
        local keep = true
        for _, comparison in ipairs(comparisons or {}) do
            local fieldValue, fieldComplete = fieldValueOf(member, comparison.key)
            if fieldComplete == nil then
                break
            end
            if not fieldComplete then
                return nil, false
            end
            if comparison.equal then
                local matched = fieldValue ~= nil and ls.vm.canCast(comparison.value, fieldValue)
                if matched == nil then
                    return nil, false
                end
                if not matched then
                    keep = false
                    break
                end
            elseif fieldValue ~= nil and ls.vm.sameTypeMember(fieldValue, comparison.value) then
                keep = false
                break
            end
        end
        if keep then
            for _, fact in ipairs(facts or {}) do
                local fieldValue, fieldComplete = fieldValueOf(member, fact.key)
                if fieldComplete == nil then
                    break
                end
                if not fieldComplete then
                    return nil, false
                end
                local _, matches = ls.vm.filterTruth(fieldValue, fact.truthy)
                if matches == nil then
                    return nil, false
                end
                if not matches then
                    keep = false
                    break
                end
            end
        end
        if keep then
            retained:add(member)
        end
    end
    if retained.n == 0 then
        return ls.vm.createType('never'), true
    end
    return retained:result(), true
end

return M
