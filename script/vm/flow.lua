---@class VM.FlowPoint
---@field edges { target: VM.FlowPoint, nonNil?: integer, clear?: boolean }[]
---@field reads? integer[]
---@field writes? table<integer, true?>
---@field facts? table<integer, true?>

---@class VM.FlowScope
---@field parent? VM.FlowScope
---@field labels table<string, VM.FlowPoint|false|nil>

---@alias VM.FlowJump { point: VM.FlowPoint, scope: VM.FlowScope, name?: string, following?: VM.FlowPoint }

---@param from VM.FlowPoint
---@param target? VM.FlowPoint
---@param nonNil? integer
---@param clear? boolean
local function connect(from, target, nonNil, clear)
    if target then
        from.edges[#from.edges+1] = { target = target, nonNil = nonNil, clear = clear }
    end
end

---@param ast LuaParser.AstSnapshot
---@param graph VM.Graph
---@param point VM.FlowPoint
---@param node? integer
local function collectReads(ast, graph, point, node)
    if not node or ast.kind[node] == 'function' then
        return
    end
    if ast.kind[node] == 'read' and graph.definitions[node] then
        local reads = point.reads or {}
        reads[#reads+1] = node
        point.reads = reads
    end
    local child = ast.first[node]
    while child do
        collectReads(ast, graph, point, child)
        child = ast.next[child]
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

---@param ast LuaParser.AstSnapshot
---@param graph VM.Graph
---@param point VM.FlowPoint
---@param condition? integer
---@param onTrue? VM.FlowPoint
---@param onFalse? VM.FlowPoint
local function branch(ast, graph, point, condition, onTrue, onFalse)
    collectReads(ast, graph, point, condition)
    local kind = ast.kind[condition]
    if kind == 'boolean' or kind == 'nil' then
        if ast.data[condition] == true then
            connect(point, onTrue)
        else
            connect(point, onFalse)
        end
        return
    end
    local operator = ast.data[condition]
    local left = ast.first[condition]
    local declaration
    if  kind == 'binary'
    and (operator == '~=' or operator == '==')
    and ast.kind[left] == 'read'
    and ast.kind[ast.next[left]] == 'nil' then
        declaration = graph.definitions[left]
    end
    connect(point, onTrue, operator == '~=' and declaration or nil)
    connect(point, onFalse, operator == '==' and declaration or nil)
end

---@param ast LuaParser.AstSnapshot
---@param graph VM.Graph
---@param root integer
---@param jumps VM.FlowJump[]
---@return VM.FlowPoint?
local function buildFlow(ast, graph, root, jumps)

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
                            branch(ast, graph, condition, nil, body, alternative)
                            alternative = condition
                        end
                    elseif first then
                        ---@type VM.FlowPoint
                        local condition = { edges = {} }
                        local body = ast.next[first]
                        branch(ast, graph, condition, first, body and build(body, following, scope, breakTarget) or following, alternative)
                        alternative = condition
                    end
                end
                connect(point, alternative)
            elseif kind == 'while' then
                local condition = ast.kind[child] ~= 'block' and child or nil
                local body = condition and ast.next[condition] or child
                local entry = body and ast.kind[body] == 'block' and build(body, point, scope, following) or nil
                branch(ast, graph, point, condition, entry or point, following)
            elseif kind == 'repeat' and child then
                ---@type VM.FlowPoint
                local condition = { edges = {} }
                local entry = build(child, condition, scope, following)
                branch(ast, graph, condition, ast.next[child], following, entry)
                connect(point, entry)
            elseif kind == 'for-numeric' or kind == 'for-in' then
                ---@type VM.FlowPoint
                local iteration = { edges = {} }
                while child and ast.kind[child] ~= 'block' do
                    if ast.kind[child] == 'name' then
                        addWrite(iteration, child)
                    else
                        collectReads(ast, graph, point, child)
                    end
                    child = ast.next[child]
                end
                connect(point, iteration)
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
                collectReads(ast, graph, point, statement)
                if kind == 'assign' then
                    for _ = 1, ast.data[statement] do
                        addWrite(point, graph.definitions[child])
                        child = ast.next[child]
                    end
                elseif kind == 'function-declaration' then
                    addWrite(point, graph.definitions[child])
                elseif kind == 'local' or kind == 'local-function' then
                    if ast.kind[child] == 'prefix-attribute' then
                        child = ast.next[child]
                    end
                    while ast.kind[child] == 'name' do
                        addWrite(point, child)
                        child = ast.next[child]
                    end
                end
                if kind ~= 'return' then
                    connect(point, following)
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
            connect(jump.point, jump.following, nil, true)
        end
    end
end

---@param entry VM.FlowPoint
---@return VM.FlowPoint[]
local function solveFacts(entry)
    entry.facts = {}
    local pending = { entry }
    local reached = { entry }
    while #pending > 0 do
        local point = table.remove(pending)
        local facts = assert(point.facts)
        for _, edge in ipairs(point.edges) do
            local target = edge.target
            local incoming = target.facts
            if incoming then
                local changed = false
                for declaration in pairs(incoming) do
                    if declaration ~= edge.nonNil
                    and (edge.clear or not facts[declaration] or point.writes?[declaration]) then
                        incoming[declaration] = nil
                        changed = true
                    end
                end
                if changed then
                    pending[#pending+1] = target
                end
            else
                incoming = {}
                if not edge.clear then
                    for declaration in pairs(facts) do
                        if not point.writes?[declaration] then
                            incoming[declaration] = true
                        end
                    end
                end
                if edge.nonNil then
                    incoming[edge.nonNil] = true
                end
                target.facts = incoming
                reached[#reached+1] = target
                pending[#pending+1] = target
            end
        end
    end
    return reached
end

---@param graph VM.Graph
---@param reached VM.FlowPoint[]
local function recordNonNilReads(graph, reached)
    for _, point in ipairs(reached) do
        for _, read in ipairs(point.reads or {}) do
            local declaration = graph.definitions[read]
            if declaration and point.facts?[declaration] then
                graph.nonNilReads[read] = declaration
            end
        end
    end
end

---@param ast LuaParser.AstSnapshot
---@param graph VM.Graph
---@param root integer
local function analyzeBlock(ast, graph, root)
    local jumps = {}
    local entry = buildFlow(ast, graph, root, jumps)
    if not entry then
        return
    end
    resolveJumps(jumps)
    recordNonNilReads(graph, solveFacts(entry))
end

--- 按可达控制流为局部读点计算非空事实。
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

--- 登记潜在的闭包写入。
---@param graph VM.Graph
---@param declaration integer
---@param name string
function ls.vm.recordCapturedWrite(graph, declaration, name)
    if graph.outerLocals?[name] == declaration then
        graph.capturedWrites[declaration] = true
    end
end

--- 在判空事实仍有效时过滤联合类型的 nil 成员。
---@param graph VM.Graph
---@param nodeId integer
---@param value? VM.Value
---@param unionValue fun(members: VM.ValuePack): VM.Value?
---@return VM.Value?
function ls.vm.narrowRead(graph, nodeId, value, unionValue)
    local declaration = graph.nonNilReads[nodeId]
    if not declaration or graph.capturedWrites[declaration] then
        return value
    end
    local members = ls.vm.asType(value)?.members
    if not members then
        return value
    end
    local retained = { n = 0 }
    for index = 1, members.n do
        local member = members[index]
        if member ~= nil then
            retained.n = retained.n + 1
            retained[retained.n] = member
        end
    end
    if retained.n == 0 or retained.n == members.n then
        return value
    end
    return unionValue(retained)
end
