local commonPrefixes = require 'luals.native'.commonPrefixes

---@class VM.FieldWritePrefix
---@field history VM.FlowReadWrite[]
---@field limit integer
local Prefix = {}

---@return integer
function Prefix:__len()
    return self.limit
end

---@param index any
---@return VM.FlowReadWrite?
function Prefix:__index(index)
    if type(index) == 'number' and index <= self.limit then
        return self.history[index]
    end
    return nil
end

local M = {}

--- 恢复跨线程移交的共享写入前缀。
---@param prefix VM.FieldWritePrefix
function M.attach(prefix)
    setmetatable(prefix, Prefix)
end

--- 按实际携带的流信息分配读点候选，常见写入只需保存来源和距离。
---@param write VM.FieldWrite
---@param rank? integer
---@param conditional? boolean
---@param coveredBy? table<VM.FieldWrite, true>
---@param coverage? table<VM.FieldWrite, true>
---@param rebindings? table<integer, true>
---@return VM.FlowReadWrite
function M.candidate(write, rank, conditional, coveredBy, coverage, rebindings)
    if not conditional and not coveredBy and not coverage and not rebindings then
        return { write = write, rank = rank }
    end
    local candidate = { write = write, rank = rank, conditional = conditional or nil, coveredBy = coveredBy }
    if coverage then candidate.coverage = coverage end
    if rebindings then candidate.rebindings = rebindings end
    return candidate
end

--- 截取读点可见的有序写入，后续追加不改变该读点。
---@param history VM.FlowReadWrite[]
---@param limit integer
---@return VM.FlowReadWrite[]
local function view(history, limit)
    if limit == 0 then return {} end
    local view = setmetatable({ history = history, limit = limit }, Prefix)
    ---@cast view VM.FlowReadWrite[]
    return view
end

---@param build { ast: LuaParser.Ast, graph: VM.Graph }
---@param write VM.FieldWrite
---@param finish? integer
---@return boolean
local function canAppend(build, write, finish)
    if write.loop or write.castActions or not write.finish or finish and finish >= write.finish then
        return false
    end
    local receiver = write.receiver or build.ast.first[write.target]
    local sources = build.graph.valueReads?[receiver]
    return not sources or #sources <= 1
end

--- 为所有来路具有相同写入顺序的读点提供共享视图。
---@param build { ast: LuaParser.Ast, graph: VM.Graph }
---@param entry VM.FlowPoint
---@param reached VM.FlowPoint[]
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param pointWrites table<VM.FlowPoint, VM.FieldWrite[]>
---@param all VM.FieldWrite[]
---@return (fun(index: integer, written: integer): VM.FlowReadWrite[]?)?
function M.branches(build, entry, reached, predecessors, pointWrites, all)
    if not commonPrefixes or reached[1] ~= entry or #all < 16 then return nil end
    local history = {}
    local finish
    for i, write in ipairs(all) do
        if not canAppend(build, write, finish) then break end
        history[i] = { write = write }
        finish = write.finish
    end
    if #history < 16 then return nil end
    local limits = commonPrefixes(reached, predecessors, pointWrites)
    if not limits then return nil end
    return function (index, written)
        local before = limits[index]
        if not before then return nil end
        local limit = before + written
        if limit > #history then return nil end
        return view(history, limit)
    end
end

--- 对必经的顺序写入及其后的只读分支共享写入序列。
---@param build { ast: LuaParser.Ast, graph: VM.Graph }
---@param entry VM.FlowPoint
---@param reached VM.FlowPoint[]
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param returnedTables table<integer, true>
---@param exits? VM.FlowPoint[]
---@return boolean handled
---@return table<VM.FieldWrite, true>? exitWrites
function M.collect(build, entry, reached, predecessors, returnedTables, exits)
    local graph, ast = build.graph, build.ast
    if reached[1] ~= entry or exits and #exits > 1 then
        return false
    end
    local exit = exits and exits[1]
    local finish, lastWriter
    local readOnlyTail = false
    local onlyEffects = graph.callWrites ~= nil
    for index, point in ipairs(reached) do
        local parents = predecessors[point]
        if index == 1 and parents and next(parents) then return false end
        if index > 1 and not parents?[1] then return false end
        if index > 1 and not readOnlyTail and (parents[1] ~= reached[index - 1] or parents[2]) then
            if not lastWriter or onlyEffects then return false end
            for i = 1, lastWriter - 1 do
                local previous = reached[i]
                local edges = previous.edges
                if not edges or #edges ~= 1
                or edges[1].target ~= reached[i + 1]
                or previous == exit then
                    return false
                end
            end
            readOnlyTail = true
        end
        for _, event in ipairs(point.events or {}) do
            local write = event.write
            if event.kind == 'field-write' and write then
                if readOnlyTail or not canAppend(build, write, finish) then return false end
                if not write.effect then onlyEffects = false end
                lastWriter = index
                finish = write.finish
            end
        end
    end
    if not finish then return true end
    if not readOnlyTail and not onlyEffects and exit and exit ~= reached[#reached] then
        return false
    end
    local writes = {}
    local visible
    local common = exits and #exits == 1 and {} or nil
    for _, point in ipairs(reached) do
        graph.flowCheckpoint?()
        for _, event in ipairs(point.events or {}) do
            if event.kind == 'field-write' and event.write then
                writes[#writes+1] = { write = event.write }
                visible = event.write.finish == finish and writes or nil
                if common and (onlyEffects or point ~= exits[1]) then
                    common[event.write] = true
                end
            elseif event.kind == 'read' and (not onlyEffects or #writes > 0) then
                local node = assert(event.node)
                local kind = ast.kind[node]
                if kind == 'field' or kind == 'safe-field'
                or kind == 'read' and (returnedTables[node] or not onlyEffects and not graph.definitions[node]) then
                    visible = visible or view(writes, #writes)
                    graph.fieldReadWrites[node] = visible
                    local receiver = ast.first[node]
                    if graph.callWrites and receiver and ast.kind[receiver] == 'read' then
                        graph.fieldReadWrites[receiver] = visible
                    end
                end
            end
        end
    end
    return true, common
end

--- 复用叶函数流图时只映射一次共享写入序列。
---@param writes VM.FlowReadWrite[]
---@param graph VM.Graph
---@param remapped table<VM.FlowReadWrite[], VM.FlowReadWrite[]>
---@return VM.FlowReadWrite[]?
function M.restore(writes, graph, remapped)
    if getmetatable(writes) ~= Prefix then return nil end
    ---@cast writes VM.FieldWritePrefix
    local history = remapped[writes.history]
    if not history then
        history = {}
        for i, entry in ipairs(writes.history) do
            history[i] = { write = graph.fieldWritesByNode[entry.write.target] }
        end
        remapped[writes.history] = history
    end
    return view(history, writes.limit)
end

return M
