local masks = require 'vm.flow-mask'

---@alias VM.NilPair { left: integer, right: integer, remaining: integer }
---@alias VM.NilPairFacts table<integer, table<integer, integer>>

local allPairs = 0xF
local leftNil = 0x3
local rightNil = 0x5

local function unwrap(ast, node)
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    return node
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@return integer?
---@return boolean?
local function nilTest(ast, graph, node)
    node = unwrap(ast, node)
    if ast.kind[node] ~= 'binary' then return nil end
    local op = ast.data[node]
    if op ~= '==' and op ~= '~=' and op ~= '!=' then return nil end
    local first = ast.first[node]
    local a, b = unwrap(ast, first), unwrap(ast, ast.next[first])
    if ast.kind[a] == 'nil' then a, b = b, a end
    if ast.kind[a] ~= 'read' or ast.kind[b] ~= 'nil' then return nil end
    local binding = graph.definitions[a]
    if not binding or graph.capturedWrites[binding] then return nil end
    return binding, op == '=='
end

local function forced(remaining, whenNil)
    if remaining & whenNil == 0 then return masks.nonNil end
    if remaining & ~whenNil == 0 then return masks.nilBit end
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param condition integer
---@param previous? VM.NilPair
---@return VM.NilPair?
local function exclude(ast, graph, condition, previous)
    local node = unwrap(ast, condition)
    if ast.kind[node] ~= 'binary' or ast.data[node] ~= 'and' and ast.data[node] ~= '&&' then return nil end
    local first = ast.first[node]
    if not first then return nil end
    local second = ast.next[first]
    if not second or ast.next[second] then return nil end
    local a, nilA = nilTest(ast, graph, first)
    if not a then return nil end
    local b, nilB = nilTest(ast, graph, second)
    if not b or a == b then return nil end
    if b < a then a, b, nilA, nilB = b, a, nilB, nilA end
    if not previous or previous.left ~= a or previous.right ~= b then
        previous = { left = a, right = b, remaining = allPairs }
    end
    local matched = (nilA and leftNil or ~leftNil) & (nilB and rightNil or ~rightNil)
    previous.remaining = previous.remaining & ~matched
    if previous.remaining ~= 0 then return previous end
end

--- 记录连续判空失败后两个局部绑定各自仍可能的状态。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param statement integer
---@param previous? VM.NilPair
---@param facts? VM.NilPairFacts
---@return VM.NilPair?
---@return VM.NilPairFacts?
local function collect(ast, graph, statement, previous, facts)
    local branch = ast.first[statement]
    if not previous and not ast.next[branch] and ast.kind[ast.next[statement]] ~= 'if' then
        return nil, facts
    end
    local exits = true
    while branch do
        local condition = ast.first[branch]
        previous = exclude(ast, graph, condition, previous)
        if previous then
            local left = forced(previous.remaining, leftNil)
            local right = forced(previous.remaining, rightNil)
            if left or right then
                facts = facts or {}
                facts[condition] = { [previous.left] = left, [previous.right] = right }
            end
        end
        local body = ast.next[condition]
        if ast.kind[ast.first[body]] ~= 'return' then exits = false end
        branch = ast.next[branch]
    end
    if not exits then previous = nil end
    return previous, facts
end

return collect
