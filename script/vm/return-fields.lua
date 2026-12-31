local M = {}

---@alias VM.ReturnFields table<string, true|VM.TableArgument[]>

--- 在所有可达的非空返回路径上保留共同的一级字段检查。
---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param common? VM.ReturnFields|false
---@param nonNil integer
---@param nilBit integer
---@return VM.ReturnFields|false|nil
function M.collect(build, point, common, nonNil, nilBit)
    local ast, graph = build.ast, build.graph
    local value = ast.first[point.node]
    if not value or ast.kind[value] == 'nil' then return common end
    if ast.next[value] then return false end
    while ast.kind[value] == 'paren' do value = ast.first[value] end
    local binding = graph.definitions[value]
    if ast.kind[value] ~= 'read' or not binding or graph.capturedWrites[binding] then return false end
    local fields = build.fields[binding]
    local facts = point.facts
    if not fields or not facts then return false end
    local result
    for key, subject in pairs(fields) do
        local fact = facts[subject]
        if type(key) == 'string' and (not common or common[key])
        and fact and fact & nilBit == 0 and fact & nonNil ~= 0 then
            result = result or {}
            result[key] = true
        end
    end
    return result or false
end

---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param node integer
---@return boolean
local function guaranteed(vm, uri, graph, node)
    local ast = assert(vm.files[uri])
    if ast.kind[node] ~= 'field' and ast.kind[node] ~= 'method' then return false end
    local receiver = ast.first[node]
    if ast.kind[receiver] ~= 'read' or graph.fieldWritesByNode[node] then return false end
    local key = ls.vm.getFixedFieldKey(ast, receiver)
    if type(key) ~= 'string' then return false end
    local origin = ls.vm.callResultOrigin(ast, graph, receiver)
    if not origin or graph.localOwners[origin] ~= graph.fieldReadScopes[node] then return false end
    local call = graph.declaredInitializers[origin]
    if not call then return false end
    while ast.kind[call] == 'paren' do call = ast.first[call] end
    local pack, ready = vm:evaluateReturns(uri, call)
    if not ready then return false end
    local signature = pack?.signature
    local source = signature?.uri
    local fn = signature?.node
    if not source or not fn or vm.files[source]?.kind[fn] ~= 'function' then return false end
    vm:observeFile(uri, source)
    local flow = vm:getNodeGraph(source, fn)?.returnFlows[fn]
    local proof = flow?.nonNilFields?[key]
    if not proof or proof ~= true and ls.vm.argumentMutated(vm, source, proof) then return false end
    for _, candidate in ipairs(graph.fieldReadWrites[node] or {}) do
        local write = candidate.write
        local base = write.receiver or ast.first[write.target]
        local name = ls.vm.getFixedFieldKey(ast, base)
        if (write.effect or name == nil or name == key)
        and ls.vm.callResultOrigin(ast, graph, base) == origin then
            return false
        end
    end
    return true
end

--- 仅从当前调用结果的普通字段读取中移除已排除的空值。
---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param node integer
---@param members VM.Union
---@return VM.Value?
function M.narrow(vm, uri, graph, node, members)
    for index = 1, members.n do
        if ls.vm.isNilMember(members[index]) then
            if not guaranteed(vm, uri, graph, node) then break end
            local present, matches = ls.vm.filterNil(members, false)
            if matches then return present end
            break
        end
    end
    return members
end

return M
