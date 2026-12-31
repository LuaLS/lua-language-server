local cycle = require 'vm.local-cycle'
local unwrap = cycle.unwrap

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
    if not sources[2] then return false end
    local first = graph.declaredInitializers[sources[1]]
    if type(first) ~= 'number' then return false end
    local kind = ast.kind[first]
    if kind ~= 'integer' and kind ~= 'binary' and kind ~= 'assignment-operator'
    and kind ~= 'unary' and kind ~= 'paren' then return false end
    ---@param expr integer
    ---@return boolean initial
    ---@return integer? read
    local function classify(expr)
        if integerLiteral(ast, expr) then
            if minimum and (ast.kind[expr] ~= 'integer' or ast.data[expr] < minimum) then return false end
            return true
        end
        return false, counterRead(ast, graph, binding, expr, minimum ~= nil)
    end
    return cycle.matches(ast, graph, binding, sources, classify)
end

return integerCounter
