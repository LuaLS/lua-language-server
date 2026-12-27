local returnedTable = require 'vm.returned-table'

---@alias VM.BranchGraph { entry: integer, parents: table<integer, integer[]>, positions: table<integer, integer>, orders: table<integer, integer> }
---@alias VM.BranchIndex { ids: table<VM.FlowPoint, integer>, graph: VM.BranchGraph }
---@alias VM.BranchProof { start: integer, graph: VM.BranchGraph }
---@alias VM.BranchCoverage 'last'|'overwritten'|{ keys?: table<VM.FlowKey, true>, proof?: VM.BranchProof }
---@alias VM.BranchWrites { key: VM.FlowKey, last: table<VM.FlowPoint, VM.FieldWrite>, members: VM.FieldWrite[], conditional: integer }

---@generic P
---@param endings table<P, VM.FieldWrite>
---@param start P
---@param entry P
---@param predecessors table<P, P[]>
---@param collected? table<VM.FieldWrite, boolean>
---@return table<VM.FieldWrite, boolean>?
---@return table<P, true>?
local function lastWrites(endings, start, entry, predecessors, collected)
    local selected = {}
    local visited, pending = { [start] = true }, { start }
    while #pending > 0 do
        local point = table.remove(pending)
        local write = endings[point]
        if write then
            if collected and not collected[write] then return nil end
            selected[write] = true
        elseif point == entry then
            return nil
        else
            for _, previous in ipairs(predecessors[point] or {}) do
                if not visited[previous] then
                    visited[previous] = true
                    pending[#pending+1] = previous
                end
            end
        end
    end
    if next(selected) then return selected, visited end
end

---@param build { ast: LuaParser.Ast, graph: VM.Graph }
---@param marks table<VM.FieldWrite, VM.BranchCoverage>
---@param dynamic VM.FieldWrite[]
---@param group VM.BranchWrites
---@param originId integer
---@param visited table<VM.FlowPoint, true>
---@param points table<VM.FieldWrite, VM.FlowPoint>
---@param orders table<VM.FieldWrite, integer>
local function markDynamic(build, marks, dynamic, group, originId, visited, points, orders)
    for _, write in ipairs(dynamic) do
        local point = points[write]
        if not point or write.effect or write.castActions or write.loop then goto continue end
        local last = group.last[point]
        if visited[point] and (not last or orders[write] > orders[last]) then goto continue end
        local receiver = build.ast.first[write.target]
        if not receiver then goto continue end
        local _, source = returnedTable.origin(build.ast, build.graph, write.scope, receiver)
        if source == originId then
            local mark = marks[write]
            local keys = type(mark) == 'table' and mark.keys or nil
            if not keys then
                keys = {}
                marks[write] = { keys = keys }
            end
            keys[group.key] = true
        end
        ::continue::
    end
end

---@param index VM.FlowWriteIndex
---@param entry VM.FlowPoint
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@return VM.BranchIndex
local function branchIndex(index, entry, predecessors)
    if index.branches then return index.branches end
    local ids = {}
    for id, point in ipairs(index.reached) do ids[point] = id end
    local parents, positions, orders = {}, {}, {}
    for id, point in ipairs(index.reached) do
        local incoming = predecessors[point]
        if incoming then
            local list = {}
            for i, previous in ipairs(incoming) do list[i] = ids[previous] or ids[entry] end
            parents[id] = list
        end
        for order, event in ipairs(point.events or {}) do
            local write = event.write
            if event.kind == 'field-write' and write and not write.effect and not write.castActions and not write.loop then
                positions[write.target] = id
                orders[write.target] = order
            end
        end
    end
    local graph = { entry = ids[entry], parents = parents, positions = positions, orders = orders }
    local result = { ids = ids, graph = graph }
    index.branches = result
    return result
end

--- 只用已核实为同一张表、同一个固定键的写入，判断各路径最后的值和被覆盖的写入。
---@param proof VM.BranchProof
---@param matching VM.ReachableFieldWrite[]
---@param key? VM.Value
---@return table<VM.FieldWrite, boolean>?
function ls.vm.confirmBranchWrites(proof, matching, key)
    local graph = proof.graph
    local endings = {}
    local count = 0
    for _, item in ipairs(matching) do
        if item.proof ~= proof or not rawequal(item.key, key) then goto continue end
        local write = item.write
        local point = graph.positions[write.target]
        if not point then return nil end
        local last = endings[point]
        if not last or graph.orders[last.target] < graph.orders[write.target] then
            endings[point] = write
        end
        count = count + 1
        ::continue::
    end
    if count < 2 then return nil end
    local selected, visited = lastWrites(endings, proof.start, graph.entry, graph.parents)
    if not selected or not visited then return nil end
    for _, item in ipairs(matching) do
        local write = item.write
        local point = graph.positions[write.target]
        if not point or selected[write] then goto continue end
        local last = endings[point]
        if not visited[point] or last and graph.orders[write.target] < graph.orders[last.target] then
            selected[write] = false
        end
        ::continue::
    end
    return selected
end

--- 按固定键和局部表的稳定来源，核实分支是否共同覆盖初值。
---@param build { ast: LuaParser.Ast, graph: VM.Graph }
---@param start VM.FlowPoint
---@param entry VM.FlowPoint
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param collected table<VM.FieldWrite, boolean>
---@param points table<VM.FieldWrite, VM.FlowPoint>
---@param orders table<VM.FieldWrite, integer>
---@param index VM.FlowWriteIndex
---@return table<VM.FieldWrite, VM.BranchCoverage>?
local function branchWrites(build, start, entry, predecessors, collected, points, orders, index)
    local candidates
    for write, conditional in pairs(collected) do
        local group = index.group[write]
        if conditional and not write.loop and group and group[2] then
            candidates = candidates or {}
            candidates[group] = (candidates[group] or 0) + 1
        end
    end
    if not candidates then return nil end
    local ast, graph = build.ast, build.graph
    local marks, deferred
    for writes, count in pairs(candidates) do
        if count < 2 then goto continue end
        ---@type table<integer, VM.BranchWrites>
        local groups = {}
        local nested
        for _, write in ipairs(writes) do
            local point = points[write]
            if not point or write.effect or write.castActions or write.loop then goto skip end
            local receiver = ast.first[write.target]
            local key = ls.vm.getFixedFieldKey(ast, receiver)
            if not receiver or key == nil then goto skip end
            local _, originId, parent = returnedTable.origin(ast, graph, write.scope, receiver)
            if not originId then
                if collected[write] and parent and not ls.vm.hasCapturedTableWrites(ast, graph, parent) then
                    nested = nested or {}
                    nested[#nested+1] = write
                end
                goto skip
            end
            local group = groups[originId] or { key = key, last = {}, members = {}, conditional = 0 }
            groups[originId] = group
            group.members[#group.members+1] = write
            if collected[write] then group.conditional = group.conditional + 1 end
            local previous = group.last[point]
            if not previous or orders[previous] < orders[write] then group.last[point] = write end
            ::skip::
        end
        if nested then
            if not deferred then
                local info = branchIndex(index, entry, predecessors)
                deferred = { proof = { graph = info.graph, start = info.ids[start] } }
            end
            marks = marks or {}
            for _, write in ipairs(nested) do marks[write] = deferred end
            for _, group in pairs(groups) do
                for _, write in ipairs(group.members) do
                    if collected[write] then marks[write] = deferred end
                end
            end
            goto continue
        end
        for originId, group in pairs(groups) do
            if group.conditional >= 2 then
                local last, visited = lastWrites(group.last, start, entry, predecessors, collected)
                if last and visited then
                    marks = marks or {}
                    if #index.dynamic > 0 then
                        markDynamic(build, marks, index.dynamic, group, originId, visited, points, orders)
                    end
                    for _, write in ipairs(group.members) do
                        marks[write] = last[write] and 'last' or 'overwritten'
                    end
                end
            end
        end
        ::continue::
    end
    return marks
end

return branchWrites
