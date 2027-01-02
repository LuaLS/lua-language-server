local arrayFlow = require 'vm.flow-array'
local indexFlow = require 'vm.flow-index'
local sourceFlow = require 'vm.flow-sources'
local comparisonFlow = require 'vm.flow-comparison'
local linkedFlow = require 'vm.flow-linked'
local masks = require 'vm.flow-mask'
local subjectOf = require 'vm.flow-subject'.subjectOf

local truthy = masks.truthy
local falseBit = masks.falseBit
local nilBit = masks.nilBit
local openRead = masks.openRead
local directRead = masks.directRead
local nonNil = masks.nonNil
local falsy = masks.falsy
local all = masks.all
local fieldKey = ls.vm.getFixedFieldKey

--- 只检查读点之前可能改变该事实的事件。比较条件沿用被比较对象。
---@param point VM.FlowPoint
---@param subject VM.FlowSubject
---@param limit? integer 不含该序号，省略时检查整个流点
---@param retainNonNil? boolean
---@return boolean
local function mutatesBefore(point, subject, limit, retainNonNil)
    if type(subject) == 'table' then
        subject = subject.subject or subject.assertedField or subject
    end
    if type(subject) == 'table' and subject.arrayKeys then
        return arrayFlow.invalidated(point, subject, limit)
    end
    if type(subject) == 'table' and subject.dynamicIndex then
        return indexFlow.invalidated(point, subject, limit)
    end
    ---@cast subject VM.FlowValueSubject
    local root, field
    if type(subject) == 'number' then
        root = subject
    else
        root = subject.root
        if not subject.typeNode and not subject.call then
            if not retainNonNil and (root == 0 and not subject.global or subject.fieldCall or subject.captured)
            and point.firstCall and (not limit or point.firstCall < limit) then
                return true
            end
            field = subject
        end
    end
    local first = point.firstWrite
    if field and point.firstFieldWrite and (not first or point.firstFieldWrite < first) then
        first = point.firstFieldWrite
    end
    if not first or limit and first >= limit then
        return false
    end
    local events = assert(point.events)
    for index = first, limit and limit - 1 or #events do
        local event = events[index]
        if event.kind == 'write' and event.declaration == root then
            return true
        end
        if field and not (event.separate and root == 0 and not field.global)
        and (event.kind == 'field-write' and (event.key == field.key or field.global and event.key == field.global)
        or event.effects and sourceFlow.affectsField(event.effects, field, retainNonNil)
        or event.kind == 'clear-fields' and sourceFlow.affectsDynamicField(event, root)) then
            return true
        end
    end
    return false
end

--- 判断当前流点是否使已有事实失效。
---@param point VM.FlowPoint
---@param subject VM.FlowSubject
---@return boolean
local function invalidates(point, subject)
    if type(subject) == 'number' then
        return mutatesBefore(point, subject)
    end
    if subject.subject and point.casts?[subject.subject]
    or subject.assertedField and point.casts?[subject.assertedField]
    or subject.call and point.casts?[subject.root] then
        return true
    end
    return mutatesBefore(point, subject)
end

--- 判断比较条件经过当前流点后还能保留哪些信息。
---@param point VM.FlowPoint
---@param subject VM.FlowValueSubject
---@return boolean
---@return boolean? nonNilOnly
local function invalidatesComparison(point, subject)
    if point.casts?[subject] or type(subject) == 'table' and (subject.call or subject.fieldCall)
    and point.casts?[subject.root] then
        return true
    end
    if type(subject) == 'table' and subject.fieldCall and not subject.shortCircuit and point.firstCall then
        return true, not mutatesBefore(point, subject, nil, true)
    end
    return invalidates(point, subject)
end

--- 检查指定位置前的调用能否重绑局部变量。
---@param graph VM.Graph
---@param point VM.FlowPoint
---@param subject? VM.FlowSubject
---@param limit? integer
---@return boolean
local function callMayRebindLocal(graph, point, subject, limit)
    local call = point.firstCall
    return type(subject) == 'number'
       and graph.capturedWrites[subject] == true
       and call ~= nil
       and (not limit or call < limit)
end

---@param fact? integer
---@param point? VM.FlowPoint
---@param subject? VM.FlowSubject
---@param limit? integer
---@return integer?
local function nonNilAfterCall(fact, point, subject, limit)
    if not fact or fact & nilBit ~= 0 or fact & nonNil == 0 then return nil end
    if point and point.firstCapturedWrite then
        local events = assert(point.events)
        for i = point.firstCapturedWrite, limit and limit - 1 or #events do
            local proof = events[i].capturedWrites?[subject]
            if proof ~= nil and proof ~= true then return nil end
        end
    end
    return nonNil
end

---@param graph VM.Graph
---@param point VM.FlowPoint
---@param subject VM.FlowSubject
---@param limit? integer
---@return boolean
local function retainsField(graph, point, subject, limit)
    if type(subject) == 'table' and subject.assertedField then subject = subject.assertedField end
    return point.firstCall ~= nil and (not limit or point.firstCall < limit)
       and type(subject) == 'table' and not subject.subject
       and not subject.arrayKeys and not subject.typeNode and not subject.call and not subject.fieldCall
       and not graph.capturedWrites[subject.root] and not point.casts?[subject.root]
       and not mutatesBefore(point, subject, limit, true)
end

---@param graph VM.Graph
---@param point VM.FlowPoint
---@param edge VM.FlowEdge
---@param subject VM.FlowSubject
---@param fact? integer
---@return integer?
local function factOnEdge(graph, point, edge, subject, fact)
    if not edge.clear and not point.firstCall and not point.firstWrite and not point.firstFieldWrite
    and not point.casts and not point.assertions and subject ~= edge.subject then
        return fact
    end
    local constraint = point.assertions?[subject]
    if constraint and point.firstFieldWrite and type(subject) == 'table'
    and mutatesBefore(point, subject, nil, true) then
        constraint = nil
    end
    constraint = constraint or (subject == edge.subject and edge.fact or nil)
    if callMayRebindLocal(graph, point, subject) then
        if edge.clear or point.casts?[subject] or invalidates(point, subject) then return nil end
        return nonNilAfterCall(fact, point, subject)
    elseif edge.clear or point.casts?[subject]?[1]?.mode == 'replace' then
        fact = nil
    elseif invalidates(point, subject) then
        if fact and fact & nilBit == 0 and fact & nonNil ~= 0 and retainsField(graph, point, subject) then
            fact = nonNil
        else
            local write = type(subject) == 'number' and point.writeFacts?[subject] or nil
            if type(write) == 'number' then
                local source = point.facts?[write]
                fact = source and source & nilBit == 0 and source & nonNil ~= 0 and nonNil or nil
            else
                fact = write and nonNil or nil
            end
        end
    end
    if fact and not constraint and point.firstCall and type(subject) == 'table'
    and not subject.subject and not subject.call then
        return fact | directRead
    end
    if fact and constraint then
        local intersected = fact & constraint & all
        if intersected == 0 then
            return constraint
        end
        return intersected | ((fact | constraint) & openRead)
    end
    return constraint or fact
end

--- 判断当前事实是否允许沿指定边继续。
---@param graph VM.Graph
---@param point VM.FlowPoint
---@param edge VM.FlowEdge
---@return boolean
local function canFollow(graph, point, edge)
    local subject, constraint = edge.subject, edge.fact
    if not edge.checkFacts or not subject or not constraint or invalidates(point, subject) then
        return true
    end
    local root = type(subject) == 'number' and subject or subject.root
    local fact = point.facts?[subject]
    return not fact or fact & all == 0 or fact & constraint & all ~= 0 or graph.capturedWrites[root] == true
end

--- 合并两条可达路径对同一对象的事实。
---@param previous integer
---@param incoming? integer
---@return integer?
local function mergeFacts(previous, incoming)
    if incoming then
        local combined = ((previous | incoming) & (all | directRead)) | (previous & incoming & openRead)
        if combined & all ~= all then
            return combined
        end
    end
end

--- 沿可达路径传播条件，收集可达流点。
---@param graph VM.Graph
---@param entry VM.FlowPoint
---@param exits? table<VM.FlowPoint, true>
---@param creation? VM.FlowCreationFact
---@return VM.FlowPoint[]
local function solveFacts(graph, entry, exits, creation)
    local initial = {}
    entry.facts = initial
    if creation?.fields then
        for _, guard in ipairs(creation.fields) do
            initial[guard] = nonNil
        end
    end
    if creation and next(graph.castTargets) then
        for declaration, fact in pairs(creation.truth) do
            if graph.castTargets[declaration] then
                initial[declaration] = fact
            end
        end
    end
    local pending = { entry }
    local reached = { entry }
    while #pending > 0 do
        graph.flowCheckpoint?()
        local point = table.remove(pending)
        local only = point.pendingFact
        point.pendingFact = nil
        if exits?[point] then
            goto continuePoint
        end
        local facts = assert(point.facts)
        if only == true or point.writeFacts or point.edges[2] then only = nil end
        for _, edge in ipairs(point.edges) do
            if not canFollow(graph, point, edge) then
                goto continue
            end
            local target = edge.target
            local incoming = target.facts
            if incoming then
                local changed
                if only and not edge.checkFacts and point ~= target then
                    local previous = incoming[only]
                    if not previous then goto continue end
                    local outgoing = factOnEdge(graph, point, edge, only, facts[only])
                    local combined = mergeFacts(previous, outgoing)
                    if combined ~= previous then
                        incoming[only] = combined
                        changed = only
                    end
                else
                    for subject, previous in pairs(incoming) do
                        local outgoing = factOnEdge(graph, point, edge, subject, facts[subject])
                        local combined = mergeFacts(previous, outgoing)
                        if combined ~= previous then
                            incoming[subject] = combined
                            changed = changed and true or subject
                        end
                    end
                end
                if changed then
                    target.pendingFact = target.pendingFact and true or changed
                    pending[#pending+1] = target
                end
            else
                incoming = {}
                for subject, fact in pairs(facts) do
                    incoming[subject] = factOnEdge(graph, point, edge, subject, fact)
                end
                if edge.subject and not facts[edge.subject] then
                    local subject = edge.subject
                    local captured = point.firstCall and type(subject) == 'number' and graph.capturedWrites[subject]
                    local comparisonOnly = type(subject) == 'table' and type(subject.subject) == 'number' and not subject.checkFacts
                    if not captured and not comparisonOnly then incoming[subject] = edge.fact end
                end
                for subject in pairs(point.assertions or {}) do
                    if not facts[subject] then
                        incoming[subject] = factOnEdge(graph, point, edge, subject)
                    end
                end
                for subject in pairs(point.writeFacts or {}) do
                    if not facts[subject] then
                        incoming[subject] = factOnEdge(graph, point, edge, subject)
                    end
                end
                target.facts = incoming
                target.pendingFact = true
                reached[#reached+1] = target
                pending[#pending+1] = target
            end
            ::continue::
        end
        ::continuePoint::
    end
    return reached
end

--- 记录依赖调用不返回才成立的守卫条件。
---@param build VM.FlowBuild
local function recordTerminalGuardFacts(build)
    for _, guard in ipairs(build.terminalGuards or {}) do
        local reached = solveFacts(build.graph, guard.entry, { [guard.callEntry] = true, [guard.skipped] = true })
        local assertions
        for root, fact in pairs(guard.skipped.facts or {}) do
            if type(root) == 'number' and (fact & nilBit == 0 or ls.vm.packPosition(build.graph, root)) then
                local retained = fact
                if build.graph.capturedWrites[root] then
                    retained = nonNilAfterCall(fact)
                end
                if retained then
                    assertions = assertions or {}
                    assertions[{ root = root, key = guard.call, call = guard.call, noReturn = true }] = retained
                end
            elseif type(root) == 'table' and type(root.subject) == 'table' and root.subject.call
            and not build.graph.capturedWrites[root.root] and (fact == truthy or fact == falseBit) then
                assertions = assertions or {}
                assertions[{
                    root = root.root, key = guard.call, call = root.subject.call,
                    guardedComparison = {
                        call = root.subject.call,
                        booleanTest = root.subject.booleanTest,
                        value = root.value,
                        equal = fact == truthy,
                        guard = guard.call,
                    },
                }] = fact
            end
        end
        guard.join.assertions = assertions
        for _, point in ipairs(reached) do
            point.facts = nil
        end
    end
end

--- 直接迭代事件，保留读点在写入和调用之间的原始序号。
---@param point VM.FlowPoint
---@param order integer
---@return integer? order
---@return integer? node
function ls.vm.nextFlowRead(point, order)
    local events = point.events
    if events then
        for index = order + 1, #events do
            local event = events[index]
            if event.kind == 'read' then
                return index, assert(event.node)
            end
        end
    end
end

--- 检查通往目标的路径是否保留守卫条件。
---@param graph VM.Graph
---@param from VM.FlowPoint
---@param target VM.FlowPoint
---@param subject VM.FlowValueSubject
---@return boolean
---@return boolean? alwaysTruthy
local function guardedPath(graph, from, target, subject)
    local guarded, alwaysTruthy = false, true
    for _, edge in ipairs(from.edges) do
        if edge.target == target then
            local fact = factOnEdge(graph, from, edge, subject, from.facts?[subject])
            if not fact or fact & nilBit ~= 0 or fact & nonNil == 0 then return false end
            guarded = true
            if fact & falseBit ~= 0 then alwaysTruthy = false end
        end
    end
    return guarded, alwaysTruthy
end

---@param read VM.FlowRead|VM.PackCondition
---@param comparison VM.FlowCallComparison
local function addCallComparison(read, comparison)
    local calls = read.callComparisons or {}
    calls[#calls+1] = comparison
    read.callComparisons = calls
end

---@param left VM.FlowCallComparison
---@param right VM.FlowCallComparison
---@return boolean
local function compareCalls(left, right)
    if left.call ~= right.call then return left.call < right.call end
    return (left.tag or 0) < (right.tag or 0)
end

---@param read VM.FlowRead
---@param subject VM.FlowKeyedSubject
---@param mask integer
local function addCallAssertion(read, subject, mask)
    if subject.guardedComparison then
        local comparison = subject.guardedComparison
        if mask & all == nonNil then
            comparison = {
                call = comparison.call, value = comparison.value, equal = comparison.equal,
                assertion = comparison.assertion, argument = comparison.argument, truthyCall = comparison.truthyCall,
                booleanTest = comparison.booleanTest, nonNilOnly = true,
            }
        end
        addCallComparison(read, comparison)
        return
    end
    local calls = read.callAssertions or {}
    calls[#calls+1] = {
        call = subject.call,
        index = subject.argument,
        wrapper = subject.wrapper,
        nonNilOnly = mask & all == nonNil or nil,
    }
    read.callAssertions = calls
end

---@param point VM.FlowPoint
---@param order integer
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param a integer
---@param b integer
---@param parameterEntry? VM.FlowPoint
---@return boolean
local function originalPair(point, order, predecessors, a, b, parameterEntry)
    if mutatesBefore(point, a, order) or mutatesBefore(point, b, order) then return false end
    local seen, pending = {}, { point }
    local found = false
    local budget = 64
    while #pending > 0 do
        local current = table.remove(pending)
        if seen[current] then goto continue end
        seen[current] = true
        budget = budget - 1
        if budget < 0 or current.casts?[a] or current.casts?[b] then return false end
        if current.firstWrite then
            local declaredA, declaredB
            for _, event in ipairs(current.events or {}) do
                if event.kind == 'write' and (event.declaration == a or event.declaration == b) then
                    if event.source ~= event.declaration then return false end
                    if event.source == a then declaredA = true else declaredB = true end
                end
            end
            if declaredA and declaredB then
                found = true
                goto continue
            end
        end
        local incoming = predecessors[current]
        if current == parameterEntry then
            found = true
            if not incoming then goto continue end
        end
        if not incoming then return false end
        for _, previous in ipairs(incoming) do
            if not seen[previous] then pending[#pending+1] = previous end
        end
        ::continue::
    end
    return found
end

---@param read VM.FlowRead|VM.PackCondition
---@param subject VM.FlowKeyedSubject
---@param comparisons VM.FlowComparison[]
---@param restriction? VM.FlowComparisonRestriction
local function addCallComparisons(read, subject, comparisons, restriction)
    local call = subject.call or subject.fieldCall
    if not call or not restriction then return end
    for _, comparison in ipairs(comparisons) do
        local included = restriction.included?[comparison.value]
        if included or restriction.excluded[comparison.value] then
            addCallComparison(read, {
                call = call,
                booleanTest = subject.booleanTest,
                shortCircuit = subject.shortCircuit and 'receiver' or nil,
                value = comparison.value,
                equal = included == true,
            })
        end
    end
end

--- 按流点中的事件顺序记录每次读取仍有效的条件。
---@param build VM.FlowBuild
---@param comparisonInputs table<VM.FlowPoint, VM.FlowComparisonState>
---@param reached VM.FlowPoint[]
---@param castOverridden table<integer, true>
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
local function recordReadFacts(build, comparisonInputs, reached, castOverridden, predecessors)
    local ast = build.ast
    local graph = build.graph
    local comparisons = build.comparisons
    local types = build.types
    local invalidReturnFacts = {}
    for _, point in ipairs(reached) do
        for order, read in ls.vm.nextFlowRead, point, 0 do
            if not read then break end
            local assigned = build.writtenKeys and (ast.kind[read] == 'field' or ast.kind[read] == 'method')
                and build.writtenKeys[fieldKey(ast, ast.first[read])]
            local readers = build.readers and ls.vm.fieldReaders(build, read)
            local subject = subjectOf(build, read, assigned or readers ~= nil)
            if not subject and build.fields[0] and not graph.fieldWritesByNode[read] then
                subject = build.fields[0][sourceFlow.globalName(ast, graph, read)]
            end
            local ordered = subject == nil or not mutatesBefore(point, subject, order)
            local flowRead = graph.flowReads[read] or {}
            if build.arrays and (ast.kind[read] == 'field' or ast.kind[read] == 'safe-field') then
                flowRead.firstElement, flowRead.arrayBound = arrayFlow.element(build, point, order, read)
            end
            local retained = not ordered and subject and retainsField(graph, point, subject, order)
            if type(subject) == 'table' and subject.inherited and (ordered or retained)
            and point.facts?[subject.inherited] and not point.facts?[subject] then
                flowRead.callback = subject.inherited.callback
            end
            if readers and type(subject) == 'table' and not point.facts?[subject] then
                flowRead.reader = ls.vm.fieldReadProof(build, point, subject, predecessors, reached[1], guardedPath, order, readers)
            end
            if type(subject) == 'table' and ast.kind[read] ~= 'read' and (assigned or build.hasWriteCandidates
            and (not ordered or not point.facts?[subject])) then
                local prefix = not ordered and order or nil
                flowRead.fieldSource, flowRead.nonNilDefaults, flowRead.nonNilEffects, flowRead.guardedTruthy =
                    sourceFlow.writeSources(build, point, subject, predecessors, reached[1], guardedPath, prefix)
            elseif ordered and type(subject) == 'number' and graph.capturedWrites[subject]
            and graph.localOwners[subject] ~= graph.readOwners[read]
            and not graph.castTargets[subject] then
                local prefix = callMayRebindLocal(graph, point, subject, order) and order or nil
                flowRead.fieldSource, flowRead.nonNilDefaults =
                    sourceFlow.writeSources(build, point, subject, predecessors, reached[1], guardedPath, prefix)
            end
            if type(subject) == 'number' then
                local known = types[subject]
                if known then
                    local nodes = {}
                    for _, typed in pairs(known) do
                        if point.facts?[typed] then
                            nodes[#nodes+1] = assert(typed.typeNode)
                        end
                    end
                    if #nodes > 0 then
                        table.sort(nodes)
                        graph.typeReads[read] = nodes
                    end
                end
                local origin, _, parameter = ls.vm.packPosition(graph, subject)
                if origin and not graph.capturedWrites[subject] and not graph.castReads[read] then
                    local binding = subject
                    ---@param related VM.FlowValueSubject
                    ---@return VM.PackCondition?
                    ---@return integer?
                    local function condition(related)
                        if type(related) ~= 'number' or related == subject
                        or graph.capturedWrites[related] or invalidReturnFacts[read]?[related] then
                            return nil
                        end
                        local source, index = ls.vm.packPosition(graph, related)
                        if source ~= origin then return nil end
                        if graph.reassignedLocals[subject] or graph.reassignedLocals[related]
                        or castOverridden[subject] or castOverridden[related] then
                            local entry
                            if parameter then
                                if graph.readOwners[read] ~= origin then return nil end
                                entry = reached[1]
                            elseif not graph.declaredReturnSlots[subject] or not graph.declaredReturnSlots[related] then
                                return nil
                            end
                            if not originalPair(point, order, predecessors, binding, related, entry) then return nil end
                        end
                        local facts = flowRead.returnFacts or {}
                        flowRead.returnFacts = facts
                        facts[index] = facts[index] or {}
                        return facts[index], index
                    end
                    for related, relatedFact in pairs(point.facts or {}) do
                        if relatedFact & all ~= all and type(related) ~= 'table' then
                            local item, index = condition(related)
                            if item then
                                if item.fact and item.fact ~= relatedFact then
                                    assert(flowRead.returnFacts)[index] = nil
                                    invalidReturnFacts[read] = invalidReturnFacts[read] or {}
                                    invalidReturnFacts[read][related] = true
                                else
                                    item.fact = relatedFact
                                end
                            end
                        elseif type(related) == 'table' and related.guardedComparison and not related.assertedField then
                            local item = condition(related.root)
                            if item and not mutatesBefore(point, related, order) then
                                addCallComparison(item, related.guardedComparison)
                            end
                        elseif type(related) == 'table' and related.noReturn and related.call then
                            local item = condition(related.root)
                            if item and not mutatesBefore(point, related, order) then
                                local guards = item.terminalFacts or {}
                                guards[#guards+1] = { call = related.call, fact = relatedFact }
                                item.terminalFacts = guards
                            end
                        end
                    end
                    local state = comparisonInputs[point]
                    if build.tags and state then
                        for related, tags in pairs(build.tags) do
                            local item = condition(related)
                            if item then linkedFlow.applyTags(tags, state, item) end
                        end
                    end
                    for related, restriction in pairs(state or {}) do
                        if type(related) == 'number' then
                            local item = condition(related)
                            if item then item.restriction = restriction end
                        elseif related.call and ordered and not restriction.nonNilOnly then
                            local item = condition(related.root)
                            if item then
                                addCallComparisons(item, related, comparisons[related], restriction)
                            end
                        end
                    end
                end
            end
            local fact = subject and (ordered or retained) and point.facts?[subject]
            if not fact and ordered and type(subject) == 'number' and point.facts
            and linkedFlow.createdTable(build, point, subject, truthy, all) then
                fact = truthy
            end
            if not fact and ordered and build.links then
                local guards = build.links[subject]
                if guards then
                    flowRead.impliedBy = linkedFlow.source(guards, point, truthy, all)
                    if flowRead.impliedBy then fact = truthy | openRead end
                end
            end
            if retained and fact then
                fact = fact & nilBit == 0 and fact & nonNil ~= 0 and nonNil or nil
            end
            if subject and fact and callMayRebindLocal(graph, point, subject, order) then
                fact = nonNilAfterCall(fact, point, subject, order)
            end
            local canUseComparison = type(subject) == 'number' or ordered
            local known = subject and canUseComparison and comparisons[subject]
            local restriction = subject and comparisonInputs[point]?[subject]
            for _, comparison in ipairs(known or {}) do
                local included = restriction?.included?[comparison.value]
                local excluded = restriction?.excluded[comparison.value]
                if included or excluded then
                    local facts = flowRead.comparisons or { included = {}, excluded = {} }
                    local values = included and facts.included or facts.excluded
                    values[#values+1] = comparison.value
                    flowRead.comparisons = facts
                    flowRead.root = comparison.root
                end
            end
            if (ordered or retained) and type(subject) == 'table' and subject.hasFieldTests then
                flowRead.callComparisons = comparisonFlow.fieldCalls(subject, comparisonInputs[point], comparisons, retained)
            end
            if (ordered or retained) and type(subject) == 'table' and subject.hasFieldAssertions then
                for checked, mask in pairs(point.facts or {}) do
                    if type(checked) == 'table' and checked.assertedField == subject then
                        addCallAssertion(flowRead, checked, retained and nonNil or mask)
                    end
                end
            end
            if type(subject) == 'number' then
                for keyedSubject, keyedFact in pairs(point.facts or {}) do
                    if  type(keyedSubject) == 'table'
                    and keyedSubject.root == subject
                    and not keyedSubject.dynamicIndex
                    and not keyedSubject.assertedField
                    and not keyedSubject.callback
                    and not keyedSubject.arrayKeys
                    and not keyedSubject.typeNode
                    and keyedSubject.key ~= nil
                    then
                        local call, argument = keyedSubject.call, keyedSubject.argument
                        if keyedSubject.guardedComparison and not mutatesBefore(point, keyedSubject, order) then
                            addCallComparison(flowRead, keyedSubject.guardedComparison)
                        elseif call and argument and not mutatesBefore(point, keyedSubject, order) then
                            addCallAssertion(flowRead, keyedSubject, keyedFact)
                        elseif call and keyedSubject.noReturn and not mutatesBefore(point, keyedSubject, order) then
                            local facts = flowRead.terminalFacts or {}
                            facts[#facts+1] = { call = call, fact = keyedFact }
                            flowRead.terminalFacts = facts
                        elseif not call then
                            local wantTruthy
                            local allowed = keyedFact & all
                            if allowed & truthy ~= 0 and allowed & falsy == 0 then
                                wantTruthy = true
                            elseif allowed & falsy ~= 0 and allowed & truthy == 0 then
                                wantTruthy = false
                            end
                            if wantTruthy ~= nil then
                                local fieldFacts = flowRead.fieldFacts or {}
                                fieldFacts[#fieldFacts+1] = {
                                    key = keyedSubject.key,
                                    truthy = wantTruthy,
                                    directRead = keyedFact & directRead ~= 0 or point.firstCall and point.firstCall < order,
                                }
                                flowRead.fieldFacts = fieldFacts
                            end
                        end
                    end
                end
                for keyedSubject, list in pairs(comparisons) do
                    if type(keyedSubject) == 'table' and keyedSubject.root == subject then
                        local keyedRestriction = comparisonInputs[point]?[keyedSubject]
                        if keyedSubject.call or keyedSubject.fieldCall then
                            if ordered and (keyedSubject.call or keyedSubject.shortCircuit and not mutatesBefore(point, keyedSubject, order)) then
                                addCallComparisons(flowRead, keyedSubject, list, keyedRestriction)
                            end
                            goto continue
                        end
                        for _, comparison in ipairs(list) do
                            local included = keyedRestriction?.included?[comparison.value]
                            local excluded = keyedRestriction?.excluded[comparison.value]
                            if included or excluded then
                                local fieldFacts = flowRead.fieldComparisons or {}
                                fieldFacts[#fieldFacts+1] = {
                                    key = keyedSubject.key,
                                    value = comparison.value,
                                    equal = included and true or false,
                                }
                                flowRead.fieldComparisons = fieldFacts
                            end
                        end
                    end
                    ::continue::
                end
                local tags = build.tags?[subject]
                if tags and comparisonInputs[point] then
                    linkedFlow.applyTags(tags, comparisonInputs[point], flowRead)
                end
                if flowRead.callComparisons then
                    table.sort(flowRead.callComparisons, compareCalls)
                end
                if flowRead.returnFacts then
                    for _, item in pairs(flowRead.returnFacts) do
                        if item.callComparisons and #item.callComparisons > 1 then
                            table.sort(item.callComparisons, compareCalls)
                        end
                    end
                end
                if flowRead.terminalFacts then
                    table.sort(flowRead.terminalFacts, function (left, right)
                        return left.call < right.call
                    end)
                end
            end
            local assertions = flowRead.callAssertions
            if assertions and #assertions > 1 then
                table.sort(assertions, function (left, right)
                    return left.call < right.call or left.call == right.call and left.index < right.index
                end)
            end
            if subject and fact then
                if type(subject) == 'number' then
                    flowRead.root = subject
                    flowRead.fact = fact
                elseif ordered or retained then
                    flowRead.root = subject.root
                    flowRead.fact = fact
                end
            elseif not subject and build.indexGuards and point.facts then
                local index = indexFlow.subject(build, read)
                if index and point.facts[index] and not indexFlow.invalidated(point, index, order) then
                    flowRead.root = index.root
                    flowRead.fact = point.facts[index]
                end
            end
            if next(flowRead) then
                graph.flowReads[read] = flowRead
            end
        end
    end
end

return {
    mutatesBefore = mutatesBefore,
    invalidates = invalidates,
    invalidatesComparison = invalidatesComparison,
    callMayRebindLocal = callMayRebindLocal,
    canFollow = canFollow,
    mergeFacts = mergeFacts,
    solveFacts = solveFacts,
    recordTerminalGuardFacts = recordTerminalGuardFacts,
    guardedPath = guardedPath,
    recordReadFacts = recordReadFacts,
}
