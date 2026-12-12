local guide = {}
local maxOffset = 0xFFFFFFFF

--- 保存节点的零基字节范围，左闭右开。
---@param ast LuaParser.Ast
---@param nodeId integer
---@param start number # 非整数返回 false
---@param finish number # 非整数返回 false
---@return boolean success
function guide.setRange(ast, nodeId, start, finish)
    if  math.type(start) ~= 'integer'
    or  math.type(finish) ~= 'integer'
    or  start < 0
    or  start > finish
    or  finish > maxOffset then
        return false
    end
    ast.positions[nodeId] = (start << 32) | finish
    return true
end

--- 读取节点的零基字节范围，左闭右开。
---@param ast LuaParser.Ast
---@param nodeId integer
---@return integer start
---@return integer finish
function guide.getRange(ast, nodeId)
    local packed = ast.positions[nodeId]
    return packed >> 32, packed & maxOffset
end

return guide
