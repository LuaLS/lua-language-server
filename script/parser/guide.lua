local guide = {}
local maxOffset = 0xFFFFFFFF

--- 保存节点的零基字节范围，左闭右开。
---@param ast LuaParser.AstSnapshot
---@param nodeId integer
---@param start integer
---@param finish integer
function guide.setRange(ast, nodeId, start, finish)
    assert(start >= 0 and start <= finish and finish <= maxOffset, 'invalid snapshot range')
    ast.positions[nodeId] = (start << 32) | finish
end

--- 读取节点的零基字节范围，左闭右开。
---@param ast LuaParser.AstSnapshot
---@param nodeId integer
---@return integer start
---@return integer finish
function guide.getRange(ast, nodeId)
    local packed = ast.positions[nodeId]
    return packed >> 32, packed & maxOffset
end

return guide
