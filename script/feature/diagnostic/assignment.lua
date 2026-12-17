local M = {}

--- 拆分声明或赋值语句的目标与值序列。
---@param ast LuaParser.Ast
---@param statement integer
---@return integer[] targets
---@return integer[] values
function M.split(ast, statement)
    local targets = {}
    local values = {}
    local node = ast.first[statement]
    if ast.kind[statement] == 'assign' then
        for _ = 1, ast.data[statement] do
            if not node then
                break
            end
            targets[#targets+1] = node
            node = ast.next[node]
        end
        while node do
            values[#values+1] = node
            node = ast.next[node]
        end
        return targets, values
    end
    if ast.kind[node] == 'prefix-attribute' then
        node = ast.next[node]
    end
    while node and ast.kind[node] == 'name' do
        targets[#targets+1] = node
        node = ast.next[node]
    end
    while node do
        values[#values+1] = node
        node = ast.next[node]
    end
    return targets, values
end

--- 判断值序列末尾是否能展开为多个值。
---@param ast LuaParser.Ast
---@param values integer[]
---@return boolean
function M.expands(ast, values)
    local last = values[#values]
    local kind = ast.kind[last]
    return ls.vm.isCall(kind) or kind == 'varargs'
end

return M
