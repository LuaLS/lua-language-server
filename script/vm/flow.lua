local guide = require 'parser.guide'
local plan = require 'vm.flow-plan'
local arrayFlow = require 'vm.flow-array'
local appendFlow = require 'vm.flow-append'
local collectMutations = require 'vm.flow-mutation'
local collectCapturedWrites = require 'vm.flow-captured-writes'
local comparisonFlow = require 'vm.flow-comparison'
local linkedFlow = require 'vm.flow-linked'
local returnFields = require 'vm.return-fields'
local returnedTable = require 'vm.returned-table'
local masks = require 'vm.flow-mask'
local builder = require 'vm.flow-build'
local facts = require 'vm.flow-facts'
local casts = require 'vm.flow-cast'
local closures = require 'vm.flow-closure'

local truthy = masks.truthy
local falseBit = masks.falseBit
local nilBit = masks.nilBit
local nonNil = masks.nonNil
local falsy = masks.falsy
local all = masks.all

---@alias VM.FlowKey string|number|boolean
---@alias VM.FlowFieldEffects true|{ keys?: table<VM.FlowKey, true|'private'>, numeric?: true, nonNil?: true }
---@alias VM.FlowCallback { callee: integer, position: integer, write?: VM.FlowRead }
---@alias VM.ArrayBound { node: integer, binding: integer, nextIndex: boolean, numericLoop?: true }
---@alias VM.FlowKeyedSubject { root: integer, global?: string, key: VM.FlowKey, dynamicIndex?: true, indexParent?: VM.FlowKey, indexField?: VM.FlowKey, captured?: true, hasFieldTests?: true, hasFieldAssertions?: true, assertedField?: VM.FlowKeyedSubject, callback?: VM.FlowCallback, inherited?: VM.FlowKeyedSubject, fieldCall?: integer, booleanTest?: true, shortCircuit?: true, arrayKeys?: VM.FlowKey[], arrayBound?: VM.ArrayBound, arrayFlag?: integer, arrayExclude?: integer, typeNode?: integer, call?: integer, argument?: integer, noReturn?: true, wrapper?: true, guardedComparison?: VM.FlowCallComparison }
---@alias VM.FlowFields table<integer|string, table<VM.FlowKey, VM.FlowKeyedSubject>>
---@alias VM.FlowTypes table<integer, table<string, VM.FlowKeyedSubject>>
---@alias VM.FlowValueSubject integer|VM.FlowKeyedSubject
---@alias VM.FlowComparison { root: integer, subject: VM.FlowValueSubject, value: VM.FlowKey, order: integer, checkFacts?: true }
---@alias VM.FlowComparisons table<VM.FlowValueSubject, VM.FlowComparison[]>
---@alias VM.FlowSubject VM.FlowValueSubject|VM.FlowComparison
---@alias VM.FlowFieldComparison { key: VM.FlowKey, value: VM.FlowKey, equal: boolean }
---@alias VM.FlowCallComparison { call: integer, value: VM.FlowKey, equal: boolean, tag?: integer, booleanTest?: true, guard?: integer, truthyCall?: integer, assertion?: integer, argument?: integer, nonNilOnly?: true, shortCircuit?: 'receiver'|'field' }
---@alias VM.FlowCallAssertion { call: integer, index: integer, wrapper?: true, nonNilOnly?: true }
---@alias VM.FlowTerminalFact { call: integer, fact: integer }
---@alias VM.FlowFieldFact { key: VM.FlowKey, truthy: boolean, directRead?: boolean }
---@alias VM.PackCondition { fact?: integer, restriction?: VM.FlowComparisonRestriction, terminalFacts?: VM.FlowTerminalFact[], callComparisons?: VM.FlowCallComparison[] }
---@alias VM.FlowRead { reader?: VM.ReadProof, root?: integer, nonEmpty?: true|integer, firstElement?: true|integer, arrayBound?: VM.ArrayBound, nonEmptyArguments?: table<integer, integer>, mutations?: VM.TableArgument[], receiverMutations?: VM.TableArgument[], arrayMutations?: VM.TableArgument[], fieldSource?: integer, nonNilDefaults?: integer[], nonNilEffects?: VM.FieldWrite[], guardedTruthy?: true, callback?: VM.FlowCallback, fieldTest?: true, fact?: integer, implies?: integer[], impliedBy?: integer, tagTest?: VM.FlowCallComparison, sourceFacts?: table<integer, integer>, initialCallComparisons?: VM.FlowCallComparison[], comparisons?: { included?: VM.FlowKey[], excluded?: VM.FlowKey[] }, fieldComparisons?: VM.FlowFieldComparison[], callComparisons?: VM.FlowCallComparison[], callAssertions?: VM.FlowCallAssertion[], terminalFacts?: VM.FlowTerminalFact[], fieldFacts?: VM.FlowFieldFact[], returnFacts?: table<integer, VM.PackCondition> }
---@alias VM.FlowSourceGuards { all: integer, edges: table<VM.FlowEdge, integer> }
---@alias VM.FlowEdge { target: VM.FlowPoint, subject?: VM.FlowSubject, fact?: integer, clear?: boolean, checkFacts?: boolean, comparisonEqual?: boolean }
---@alias VM.FlowCastAction { node: integer, key: string, mode: 'replace'|'add'|'remove' }
---@alias VM.FlowCastSequence VM.FlowCastAction[]
---@alias VM.FlowCastAlternatives VM.FlowCastSequence[]
---@alias VM.FlowCastState table<VM.FlowSubject, VM.FlowCastAlternatives>
---@alias VM.FlowPredecessor { point: VM.FlowPoint, edge: VM.FlowEdge }
---@alias VM.FlowInitialCallGuard { edge: VM.FlowEdge, comparison: VM.FlowCallComparison }
---@alias VM.ReturnFlow { returns: integer[], fallsThrough: boolean, fallthroughCalls?: integer[], guards?: VM.ReturnGuards, nonNilFields?: VM.ReturnFields }
---@alias VM.FlowCreationFact {
---    truth: table<integer, integer?>,
---    calls: table<integer, table<VM.FlowComparison, boolean>>,
---    initialCalls?: table<integer, VM.FlowCallComparison[]>,
---    paired?: VM.PairedSource,
---    casts?: VM.FlowCastState,
---    fields?: VM.FlowKeyedSubject[],
---    locals?: table<integer, VM.FlowCallback>,
--- }
---@alias VM.FlowCreationFacts table<integer, VM.FlowCreationFact>
---@alias VM.FlowTerminalGuard { call: integer, entry: VM.FlowPoint, callEntry: VM.FlowPoint, skipped: VM.FlowPoint, join: VM.FlowPoint }

---@alias VM.FlowBuild {
---    proofs?: VM.ClosureReadProofs,
---    ast: LuaParser.Ast,
---    graph: VM.Graph,
---    arrays?: VM.FlowKeyedSubject[],
---    arrayFlags?: table<integer, VM.FlowKeyedSubject>,
---    fields: VM.FlowFields,
---    indexGuards?: table<integer, VM.FlowKeyedSubject[]>,
---    lastFieldReads?: table<VM.FlowKey, integer>,
---    writtenKeys?: table<VM.FlowKey, true>,
---    readers?: table<integer|string, table<VM.FlowPoint, VM.FlowReader>>,
---    comparisons: VM.FlowComparisons,
---    types: VM.FlowTypes,
---    linkedWrites?: table<integer, VM.FlowLinkedWrite|false>,
---    paired?: VM.PairedSource,
---    pendingConditions?: VM.LinkedCondition[],
---    links?: VM.FlowLinks,
---    tags?: table<integer, VM.FlowTags>,
---    mayRepeat?: true,
---    terminalGuards?: VM.FlowTerminalGuard[],
---    unreachable?: table<integer, boolean>,
---    hasIsolatedWrites?: true,
---    hasAppends?: true,
---    tableArguments?: VM.TableArgumentBuild[],
---    hasWriteCandidates?: true,
---}

---@alias VM.FlowEventKind 'read'|'closure'|'call'|'write'|'field-write'|'clear-fields'
---@class VM.FlowEvent
---@field kind VM.FlowEventKind
---@field node? integer 读取、闭包创建或调用节点
---@field callee? integer 稳定被调函数
---@field capturedWrites? VM.CapturedWrites 被调函数及直接传入的回调对捕获变量的写入
---@field effects? VM.FlowFieldEffects 局部函数直接改写的键，true 表示可能清空任意键
---@field declaration? integer 写入的局部声明
---@field source? integer 写入来源节点
---@field key? VM.FlowKey 字段键；动态键记为 clear-fields
---@field write? VM.FieldWrite 字段写入记录
---@field separate? true 接收者可排除共享环境
---@field dynamic? VM.FlowBuild 动态下标写入的绑定上下文
---@field isolatedRoot? integer 未逃逸的动态写入接收者
---@field childRoot? integer 通过固定字段向子表写入的根绑定

---@class VM.FlowPoint
---@field edges VM.FlowEdge[]
---@field node? integer 语句节点
---@field lastCall? integer
---@field truthTest? integer
---@field fillsMissing? true
---@field events? VM.FlowEvent[]
---@field assertions? table<VM.FlowSubject, integer>
---@field writeFacts? table<integer, true|integer> 非空字面量记为 true，直接复制局部变量时记录来源绑定。
---@field pendingFact? VM.FlowSubject|true # 首次或多项变化时为 true
---@field firstCall? integer
---@field firstCapturedWrite? integer 首次调用可能改写捕获变量的函数
---@field firstWrite? integer 局部变量的首次写入
---@field firstFieldWrite? integer 固定或动态字段的首次写入
---@field casts? table<VM.FlowSubject, VM.FlowCastAction[]>
---@field facts? table<VM.FlowSubject, integer?>

---@class VM.FlowScope
---@field parent? VM.FlowScope
---@field labels table<string, VM.FlowPoint|false|nil>

---@alias VM.FlowJump { point: VM.FlowPoint, scope: VM.FlowScope, name?: string, following?: VM.FlowPoint }

--- 独立检查语句可达性，只使用控制流的事实，不把声明类型作为不可达证明。
---@async
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param root integer
---@param unreachable table<integer, boolean>
---@param terminates async fun(call: integer): boolean
function ls.vm.findUnreachable(ast, graph, root, unreachable, terminates)
    local jumps = {}
    ---@type VM.FlowBuild
    local build = {
        ast = ast, graph = graph, fields = {}, comparisons = {}, types = {},
        unreachable = unreachable,
    }
    local entry = builder.buildFlow(build, root, jumps, { edges = {} }, terminates)
    if not entry then
        return
    end
    builder.resolveJumps(jumps)
    for _, point in ipairs(facts.solveFacts(graph, entry)) do
        if point.node then
            unreachable[point.node] = nil
        end
    end
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param root integer
---@param owner integer 主块或所属函数节点
---@param proofs VM.ClosureReadProofs
---@param creationFacts VM.FlowCreationFacts
---@param callBlocks? table<integer, VM.FlowLocalCallBlock>
---@param fieldCalls? table<integer, integer>
---@param restored? boolean
local function analyzeBlock(ast, graph, root, owner, proofs, creationFacts, callBlocks, fieldCalls, restored)
    local jumps = {}
    ---@type VM.FlowBuild
    local build = {
        ast = ast,
        graph = graph,
        proofs = proofs,
        fields = {},
        comparisons = {},
        types = {},
    }
    ---@type VM.FlowPoint
    local exit = { edges = {} }
    local entry = builder.buildFlow(build, root, jumps, exit)
    if not entry then
        return
    end
    builder.resolveJumps(jumps)
    if build.pendingConditions then linkedFlow.validate(build, entry, all) end
    if build.hasIsolatedWrites then
        ls.vm.restrictUnescapedFieldWrites(build, entry, owner, proofs)
    end
    facts.recordTerminalGuardFacts(build)
    local creation = creationFacts[owner]
    if creation?.fields then
        for _, guard in ipairs(creation.fields) do
            local ownerKey = guard.global or guard.root
            local fields = build.fields[ownerKey] or {}
            local field = fields[guard.key] or { root = guard.root, global = guard.global, key = guard.key }
            field.inherited = guard
            fields[guard.key] = field
            build.fields[ownerKey] = fields
        end
    end
    local reached = facts.solveFacts(graph, entry, nil, creation)
    local returns = {}
    local nonNilFields
    local tableReads = proofs.capturedKeySites?[owner] or {}
    local argumentReads = (build.writtenKeys or build.hasIsolatedWrites) and tableReads or nil
    local trackEffects = owner == ast.root and graph.callWrites
    local exits = (callBlocks or trackEffects) and {} or nil
    local fallsThrough = false
    local inherited = creation?.casts
    local castPredecessors = inherited and #jumps > 0 and {} or nil
    for _, point in ipairs(reached) do
        if argumentReads and point.node then
            appendFlow.recordAssignment(build, owner, point.node, argumentReads)
        end
        if build.hasWriteCandidates and point.firstCall then
            ls.vm.recordTableArguments(ast, graph, point, tableReads)
        end
        if point.firstCall then
            if build.arrays then arrayFlow.recordArguments(build, point) end
            appendFlow.recordArguments(build, owner, point, argumentReads)
        end
        if point.casts and not castPredecessors then
            castPredecessors = {}
        end
        if point == exit then
            fallsThrough = true
            if exits then
                exits[#exits+1] = point
            end
        elseif point.node and ast.kind[point.node] == 'return' then
            returns[#returns+1] = point.node
            if nonNilFields ~= false and owner ~= ast.root then
                nonNilFields = returnFields.collect(build, point, nonNilFields, nonNil, nilBit)
            end
            if exits then
                exits[#exits+1] = point
            end
        end
    end
    table.sort(returns)
    local predecessors = {}
    local sourceGuards = {}
    local callGuards = {}
    local clearsFacts = false
    for _, point in ipairs(reached) do
        for _, edge in ipairs(point.edges) do
            if facts.canFollow(graph, point, edge) then
                local incoming = predecessors[edge.target] or {}
                incoming[#incoming+1] = point
                predecessors[edge.target] = incoming
                if castPredecessors then
                    local castIncoming = castPredecessors[edge.target] or {}
                    castIncoming[#castIncoming+1] = { point = point, edge = edge }
                    castPredecessors[edge.target] = castIncoming
                end
                clearsFacts = clearsFacts or edge.clear == true
                local subject, fact = edge.subject, edge.fact
                local compared = type(subject) == 'table' and subject.subject
                local binding = type(subject) == 'number' and subject
                if type(subject) == 'table' and type(compared) == 'number'
                and subject.value == false and edge.comparisonEqual ~= nil then
                    binding = compared
                    fact = edge.comparisonEqual and falseBit or (truthy | nilBit)
                end
                if  binding and fact and graph.reassignedLocals[binding]
                and not graph.capturedWrites[binding] and not graph.castTargets[binding] then
                    local guards = sourceGuards[binding] or { all = all, edges = {} }
                    guards.edges[edge] = fact & all
                    sourceGuards[binding] = guards
                    if point.truthTest and build.linkedWrites and fact & nilBit == 0 then
                        linkedFlow.guard(build, point, binding, truthy, all)
                    end
                end
                if  type(subject) == 'table'
                and type(compared) == 'table'
                and compared.call
                and edge.comparisonEqual ~= nil then
                    local root = compared.root
                    if  (graph.declaredTypes[root] or graph.parameters[root]?.typeNode)
                    and graph.reassignedLocals[root]
                    and not graph.capturedWrites[root]
                    and not graph.castTargets[root] then
                        local guards = callGuards[root] or {}
                        guards[#guards+1] = {
                            edge = edge,
                            comparison = {
                                call = compared.call,
                                booleanTest = compared.booleanTest,
                                value = subject.value,
                                equal = edge.comparisonEqual,
                            },
                        }
                        callGuards[root] = guards
                    end
                end
            end
        end
    end
    if restored and callBlocks and exits then
        -- 跨函数写入证明仍需要本轮的调用位置、可达性与前驱。
        callBlocks[owner] = { entry = entry, reached = reached, predecessors = predecessors, exits = exits }
        return
    end
    local fallthroughCalls
    if fallsThrough and entry ~= exit then
        fallthroughCalls = {}
        for _, incoming in ipairs(predecessors[exit] or {}) do
            if not incoming.lastCall then
                fallthroughCalls = nil
                break
            end
            fallthroughCalls[#fallthroughCalls+1] = incoming.lastCall
        end
    end
    graph.returnFlows[owner] = {
        returns = returns,
        fallsThrough = fallsThrough,
        fallthroughCalls = fallthroughCalls,
        nonNilFields = nonNilFields or nil,
    }

    local guards = closures.inheritedComparisons(build, creation)
    for _, known in pairs(build.comparisons) do
        table.sort(known, function (left, right)
            return left.order < right.order
        end)
    end
    local comparisonInputs = comparisonFlow.solve(
        graph, entry, build.comparisons, facts.canFollow, facts.invalidatesComparison, guards
    )
    if owner ~= ast.root and (#returns > 1 or fallsThrough and #returns > 0) then
        graph.returnFlows[owner].guards = comparisonFlow.returnGuards(
            build, owner, exit, comparisonInputs, reached, truthy, falsy
        )
    end
    local castInputs
    if castPredecessors then
        castInputs = casts.solveCastStates(graph, entry, reached, castPredecessors, inherited)
    elseif inherited then
        castInputs = {}
        for _, point in ipairs(reached) do
            castInputs[point] = inherited
        end
    end
    if castInputs then
        casts.recordCastReads(build, reached, castInputs)
    end
    local castOverridden = {}
    for read in pairs(graph.castReads) do
        local declaration = graph.definitions[read]
        if declaration then
            castOverridden[declaration] = true
        end
    end
    if not clearsFacts and build.linkedWrites then
        build.paired = linkedFlow.pairWrites(build, sourceGuards, nilBit, nonNil)
    end
    facts.recordReadFacts(build, comparisonInputs, reached, castOverridden, predecessors)
    closures.recordCreationFacts(build, reached, predecessors, comparisonInputs, creationFacts, castInputs, proofs.castCaptures)
    ls.vm.readLocalWrites(build, owner, entry, reached, predecessors, proofs,
        not clearsFacts and sourceGuards or {}, not clearsFacts and callGuards or {}, creationFacts)
    collectMutations(build, reached, predecessors, nonNilFields or nil)
    if build.hasAppends then appendFlow.collect(build, owner, reached) end
    if build.tableArguments then appendFlow.collectArguments(build) end
    if owner ~= ast.root then
        local hasReturnedTable = false
        for _, statement in ipairs(returns) do
            local read = returnedTable.readPoint(ast, statement)
            if read then
                tableReads[read] = true
                hasReturnedTable = true
            end
        end
        if hasReturnedTable and proofs.fieldEffects then returnedTable.linkCalls(ast, graph, owner, reached, tableReads) end
    end
    local exitWrites = ls.vm.readFieldWrites(build, entry, reached, predecessors, tableReads, (fieldCalls or trackEffects) and exits or nil)
    if trackEffects then
        graph.definiteCalls = exitWrites or {}
    end
    if callBlocks and exits then
        callBlocks[owner] = { entry = entry, reached = reached, predecessors = predecessors, exits = exits, exitWrites = exitWrites }
    end
end

---@type VM.ReturnFlow
local emptyFunctionFlow = { returns = {}, fallsThrough = true }

---@param graph VM.Graph
---@param node integer
---@param creation? VM.FlowCreationFact
---@return boolean
local function inherits(graph, node, creation)
    if graph.inheritedFlows?[graph.functionParents[node]]
    or creation and (creation.fields or creation.locals or next(creation.truth) or next(creation.calls) or creation.initialCalls or creation.casts) then
        graph.inheritedFlows = graph.inheritedFlows or {}
        graph.inheritedFlows[node] = true
        return true
    end
    return false
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@param proofs VM.ClosureReadProofs
---@param creationFacts VM.FlowCreationFacts
---@param callBlocks? table<integer, VM.FlowLocalCallBlock>
---@param fieldCalls? table<integer, integer>
---@param previous? VM.PreviousFlow
---@param eligible? table<integer, integer[]>
local function analyzeFunction(ast, graph, node, proofs, creationFacts, callBlocks, fieldCalls, previous, eligible)
    local parameters = ast.first[node]
    local body = ast.next[parameters]
    if body and not callBlocks and not ast.first[body] then
        graph.returnFlows[node] = emptyFunctionFlow
    elseif body then
        local reads = eligible and eligible[node]
        if inherits(graph, node, creationFacts[node]) then reads = nil end
        if previous and reads then
            ls.vm.restoreFunctionFlow(previous.graph, graph, node, reads)
            if callBlocks and ls.vm.needsCallBlock(ast, graph, proofs, reads) then
                analyzeBlock(ast, graph, body, node, proofs, creationFacts, callBlocks, nil, true)
            end
        else
            analyzeBlock(ast, graph, body, node, proofs, creationFacts, callBlocks, fieldCalls)
        end
    end
end

---@param graph VM.Graph
local function finish(graph)
    graph.pendingFlow = nil
    graph.arrayCalls = nil
    graph.crossFunctionWriteSources = nil
    graph.capturedWriters = nil
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param pending VM.PendingFlow
---@param owner? integer
local function resumeFlow(ast, graph, pending, owner)
    local groups = pending.groups
    if owner and not groups[owner] then return end
    local completed = graph.arrayPlans
    graph.arrayPlans = nil
    ---@param group VM.FlowGroup
    local function solve(group)
        local ancestor = groups[graph.functionParents[group.nodes[1]]]
        if ancestor then solve(ancestor) end
        local blocks = pending.localCalls and {} or nil
        for _, node in ipairs(group.nodes) do
            if groups[node] then
                analyzeFunction(ast, graph, node, pending.proofs, pending.creation, blocks)
                groups[node] = nil
            else
                inherits(graph, node, pending.creation[node])
            end
        end
        closures.applyCreationFacts(ast, graph, pending.creation, group.captures)
        if blocks and group.calls then ls.vm.applyLocalCallWrites(ast, graph, blocks, pending.proofs) end
        if not group.children then
            for _, node in ipairs(group.nodes) do pending.creation[node] = nil end
        end
    end
    if owner and plan.independentLeaf(ast, graph, pending, owner) then
        analyzeFunction(ast, graph, owner, pending.proofs, pending.creation)
        groups[owner] = nil
    elseif owner then
        solve(groups[owner])
    else
        for node in guide.eachKind(ast, 'function') do
            if groups[node] then solve(groups[node]) end
        end
    end
    if graph.arrayPlans then appendFlow.checkWrites(ast, graph) end
    if completed then
        for binding, array in pairs(graph.arrayPlans or {}) do completed[binding] = array end
        graph.arrayPlans = completed
    end
    if not next(groups) then finish(graph) end
end

--- 按可达控制流为局部和固定字段读点计算收窄事实。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param previous? VM.PreviousFlow
---@param nodeId? integer
function ls.vm.analyzeFlow(ast, graph, previous, nodeId)
    local owner = nodeId and plan.owner(ast, graph, nodeId)
    if graph.pendingFlow then
        resumeFlow(ast, graph, graph.pendingFlow, owner)
        return
    end
    graph.capturedWriters = collectCapturedWrites(ast, graph)
    local proofs = ls.vm.collectClosureReadProofs(ast, graph)
    local creationFacts = {}
    local fieldCalls = ls.vm.findRootFieldCalls(ast, graph)
    local localCalls = next(graph.capturedWrites) or next(proofs.singleDeclarations)
    local callBlocks = (localCalls or fieldCalls) and {} or nil
    local eligible
    if previous and not fieldCalls and not graph.callWrites and not previous.graph.callWrites then
        eligible = ls.vm.reusableFunctions(previous, graph)
    end
    local groups, captures
    if owner and not previous and not fieldCalls and ls.vm.isLargeGraph(ast) then
        groups, captures = plan.split(ast, graph, proofs)
    end
    analyzeBlock(ast, graph, ast.root, ast.root, proofs, creationFacts, callBlocks, fieldCalls)
    for node in guide.eachKind(ast, 'function') do
        graph.flowCheckpoint?()
        if not groups or not groups[node] then
            analyzeFunction(ast, graph, node, proofs, creationFacts, callBlocks, fieldCalls, previous, eligible)
        end
    end
    closures.applyCreationFacts(ast, graph, creationFacts, captures)
    ls.vm.applyClosureReadProofs(graph, proofs)
    if callBlocks then
        if localCalls then
            ls.vm.applyLocalCallWrites(ast, graph, callBlocks, proofs)
        end
        if fieldCalls then
            ls.vm.applyRootFieldCallWrites(ast, graph, callBlocks, fieldCalls)
        end
    end
    ls.vm.applyDeferredRootFieldWrites(ast, graph)
    if graph.arrayPlans then appendFlow.checkWrites(ast, graph) end
    if groups then
        local pending = { groups = groups, proofs = proofs, creation = creationFacts, localCalls = callBlocks ~= nil }
        graph.pendingFlow = pending
        resumeFlow(ast, graph, pending, owner)
    else
        finish(graph)
    end
end

--- 登记局部重绑及潜在的闭包写入。
---@param graph VM.Graph
---@param declaration integer
---@param target integer
---@param name string
function ls.vm.recordLocalWrite(graph, declaration, target, name)
    graph.reassignedLocals[declaration] = true
    graph.localWriteTargets[target] = true
    if graph.outerLocals?[name] == declaration then
        graph.capturedWrites[declaration] = true
    end
end
