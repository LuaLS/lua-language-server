local guide = {}
local maxOffset = 0xFFFFFFFF

function guide.setRange(ast, nodeId, start, finish)
    assert(start >= 0 and start <= finish and finish <= maxOffset, 'invalid snapshot range')
    ast.positions[nodeId] = (start << 32) | finish
end

function guide.getRange(ast, nodeId)
    local packed = ast.positions[nodeId]
    return packed >> 32, packed & maxOffset
end

return guide
