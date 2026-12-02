local guide = require 'parser.guide'

---查询定义位置。
---@async
---@param uri Uri
---@param offset integer # 从零开始的字节偏移
---@return Location[]
function ls.feature.definition(uri, offset)
    local snapshot, document, scope = ls.feature.helper.awaitSnapshot(uri)
    if not snapshot or not document or not scope then
        return {}
    end
    local nodeId = document:findSnapshotNode(offset, 'read')
    local target = nodeId and scope.vm:getGraph(uri).definitions[nodeId]
    if not target then
        return {}
    end
    ---@cast nodeId integer
    return { {
        uri = uri,
        range = { guide.getRange(snapshot, target) },
        originRange = { guide.getRange(snapshot, nodeId) },
    } }
end
