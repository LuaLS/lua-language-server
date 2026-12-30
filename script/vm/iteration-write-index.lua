local LIMIT = 128

---@alias VM.IterationWriteIndex table<integer, table<integer, integer[]>>

---@type table<table, VM.IterationWriteIndex>
local indexes = ls.util.weakKTable()

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param write VM.FieldWrite
---@return integer
local function literalReceiver(ast, graph, write)
    if write.receiverSite or write.effect or write.castActions or ast.kind[write.target] ~= 'field' then return 0 end
    local receiver = write.receiver or ast.first[write.target]
    if not receiver or ast.kind[receiver] ~= 'read' or graph.implicitMethodReads[receiver] then return 0 end
    local binding = graph.definitions[receiver]
    if not binding or graph.reassignedLocals[binding] or graph.capturedWrites[binding]
    or graph.castTargets[binding] or graph.declaredTypes[binding] then return 0 end
    local node = graph.declaredInitializers[binding]
    if type(node) == 'number' and ast.kind[node] == 'table' then return node end
    return 0
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param history VM.FieldWrite[]|VM.FlowReadWrite[]
---@return VM.IterationWriteIndex
local function build(ast, graph, history)
    local index = {}
    for i, entry in ipairs(history) do
        local write = entry.write or entry
        local scope = entry.write and 0 or write.scope
        local owner = literalReceiver(ast, graph, write)
        local groups = index[scope] or {}
        index[scope] = groups
        local positions = groups[owner] or {}
        groups[owner] = positions
        positions[#positions+1] = i
    end
    indexes[history] = index
    return index
end

--- 从大型文件中过滤其他作用域或独立局部表的写入，保持读点前缀和原始次序。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@param scope integer
---@param source VM.TableSource
---@param uri Uri
---@return VM.FieldWrite[]? writes
---@return VM.FlowReadWrite[]? reachable
---@return VM.FieldWrite[]? calls
local function selectIteration(ast, graph, node, scope, source, uri)
    local reachable = graph.fieldReadWrites[node]
    local calls = graph.rootFieldCallWrites
    if #graph.fieldWrites + (calls and #calls or 0) <= LIMIT and (not reachable or #reachable <= LIMIT) then
        return graph.fieldWrites, reachable, calls
    end
    local owner = source.uri == uri and source.node or nil
    local remaining = LIMIT
    ---@generic T
    ---@param writes T[]
    ---@param flow? boolean
    ---@return T[]?
    local function selectVisible(writes, flow)
        if not writes[1] then return writes end
        local history = rawget(writes, 'history') or writes
        local index = indexes[history] or build(ast, graph, history)
        local positions = {}
        local current = flow and 0 or scope
        while current do
            local groups = index[current]
            if groups and (flow or not reachable or current ~= scope) then
                for i = 0, owner and 1 or 0 do
                    local entries = groups[i == 0 and 0 or owner]
                    if not entries then goto continue end
                    for _, position in ipairs(entries) do
                        if position > #writes then break end
                        if remaining == 0 then return nil end
                        remaining = remaining - 1
                        positions[#positions+1] = position
                    end
                    ::continue::
                end
            end
            current = graph.fieldScopeParents[current]
        end
        table.sort(positions)
        local selected = {}
        for i, position in ipairs(positions) do selected[i] = history[position] end
        return selected
    end
    if reachable then
        reachable = selectVisible(reachable, true)
        if not reachable then return nil end
        if not graph.fieldScopeParents[scope] then return {}, reachable end
    end
    if calls then
        calls = selectVisible(calls)
        if not calls then return nil end
    end
    return selectVisible(graph.fieldWrites), reachable, calls
end

return selectIteration
