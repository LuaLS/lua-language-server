---@alias VM.FlowComparisonRestriction { nonNilOnly?: true, included?: table<VM.FlowKey, true>, excluded: table<VM.FlowKey, true> }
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

---@param left table<VM.FlowKey, true>?
---@param right table<VM.FlowKey, true>?
---@return boolean
local function sameSet(left, right)
    if left == right then
        return true
    end
    if not left or not right then
        return false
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

-- 缺少某个 subject 表示没有限制。状态可由多条边共享，只在发生变化时复制。
---@param state VM.FlowComparisonState
---@return VM.FlowComparisonState
local function copyState(state)
    local result = {}
    for subject, restriction in pairs(state) do
        result[subject] = restriction
    end
    return result
end

---@param state VM.FlowComparisonState
---@param point VM.FlowPoint
---@param edge VM.FlowEdge
---@param invalidates fun(point: VM.FlowPoint, subject: VM.FlowValueSubject): boolean, boolean?
---@return VM.FlowComparisonState
local function stateOnEdge(state, point, edge, invalidates)
    local result = state
    if edge.clear then
        result = {}
    else
        for subject, restriction in pairs(state) do
            local invalid, nonNilOnly = invalidates(point, subject)
            if invalid and not (nonNilOnly and restriction.nonNilOnly) then
                if result == state then
                    result = copyState(state)
                end
                result[subject] = nonNilOnly and {
                    included = restriction.included, excluded = restriction.excluded, nonNilOnly = true,
                } or nil
            end
        end
    end
    local comparison = type(edge.subject) == 'table' and edge.subject.subject and edge.subject
    if not comparison then
        return result
    end
    if result == state then
        result = copyState(state)
    end
    local subject, value = comparison.subject, comparison.value
    local restriction = result[subject]
    if edge.comparisonEqual then
        result[subject] = { included = { [value] = true }, excluded = {} }
    elseif restriction and restriction.included then
        local included = copySet(restriction.included)
        included[value] = nil
        if next(included) then
            result[subject] = { included = included, excluded = {} }
        else
            result[subject] = { excluded = { [value] = true } }
        end
    else
        local excluded = restriction and copySet(restriction.excluded) or {}
        excluded[value] = true
        result[subject] = { excluded = excluded }
    end
    return result
end

--- 合流只保留两条路径都有的限制。返回原对象表示读点无需再次传播。
---@param previous? VM.FlowComparisonState
---@param incoming VM.FlowComparisonState
---@return VM.FlowComparisonState
local function join(previous, incoming)
    if not previous then
        return incoming
    end
    if previous == incoming then
        return previous
    end
    local result = previous
    for subject, left in pairs(previous) do
        local right = incoming[subject]
        if left ~= right then
            local merged = right and mergeRestrictions(left, right)
            if merged then merged.nonNilOnly = left.nonNilOnly or right?.nonNilOnly end
            if not merged
            or left.nonNilOnly ~= merged.nonNilOnly
            or not sameSet(left.included, merged.included)
            or not sameSet(left.excluded, merged.excluded) then
                if result == previous then
                    result = copyState(previous)
                end
                if merged and (merged.included or next(merged.excluded)) then
                    result[subject] = merged
                else
                    result[subject] = nil
                end
            end
        end
    end
    return result
end

--- 只传播发生变化的前驱。已到达的路径保存在目标点，不重复扫描所有前驱。
---@param graph VM.Graph
---@param entry VM.FlowPoint
---@param comparisons VM.FlowComparisons
---@param canFollow fun(graph: VM.Graph, point: VM.FlowPoint, edge: VM.FlowEdge): boolean
---@param invalidates fun(point: VM.FlowPoint, subject: VM.FlowValueSubject): boolean, boolean?
---@param initial? VM.FlowComparisonState
---@return table<VM.FlowPoint, VM.FlowComparisonState>
function M.solve(graph, entry, comparisons, canFollow, invalidates, initial)
    if not next(comparisons) then
        return {}
    end
    local inputs = { [entry] = initial or {} }
    local pending = { entry }
    local queued = { [entry] = true }
    while #pending > 0 do
        local point = table.remove(pending)
        queued[point] = nil
        local output = inputs[point]
        for _, edge in ipairs(point.edges) do
            local target = edge.target
            if target ~= entry and canFollow(graph, point, edge) then
                local incoming = stateOnEdge(output, point, edge, invalidates)
                local combined = join(inputs[target], incoming)
                if combined ~= inputs[target] then
                    inputs[target] = combined
                    if not queued[target] then
                        queued[target] = true
                        pending[#pending+1] = target
                    end
                end
            end
        end
    end
    return inputs
end

--- 返回条件只引用本函数中没有重新赋值或转换过的独立形参。
---@param graph VM.Graph
---@param owner integer
---@param subject? VM.FlowSubject
---@return integer?
function M.returnParameter(graph, owner, subject)
    if type(subject) ~= 'number' then return nil end
    local param = graph.parameters[subject]
    if not param or param.functionNode ~= owner or param.grouped
    or graph.reassignedLocals[subject] or graph.capturedWrites[subject]
    or graph.castTargets[subject] then return nil end
    return param.index + (graph.methodSignatures[owner] and 1 or 0)
end

---@alias VM.ReturnGuards {
---    truthIndex?: integer,
---    truth?: table<integer, boolean>,
---    byNode: table<integer, table<integer, VM.FlowComparisonRestriction>>,
---    parameters: table<integer, true>,
---    last: integer,
---}

--- 按返回语句和实参位置保留稳定形参的判断，位置零表示自然结束。
---@param build VM.FlowBuild
---@param owner integer
---@param exit VM.FlowPoint
---@param inputs table<VM.FlowPoint, VM.FlowComparisonState>
---@param reached VM.FlowPoint[]
---@param truthy integer
---@param falsy integer
---@return VM.ReturnGuards?
function M.returnGuards(build, owner, exit, inputs, reached, truthy, falsy)
    local ast, graph = build.ast, build.graph
    local guards, truthIndex, truth
    local mask = truthy | falsy
    for _, point in ipairs(reached) do
        local node = point == exit and 0 or point.node
        if not node or node ~= 0 and ast.kind[node] ~= 'return' then goto continue end
        local state = inputs[point]
        if state then
            for subject, restriction in pairs(state) do
                local index = M.returnParameter(graph, owner, subject)
                if index and not restriction.nonNilOnly
                and (restriction.included or next(restriction.excluded) ~= nil) then
                    guards = guards or { byNode = {}, parameters = {}, last = 0 }
                    guards.parameters[index] = true
                    guards.last = math.max(guards.last, index)
                    local conditions = guards.byNode[node] or {}
                    conditions[index] = restriction
                    guards.byNode[node] = conditions
                end
            end
        end
        if truthIndex ~= false and point.facts then
            for subject, fact in pairs(point.facts) do
                local allowed = fact & mask
                if allowed == truthy or allowed == falsy then
                    local index = M.returnParameter(graph, owner, subject)
                    if index then
                        if truthIndex and truthIndex ~= index then
                            truthIndex = false
                            break
                        end
                        truthIndex = index
                        truth = truth or {}
                        truth[node] = allowed == truthy
                    end
                end
            end
        end
        ::continue::
    end
    if truthIndex then
        guards = guards or { byNode = {}, parameters = {}, last = 0 }
        guards.parameters[truthIndex] = true
        guards.last = math.max(guards.last, truthIndex)
        guards.truthIndex = truthIndex
        guards.truth = truth
    end
    return guards
end

--- 收集当前固定字段读点仍然有效的调用结果比较。
---@param field VM.FlowKeyedSubject
---@param state? VM.FlowComparisonState
---@param comparisons VM.FlowComparisons
---@param nonNilOnly? boolean
---@return VM.FlowCallComparison[]?
function M.fieldCalls(field, state, comparisons, nonNilOnly)
    if not state then return nil end
    local calls
    for test, restriction in pairs(state) do
        if type(test) == 'table' and test.fieldCall and test.root == field.root
        and test.global == field.global and test.key == field.key
        and not (nonNilOnly and test.shortCircuit) then
            for _, comparison in ipairs(comparisons[test]) do
                local included = restriction.included?[comparison.value]
                if included or restriction.excluded[comparison.value] then
                    calls = calls or {}
                    calls[#calls+1] = {
                        call = test.fieldCall,
                        booleanTest = test.booleanTest,
                        nonNilOnly = restriction.nonNilOnly or nonNilOnly or nil,
                        value = comparison.value,
                        equal = included == true,
                        shortCircuit = test.shortCircuit and 'field' or nil,
                    }
                end
            end
        end
    end
    if calls and #calls > 1 then
        table.sort(calls, function (a, b) return a.call < b.call end)
    end
    return calls
end

---@async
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
            if compatible == true or ls.vm.isSpeculative(expanded) then
                retained:add(literal)
            elseif compatible == nil then
                retained:add(member)
            end
        elseif ls.vm.isSpeculative(member) then
            if ls.vm.speculativeBase(member) ~= literal then retained:add(member) end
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

M.filter = filterComparison

--- 按读点仍有效的字面量比较限制收窄类型。
---@async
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
---@async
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
    ---@async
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
                    return ls.vm.recordFieldValue(field), true
                end
            end
            return nil, true
        end
        if abstract?.classes then
            local fieldValue, fieldComplete, fieldStatus = ls.vm.evaluateTypeField(vm, member, key)
            if fieldStatus == 'missing' then
                return nil, true
            end
            if fieldStatus == 'found' and not fieldComplete then
                return nil, nil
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
                goto continue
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
            ::continue::
        end
        if keep then
            for _, fact in ipairs(facts or {}) do
                if fact.directRead and not members then goto continue end
                local fieldValue, fieldComplete = fieldValueOf(member, fact.key)
                if fieldComplete == nil then
                    goto continue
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
                ::continue::
            end
        end
        if keep then
            retained:add(member)
        end
    end
    if retained.n == 0 then
        for _, member in ipairs(list) do
            if ls.vm.isSpeculative(member) then retained:add(member) end
        end
        if retained.n == 0 then return ls.vm.createType('never'), true end
    end
    return retained:result(), true
end

return M
