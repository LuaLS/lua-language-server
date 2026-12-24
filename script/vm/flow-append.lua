---@alias VM.ArrayStep { node: integer, slot?: integer }
---@alias VM.ArrayPlan { steps: VM.ArrayStep[], masks: table<integer, integer>, checks?: VM.FieldWrite[] }
---@class VM.Graph
---@field arrayPlans? table<integer, VM.ArrayPlan>
---@field tableArguments? table<integer, VM.ReachedTableArguments>

---@alias VM.TableArgument { callee: integer, position: integer }
---@alias VM.TableArgumentBuild { steps: VM.TableArgument[], bits: table<VM.FlowEvent, integer>, bindings: table<integer, integer> }
---@alias VM.ReachedTableArguments { steps: VM.TableArgument[], mask: integer, previous?: VM.ReachedTableArguments }

local M = {}

--- 判断下标是否由同一列表的长度加一得到。
---@param ast LuaParser.Ast
---@param receiver integer
---@return boolean
function M.isAppendIndex(ast, receiver)
    local key = ast.next[receiver]
    if ast.kind[receiver] ~= 'read' or ast.kind[key] ~= 'binary' or ast.data[key] ~= '+' then return false end
    local left = ast.first[key]
    local right = ast.next[left]
    return ast.kind[left] == 'unary' and ast.data[left] == '#'
       and ast.kind[ast.first[left]] == 'read' and ast.data[ast.first[left]] == ast.data[receiver]
       and ast.kind[right] == 'integer' and ast.data[right] == 1
end

local function deletesElement(ast, key, value)
    if type(value) ~= 'number' or key ~= nil and type(key) ~= 'number' then return false end
    while ast.kind[value] == 'paren' do value = ast.first[value] end
    return ast.kind[value] == 'nil'
end

local function stableLocal(graph, binding)
    return not graph.reassignedLocals[binding]
       and not graph.declaredTypes[binding] and not graph.classTypes[binding]
       and not graph.capturedWrites[binding] and not graph.castTargets[binding]
end

--- 取回调捕获的未注解局部空表绑定。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param receiver integer
---@return integer?
function M.capturedEmptyTable(ast, graph, receiver)
    local binding = graph.definitions[receiver]
    if not binding or graph.localOwners[binding] == graph.readOwners[receiver] then return nil end
    local init = graph.declaredInitializers[binding]
    if ast.kind[init] == 'table' and not ast.first[init] and stableLocal(graph, binding) then
        return binding
    end
    return nil
end

local function argumentBinding(ast, graph, owner, node)
    for depth = 1, 12 do
        while ast.kind[node] == 'paren' do node = ast.first[node] end
        if ast.kind[node] ~= 'read' then return nil end
        local binding = graph.definitions[node]
        if not binding then return nil end
        local init = graph.declaredInitializers[binding]
        local kind = ast.kind[init]
        if kind ~= 'table' and kind ~= 'read' and kind ~= 'paren' then return nil end
        if graph.localOwners[binding] ~= owner or not stableLocal(graph, binding) then return nil end
        if kind == 'table' then
            local first = ast.first[init]
            if depth == 1 and not first or ast.kind[first] == 'table-item' then return binding end
            return nil
        end
        node = init
    end
end

local function argumentRead(ast, graph, node)
    local kind = ast.kind[node]
    if kind == 'read' then
        local init = graph.declaredInitializers[graph.definitions[node]]
        if ast.first[init] then return node end
    elseif kind == 'field' or kind == 'safe-field' or kind == 'method' or kind == 'safe-method' then
        local receiver = ast.first[node]
        local init = graph.declaredInitializers[graph.definitions[receiver]]
        if not ast.first[init] then return receiver end
    end
end

---@param graph VM.Graph
---@param entry VM.FlowPoint
---@param bindings table<integer, integer>
---@param bits table<VM.FlowEvent, integer>
---@param fields? LuaParser.Ast
---@return table<integer, integer>
local function propagate(graph, entry, bindings, bits, fields)
    local queue = { entry }
    local incoming = { [entry] = 0 }
    local masks = {}
    local index = 1
    while queue[index] do
        local point = queue[index]
        index = index + 1
        local mask = incoming[point]
        for _, event in ipairs(point.events or {}) do
            if bits[event] then
                mask = mask | bits[event]
            elseif event.kind == 'write' then
                mask = mask & ~(bindings[event.declaration] or 0)
            elseif mask ~= 0 and event.kind == 'read' then
                local node = event.node
                if fields then
                    node = argumentRead(fields, graph, node)
                end
                local visible = mask & (bindings[graph.definitions[node]] or 0)
                if visible ~= 0 then masks[node] = visible end
            end
        end
        for _, edge in ipairs(point.edges) do
            local nextPoint = edge.target
            local old = incoming[nextPoint]
            if nextPoint.facts and (not old or old | mask ~= old) then
                incoming[nextPoint] = (old or 0) | mask
                queue[#queue+1] = nextPoint
            end
        end
    end
    return masks
end

--- 收集同一作用域内直接传给函数的未注解空表和列表。
---@param build VM.FlowBuild
---@param owner integer
---@param point VM.FlowPoint
function M.recordArguments(build, owner, point)
    local ast, graph = build.ast, build.graph
    local events = assert(point.events)
    for i = assert(point.firstCall), #events do
        local event = events[i]
        if event.kind ~= 'call' or not event.node then goto continue end
        local callee = ast.first[event.node]
        local method = ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method'
        local arg, slot = ast.next[callee], method and 2 or 1
        while arg do
            local binding = argumentBinding(ast, graph, owner, arg)
            if binding then
                local batches = build.tableArguments or {}
                local batch = batches[#batches]
                if not batch or #batch.steps == 64 then
                    batch = { steps = {}, bits = {}, bindings = {} }
                    batches[#batches+1] = batch
                    build.tableArguments = batches
                end
                local bit = 1 << #batch.steps
                batch.steps[#batch.steps+1] = { callee = callee, position = slot }
                batch.bits[event] = (batch.bits[event] or 0) | bit
                batch.bindings[binding] = (batch.bindings[binding] or 0) | bit
            end
            arg, slot = ast.next[arg], slot + 1
        end
        ::continue::
    end
end

--- 记录各读点之前可达的传参位置，调用签名留到缺失字段查询时核实。
---@param build VM.FlowBuild
---@param entry VM.FlowPoint
function M.collectArguments(build, entry)
    local graph = build.graph
    for _, batch in ipairs(build.tableArguments or {}) do
        local masks = propagate(graph, entry, batch.bindings, batch.bits, build.ast)
        for receiver, mask in pairs(masks) do
            local reads = graph.tableArguments or {}
            reads[receiver] = { steps = batch.steps, mask = mask, previous = reads[receiver] }
            graph.tableArguments = reads
        end
    end
end

--- 只为未注解的空表记录追加点，按可达路径合并读点之前的写入。
---@param build VM.FlowBuild
---@param owner integer
---@param entry VM.FlowPoint
---@param reached VM.FlowPoint[]
function M.collect(build, owner, entry, reached)
    local ast, graph = build.ast, build.graph
    local plans = {}
    local function record(binding, event, node, slot)
        if plans[binding] == false then return end
        local init = graph.declaredInitializers[binding]
        if not node or ast.kind[init] ~= 'table' or ast.first[init]
        or graph.localOwners[binding] ~= owner or not stableLocal(graph, binding) then
            plans[binding] = false
            return
        end
        local plan = plans[binding] or { steps = {}, bits = {} }
        local count = #plan.steps
        if count >= 32 then
            plans[binding] = false
            return
        end
        plan.steps[count+1] = { node = node, slot = slot }
        plan.bits[event] = 1 << count
        plans[binding] = plan
    end
    for _, point in ipairs(reached) do
        for _, event in ipairs(point.events or {}) do
            if event.kind == 'field-write' and event.write and not event.write.effect then
                local write = event.write
                local receiver = ast.first[write.target]
                local binding = ast.kind[receiver] == 'read' and graph.definitions[receiver]
                if binding and not deletesElement(ast, event.key, write.initializer) then
                    local value = write.initializer
                    local append = type(value) == 'number' and (write.returnIndex or 1) == 1
                               and M.isAppendIndex(ast, receiver)
                    record(binding, event, append and value or nil)
                end
            elseif event.kind == 'call' and graph.arrayCalls?[event.node] then
                for slot, binding in pairs(graph.arrayCalls[event.node]) do
                    record(binding, event, event.node, slot)
                end
            end
        end
    end
    for binding, plan in pairs(plans) do
        if plan then
            graph.arrayPlans = graph.arrayPlans or {}
            graph.arrayPlans[binding] = { steps = plan.steps, masks = propagate(graph, entry, { [binding] = -1 }, plan.bits) }
        end
    end
end

--- 排除通过局部别名或其他函数改写的表。
---@param ast LuaParser.Ast
---@param graph VM.Graph
function M.checkWrites(ast, graph)
    local plans = graph.arrayPlans
    if not plans then return end
    for _, write in ipairs(graph.fieldWrites) do
        local receiver = ast.first[write.target]
        if ast.kind[receiver] ~= 'read' then goto continue end
        local binding = graph.definitions[receiver]
        if plans[binding] and graph.localOwners[binding] ~= write.scope then
            plans[binding] = nil
        end
        for _ = 1, 12 do
            local init = graph.declaredInitializers[binding]
            if ast.kind[init] ~= 'read' then break end
            binding = graph.definitions[init]
            if not binding then break end
            plans[binding] = nil
        end
        ::continue::
    end
    for _, calls in pairs(graph.callWrites or {}) do
        for _, write in ipairs(calls) do
            local plan = plans[graph.definitions[write.receiver]]
            if plan then
                local checks = plan.checks or {}
                checks[#checks+1] = write
                plan.checks = checks
            end
        end
    end
    if not next(plans) then graph.arrayPlans = nil end
end

return M
