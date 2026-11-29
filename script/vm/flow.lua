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
---@return boolean? nonNilOnTrue
local function nonNilCondition(ast, condition, locals)
    local operator = ast.data[condition]
    if ast.kind[condition] ~= 'binary' or (operator ~= '~=' and operator ~= '==') then
        return nil
    end
    local left = ast.first[condition]
    if ast.kind[left] == 'read' and ast.kind[ast.next[left]] == 'nil' then
        local declaration = locals[ast.data[left]]
        if declaration then
            return declaration, operator == '~='
        end
    end
end

---@param facts? table<integer, true?>
---@return table<integer, true?>
local function copyFacts(facts)
    local copy = {}
    if facts then
        for declaration in pairs(facts) do
            copy[declaration] = true
        end
    end
    return copy
end

---@param joined? table<integer, true?>
---@param facts? table<integer, true?>
---@return table<integer, true?>
local function joinFacts(joined, facts)
    if not joined then
        return facts or {}
    end
    for declaration in pairs(joined) do
        if not facts?[declaration] then
            joined[declaration] = nil
        end
    end
    return joined
end

--- 为分支建立入口事实，只合并可继续执行的出口。
---@param ast LuaParser.AstSnapshot
---@param statement integer
---@param locals table<string, integer>
---@param graph VM.Graph
---@param bindBranch fun(ast: LuaParser.AstSnapshot, child: integer?, locals: table<string, integer>, graph: VM.Graph, guard?: integer): boolean
---@return boolean fallsThrough
function ls.vm.bindBranches(ast, statement, locals, graph, bindBranch)
    local firstBranch = ast.first[statement]
    local child = firstBranch
    local hasJump = hasGoto(ast, statement)
    local remaining = copyFacts(graph.nonNilLocals)
    local joined = hasJump and copyFacts(remaining) or nil
    local hasElse = false
    while child do
        local condition = ast.first[child]
        local branch = New 'VM.Graph' (ast, graph)
        branch.nonNilLocals = copyFacts(remaining)
        local declaration, nonNilOnTrue = nonNilCondition(ast, condition, locals)
        local guard
        if declaration then
            if nonNilOnTrue then
                if not hasJump then
                    guard = declaration
                elseif child == firstBranch then
                    local body = ast.next[condition]
                    if body and not hasGoto(ast, body) then
                        guard = declaration
                    end
                end
            elseif not hasJump then
                remaining[declaration] = true
            end
        end
        local fallsThrough = bindBranch(ast, condition, locals, branch, guard)
        if hasJump or fallsThrough then
            joined = joinFacts(joined, branch.nonNilLocals)
        end
        hasElse = hasElse or ast.data[child] == 'else'
        child = ast.next[child]
    end
    if not hasElse then
        joined = joinFacts(joined, remaining)
    end
    graph.nonNilLocals = joined and next(joined) and joined or nil
    return joined ~= nil
end

--- 在分支体入口登记判空事实。
---@param graph VM.Graph
---@param declaration integer
function ls.vm.assumeNonNil(graph, declaration)
    graph.nonNilLocals = graph.nonNilLocals or {}
    graph.nonNilLocals[declaration] = true
end

--- 保存局部读取点可用的判空事实。
---@param graph VM.Graph
---@param nodeId integer
---@param declaration integer
function ls.vm.recordRead(graph, nodeId, declaration)
    if graph.nonNilLocals?[declaration] then
        graph.nonNilReads[nodeId] = declaration
    end
end

--- 撤销局部写入对应的事实，并登记潜在的闭包写入。
---@param graph VM.Graph
---@param declaration integer
---@param name string
function ls.vm.invalidateWrite(graph, declaration, name)
    if graph.nonNilLocals then
        graph.nonNilLocals[declaration] = nil
    end
    if graph.outerLocals?[name] == declaration then
        graph.capturedWrites[declaration] = true
    end
end

--- 循环出口不保留入口判空事实。
---@param graph VM.Graph
function ls.vm.clearFacts(graph)
    graph.nonNilLocals = nil
end

--- 在判空事实仍有效时过滤联合类型的 nil 成员。
---@param graph VM.Graph
---@param nodeId integer
---@param value? VM.Value
---@param unionValue fun(members: VM.ValuePack): VM.Value?
---@return VM.Value?
function ls.vm.narrowRead(graph, nodeId, value, unionValue)
    local declaration = graph.nonNilReads[nodeId]
    if not declaration or graph.capturedWrites[declaration] then
        return value
    end
    local members = ls.vm.asType(value)?.members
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
