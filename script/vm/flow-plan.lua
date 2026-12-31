local guide = require 'parser.guide'
local sources = require 'vm.flow-sources'
local appendFlow = require 'vm.flow-append'

---@alias VM.FlowGroup { nodes: integer[], calls?: true, children?: true, captures: table<integer, integer> }
---@alias VM.PendingFlow {
---    groups: table<integer, VM.FlowGroup>,
---    proofs: VM.ClosureReadProofs,
---    creation: VM.FlowCreationFacts,
---    localCalls: boolean,
---    globals?: table<integer, integer[]>,
--- }

local M = {}

--- 定位语义读点所属函数，无法确定时要求完整分析。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@return integer?
function M.owner(ast, graph, node)
    if node == ast.root or graph.functionParents[node] then return node end
    return graph.readOwners[node] or graph.localOwners[node] or graph.varargs[node]
        or graph.fieldWritesByNode[node]?.scope
end

---@param graph VM.Graph
---@param root integer
---@param owner integer
---@return integer?
local function outerFunction(graph, root, owner)
    while owner and owner ~= root do
        local parent = graph.functionParents[owner]
        if parent == root then return owner end
        owner = parent
    end
    return nil
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param together table<integer, boolean>
local function collectArrays(ast, graph, together)
    for _, slots in pairs(graph.arrayCalls or {}) do
        for _, binding in pairs(slots) do
            local owner = graph.localOwners[binding]
            if owner then together[owner] = true end
        end
    end
    for _, write in ipairs(graph.fieldWrites) do
        local receiver = ast.first[write.target]
        if receiver and ast.kind[receiver] == 'read' then
            local binding = graph.definitions[receiver]
            if binding and (appendFlow.isAppendIndex(ast, receiver) or appendFlow.loopIndex(ast, graph, receiver, binding)) then
                local owner = graph.localOwners[binding]
                if owner then together[owner] = true end
            end
        end
    end
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param parent integer
---@param owner integer
---@return integer
local function creationLimit(ast, graph, parent, owner)
    if graph.fieldScopeHasJumps[parent] then return math.maxinteger end
    local start, finish = guide.getRange(ast, owner)
    local current = ast.next[ast.first[parent]]
    local limit = math.maxinteger
    while current and current ~= owner do
        local child = ast.first[current]
        while child do
            local first, last = guide.getRange(ast, child)
            if first <= start and finish <= last then
                if ast.kind[current] == 'block' then limit = last end
                local kind = ast.kind[child]
                if kind == 'while' or kind == 'repeat' or kind == 'for-numeric' or kind == 'for-in' then
                    return last
                end
                break
            end
            child = ast.next[child]
        end
        if not child then return math.maxinteger end
        current = child
    end
    return limit
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param pending VM.PendingFlow
---@return table<integer, integer[]>
local function globalReads(ast, graph, pending)
    if pending.globals then return pending.globals end
    local reads = {}
    for node, scope in pairs(graph.readOwners) do
        if pending.groups[scope] and sources.globalName(ast, graph, node) then
            local list = reads[scope] or {}
            reads[scope] = list
            list[#list+1] = node
        end
    end
    pending.globals = reads
    return reads
end

--- 判断叶函数是否完全独立于创建点，包括回调可继承的全局字段保护。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param pending VM.PendingFlow
---@param owner integer
---@return boolean
function M.independentLeaf(ast, graph, pending, owner)
    local group = pending.groups[owner]
    if group.nodes[1] == owner or next(graph.environmentBindings)
    or not ast.first[ast.next[ast.first[owner]]] then return false end
    for _, node in ipairs(group.nodes) do
        if graph.functionParents[node] == owner then return false end
    end
    for read in pairs(group.captures) do
        if graph.readOwners[read] == owner then return false end
    end
    local callbacks = sources.callbackFields(ast, graph, pending.proofs)
    if not callbacks[owner] then return true end
    local fields = {}
    for _, node in ipairs(callbacks[owner]) do
        local receiver = ast.first[node]
        local global = sources.globalName(ast, graph, receiver)
        local key = ls.vm.getFixedFieldKey(ast, receiver)
        if not global or key == nil then return false end
        local keys = fields[global] or {}
        fields[global] = keys
        keys[key] = true
    end
    local parent = graph.functionParents[owner]
    local reads = globalReads(ast, graph, pending)[parent]
    if not reads then return true end
    local fixed = {}
    for _, node in ipairs(callbacks[parent] or {}) do
        if ast.kind[node] == 'field' then
            local receiver = ast.first[node]
            fixed[receiver] = ls.vm.getFixedFieldKey(ast, receiver)
        end
    end
    local limit = creationLimit(ast, graph, parent, owner)
    for _, read in ipairs(reads) do
        local keys = fields[ast.data[read]]
        if keys and (fixed[read] == nil or keys[fixed[read]])
        and guide.getRange(ast, read) <= limit then return false end
    end
    return true
end

--- 捕获写入与数组追加按声明所在函数成组计算。其余闭包只依赖父级创建点。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param proofs VM.ClosureReadProofs
---@return table<integer, VM.FlowGroup>? groups
---@return table<integer, integer>? captures
function M.split(ast, graph, proofs)
    if not next(graph.functionParents) or next(graph.implicitEnvironmentWrites)
    or next(graph.environmentCastNames) then return nil end
    local together = {}
    for declaration in pairs(graph.capturedWrites) do
        local owner = graph.localOwners[declaration]
        if not owner or owner == ast.root then return nil end
        together[owner] = true
    end
    collectArrays(ast, graph, together)
    if together[ast.root] then return nil end
    local required = {}
    for _, declarations in ipairs { proofs.singleDeclarations, graph.castTargets } do
        for declaration in pairs(declarations) do
            local fn = outerFunction(graph, ast.root, graph.localOwners[declaration])
            if not fn then return nil end
            required[fn] = true
        end
    end

    ---@type table<integer, VM.FlowGroup>
    local groups = {}
    for node in guide.eachKind(ast, 'function') do
        local parent = graph.functionParents[node]
        if not parent then return nil end
        local group = groups[parent]
        if group and together[parent] then
            together[node] = true
        elseif group or parent == ast.root and not required[node] then
            if group then group.children = true end
            group = { nodes = {}, captures = {} }
        end
        if group then
            group.nodes[#group.nodes+1] = node
            groups[node] = group
        end
    end
    if not next(groups) then return nil end
    for declaration in pairs(graph.capturedWrites) do
        local group = groups[graph.localOwners[declaration]]
        if group then group.calls = true end
    end
    local captures = {}
    for read, declaration in pairs(graph.definitions) do
        local scope = graph.readOwners[read]
        if scope and graph.localOwners[declaration] and scope ~= graph.localOwners[declaration] then
            local target = groups[scope]?.captures or captures
            target[read] = declaration
        end
    end
    return groups, captures
end

return M
