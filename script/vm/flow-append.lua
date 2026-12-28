---@alias VM.ArrayStep { node: integer, slot?: integer }
---@alias VM.ArrayPlan { steps: VM.ArrayStep[], masks: table<integer, integer>, ownerMasks?: table<integer, integer>, checks?: VM.FieldWrite[] }
---@class VM.Graph
---@field arrayPlans? table<integer, VM.ArrayPlan>
---@field capturedArrayWriters? table<integer, true>
---@field tableArguments? table<integer, VM.ReachedTableArguments>

---@alias VM.TableArgument { callee: integer, position: integer, depth?: integer }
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

local function argumentBinding(ast, graph, owner, node, tableReads)
    local nested, read
    for _ = 1, 12 do
        while ast.kind[node] == 'paren' or ast.kind[node] == 'field' or ast.kind[node] == 'safe-field' do
            if ast.kind[node] ~= 'paren' then
                if ast.kind[ast.next[ast.first[node]]] == 'field-name' then return nil end
                nested = (nested or 0) + 1
            end
            node = ast.first[node]
        end
        if ast.kind[node] ~= 'read' then return nil end
        local binding = graph.definitions[node]
        if not binding then return nil end
        local init = graph.declaredInitializers[binding]
        local kind = ast.kind[init]
        if graph.localOwners[binding] ~= owner or not stableLocal(graph, binding) then return nil end
        if tableReads and not nested then
            read = read or node
            local source = init
            while ast.kind[source] == 'paren' do source = ast.first[source] end
            if ast.kind[source] == 'table' or ast.kind[source] == 'call' or graph.declaredReturnSlots[binding]
            or ast.kind[source] == 'field' and ls.vm.getFixedFieldKey(ast, ast.first[source]) ~= nil then
                tableReads[read] = true
            end
        end
        if kind == 'table' then
            return binding, nested
        end
        node = init
    end
end

local function argumentRead(ast, graph, node)
    local kind = ast.kind[node]
    if kind == 'read' then
        local init = graph.declaredInitializers[graph.definitions[node]]
        if ast.kind[init] == 'read' or ast.kind[init] == 'paren' then
            local binding, depth = argumentBinding(ast, graph, graph.readOwners[node], node)
            if binding and not depth then return node, binding end
        end
        if ast.first[init] then return node end
    elseif kind == 'field' or kind == 'safe-field' or kind == 'method' or kind == 'safe-method' then
        local receiver = ast.first[node]
        return receiver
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
                local binding
                if fields then
                    node, binding = argumentRead(fields, graph, node)
                end
                local visible = mask & (bindings[binding or graph.definitions[node]] or 0)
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

--- 登记有明确类型约束的赋值右侧，按该次读取合并各分支的字段写入。
---@param build VM.FlowBuild
---@param owner integer
---@param node integer
---@param tableReads table<integer, true>
function M.recordAssignment(build, owner, node, tableReads)
    local ast, graph = build.ast, build.graph
    local kind = ast.kind[node]
    if kind ~= 'local' and kind ~= 'global' and kind ~= 'assign' then return end
    local target = ast.first[node]
    if kind == 'assign' then
        local value = target
        for _ = 1, ast.data[node] do value = ast.next[value] end
        for _ = 1, ast.data[node] do
            if not value then return end
            local binding = graph.definitions[target]
            if graph.declaredTypes[target] or graph.declaredTypes[binding] then
                argumentBinding(ast, graph, owner, value, tableReads)
            end
            target, value = ast.next[target], ast.next[value]
        end
        return
    end
    if ast.kind[target] == 'prefix-attribute' then target = ast.next[target] end
    while ast.kind[target] == 'name' do
        local value = graph.declaredInitializers[target]
        if value and graph.declaredTypes[target] then
            argumentBinding(ast, graph, owner, value, tableReads)
        end
        target = ast.next[target]
    end
end

--- 登记局部表实参的字段读点，并收集空表和列表可能受到的调用写入。
---@param build VM.FlowBuild
---@param owner integer
---@param point VM.FlowPoint
---@param tableReads? table<integer, true>
function M.recordArguments(build, owner, point, tableReads)
    local ast, graph = build.ast, build.graph
    local events = assert(point.events)
    for i = assert(point.firstCall), #events do
        local event = events[i]
        if event.kind ~= 'call' or not event.node then goto continue end
        local callee = ast.first[event.node]
        local method = ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method'
        local arg, slot = ast.next[callee], method and 2 or 1
        while arg do
            local binding, depth = argumentBinding(ast, graph, owner, arg, tableReads)
            if binding then
                local batches = build.tableArguments or {}
                local batch = batches[#batches]
                if not batch or #batch.steps == 64 then
                    batch = { steps = {}, bits = {}, bindings = {} }
                    batches[#batches+1] = batch
                    build.tableArguments = batches
                end
                local bit = 1 << #batch.steps
                batch.steps[#batch.steps+1] = { callee = callee, position = slot, depth = depth }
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

local function arrayInitializer(ast, node)
    if ast.kind[node] ~= 'table' then return false end
    local field = ast.first[node]
    while field do
        if ast.kind[field] == 'table-index' then
            local key = ast.first[field]
            if ast.kind[key] ~= 'integer' or ast.data[key] < 1 then return false end
        elseif ast.kind[field] ~= 'table-item' then
            return false
        end
        field = ast.next[field]
    end
    return true
end

--- 为未注解的局部列表记录追加点，按可达路径合并读点之前的写入。
---@param build VM.FlowBuild
---@param owner integer
---@param entry VM.FlowPoint
---@param reached VM.FlowPoint[]
function M.collect(build, owner, entry, reached)
    local ast, graph = build.ast, build.graph
    local plans = {}
    local function record(binding, event, node, slot)
        if plans[binding] == false then return end
        if not node or graph.declaredTypes[binding] or graph.classTypes[binding] or graph.castTargets[binding] then
            plans[binding] = false
            return
        end
        local plan = plans[binding]
        if not plan then
            if not arrayInitializer(ast, graph.declaredInitializers[binding]) then
                plans[binding] = false
                return
            end
            local existing = graph.arrayPlans?[binding]
            plan = { steps = existing?.steps or {}, bits = {}, offset = existing and #existing.steps or 0 }
            plans[binding] = plan
        end
        local count = #plan.steps
        if count > 32 then return end
        plan.steps[count+1] = { node = node, slot = slot }
        plan.bits[event] = 1 << count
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
            local arrays = graph.arrayPlans or {}
            graph.arrayPlans = arrays
            local masks = propagate(graph, entry, { [binding] = -1 }, plan.bits)
            local combined = arrays[binding]
            if combined then
                for node, mask in pairs(masks) do combined.masks[node] = mask end
            else
                combined = { steps = plan.steps, masks = masks }
                arrays[binding] = combined
            end
            if owner ~= graph.localOwners[binding] then
                graph.capturedArrayWriters = graph.capturedArrayWriters or {}
                graph.capturedArrayWriters[owner] = true
                combined.ownerMasks = combined.ownerMasks or {}
                combined.ownerMasks[owner] = (1 << #plan.steps) - (1 << plan.offset)
            end
        end
    end
end

local function emptyReset(ast, graph, target)
    local node = graph.declaredInitializers[target]
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    return ast.kind[node] == 'table' and not ast.first[node]
       and not graph.declaredTypes[target] and not graph.classTypes[target]
end

--- 排除非空重绑、别名写入和混合写入。
---@param ast LuaParser.Ast
---@param graph VM.Graph
function M.checkWrites(ast, graph)
    local plans = graph.arrayPlans
    if not plans then return end
    for binding, plan in pairs(plans) do
        if #plan.steps > 32 then plans[binding] = nil end
    end
    for target in pairs(graph.localWriteTargets) do
        local binding = graph.definitions[target]
        if plans[binding] and not emptyReset(ast, graph, target) then
            plans[binding] = nil
        end
    end
    for _, write in ipairs(graph.fieldWrites) do
        local receiver = ast.first[write.target]
        if not receiver or ast.kind[receiver] ~= 'read' then goto continue end
        local binding = graph.definitions[receiver]
        if plans[binding] and not M.isAppendIndex(ast, receiver)
        and not deletesElement(ast, ls.vm.getFixedFieldKey(ast, receiver), write.initializer) then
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
