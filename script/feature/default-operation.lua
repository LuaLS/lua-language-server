local operators = ls.util.arrayToHash { '+', '-', '*', '/', '//', '^', '<<', '>>', '&', '|', '~', '..' }
local literals = ls.util.arrayToHash { 'integer', 'float', 'boolean', 'string', 'table' }

--- 返回优先于 or 结合的运算节点，主动提示时排除字面量运算和逻辑组合。
---@param ast LuaParser.Ast
---@param node integer
---@param warn? boolean
---@return integer?
return function (ast, node, warn)
    local left = ast.first[node]
    local right = ast.next[left]
    if not right then
        return nil
    end
    local a, b = ast.kind[left], ast.kind[right]
    if a == 'binary' and operators[ast.data[left]] and literals[b] then
        local operand = ast.next[ast.first[left]]
        if operand and not (warn and literals[ast.kind[operand]]) then
            return left
        end
    elseif b == 'binary' and operators[ast.data[right]] and literals[ast.kind[ast.first[right]]]
    and not (warn and (a == 'binary' or a == 'unary')) then
        return right
    end
end
