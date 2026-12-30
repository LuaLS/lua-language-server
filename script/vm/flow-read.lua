local appendFlow = require 'vm.flow-append'
local writePrefix = require 'vm.flow-write-prefix'
local createCoverIndex = require 'vm.flow-cover'
local branchWrites = require 'vm.flow-field-coverage'

---@alias VM.FlowReadWrite {
---    write: VM.FieldWrite,
---    conditional?: true,
---    rank?: integer,
---    coveredBy?: table<VM.FieldWrite, true>,
---    coverage?: table<VM.FieldWrite, true>,
---    branch?: VM.BranchCoverage,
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

--- 收集不经过指定覆盖点就能到达读点的流点。
---@param point VM.FlowPoint 读点
---@param blocked VM.FlowPoint
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@return table<VM.FlowPoint, true>
local function collectBypassPoints(point, blocked, predecessors)
    local visited = {}
    local pending = {}
    if point ~= blocked then
        visited[point] = true
        pending[1] = point
    end
    while #pending > 0 do
        local current = table.remove(pending)
        for _, previous in ipairs(predecessors[current] or {}) do
            if previous ~= blocked and not visited[previous] then
                visited[previous] = true
                pending[#pending+1] = previous
            end
        end
    end
    return visited
end

--- 同时求出所有路径都执行的字段写入，以及至少有一条路径能到达写入的流点。
---@param reached VM.FlowPoint[]
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param entry VM.FlowPoint
---@param pointWrites table<VM.FlowPoint, VM.FieldWrite[]>
---@param hasWrites table<VM.FlowPoint, true> 包含本点写入，由调用方初始化
---@return table<VM.FlowPoint, table<VM.FieldWrite, true>?>
local function solveFieldWrites(reached, predecessors, entry, pointWrites, hasWrites)
    local definite = { [entry] = {} }
    local changed = true
    while changed do
        changed = false
        for _, point in ipairs(reached) do
            local result
            for _, previous in ipairs(predecessors[point] or {}) do
                if not hasWrites[point] and hasWrites[previous] then
                    hasWrites[point] = true
                    changed = true
                end
                local known = point ~= entry and definite[previous]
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
            if result and not sameSet(result, definite[point]) then
                definite[point] = result
                changed = true
            end
        end
    end
    return definite
end

---@alias VM.FlowWriteDistances {
---    point: VM.FlowPoint,
---    ranks: table<VM.FieldWrite, integer>,
---    points: table<VM.FieldWrite, VM.FlowPoint>,
---    orders: table<VM.FieldWrite, integer>,
---}

--- 固定键只可能被同键或动态键覆盖。动态键在求值前仍需和所有写入比较。
---@alias VM.FlowWriteIndex {
---    reached: VM.FlowPoint[],
---    branches?: VM.BranchIndex,
---    all: VM.FieldWrite[],
---    dynamic: VM.FieldWrite[],
---    group: table<VM.FieldWrite, VM.FieldWrite[]>,
---    hasWrites: table<VM.FlowPoint, true>,
---    repeated?: table<VM.FieldWrite, true>,
---    coverIndex?: table,
---    previousRead?: VM.FlowWriteDistances,
---}

--- 收集读点可达的字段写入；无法证明必然执行时标记为条件写入。
---@param point VM.FlowPoint
---@param order integer 读事件在流点中的序号
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param pointWrites table<VM.FlowPoint, VM.FieldWrite[]>
---@param definite table<VM.FlowPoint, table<VM.FieldWrite, true>?>
---@param entryPoint VM.FlowPoint
---@param index VM.FlowWriteIndex
---@param build { ast: LuaParser.Ast, graph: VM.Graph }
---@return VM.FlowReadWrite[]
local function collectFieldWrites(point, order, predecessors, pointWrites, definite, entryPoint, index, build)
    if not index.hasWrites[point] then
        return {}
    end
    local collected = {}
    local ranks = {}
    local writePoints = {}
    local writeOrders = {}
    ---@type VM.FlowEvent[]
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
    local hasCovers = next(required) or next(collected)
    local visited = { [point] = true }
    -- 每层只遍历入队时已经存在的节点，首次访问的层数就是最短距离。
    local pending = { point }
    local cursor, distance = 1, 0
    local previousRead = index.previousRead
    while cursor <= #pending do
        local last = #pending
        if previousRead and cursor == last and cursor > 1 and pending[cursor] == previousRead.point then
            for write, rank in pairs(previousRead.ranks) do
                local owner = previousRead.points[write]
                if not visited[owner] then
                    collected[write] = not required[write] or write.loop ~= nil
                    ranks[write] = distance + rank
                    writePoints[write] = owner
                    writeOrders[write] = previousRead.orders[write]
                end
            end
            break
        end
        distance = distance + 1
        for i = cursor, last do
            for _, previous in ipairs(predecessors[pending[i]] or {}) do
                if index.hasWrites[previous] and not visited[previous] then
                    visited[previous] = true
                    pending[#pending+1] = previous
                    local writes = pointWrites[previous]
                    if writes then
                        for offset, write in ipairs(writes) do
                            if collected[write] == nil then
                                collected[write] = not required[write] or write.loop ~= nil
                                ranks[write] = distance
                                writePoints[write] = previous
                                writeOrders[write] = offset
                            end
                        end
                    end
                end
            end
        end
        cursor = last + 1
    end
    if not index.repeated then
        index.previousRead = { point = point, ranks = ranks, points = writePoints, orders = writeOrders }
    end
    if not next(collected) then
        return {}
    end
    local bypassPoints = {}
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
    ---@param write VM.FieldWrite
    ---@param covers VM.FieldWrite[]
    ---@param coveredBy? table<VM.FieldWrite, true>
    ---@return table<VM.FieldWrite, true>?
    local function collectCovers(write, covers, coveredBy)
        local writePoint = writePoints[write]
        local writeOrder = writeOrders[write]
        for _, cover in ipairs(covers) do
            if cover ~= write and collected[cover] == false then
                local coverPoint = writePoints[cover]
                local covered
                if coverPoint == writePoint then
                    covered = writeOrders[cover] > writeOrder
                elseif coverPoint == point or definite[coverPoint]?[write] then
                    covered = true
                elseif ranks[cover] < ranks[write] then
                    if not index.repeated?[cover] and not definite[writePoint]?[cover] then
                        covered = true
                    else
                        local bypass = bypassPoints[coverPoint]
                        if not bypass then
                            bypass = collectBypassPoints(point, coverPoint, predecessors)
                            bypassPoints[coverPoint] = bypass
                        end
                        covered = not bypass[writePoint]
                    end
                end
                if covered then
                    if not coveredBy then
                        coveredBy = {}
                        if #covers >= 16 then
                            index.coverIndex = index.coverIndex or createCoverIndex()
                            setmetatable(coveredBy, index.coverIndex)
                        end
                    end
                    coveredBy[cover] = true
                end
            end
        end
        return coveredBy
    end
    local branches = branchWrites(build, point, entryPoint, predecessors, collected, writePoints, writeOrders, index)
    local writes = {}
    for write, conditional in pairs(collected) do
        local group = index.group[write]
        local coveredBy
        if hasCovers then
            coveredBy = collectCovers(write, group or index.all)
            if group and #index.dynamic > 0 then
                coveredBy = collectCovers(write, index.dynamic, coveredBy)
            end
        end
        local item = writePrefix.candidate(write, ranks[write], conditional, coveredBy, coverage)
        if branches then item.branch = branches[write] end
        writes[#writes+1] = item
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
        local included = assert(includedByDeclaration[declaration])
        if not included[source] then
            sources[#sources+1] = source
            included[source] = true
        end
    end
    for target in pairs(graph.implicitEnvironmentWrites) do
        addSource(target)
    end
    for target in pairs(graph.localWriteTargets) do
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
    local sources = sourcesByDeclaration[declaration]
    if not sources then
        sources = { declaration }
        sourcesByDeclaration[declaration] = sources
    end
    return sources
end

---@alias VM.ClosureReadProof { declaration: integer, sites: integer[] }
---@alias VM.ClosureProofSites table<integer, table<integer, boolean>>
---@alias VM.ClosureReadProofs {
---    aliases?: VM.FlowAliases,
---    writeSources: fun(graph: VM.Graph, declaration: integer): integer[],
---    fieldEffects?: table<integer, VM.FlowFieldEffects>,
---    functions: table<integer, integer>,
---    reads: table<integer, VM.ClosureReadProof>,
---    sites: VM.ClosureProofSites,
---    tableUses?: VM.FlowTableUses,
---    callbackReads?: table<integer, integer[]>,
---    callbackWrites?: VM.CapturedWrites,
---    selfLinks?: table<integer, true|table<VM.FlowKey, true>>,
---    singleDeclarations: table<integer, boolean>,
---    castCaptures?: table<integer, table<integer, true>>,
---    capturedKeySites?: table<integer, table<integer, true>>,
--- }

--- 通过可追踪的局部闭包读取，收集需要证明初始化的调用或逃逸位置。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return VM.ClosureReadProofs
function ls.vm.collectClosureReadProofs(ast, graph)
    local functions, owners = {}, {}
    local callbackTables, containers = {}, {}
    for source, initializer in pairs(graph.declaredInitializers) do
        if type(initializer) == 'number'
        and (ast.kind[initializer] == 'function' or ast.kind[initializer] == 'table' and ast.first[initializer]) then
            local declaration = graph.definitions[source] or source
            local owner = graph.localOwners[declaration]
            if owner and not graph.capturedWrites[declaration] then
                local stable = source == declaration and not graph.reassignedLocals[declaration]
                if source ~= declaration and graph.declaredInitializers[declaration] == nil then
                    local sources = crossFunctionWriteSources(graph, declaration)
                    stable = #sources == 2 and sources[2] == source
                end
                if stable and ast.kind[initializer] == 'function' then
                    functions[declaration] = initializer
                    owners[initializer] = owner
                elseif stable then
                    local field = ast.first[initializer]
                    while field do
                        local value = ast.first[field]
                        if ast.kind[field] == 'table-index' then value = ast.next[value] end
                        if ast.kind[value] == 'function' then
                            callbackTables[declaration] = initializer
                            containers[value] = initializer
                            owners[value] = owner
                        end
                        field = ast.next[field]
                    end
                end
            end
        end
    end
    local uses = {}
    for read, declaration in pairs(graph.definitions) do
        local closure = functions[declaration] or callbackTables[declaration]
        if closure and graph.readOwners[read] and not graph.localWriteTargets[read] then
            local reads = uses[closure] or {}
            reads[#reads+1] = read
            uses[closure] = reads
        end
    end

    ---@type VM.ClosureReadProofs
    local proofs = {
        functions = functions,
        reads = {},
        sites = {},
        singleDeclarations = {},
        writeSources = crossFunctionWriteSources,
    }
    ---@type table<integer, table<integer, VM.ClosureReadProof|false>>
    local cache = {}
    for read, declaration in pairs(graph.definitions) do
        local closure = graph.readOwners[read]
        local owner = graph.localOwners[declaration]
        if  owner and closure and closure ~= owner and owners[closure] == owner
        and uses[closure] and #uses[closure] == 1 and graph.readOwners[uses[closure][1]] == owner
        and graph.parameters[graph.definitions[ast.next[read]]]?.functionNode == closure
        and appendFlow.capturedEmptyTable(ast, graph, read) then
            local sites = proofs.capturedKeySites or {}
            proofs.capturedKeySites = sites
            local calls = sites[owner] or {}
            calls[uses[closure][1]] = true
            sites[owner] = calls
        end
        if owner and closure and closure ~= owner and graph.castTargets[declaration]
        and not graph.capturedWrites[declaration] then
            local captures = proofs.castCaptures or {}
            proofs.castCaptures = captures
            local current = closure
            while current and current ~= owner do
                local needed = captures[current] or {}
                if needed[declaration] then break end
                needed[declaration] = true
                captures[current] = needed
                current = graph.functionParents[current]
            end
        end
        if  not graph.localWriteTargets[read]
        and graph.reassignedLocals[declaration]
        and not graph.capturedWrites[declaration]
        and graph.declaredInitializers[declaration] == nil
        and graph.declaredReturnSlots[declaration] == nil
        and owner and closure and closure ~= owner then
            local byDeclaration = cache[closure] or {}
            cache[closure] = byDeclaration
            local proof = byDeclaration[declaration]
            if proof == nil then
                local pending, visited, sites = { closure }, { [closure] = true }, {}
                while #pending > 0 do
                    local current = table.remove(pending)
                    if owners[current] ~= owner then
                        local parent = graph.functionParents[current]
                        if parent == owner then
                            sites[#sites+1] = current
                        elseif parent and not visited[parent] then
                            visited[parent] = true
                            pending[#pending+1] = parent
                        end
                    else
                        for _, use in ipairs(uses[containers[current] or current] or {}) do
                            local caller = graph.readOwners[use]
                            if caller == owner then
                                sites[#sites+1] = use
                            elseif not visited[caller] then
                                visited[caller] = true
                                pending[#pending+1] = caller
                            end
                        end
                    end
                end
                if #sites > 0 or #crossFunctionWriteSources(graph, declaration) == 2 then
                    proof = { declaration = declaration, sites = sites }
                    proofs.singleDeclarations[declaration] = graph.parameters[declaration] ~= nil
                    for _, site in ipairs(sites) do
                        local initialized = proofs.sites[site] or {}
                        initialized[declaration] = false
                        proofs.sites[site] = initialized
                    end
                else
                    proof = false
                end
                byDeclaration[declaration] = proof
            end
            if proof then
                proofs.reads[read] = proof
            end
        end
    end
    return proofs
end

--- 排除在闭包首次可能被观察前已覆盖的初值，保留其余赋值。
---@param graph VM.Graph
---@param proofs VM.ClosureReadProofs
function ls.vm.applyClosureReadProofs(graph, proofs)
    for read, proof in pairs(proofs.reads) do
        local declaration = proof.declaration
        local sources = graph.valueReads[read]
        if #proof.sites > 0 and proofs.singleDeclarations[declaration]
        and sources and #sources > 1 and sources[1] == declaration then
            local initialized = true
            for _, site in ipairs(proof.sites) do
                if not proofs.sites[site][declaration] then
                    initialized = false
                    break
                end
            end
            if initialized then
                graph.valueReads[read] = { table.unpack(sources, 2) }
            end
        end
    end
end

---@param point VM.FlowPoint
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@return boolean
local function canReenter(point, predecessors)
    local visited, pending = {}, { point }
    while #pending > 0 do
        local current = table.remove(pending)
        for _, previous in ipairs(predecessors[current] or {}) do
            if previous == point then
                return true
            end
            if not visited[previous] then
                visited[previous] = true
                pending[#pending+1] = previous
            end
        end
    end
    return false
end

---@param point VM.FlowPoint
---@param order integer
---@param entry VM.FlowPoint
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param declaration integer
---@param captured boolean
---@param implicit boolean
---@param parameterInitial? boolean
---@return integer[]|false
---@return VM.FlowPoint? origin
---@return table<integer, VM.FlowPoint>? origins
local function localSourcesAtRead(point, order, entry, predecessors, declaration, captured, implicit, parameterInitial)
    local pointSource, pointUncertain = lastLocalEffect(point, declaration, captured, order)
    if pointSource or pointUncertain then
        return pointSource and { pointSource } or false
    end
    local uncertain = captured and hasCallBefore(point, order)
    local origin
    local visited, sources, pending = {}, {}, { point }
    while #pending > 0 and not uncertain do
        local current = table.remove(pending)
        if not visited[current] then
            visited[current] = true
            if current == entry then
                if implicit then
                    sources[0] = true
                elseif parameterInitial then
                    sources[declaration] = entry
                    origin = entry
                else
                    uncertain = true
                    break
                end
            end
            for _, previous in ipairs(predecessors[current] or {}) do
                local source, effectUncertain = lastLocalEffect(previous, declaration, captured)
                if source then
                    sources[source] = previous
                    if source == declaration then
                        origin = previous
                    end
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
    return not uncertain and ordered or false, origin, not implicit and sources or nil
end

---@param origin VM.FlowPoint
---@param declaration integer
---@param guard integer
---@return table<VM.FlowPoint, boolean>
local function collectUnwrittenPaths(origin, declaration, guard)
    local reached, pending = { [origin] = true }, { origin }
    while #pending > 0 do
        local point = table.remove(pending)
        local knownNil = reached[point]
        if point ~= origin then
            if point.casts?[guard] then
                knownNil = false
            end
            for _, event in ipairs(point.events or {}) do
                if event.kind == 'write' then
                    if event.declaration == declaration then
                        goto continue
                    end
                    if event.declaration == guard then
                        knownNil = false
                    end
                end
            end
        end
        for _, edge in ipairs(point.edges) do
            local comparison = edge.subject
            local excludesNil = edge.comparisonEqual and type(comparison) == 'table' and comparison.subject == guard
            if edge.target ~= origin and not (knownNil and excludesNil) then
                local previous = reached[edge.target]
                local outgoing = knownNil and not edge.clear
                if previous == nil or (previous and not outgoing) then
                    reached[edge.target] = outgoing
                    pending[#pending+1] = edge.target
                end
            end
        end
        ::continue::
    end
    return reached
end

---@param build VM.FlowBuild
---@param origin VM.FlowPoint
---@param point VM.FlowPoint
---@param declaration integer
---@param unwrittenPaths table<integer, table<integer, table<VM.FlowPoint, boolean>>>
---@return boolean
local function guardExcludesInitialSource(build, origin, point, declaration, unwrittenPaths)
    local graph = build.graph
    if build.ast.kind[origin.node] ~= 'local' or graph.capturedWrites[declaration] then
        return false
    end
    for _, event in ipairs(origin.events or {}) do
        local guard = event.declaration
        if  event.kind == 'write'
        and guard and event.source == guard
        and build.comparisons[guard]
        and not graph.capturedWrites[guard]
        and graph.declaredInitializers[guard] == nil
        and graph.declaredReturnSlots[guard] == nil then
            local byGuard = unwrittenPaths[declaration] or {}
            unwrittenPaths[declaration] = byGuard
            local reached = byGuard[guard] or collectUnwrittenPaths(origin, declaration, guard)
            byGuard[guard] = reached
            if reached[point] == nil then
                return true
            end
        end
    end
    return false
end

---@param origin VM.FlowPoint
---@param declaration integer
---@param guards VM.FlowSourceGuards
---@return table<VM.FlowPoint, integer>
local function collectSourcePaths(origin, declaration, guards)
    local reached, pending = { [origin] = guards.all }, { origin }
    while #pending > 0 do
        local point = table.remove(pending)
        if point == origin or not lastLocalEffect(point, declaration, false) then
            local incoming = reached[point]
            for _, edge in ipairs(point.edges) do
                local previous = reached[edge.target] or 0
                local allowed = incoming & (guards.edges[edge] or guards.all)
                if allowed & ~previous ~= 0 then
                    reached[edge.target] = previous | allowed
                    pending[#pending+1] = edge.target
                end
            end
        end
    end
    return reached
end

---@param origin VM.FlowPoint
---@param declaration integer
---@param guard VM.FlowInitialCallGuard
---@param cache table<VM.FlowEdge, table<VM.FlowPoint, integer>>
---@return table<VM.FlowPoint, integer>
local function unguardedCallPaths(origin, declaration, guard, cache)
    local paths = cache[guard.edge]
    if not paths then
        paths = collectSourcePaths(origin, declaration, { all = 1, edges = { [guard.edge] = 0 } })
        cache[guard.edge] = paths
    end
    return paths
end

---@param graph VM.Graph
---@param owner integer
---@param entry VM.FlowPoint
---@param reached VM.FlowPoint[]
---@param guards table<integer, VM.FlowInitialCallGuard[]>
---@param cache table<VM.FlowEdge, table<VM.FlowPoint, integer>>
---@param creationFacts VM.FlowCreationFacts
local function recordParameterCreationGuards(graph, owner, entry, reached, guards, cache, creationFacts)
    local sites
    for declaration, comparisons in pairs(guards) do
        if graph.localOwners[declaration] == owner and graph.parameters[declaration] then
            if not sites then
                sites = {}
                for _, point in ipairs(reached) do
                    for _, event in ipairs(point.events or {}) do
                        if event.kind == 'closure' then
                            local closure = assert(event.node)
                            local points = sites[closure] or {}
                            points[#points+1] = point
                            sites[closure] = points
                        end
                    end
                end
            end
            for _, guard in ipairs(comparisons) do
                local unguarded = unguardedCallPaths(entry, declaration, guard, cache)
                for closure, points in pairs(sites) do
                    for _, point in ipairs(points) do
                        if unguarded[point] then
                            goto continue
                        end
                    end
                    local creation = creationFacts[closure]
                    local initial = creation.initialCalls or {}
                    local facts = initial[declaration] or {}
                    facts[#facts+1] = guard.comparison
                    initial[declaration] = facts
                    creation.initialCalls = initial
                    ::continue::
                end
            end
        end
    end
end

---@alias VM.FlowTableUses { captured: table<integer, true>, safeReads: table<integer, true> }

--- 局部表的闭包捕获和读取方式只依赖绑定。所有函数共用本次分析的扫描结果。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return VM.FlowTableUses
local function collectTableUses(ast, graph)
    local captured, safeReads = {}, {}
    for parent, first in pairs(ast.first) do
        local child = first
        while child do
            local root = graph.definitions[child]
            if root and ast.kind[child] == 'read' and ast.kind[graph.declaredInitializers[root]] == 'table' then
                if graph.readOwners[child] ~= graph.localOwners[root] then
                    captured[root] = true
                end
                local kind = ast.kind[parent]
                if (kind == 'field' or kind == 'safe-field') and first == child
                or kind == 'unary' and ast.data[parent] == '#' then
                    safeReads[child] = true
                end
            end
            child = ast.next[child]
        end
    end
    return { captured = captured, safeReads = safeReads }
end

--- 对可证明尚未逃逸的表，限制动态写入失效的字段事实范围。
---@param build VM.FlowBuild
---@param entry VM.FlowPoint
---@param owner integer
---@param proofs VM.ClosureReadProofs
function ls.vm.restrictUnescapedFieldWrites(build, entry, owner, proofs)
    local graph, ast = build.graph, build.ast
    local points, seen = { entry }, { [entry] = true }
    ---@type table<integer, VM.FlowPoint[]>
    local candidates = {}
    local index = 1
    while points[index] do
        local point = points[index]
        index = index + 1
        for _, event in ipairs(point.events or {}) do
            local root = event.isolatedRoot
            if root then
                if graph.localOwners[root] == owner then
                    candidates[root] = candidates[root] or {}
                else
                    event.isolatedRoot = nil
                end
            end
        end
        for _, edge in ipairs(point.edges) do
            if not seen[edge.target] then
                seen[edge.target] = true
                points[#points+1] = edge.target
            end
        end
    end
    if not next(candidates) then
        return
    end
    local uses = proofs.tableUses or collectTableUses(ast, graph)
    proofs.tableUses = uses
    for _, point in ipairs(points) do
        for _, read in ls.vm.nextFlowRead, point, 0 do
            local root = graph.definitions[read]
            local pending = candidates[root]
            if pending and not uses.captured[root] and not uses.safeReads[read] and pending[#pending] ~= point then
                pending[#pending+1] = point
            end
        end
    end
    for root, pending in pairs(candidates) do
        candidates[root] = nil
        if uses.captured[root] then pending[1] = entry end
        local reached = {}
        for _, point in ipairs(pending) do reached[point] = true end
        local cursor = 1
        while pending[cursor] do
            local point = pending[cursor]
            cursor = cursor + 1
            for _, event in ipairs(point.events or {}) do
                if event.isolatedRoot == root then
                    event.isolatedRoot = nil
                end
            end
            for _, edge in ipairs(point.edges) do
                if not reached[edge.target] then
                    reached[edge.target] = true
                    pending[#pending+1] = edge.target
                end
            end
        end
    end
end

--- 记录局部读点的可达写入来源。
---@param build VM.FlowBuild
---@param owner integer
---@param entry VM.FlowPoint
---@param reached VM.FlowPoint[]
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param proofs VM.ClosureReadProofs
---@param sourceGuards table<integer, VM.FlowSourceGuards>
---@param callGuards table<integer, VM.FlowInitialCallGuard[]>
---@param creationFacts VM.FlowCreationFacts
function ls.vm.readLocalWrites(build, owner, entry, reached, predecessors, proofs, sourceGuards, callGuards, creationFacts)
    local graph = build.graph
    local unwrittenPaths = {}
    local sourcePaths = {}
    local callPaths = {}
    recordParameterCreationGuards(graph, owner, entry, reached, callGuards, callPaths, creationFacts)
    local writesCapturedHere = {}
    local singleDeclarations = proofs.singleDeclarations
    local hasClosureProofs = next(singleDeclarations) ~= nil
    for _, point in ipairs(reached) do
        if hasClosureProofs then
            local single
            for order, event in ipairs(point.events or {}) do
                local declaration = event.declaration
                if  event.kind == 'write'
                and declaration and event.source == declaration
                and singleDeclarations[declaration] ~= nil then
                    if single == nil then
                        single = not canReenter(point, predecessors)
                    end
                    singleDeclarations[declaration] = single
                elseif event.node and proofs.sites[event.node] then
                    local capturedLocals = proofs.sites[event.node]
                    for captured in pairs(capturedLocals) do
                        if graph.localOwners[captured] == owner then
                            local sources = localSourcesAtRead(point, order, entry, predecessors, captured, false, false)
                            if sources and #sources > 0 then
                                local initialized = true
                                for _, source in ipairs(sources) do
                                    if source == captured then
                                        initialized = false
                                        break
                                    end
                                end
                                capturedLocals[captured] = initialized
                            end
                        end
                    end
                end
            end
        end
        for order, read in ls.vm.nextFlowRead, point, 0 do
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
                local sources = crossFunctionWriteSources(graph, declaration)
                local selfWrite = #sources == 2 and sources[1] == declaration and sources[2]
                if selfWrite and graph.declaredInitializers[selfWrite] == readOwner then
                    results[read] = { selfWrite }
                else
                    local writtenHere = writesCapturedHere[declaration]
                    if writtenHere == nil then
                        writtenHere = false
                        for index = 2, #sources do
                            if graph.readOwners[sources[index]] == owner then
                                writtenHere = true
                                break
                            end
                        end
                        writesCapturedHere[declaration] = writtenHere
                    end
                    if writtenHere then
                        local direct = localSourcesAtRead(point, order, entry, predecessors, declaration, true, false)
                        if direct and #direct > 0 then
                            sources = direct
                        else
                            local initialized = localSourcesAtRead(point, order, entry, predecessors, declaration, false, false)
                            if initialized and #initialized > 0 then
                                sources = { table.unpack(sources, 2) }
                            end
                        end
                    end
                    results[read] = sources
                end
                goto continue
            end
            if not graph.reassignedLocals[declaration] then
                goto continue
            end
            local parameter = graph.parameters[declaration]
            local sources, origin, origins = localSourcesAtRead(
                point, order, entry, predecessors, declaration,
                graph.capturedWrites[declaration] == true, implicit,
                declaration == build.ast.environment or graph.implicitMethodReads[read] ~= nil
                or parameter ~= nil and (parameter.typeNode ~= nil or callGuards[declaration] ~= nil)
            )
            if origin and sources and #sources > 1 and sources[1] == declaration then
                local paired = build.paired and #sources == 2 and point.facts and read
                           and build.paired(declaration, point.facts, read) == sources[2]
                if paired or guardExcludesInitialSource(build, origin, point, declaration, unwrittenPaths) then
                    sources = { table.unpack(sources, 2) }
                elseif not implicit then
                    for _, guard in ipairs(callGuards[declaration] or {}) do
                        local unguarded = unguardedCallPaths(origin, declaration, guard, callPaths)
                        if not unguarded[point] then
                            local flow = graph.flowReads[read] or {}
                            local comparisons = flow.initialCallComparisons or {}
                            comparisons[#comparisons+1] = guard.comparison
                            flow.initialCallComparisons = comparisons
                            graph.flowReads[read] = flow
                        end
                    end
                end
            end
            local guards = sourceGuards[declaration]
            if guards and origins and sources and #sources > 1 then
                for _, source in ipairs(sources) do
                    local paths = sourcePaths[source]
                    if not paths then
                        paths = collectSourcePaths(origins[source], declaration, guards)
                        sourcePaths[source] = paths
                    end
                    local fact = paths[point]
                    if fact and fact ~= guards.all then
                        local flow = graph.flowReads[read] or {}
                        local facts = flow.sourceFacts or {}
                        facts[source] = fact
                        flow.sourceFacts = facts
                        graph.flowReads[read] = flow
                    end
                end
            end
            results[read] = sources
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
        ---@type VM.FlowEvent[]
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
---@param build { ast: LuaParser.Ast, graph: VM.Graph }
---@param entry VM.FlowPoint
---@param reached VM.FlowPoint[]
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param returnedTables table<integer, true>
---@param exits? VM.FlowPoint[]
---@return table<VM.FieldWrite, true>? exitWrites
function ls.vm.readFieldWrites(build, entry, reached, predecessors, returnedTables, exits)
    local linear, common = writePrefix.collect(build, entry, reached, predecessors, returnedTables, exits)
    if linear then return common end
    local ast = build.ast
    local graph = build.graph
    local pointWrites = {}
    ---@type VM.FlowWriteIndex
    local writeIndex = { reached = reached, all = {}, dynamic = {}, group = {}, hasWrites = {} }
    ---@type table<VM.FlowKey, VM.FieldWrite[]>
    local groups = {}
    local seen = {}
    for _, point in ipairs(reached) do
        local writes
        for _, event in ipairs(point.events or {}) do
            if event.kind == 'field-write' and event.write then
                writes = writes or {}
                local write, key = event.write, event.key
                writes[#writes+1] = write
                if seen[write] then
                    writeIndex.repeated = writeIndex.repeated or {}
                    writeIndex.repeated[write] = true
                end
                seen[write] = true
                writeIndex.all[#writeIndex.all+1] = write
                if key == nil then
                    writeIndex.dynamic[#writeIndex.dynamic+1] = write
                else
                    local group = groups[key] or {}
                    groups[key] = group
                    group[#group+1] = write
                    writeIndex.group[write] = group
                end
            end
        end
        if writes then
            pointWrites[point] = writes
            writeIndex.hasWrites[point] = true
        end
    end
    if #writeIndex.all == 0 then
        return
    end
    local prefix = writePrefix.branches(build, entry, reached, predecessors, pointWrites, writeIndex.all)
    local definite
    for _, point in ipairs(reached) do
        -- 同一点内两次字段写入之间的可达写入相同。带接收者重绑定信息的列表不能共享。
        graph.flowCheckpoint?()
        local shared
        local written = 0
        for index, event in ipairs(point.events or {}) do
            if event.kind == 'field-write' then
                shared = nil
                if event.write then written = written + 1 end
            elseif event.kind == 'read' then
                local node = assert(event.node)
                local kind = ast.kind[node]
                if kind == 'field' or kind == 'safe-field'
                or graph.callWrites and (kind == 'method' or kind == 'safe-method')
                or returnedTables[node] or kind == 'read' and not graph.definitions[node] then
                    local receiver = ast.first[node]
                    local declaration = ast.kind[receiver] == 'read' and graph.definitions[receiver]
                    local sources = receiver and graph.valueReads[receiver]
                    local rebind = declaration and sources and not graph.capturedWrites[declaration]
                        and not graph.castReads[receiver] and not graph.declaredTypes[declaration]
                    shared = shared or prefix?(point, written)
                    if not shared then
                        definite = definite or solveFieldWrites(reached, predecessors, entry, pointWrites, writeIndex.hasWrites)
                        shared = collectFieldWrites(point, index, predecessors, pointWrites, definite, entry, writeIndex, build)
                    end
                    local writes = shared
                    if rebind then
                        for i, candidate in ipairs(shared) do
                            local target = candidate.write.receiver or ast.first[candidate.write.target]
                            local writeSources = target and graph.valueReads[target]
                            if target and not candidate.conditional and ast.kind[target] == 'read'
                            and graph.definitions[target] == declaration
                            and writeSources and #writeSources > 1 and not graph.castReads[target] then
                                if writes == shared then
                                    writes = table.move(shared, 1, #shared, 1, {})
                                end
                                local rebindings = collectFieldRebindings(point, index, predecessors, declaration, target)
                                writes[i] = writePrefix.candidate(candidate.write, candidate.rank, nil,
                                    candidate.coveredBy, candidate.coverage, rebindings)
                                writes[i].branch = candidate.branch
                            end
                        end
                    end
                    graph.fieldReadWrites[node] = writes
                    if graph.callWrites and receiver and ast.kind[receiver] == 'read' then
                        graph.fieldReadWrites[receiver] = writes
                    end
                end
            end
        end
    end
    if exits and #exits > 0 then
        local common = {}
        if prefix and not definite then
            local first = prefix(exits[1], 0)
            if first then
                local limit = #first
                for i = 2, #exits do
                    local writes = prefix(exits[i], 0)
                    if not writes then
                        limit = -1
                        break
                    end
                    limit = math.min(limit, #writes)
                    if limit > 0 and first[limit] ~= writes[limit] then
                        for n = 1, limit do
                            if first[n].write ~= writes[n].write then
                                limit = n - 1
                                break
                            end
                        end
                    end
                    if limit == 0 then return common end
                end
                if limit >= 0 then
                    for i = 1, limit do common[first[i].write] = true end
                    return common
                end
            end
        end
        definite = definite or solveFieldWrites(reached, predecessors, entry, pointWrites, writeIndex.hasWrites)
        for write in pairs(definite[exits[1]] or {}) do
            local required = true
            for index = 2, #exits do
                if not definite[exits[index]]?[write] then
                    required = false
                    break
                end
            end
            if required then
                common[write] = true
            end
        end
        return common
    end
end
