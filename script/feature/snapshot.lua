local guide = require 'parser.guide'

---@async
local function getSnapshot(uri)
    local document, scope = ls.scope.findDocument(uri)
    if not document or not scope then
        return nil
    end
    local version = document.version
    local snapshot = scope:awaitSnapshot(uri)
    if not snapshot or snapshot ~= document.ast or version ~= document.version then
        return nil
    end
    return snapshot, document, scope
end

---查询悬浮内容。
---@async
---@param uri Uri
---@param offset integer # 从零开始的字节偏移
---@return { value: string, start: integer, finish: integer }?
function ls.feature.hover(uri, offset)
    local snapshot, document, scope = getSnapshot(uri)
    if not snapshot or not document or not scope then
        return nil
    end
    local nodeId = document:findSnapshotNode(offset, 'read')
    if not nodeId then
        return nil
    end
    local value = scope.vm:evaluate(uri, nodeId)
    if value == nil then
        return nil
    end
    local abstract = ls.vm.asType(value)
    if abstract then
        value = abstract.type
    elseif type(value) == 'string' then
        value = '{%q}' % { value }
    elseif type(value) == 'table' then
        value = 'table'
    end
    local start, finish = guide.getRange(snapshot, nodeId)
    return { value = '```lua\n{}\n```' % { value }, start = start, finish = finish }
end

---查询补全候选。
---@async
---@param uri Uri
---@param offset integer # 从零开始的字节偏移
---@return CompletionItem[]
function ls.feature.completion(uri, offset)
    local snapshot, document, scope = getSnapshot(uri)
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

---查询定义位置。
---@async
---@param uri Uri
---@param offset integer # 从零开始的字节偏移
---@return Location[]
function ls.feature.definition(uri, offset)
    local snapshot, document, scope = getSnapshot(uri)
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
