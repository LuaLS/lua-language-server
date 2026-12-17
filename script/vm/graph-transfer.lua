local native = require 'luals.native'
local serialization = require 'bee.serialization'
local compactColumns = require 'vm.graph-cache'
local prefix = require 'vm.flow-write-prefix'

local M = {}

---@param graph VM.Graph
---@return VM.FieldWritePrefix[]
local function prepareViews(graph)
    local views, covers, seen = {}, {}, {}
    for _, list in pairs(graph.fieldReadWrites) do
        if getmetatable(list) then
            ---@cast list VM.FieldWritePrefix
            if not seen[list] then
                views[#views+1] = list
                seen[list] = true
            end
            list = list.history
        end
        if not seen[list] then
            seen[list] = true
            for _, candidate in ipairs(list) do
                local cover = candidate.coveredBy
                if cover and getmetatable(cover) then
                    local members = covers[cover]
                    if not members then
                        members = {}
                        for write in pairs(cover) do members[write] = true end
                        covers[cover] = members
                    end
                    candidate.coveredBy = members
                end
            end
        end
    end
    return views
end

--- 将写入对象及其所有引用一并序列化，压缩列的字节留在本批原生缓冲区。
---@param graph VM.Graph
---@param batch integer
---@return string
function M.pack(graph, batch)
    local views = prepareViews(graph)
    local columns = compactColumns(graph, batch)
    return serialization.packstring(graph, columns, views)
end

--- 领取本批压缩列，恢复共享前缀、覆盖集合及图的延迟读取入口。
---@param data string
---@param batch integer
---@param share? boolean
---@return VM.Graph?
function M.receive(data, batch, share)
    ---@type table, VM.TransferredColumns, VM.FieldWritePrefix[]
    local graph, columns, views = serialization.unpack(data)
    for _, view in ipairs(views) do
        prefix.attach(view)
    end
    if next(columns) then
        graph.packedColumns = {}
        for name, column in pairs(columns) do
            local open = native.takeGraphColumn(batch, column.key, column.pins, share)
            if not open then return nil end
            graph.packedColumns[name] = open
        end
    end
    return New('VM.Graph', graph)
end

return M
