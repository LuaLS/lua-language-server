---@alias VM.FlowKey string|number|boolean
---@alias VM.FlowKeyedSubject { root: integer, key: VM.FlowKey, typeNode?: integer }
---@alias VM.FlowFields table<integer, table<VM.FlowKey, VM.FlowKeyedSubject>>
---@alias VM.FlowTypes table<integer, table<string, VM.FlowKeyedSubject>>
---@alias VM.FlowSubject integer|VM.FlowKeyedSubject
---@alias VM.FlowRead { root: integer, fact: integer }
---@alias VM.FlowEdge { target: VM.FlowPoint, subject?: VM.FlowSubject, fact?: integer, clear?: boolean, checkFacts?: boolean }

local truthy   = 1 << 0
local falseBit = 1 << 1
local nilBit   = 1 << 2
local openRead = 1 << 3
local nonNil   = truthy | falseBit
local falsy    = falseBit | nilBit
local all      = truthy | falsy

---@class VM.FlowPoint
---@field edges VM.FlowEdge[]
---@field reads? integer[]
---@field writes? table<integer, true?>
---@field fieldWrites? table<VM.FlowKey, true?>
---@field clearFields? boolean
---@field calls? integer
---@field outerCall? boolean
---@field assertions? table<VM.FlowSubject, integer>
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
local function connect(from, target, subject, fact, clear, checkFacts)
    if target then
        from.edges[#from.edges+1] = { target = target, subject = subject, fact = fact, clear = clear, checkFacts = checkFacts }
    end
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

---@param ast LuaParser.AstSnapshot
---@param graph VM.Graph
---@param fields VM.FlowFields
---@param node? integer
---@param create? boolean
---@return VM.FlowSubject?
local function subjectOf(ast, graph, fields, node, create)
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

---@param kind? string
---@return boolean
local function isCall(kind)
    return kind == 'call' or kind == 'safe-call'
end

---@param ast LuaParser.AstSnapshot
---@param graph VM.Graph
---@param node? integer
---@return integer?
local function stableFunction(ast, graph, node)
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

---@param ast LuaParser.AstSnapshot
---@param graph VM.Graph
---@param point VM.FlowPoint
---@param types VM.FlowTypes
---@param callee? integer
---@param signature table<integer, VM.NarrowArgument>
local function collectArgumentAssertions(ast, graph, point, types, callee, signature)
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
local function addWrite(point, declaration)
    if declaration then
        point.writes = point.writes or {}
        point.writes[declaration] = true
    end
end

---@param point VM.FlowPoint
---@param key? VM.FlowKey
local function addFieldWrite(point, key)
    if key == nil then
        point.clearFields = true
        return
    end
    local writes = point.fieldWrites or {}
    writes[key] = true
    point.fieldWrites = writes
end

---@param ast LuaParser.AstSnapshot
---@param graph VM.Graph
---@param point VM.FlowPoint
---@param target? integer
local function addTargetWrite(ast, graph, point, target)
    local declaration = graph.definitions[target]
    addWrite(point, declaration)
    local kind = ast.kind[target]
    if kind == 'field' or kind == 'method' then
        addFieldWrite(point, fieldKey(ast, ast.first[target]))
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

---@param ast LuaParser.AstSnapshot
---@param graph VM.Graph
---@param fields VM.FlowFields
---@param point VM.FlowPoint
---@param node? integer
---@param outerCall? boolean
---@return VM.FlowPoint
local function evaluateFlow(ast, graph, fields, point, node, outerCall)
    if not node or ast.kind[node] == 'function' then
        return point
    end
    if shortCircuit(ast, node) then
        ---@type VM.FlowPoint
        local joined = { edges = {} }
        branch(ast, graph, fields, point, node, joined, joined)
        return joined
    end
    local child = ast.first[node]
    while child do
        point = evaluateFlow(ast, graph, fields, point, child)
        child = ast.next[child]
    end
    local kind = ast.kind[node]
    if isCall(kind) then
        point.calls = (point.calls or 0) + 1
        point.outerCall = outerCall
    end
    if kind == 'field' or kind == 'read' and graph.definitions[node] then
        local reads = point.reads or {}
        reads[#reads+1] = node
        point.reads = reads
    end
    return point
end

---@param ast LuaParser.AstSnapshot
---@param graph VM.Graph
---@param fields VM.FlowFields
---@param point VM.FlowPoint
---@param condition? integer
---@param onTrue? VM.FlowPoint
---@param onFalse? VM.FlowPoint
---@param checkFacts? boolean
function branch(ast, graph, fields, point, condition, onTrue, onFalse, checkFacts)
    local outerCall = isCall(ast.kind[condition])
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
        branch(ast, graph, fields, right, ast.next[left], onTrue, onFalse, true)
        if logical == 'and' then
            branch(ast, graph, fields, point, left, right, onFalse, true)
        else
            branch(ast, graph, fields, point, left, onTrue, right, true)
        end
        return
    end
    point = evaluateFlow(ast, graph, fields, point, condition, outerCall)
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
    local subject = subjectOf(ast, graph, fields, condition, true)
    if subject then
        connect(point, onTrue, subject, truthy | openRead, nil, checkFacts)
        connect(point, onFalse, subject, falsy, nil, checkFacts)
        return
    end
    if  kind == 'binary'
    and (operator == '~=' or operator == '==')
    and ast.kind[ast.next[left]] == 'nil' then
        subject = subjectOf(ast, graph, fields, left, true)
    end
    if subject and checkFacts then
        local equal = operator == '=='
        connect(point, onTrue, subject, equal and nilBit or nonNil, nil, true)
        connect(point, onFalse, subject, equal and nonNil or nilBit, nil, true)
        return
    end
    connect(point, onTrue, operator == '~=' and subject or nil, nonNil)
    connect(point, onFalse, operator == '==' and subject or nil, nonNil)
end

---@param ast LuaParser.AstSnapshot
---@param graph VM.Graph
---@param root integer
---@param jumps VM.FlowJump[]
---@param fields VM.FlowFields
---@param types VM.FlowTypes
---@return VM.FlowPoint?
local function buildFlow(ast, graph, root, jumps, fields, types)

    ---@param block integer
    ---@param following? VM.FlowPoint
    ---@param parent? VM.FlowScope
    ---@param breakTarget? VM.FlowPoint
    ---@return VM.FlowPoint?
    local function build(block, following, parent, breakTarget)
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
                connect(point, build(statement, following, scope, breakTarget))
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
                        local body = build(first, following, scope, breakTarget)
                        if ast.data[branches[branchIndex]] == 'else' then
                            alternative = body
                        else
                            ---@type VM.FlowPoint
                            local condition = { edges = {} }
                            branch(ast, graph, fields, condition, nil, body, alternative)
                            alternative = condition
                        end
                    elseif first then
                        ---@type VM.FlowPoint
                        local condition = { edges = {} }
                        local body = ast.next[first]
                        branch(ast, graph, fields, condition, first, body and build(body, following, scope, breakTarget) or following, alternative)
                        alternative = condition
                    end
                end
                connect(point, alternative)
            elseif kind == 'while' then
                local condition = ast.kind[child] ~= 'block' and child or nil
                local body = condition and ast.next[condition] or child
                local entry = body and ast.kind[body] == 'block' and build(body, point, scope, following) or nil
                branch(ast, graph, fields, point, condition, entry or point, following)
            elseif kind == 'repeat' and child then
                ---@type VM.FlowPoint
                local condition = { edges = {} }
                local entry = build(child, condition, scope, following)
                branch(ast, graph, fields, condition, ast.next[child], following, entry)
                connect(point, entry)
            elseif kind == 'for-numeric' or kind == 'for-in' then
                ---@type VM.FlowPoint
                local iteration = { edges = {}, clearFields = kind == 'for-in' }
                local exit = point
                while child and ast.kind[child] ~= 'block' do
                    if ast.kind[child] == 'name' then
                        addWrite(iteration, child)
                    else
                        exit = evaluateFlow(ast, graph, fields, exit, child)
                    end
                    child = ast.next[child]
                end
                connect(exit, iteration)
                connect(iteration, child and build(child, iteration, scope, following))
                connect(iteration, following)
            elseif kind == 'break' then
                connect(point, breakTarget)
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
            else
                local exit = evaluateFlow(ast, graph, fields, point, statement, isCall(kind))
                if kind == 'assign' then
                    for _ = 1, ast.data[statement] do
                        addTargetWrite(ast, graph, exit, child)
                        child = ast.next[child]
                    end
                elseif kind == 'function-declaration' then
                    addTargetWrite(ast, graph, exit, child)
                elseif kind == 'global-function' then
                    if not graph.definitions[child] then
                        addTargetWrite(ast, graph, exit, child)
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
                local target = kind == 'call' and stableFunction(ast, graph, child) or nil
                if kind ~= 'return' and not graph.noReturnSignatures[target] then
                    local signature = graph.narrowSignatures[target]
                    if signature then
                        collectArgumentAssertions(ast, graph, exit, types, child, signature)
                    end
                    connect(exit, following)
                end
            end
            following = point
        end
        return following
    end

    return build(root)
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

---@param point VM.FlowPoint
---@param subject VM.FlowSubject
---@return boolean
local function invalidates(point, subject)
    if type(subject) == 'number' then
        return point.writes?[subject] == true
    end
    if subject.typeNode then
        return point.writes?[subject.root] == true
    end
    return point.clearFields == true
        or point.calls ~= nil
        or point.writes?[subject.root] == true
        or point.fieldWrites?[subject.key] == true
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
        return (fact & constraint & all) | ((fact | constraint) & openRead)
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

---@param ast LuaParser.AstSnapshot
---@param graph VM.Graph
---@param fields VM.FlowFields
---@param types VM.FlowTypes
---@param reached VM.FlowPoint[]
local function recordReadFacts(ast, graph, fields, types, reached)
    for _, point in ipairs(reached) do
        for _, read in ipairs(point.reads or {}) do
            local subject = subjectOf(ast, graph, fields, read)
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
            end
            local fact = subject and point.facts?[subject]
            if subject and fact then
                if type(subject) == 'number' then
                    graph.flowReads[read] = { root = subject, fact = fact }
                elseif not point.calls or point.calls == 1 and point.outerCall then
                    graph.flowReads[read] = { root = subject.root, fact = fact }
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
    local fields = {}
    local types = {}
    local entry = buildFlow(ast, graph, root, jumps, fields, types)
    if not entry then
        return
    end
    resolveJumps(jumps)
    recordReadFacts(ast, graph, fields, types, solveFacts(graph, entry))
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
---@param unionValue fun(members: VM.ValuePack): VM.Value?
---@return VM.Value? value
---@return boolean matches
local function narrowMember(value, fact, unionValue)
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
            return unionValue { false, n = 2 }, true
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
---@param unionValue fun(members: VM.ValuePack): VM.Value?
---@param addUnionMember fun(members: VM.ValuePack, value?: VM.Value)
---@return VM.Value? narrowed
---@return boolean matches
local function filterValue(value, fact, unionValue, addUnionMember)
    local members = ls.vm.asType(value)?.members
    if not members then
        return narrowMember(value, fact, unionValue)
    end
    local retained = { n = 0 }
    local changed = false
    for index = 1, members.n do
        local member = members[index]
        local narrowed, matches = narrowMember(member, fact, unionValue)
        if matches then
            addUnionMember(retained, narrowed)
        end
        changed = changed or not matches or narrowed ~= member
    end
    if retained.n == 0 then
        return value, false
    end
    if not changed then
        return value, true
    end
    return unionValue(retained), true
end

--- 筛出可作为指定真假结果的操作数成员。
---@param value? VM.Value
---@param wantTruthy boolean
---@param unionValue fun(members: VM.ValuePack): VM.Value?
---@param addUnionMember fun(members: VM.ValuePack, value?: VM.Value)
---@return VM.Value? narrowed
---@return boolean matches
function ls.vm.filterTruth(value, wantTruthy, unionValue, addUnionMember)
    return filterValue(value, wantTruthy and (truthy | openRead) or falsy, unionValue, addUnionMember)
end

--- 按读点仍有效的流事实收窄类型，冲突时保留原值。
---@param graph VM.Graph
---@param nodeId integer
---@param value? VM.Value
---@param unionValue fun(members: VM.ValuePack): VM.Value?
---@param addUnionMember fun(members: VM.ValuePack, value?: VM.Value)
---@return VM.Value? narrowed
---@return boolean matches
function ls.vm.narrowRead(graph, nodeId, value, unionValue, addUnionMember)
    local read = graph.flowReads[nodeId]
    if not read or graph.capturedWrites[read.root] then
        return value, true
    end
    local narrowed, matches = filterValue(value, read.fact, unionValue, addUnionMember)
    if matches then
        return narrowed, true
    end
    return value, false
end
