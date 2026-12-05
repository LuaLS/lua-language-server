local M = {}

--- 遍历函数体中的返回语句，但不进入内层函数。
---@param ast LuaParser.Ast
---@param body integer
---@param callback fun(statement: integer)
function M.each(ast, body, callback)
    local first = ast.first[body]
    if not first then
        return
    end
    local pending = { first }
    while #pending > 0 do
        local node = pending[#pending]
        pending[#pending] = nil
        local sibling = ast.next[node]
        if sibling then
            pending[#pending+1] = sibling
        end
        local kind = ast.kind[node]
        if kind == 'return' then
            callback(node)
        elseif kind ~= 'function' then
            local child = ast.first[node]
            if child then
                pending[#pending+1] = child
            end
        end
    end
end

return M
