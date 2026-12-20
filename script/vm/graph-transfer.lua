local native = require 'luals.native'
local serialization = require 'bee.serialization'
local compactColumns = require 'vm.graph-cache'
local prefix = require 'vm.flow-write-prefix'
local nodeCount = require 'parser.shared-snapshot'.nodeCount

local M = {}

--- 判断是否可以交给负责检查的线程按需建图。
---@param ast LuaParser.Ast
---@return boolean
function M.canDefer(ast)
    return nodeCount(ast) < 4096
end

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

--- 保留图内共享引用。仅跨线程移交时将压缩列放入批次，线程内暂存只生成一份字节串。
---@param graph VM.Graph
---@param batch? integer
---@return string
function M.pack(graph, batch)
    local views = prepareViews(graph)
    local columns = batch and compactColumns(graph, batch) or {}
    return serialization.packstring(graph, columns, views)
end

--- 恢复共享前缀与延迟列。线程各自计数，上一线程确认过的签名写入不能沿用。
---@param data string
---@param batch integer
---@param share? boolean
---@return VM.Graph?
function M.receive(data, batch, share)
    ---@type table, VM.TransferredColumns, VM.FieldWritePrefix[]
    local graph, columns, views = serialization.unpack(data)
    graph.confirmedGlobals = nil
    if graph.callWrites then
        for _, writes in pairs(graph.callWrites) do
            for _, write in ipairs(writes) do
                write.confirmedAt = nil
            end
        end
    end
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
