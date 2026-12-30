---@alias VM.MutationPath { root: integer|string, parent?: VM.MutationPath, children?: table<VM.FlowKey, VM.MutationPath>, calls?: table<VM.FlowEvent, VM.TableArgument[]> }
---@alias VM.MutationPaths table<integer|string, VM.MutationPath>

local function unwrap(ast, node)
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    return node
end

---@param build VM.FlowBuild
---@param paths VM.MutationPaths
---@param node integer
---@param create? boolean
---@param depth? integer
---@return VM.MutationPath?
local function pathOf(build, paths, node, create, depth)
    local ast, graph = build.ast, build.graph
    node = unwrap(ast, node)
    depth = (depth or 0) + 1
    if depth > 12 then return nil end
    if ast.kind[node] == 'field' then
        local receiver = assert(ast.first[node])
        local key = ls.vm.getFixedFieldKey(ast, receiver)
        if key == nil then return nil end
        local parent = pathOf(build, paths, receiver, create, depth)
        if not parent then return nil end
        local path = parent.children?[key]
        if create and not path then
            path = { root = parent.root, parent = parent }
            parent.children = parent.children or {}
            parent.children[key] = path
        end
        return path
    end
    if ast.kind[node] ~= 'read' then return nil end
    local root = graph.definitions[node]
    if root and not graph.reassignedLocals[root] and not graph.capturedWrites[root] then
        local init = graph.declaredInitializers[root]
        if init then
            local origin = unwrap(ast, init)
            local binding = graph.definitions[origin]
            if binding and not graph.reassignedLocals[binding] and not graph.capturedWrites[binding] then
                return pathOf(build, paths, origin, create, depth)
            end
        end
    end
    local key = root or graph.environments[node] == true and ast.data[node]
    if not key then return nil end
    if create and not paths[key] then paths[key] = { root = key } end
    return paths[key]
end

local function record(build, paths, event, callee, node, position)
    local path = pathOf(build, paths, node, true)
    if not path then return end
    local calls = path.calls or {}
    local slots = calls[event] or {}
    slots[#slots+1] = { callee = callee, position = position }
    calls[event] = slots
    path.calls = calls
end

local function checked(build, paths, subject, path, key, array)
    if type(subject) ~= 'table' then return false end
    if subject.arrayKeys then
        if subject.arrayBound and subject.arrayBound.node ~= array then return false end
        if subject.arrayFlag and subject.arrayFlag ~= array then return false end
        return (array or key == 1) and pathOf(build, paths, subject.key) == path
    end
    subject = subject.subject or subject.assertedField or subject
    return key ~= nil and type(subject) == 'table' and subject.key == key
       and not path.parent and (subject.global or subject.root) == path.root
end

local function overwritten(build, paths, event, path, key)
    if event.kind == 'write' then return event.declaration == path.root end
    if event.kind ~= 'field-write' or not event.write or event.write.effect then return false end
    local target = event.write.target
    if build.ast.kind[target] == 'read' then return event.key == path.root end
    local receiver = build.ast.first[target]
    if key ~= nil and event.key == key and pathOf(build, paths, receiver) == path then return true end
    if not path.parent then return false end
    local written = pathOf(build, paths, target)
    while path do
        if path == written then return true end
        path = path.parent
    end
    return false
end

---@param build VM.FlowBuild
---@param paths VM.MutationPaths
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param point VM.FlowPoint
---@param order integer
---@param path VM.MutationPath
---@param key? VM.FlowKey
---@param array? true|integer
---@return VM.TableArgument[]?
local function previousCalls(build, paths, predecessors, point, order, path, key, array)
    local calls = path.calls
    if not calls then return nil end
    local pending = { point }
    local visited = { [point] = true }
    local result
    while #pending > 0 do
        local current = table.remove(pending)
        local events = current.events
        if events then
            for i = current == point and order - 1 or #events, 1, -1 do
                local event = events[i]
                if overwritten(build, paths, event, path, key) then goto continue end
                if calls[event] then
                    result = result or {}
                    for _, slot in ipairs(calls[event]) do result[#result+1] = slot end
                end
            end
        end
        for _, previous in ipairs(predecessors[current] or {}) do
            if visited[previous] then goto nextPoint end
            if previous.assertions then
                for subject in pairs(previous.assertions) do
                    if type(subject) == 'table' and not subject.call and checked(build, paths, subject, path, key, array) then
                        goto nextPoint
                    end
                end
            end
            for _, edge in ipairs(previous.edges) do
                if edge.target == current and not checked(build, paths, edge.subject, path, key, array) then
                    pending[#pending+1] = previous
                    visited[previous] = true
                    break
                end
            end
            ::nextPoint::
        end
        ::continue::
    end
    return result
end

--- 只保存读点可达的实参位置，实际重载和属性留到求值时确认。
---@param build VM.FlowBuild
---@param reached VM.FlowPoint[]
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param returned? VM.ReturnFields
local function collect(build, reached, predecessors, returned)
    local ast, reads = build.ast, build.graph.flowReads
    local paths = {}
    for _, point in ipairs(reached) do
        if not point.firstCall then goto continue end
        local events = assert(point.events)
        for i = point.firstCall, #events do
            local event = events[i]
            if event.kind ~= 'call' or not event.node then goto skip end
            local callee = assert(ast.first[event.node])
            local method = ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method'
            if method then record(build, paths, event, callee, ast.first[callee], 1) end
            local arg, slot = ast.next[callee], method and 2 or 1
            while arg do
                record(build, paths, event, callee, arg, slot)
                arg, slot = ast.next[arg], slot + 1
            end
            ::skip::
        end
        ::continue::
    end
    if not next(paths) then return end
    for _, point in ipairs(reached) do
        for order, node in ls.vm.nextFlowRead, point, 0 do
            if not node then break end
            local read = reads[node]
            if returned and ast.kind[point.node] == 'return' and ast.kind[node] == 'read' then
                local path = pathOf(build, paths, node)
                if path and path.calls then
                    for key, proof in pairs(returned) do
                        local changes = previousCalls(build, paths, predecessors, point, order, path, key)
                        if changes then
                            if proof ~= true then
                                for _, change in ipairs(proof) do changes[#changes+1] = change end
                            end
                            returned[key] = changes
                        end
                    end
                end
            end
            if read and (read.fieldComparisons or read.fieldFacts) then
                local path = pathOf(build, paths, node)
                if path and path.calls then
                    for _, fact in ipairs(read.fieldComparisons or {}) do
                        read.receiverMutations = previousCalls(build, paths, predecessors, point, order, path, fact.key)
                        if read.receiverMutations then break end
                    end
                    if not read.receiverMutations then
                        for _, fact in ipairs(read.fieldFacts or {}) do
                            if fact.directRead then
                                read.receiverMutations = previousCalls(build, paths, predecessors, point, order, path, fact.key)
                                if read.receiverMutations then break end
                            end
                        end
                    end
                end
            end
            if read and read.nonEmpty then
                local path = pathOf(build, paths, node)
                if path then
                    read.arrayMutations = previousCalls(build, paths, predecessors, point, order, path, nil, read.nonEmpty)
                end
            end
            if ast.kind[node] ~= 'field' and ast.kind[node] ~= 'safe-field' then goto continue end
            local receiver = assert(ast.first[node])
            local key = ls.vm.getFixedFieldKey(ast, receiver)
            if not read and type(key) == 'string' and ast.kind[receiver] ~= 'read' then goto continue end
            local target = pathOf(build, paths, receiver)
            if target and target.calls then
                if not read and type(key) == 'string'
                and not ls.vm.callResultOrigin(ast, build.graph, receiver) then goto continue end
                local proof = read?.firstElement or read?.arrayBound?.node
                local changes = previousCalls(build, paths, predecessors, point, order, target, key, proof)
                if changes then
                    read = read or {}
                    read.mutations = changes
                    reads[node] = read
                end
            end
            ::continue::
        end
    end
end

return collect
