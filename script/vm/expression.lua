local constructor = require 'vm.constructor-check'
local maxConcatBytes = 4096

local aliases = { ['&&'] = 'and', ['||'] = 'or', ['!'] = 'not', ['!='] = '~=' }

local comparisons = { ['=='] = true, ['~='] = true, ['<'] = true, ['<='] = true, ['>'] = true, ['>='] = true }

local unaryOperators = {
    ['~'] = function (value) return ~value end,
    ['-'] = function (value) return -value end,
}

local binaryOperators = {
    ['+'] = function (left, right) return left + right end,
    ['-'] = function (left, right) return left - right end,
    ['*'] = function (left, right) return left * right end,
    ['/'] = function (left, right) return left / right end,
    ['//'] = function (left, right) return left // right end,
    ['%'] = function (left, right) return left % right end,
    ['^'] = function (left, right) return left ^ right end,
    ['&'] = function (left, right) return left & right end,
    ['|'] = function (left, right) return left | right end,
    ['~'] = function (left, right) return left ~ right end,
    ['<<'] = function (left, right) return left << right end,
    ['>>'] = function (left, right) return left >> right end,
    ['~>>'] = function (left, right)
        local signed = ((left & 0xFFFFFFFF) ~ 0x80000000) - 0x80000000
        return signed // (1 << (right & 31))
    end,
}

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param rightNode? integer
---@param operator string
---@param left? VM.Value
---@return VM.Value? value
---@return boolean complete
local function evaluateLogical(context, uri, ast, rightNode, operator, left)
    local filter = operator == '??' and ls.vm.filterNil or ls.vm.filterTruth
    local wantTruthy = operator == 'or'
    local kept, maySkip = filter(left, wantTruthy)
    local _, mayContinue = filter(left, not wantTruthy)
    if maySkip == nil or mayContinue == nil then
        return nil, false
    end
    if not maySkip and not mayContinue then
        return ls.vm.typeValue('never'), true
    end
    if operator == 'not' then
        if maySkip and mayContinue then
            return ls.vm.typeValue('boolean'), true
        end
        return maySkip, true
    end
    if not mayContinue then
        return kept, true
    end
    local right, complete = ls.vm.evaluateNode(context, uri, rightNode)
    if not complete or not maySkip then
        return right, complete
    end
    if ls.vm.valueType(right) == 'never' then
        return kept, true
    end
    if wantTruthy and rightNode and constructor.acceptsFallback(ast, rightNode, right, kept, context.vm.graphs[uri]) then
        return kept, true
    end
    local members = ls.vm.createUnion()
    members:add(kept)
    members:add(right)
    return members:result(), true
end

---@param name string
---@return boolean
local function numeric(name)
    return name == 'integer' or name == 'float' or name == 'number'
end

---@param context VM.Evaluation
---@param name string
---@param left? VM.Value
---@param right? VM.Value
---@return VM.Value?
local function primitiveResult(context, name, left, right)
    local value = ls.vm.typeValue(name)
    if not context.diagnostic and (ls.vm.isSpeculative(left) or ls.vm.isSpeculative(right)) then
        return ls.vm.speculate(value)
    end
    return value
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param operator string
---@param left? VM.Value
---@param right? VM.Value
---@param unary boolean
---@return VM.Value?
---@return boolean
local function operate(context, uri, operator, left, right, unary)
    local choices = ls.vm.asUnion(left) or ls.vm.asUnion(right)
    if choices then
        local values = ls.vm.createUnion()
        for _, member in choices:each() do
            local a, b = left, right
            if choices == left then
                a = member
            else
                b = member
            end
            local value, complete = operate(context, uri, operator, a, b, unary)
            if not complete then
                return nil, false
            end
            values:add(value)
        end
        return values:result(), true
    end
    if unary then
        local leftType = ls.vm.primitiveBase(left) or ls.vm.valueType(left)
        if operator == '#' then
            if leftType ~= 'string' then
                local value, matched = ls.vm.evaluateOperator(context, uri, operator, { left, n = 1 })
                if matched then
                    return value, true
                end
            end
            return ls.vm.typeValue('integer'), true
        end
        if leftType == 'imaginary' and operator == '-' then
            local abstract = ls.vm.asType(left)
            local value = ls.vm.createType('imaginary')
            value.real = abstract?.real
            value.imag = -(abstract?.imag or 0)
            return value, true
        end
        if not numeric(leftType) then
            return ls.vm.evaluateOperator(context, uri, operator, { left, n = 1 })
        end
        local resultType = operator == '~' and 'integer' or leftType
        if type(left) == 'number' then
            if operator == '~' and not math.tointeger(left) then
                return nil, false
            end
            return unaryOperators[operator](left), true
        end
        return primitiveResult(context, resultType, left), true
    end
    local leftType = ls.vm.primitiveBase(left) or ls.vm.valueType(left)
    local rightType = ls.vm.primitiveBase(right) or ls.vm.valueType(right)
    if operator == '..' then
        local function primitive(name)
            return name == 'string' or numeric(name)
        end
        if not primitive(leftType) or not primitive(rightType) then
            local value, matched = ls.vm.evaluateOperator(context, uri, operator, { left, right, n = 2 })
            if matched then
                return value, true
            end
        end
        return primitiveResult(context, 'string', left, right), true
    end
    if not numeric(leftType) or not numeric(rightType) then
        return ls.vm.evaluateOperator(context, uri, operator, { left, right, n = 2 })
    end
    local bitwise = operator == '&' or operator == '|' or operator == '~' or operator == '<<' or operator == '>>' or operator == '~>>'
    local resultType = 'integer'
    if not bitwise then
        if operator == '/' or operator == '^' or leftType == 'float' or rightType == 'float' then
            resultType = 'float'
        elseif leftType == 'number' or rightType == 'number' then
            resultType = 'number'
        end
    end
    if type(left) == 'number' and type(right) == 'number' then
        if bitwise and (not math.tointeger(left) or not math.tointeger(right)) then
            return nil, false
        end
        if  (operator == '//' or operator == '%')
        and math.type(left) == 'integer'
        and math.type(right) == 'integer'
        and right == 0 then
            return nil, false
        end
        return binaryOperators[operator](left, right), true
    end
    return primitiveResult(context, resultType, left, right), true
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param left integer
---@param right? integer
---@return VM.Value?
---@return boolean
local function evaluateComparison(context, uri, left, right)
    if not right then return nil, false end
    local recursion = context.recursionCount
    for i = 1, 2 do
        local value, complete = ls.vm.evaluateNode(context, uri, i == 1 and left or right)
        if complete then
            local abstract = ls.vm.asType(value)
            if abstract?.aliases then
                value, complete = ls.vm.expandAliases(value)
                if not complete then return nil, false end
                abstract = ls.vm.asType(value)
            end
            if abstract?.type == 'never' then return abstract, true end
        elseif recursion ~= context.recursionCount then
            return nil, false
        end
    end
    return ls.vm.typeValue('boolean'), true
end

--- 求值括号及一元、二元表达式。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param kind string
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateOperation(context, uri, ast, nodeId, kind)
    local operator = ast.data[nodeId]
    local child = ast.first[nodeId]
    if kind == 'assignment-operator' then
        operator = operator:sub(1, -2)
        child = ast.next[nodeId]
        if not child or not ast.next[child] then return nil, false end
    end
    if not child or ast.incompleteOperations?[nodeId] then return nil, false end
    operator = aliases[operator] or operator
    if comparisons[operator] then
        return evaluateComparison(context, uri, child, ast.next[child])
    end
    local recursion = context.recursionCount
    local left, complete = ls.vm.evaluateNode(context, uri, child)
    if not complete then
        if operator == 'not' and recursion == context.recursionCount then return ls.vm.typeValue('boolean'), true end
        return nil, false
    end
    if kind == 'paren' then
        return left, true
    end
    if kind == 'ternary' then
        local yes = ast.next[child]
        local no = ast.next[yes]
        local _, takeYes = ls.vm.filterTruth(left, true)
        local _, takeNo = ls.vm.filterTruth(left, false)
        if takeYes == nil or takeNo == nil then return nil, false end
        if not takeYes and not takeNo then return ls.vm.typeValue('never'), true end
        if not takeYes then return ls.vm.evaluateNode(context, uri, no) end
        if not takeNo then return ls.vm.evaluateNode(context, uri, yes) end
        local a, aComplete = ls.vm.evaluateNode(context, uri, yes)
        local b, bComplete = ls.vm.evaluateNode(context, uri, no)
        if not aComplete or not bComplete then return nil, false end
        local members = ls.vm.createUnion()
        members:add(a)
        members:add(b)
        return members:result(), true
    end
    if operator == 'and' or operator == 'or' or operator == 'not' or operator == '??' then
        return evaluateLogical(context, uri, ast, ast.next[child], operator, left)
    end
    left, complete = ls.vm.expandAliases(left)
    if not complete then
        return nil, false
    end
    if kind == 'unary' then
        if operator == '-' and ast.kind[child] == 'integer' and ast.numberSuffixes[child] then
            return left, true
        end
        return operate(context, uri, operator, left, nil, true)
    end
    local rightNode = ast.next[child]
    local right, rightComplete = ls.vm.evaluateNode(context, uri, rightNode)
    if not rightComplete then
        return nil, false
    end
    right, rightComplete = ls.vm.expandAliases(right)
    if not rightComplete then
        return nil, false
    end
    if operator == '..' and type(left) == 'string' and type(right) == 'string'
    and #left + #right <= maxConcatBytes then
        return left .. right, true
    end
    return operate(context, uri, operator, left, right, false)
end
