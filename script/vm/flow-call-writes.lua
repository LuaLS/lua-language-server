local guide = require 'parser.guide'

---@alias VM.FlowLocalCallBlock {
---    entry: VM.FlowPoint,
---    reached: VM.FlowPoint[],
---    predecessors: table<VM.FlowPoint, VM.FlowPoint[]>,
---    exits: VM.FlowPoint[],
---    possibleWrites?: table<integer, true>,
---    exitWrites?: table<VM.FieldWrite, true>,
---}

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@return integer? binding
---@return VM.FlowKey? key
local function fixedTableField(ast, graph, node)
    local receiver = ast.first[node]
    if not receiver or ast.kind[receiver] ~= 'read' then
        return nil, nil
    end
    return graph.definitions[receiver], ls.vm.getFixedFieldKey(ast, receiver)
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding integer
---@return boolean
local function isRootTable(ast, graph, binding)
    return graph.localOwners[binding] == ast.root
       and not graph.reassignedLocals[binding]
       and ast.kind[graph.declaredInitializers[binding]] == 'table'
end

--- 筛选可能在模块初始化阶段调用的固定表字段。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return table<integer, integer>? calls
function ls.vm.findRootFieldCalls(ast, graph)
    if graph.fieldScopeHasJumps[ast.root] then
        return nil
    end
    local calls
    local statement = ast.first[ast.root]
    while statement do
        local callee = ast.first[statement]
        if ast.kind[statement] == 'call' and callee
        and ast.kind[callee] == 'field' and not ast.next[callee] then
            local binding, key = fixedTableField(ast, graph, callee)
            if binding and key ~= nil and isRootTable(ast, graph, binding) then
                calls = calls or {}
                calls[statement] = binding
            end
        end
        statement = ast.next[statement]
    end
    return calls
end

---@alias VM.FlowRootMethod { reads: table<integer, true>, firstObservation?: integer, readsAll?: true }
---@alias VM.FlowRootTableMethods {
---    methods: table<integer, VM.FlowRootMethod>,
---    fields: table<VM.FlowKey, VM.FieldWrite|false>,
---    escaped?: true,
---    firstObservation?: integer,
---}

---@param root VM.FlowRootTableMethods
local function propagateMethodObservations(root)
    local pending = {}
    for _, method in pairs(root.methods) do
        local first = root.firstObservation
        if first then
            method.firstObservation = math.min(method.firstObservation or first, first)
        end
        if method.firstObservation then
            pending[#pending+1] = method
        end
    end
    local index = 1
    while pending[index] do
        local method = pending[index]
        index = index + 1
        local first = assert(method.firstObservation)
        if root.firstObservation and first >= root.firstObservation then goto continue end
        if method.readsAll then root.firstObservation = first end
        for node in pairs(method.readsAll and root.methods or method.reads) do
            local read = root.methods[node]
            if not read.firstObservation or first < read.firstObservation then
                read.firstObservation = first
                pending[#pending+1] = read
            end
        end
        ::continue::
    end
end

--- 记录模块方法首次可能被观察之前已经完成的前向字段写入。
---@param ast LuaParser.Ast
---@param graph VM.Graph
function ls.vm.applyDeferredRootFieldWrites(ast, graph)
    if graph.fieldScopeHasJumps[ast.root] then
        return
    end
    ---@type table<integer, VM.FlowRootTableMethods>
    local tables = {}
    local selfReferences = {}
    for target, write in pairs(graph.fieldWritesByNode) do
        local binding, key = fixedTableField(ast, graph, target)
        if binding and ast.data[binding] ~= '_ENV' and isRootTable(ast, graph, binding) then
            local root = tables[binding] or { methods = {}, fields = {} }
            tables[binding] = root
            if key == nil then
                root.escaped = true
            else
                root.fields[key] = root.fields[key] == nil and write or false
                local initializer = write.initializer
                if write.scope == ast.root and type(initializer) == 'number' then
                    if ast.kind[initializer] == 'function' then
                        root.methods[initializer] = { reads = {} }
                    elseif ast.kind[initializer] == 'read' and graph.definitions[initializer] == binding then
                        selfReferences[initializer] = true
                    end
                end
            end
        end
    end
    for binding, root in pairs(tables) do
        if root.escaped or not next(root.methods) then
            tables[binding] = nil
        end
    end
    if not next(tables) then
        return
    end
    ---@type table<integer, integer>
    local aliases = {}
    for binding, root in pairs(tables) do
        for _, write in pairs(root.fields) do
            local field = write and write.initializer
            if not write or write.scope ~= ast.root or write.conditional or write.loop
            or type(field) ~= 'number' or ast.kind[field] ~= 'field' then goto continue end
            local source, key = fixedTableField(ast, graph, field)
            local original = source == binding and key ~= nil and root.fields[key]
            if not original or original.conditional or original.loop then goto continue end
            local initializer = original.initializer
            if type(initializer) == 'number' and root.methods[initializer]
            and original.finish <= guide.getRange(ast, field) then
                aliases[field] = initializer
            end
            ::continue::
        end
    end
    local fields, returns = {}, {}
    for node in guide.eachKind(ast, 'method', 'safe-method') do
        local child = ast.first[node]
        if child then fields[child] = node end
    end
    for node, kind in guide.eachKind(ast, 'field', 'safe-field', 'return') do
        local child = ast.first[node]
        if child and (kind == 'field' or kind == 'safe-field') then
            fields[child] = node
        elseif kind == 'return' then
            while child do
                if ast.kind[child] == 'read' and graph.readOwners[child] == ast.root then
                    returns[child] = true
                end
                child = ast.next[child]
            end
        end
    end
    ---@type table<integer, VM.FieldWrite|false>
    local transferred = {}
    for _, write in ipairs(graph.rootFieldCallWrites or {}) do
        transferred[write.target] = transferred[write.target] == nil and write or false
    end
    ---@type table<integer, { root: VM.FlowRootTableMethods, method: VM.FlowRootMethod, write: VM.FieldWrite }>
    local reads = {}
    for receiver, binding in pairs(graph.definitions) do
        local root = tables[binding]
        if root and not root.escaped and ast.kind[receiver] == 'read' then
            local field = fields[receiver]
            if field and (graph.fieldWritesByNode[field] or aliases[field]) then
                goto continue
            end
            local key = field and ls.vm.getFixedFieldKey(ast, receiver)
            local declared = field and key ~= nil and root.fields[key]
            local initializer = declared and declared.initializer
            initializer = aliases[initializer] or initializer
            local readMethod = type(initializer) == 'number' and root.methods[initializer]
            local owner = graph.readOwners[receiver]
            local method = root.methods[owner]
            while not method and owner and owner ~= ast.root do
                owner = graph.functionParents[owner]
                method = root.methods[owner]
            end
            local offset = guide.getRange(ast, receiver)
            if method and not field then
                method.readsAll = true
            elseif field and method then
                if key == nil or declared == false or selfReferences[initializer] then
                    method.readsAll = true
                elseif readMethod and type(initializer) == 'number' then
                    method.reads[initializer] = true
                end
                local callWrite = declared and transferred[declared.target]
                local write = callWrite or (readMethod or graph.implicitMethodReads[receiver]) and declared
                if type(write) == 'table' and write.scope == ast.root and write.finish > offset
                and not write.conditional and not write.loop and not write.castActions then
                    reads[field] = { root = root, method = method, write = write }
                end
            elseif readMethod then
                readMethod.firstObservation = math.min(readMethod.firstObservation or offset, offset)
            elseif returns[receiver] or field and (key == nil or declared == false or selfReferences[initializer]) then
                root.firstObservation = math.min(root.firstObservation or offset, offset)
            elseif not field and not selfReferences[receiver] then
                root.escaped = true
            end
        end
        ::continue::
    end
    for _, root in pairs(tables) do
        if not root.escaped then
            propagateMethodObservations(root)
        end
    end
    for read, entry in pairs(reads) do
        local first = entry.method.firstObservation
        if  not entry.root.escaped
        and (first and first >= entry.write.finish or not first and graph.implicitMethodReads[ast.first[read]]) then
            graph.deferredRootFieldWrites = graph.deferredRootFieldWrites or {}
            graph.deferredRootFieldWrites[read] = entry.write
        end
    end
end

--- 将模块固定调用必定执行且唯一的字段写入登记到调用方。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param blocks table<integer, VM.FlowLocalCallBlock>
---@param calls table<integer, integer>
function ls.vm.applyRootFieldCallWrites(ast, graph, blocks, calls)
    local root = blocks[ast.root]
    if not root then
        return
    end
    ---@type table<integer, table<VM.FlowKey, VM.FieldWrite|false>>
    local fields = {}
    ---@type table<integer, table<VM.FlowKey, true>>
    local mutatedContents = {}
    local exposed, fieldReceivers = {}, {}
    for _, binding in pairs(calls) do
        fields[binding] = {}
    end
    for target, write in pairs(graph.fieldWritesByNode) do
        local binding, key = fixedTableField(ast, graph, target)
        local byKey = binding and fields[binding]
        if binding and byKey then
            if key ~= nil then
                byKey[key] = byKey[key] == nil and write or false
                fieldReceivers[ast.first[target]] = true
            else
                exposed[binding] = true
            end
        else
            local parent = ast.first[target]
            local receiver = ast.first[parent]
            while ast.kind[receiver] == 'field' do
                parent = receiver
                receiver = ast.first[parent]
            end
            if parent and ast.kind[parent] == 'field' then
                local rootBinding, rootKey = fixedTableField(ast, graph, parent)
                if rootBinding and fields[rootBinding] then
                    if rootKey == nil then
                        exposed[rootBinding] = true
                    else
                        local keys = mutatedContents[rootBinding] or {}
                        keys[rootKey] = true
                        mutatedContents[rootBinding] = keys
                    end
                end
            end
        end
    end
    for node, kind in guide.eachKind(ast, 'field', 'safe-field', 'return') do
        local child = ast.first[node]
        if child and (kind == 'field' or kind == 'safe-field') then
            fieldReceivers[child] = true
        elseif kind == 'return' then
            while child do
                if ast.kind[child] == 'read' and graph.readOwners[child] == ast.root then
                    fieldReceivers[child] = true
                end
                child = ast.next[child]
            end
        end
    end
    for read, binding in pairs(graph.definitions) do
        if fields[binding] and ast.kind[read] == 'read' and not fieldReceivers[read] then
            exposed[binding] = true
        end
    end

    ---@type VM.FieldWrite[]
    local transferredWrites = {}
    for _, point in ipairs(root.reached) do
        local events = point.events
        if not events then goto nextPoint end
        for index = #events, 1, -1 do
            local event = events[index]
            local node = event.kind == 'call' and event.node
            local binding = node and calls[node]
            if not node or not binding or exposed[binding] then
                goto continue
            end
            local callee = assert(ast.first[node])
            local _, key = fixedTableField(ast, graph, callee)
            local method = key ~= nil and fields[binding][key]
            local initializer = method and method.initializer
            local block = type(initializer) == 'number' and blocks[initializer]
            if not block or not block.exitWrites then
                goto continue
            end
            local definite = false
            for _, read in ipairs(graph.fieldReadWrites[callee] or {}) do
                if read.write == method and not read.conditional then
                    definite = true
                    break
                end
            end
            if not definite then
                goto continue
            end
            for write in pairs(block.exitWrites) do
                local receiver, writtenKey = fixedTableField(ast, graph, write.target)
                local mutated = mutatedContents[binding]?[writtenKey]
                local initializer = write.initializer
                local opaqueTable = mutated
                                and (write.declaredType ~= nil
                                    or type(initializer) == 'number' and ast.kind[initializer] == 'table')
                if  receiver == binding and writtenKey ~= nil
                and fields[binding][writtenKey] == write
                and (not mutated or opaqueTable) and not write.castActions then
                    local _, finish = guide.getRange(ast, node)
                    local transferred = {
                        target = write.target,
                        initializer = initializer,
                        returnIndex = write.returnIndex,
                        declaredType = write.declaredType,
                        finish = finish,
                        scope = ast.root,
                        opaqueTable = opaqueTable or nil,
                    }
                    transferredWrites[#transferredWrites+1] = transferred
                    table.insert(events, index + 1, { kind = 'field-write', key = writtenKey, write = transferred })
                end
            end
            ::continue::
        end
        ::nextPoint::
    end
    if #transferredWrites > 0 then
        graph.rootFieldCallWrites = transferredWrites
        ls.vm.readFieldWrites({ ast = ast, graph = graph }, root.entry, root.reached, root.predecessors, {})
    end
end

---@alias VM.FlowOverwrite 'written'|'initial'|'entry'

---@param block VM.FlowLocalCallBlock
---@param declaration integer
---@param point VM.FlowPoint
---@param limit integer
---@param callWrites? fun(callee: integer, declaration: integer): boolean
---@return VM.FlowOverwrite # entry 表示仍有路径依赖函数入口。
local function overwrittenBefore(block, declaration, point, limit, callWrites)
    -- 可达事件中没有对该声明的直接写入或可能写入的调用，结果只依赖入口。
    if block.possibleWrites and not block.possibleWrites[declaration] then
        return 'entry'
    end
    local pending, visited = {}, {}
    local reachesEntry = false

    ---@param current VM.FlowPoint
    ---@param last integer
    ---@return boolean
    local function visit(current, last)
        ---@type VM.FlowEvent[]
        local events = current.events or {}
        for index = last, 1, -1 do
            local event = events[index]
            if event.kind == 'write' and event.declaration == declaration then
                return event.source ~= declaration
            end
            if callWrites and event.callee and callWrites(event.callee, declaration) then
                return true
            end
        end
        if current == block.entry then
            reachesEntry = true
            return true
        end
        for _, previous in ipairs(block.predecessors[current] or {}) do
            if not visited[previous] then
                visited[previous] = true
                pending[#pending+1] = previous
            end
        end
        return true
    end

    if not visit(point, limit - 1) then
        return 'initial'
    end
    for _, previous in ipairs(pending) do
        if not visit(previous, #(previous.events or {})) then
            return 'initial'
        end
    end
    return reachesEntry and 'entry' or 'written'
end

---@alias VM.FlowFunctionSite { owner: integer, point: VM.FlowPoint, order: integer, overwrites?: table<integer, VM.FlowOverwrite> }

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param observations table<integer, VM.FlowFunctionSite[]>
---@return table<integer, VM.FlowFunctionSite[]> tableSites
---@return table<integer, true> writeReceivers
local function collectTableSites(ast, graph, observations)
    ---@type table<integer, VM.FlowFunctionSite[]>
    local tableSites = {}
    local writeReceivers = {}

    ---@param declaration integer
    ---@param value? integer|boolean
    local function addFunction(declaration, value)
        if type(value) == 'number' and ast.kind[value] == 'function' then
            local sites = tableSites[declaration] or {}
            tableSites[declaration] = sites
            observations[value] = sites
        end
    end

    local tables = {}
    for declaration, initializer in pairs(graph.declaredInitializers) do
        if graph.localOwners[declaration] and not graph.reassignedLocals[declaration]
        and type(initializer) == 'number' and ast.kind[initializer] == 'table' then
            tables[declaration] = true
            local field = ast.first[initializer]
            while field do
                local value = ast.first[field]
                if ast.kind[field] == 'table-index' then
                    value = ast.next[value]
                end
                addFunction(declaration, value)
                field = ast.next[field]
            end
        end
    end
    for target, write in pairs(graph.fieldWritesByNode) do
        local receiver = ast.first[target]
        local declaration = receiver and ast.kind[receiver] == 'read' and graph.definitions[receiver]
        if receiver and declaration and tables[declaration] then
            writeReceivers[receiver] = true
            addFunction(declaration, write.initializer)
        end
    end
    return tableSites, writeReceivers
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param blocks table<integer, VM.FlowLocalCallBlock>
---@param functions table<integer, integer>
---@param writers table<integer, VM.CapturedWrites>
---@return table<integer, VM.FlowFunctionSite[]> observations
---@return table<integer, VM.FlowFunctionSite> creations
local function collectFunctionSites(ast, graph, blocks, functions, writers)
    ---@type table<integer, VM.FlowFunctionSite[]>
    local observations = {}
    ---@type table<integer, VM.FlowFunctionSite>
    local creations = {}
    for _, initializer in pairs(functions) do
        observations[initializer] = {}
    end
    local tableSites, writeReceivers = collectTableSites(ast, graph, observations)

    local directReads, directTargets = {}, {}
    for node in guide.eachKind(ast, 'call', 'safe-call') do
        local callee = ast.first[node]
        while ast.kind[callee] == 'paren' do
            callee = ast.first[callee]
        end
        if callee and ast.kind[callee] == 'read' then
            local target = functions[graph.definitions[callee]]
            if target then
                directReads[callee] = true
                directTargets[node] = target
            end
        end
    end
    for owner, block in pairs(blocks) do
        local possible = {}
        block.possibleWrites = possible
        for _, point in ipairs(block.reached) do
            for order, event in ipairs(point.events or {}) do
                local node = event.node
                if event.kind == 'write' and event.declaration then
                    possible[event.declaration] = true
                end
                if event.callee and writers[event.callee] then
                    for declaration in pairs(writers[event.callee]) do
                        possible[declaration] = true
                    end
                end
                local sites
                if event.kind == 'call' then
                    local target = event.callee or directTargets[node]
                    sites = target and observations[target]
                elseif event.kind == 'read' and node and not directReads[node] and not graph.localWriteTargets[node] then
                    local declaration = graph.definitions[node]
                    sites = observations[functions[declaration]]
                         or not writeReceivers[node] and tableSites[declaration]
                end
                if sites then
                    sites[#sites+1] = { owner = owner, point = point, order = order }
                elseif owner == ast.root and event.kind == 'closure' and event.node then
                    creations[event.node] = { owner = owner, point = point, order = order }
                end
            end
        end
    end
    return observations, creations
end

---@param ast LuaParser.Ast
---@param node integer
---@return integer
local function callbackRoot(ast, node)
    while true do
        local kind = ast.kind[node]
        if kind ~= 'paren' and kind ~= 'field' and kind ~= 'method'
        and kind ~= 'safe-field' and kind ~= 'safe-method' then
            return node
        end
        node = ast.first[node]
    end
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param proofs VM.ClosureReadProofs
---@return table<integer, true>
local function deferredCallbackSites(ast, graph, proofs)
    local invoked, passed = {}, {}
    ---@param value integer
    ---@param iterator integer
    ---@param param? integer
    local function pass(value, iterator, param)
        local site = callbackRoot(ast, value)
        if proofs.sites[site] then
            passed[site] = { iterator = iterator, param = param }
        end
    end
    ---@param iterator integer
    ---@param callee integer
    ---@param argument? integer
    local function collect(iterator, callee, argument)
        while ast.kind[callee] == 'paren' do callee = ast.first[callee] end
        local fn = ast.kind[callee] == 'function' and callee or proofs.functions[graph.definitions[callee]]
        local param = fn and ast.first[ast.first[fn]]
        while argument and ast.kind[argument] ~= 'block' do
            local container = argument
            while ast.kind[container] == 'paren' do container = ast.first[container] end
            if ast.kind[container] == 'table' then
                local field = ast.first[container]
                while field do
                    local value = ast.first[field]
                    if ast.kind[field] == 'table-index' then value = ast.next[value] end
                    if value then pass(value, iterator, param) end
                    field = ast.next[field]
                end
            else
                pass(container, iterator, param)
            end
            argument = ast.next[argument]
            param = ast.next[param]
        end
    end
    for node, kind in guide.eachKind(ast, 'call', 'safe-call', 'for-in') do
        if ls.vm.isCall(kind) then
            local callee = ast.first[node]
            if not callee then goto continue end
            local root = callbackRoot(ast, callee)
            local binding = graph.definitions[root]
            if binding and graph.readOwners[root] == graph.localOwners[binding] then
                if graph.parameters[binding] then invoked[binding] = true end
                local iterator = graph.loopVariables[binding]?.iterator
                if iterator then invoked[iterator] = true end
            end
            collect(node, callee, ast.next[callee])
        elseif kind == 'for-in' then
            local iterator = ast.first[node]
            while ast.kind[iterator] == 'name' do iterator = ast.next[iterator] end
            if iterator then collect(iterator, iterator, ast.next[iterator]) end
        end
        ::continue::
    end
    local deferred = {}
    for site, use in pairs(passed) do
        if not invoked[use.param] and not invoked[use.iterator] then
            deferred[site] = true
        end
    end
    return deferred
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param blocks table<integer, VM.FlowLocalCallBlock>
---@param proofs VM.ClosureReadProofs
local function applyForwardLocals(ast, graph, blocks, proofs)
    local defined, deferred
    ---@param declaration integer
    ---@return boolean
    local function alwaysDefined(declaration)
        local block = blocks[graph.localOwners[declaration]]
        if not block or #block.exits == 0 then return false end
        for _, exit in ipairs(block.exits) do
            if overwrittenBefore(block, declaration, exit, 1) ~= 'written' then
                return false
            end
        end
        return true
    end

    for read, proof in pairs(proofs.reads) do
        local declaration = proof.declaration
        local sources = graph.valueReads[read]
        if not proofs.singleDeclarations[declaration]
        or not sources or #sources ~= 2 or sources[1] ~= declaration
        or not graph.localWriteTargets[sources[2]] or ast.kind[graph.declaredInitializers[sources[2]]] == 'nil'
        or graph.parameters[declaration] or graph.loopVariables[declaration]
        or graph.declaredTypes[declaration] or graph.castTargets[declaration] then
            goto continue
        end
        defined = defined or {}
        if defined[declaration] == nil then
            defined[declaration] = alwaysDefined(declaration)
        end
        if not defined[declaration] then goto continue end
        local assumed = false
        for _, site in ipairs(proof.sites) do
            if not proofs.sites[site][declaration] then
                deferred = deferred or deferredCallbackSites(ast, graph, proofs)
                if not deferred[site] then goto continue end
                assumed = true
            end
        end
        graph.valueReads[read] = { sources[2] }
        if assumed then
            graph.assumedInitializations = graph.assumedInitializations or {}
            graph.assumedInitializations[declaration] = true
            graph.assumedReads = graph.assumedReads or {}
            graph.assumedReads[read] = true
        end
        ::continue::
    end
end

--- 对稳定局部函数调用，证明已发生覆盖声明初值的写入，不把调用变成精确赋值。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param blocks table<integer, VM.FlowLocalCallBlock>
---@param proofs VM.ClosureReadProofs
function ls.vm.applyLocalCallWrites(ast, graph, blocks, proofs)
    ---@type table<integer, table<integer, boolean>>
    local summaries = {}
    local writers = graph.capturedWriters or {}

    ---@param callee integer
    ---@param declaration integer
    ---@return boolean
    local function callWrites(callee, declaration)
        if writers[callee]?[declaration] == nil then
            return false
        end
        local known = summaries[callee] or {}
        summaries[callee] = known
        local writes = known[declaration]
        if writes == nil then
            local block = blocks[callee]
            writes = false
            if block and #block.exits > 0 then
                writes = true
                for _, exit in ipairs(block.exits) do
                    if overwrittenBefore(block, declaration, exit, 1) ~= 'written' then
                        writes = false
                        break
                    end
                end
            end
            known[declaration] = writes
        end
        return writes
    end

    -- 多条调用链可能汇合到同一观察点。这里只记当前块内的结论，入口仍由调用链判定。
    ---@param site VM.FlowFunctionSite
    ---@param declaration integer
    ---@return VM.FlowOverwrite
    local function siteStatus(site, declaration)
        local known = site.overwrites or {}
        site.overwrites = known
        if not known[declaration] then
            known[declaration] = overwrittenBefore(blocks[site.owner], declaration, site.point, site.order, callWrites)
        end
        return known[declaration]
    end

    local observations, creations = collectFunctionSites(ast, graph, blocks, proofs.functions, writers)
    ---@type table<integer, table<integer, boolean>>
    local entries = {}

    ---@param owner integer
    ---@param declaration integer
    ---@return boolean
    local function entryIsOverwritten(owner, declaration)
        local known = entries[declaration] or {}
        entries[declaration] = known
        if known[owner] ~= nil then
            return known[owner]
        end
        local visited, pending = { [owner] = true }, { owner }
        local foundWrite = false
        for _, callee in ipairs(pending) do
            local creation = creations[callee]
            if creation and siteStatus(creation, declaration) == 'written' then
                foundWrite = true
                goto continue
            end
            local sites = observations[callee]
            if not sites or #sites == 0 then
                known[owner] = false
                return false
            end
            for _, site in ipairs(sites) do
                local caller = site.owner
                local status = siteStatus(site, declaration)
                if status == 'initial' or status == 'entry' and caller == ast.root then
                    known[owner] = false
                    return false
                end
                if status == 'written' then
                    foundWrite = true
                elseif not visited[caller] then
                    visited[caller] = true
                    pending[#pending+1] = caller
                end
            end
            ::continue::
        end
        known[owner] = foundWrite
        return foundWrite
    end

    for owner, block in pairs(blocks) do
        for _, point in ipairs(block.reached) do
            for order, event in ipairs(point.events or {}) do
                local read = event.kind == 'read' and event.node
                if not read then
                    goto continue
                end
                local declaration = graph.definitions[read]
                local sources = graph.valueReads[read]
                if  declaration and sources and #sources > 1 and sources[1] == declaration
                and (graph.capturedWrites[declaration]
                     or graph.localOwners[declaration] == ast.root and proofs.singleDeclarations[declaration])
                and graph.declaredInitializers[declaration] == nil
                and not graph.declaredReturnSlots[declaration]
                and not graph.declaredTypes[declaration]
                and not graph.castTargets[declaration] then
                    local status = overwrittenBefore(block, declaration, point, order, callWrites)
                    if status == 'written' or status == 'entry' and graph.localOwners[declaration] == ast.root
                    and entryIsOverwritten(owner, declaration) then
                        graph.valueReads[read] = { table.unpack(sources, 2) }
                    end
                end
                ::continue::
            end
        end
    end
    applyForwardLocals(ast, graph, blocks, proofs)
end
