local subjectOf = require 'vm.flow-subject'.subjectOf
local facts = require 'vm.flow-facts'

---@param left VM.FlowCastSequence
---@param right VM.FlowCastSequence
---@return boolean
local function sameCastSequence(left, right)
    if #left ~= #right then
        return false
    end
    for index, action in ipairs(left) do
        local other = right[index]
        if action.node ~= other.node or action.mode ~= other.mode then
            return false
        end
    end
    return true
end

---@param alternatives VM.FlowCastAlternatives
---@param sequence VM.FlowCastSequence
local function addCastAlternative(alternatives, sequence)
    for _, existing in ipairs(alternatives) do
        if sameCastSequence(existing, sequence) then
            return
        end
    end
    alternatives[#alternatives+1] = sequence
end

---@param sequence VM.FlowCastSequence
---@param action VM.FlowCastAction
---@return VM.FlowCastSequence
local function appendCastAction(sequence, action)
    if action.mode == 'replace' then
        return { action }
    end
    local result = {}
    for _, previous in ipairs(sequence) do
        if previous.key ~= action.key then
            result[#result+1] = previous
        end
    end
    result[#result+1] = action
    return result
end

---@param state VM.FlowCastState
---@return VM.FlowCastState
local function copyCastState(state)
    local result = {}
    for subject, alternatives in pairs(state) do
        local copied = {}
        for _, sequence in ipairs(alternatives) do
            copied[#copied+1] = sequence
        end
        result[subject] = copied
    end
    return result
end

---@param graph VM.Graph
---@param state VM.FlowCastState
---@param point VM.FlowPoint
---@param edge VM.FlowEdge
---@return VM.FlowCastState
local function castStateOnEdge(graph, state, point, edge)
    local result = copyCastState(state)
    for subject in pairs(result) do
        if edge.clear or facts.invalidates(point, subject) or facts.callMayRebindLocal(graph, point, subject) then
            result[subject] = { {} }
        end
    end
    return result
end

--- 沿可达前驱合并类型转换的可选序列。
---@param graph VM.Graph
---@param entry VM.FlowPoint
---@param reached VM.FlowPoint[]
---@param predecessors table<VM.FlowPoint, VM.FlowPredecessor[]>
---@param inherited? VM.FlowCastState
---@return table<VM.FlowPoint, VM.FlowCastState>
local function solveCastStates(graph, entry, reached, predecessors, inherited)
    local subjects, known = {}, {}
    if inherited then
        for subject in pairs(inherited) do
            subjects[#subjects+1] = subject
            known[subject] = true
        end
    end
    for _, point in ipairs(reached) do
        for subject in pairs(point.casts or {}) do
            if not known[subject] then
                known[subject] = true
                subjects[#subjects+1] = subject
            end
        end
    end
    if #subjects == 0 then
        return {}
    end

    local function emptyState()
        local state = {}
        for _, subject in ipairs(subjects) do
            state[subject] = inherited?[subject] or { {} }
        end
        return state
    end

    local function sameState(left, right)
        if not right then
            return false
        end
        for _, subject in ipairs(subjects) do
            local leftAlternatives = left[subject] or { {} }
            local rightAlternatives = right[subject] or { {} }
            if #leftAlternatives ~= #rightAlternatives then
                return false
            end
            for _, sequence in ipairs(leftAlternatives) do
                local found = false
                for _, other in ipairs(rightAlternatives) do
                    if sameCastSequence(sequence, other) then
                        found = true
                        break
                    end
                end
                if not found then
                    return false
                end
            end
        end
        return true
    end

    local function mergeStates(states)
        local result = {}
        for _, subject in ipairs(subjects) do
            local alternatives = {}
            for _, state in ipairs(states) do
                for _, sequence in ipairs(state[subject] or { {} }) do
                    addCastAlternative(alternatives, sequence)
                end
            end
            result[subject] = alternatives
        end
        return result
    end

    local function applyPointCasts(state, point)
        for subject, actions in pairs(point.casts or {}) do
            local alternatives = {}
            for _, sequence in ipairs(state[subject] or { {} }) do
                local updated = sequence
                for _, action in ipairs(actions) do
                    updated = appendCastAction(updated, action)
                end
                addCastAlternative(alternatives, updated)
            end
            state[subject] = alternatives
        end
    end

    local inputs = { [entry] = emptyState() }
    local outputs = {}
    local pending = { entry }
    local queued = { [entry] = true }
    while #pending > 0 do
        local point = table.remove(pending)
        queued[point] = nil
        local output = copyCastState(inputs[point])
        applyPointCasts(output, point)
        if not sameState(output, outputs[point]) then
            outputs[point] = output
            for _, edge in ipairs(point.edges) do
                local target = edge.target
                if target ~= entry and facts.canFollow(graph, point, edge) then
                    local states = {}
                    for _, predecessor in ipairs(predecessors[target] or {}) do
                        local previous = outputs[predecessor.point]
                        if previous then
                            states[#states+1] = castStateOnEdge(graph, previous, predecessor.point, predecessor.edge)
                        end
                    end
                    if #states > 0 then
                        local input = mergeStates(states)
                        if not sameState(input, inputs[target]) then
                            inputs[target] = input
                            if not queued[target] then
                                queued[target] = true
                                pending[#pending+1] = target
                            end
                        end
                    end
                end
            end
        end
    end
    return inputs
end

--- 将到达每次读取的转换序列记录在绑定图中。
---@param build VM.FlowBuild
---@param reached VM.FlowPoint[]
---@param inputs table<VM.FlowPoint, VM.FlowCastState>
local function recordCastReads(build, reached, inputs)
    local graph = build.graph
    for _, point in ipairs(reached) do
        local state = inputs[point]
        for order, read in ls.vm.nextFlowRead, point, 0 do
            local subject = subjectOf(build, read)
            local alternatives = subject and state?[subject]
            local active = false
            for _, sequence in ipairs(alternatives or {}) do
                active = active or #sequence > 0
            end
            local declaration
            if type(subject) == 'table' then
                declaration = subject.root
            else
                declaration = subject
            end
            if active and declaration
            and (type(subject) == 'number' or not graph.capturedWrites[declaration])
            and not facts.callMayRebindLocal(graph, point, subject, order) then
                graph.castReads[read] = alternatives
            end
        end
    end
end

return {
    solveCastStates = solveCastStates,
    recordCastReads = recordCastReads,
}
