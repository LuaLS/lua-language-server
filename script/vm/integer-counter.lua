---@param ast LuaParser.Ast
---@param node integer
---@return integer
local function unwrap(ast, node)
    while ast.kind[node] == 'paren' do
        local inner = ast.first[node]
        if not inner then break end
        node = inner
    end
    return node
end

---@param ast LuaParser.Ast
---@param node integer
---@return boolean
local function integerLiteral(ast, node)
    node = unwrap(ast, node)
    if ast.kind[node] == 'unary' and ast.data[node] == '-' then
        local child = ast.first[node]
        if not child or ast.incompleteOperations?[node] then return false end
        node = unwrap(ast, child)
    end
    return ast.kind[node] == 'integer' and not ast.numberSuffixes[node]
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding integer
---@param expr integer
---@param ascending? boolean
---@return integer?
local function counterRead(ast, graph, binding, expr, ascending)
    if ast.incompleteOperations?[expr] then return nil end
    local op = ast.data[expr]
    local read
    if ast.kind[expr] == 'assignment-operator' and (op == '+=' or op == '-=') then
        read = ast.next[expr]
    elseif ast.kind[expr] == 'binary' and (op == '+' or op == '-') then
        read = ast.first[expr]
    end
    if not read then return nil end
    local step = ast.next[read]
    if not step then return nil end
    if op == '+' and integerLiteral(ast, read) then read, step = step, read end
    if ascending and (op ~= '+' and op ~= '+=' or ast.data[unwrap(ast, step)] ~= 1) then return nil end
    read = unwrap(ast, read)
    if ast.kind[read] ~= 'read' or graph.definitions[read] ~= binding
    or graph.assumedReads?[read] or not integerLiteral(ast, step) then return nil end
    return read
end

--- 仅当可达写入闭合为整数初值和同一局部的整数增减时，合并循环回边。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding integer
---@param sources integer[]
---@param minimum? integer
---@return boolean
local function integerCounter(ast, graph, binding, sources, minimum)
    if not sources[2] or #sources > 32 or graph.capturedWrites[binding] or graph.castTargets[binding] then return false end
    local first = graph.declaredInitializers[sources[1]]
    if type(first) ~= 'number' then return false end
    local kind = ast.kind[first]
    if kind ~= 'integer' and kind ~= 'binary' and kind ~= 'assignment-operator'
    and kind ~= 'unary' and kind ~= 'paren' then return false end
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
                expr = unwrap(ast, expr)
                if integerLiteral(ast, expr) then
                    if minimum and (ast.kind[expr] ~= 'integer' or ast.data[expr] < minimum) then return false end
                    seed = true
                else
                    local read = counterRead(ast, graph, binding, expr, minimum ~= nil)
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

return integerCounter
