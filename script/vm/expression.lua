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
}

---@param context VM.Evaluation
---@param uri Uri
---@param rightNode? integer
---@param operator string
---@param left? VM.Value
---@return VM.Value? value
---@return boolean complete
local function evaluateLogical(context, uri, rightNode, operator, left)
    local wantTruthy = operator == 'or'
    local kept, maySkip = ls.vm.filterTruth(left, wantTruthy)
    local _, mayContinue = ls.vm.filterTruth(left, not wantTruthy)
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
    local members = ls.vm.createUnion()
    members:add(kept)
    members:add(right)
    return members:result(), true
end

--- 求值括号及一元、二元表达式。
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
    local left, complete = ls.vm.evaluateNode(context, uri, child)
    if not complete then
        return nil, false
    end
    if kind == 'paren' then
        return left, true
    end
    if operator == 'and' or operator == 'or' or operator == 'not' then
        return evaluateLogical(context, uri, ast.next[child], operator, left)
    end
    if kind == 'unary' then
        if operator == '#' then
            return ls.vm.typeValue('integer'), true
        end
        left, complete = ls.vm.expandAliases(left)
        if not complete then
            return nil, false
        end
        local leftType = ls.vm.valueType(left)
        if leftType == 'imaginary' and operator == '-' then
            local abstract = ls.vm.asType(left)
            local value = ls.vm.createType('imaginary')
            value.real = abstract?.real
            value.imag = -(abstract?.imag or 0)
            return value, true
        end
        if leftType ~= 'integer' and leftType ~= 'float' then
            return nil, false
        end
        local resultType = operator == '~' and 'integer' or leftType
        if type(left) == 'number' then
            if operator == '~' and not math.tointeger(left) then
                return nil, false
            end
            return unaryOperators[operator](left), true
        end
        return ls.vm.typeValue(resultType), true
    end
    local rightNode = ast.next[child]
    local right, rightComplete = ls.vm.evaluateNode(context, uri, rightNode)
    if not rightComplete then
        return nil, false
    end
    if  operator == '=='
    or  operator == '~='
    or  operator == '<'
    or  operator == '<='
    or  operator == '>'
    or  operator == '>=' then
        return ls.vm.typeValue('boolean'), true
    end
    if operator == '..' then
        return ls.vm.typeValue('string'), true
    end
    left, complete = ls.vm.expandAliases(left)
    right, rightComplete = ls.vm.expandAliases(right)
    if not complete or not rightComplete then
        return nil, false
    end
    local leftType = ls.vm.valueType(left)
    local rightType = ls.vm.valueType(right)
    if (leftType ~= 'integer' and leftType ~= 'float') or (rightType ~= 'integer' and rightType ~= 'float') then
        return nil, false
    end
    local bitwise = operator == '&' or operator == '|' or operator == '~' or operator == '<<' or operator == '>>'
    local resultType = (operator == '/' or operator == '^' or not bitwise and (leftType == 'float' or rightType == 'float')) and 'float' or 'integer'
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
    return ls.vm.typeValue(resultType), true
end
