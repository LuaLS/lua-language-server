local sourceFlow = require 'vm.flow-sources'
local masks = require 'vm.flow-mask'
local subjects = require 'vm.flow-subject'
local factsFlow = require 'vm.flow-facts'

local nilBit = masks.nilBit
local openRead = masks.openRead
local nonNil = masks.nonNil
local all = masks.all
local fieldKey = ls.vm.getFixedFieldKey

---@param graph VM.Graph
---@param declaration integer
---@return boolean
local function stableCapture(graph, declaration)
    return not graph.reassignedLocals[declaration]
       and not graph.capturedWrites[declaration]
       and not graph.castTargets[declaration]
end

---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param event VM.FlowEvent
---@param order integer
---@param creationFacts VM.FlowCreationFacts
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param entry VM.FlowPoint
local function captureCallbackFacts(build, point, event, order, creationFacts, predecessors, entry)
    local ast, graph = build.ast, build.graph
    local callee = ast.first[event.node]
    if not callee
    or not build.readers and not build.writtenKeys and not (point.facts and next(point.facts)) then return end
    local argument, position = ast.next[callee], 1
    while argument do
        local node = argument
        while ast.kind[node] == 'paren' do node = ast.first[node] end
        local creation = ast.kind[node] == 'function' and creationFacts[node]
        if creation and graph.capturedWriters and point.facts then
            for declaration, fact in pairs(point.facts) do
                if type(declaration) == 'number' and graph.capturedWrites[declaration]
                and fact & nilBit == 0 and fact & nonNil ~= 0 then
                    local proof = sourceFlow.callbackWriteProof(build, declaration)
                    if proof then
                        local write = type(proof) == 'table' and { nonNilDefaults = proof } or nil
                        creation.locals = creation.locals or {}
                        creation.locals[declaration] = { callee = callee, position = position, write = write }
                    end
                end
            end
        end
        local reads = creation and event.effects ~= true and sourceFlow.callbackReads(build, node)
        if reads then
            local seen = {}
            for _, read in ipairs(reads) do
                local assigned = build.writtenKeys?[fieldKey(ast, ast.first[read])]
                local readers = build.readers and ls.vm.fieldReaders(build, read)
                local subject = subjects.subjectOf(build, read, assigned or readers ~= nil)
                if type(subject) ~= 'table' or seen[subject] then goto continue end
                seen[subject] = true
                if graph.capturedWrites[subject.root] or point.casts?[subject.root]
                or sourceFlow.affectsField(event.effects, subject) then goto continue end
                local fact = point.facts?[subject]
                local write
                if not fact or fact & nilBit ~= 0 or fact & nonNil == 0 or factsFlow.mutatesBefore(point, subject, order, true) then
                    local reader = readers and ls.vm.fieldReadProof(build, point, subject, predecessors, entry, factsFlow.guardedPath, order, readers)
                    local source, defaults, effects
                    if assigned or build.hasWriteCandidates then
                        source, defaults, effects = sourceFlow.writeSources(build, point, subject, predecessors, entry, factsFlow.guardedPath, order)
                    end
                    if not source and not defaults and not reader then goto continue end
                    write = { fieldSource = source, nonNilDefaults = defaults, nonNilEffects = effects, reader = reader }
                end
                local fields = creation.fields or {}
                fields[#fields+1] = {
                    root = subject.root, global = subject.global, key = subject.key,
                    callback = { callee = callee, position = position, write = write },
                }
                creation.fields = fields
                ::continue::
            end
        end
        argument = ast.next[argument]
        position = position + 1
    end
end

--- 收集创建闭包时允许传入函数体的事实。
---@param build VM.FlowBuild
---@param reached VM.FlowPoint[]
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param comparisonInputs table<VM.FlowPoint, VM.FlowComparisonState>
---@param creationFacts VM.FlowCreationFacts
---@param castInputs? table<VM.FlowPoint, VM.FlowCastState>
---@param castCaptures? table<integer, table<integer, true>>
local function recordCreationFacts(build, reached, predecessors, comparisonInputs, creationFacts, castInputs, castCaptures)
    local graph = build.graph
    ---@type table<integer, table<VM.FlowPoint, true>>?
    local laterWrites

    ---@param point VM.FlowPoint
    ---@param declaration integer
    ---@return boolean
    local function canWriteAgain(point, declaration)
        laterWrites = laterWrites or {}
        local seen = laterWrites[declaration]
        if not seen then
            seen = {}
            laterWrites[declaration] = seen
            local pending = {}
            for _, candidate in ipairs(reached) do
                if factsFlow.mutatesBefore(candidate, declaration) then
                    seen[candidate] = true
                    pending[#pending+1] = candidate
                end
            end
            while #pending > 0 do
                local current = table.remove(pending)
                for _, previous in ipairs(predecessors[current] or {}) do
                    if not seen[previous] then
                        seen[previous] = true
                        pending[#pending+1] = previous
                    end
                end
            end
        end
        return seen[point] == true
    end
    ---@param needed? table<integer, true>
    ---@param point VM.FlowPoint
    ---@param declaration integer
    ---@return boolean
    local function canCaptureCast(needed, point, declaration)
        return needed?[declaration] == true
           and (not graph.reassignedLocals[declaration] or not canWriteAgain(point, declaration))
    end

    local hasClosure = false
    for _, point in ipairs(reached) do
        for order, event in ipairs(point.events or {}) do
            if hasClosure and event.kind == 'call' and event.node then
                captureCallbackFacts(build, point, event, order, creationFacts, predecessors, reached[1])
            elseif event.kind == 'closure' then
                hasClosure = true
                local closure = assert(event.node)
                local captured = creationFacts[closure]
                local needed = castCaptures?[closure]
                local facts = point.facts
                local restrictions = comparisonInputs[point] or {}
                ---@param subject integer
                ---@param fact? integer
                ---@return integer?
                local function captureTruth(subject, fact)
                    if graph.castTargets[subject] then
                        return canCaptureCast(needed, point, subject) and fact or nil
                    end
                    if stableCapture(graph, subject) then
                        return fact
                    end
                    if fact and fact & nilBit == 0 and fact & nonNil ~= 0
                    and not graph.capturedWrites[subject] and not canWriteAgain(point, subject) then
                        return nonNil
                    end
                    return nil
                end
                if captured then
                    if captured.casts then
                        for declaration, alternatives in pairs(captured.casts) do
                            if castInputs?[point]?[declaration] ~= alternatives
                            or not canCaptureCast(needed, point, declaration) then
                                captured.casts[declaration] = nil
                            end
                        end
                    end
                    for declaration, fact in pairs(captured.truth) do
                        captured.truth[declaration] = factsFlow.mergeFacts(fact, captureTruth(declaration, facts?[declaration]))
                    end
                    for declaration, calls in pairs(captured.calls) do
                        if graph.castTargets[declaration] and not canCaptureCast(needed, point, declaration) then
                            captured.calls[declaration] = nil
                            goto continue
                        end
                        for comparison, equal in pairs(calls) do
                            local restriction = restrictions[comparison.subject]
                            local present = equal and restriction?.included?[comparison.value]
                                                   or not equal and restriction?.excluded[comparison.value]
                            if not present then
                                calls[comparison] = nil
                            end
                        end
                        ::continue::
                    end
                else
                    captured = { truth = {}, calls = {}, paired = build.paired }
                    creationFacts[closure] = captured
                    if needed and castInputs then
                        for declaration in pairs(needed) do
                            local alternatives = castInputs[point]?[declaration]
                            if alternatives and (#alternatives > 1 or #alternatives[1] > 0)
                            and canCaptureCast(needed, point, declaration) then
                                captured.casts = captured.casts or {}
                                captured.casts[declaration] = alternatives
                            end
                        end
                    end
                    if facts then
                        for subject, fact in pairs(facts) do
                            if type(subject) == 'number' then
                                captured.truth[subject] = captureTruth(subject, fact)
                            end
                        end
                    end
                    for subject, restriction in pairs(restrictions) do
                        local declaration
                        if type(subject) == 'number' then
                            declaration = subject
                        elseif subject.call then
                            declaration = subject.root
                        end
                        if declaration and (canCaptureCast(needed, point, declaration)
                        or type(subject) == 'table' and stableCapture(graph, declaration)) then
                            for _, comparison in ipairs(build.comparisons[subject]) do
                                local included = restriction.included?[comparison.value]
                                if included or restriction.excluded[comparison.value] then
                                    local calls = captured.calls[declaration] or {}
                                    calls[comparison] = included == true
                                    captured.calls[declaration] = calls
                                end
                            end
                        end
                    end
                end
            end
        end
    end
end

--- 提取闭包可继承的比较条件。
---@param build VM.FlowBuild
---@param creation? VM.FlowCreationFact
---@return VM.FlowComparisonState?
local function inheritedComparisons(build, creation)
    if not creation or not next(build.graph.castTargets) then return nil end
    local initial
    for declaration, guards in pairs(creation.calls) do
        if not build.graph.castTargets[declaration] then goto continue end
        for comparison, equal in pairs(guards) do
            local subject = comparison.subject
            subjects.comparisonOf(build.comparisons, subject, comparison.value, comparison.order)
            initial = initial or {}
            local restriction = initial[subject] or { excluded = {} }
            if equal then
                restriction.included = restriction.included or {}
                restriction.included[comparison.value] = true
            else
                restriction.excluded[comparison.value] = true
            end
            initial[subject] = restriction
        end
        ::continue::
    end
    return initial
end

--- 将创建点的事实应用到捕获变量的读点。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param creationFacts VM.FlowCreationFacts
---@param captures? table<integer, integer>
local function applyCreationFacts(ast, graph, creationFacts, captures)
    for read, declaration in pairs(captures or graph.definitions) do
        local owner = graph.readOwners[read]
        local localOwner = graph.localOwners[declaration]
        if  owner and localOwner and owner ~= localOwner
        and ast.data[read] == ast.data[declaration]
        and stableCapture(graph, declaration) then
            local flowRead = graph.flowReads[read] or {}
            local existing = flowRead.fact
            local fact = existing
            local inheritedCalls
            while owner and owner ~= localOwner do
                local creation = creationFacts[owner]
                for comparison, equal in pairs(creation?.calls[declaration] or {}) do
                    inheritedCalls = inheritedCalls or {}
                    inheritedCalls[comparison] = equal
                end
                local inherited = creation?.truth[declaration]
                if inherited then
                    if not fact then
                        fact = inherited
                    else
                        local allowed = fact & inherited & all
                        if allowed == 0 then
                            fact = existing
                            break
                        end
                        fact = allowed | ((fact | inherited) & openRead)
                    end
                end
                owner = graph.fieldScopeParents[owner]
            end
            if owner == localOwner then
                if fact ~= existing then
                    flowRead.root = declaration
                    flowRead.fact = fact
                    graph.flowReads[read] = flowRead
                end
                if inheritedCalls then
                    local calls = flowRead.callComparisons or {}
                    for comparison, equal in pairs(inheritedCalls) do
                        local subject = comparison.subject
                        assert(type(subject) == 'table')
                        calls[#calls+1] = {
                            call = assert(subject.call),
                            booleanTest = subject.booleanTest,
                            value = comparison.value,
                            equal = equal,
                        }
                    end
                    table.sort(calls, function (left, right)
                        return left.call < right.call
                    end)
                    flowRead.callComparisons = calls
                    graph.flowReads[read] = flowRead
                end
            end
        elseif owner and localOwner and owner ~= localOwner and not graph.castTargets[declaration]
        and ast.data[read] == ast.data[declaration] then
            local callback = creationFacts[owner]?.locals?[declaration]
            if callback and not graph.localWriteTargets[read] then
                local flowRead = graph.flowReads[read] or {}
                flowRead.callback = callback
                graph.flowReads[read] = flowRead
            end
            while owner and graph.fieldScopeParents[owner] ~= localOwner do
                owner = graph.fieldScopeParents[owner]
            end
            local creation = owner and creationFacts[owner]
            if creation?.paired then
                local sources = graph.valueReads[read]
                if sources and #sources == 2 and sources[1] == declaration
                and creation.paired(declaration, creation.truth, owner) == sources[2] then
                    graph.valueReads[read] = { sources[2] }
                end
            end
            if creation?.truth[declaration] == nonNil then
                local flowRead = graph.flowReads[read] or {}
                flowRead.root = declaration
                flowRead.fact = (flowRead.fact or all) & ~nilBit
                graph.flowReads[read] = flowRead
            end
            local comparisons = creation?.initialCalls?[declaration]
            local sources = graph.valueReads[read]
            if comparisons and graph.parameters[declaration] and sources and sources[1] == declaration then
                local flowRead = graph.flowReads[read] or {}
                flowRead.initialCallComparisons = comparisons
                graph.flowReads[read] = flowRead
            end
        end
    end
end

return {
    recordCreationFacts = recordCreationFacts,
    inheritedComparisons = inheritedComparisons,
    applyCreationFacts = applyCreationFacts,
}
