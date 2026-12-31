local cycle = require 'vm.local-cycle'

local arithmetic = { ['+'] = true, ['-'] = true, ['*'] = true }

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding integer
---@param expr integer
---@param text boolean
---@param operands integer[]
---@return integer?
local function previousRead(ast, graph, binding, expr, text, operands)
    for _ = 1, 8 do
        if ast.incompleteOperations?[expr] or #operands >= 32 then return nil end
        local op = ast.data[expr]
        local left
        if ast.kind[expr] == 'assignment-operator' then
            op = op:sub(1, -2)
            left = ast.next[expr]
        elseif ast.kind[expr] == 'binary' then
            left = ast.first[expr]
        end
        if not left or text and op ~= '..' or not text and not arithmetic[op] then return nil end
        local right = ast.next[left]
        if not right then return nil end
        left = cycle.unwrap(ast, left)
        right = cycle.unwrap(ast, right)
        if op ~= '-' and ast.kind[right] == 'read' and graph.definitions[right] == binding then
            left, right = right, left
        end
        operands[#operands+1] = right
        if ast.kind[left] == 'read' then
            if graph.definitions[left] ~= binding or graph.assumedReads?[left] then return nil end
            return left
        end
        expr = left
    end
    return nil
end

---@param value? VM.Value
---@param text boolean
---@return string?
local function operandKind(value, text)
    local members = ls.vm.asUnion(value)
    if members then
        if members.n == 0 or members.n > 8 then return nil end
        local kind = 'integer'
        for _, member in members:each() do
            local part = operandKind(member, text)
            if not part then return nil end
            if part ~= 'integer' then kind = part end
        end
        return kind
    end
    if ls.vm.asType(value)?.classes then return nil end
    local name = ls.vm.valueType(value)
    if name == 'integer' then return 'integer' end
    if name == 'float' or name == 'number' then return 'number' end
    if text and name == 'string' then return 'string' end
    return nil
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@param text boolean
---@return boolean
local function broadOperand(context, uri, ast, graph, node, text)
    if ast.kind[node] == 'binary' and ast.data[node] == 'or' then
        local left = ast.first[node]
        if not left or ast.incompleteOperations?[node] then return false end
        local other = ast.next[left]
        if not other then return false end
        other = cycle.unwrap(ast, other)
        local kind = ast.kind[other]
        if ast.numberSuffixes[other] or kind ~= 'integer' and kind ~= 'float'
        and not (text and kind == 'string') then return false end
        node = cycle.unwrap(ast, left)
    end
    local field = ast.kind[node] == 'field'
    local owner = field and ast.first[node] or node
    if ast.kind[owner] ~= 'read' then return false end
    local binding = graph.definitions[owner]
    if not binding or graph.reassignedLocals[binding] or graph.capturedWrites[binding] then return false end
    if field then
        local key = ls.vm.getFixedFieldKey(ast, owner)
        if type(key) ~= 'string' or key == '' then return false end
        local member, known = ls.vm.evaluateNode(context, uri, node)
        if known and ls.vm.asType(member)?.type ~= 'any' then return false end
    end
    local value, ready = ls.vm.evaluateNode(context, uri, owner)
    if not ready then return false end
    local base = ls.vm.asType(value)
    if base?.type == 'any' then return true end
    return field and ls.vm.isBroadTable(base) and not base?.aliases and not base?.exportRecord
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@param budget integer
---@return integer
local function operandBudget(ast, graph, node, budget)
    if budget == 0 then return -1 end
    local kind = ast.kind[node]
    if kind == 'method' or kind == 'safe-method' then
        local first = ast.next[node]
        if first and ast.next[first] and not graph.definitions[ast.first[node]] then return -1 end
    end
    budget = budget - 1
    local child = ast.first[node]
    while child do
        budget = operandBudget(ast, graph, child, budget)
        if budget < 0 then return -1 end
        child = ast.next[child]
    end
    return budget
end

--- 从初值明确、更新方向一致的局部循环中推测累加、累乘和拼接结果。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding integer
---@param sources integer[]
---@return VM.Value?
local function accumulator(context, uri, ast, graph, binding, sources)
    local first = graph.declaredInitializers[binding]
    if type(first) ~= 'number' then return nil end
    first = cycle.unwrap(ast, first)
    local seed = ast.kind[first]
    local text = seed ~= 'integer' and seed ~= 'float'
    local checkInitial = text and seed ~= 'string'
    local operands = {}
    ---@param expr integer
    ---@return boolean initial
    ---@return integer? read
    local function classify(expr)
        if checkInitial and expr == first then return true end
        if ast.kind[expr] == (text and 'string' or seed) and not ast.numberSuffixes[expr] then return true end
        return false, previousRead(ast, graph, binding, expr, text, operands)
    end
    if not cycle.matches(ast, graph, binding, sources, classify) then return nil end
    for _, node in ipairs(operands) do
        if operandBudget(ast, graph, node, 16) < 0 then return nil end
    end
    local recursion = context.recursionCount
    if checkInitial then
        if operandBudget(ast, graph, first, 16) < 0 then return nil end
        local value, ready = ls.vm.evaluateNode(context, uri, first)
        if not ready then return nil end
        value, ready = ls.vm.expandAliases(value)
        if not ready or recursion ~= context.recursionCount or ls.vm.isSpeculative(value)
        or ls.vm.asType(value)?.classes or ls.vm.valueType(value) ~= 'string' then return nil end
    end
    local kind = text and 'string' or seed == 'integer' and 'integer' or 'number'
    for _, node in ipairs(operands) do
        local value, ready = ls.vm.evaluateNode(context, uri, node)
        if recursion ~= context.recursionCount then return nil end
        if ready then
            value, ready = ls.vm.expandAliases(value)
            if not ready then return nil end
        end
        local other = ready and operandKind(value, text)
        if not other then
            if not broadOperand(context, uri, ast, graph, node, text) then return nil end
            other = 'number'
        end
        if recursion ~= context.recursionCount then return nil end
        if not text and other ~= 'integer' then kind = 'number' end
    end
    return ls.vm.speculate(ls.vm.typeValue(kind))
end

return accumulator
