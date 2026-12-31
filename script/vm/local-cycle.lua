local API = {}

--- 跳过循环初值和更新表达式的外层括号。
---@param ast LuaParser.Ast
---@param node integer
---@return integer
function API.unwrap(ast, node)
    while ast.kind[node] == 'paren' do
        local inner = ast.first[node]
        if not inner then break end
        node = inner
    end
    return node
end

--- 核对读点的全部可达写入，要求同时存在有效初值和返回同一绑定的循环路径。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding integer
---@param sources integer[]
---@param classify fun(expr: integer): (boolean, integer?)
---@return boolean
function API.matches(ast, graph, binding, sources, classify)
    if #sources > 32 or graph.capturedWrites[binding] or graph.castTargets[binding] then return false end
    local visiting = {}
    local seed, cycle = false, false
    local budget = 32
    ---@param writes integer[]
    ---@return boolean
    local function visit(writes)
        budget = budget - #writes
        if budget < 0 then return false end
        for _, source in ipairs(writes) do
            if visiting[source] then
                cycle = true
            elseif visiting[source] == nil then
                local expr = graph.declaredInitializers[source]
                if type(expr) ~= 'number' or graph.declaredTypes[source] then return false end
                local initial, read = classify(API.unwrap(ast, expr))
                if initial then
                    seed = true
                else
                    local incoming = read and graph.valueReads[read]
                    if not incoming or not incoming[1] then return false end
                    visiting[source] = true
                    if not visit(incoming) then return false end
                end
                visiting[source] = false
            end
        end
        return true
    end
    return visit(sources) and seed and cycle
end

return API
