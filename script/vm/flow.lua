local guide = require 'parser.guide'
local literalOf = require 'vm.field-key'.literalOf
local arrayFlow = require 'vm.flow-array'
local appendFlow = require 'vm.flow-append'
local collectMutations = require 'vm.flow-mutation'
local sourceFlow = require 'vm.flow-sources'
local collectCapturedWrites = require 'vm.flow-captured-writes'
local comparisonFlow = require 'vm.flow-comparison'
local linkedFlow = require 'vm.flow-linked'
local indexGuard = require 'vm.index-guard'
local returnFields = require 'vm.return-fields'
local returnedTable = require 'vm.returned-table'

---@alias VM.FlowKey string|number|boolean
---@alias VM.FlowFieldEffects true|{ keys?: table<VM.FlowKey, true|'private'>, numeric?: true, nonNil?: true }
---@alias VM.FlowCallback { callee: integer, position: integer, write?: VM.FlowRead }
---@alias VM.ArrayBound { node: integer, binding: integer, nextIndex: boolean }
---@alias VM.FlowKeyedSubject { root: integer, global?: string, key: VM.FlowKey, captured?: true, hasFieldTests?: true, hasFieldAssertions?: true, assertedField?: VM.FlowKeyedSubject, callback?: VM.FlowCallback, inherited?: VM.FlowKeyedSubject, fieldCall?: integer, booleanTest?: true, shortCircuit?: true, arrayKeys?: VM.FlowKey[], arrayBound?: VM.ArrayBound, arrayFlag?: integer, arrayExclude?: integer, typeNode?: integer, call?: integer, argument?: integer, noReturn?: true, wrapper?: true, guardedComparison?: VM.FlowCallComparison }
---@alias VM.FlowFields table<integer|string, table<VM.FlowKey, VM.FlowKeyedSubject>>
---@alias VM.FlowTypes table<integer, table<string, VM.FlowKeyedSubject>>
---@alias VM.FlowValueSubject integer|VM.FlowKeyedSubject
---@alias VM.FlowComparison { root: integer, subject: VM.FlowValueSubject, value: VM.FlowKey, order: integer, checkFacts?: true }
---@alias VM.FlowComparisons table<VM.FlowValueSubject, VM.FlowComparison[]>
---@alias VM.FlowSubject VM.FlowValueSubject|VM.FlowComparison
---@alias VM.FlowFieldComparison { key: VM.FlowKey, value: VM.FlowKey, equal: boolean }
---@alias VM.FlowCallComparison { call: integer, value: VM.FlowKey, equal: boolean, tag?: integer, booleanTest?: true, guard?: integer, assertion?: integer, argument?: integer, nonNilOnly?: true, shortCircuit?: 'receiver'|'field' }
---@alias VM.FlowCallAssertion { call: integer, index: integer, wrapper?: true, nonNilOnly?: true }
---@alias VM.FlowTerminalFact { call: integer, fact: integer }
---@alias VM.FlowFieldFact { key: VM.FlowKey, truthy: boolean, directRead?: boolean }
---@alias VM.PackCondition { fact?: integer, restriction?: VM.FlowComparisonRestriction, terminalFacts?: VM.FlowTerminalFact[] }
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

local truthy   = 1 << 0
local falseBit = 1 << 1
local nilBit   = 1 << 2
local openRead = 1 << 3
local directRead = 1 << 4
local nonNil   = truthy | falseBit
local falsy    = falseBit | nilBit
local all      = truthy | falsy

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

---@param from VM.FlowPoint
---@param target? VM.FlowPoint
---@param subject? VM.FlowSubject
---@param fact? integer
---@param clear? boolean
---@param checkFacts? boolean
---@param comparisonEqual? boolean
local function connect(from, target, subject, fact, clear, checkFacts, comparisonEqual)
    if target then
        from.edges[#from.edges+1] = {
            target = target,
            subject = subject,
            fact = fact,
            clear = clear,
            checkFacts = checkFacts,
            comparisonEqual = comparisonEqual,
        }
    end
end

--- 按求值顺序登记一个事件，读取与副作用的位置由此可比较。
---@param point VM.FlowPoint
---@param event VM.FlowEvent
local function addEvent(point, event)
    local events = point.events
    if not events then
        events = {}
        point.events = events
    end
    events[#events+1] = event
    if event.kind == 'call' and not point.firstCall then
        point.firstCall = #events
    elseif event.kind == 'write' and not point.firstWrite then
        point.firstWrite = #events
    end
    if not point.firstFieldWrite and (event.kind == 'field-write' or event.kind == 'clear-fields' or event.effects) then
        point.firstFieldWrite = #events
    end
    if event.capturedWrites and not point.firstCapturedWrite then
        point.firstCapturedWrite = #events
    end
end

--- 读取字段接收者之后的固定字面量键。
---@param ast LuaParser.Ast
---@param receiver? integer
---@return VM.FlowKey?
function ls.vm.getFixedFieldKey(ast, receiver)
    local key = ast.next[receiver]
    local kind = ast.kind[key]
    if kind == 'field-name' or kind == 'string' or kind == 'integer' or kind == 'float' or kind == 'boolean' then
        return ast.data[key]
    end
    if key and (kind == 'unary' or kind == 'paren') then
        return (literalOf(ast, key))
    end
end

local fieldKey = ls.vm.getFixedFieldKey

---@param build VM.FlowBuild
---@param node? integer
---@param create? boolean
---@param executedChain? boolean
---@return VM.FlowValueSubject?
local function subjectOf(build, node, create, executedChain)
    local ast = build.ast
    local graph = build.graph
    local fields = build.fields
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    local kind = ast.kind[node]
    if kind == 'read' then
        return graph.definitions[node]
    end
    if kind ~= 'field' and kind ~= 'method' and not (executedChain and kind == 'safe-field') then
        return nil
    end
    local receiver = ast.first[node]
    if ast.kind[receiver] ~= 'read' then return nil end
    local root = graph.definitions[receiver]
    local global = not root and sourceFlow.globalName(ast, graph, receiver) or nil
    local owner = root or global
    local key = fieldKey(ast, receiver)
    if not owner or key == nil then return nil end
    local known = fields[owner]
    local field = known?[key]
    if not field and create then
        known = known or {}
        field = { root = root or 0, global = global, key = key }
        if root and graph.capturedWrites[root] then field.captured = true end
        known[key] = field
        fields[owner] = known
    end
    return field
end

---@param build VM.FlowBuild
---@param node? integer
---@param executedChain? boolean
---@return VM.FlowValueSubject?
local function guardSubject(build, node, executedChain)
    local subject = subjectOf(build, node, true, executedChain)
    if subject then return subject end
    local ast = build.ast
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    local name = sourceFlow.globalName(ast, build.graph, node)
    if not name then return nil end
    local globals = build.fields[0] or {}
    build.fields[0] = globals
    globals[name] = globals[name] or { root = 0, key = name }
    return globals[name]
end

---@param build VM.FlowBuild
---@param node? integer
---@param literal? VM.FlowKey
---@return VM.FlowValueSubject?
local function comparisonSubjectOf(build, node, literal)
    if literal == nil then return guardSubject(build, node) end
    local subject = subjectOf(build, node, true)
    if subject then return subject end
    local ast = build.ast
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    if not node or ast.kind[node] ~= 'call' or ls.vm.hasSafeChain(ast, node) then
        return nil
    end
    local argument, selector = indexGuard.arguments(ast, node)
    if not argument or selector and (type(literal) ~= 'boolean' or ast.kind[selector] ~= 'string' or ast.next[selector]) then
        return nil
    end
    while ast.kind[argument] == 'paren' do argument = ast.first[argument] end
    local receiver
    if ast.kind[argument] == 'binary' and ast.data[argument] == 'and' then
        local left = ast.first[argument]
        receiver = subjectOf(build, left)
        if type(receiver) ~= 'number' then return nil end
        argument = ast.next[left]
    end
    local root = subjectOf(build, argument, true)
    if type(root) == 'number' and not receiver then
        return { root = root, key = node, call = node }
    end
    if type(root) ~= 'table' or receiver and receiver ~= root.root
    or build.graph.capturedWrites[root.root] then
        return nil
    end
    root.hasFieldTests = true
    return { root = root.root, global = root.global, key = root.key, fieldCall = node, shortCircuit = receiver and true or nil }
end

---@param comparisons VM.FlowComparisons
---@param subject VM.FlowValueSubject
---@param value VM.FlowKey
---@param order integer
---@return VM.FlowComparison
local function comparisonOf(comparisons, subject, value, order)
    local known = comparisons[subject] or {}
    comparisons[subject] = known
    for _, comparison in ipairs(known) do
        if comparison.value == value then
            comparison.order = math.min(comparison.order, order)
            return comparison
        end
    end
    local root
    if type(subject) == 'table' then
        root = subject.root
    else
        root = subject
    end
    local comparison = { root = root, subject = subject, value = value, order = order }
    known[#known+1] = comparison
    return comparison
end

---@param kind? string
---@return boolean
local function isCall(kind)
    return kind == 'call' or kind == 'safe-call'
end

---@param build VM.FlowBuild
---@param node? integer
---@return integer?
local function stableFunction(build, node)
    local ast = build.ast
    local graph = build.graph
    while node do
        local kind = ast.kind[node]
        if kind == 'function' then
            return node
        elseif kind == 'paren' then
            node = ast.first[node]
        elseif kind == 'read' then
            local declaration = graph.definitions[node]
            if not declaration or graph.reassignedLocals[declaration] then
                return nil
            end
            node = graph.declaredInitializers[declaration]
        else
            return nil
        end
    end
end

---@param build VM.FlowBuild
---@param facts table<VM.FlowSubject, integer>
---@param node integer
---@param index integer
---@param call? integer
local function collectAssertedGuard(build, facts, node, index, call)
    local ast = build.ast
    local tested, value, equal, booleanTest
    if ast.kind[node] == 'call' then
        tested, value, equal, booleanTest = node, true, true, true
    else
        local left = ast.first[node]
        local right = ast.next[left]
        tested, value = left, literalOf(ast, right)
        if value == nil then
            tested, value = right, literalOf(ast, left)
        end
        if value == nil then return end
        equal = ast.data[node] == '=='
    end
    local target = comparisonSubjectOf(build, tested, value)
    if type(target) ~= 'table' or target.shortCircuit or build.graph.capturedWrites[target.root] then return end
    local inner = target.call or target.fieldCall
    if not inner then return end
    local field
    if target.fieldCall then
        field = build.fields[target.global or target.root][target.key]
        field.hasFieldAssertions = true
    end
    facts[{
        root = target.root, key = inner, call = inner, assertedField = field,
        guardedComparison = {
            call = inner, value = value, equal = equal, booleanTest = booleanTest,
            assertion = call, argument = index,
        },
    }] = truthy
end

---@param build VM.FlowBuild
---@param facts table<VM.FlowSubject, integer>
---@param node integer
---@param index integer
---@param call? integer
local function collectArgumentTruth(build, facts, node, index, call)
    local ast = build.ast
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    if ast.kind[node] == 'binary' and ast.data[node] == 'and' then
        local left = ast.first[node]
        local right = ast.next[left]
        if left and right then
            collectArgumentTruth(build, facts, left, index, call)
            collectArgumentTruth(build, facts, right, index, call)
        end
        return
    end
    local operator = ast.kind[node] == 'binary' and ast.data[node]
    if operator == '==' or ast.kind[node] == 'call' then
        collectAssertedGuard(build, facts, node, index, call)
        return
    end
    local fact = truthy
    if operator == '~=' or operator == '!=' then
        local left = ast.first[node]
        local right = ast.next[left]
        if ast.kind[left] == 'nil' then
            node = right
        elseif ast.kind[right] == 'nil' then
            node = left
        else
            collectAssertedGuard(build, facts, node, index, call)
            return
        end
        fact = nonNil
    end
    local subject = subjectOf(build, node, true)
    if not subject then return end
    local root = type(subject) == 'number' and subject or subject.root
    if build.graph.capturedWrites[root] then return end
    if call then
        local field = type(subject) == 'table' and subject or nil
        if field then
            if build.unreachable or not build.mayRepeat and build.lastFieldReads?[field.key] == node then return end
            field.hasFieldAssertions = true
        end
        subject = { root = root, key = call, call = call, argument = index, assertedField = field }
    end
    facts[subject] = (facts[subject] or all) & fact
end

---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param callee? integer
---@param signature? table<integer, VM.NarrowArgument>
---@param call? integer
local function collectArgumentAssertions(build, point, callee, signature, call)
    local ast = build.ast
    local graph = build.graph
    local types = build.types
    local argument = ast.next[callee]
    local index = 1
    local facts = {}
    while argument do
        local assertion = signature?[index]
        if call or assertion?.truthy then
            collectArgumentTruth(build, facts, argument, index, call)
        end
        local declaration = ast.kind[argument] == 'read' and graph.definitions[argument]
        if assertion and declaration then
            for _, typeNode in ipairs(assertion.types or {}) do
                local known = types[declaration] or {}
                local name = ast.data[typeNode]
                local subject = known[name] or { root = declaration, key = name, typeNode = typeNode }
                known[name] = subject
                types[declaration] = known
                facts[subject] = truthy
            end
        end
        argument = ast.next[argument]
        index = index + 1
    end
    if next(facts) then
        point.assertions = facts
    end
end

---@param point VM.FlowPoint
---@param declaration? integer
---@param source? integer
local function addWrite(point, declaration, source)
    if declaration then
        addEvent(point, { kind = 'write', declaration = declaration, source = source or declaration })
    end
end

---@param point VM.FlowPoint
---@param key? VM.FlowKey
---@param write? VM.FieldWrite
---@param root? integer
---@param childRoot? integer
---@param separate? true
---@param build? VM.FlowBuild
local function addFieldWrite(point, key, write, root, childRoot, separate, build)
    if key == nil then
        addEvent(point, {
            kind = 'clear-fields',
            isolatedRoot = root,
            childRoot = childRoot,
            write = write,
            separate = separate,
            dynamic = build,
        })
        if not write then
            return
        end
    end
    addEvent(point, { kind = 'field-write', key = key, write = write, separate = separate })
end

---@param build VM.FlowBuild
---@param receiver? integer
---@param key? VM.FlowKey
---@return true?
local function separateFromEnvironment(build, receiver, key)
    local graph = build.graph
    if not receiver or not (key == nil and next(graph.globalGuardNames) or graph.globalGuardNames[key]) then
        return nil
    end
    local binding = graph.definitions[receiver]
    if binding and not ls.vm.mayAliasEnvironment(graph, build.ast, binding) then
        return true
    end
    return nil
end

---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param target? integer
---@param sequence? integer
local function addTargetWrite(build, point, target, sequence)
    local ast = build.ast
    local graph = build.graph
    local declaration = graph.definitions[target]
    if graph.implicitEnvironmentWrites[target] then
        declaration = 0
    end
    addWrite(point, declaration, target)
    if declaration then
        if not build.unreachable then linkedFlow.write(build, point, declaration, target, sequence) end
        local initializer = graph.declaredInitializers[target]
        local node = type(initializer) == 'number' and initializer or nil
        while ast.kind[node] == 'paren' do
            node = ast.first[node]
        end
        local source = ast.kind[node] == 'read' and graph.definitions[node]
        while ast.kind[node] == 'binary' and (ast.data[node] == 'or' or ast.data[node] == '??') do
            local left = ast.first[node]
            local right = ast.next[left]
            while ast.kind[left] == 'paren' do left = ast.first[left] end
            if graph.definitions[left] == declaration then break end
            node = right
            while ast.kind[node] == 'paren' do node = ast.first[node] end
        end
        local value, isLiteral = literalOf(ast, node)
        local kind = ast.kind[node]
        if kind == 'table' or kind == 'function' or isLiteral and value ~= nil then
            point.writeFacts = point.writeFacts or {}
            point.writeFacts[declaration] = true
        elseif  source and source ~= declaration and not graph.capturedWrites[source]
        and     (graph.declaredTypes[declaration] or graph.parameters[declaration]) then
            point.writeFacts = point.writeFacts or {}
            point.writeFacts[declaration] = source
        elseif point.writeFacts then
            point.writeFacts[declaration] = nil
        end
    end
    local kind = ast.kind[target]
    if kind == 'field' or kind == 'safe-field' or kind == 'method' then
        local write = graph.fieldWritesByNode[target]
        if not write and graph.globalWrites?[target] then
            local global = graph.globalWrites[target]
            write = {
                target = target,
                finish = global.finish,
                initializer = global.initializer,
                returnIndex = global.returnIndex,
                scope = graph.fieldWriteScope,
                conditional = global.conditional,
            }
            global.flowWrite = write
        end
        local receiver = ast.first[target]
        local key = fieldKey(ast, receiver)
        local root, childRoot
        if key == nil and receiver and ast.kind[receiver] == 'field' then
            childRoot = sourceFlow.childRoot(build, receiver)
        elseif key == nil and receiver and ast.kind[receiver] == 'read' then
            local localId = graph.definitions[receiver]
            if localId and ast.kind[graph.declaredInitializers[localId]] == 'table' then
                if not graph.reassignedLocals[localId] and not graph.capturedWrites[localId] then
                    root = localId
                    build.hasIsolatedWrites = true
                end
                if appendFlow.isAppendIndex(ast, receiver) or appendFlow.loopIndex(ast, graph, receiver, localId) then
                    build.hasAppends = true
                end
            end
        end
        if write and key ~= nil
        and (graph.definitions[receiver] or sourceFlow.globalName(ast, graph, receiver)) then
            local written = build.writtenKeys or {}
            written[key] = true
            build.writtenKeys = written
        end
        addFieldWrite(point, key, write, root, childRoot, separateFromEnvironment(build, receiver, key), build)
    elseif kind == 'read' and not declaration then
        addFieldWrite(point, ast.data[target], graph.fieldWritesByNode[target])
    end
end

---@param operator? string
---@return string?
local function shortCircuit(operator)
    if operator == '&&' then return 'and' end
    if operator == '||' then return 'or' end
    if operator == 'and' or operator == 'or' then
        return operator
    end
end

---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param flag integer
---@param node? integer
---@param target? VM.FlowPoint
---@param expected boolean
---@param depth integer
---@param flagTruthy? boolean
---@return VM.FlowPoint?
local function conditionTarget(build, point, flag, node, target, expected, depth, flagTruthy)
    if flagTruthy == nil then flagTruthy = expected end
    if not target or depth > 32 then return target end
    local ast, graph = build.ast, build.graph
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    local kind, operator = ast.kind[node], ast.data[node]
    local left = ast.first[node]
    if kind == 'unary' and (operator == 'not' or operator == '!') then
        return conditionTarget(build, point, flag, left, target, not expected, depth + 1, flagTruthy)
    end
    local fact = expected and (truthy | openRead) or falsy
    if kind == 'binary' then
        local right = ast.next[left]
        local logical = shortCircuit(operator)
        if logical then
            if expected ~= (logical == 'and') then return target end
            target = conditionTarget(build, point, flag, right, target, expected, depth + 1, flagTruthy)
            return conditionTarget(build, point, flag, left, target, expected, depth + 1, flagTruthy)
        end
        if operator ~= '==' and operator ~= '~=' and operator ~= '!=' then return target end
        while ast.kind[left] == 'paren' do left = ast.first[left] end
        while ast.kind[right] == 'paren' do right = ast.first[right] end
        if ast.kind[left] == 'nil' then
            node = right
        elseif ast.kind[right] == 'nil' then
            node = left
        else
            if graph.reassignedLocals[flag] then return target end
            if ast.kind[left] == 'string' then left, right = right, left end
            if ast.kind[left] ~= 'call' or ast.kind[right] ~= 'string' then return target end
            local value = ast.data[right]
            local tested = comparisonSubjectOf(build, left, value)
            if type(tested) ~= 'table' or not tested.call then return target end
            local binding = tested.root
            if graph.localOwners[binding] ~= graph.localOwners[flag] or graph.reassignedLocals[binding]
            or graph.capturedWrites[binding] or graph.castTargets[binding] then return target end
            local comparison = comparisonOf(build.comparisons, tested, value, right)
            local equal = expected == (operator == '==')
            ---@type VM.FlowPoint
            local guard = { edges = {} }
            connect(guard, target, comparison, equal and truthy or falseBit, nil, true, equal)
            return guard
        end
        fact = expected == (operator == '==') and nilBit or nonNil
    elseif depth == 0 then
        return target
    end
    local subject = ast.kind[node] == 'read' and graph.definitions[node]
    if not subject or graph.localOwners[subject] ~= graph.localOwners[flag]
    or graph.capturedWrites[subject] or graph.castTargets[subject] then
        return target
    end
    return linkedFlow.condition(build, point, flag, target, subject, fact, flagTruthy)
end

---@type fun(build: VM.FlowBuild, point: VM.FlowPoint, condition?: integer, onTrue?: VM.FlowPoint, onFalse?: VM.FlowPoint, checkFacts?: boolean)
local branch
---@type fun(build: VM.FlowBuild, point: VM.FlowPoint, node?: integer): VM.FlowPoint
local evaluateFlow

---@param build VM.FlowBuild
---@param node? integer
---@param includeFalse? boolean
---@return boolean?
local function knownShortCircuit(build, node, includeFalse)
    local ast = build.ast
    local graph = build.graph
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    local kind = ast.kind[node]
    if kind == 'nil' then
        return true
    end
    if kind == 'boolean' and includeFalse then
        return ast.data[node] == false
    end
    if kind == 'boolean' or kind == 'integer' or kind == 'float'
    or kind == 'string' or kind == 'table' or kind == 'function' then
        return false
    end
    if kind == 'read' then
        local declaration = graph.definitions[node]
        if declaration
        and not graph.reassignedLocals[declaration]
        and not graph.capturedWrites[declaration]
        and not graph.castTargets[declaration]
        and not graph.declaredTypes[declaration]
        and not graph.declaredReturnSlots[declaration] then
            local initializer = graph.declaredInitializers[declaration]
            if type(initializer) == 'number' then
                return knownShortCircuit(build, initializer, includeFalse)
            end
        end
    end
end

---@param build VM.FlowBuild
---@param callee integer
---@return VM.FlowFieldEffects?
local function directFieldEffects(build, callee)
    local proofs = build.proofs
    if not proofs then return nil end
    if not proofs.fieldEffects then
        local ast = build.ast
        local effects = {}
        for _, write in ipairs(build.graph.fieldWrites) do
            local owner = write.scope
            local target = write.target
            if owner and owner ~= ast.root and effects[owner] ~= true
            and (ast.kind[target] == 'field' or ast.kind[target] == 'read') then
                local receiver = ast.first[target]
                local key = ast.kind[target] == 'read' and ast.data[target] or fieldKey(ast, receiver)
                local effect = effects[owner] or {}
                if key ~= nil then
                    local keys = effect.keys or {}
                    if keys[key] ~= true then
                        keys[key] = separateFromEnvironment(build, receiver, key) and 'private' or true
                    end
                    effect.keys = keys
                elseif receiver and appendFlow.isAppendIndex(ast, receiver) then
                    effect.numeric = true
                elseif not write.returnIndex and type(write.initializer) == 'number'
                and knownShortCircuit(build, write.initializer) == false then
                    effect.nonNil = true
                else
                    effect = true
                end
                effects[owner] = effect
            end
        end
        proofs.fieldEffects = effects
    end
    return proofs.fieldEffects[callee]
end

---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param node integer
local function addCall(build, point, node)
    local ast = build.ast
    local callee = stableFunction(build, ast.first[node])
    local effects = callee and directFieldEffects(build, callee)
    local writes = build.graph.capturedWriters and sourceFlow.callWrites(build, node, callee, stableFunction)
    addEvent(point, { kind = 'call', node = node, callee = callee, effects = effects, capturedWrites = writes })
    if build.graph.arrayCalls?[node] then build.hasAppends = true end
    for _, write in ipairs(build.graph.callWrites?[node] or {}) do
        build.hasWriteCandidates = true
        local key = write.effect?.fixed
        if write.keyNode then key = literalOf(ast, write.keyNode) end
        addFieldWrite(point, key, write)
    end
end

---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param node integer
local function addRead(build, point, node)
    addEvent(point, { kind = 'read', node = node })
    local ast = build.ast
    if ast.kind[node] == 'read' or build.mayRepeat or build.unreachable then return end
    local receiver = ast.first[node]
    if ast.kind[receiver] ~= 'read' then return end
    local key = fieldKey(ast, receiver)
    if key == nil then return end
    local reads = build.lastFieldReads or {}
    reads[key] = reads[key] or node
    build.lastFieldReads = reads
end

---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param node integer
---@param skipped? VM.FlowPoint
---@return VM.FlowPoint
local function evaluateChainFlow(build, point, node, skipped)
    local ast = build.ast
    local kind = ast.kind[node]
    if kind ~= 'field' and kind ~= 'safe-field'
    and kind ~= 'method' and kind ~= 'safe-method'
    and not isCall(kind) then
        return evaluateFlow(build, point, node)
    end
    local receiver = ast.first[node]
    if receiver then
        point = evaluateChainFlow(build, point, receiver, skipped)
    end
    if kind == 'safe-field' or kind == 'safe-method' or kind == 'safe-call' then
        ---@type VM.FlowPoint
        local following = { edges = {} }
        local subject = guardSubject(build, receiver, true)
        local stops = knownShortCircuit(build, receiver, ast.optionalChainFalsy)
        if stops == true then
            connect(point, skipped)
        else
            connect(point, following, subject, ast.optionalChainFalsy and truthy or nonNil, nil, true)
            if stops == nil then
                connect(point, skipped, subject, ast.optionalChainFalsy and falsy or nilBit, nil, true)
            end
        end
        point = following
    end
    local child = ast.next[receiver]
    while child do
        point = evaluateFlow(build, point, child)
        child = ast.next[child]
    end
    if isCall(kind) then
        addCall(build, point, node)
    end
    if kind == 'field' or kind == 'safe-field'
    or (kind == 'method' or kind == 'safe-method') and (build.graph.callWrites or ast.kind[ast.first[node]] == 'read') then
        addRead(build, point, node)
    end
    return point
end

---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param node? integer
---@return VM.FlowPoint
function evaluateFlow(build, point, node)
    local ast = build.ast
    if not node then
        return point
    end
    local kind = ast.kind[node]
    if kind == 'function' then
        addEvent(point, { kind = 'closure', node = node })
        return point
    end
    if kind == 'ternary' then
        local condition = ast.first[node]
        local yes = ast.next[condition]
        local no = ast.next[yes]
        ---@type VM.FlowPoint
        local whenTrue = { edges = {} }
        ---@type VM.FlowPoint
        local whenFalse = { edges = {} }
        ---@type VM.FlowPoint
        local joined = { edges = {} }
        branch(build, point, condition, whenTrue, whenFalse)
        connect(evaluateFlow(build, whenTrue, yes), joined)
        connect(evaluateFlow(build, whenFalse, no), joined)
        return joined
    end
    local operator = kind == 'binary' and ast.data[node] or nil
    if operator == '??' then
        local left = ast.first[node]
        ---@type VM.FlowPoint
        local right = { edges = {} }
        ---@type VM.FlowPoint
        local joined = { edges = {} }
        local subject = guardSubject(build, left)
        point = evaluateFlow(build, point, left)
        connect(point, joined, subject, nonNil)
        connect(point, right, subject, nilBit)
        connect(evaluateFlow(build, right, ast.next[left]), joined)
        return joined
    end
    if operator and shortCircuit(operator) then
        ---@type VM.FlowPoint
        local joined = { edges = {} }
        branch(build, point, node, joined, joined)
        return joined
    end
    if ls.vm.hasSafeChain(ast, node) then
        ---@type VM.FlowPoint
        local joined = { edges = {} }
        local exit = evaluateChainFlow(build, point, node, joined)
        connect(exit, joined)
        return joined
    end
    local child = ast.first[node]
    while child do
        point = evaluateFlow(build, point, child)
        child = ast.next[child]
    end
    if isCall(kind) then
        addCall(build, point, node)
    end
    if kind == 'field' or kind == 'read'
    or (kind == 'method' or kind == 'safe-method') and (build.graph.callWrites or ast.kind[ast.first[node]] == 'read') then
        addRead(build, point, node)
    end
    return point
end

---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param cast integer
---@return VM.FlowPoint
local function evaluateCast(build, point, cast)
    local ast = build.ast
    local target = ast.first[cast]
    local subject = subjectOf(build, target, true)
    local write = build.graph.fieldWritesByNode[target]
    if not subject and not write then
        return point
    end
    local actions = {}
    local item = ast.next[target]
    while item do
        local typeNode = ast.first[item]
        if typeNode then
            local kind = ast.kind[typeNode]
            if kind == 'cat-cast-optional' then
                actions[#actions+1] = {
                    node = typeNode,
                    key = 'cast:optional',
                    mode = ast.data[item] == '-' and 'remove' or 'add',
                }
            else
                local key = kind == 'cat-name' and ('cast:name:' .. ast.data[typeNode])
                         or ('cast:node:' .. typeNode)
                actions[#actions+1] = {
                    node = typeNode,
                    key = key,
                    mode = ast.data[item] == '+' and 'add'
                        or ast.data[item] == '-' and 'remove'
                        or 'replace',
                }
            end
        end
        item = ast.next[item]
    end
    if #actions > 0 then
        if write then
            write.castActions = actions
            point = evaluateFlow(build, point, target)
            local key = ast.kind[target] == 'read' and ast.data[target]
                     or fieldKey(ast, ast.first[target])
            addFieldWrite(point, key, write)
        elseif subject then
            point = evaluateFlow(build, point, target)
            point.casts = { [subject] = actions }
        end
    end
    return point
end

---@param build VM.FlowBuild
---@param node integer
local function recordFieldTest(build, node)
    local ast, graph = build.ast, build.graph
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    if ast.kind[node] ~= 'field' or graph.fieldReadScopes[node] == ast.root then
        return
    end
    local read = graph.flowReads[node] or {}
    read.fieldTest = true
    graph.flowReads[node] = read
end

---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param condition? integer
---@param onTrue? VM.FlowPoint
---@param onFalse? VM.FlowPoint
---@param checkFacts? boolean
function branch(build, point, condition, onTrue, onFalse, checkFacts)
    checkFacts = checkFacts or build.unreachable ~= nil
    local ast = build.ast
    while ast.kind[condition] == 'paren'
       or ast.kind[condition] == 'unary' and (ast.data[condition] == 'not' or ast.data[condition] == '!') do
        if ast.kind[condition] == 'unary' then
            onTrue, onFalse = onFalse, onTrue
        end
        condition = ast.first[condition]
    end
    local logical = ast.kind[condition] == 'binary' and shortCircuit(ast.data[condition])
    local left = ast.first[condition]
    if logical then
        ---@type VM.FlowPoint
        local right = { edges = {} }
        local operand = ast.next[left]
        local previous = right
        local cast = ast.next[operand]
        while cast do
            local afterCast = evaluateCast(build, previous, cast)
            ---@type VM.FlowPoint
            local following = { edges = {} }
            connect(afterCast, following)
            previous = following
            cast = ast.next[cast]
        end
        branch(build, previous, operand, onTrue, onFalse, true)
        if logical == 'and' then
            branch(build, point, left, right, onFalse, true)
        else
            branch(build, point, left, onTrue, right, true)
        end
        return
    end
    local executedChain = condition ~= nil and ls.vm.hasSafeChain(ast, condition)
    if executedChain then
        point = evaluateChainFlow(build, point, assert(condition), onFalse)
    else
        point = evaluateFlow(build, point, condition)
    end
    local kind = ast.kind[condition]
    if kind == 'boolean' or kind == 'nil' then
        if ast.data[condition] == true then
            connect(point, onTrue)
        else
            connect(point, onFalse)
        end
        return
    end
    if kind == 'integer' or kind == 'float' or kind == 'string' or kind == 'table' or kind == 'function' then
        connect(point, onTrue)
        return
    end
    local operator = ast.data[condition]
    local subject = guardSubject(build, condition, executedChain)
    if subject then
        if type(subject) == 'table' and onTrue ~= onFalse then
            recordFieldTest(build, condition)
        elseif type(subject) == 'number' and onTrue ~= onFalse and not build.unreachable then
            local graph = build.graph
            if graph.reassignedLocals[subject] then point.truthTest = condition end
            local initial = graph.declaredInitializers[subject]
            local initialKind = ast.kind[initial]
            if  (initialKind == 'binary' or initialKind == 'unary' or initialKind == 'paren')
            and graph.localOwners[subject] == graph.readOwners[condition]
            and not graph.capturedWrites[subject] and not graph.castTargets[subject] then
                arrayFlow.link(build, subject, initial, truthy, falsy)
                onTrue  = conditionTarget(build, point, subject, initial, onTrue, true, 0)
                onFalse = conditionTarget(build, point, subject, initial, onFalse, false, 0)
            end
        end
        connect(point, onTrue, subject, truthy | openRead, nil, checkFacts)
        connect(point, onFalse, subject, falsy, nil, checkFacts)
        return
    end
    if kind == 'binary' and not build.unreachable and onTrue ~= onFalse and left and ast.next[left] then
        local array, positive = arrayFlow.test(build, operator, left, assert(ast.next[left]))
        if array then
            connect(point, onTrue, positive and array or nil, truthy)
            connect(point, onFalse, not positive and array or nil, truthy)
            return
        end
    end
    if isCall(kind) and onTrue ~= onFalse then
        if onTrue then ls.vm.recordReadTest(build, point, condition, onTrue) end
        if not build.unreachable and not executedChain then
            local tested = comparisonSubjectOf(build, condition, true)
            if type(tested) == 'table' and (tested.call or tested.fieldCall) then
                tested.booleanTest = true
                local comparison = comparisonOf(build.comparisons, tested, true, condition)
                connect(point, onTrue, comparison, truthy, nil, checkFacts, true)
                connect(point, onFalse, comparison, falseBit, nil, checkFacts, false)
                return
            end
        end
    end
    if kind == 'binary' and (operator == '~=' or operator == '!=' or operator == '==') then
        local right = ast.next[left]
        local value, isLiteral = literalOf(ast, right)
        local literalNode, tested = right, left
        if not isLiteral then
            value, isLiteral = literalOf(ast, left)
            literalNode, tested = left, right
        end
        local equal = operator == '=='
        if isLiteral and onTrue ~= onFalse then
            if equal and value == nil then
                if onFalse then ls.vm.recordReadTest(build, point, tested, onFalse) end
            elseif onTrue and (equal or value == nil) then
                ls.vm.recordReadTest(build, point, tested, onTrue)
            end
        end
        subject = isLiteral and comparisonSubjectOf(build, tested, value) or nil
        if subject then
            if value == nil then
                if tested and type(subject) == 'table' then
                    recordFieldTest(build, tested)
                end
                connect(point, onTrue, subject, equal and nilBit or nonNil, nil, checkFacts)
                connect(point, onFalse, subject, equal and nonNil or nilBit, nil, checkFacts)
            else
                local comparison = comparisonOf(build.comparisons, subject, value, assert(literalNode))
                if checkFacts then comparison.checkFacts = true end
                if type(subject) == 'number' and tested and not build.unreachable then
                    linkedFlow.tag(build, subject, tested, value, equal)
                end
                connect(point, onTrue, comparison, equal and truthy or falseBit, nil, checkFacts, equal)
                connect(point, onFalse, comparison, equal and falseBit or truthy, nil, checkFacts, not equal)
            end
            return
        end
    end
    connect(point, onTrue)
    connect(point, onFalse)
end

---@param build VM.FlowBuild
---@param root integer
---@param jumps VM.FlowJump[]
---@param exit VM.FlowPoint 块正常结束后的汇合点
---@async terminates
---@param terminates? fun(call: integer): boolean
---@return VM.FlowPoint?
local function buildFlow(build, root, jumps, exit, terminates)
    local ast = build.ast
    local graph = build.graph

    ---@async terminates
    ---@param terminates? fun(call: integer): boolean
    ---@param block integer
    ---@param following? VM.FlowPoint
    ---@param parent? VM.FlowScope
    ---@param breakTarget? VM.FlowPoint
    ---@param continueTarget? VM.FlowPoint
    ---@return VM.FlowPoint?
    local function buildBlock(terminates, block, following, parent, breakTarget, continueTarget)
        ---@type VM.FlowScope
        local scope = { parent = parent, labels = {} }
        local statements = {}
        local node = ast.first[block]
        while node do
            if ast.kind[node] ~= 'cat-diagnostic' then
                statements[#statements+1] = node
            end
            node = ast.next[node]
        end
        local sequence
        for index = #statements, 1, -1 do
            local statement = statements[index]
            local kind, child = ast.kind[statement], ast.first[statement]
            ---@type VM.FlowPoint
            local point = { edges = {}, node = statement }
            if build.unreachable then
                build.unreachable[statement] = true
            end
            if kind == 'assign' then
                sequence = sequence or statement
            elseif kind ~= 'local' and kind ~= 'call' then
                sequence = nil
            end
            if kind == 'do' then
                connect(point, buildBlock(terminates, statement, following, scope, breakTarget, continueTarget))
            elseif kind == 'if' then
                local branches = {}
                while child do
                    branches[#branches+1] = child
                    child = ast.next[child]
                end
                local condition = #branches == 1 and ast.first[branches[1]]
                local body = condition and ast.next[condition]
                local call = ast.first[body]
                local callee = ast.first[call]
                if  following ~= exit
                and condition and body and call and ast.kind[call] == 'call' and not ast.next[call]
                and ast.kind[callee] == 'read' and not stableFunction(build, callee) then
                    ---@type VM.FlowPoint
                    local join = { edges = {} }
                    ---@type VM.FlowPoint
                    local callEntry = { edges = {} }
                    ---@type VM.FlowPoint
                    local skipped = { edges = {} }
                    connect(join, following)
                    connect(callEntry, buildBlock(terminates, body, join, scope, breakTarget, continueTarget))
                    connect(skipped, join)
                    branch(build, point, condition, callEntry, skipped)
                    local guards = build.terminalGuards or {}
                    guards[#guards+1] = { call = call, entry = point, callEntry = callEntry, skipped = skipped, join = join }
                    build.terminalGuards = guards
                    goto continue
                end
                local alternative = following
                for branchIndex = #branches, 1, -1 do
                    local first = ast.first[branches[branchIndex]]
                    if first and ast.kind[first] == 'block' then
                        local body = buildBlock(terminates, first, following, scope, breakTarget, continueTarget)
                        if ast.data[branches[branchIndex]] == 'else' then
                            alternative = body
                        else
                            ---@type VM.FlowPoint
                            local condition = { edges = {} }
                            branch(build, condition, nil, body, alternative)
                            alternative = condition
                        end
                    elseif first then
                        ---@type VM.FlowPoint
                        local condition = { edges = {} }
                        local body = ast.next[first]
                        local entry = body and buildBlock(terminates, body, following, scope, breakTarget, continueTarget) or following
                        if entry and entry ~= following then sourceFlow.markFill(build, first, entry) end
                        branch(build, condition, first, entry, alternative)
                        alternative = condition
                    end
                end
                connect(point, alternative)
            elseif kind == 'while' then
                build.mayRepeat = true
                local condition = ast.kind[child] ~= 'block' and child or nil
                local body = condition and ast.next[condition] or child
                local entry = body and ast.kind[body] == 'block' and buildBlock(terminates, body, point, scope, following, point) or nil
                branch(build, point, condition, entry or point, following)
            elseif kind == 'repeat' and child then
                build.mayRepeat = true
                ---@type VM.FlowPoint
                local condition = { edges = {} }
                local entry = buildBlock(terminates, child, condition, scope, following, condition)
                branch(build, condition, ast.next[child], following, entry)
                connect(point, entry)
            elseif kind == 'for-numeric' or kind == 'for-in' then
                build.mayRepeat = true
                ---@type VM.FlowPoint
                local iteration = { edges = {} }
                local iterator
                local exit = point
                while child and ast.kind[child] ~= 'block' do
                    if ast.kind[child] == 'name' then
                        addWrite(iteration, child)
                    else
                        iterator = iterator or child
                        exit = evaluateFlow(build, exit, child)
                    end
                    child = ast.next[child]
                end
                if kind == 'for-in' then
                    local callee = iterator and stableFunction(build, iterator)
                    local effects = callee and directFieldEffects(build, callee)
                    addEvent(iteration, { kind = 'call', callee = callee, effects = effects })
                end
                connect(exit, iteration)
                connect(iteration, child and buildBlock(terminates, child, iteration, scope, following, iteration))
                connect(iteration, following)
            elseif kind == 'break' then
                connect(point, breakTarget or (build.unreachable and following))
            elseif kind == 'continue' then
                connect(point, continueTarget or (build.unreachable and following))
            elseif kind == 'goto' then
                build.mayRepeat = true
                jumps[#jumps+1] = { point = point, scope = scope, name = ast.data[child], following = following }
            elseif kind == 'label' then
                local name = ast.data[child]
                if name then
                    if scope.labels[name] == nil then
                        scope.labels[name] = point
                    else
                        scope.labels[name] = false
                    end
                end
                connect(point, following)
            elseif kind == 'cat-cast' then
                connect(evaluateCast(build, point, statement), following)
            else
                local after = evaluateFlow(build, point, statement)
                if kind == 'assign' or kind == 'compound-assign' then
                    if kind == 'compound-assign' then child = ast.next[child] end
                    for _ = 1, ast.data[statement] do
                        addTargetWrite(build, after, child, sequence)
                        child = ast.next[child]
                    end
                elseif kind == 'return' and graph.fieldWrites[1] then
                    local read = returnedTable.readPoint(ast, statement)
                    if read and graph.fieldReadScopes[read]
                    and (read == statement or ast.kind[read] == 'table' and ast.first[read]) then
                        addRead(build, after, read)
                    end
                elseif kind == 'function-declaration' then
                    addTargetWrite(build, after, child)
                elseif kind == 'global-function' then
                    if not graph.definitions[child] then
                        addTargetWrite(build, after, child)
                    end
                elseif kind == 'local' or kind == 'local-function' or kind == 'global' then
                    if ast.kind[child] == 'prefix-attribute' then
                        child = ast.next[child]
                    end
                    while ast.kind[child] == 'name' do
                        if kind == 'global' then
                            local write = graph.fieldWritesByNode[child]
                            if write then addRead(build, after, child) end
                            addFieldWrite(after, ast.data[child], write)
                        else
                            addWrite(after, child)
                            local array = build.arrayFlags?[child]
                            if array then after.assertions = { [array] = truthy } end
                            local write = build.linkedWrites?[child]
                            if write then write.scope = block end
                        end
                        child = ast.next[child]
                    end
                end
                local target = kind == 'call' and stableFunction(build, child) or nil
                local terminal = graph.noReturnSignatures[target]
                if not terminal and terminates and kind == 'call' and not ls.vm.hasSafeChain(ast, statement) then
                    terminal = terminates?(statement)
                end
                if kind ~= 'return' and not terminal then
                    local signature = graph.narrowSignatures[target]
                    if signature then
                        collectArgumentAssertions(build, after, child, signature)
                    elseif target and graph.bodySignatures[target]?.guard and kind == 'call' then
                        local argument = ast.next[child]
                        local declaration = ast.kind[argument] == 'read' and graph.definitions[argument]
                        if declaration and not graph.capturedWrites[declaration] then
                            local subject = { root = declaration, key = statement, call = statement, argument = 1, wrapper = true }
                            after.assertions = { [subject] = truthy }
                        end
                    elseif not target and kind == 'call' and ast.kind[child] == 'read'
                    and not ls.vm.hasSafeChain(ast, statement) then
                        collectArgumentAssertions(build, after, child, nil, statement)
                    end
                    if following == exit and kind == 'call' and not ls.vm.hasSafeChain(ast, statement) then
                        after.lastCall = statement
                    end
                    connect(after, following)
                end
            end
            ::continue::
            following = point
        end
        return following
    end

    return buildBlock(terminates, root, exit)
end

---@param jumps VM.FlowJump[]
local function resolveJumps(jumps)
    for _, jump in ipairs(jumps) do
        local scope = jump.scope
        local target
        while scope do
            target = scope.labels[jump.name]
            if target ~= nil then
                break
            end
            scope = scope.parent
        end
        if target then
            connect(jump.point, target)
        else
            connect(jump.point, jump.following, nil, nil, true)
        end
    end
end

--- 只检查读点之前可能改变该事实的事件。比较条件沿用被比较对象。
---@param point VM.FlowPoint
---@param subject VM.FlowSubject
---@param limit? integer 不含该序号，省略时检查整个流点
---@return boolean
---@param retainNonNil? boolean
local function mutatesBefore(point, subject, limit, retainNonNil)
    if type(subject) == 'table' then
        subject = subject.subject or subject.assertedField or subject
    end
    if type(subject) == 'table' and subject.arrayKeys then
        return arrayFlow.invalidated(point, subject, limit)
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
    local entry = buildFlow(build, root, jumps, { edges = {} }, terminates)
    if not entry then
        return
    end
    resolveJumps(jumps)
    for _, point in ipairs(solveFacts(graph, entry)) do
        if point.node then
            unreachable[point.node] = nil
        end
    end
end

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

---@param read VM.FlowRead
---@param subject VM.FlowKeyedSubject
---@param mask integer
local function addCallAssertion(read, subject, mask)
    if subject.guardedComparison then
        local comparison = subject.guardedComparison
        if mask & all == nonNil then
            comparison = {
                call = comparison.call, value = comparison.value, equal = comparison.equal,
                assertion = comparison.assertion, argument = comparison.argument,
                booleanTest = comparison.booleanTest, nonNilOnly = true,
            }
        end
        local comparisons = read.callComparisons or {}
        comparisons[#comparisons+1] = comparison
        read.callComparisons = comparisons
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
                local origin = ls.vm.packPosition(graph, subject)
                if origin and not graph.reassignedLocals[subject]
                and not graph.capturedWrites[subject] and not castOverridden[subject] then
                    ---@param related VM.FlowValueSubject
                    ---@return VM.PackCondition?
                    ---@return integer?
                    local function condition(related)
                        if type(related) ~= 'number' or related == subject
                        or graph.reassignedLocals[related] or graph.capturedWrites[related]
                        or castOverridden[related] or invalidReturnFacts[read]?[related] then
                            return nil
                        end
                        local source, index = ls.vm.packPosition(graph, related)
                        if source ~= origin then return nil end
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
                        elseif type(related) == 'table' and related.noReturn and related.call then
                            local item = condition(related.root)
                            if item and not mutatesBefore(point, related, order) then
                                local guards = item.terminalFacts or {}
                                guards[#guards+1] = { call = related.call, fact = relatedFact }
                                item.terminalFacts = guards
                            end
                        end
                    end
                    for related, restriction in pairs(comparisonInputs[point] or {}) do
                        local item = condition(related)
                        if item then
                            item.restriction = restriction
                        end
                    end
                end
            end
            local fact = subject and (ordered or retained) and point.facts?[subject]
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
                    and not keyedSubject.assertedField
                    and not keyedSubject.callback
                    and not keyedSubject.arrayKeys
                    and not keyedSubject.typeNode
                    and keyedSubject.key ~= nil
                    then
                        local call, argument = keyedSubject.call, keyedSubject.argument
                        if keyedSubject.guardedComparison and not mutatesBefore(point, keyedSubject, order) then
                            local calls = flowRead.callComparisons or {}
                            calls[#calls+1] = keyedSubject.guardedComparison
                            flowRead.callComparisons = calls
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
                        for _, comparison in ipairs(list) do
                            local included = keyedRestriction?.included?[comparison.value]
                            local excluded = keyedRestriction?.excluded[comparison.value]
                            if keyedSubject.call or keyedSubject.fieldCall then
                                if ordered and (included or excluded)
                                and (keyedSubject.call or keyedSubject.shortCircuit and not mutatesBefore(point, keyedSubject, order)) then
                                    local callFacts = flowRead.callComparisons or {}
                                    callFacts[#callFacts+1] = {
                                        call = keyedSubject.call or keyedSubject.fieldCall,
                                        booleanTest = keyedSubject.booleanTest,
                                        shortCircuit = keyedSubject.shortCircuit and 'receiver' or nil,
                                        value = comparison.value,
                                        equal = included == true,
                                    }
                                    flowRead.callComparisons = callFacts
                                end
                            elseif included or excluded then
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
                end
                local tags = build.tags?[subject]
                if tags and comparisonInputs[point] then
                    linkedFlow.applyTags(tags, comparisonInputs[point], flowRead)
                end
                if flowRead.callComparisons then
                    table.sort(flowRead.callComparisons, function (left, right)
                        if left.call ~= right.call then return left.call < right.call end
                        return (left.tag or 0) < (right.tag or 0)
                    end)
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
            end
            if next(flowRead) then
                graph.flowReads[read] = flowRead
            end
        end
    end
end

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
        if edge.clear or invalidates(point, subject) or callMayRebindLocal(graph, point, subject) then
            result[subject] = { {} }
        end
    end
    return result
end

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
                if target ~= entry and canFollow(graph, point, edge) then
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
            and not callMayRebindLocal(graph, point, subject, order) then
                graph.castReads[read] = alternatives
            end
        end
    end
end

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
                local subject = subjectOf(build, read, assigned or readers ~= nil)
                if type(subject) ~= 'table' or seen[subject] then goto continue end
                seen[subject] = true
                if graph.capturedWrites[subject.root] or point.casts?[subject.root]
                or sourceFlow.affectsField(event.effects, subject) then goto continue end
                local fact = point.facts?[subject]
                local write
                if not fact or fact & nilBit ~= 0 or fact & nonNil == 0 or mutatesBefore(point, subject, order, true) then
                    local reader = readers and ls.vm.fieldReadProof(build, point, subject, predecessors, entry, guardedPath, order, readers)
                    local source, defaults, effects
                    if assigned or build.hasWriteCandidates then
                        source, defaults, effects = sourceFlow.writeSources(build, point, subject, predecessors, entry, guardedPath, order)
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
                if mutatesBefore(candidate, declaration) then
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
                        captured.truth[declaration] = mergeFacts(fact, captureTruth(declaration, facts?[declaration]))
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
            comparisonOf(build.comparisons, subject, comparison.value, comparison.order)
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

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param creationFacts VM.FlowCreationFacts
local function applyCreationFacts(ast, graph, creationFacts)
    for read, declaration in pairs(graph.definitions) do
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
    local entry = buildFlow(build, root, jumps, exit)
    if not entry then
        return
    end
    resolveJumps(jumps)
    if build.pendingConditions then linkedFlow.validate(build, entry, all) end
    if build.hasIsolatedWrites then
        ls.vm.restrictUnescapedFieldWrites(build, entry, owner, proofs)
    end
    recordTerminalGuardFacts(build)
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
    local reached = solveFacts(graph, entry, nil, creation)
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
            if canFollow(graph, point, edge) then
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

    local guards = inheritedComparisons(build, creation)
    for _, known in pairs(build.comparisons) do
        table.sort(known, function (left, right)
            return left.order < right.order
        end)
    end
    local comparisonInputs = comparisonFlow.solve(
        graph, entry, build.comparisons, canFollow, invalidatesComparison, guards
    )
    if owner ~= ast.root and (#returns > 1 or fallsThrough and #returns > 0) then
        graph.returnFlows[owner].guards = comparisonFlow.returnGuards(
            build, owner, exit, comparisonInputs, reached, truthy, falsy
        )
    end
    local castInputs
    if castPredecessors then
        castInputs = solveCastStates(graph, entry, reached, castPredecessors, inherited)
    elseif inherited then
        castInputs = {}
        for _, point in ipairs(reached) do
            castInputs[point] = inherited
        end
    end
    if castInputs then
        recordCastReads(build, reached, castInputs)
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
    recordReadFacts(build, comparisonInputs, reached, castOverridden, predecessors)
    recordCreationFacts(build, reached, predecessors, comparisonInputs, creationFacts, castInputs, proofs.castCaptures)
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
    local exitWrites = ls.vm.readFieldWrites(build, entry, reached, predecessors, tableReads, (fieldCalls or trackEffects) and exits)
    if trackEffects then
        graph.definiteCalls = exitWrites or {}
    end
    if callBlocks and exits then
        callBlocks[owner] = { entry = entry, reached = reached, predecessors = predecessors, exits = exits, exitWrites = exitWrites }
    end
end

---@type VM.ReturnFlow
local emptyFunctionFlow = { returns = {}, fallsThrough = true }

--- 按可达控制流为局部和固定字段读点计算收窄事实。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param previous? VM.PreviousFlow
function ls.vm.analyzeFlow(ast, graph, previous)
    graph.capturedWriters = collectCapturedWrites(ast, graph)
    local proofs = ls.vm.collectClosureReadProofs(ast, graph)
    local creationFacts = {}
    local fieldCalls = ls.vm.findRootFieldCalls(ast, graph)
    local localCalls = next(graph.capturedWrites) or next(proofs.singleDeclarations)
    local callBlocks = (localCalls or fieldCalls) and {} or nil
    local eligible = previous and not fieldCalls and not graph.callWrites and not previous.graph.callWrites
                 and ls.vm.reusableFunctions(previous, graph)
    analyzeBlock(ast, graph, ast.root, ast.root, proofs, creationFacts, callBlocks, fieldCalls)
    for node in guide.eachKind(ast, 'function') do
        graph.flowCheckpoint?()
        local parameters = ast.first[node]
        local body = ast.next[parameters]
        if body and not callBlocks and not ast.first[body] then
            graph.returnFlows[node] = emptyFunctionFlow
        elseif body then
            local reads = eligible and eligible[node]
            local creation = creationFacts[node]
            if graph.inheritedFlows?[graph.functionParents[node]]
            or creation and (creation.fields or creation.locals or next(creation.truth) or next(creation.calls) or creation.initialCalls or creation.casts) then
                graph.inheritedFlows = graph.inheritedFlows or {}
                graph.inheritedFlows[node] = true
                reads = nil
            end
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
    applyCreationFacts(ast, graph, creationFacts)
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
    graph.arrayCalls = nil
    graph.crossFunctionWriteSources = nil
    graph.capturedWriters = nil
end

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
    local flow = vm:getGraph(uri)?.returnFlows[node]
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
    local flow = self:getGraph(uri)?.returnFlows[node]
    return not flow or not terminatesFallthrough(self, uri, flow, {}, 32)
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
