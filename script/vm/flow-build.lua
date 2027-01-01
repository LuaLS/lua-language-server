local literalOf = require 'vm.field-key'.literalOf
local arrayFlow = require 'vm.flow-array'
local appendFlow = require 'vm.flow-append'
local sourceFlow = require 'vm.flow-sources'
local linkedFlow = require 'vm.flow-linked'
local collectPair = require 'vm.flow-pair'
local returnedTable = require 'vm.returned-table'
local masks = require 'vm.flow-mask'
local subjects = require 'vm.flow-subject'
local events = require 'vm.flow-event'

local truthy = masks.truthy
local falseBit = masks.falseBit
local nilBit = masks.nilBit
local openRead = masks.openRead
local nonNil = masks.nonNil
local falsy = masks.falsy
local fieldKey = ls.vm.getFixedFieldKey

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
            if expected and logical == 'or' and (ast.kind[right] == 'nil'
            or ast.kind[right] == 'boolean' and ast.data[right] == false) then
                return conditionTarget(build, point, flag, left, target, true, depth + 1, flagTruthy)
            end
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
            local tested = subjects.comparisonSubjectOf(build, left, value)
            if type(tested) ~= 'table' or not tested.call then return target end
            local binding = tested.root
            if graph.localOwners[binding] ~= graph.localOwners[flag] or graph.reassignedLocals[binding]
            or graph.capturedWrites[binding] or graph.castTargets[binding] then return target end
            local comparison = subjects.comparisonOf(build.comparisons, tested, value, right)
            local equal = expected == (operator == '==')
            ---@type VM.FlowPoint
            local guard = { edges = {} }
            connect(guard, target, comparison, equal and truthy or falseBit, nil, true, equal)
            return guard
        end
        fact = expected == (operator == '==') and nilBit or nonNil
    elseif depth == 0 and kind ~= 'safe-field' and kind ~= 'field' then
        return target
    end
    if ast.kind[node] == 'safe-field' or ast.kind[node] == 'field' then
        if fact & nilBit ~= 0 then return target end
        local firstAccess
        repeat
            firstAccess = node
            node = ast.first[node]
        until ast.kind[node] ~= 'safe-field' and ast.kind[node] ~= 'field'
        if ast.kind[firstAccess] ~= 'safe-field' then return target end
        fact = nonNil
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
                        keys[key] = events.separateFromEnvironment(build, receiver, key) and 'private' or true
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
    local callee = events.stableFunction(build, ast.first[node])
    local effects = callee and directFieldEffects(build, callee)
    local writes = build.graph.capturedWriters and sourceFlow.callWrites(build, node, callee, events.stableFunction)
    events.addEvent(point, { kind = 'call', node = node, callee = callee, effects = effects, capturedWrites = writes })
    if build.graph.arrayCalls?[node] then build.hasAppends = true end
    for _, write in ipairs(build.graph.callWrites?[node] or {}) do
        build.hasWriteCandidates = true
        local key = write.effect?.fixed
        if write.keyNode then key = literalOf(ast, write.keyNode) end
        events.addFieldWrite(point, key, write)
    end
end

---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param node integer
local function addRead(build, point, node)
    events.addEvent(point, { kind = 'read', node = node })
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
    and not subjects.isCall(kind) then
        return evaluateFlow(build, point, node)
    end
    local receiver = ast.first[node]
    if receiver then
        point = evaluateChainFlow(build, point, receiver, skipped)
    end
    if kind == 'safe-field' or kind == 'safe-method' or kind == 'safe-call' then
        ---@type VM.FlowPoint
        local following = { edges = {} }
        local subject = subjects.guardSubject(build, receiver, true)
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
    if subjects.isCall(kind) then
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
        events.addEvent(point, { kind = 'closure', node = node })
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
        local subject = subjects.guardSubject(build, left)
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
    if subjects.isCall(kind) then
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
    local subject = subjects.subjectOf(build, target, true)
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
            events.addFieldWrite(point, key, write)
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
---@param node integer
---@param fallback VM.FlowPoint
---@return VM.FlowPoint
local function fallbackGuard(build, node, fallback)
    local ast = build.ast
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    if ast.kind[node] ~= 'binary' or shortCircuit(ast.data[node]) ~= 'and' then return fallback end
    local condition = ast.first[node]
    local call = ast.next[condition]
    if ast.kind[call] ~= 'call' or ast.kind[ast.first[call]] ~= 'read' then return fallback end
    while ast.kind[condition] == 'paren' do condition = ast.first[condition] end
    if ast.kind[condition] ~= 'binary' then return fallback end
    local op = ast.data[condition]
    if op ~= '==' and op ~= '~=' and op ~= '!=' then return fallback end
    local left = ast.first[condition]
    local right = ast.next[left]
    local value = literalOf(ast, right)
    if value == nil then
        value = literalOf(ast, left)
        left = right
    end
    if value == nil then return fallback end
    local target = subjects.comparisonSubjectOf(build, left, value)
    if type(target) ~= 'table' or not target.call or build.graph.capturedWrites[target.root] then return fallback end
    ---@type VM.FlowPoint
    local entry = { edges = {} }
    connect(entry, fallback, {
        root = target.root, key = call, call = target.call,
        guardedComparison = { call = target.call, value = value, equal = op ~= '==', truthyCall = call },
    }, truthy)
    return entry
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
            local fallback = not build.unreachable and left and fallbackGuard(build, left, right) or right
            branch(build, point, left, onTrue, fallback, true)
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
    local subject = subjects.guardSubject(build, condition, executedChain)
    if condition and subject then
        if type(subject) == 'table' and onTrue ~= onFalse then
            recordFieldTest(build, condition)
        elseif type(subject) == 'number' and onTrue ~= onFalse and not build.unreachable then
            local graph = build.graph
            if graph.reassignedLocals[subject] then point.truthTest = condition end
            local initial = graph.declaredInitializers[subject]
            local initialKind = ast.kind[initial]
            if  initial and (initialKind == 'binary' or initialKind == 'unary' or initialKind == 'paren'
                         or initialKind == 'safe-field' or initialKind == 'field' and ls.vm.hasSafeChain(ast, initial))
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
    if condition and subjects.isCall(kind) and onTrue ~= onFalse then
        if onTrue then ls.vm.recordReadTest(build, point, condition, onTrue) end
        if not build.unreachable and not executedChain then
            local tested = subjects.comparisonSubjectOf(build, condition, true)
            if type(tested) == 'table' and (tested.call or tested.fieldCall) then
                tested.booleanTest = true
                local comparison = subjects.comparisonOf(build.comparisons, tested, true, condition)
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
        subject = isLiteral and subjects.comparisonSubjectOf(build, tested, value) or nil
        if subject then
            if value == nil then
                if tested and type(subject) == 'table' then
                    recordFieldTest(build, tested)
                end
                connect(point, onTrue, subject, equal and nilBit or nonNil, nil, checkFacts)
                connect(point, onFalse, subject, equal and nonNil or nilBit, nil, checkFacts)
            else
                local comparison = subjects.comparisonOf(build.comparisons, subject, value, assert(literalNode))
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

--- 为语句块及其分支构建流图并返回入口。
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
        local pair, pairFacts
        local node = ast.first[block]
        while node do
            if ast.kind[node] ~= 'cat-diagnostic' then
                if ast.kind[node] == 'if' and not build.unreachable then
                    pair, pairFacts = collectPair(ast, graph, node, pair, pairFacts)
                else
                    pair = nil
                end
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
                and ast.kind[callee] == 'read' and not events.stableFunction(build, callee) then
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
                        if alternative and pairFacts?[first] then
                            alternative = { edges = { { target = alternative } }, assertions = pairFacts[first] }
                        end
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
                        events.addWrite(iteration, child)
                    else
                        iterator = iterator or child
                        exit = evaluateFlow(build, exit, child)
                    end
                    child = ast.next[child]
                end
                if kind == 'for-in' then
                    local callee = iterator and events.stableFunction(build, iterator)
                    local effects = callee and directFieldEffects(build, callee)
                    events.addEvent(iteration, { kind = 'call', callee = callee, effects = effects })
                end
                local bound
                if kind == 'for-numeric' and not build.unreachable then
                    bound = arrayFlow.numericLoop(build, ast.first[statement], iterator)
                end
                connect(exit, iteration)
                connect(iteration, child and buildBlock(terminates, child, iteration, scope, following, iteration), bound, bound and truthy or nil)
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
                        events.addTargetWrite(build, after, child, sequence)
                        child = ast.next[child]
                    end
                elseif kind == 'return' and graph.fieldWrites[1] then
                    local read = returnedTable.readPoint(ast, statement)
                    if read and graph.fieldReadScopes[read]
                    and (read == statement or ast.kind[read] == 'table' and ast.first[read]) then
                        addRead(build, after, read)
                    end
                elseif kind == 'function-declaration' then
                    events.addTargetWrite(build, after, child)
                elseif kind == 'global-function' then
                    if not graph.definitions[child] then
                        events.addTargetWrite(build, after, child)
                    end
                elseif kind == 'local' or kind == 'local-function' or kind == 'global' then
                    if ast.kind[child] == 'prefix-attribute' then
                        child = ast.next[child]
                    end
                    while ast.kind[child] == 'name' do
                        if kind == 'global' then
                            local write = graph.fieldWritesByNode[child]
                            if write then addRead(build, after, child) end
                            events.addFieldWrite(after, ast.data[child], write)
                        else
                            events.addWrite(after, child)
                            local array = build.arrayFlags?[child]
                            if array then after.assertions = { [array] = truthy } end
                            local write = build.linkedWrites?[child]
                            if write then write.scope = block end
                        end
                        child = ast.next[child]
                    end
                end
                local target = kind == 'call' and events.stableFunction(build, child) or nil
                local terminal = graph.noReturnSignatures[target]
                if not terminal and terminates and kind == 'call' and not ls.vm.hasSafeChain(ast, statement) then
                    terminal = terminates?(statement)
                end
                if kind ~= 'return' and not terminal then
                    local signature = graph.narrowSignatures[target]
                    if signature then
                        events.collectArgumentAssertions(build, after, child, signature)
                    elseif target and graph.bodySignatures[target]?.guard and kind == 'call' then
                        local argument = ast.next[child]
                        local declaration = ast.kind[argument] == 'read' and graph.definitions[argument]
                        if declaration and not graph.capturedWrites[declaration] then
                            local subject = { root = declaration, key = statement, call = statement, argument = 1, wrapper = true }
                            after.assertions = { [subject] = truthy }
                        end
                    elseif not target and kind == 'call' and ast.kind[child] == 'read'
                    and not ls.vm.hasSafeChain(ast, statement) then
                        events.collectArgumentAssertions(build, after, child, nil, statement)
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

--- 将待处理的跳转连接到目标流点。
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

return {
    buildFlow = buildFlow,
    resolveJumps = resolveJumps,
}
