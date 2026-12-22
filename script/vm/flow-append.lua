---@alias VM.ArrayStep { node: integer, slot?: integer }
---@alias VM.ArrayPlan { steps: VM.ArrayStep[], masks: table<integer, integer>, checks?: VM.FieldWrite[] }
---@class VM.Graph
---@field arrayPlans? table<integer, VM.ArrayPlan>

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

local function eligible(ast, graph, owner, binding)
    local init = graph.declaredInitializers[binding]
    return ast.kind[init] == 'table' and not ast.first[init]
       and graph.localOwners[binding] == owner and not graph.reassignedLocals[binding]
       and not graph.declaredTypes[binding] and not graph.classTypes[binding]
       and not graph.capturedWrites[binding] and not graph.castTargets[binding]
end

---@param graph VM.Graph
---@param entry VM.FlowPoint
---@param binding integer
---@param steps VM.ArrayStep[]
---@param bits table<VM.FlowEvent, integer>
local function propagate(graph, entry, binding, steps, bits)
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
            elseif event.kind == 'write' and event.declaration == binding then
                mask = 0
            elseif mask ~= 0 and event.kind == 'read' and graph.definitions[event.node] == binding then
                masks[event.node] = mask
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
    local plans = graph.arrayPlans or {}
    plans[binding] = { steps = steps, masks = masks }
    graph.arrayPlans = plans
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
        if not node or not eligible(ast, graph, owner, binding) then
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
                if binding then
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
        if plan then propagate(graph, entry, binding, plan.steps, plan.bits) end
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
