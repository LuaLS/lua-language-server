local API = {}

---@param ast LuaParser.AstSnapshot
---@param node integer
---@return boolean
local function hasGoto(ast, node)
    if ast.kind[node] == 'goto' then
        return true
    end
    if ast.kind[node] == 'function' then
        return false
    end
    local child = ast.first[node]
    while child do
        if hasGoto(ast, child) then
            return true
        end
        child = ast.next[child]
    end
    return false
end

---@param ast LuaParser.AstSnapshot
---@param condition? integer
---@param locals table<string, integer>
---@return integer?
local function nonNilCondition(ast, condition, locals)
    if ast.kind[condition] ~= 'binary' or ast.data[condition] ~= '~=' then
        return nil
    end
    local left = ast.first[condition]
    if ast.kind[left] == 'read' and ast.kind[ast.next[left]] == 'nil' then
        local declaration = locals[ast.data[left]]
        local body = ast.next[condition]
        if declaration and body and not hasGoto(ast, body) then
            return declaration
        end
    end
end

--- 为分支建立入口事实并在遍历后撤销可能失效的事实。
---@param ast LuaParser.AstSnapshot
---@param firstBranch? integer
---@param locals table<string, integer>
---@param graph VM.Snapshot.Graph
---@param isolate fun(graph: VM.Snapshot.Graph): VM.Snapshot.Graph
---@param bindBranch fun(ast: LuaParser.AstSnapshot, child: integer?, locals: table<string, integer>, graph: VM.Snapshot.Graph, guard?: integer)
function API.bindBranches(ast, firstBranch, locals, graph, isolate, bindBranch)
    local child = firstBranch
    local invalidated = {}
    while child do
        local condition = ast.first[child]
        local branch = isolate(graph)
        if graph.nonNilLocals then
            branch.nonNilLocals = {}
            for declaration in pairs(graph.nonNilLocals) do
                branch.nonNilLocals[declaration] = true
            end
        end
        local guard = child == firstBranch and nonNilCondition(ast, condition, locals) or nil
        bindBranch(ast, condition, locals, branch, guard)
        if graph.nonNilLocals then
            for declaration in pairs(graph.nonNilLocals) do
                if not branch.nonNilLocals?[declaration] then
                    invalidated[declaration] = true
                end
            end
        end
        child = ast.next[child]
    end
    for declaration in pairs(invalidated) do
        graph.nonNilLocals[declaration] = nil
    end
end

--- 在分支体入口登记判空事实。
---@param graph VM.Snapshot.Graph
---@param declaration integer
function API.assumeNonNil(graph, declaration)
    graph.nonNilLocals = graph.nonNilLocals or {}
    graph.nonNilLocals[declaration] = true
end

--- 保存局部读取点可用的判空事实。
---@param graph VM.Snapshot.Graph
---@param nodeId integer
---@param declaration integer
function API.recordRead(graph, nodeId, declaration)
    if graph.nonNilLocals?[declaration] then
        graph.nonNilReads[nodeId] = declaration
    end
end

--- 撤销局部写入对应的事实，并登记潜在的闭包写入。
---@param graph VM.Snapshot.Graph
---@param declaration integer
---@param name string
function API.invalidateWrite(graph, declaration, name)
    if graph.nonNilLocals then
        graph.nonNilLocals[declaration] = nil
    end
    if graph.outerLocals?[name] == declaration then
        graph.capturedWrites[declaration] = true
    end
end

--- 循环出口不保留入口判空事实。
---@param graph VM.Snapshot.Graph
function API.clearFacts(graph)
    graph.nonNilLocals = nil
end

--- 在判空事实仍有效时过滤联合类型的 nil 成员。
---@param graph VM.Snapshot.Graph
---@param nodeId integer
---@param value? VM.Snapshot.Value
---@param abstractType table
---@param unionValue fun(members: VM.Snapshot.ValuePack): VM.Snapshot.Value?
---@return VM.Snapshot.Value?
function API.narrowRead(graph, nodeId, value, abstractType, unionValue)
    local declaration = graph.nonNilReads[nodeId]
    if not declaration or graph.capturedWrites[declaration] then
        return value
    end
    local members = type(value) == 'table'
        and getmetatable(value) == abstractType
        and value.members
    if not members then
        return value
    end
    local retained = { n = 0 }
    for index = 1, members.n do
        local member = members[index]
        if member ~= nil then
            retained.n = retained.n + 1
            retained[retained.n] = member
        end
    end
    if retained.n == 0 or retained.n == members.n then
        return value
    end
    return unionValue(retained)
end

return API
