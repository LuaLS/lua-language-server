local comparisonFlow = require 'vm.flow-comparison'

---@alias VM.FlowKey string|number|boolean
---@alias VM.FlowKeyedSubject { root: integer, key: VM.FlowKey, typeNode?: integer }
---@alias VM.FlowFields table<integer, table<VM.FlowKey, VM.FlowKeyedSubject>>
---@alias VM.FlowTypes table<integer, table<string, VM.FlowKeyedSubject>>
---@alias VM.FlowValueSubject integer|VM.FlowKeyedSubject
---@alias VM.FlowComparison { root: integer, subject: VM.FlowValueSubject, value: VM.FlowKey, order: integer }
---@alias VM.FlowComparisons table<VM.FlowValueSubject, VM.FlowComparison[]>
---@alias VM.FlowSubject VM.FlowValueSubject|VM.FlowComparison
---@alias VM.FlowRead { root?: integer, fact?: integer, comparisons?: { included?: VM.FlowKey[], excluded?: VM.FlowKey[] }, returnFacts?: table<integer, boolean> }
---@alias VM.FlowEdge { target: VM.FlowPoint, subject?: VM.FlowSubject, fact?: integer, clear?: boolean, checkFacts?: boolean, comparisonEqual?: boolean }
---@alias VM.FlowCastAction { node: integer, key: string, mode: 'replace'|'add'|'remove' }
---@alias VM.FlowCastSequence VM.FlowCastAction[]
---@alias VM.FlowCastAlternatives VM.FlowCastSequence[]
---@alias VM.FlowCastState table<VM.FlowSubject, VM.FlowCastAlternatives>
---@alias VM.FlowPredecessor { point: VM.FlowPoint, edge: VM.FlowEdge }

---@class VM.FlowBuild
---@field ast LuaParser.AstSnapshot
---@field graph VM.Graph
---@field fields VM.FlowFields
---@field comparisons VM.FlowComparisons
---@field types VM.FlowTypes

local truthy   = 1 << 0
local falseBit = 1 << 1
local nilBit   = 1 << 2
local openRead = 1 << 3
local nonNil   = truthy | falseBit
local falsy    = falseBit | nilBit
local all      = truthy | falsy

---@alias VM.FlowEventKind 'read'|'call'|'write'|'field-write'|'clear-fields'
---@class VM.FlowEvent
---@field kind VM.FlowEventKind
---@field node? integer 璇诲彇鑺傜偣
---@field declaration? integer 写入的局部声明
---@field source? integer 鍐欏叆鏉ユ簮鑺傜偣
---@field key? VM.FlowKey 字段键；动态键记为 clear-fields
---@field write? VM.FieldWrite 字段写入记录

---@class VM.FlowPoint
---@field edges VM.FlowEdge[]
---@field events? VM.FlowEvent[]
---@field assertions? table<VM.FlowSubject, integer>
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
end

---@param ast LuaParser.AstSnapshot
---@param receiver? integer
---@return VM.FlowKey?
local function fieldKey(ast, receiver)
    local key = ast.next[receiver]
    local kind = ast.kind[key]
    if kind == 'field-name' or kind == 'string' or kind == 'integer' or kind == 'float' or kind == 'boolean' then
        return ast.data[key]
    end
end

---@param build VM.FlowBuild
---@param node? integer
---@param create? boolean
---@return VM.FlowValueSubject?
local function subjectOf(build, node, create)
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
    if kind ~= 'field' then
        return nil
    end
    local receiver = ast.first[node]
    local root = ast.kind[receiver] == 'read' and graph.definitions[receiver]
    local key = fieldKey(ast, receiver)
    if not root or key == nil then
        return nil
    end
    local known = fields[root]
    local field = known?[key]
    if not field and create then
        known = known or {}
        field = { root = root, key = key }
        known[key] = field
        fields[root] = known
    end
    return field
end

---@param ast LuaParser.AstSnapshot
---@param node? integer
---@return VM.FlowKey? value
---@return boolean isLiteral
local function literalOf(ast, node)
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    local kind = ast.kind[node]
    if kind == 'nil' then
        return nil, true
    end
    if kind == 'string' or kind == 'integer' or kind == 'float' or kind == 'boolean' then
        return ast.data[node], true
    end
    if kind == 'unary' and ast.data[node] == '-' then
        local child = ast.first[node]
        if ast.kind[child] == 'integer' or ast.kind[child] == 'float' then
            return -ast.data[child], true
        end
    end
    return nil, false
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
    local root = type(subject) == 'number' and subject or subject.root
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
---@param point VM.FlowPoint
---@param callee? integer
---@param signature table<integer, VM.NarrowArgument>
local function collectArgumentAssertions(build, point, callee, signature)
    local ast = build.ast
    local graph = build.graph
    local types = build.types
    local argument = ast.next[callee]
    local index = 1
    while argument do
        local assertion = signature[index]
        local declaration = ast.kind[argument] == 'read' and graph.definitions[argument]
        if assertion and declaration then
            local facts = point.assertions or {}
            if assertion.truthy then
                facts[declaration] = truthy
            end
            for _, typeNode in ipairs(assertion.types or {}) do
                local known = types[declaration] or {}
                local name = ast.data[typeNode]
                local subject = known[name] or { root = declaration, key = name, typeNode = typeNode }
                known[name] = subject
                types[declaration] = known
                facts[subject] = truthy
            end
            point.assertions = facts
        end
        argument = ast.next[argument]
        index = index + 1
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
local function addFieldWrite(point, key, write)
    if key == nil then
        addEvent(point, { kind = 'clear-fields' })
        return
    end
    addEvent(point, { kind = 'field-write', key = key, write = write })
end

---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param target? integer
local function addTargetWrite(build, point, target)
    local ast = build.ast
    local graph = build.graph
    local declaration = graph.definitions[target]
    addWrite(point, declaration, target)
    local kind = ast.kind[target]
    if kind == 'field' or kind == 'method' then
        addFieldWrite(point, fieldKey(ast, ast.first[target]), graph.fieldWritesByNode[target])
    elseif kind == 'read' and not declaration then
        addFieldWrite(point, ast.data[target])
    end
end

---@param ast LuaParser.AstSnapshot
---@param node? integer
---@return string?
local function shortCircuit(ast, node)
    if ast.kind[node] == 'binary' then
        local operator = ast.data[node]
        if operator == 'and' or operator == 'or' then
            return operator
        end
    end
end

local branch
local evaluateFlow

---@param build VM.FlowBuild
---@param node? integer
---@return boolean?
local function knownNil(build, node)
    local ast = build.ast
    local graph = build.graph
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    local kind = ast.kind[node]
    if kind == 'nil' then
        return true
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
                return knownNil(build, initializer)
            end
        end
    end
end

---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param node integer
---@param skipped VM.FlowPoint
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
        local subject = subjectOf(build, receiver, true)
        local isNil = knownNil(build, receiver)
        if isNil == true then
            connect(point, skipped)
        elseif isNil == false then
            connect(point, following, subject, nonNil, nil, true)
        else
            connect(point, following, subject, nonNil, nil, true)
            connect(point, skipped, subject, nilBit, nil, true)
        end
        point = following
    end
    local child = ast.next[receiver]
    while child do
        point = evaluateFlow(build, point, child)
        child = ast.next[child]
    end
    if isCall(kind) then
        addEvent(point, { kind = 'call' })
    end
    if kind == 'field' then
        addEvent(point, { kind = 'read', node = node })
    end
    return point
end

---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param node? integer
---@return VM.FlowPoint
function evaluateFlow(build, point, node)
    local ast = build.ast
    if not node or ast.kind[node] == 'function' then
        return point
    end
    if shortCircuit(ast, node) then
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
    local kind = ast.kind[node]
    if isCall(kind) then
        addEvent(point, { kind = 'call' })
    end
    if kind == 'field' or kind == 'read' and build.graph.definitions[node] then
        addEvent(point, { kind = 'read', node = node })
    end
    return point
end

---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param condition? integer
---@param onTrue? VM.FlowPoint
---@param onFalse? VM.FlowPoint
---@param checkFacts? boolean
function branch(build, point, condition, onTrue, onFalse, checkFacts)
    local ast = build.ast
    while ast.kind[condition] == 'paren' or ast.kind[condition] == 'unary' and ast.data[condition] == 'not' do
        if ast.kind[condition] == 'unary' then
            onTrue, onFalse = onFalse, onTrue
        end
        condition = ast.first[condition]
    end
    local logical = shortCircuit(ast, condition)
    local left = ast.first[condition]
    if logical then
        ---@type VM.FlowPoint
        local right = { edges = {} }
        branch(build, right, ast.next[left], onTrue, onFalse, true)
        if logical == 'and' then
            branch(build, point, left, right, onFalse, true)
        else
            branch(build, point, left, onTrue, right, true)
        end
        return
    end
    point = evaluateFlow(build, point, condition)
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
    local subject = subjectOf(build, condition, true)
    if subject then
        connect(point, onTrue, subject, truthy | openRead, nil, checkFacts)
        connect(point, onFalse, subject, falsy, nil, checkFacts)
        return
    end
    if kind == 'binary' and (operator == '~=' or operator == '==') then
        local right = ast.next[left]
        local value, isLiteral = literalOf(ast, right)
        local literalNode = right
        subject = isLiteral and subjectOf(build, left, true) or nil
        if not subject then
            value, isLiteral = literalOf(ast, left)
            literalNode = left
            subject = isLiteral and subjectOf(build, right, true) or nil
        end
        if subject then
            local equal = operator == '=='
            if value == nil then
                connect(point, onTrue, subject, equal and nilBit or nonNil, nil, checkFacts)
                connect(point, onFalse, subject, equal and nonNil or nilBit, nil, checkFacts)
            else
                local comparison = comparisonOf(build.comparisons, subject, value, assert(literalNode))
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
---@return VM.FlowPoint?
local function buildFlow(build, root, jumps)
    local ast = build.ast
    local graph = build.graph

    ---@param block integer
    ---@param following? VM.FlowPoint
    ---@param parent? VM.FlowScope
    ---@param breakTarget? VM.FlowPoint
    ---@param continueTarget? VM.FlowPoint
    ---@return VM.FlowPoint?
    local function buildBlock(block, following, parent, breakTarget, continueTarget)
        ---@type VM.FlowScope
        local scope = { parent = parent, labels = {} }
        local statements = {}
        local node = ast.first[block]
        while node do
            statements[#statements+1] = node
            node = ast.next[node]
        end
        for index = #statements, 1, -1 do
            local statement = statements[index]
            local kind, child = ast.kind[statement], ast.first[statement]
            ---@type VM.FlowPoint
            local point = { edges = {} }
            if kind == 'do' then
                connect(point, buildBlock(statement, following, scope, breakTarget, continueTarget))
            elseif kind == 'if' then
                local branches = {}
                while child do
                    branches[#branches+1] = child
                    child = ast.next[child]
                end
                local alternative = following
                for branchIndex = #branches, 1, -1 do
                    local first = ast.first[branches[branchIndex]]
                    if first and ast.kind[first] == 'block' then
                        local body = buildBlock(first, following, scope, breakTarget, continueTarget)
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
                        local entry = body and buildBlock(body, following, scope, breakTarget, continueTarget) or following
                        branch(build, condition, first, entry, alternative)
                        alternative = condition
                    end
                end
                connect(point, alternative)
            elseif kind == 'while' then
                local condition = ast.kind[child] ~= 'block' and child or nil
                local body = condition and ast.next[condition] or child
                local entry = body and ast.kind[body] == 'block' and buildBlock(body, point, scope, following, point) or nil
                branch(build, point, condition, entry or point, following)
            elseif kind == 'repeat' and child then
                ---@type VM.FlowPoint
                local condition = { edges = {} }
                local entry = buildBlock(child, condition, scope, following, condition)
                branch(build, condition, ast.next[child], following, entry)
                connect(point, entry)
            elseif kind == 'for-numeric' or kind == 'for-in' then
                ---@type VM.FlowPoint
                local iteration = { edges = {} }
                if kind == 'for-in' then
                    addEvent(iteration, { kind = 'clear-fields' })
                end
                local exit = point
                while child and ast.kind[child] ~= 'block' do
                    if ast.kind[child] == 'name' then
                        addWrite(iteration, child)
                    else
                        exit = evaluateFlow(build, exit, child)
                    end
                    child = ast.next[child]
                end
                connect(exit, iteration)
                connect(iteration, child and buildBlock(child, iteration, scope, following, iteration))
                connect(iteration, following)
            elseif kind == 'break' then
                connect(point, breakTarget)
            elseif kind == 'continue' then
                connect(point, continueTarget)
            elseif kind == 'goto' then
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
                local subject = subjectOf(build, child, true)
                if subject then
                    local actions = {}
                    local item = ast.next[child]
                    while item do
                        local typeNode = ast.first[item]
                        if typeNode and ast.kind[typeNode] ~= 'cat-cast-optional' then
                            local kind = ast.kind[typeNode]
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
                        item = ast.next[item]
                    end
                    if #actions > 0 then
                        local casts = point.casts or {}
                        casts[subject] = actions
                        point.casts = casts
                    end
                end
                connect(point, following)
            else
                local exit = evaluateFlow(build, point, statement)
                if kind == 'assign' then
                    for _ = 1, ast.data[statement] do
                        addTargetWrite(build, exit, child)
                        child = ast.next[child]
                    end
                elseif kind == 'function-declaration' then
                    addTargetWrite(build, exit, child)
                elseif kind == 'global-function' then
                    if not graph.definitions[child] then
                        addTargetWrite(build, exit, child)
                    end
                elseif kind == 'local' or kind == 'local-function' or kind == 'global' then
                    if ast.kind[child] == 'prefix-attribute' then
                        child = ast.next[child]
                    end
                    while ast.kind[child] == 'name' do
                        if kind == 'global' then
                            addFieldWrite(exit, ast.data[child])
                        else
                            addWrite(exit, child)
                        end
                        child = ast.next[child]
                    end
                end
                local target = kind == 'call' and stableFunction(build, child) or nil
                if kind ~= 'return' and not graph.noReturnSignatures[target] then
                    local signature = graph.narrowSignatures[target]
                    if signature then
                        collectArgumentAssertions(build, exit, child, signature)
                    end
                    connect(exit, following)
                end
            end
            following = point
        end
        return following
    end

    return buildBlock(root)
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

--- 判断事件是否会改变 subject 已证明的事实。
---@param event VM.FlowEvent
---@param subject VM.FlowSubject
---@return boolean
local function mutates(event, subject)
    if type(subject) == 'number' then
        return event.kind == 'write' and event.declaration == subject
    end
    if subject.subject then
        return mutates(event, subject.subject)
    end
    if subject.typeNode then
        return event.kind == 'write' and event.declaration == subject.root
    end
    return event.kind == 'call'
        or event.kind == 'clear-fields'
        or event.kind == 'write' and event.declaration == subject.root
        or event.kind == 'field-write' and event.key == subject.key
end

--- 判断读点之前（不含 limit 位置）是否有改变 subject 的事件。
---@param point VM.FlowPoint
---@param subject VM.FlowSubject
---@param limit? integer nil 琛ㄧず鏁寸偣
---@return boolean
local function mutatesBefore(point, subject, limit)
    local events = point.events
    if not events then
        return false
    end
    local last = limit and math.min(limit - 1, #events) or #events
    for index = 1, last do
        if mutates(events[index], subject) then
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
    if subject.subject and point.casts?[subject.subject] then
        return true
    end
    return mutatesBefore(point, subject)
end

---@param point VM.FlowPoint
---@param subject VM.FlowSubject
---@return boolean
local function invalidatesComparison(point, subject)
    return point.casts?[subject] ~= nil or invalidates(point, subject)
end

---@param point VM.FlowPoint
---@param edge VM.FlowEdge
---@param subject VM.FlowSubject
---@param fact? integer
---@return integer?
local function factOnEdge(point, edge, subject, fact)
    local constraint = point.assertions?[subject] or (subject == edge.subject and edge.fact or nil)
    if edge.clear or invalidates(point, subject) then
        fact = nil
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

---@param graph VM.Graph
---@param entry VM.FlowPoint
---@return VM.FlowPoint[]
local function solveFacts(graph, entry)
    entry.facts = {}
    local pending = { entry }
    local reached = { entry }
    while #pending > 0 do
        local point = table.remove(pending)
        local facts = assert(point.facts)
        for _, edge in ipairs(point.edges) do
            if not canFollow(graph, point, edge) then
                goto continue
            end
            local target = edge.target
            local incoming = target.facts
            if incoming then
                local changed = false
                for subject, previous in pairs(incoming) do
                    local outgoing = factOnEdge(point, edge, subject, facts[subject])
                    local combined = outgoing and (((previous | outgoing) & all) | (previous & outgoing & openRead))
                    if combined == all then
                        combined = nil
                    end
                    if combined ~= previous then
                        incoming[subject] = combined
                        changed = true
                    end
                end
                if changed then
                    pending[#pending+1] = target
                end
            else
                incoming = {}
                for subject, fact in pairs(facts) do
                    incoming[subject] = factOnEdge(point, edge, subject, fact)
                end
                if edge.subject and not facts[edge.subject] then
                    incoming[edge.subject] = edge.fact
                end
                for subject, fact in pairs(point.assertions or {}) do
                    if not facts[subject] then
                        incoming[subject] = fact
                    end
                end
                target.facts = incoming
                reached[#reached+1] = target
                pending[#pending+1] = target
            end
            ::continue::
        end
    end
    return reached
end

--- 判断流点中指定序号之前是否有调用事件。
---@param point VM.FlowPoint
---@param limit? integer
---@return boolean
local function hasCallBefore(point, limit)
    local events = point.events
    if not events then
        return false
    end
    local last = limit and math.min(limit - 1, #events) or #events
    for index = 1, last do
        if events[index].kind == 'call' then
            return true
        end
    end
    return false
end

--- 取得流点对指定局部产生的最后一次效果。
---@param point VM.FlowPoint
---@param declaration integer
---@param captured boolean
---@return integer? source 鍐欏叆鏉ユ簮
---@return boolean uncertain 鏃犳硶鎺掗櫎闂寘鍐欏叆
local function lastLocalEffect(point, declaration, captured)
    local events = point.events
    if not events then
        return nil, false
    end
    for index = #events, 1, -1 do
        local event = events[index]
        if event.kind == 'write' and event.declaration == declaration then
            return event.source, false
        end
        if captured and event.kind == 'call' then
            return nil, true
        end
    end
    return nil, false
end

--- 按登记顺序列出读点事件及其中序号。
---@param point VM.FlowPoint
---@return { node: integer, order: integer }[]
local function pointReads(point)
    local reads = {}
    for index, event in ipairs(point.events or {}) do
        if event.kind == 'read' then
            reads[#reads+1] = { node = assert(event.node), order = index }
        end
    end
    return reads
end

---@param build VM.FlowBuild
---@param comparisonInputs table<VM.FlowPoint, VM.FlowComparisonState>
---@param reached VM.FlowPoint[]
---@param castOverridden table<integer, true>
local function recordReadFacts(build, comparisonInputs, reached, castOverridden)
    local ast = build.ast
    local graph = build.graph
    local comparisons = build.comparisons
    local types = build.types
    local invalidReturnFacts = {}
    for _, point in ipairs(reached) do
        for _, entry in ipairs(pointReads(point)) do
            local read = entry.node
            local subject = subjectOf(build, read)
            local ordered = subject == nil or not mutatesBefore(point, subject, entry.order)
            local flowRead = graph.flowReads[read] or {}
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
                ---@type { call: integer, index: integer }?
                local slot = graph.returnSlots[subject] or graph.declaredReturnSlots[subject]
                if graph.reassignedLocals[subject]
                or graph.capturedWrites[subject]
                or castOverridden[subject] then
                    slot = nil
                end
                if slot then
                    for related, relatedFact in pairs(point.facts or {}) do
                        local relatedSlot = type(related) == 'number'
                            and (graph.returnSlots[related] or graph.declaredReturnSlots[related])
                        if  relatedSlot?.call == slot.call
                        and related ~= subject
                        and not graph.reassignedLocals[related]
                        and not graph.capturedWrites[related]
                        and not castOverridden[related] then
                            local allowed = relatedFact & all
                            local wantTruthy
                            if allowed == truthy then
                                wantTruthy = true
                            elseif allowed == falsy then
                                wantTruthy = false
                            end
                            if wantTruthy ~= nil then
                                local invalid = invalidReturnFacts[read] or {}
                                if not invalid[related] then
                                    local facts = flowRead.returnFacts or {}
                                    local previous = facts[related]
                                    if previous == nil then
                                        facts[related] = wantTruthy
                                        flowRead.returnFacts = facts
                                    elseif previous ~= wantTruthy then
                                        facts[related] = nil
                                        invalid[related] = true
                                        invalidReturnFacts[read] = invalid
                                    end
                                end
                            end
                        end
                    end
                end
            end
            local fact = subject and ordered and point.facts?[subject]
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
            if subject and fact then
                if type(subject) == 'number' then
                    flowRead.root = subject
                    flowRead.fact = fact
                elseif ordered then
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

---@param state VM.FlowCastState
---@param point VM.FlowPoint
---@param edge VM.FlowEdge
---@return VM.FlowCastState
local function castStateOnEdge(state, point, edge)
    local result = copyCastState(state)
    for subject in pairs(result) do
        if edge.clear or invalidates(point, subject) then
            result[subject] = { {} }
        end
    end
    return result
end

---@param graph VM.Graph
---@param entry VM.FlowPoint
---@param reached VM.FlowPoint[]
---@param predecessors table<VM.FlowPoint, VM.FlowPredecessor[]>
---@return table<VM.FlowPoint, VM.FlowCastState>
local function solveCastStates(graph, entry, reached, predecessors)
    local subjects, known = {}, {}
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
            state[subject] = { {} }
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
                            states[#states+1] = castStateOnEdge(previous, predecessor.point, predecessor.edge)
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
        for _, entry in ipairs(pointReads(point)) do
            local read = entry.node
            local subject = subjectOf(build, read)
            local alternatives = subject and state?[subject]
            local active = false
            for _, sequence in ipairs(alternatives or {}) do
                active = active or #sequence > 0
            end
            local declaration = type(subject) == 'number' and subject or subject?.root
            if active and declaration and not graph.capturedWrites[declaration] then
                graph.castReads[read] = alternatives
            end
        end
    end
end

---@param graph VM.Graph
---@param entry VM.FlowPoint
---@param reached VM.FlowPoint[]
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
local function recordLocalReads(graph, entry, reached, predecessors)
    for _, point in ipairs(reached) do
        for _, entryRead in ipairs(pointReads(point)) do
            local read = entryRead.node
            local declaration = graph.definitions[read]
            if not declaration or not graph.reassignedLocals[declaration] then
                goto continue
            end
            local captured = graph.capturedWrites[declaration] == true
            local uncertain = captured and hasCallBefore(point, entryRead.order)
            local visited, sources, pending = {}, {}, { point }
            while #pending > 0 and not uncertain do
                local current = table.remove(pending)
                if not visited[current] then
                    visited[current] = true
                    if current == entry then
                        uncertain = true
                        break
                    end
                    for _, previous in ipairs(predecessors[current] or {}) do
                        local source, effectUncertain = lastLocalEffect(previous, declaration, captured)
                        if source then
                            sources[source] = true
                        elseif effectUncertain then
                            uncertain = true
                            break
                        else
                            pending[#pending+1] = previous
                        end
                    end
                end
            end
            local ordered = {}
            for source in pairs(sources) do
                ordered[#ordered+1] = source
            end
            table.sort(ordered)
            graph.valueReads[read] = not uncertain and ordered or false
            ::continue::
        end
    end
end

---@param left table<VM.FieldWrite, true>
---@param right? table<VM.FieldWrite, true>
---@return boolean
local function sameWriteSet(left, right)
    if not right then
        return false
    end
    for write in pairs(left) do
        if not right[write] then
            return false
        end
    end
    for write in pairs(right) do
        if not left[write] then
            return false
        end
    end
    return true
end

--- 计算进入各流点前在所有路径上都已执行的字段写入。
---@param reached VM.FlowPoint[]
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param entry VM.FlowPoint
---@param pointWrites table<VM.FlowPoint, VM.FieldWrite[]>
---@return table<VM.FlowPoint, table<VM.FieldWrite, true>?>
local function solveDefiniteWrites(reached, predecessors, entry, pointWrites)
    local definite = { [entry] = {} }
    local changed = true
    while changed do
        changed = false
        for _, point in ipairs(reached) do
            if point ~= entry then
                local result
                for _, previous in ipairs(predecessors[point] or {}) do
                    local known = definite[previous]
                    if known then
                        local merged = {}
                        for write in pairs(known) do
                            merged[write] = true
                        end
                        for _, write in ipairs(pointWrites[previous] or {}) do
                            merged[write] = true
                        end
                        if not result then
                            result = merged
                        else
                            for write in pairs(result) do
                                if not merged[write] then
                                    result[write] = nil
                                end
                            end
                        end
                    end
                end
                result = result or {}
                if not sameWriteSet(result, definite[point]) then
                    definite[point] = result
                    changed = true
                end
            end
        end
    end
    return definite
end

--- 收集读点可达的字段写入，按由近到远排列；无法证明必然执行时标记为条件写入。
---@param point VM.FlowPoint
---@param order integer 读事件在流点中的序号
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param pointWrites table<VM.FlowPoint, VM.FieldWrite[]>
---@param definite table<VM.FlowPoint, table<VM.FieldWrite, true>?>
---@return { write: VM.FieldWrite, conditional?: true }[]
local function collectFieldWrites(point, order, predecessors, pointWrites, definite)
    local writes = {}
    local seen = {}
    local events = point.events or {}
    for index = order - 1, 1, -1 do
        local event = events[index]
        if event.kind == 'field-write' and event.write and not seen[event.write] then
            seen[event.write] = true
            writes[#writes+1] = { write = event.write }
        end
    end
    local required = definite[point] or {}
    local visited = { [point] = true }
    local pending = { point }
    while #pending > 0 do
        local current = table.remove(pending, 1)
        for _, previous in ipairs(predecessors[current] or {}) do
            if not visited[previous] then
                visited[previous] = true
                for _, write in ipairs(pointWrites[previous] or {}) do
                    if not seen[write] then
                        seen[write] = true
                        writes[#writes+1] = {
                            write = write,
                            conditional = not required[write] or nil,
                        }
                    end
                end
                pending[#pending+1] = previous
            end
        end
    end
    return writes
end

--- 记录每个字段读点可达的写入，供字段求值与状态查询复用。
---@param build VM.FlowBuild
---@param entry VM.FlowPoint
---@param reached VM.FlowPoint[]
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
local function recordFieldReadWrites(build, entry, reached, predecessors)
    local ast = build.ast
    local graph = build.graph
    local pointWrites = {}
    local total = 0
    for _, point in ipairs(reached) do
        local writes
        for _, event in ipairs(point.events or {}) do
            if event.kind == 'field-write' and event.write then
                writes = writes or {}
                writes[#writes+1] = event.write
            end
        end
        if writes then
            pointWrites[point] = writes
            total = total + #writes
        end
    end
    if total == 0 then
        return
    end
    local definite = solveDefiniteWrites(reached, predecessors, entry, pointWrites)
    for _, point in ipairs(reached) do
        for index, event in ipairs(point.events or {}) do
            if event.kind == 'read' then
                local node = assert(event.node)
                local kind = ast.kind[node]
                if kind == 'field' or kind == 'safe-field' then
                    graph.fieldReadWrites[node] = collectFieldWrites(
                        point, index, predecessors, pointWrites, definite
                    )
                end
            end
        end
    end
end

---@param ast LuaParser.AstSnapshot
---@param graph VM.Graph
---@param root integer
local function analyzeBlock(ast, graph, root)
    local jumps = {}
    ---@type VM.FlowBuild
    local build = {
        ast = ast,
        graph = graph,
        fields = {},
        comparisons = {},
        types = {},
    }
    local entry = buildFlow(build, root, jumps)
    if not entry then
        return
    end
    resolveJumps(jumps)
    local reached = solveFacts(graph, entry)

    local predecessors = {}
    local castPredecessors = {}
    for _, point in ipairs(reached) do
        for _, edge in ipairs(point.edges) do
            if canFollow(graph, point, edge) then
                local incoming = predecessors[edge.target] or {}
                incoming[#incoming+1] = point
                predecessors[edge.target] = incoming
                local castIncoming = castPredecessors[edge.target] or {}
                castIncoming[#castIncoming+1] = { point = point, edge = edge }
                castPredecessors[edge.target] = castIncoming
            end
        end
    end
    local castInputs = solveCastStates(graph, entry, reached, castPredecessors)
    for _, known in pairs(build.comparisons) do
        table.sort(known, function (left, right)
            return left.order < right.order
        end)
    end
    local comparisonInputs = comparisonFlow.solve(
        graph, entry, castPredecessors, build.comparisons, canFollow, invalidatesComparison
    )
    recordCastReads(build, reached, castInputs)
    local castOverridden = {}
    for read in pairs(graph.castReads) do
        local declaration = graph.definitions[read]
        if declaration then
            castOverridden[declaration] = true
        end
    end
    recordReadFacts(build, comparisonInputs, reached, castOverridden)
    recordLocalReads(graph, entry, reached, predecessors)
    recordFieldReadWrites(build, entry, reached, predecessors)
end

--- 按可达控制流为局部和固定字段读点计算收窄事实。
---@param ast LuaParser.AstSnapshot
---@param graph VM.Graph
function ls.vm.analyzeFlow(ast, graph)
    analyzeBlock(ast, graph, ast.root)
    for node, kind in ipairs(ast.kind) do
        if kind == 'function' then
            local parameters = ast.first[node]
            local body = ast.next[parameters]
            if body then
                analyzeBlock(ast, graph, body)
            end
        end
    end
end

--- 登记局部重绑及潜在的闭包写入。
---@param graph VM.Graph
---@param declaration integer
---@param name string
function ls.vm.recordLocalWrite(graph, declaration, name)
    graph.reassignedLocals[declaration] = true
    if graph.outerLocals?[name] == declaration then
        graph.capturedWrites[declaration] = true
    end
end

---@param value? VM.Value
---@param fact integer
---@return VM.Value? value
---@return boolean matches
local function narrowMember(value, fact)
    local name = ls.vm.asType(value)?.type
    local allowed = fact & all
    if name == 'any' or name == 'unknown' then
        if name == 'unknown' then
            allowed = allowed & nonNil
        end
        if allowed == truthy and fact & openRead ~= 0 then
            return ls.vm.createType('truly'), true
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
---@return VM.Value? narrowed
---@return boolean matches
local function filterExpandedValue(value, fact)
    local members = ls.vm.asUnion(value)
    if not members then
        return narrowMember(value, fact)
    end
    local retained = ls.vm.createUnion()
    local changed = false
    for _, member in members:each() do
        local narrowed, matches = narrowMember(member, fact)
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

---@param value? VM.Value
---@param fact integer
---@return VM.Value? narrowed
---@return boolean? matches # nil 表示展开未完成
local function filterValue(value, fact)
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then
        return nil, nil
    end
    local narrowed, matches = filterExpandedValue(expanded, fact)
    if rawequal(narrowed, expanded) then
        return value, matches
    end
    return narrowed, matches
end

--- 筛出可作为指定真假结果的操作数成员。
---@param value? VM.Value
---@param wantTruthy boolean
---@return VM.Value? narrowed
---@return boolean? matches
function ls.vm.filterTruth(value, wantTruthy)
    return filterValue(value, wantTruthy and (truthy | openRead) or falsy)
end

--- 按读点仍有效的流事实收窄类型，冲突时保留原值。
---@param graph VM.Graph
---@param nodeId integer
---@param value? VM.Value
---@return VM.Value? narrowed
---@return boolean? matches # nil 表示展开未完成
function ls.vm.narrowRead(graph, nodeId, value)
    local read = graph.flowReads[nodeId]
    if not read or read.root and graph.capturedWrites[read.root] then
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
