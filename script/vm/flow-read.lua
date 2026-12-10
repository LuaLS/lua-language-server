---@alias VM.FlowReadWrite {
---    write: VM.FieldWrite,
---    conditional?: true,
---    rank?: integer,
---    coveredBy?: table<VM.FieldWrite, true>,
---    coverage?: table<VM.FieldWrite, true>,
---    rebindings?: table<integer, true>,
--- }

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
---@param limit? integer 只看该序号之前的事件
---@return integer? source 写入来源
---@return boolean uncertain 无法排除闭包写入
local function lastLocalEffect(point, declaration, captured, limit)
    local events = point.events
    if not events then
        return nil, false
    end
    local last = limit and math.min(limit - 1, #events) or #events
    for index = last, 1, -1 do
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

---@param left table<any, true>
---@param right? table<any, true>
---@return boolean
local function sameSet(left, right)
    if not right then
        return false
    end
    for item in pairs(left) do
        if not right[item] then
            return false
        end
    end
    for item in pairs(right) do
        if not left[item] then
            return false
        end
    end
    return true
end

--- 计算各流点到读点的后必经点，即沿该点到读点的所有路径都会执行的点。
---@param point VM.FlowPoint 读点
---@param visited table<VM.FlowPoint, true> 能到达读点的流点
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@return table<VM.FlowPoint, table<VM.FlowPoint, true>>
local function solvePostDominators(point, visited, predecessors)
    local successors = {}
    for current in pairs(visited) do
        for _, previous in ipairs(predecessors[current] or {}) do
            if visited[previous] then
                local list = successors[previous]
                if not list then
                    list = {}
                    successors[previous] = list
                end
                list[#list+1] = current
            end
        end
    end
    local pdom = { [point] = { [point] = true } }
    for current in pairs(visited) do
        if current ~= point then
            local all = {}
            for candidate in pairs(visited) do
                all[candidate] = true
            end
            pdom[current] = all
        end
    end
    local changed = true
    while changed do
        changed = false
        for current in pairs(visited) do
            if current ~= point then
                local result
                for _, following in ipairs(successors[current] or {}) do
                    local known = pdom[following]
                    if known then
                        if not result then
                            result = {}
                            for item in pairs(known) do
                                result[item] = true
                            end
                        else
                            for item in pairs(result) do
                                if not known[item] then
                                    result[item] = nil
                                end
                            end
                        end
                    end
                end
                result = result or {}
                result[current] = true
                if not sameSet(result, pdom[current]) then
                    pdom[current] = result
                    changed = true
                end
            end
        end
    end
    return pdom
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
                if not sameSet(result, definite[point]) then
                    definite[point] = result
                    changed = true
                end
            end
        end
    end
    return definite
end

--- 收集读点可达的字段写入；无法证明必然执行时标记为条件写入。
---@param point VM.FlowPoint
---@param order integer 读事件在流点中的序号
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param pointWrites table<VM.FlowPoint, VM.FieldWrite[]>
---@param definite table<VM.FlowPoint, table<VM.FieldWrite, true>?>
---@param entryPoint VM.FlowPoint
---@return VM.FlowReadWrite[]
local function collectFieldWrites(point, order, predecessors, pointWrites, definite, entryPoint)
    local collected = {}
    local ranks = {}
    local writePoints = {}
    local writeOrders = {}
    local events = point.events or {}
    for index = order - 1, 1, -1 do
        local event = events[index]
        if event.kind == 'field-write' and event.write then
            collected[event.write] = false
            ranks[event.write] = 0
            writePoints[event.write] = point
            writeOrders[event.write] = index
        end
    end
    local required = definite[point] or {}
    local visited = { [point] = true }
    local pending = { point }
    local distance = 0
    while #pending > 0 do
        distance = distance + 1
        local following = {}
        for _, current in ipairs(pending) do
            for _, previous in ipairs(predecessors[current] or {}) do
                if not visited[previous] then
                    visited[previous] = true
                    for offset, write in ipairs(pointWrites[previous] or {}) do
                        if collected[write] == nil then
                            collected[write] = not required[write] or write.loop ~= nil
                            ranks[write] = distance
                            writePoints[write] = previous
                            writeOrders[write] = offset
                        end
                    end
                    following[#following+1] = previous
                end
            end
        end
        pending = following
    end
    local pdom = solvePostDominators(point, visited, predecessors)
    local coverage
    local blocked = {}
    for write in pairs(collected) do
        if write.castActions then
            blocked[writePoints[write]] = true
        end
    end
    if next(blocked) then
        local seen, pending = {}, { point }
        local bypass = false
        while #pending > 0 and not bypass do
            local current = table.remove(pending)
            if not seen[current] and not blocked[current] then
                seen[current] = true
                if current == entryPoint then
                    bypass = true
                else
                    for _, previous in ipairs(predecessors[current] or {}) do
                        pending[#pending+1] = previous
                    end
                end
            end
        end
        if not bypass then
            coverage = {}
            for write in pairs(collected) do
                if write.castActions then
                    coverage[write] = true
                end
            end
        end
    end
    local covers = {}
    for write, conditional in pairs(collected) do
        if not conditional then
            covers[#covers+1] = write
        end
    end
    local writes = {}
    for write, conditional in pairs(collected) do
        local coveredBy
        local writePoint = writePoints[write]
        local writeOrder = writeOrders[write]
        for _, cover in ipairs(covers) do
            if cover ~= write then
                local coverPoint = writePoints[cover]
                local covered
                if coverPoint == writePoint then
                    covered = writeOrders[cover] > writeOrder
                else
                    covered = pdom[writePoint][coverPoint] == true
                end
                if covered then
                    coveredBy = coveredBy or {}
                    coveredBy[cover] = true
                end
            end
        end
        writes[#writes+1] = {
            write = write,
            conditional = conditional or nil,
            rank = ranks[write],
            coveredBy = coveredBy,
            coverage = coverage,
        }
    end
    table.sort(writes, function (left, right)
        return left.write.finish < right.write.finish
    end)
    return writes
end

--- 按声明收集跨函数读取需要合并的局部赋值来源。
---@param graph VM.Graph
---@return table<integer, integer[]>
local function collectCrossFunctionWriteSources(graph)
    local sourcesByDeclaration = {}
    local includedByDeclaration = {}
    ---@param source integer
    local function addSource(source)
        local declaration = graph.definitions[source]
        if graph.implicitEnvironmentWrites[source] then
            declaration = 0
        end
        if not declaration then
            return
        end
        local sources = sourcesByDeclaration[declaration]
        if not sources then
            sources = { declaration }
            sourcesByDeclaration[declaration] = sources
            includedByDeclaration[declaration] = {
                [declaration] = true,
            }
        end
        local included = includedByDeclaration[declaration]
        if not included[source] then
            sources[#sources+1] = source
            included[source] = true
        end
    end
    for target in pairs(graph.implicitEnvironmentWrites) do
        addSource(target)
    end
    for target in pairs(graph.declaredInitializers) do
        addSource(target)
    end
    for target in pairs(graph.declaredReturnSlots) do
        addSource(target)
    end
    for _, sources in pairs(sourcesByDeclaration) do
        table.sort(sources)
    end
    return sourcesByDeclaration
end

---@param graph VM.Graph
---@param declaration integer
---@return integer[]
local function crossFunctionWriteSources(graph, declaration)
    local sourcesByDeclaration = graph.crossFunctionWriteSources
    if not sourcesByDeclaration then
        sourcesByDeclaration = collectCrossFunctionWriteSources(graph)
        graph.crossFunctionWriteSources = sourcesByDeclaration
    end
    return sourcesByDeclaration[declaration] or { declaration }
end

--- 记录局部读点的可达写入来源。
---@param graph VM.Graph
---@param entry VM.FlowPoint
---@param reached VM.FlowPoint[]
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
function ls.vm.readLocalWrites(graph, entry, reached, predecessors)
    for _, point in ipairs(reached) do
        for _, entryRead in ipairs(ls.vm.flowPointReads(point)) do
            local read = entryRead.node
            local declaration = graph.definitions[read] or graph.environmentBindings[read]
            local implicit = not declaration and graph.environments[read] ~= nil
            if implicit then
                declaration = 0
            end
            if not declaration then
                goto continue
            end
            local results = implicit and graph.implicitEnvironmentReads or graph.valueReads
            local localOwner = graph.localOwners[declaration]
            local readOwner = graph.readOwners[read]
            if localOwner and readOwner and localOwner ~= readOwner then
                results[read] = crossFunctionWriteSources(graph, declaration)
                goto continue
            end
            if not graph.reassignedLocals[declaration] then
                goto continue
            end
            local captured = graph.capturedWrites[declaration] == true
            local pointSource, pointUncertain = lastLocalEffect(point, declaration, captured, entryRead.order)
            if pointSource or pointUncertain then
                results[read] = pointSource and { pointSource } or false
                goto continue
            end
            local uncertain = captured and hasCallBefore(point, entryRead.order)
            local visited, sources, pending = {}, {}, { point }
            while #pending > 0 and not uncertain do
                local current = table.remove(pending)
                if not visited[current] then
                    visited[current] = true
                    if current == entry then
                        if implicit then
                            sources[0] = true
                        else
                            uncertain = true
                            break
                        end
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
            results[read] = not uncertain and ordered or false
            ::continue::
        end
    end
end

---@param point VM.FlowPoint
---@param order integer
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param declaration integer
---@param receiver integer
---@return table<integer, true>
local function collectFieldRebindings(point, order, predecessors, declaration, receiver)
    local sources = {}
    local visited = {}
    local pending = {}

    ---@param current VM.FlowPoint
    ---@param limit integer
    local function visit(current, limit)
        local events = current.events or {}
        for index = limit - 1, 1, -1 do
            local event = events[index]
            if event.kind == 'read' and event.node == receiver then
                return
            end
            if event.kind == 'write' and event.declaration == declaration then
                sources[assert(event.source)] = true
                return
            end
        end
        for _, previous in ipairs(predecessors[current] or {}) do
            if not visited[previous] then
                visited[previous] = true
                pending[#pending+1] = previous
            end
        end
    end

    visit(point, order)
    while #pending > 0 do
        local current = table.remove(pending)
        visit(current, #(current.events or {}) + 1)
    end
    return sources
end

--- 记录每个字段读点可达的写入，供字段求值与状态查询复用。
---@param build VM.FlowBuild
---@param entry VM.FlowPoint
---@param reached VM.FlowPoint[]
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
function ls.vm.readFieldWrites(build, entry, reached, predecessors)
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
                if kind == 'field' or kind == 'safe-field'
                or kind == 'read' and not graph.definitions[node] then
                    local writes = collectFieldWrites(
                        point, index, predecessors, pointWrites, definite, entry
                    )
                    graph.fieldReadWrites[node] = writes
                    local receiver = ast.first[node]
                    local declaration = ast.kind[receiver] == 'read' and graph.definitions[receiver]
                    local sources = receiver and graph.valueReads[receiver]
                    if declaration and sources and not graph.capturedWrites[declaration]
                    and not graph.castReads[receiver] and not graph.declaredTypes[declaration] then
                        for _, candidate in ipairs(writes) do
                            local target = ast.first[candidate.write.target]
                            local writeSources = target and graph.valueReads[target]
                            if target and not candidate.conditional and ast.kind[target] == 'read'
                            and graph.definitions[target] == declaration
                            and writeSources and #writeSources > 1 and not graph.castReads[target] then
                                candidate.rebindings = collectFieldRebindings(
                                    point, index, predecessors, declaration, target
                                )
                            end
                        end
                    end
                end
            end
        end
    end
end
