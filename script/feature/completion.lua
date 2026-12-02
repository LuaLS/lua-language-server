local guide = require 'parser.guide'

---查询补全候选。
---@async
---@param uri Uri
---@param offset integer # 从零开始的字节偏移
---@return CompletionItem[]
function ls.feature.completion(uri, offset)
    local snapshot, document, scope = ls.feature.helper.awaitSnapshot(uri)
    if not snapshot or not document or not scope then
        return {}
    end
    local nodeId = document:findSnapshotNode(offset, 'read')
    local start, finish = offset, offset
    if nodeId then
        start, finish = guide.getRange(snapshot, nodeId)
    end
    local prefix = document.text:sub(start + 1, offset)
    local items = {}
    for name in pairs(scope.vm:getVisibleLocals(uri, offset)) do
        if name:sub(1, #prefix) == prefix then
            items[#items+1] = { label = name, kind = 6, textEdit = { start = start, finish = finish, newText = name } }
        end
    end
    table.sort(items, function (left, right)
        return left.label < right.label
    end)
    return items
end
