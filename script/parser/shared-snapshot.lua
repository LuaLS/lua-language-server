local native = require 'luals.native'
local serialization = require 'bee.serialization'
local values = { kind = true, positions = true, data = true }
local indices = { first = true, next = true, annotationComments = true, annotationGroups = true }
local M = {}

--- 编码一次文件输入，两个 VM 共用数字列和文本，分别展开字典。
---@param id integer
---@param ast LuaParser.Ast
---@param packed? LuaParser.PackedColumns
---@param text string
---@return integer?
function M.store(id, ast, packed, text)
    local count = #ast.kind
    local raw, columns = {}, {}
    for name, value in pairs(ast) do
        local data, pool
        if packed and packed[name] then
            data = packed[name]
        elseif values[name] and count >= 256 then
            pool, data = native.packSnapshotColumn(value, count, name == 'positions')
        end
        if not data and (indices[name] or values[name]) and type(value) == 'table' and getmetatable(value) then
            local copy = {}
            for i, item in pairs(value) do copy[i] = item end
            value = copy
            if indices[name] then data = native.packIndices(copy, count) end
        end
        if data then
            local key = native.storeGraphData(id, data)
            if not key then return nil end
            columns[name] = { key = key, pool = pool }
        else
            raw[name] = value
        end
    end
    local source = native.storeGraphData(id, text)
    if not source then return nil end
    return native.storeGraphData(id, serialization.packstring(raw, count, columns, source))
end

--- 恢复快照视图。最后一个读者取走文本与各列的批次引用。
---@param id integer
---@param key integer
---@param last? boolean
---@return LuaParser.Ast?
---@return string?
function M.read(id, key, last)
    local bytes = native.readGraphData(id, key, last)
    if not bytes then return nil end
    ---@type LuaParser.Ast, integer, table<string, { key: integer, pool?: table }>, integer
    local ast, count, columns, source = serialization.unpack(bytes)
    for name, column in pairs(columns) do
        local data = native.readGraphData(id, column.key, last)
        if not data then return nil end
        if values[name] then
            ast[name] = native.openSnapshotColumn(data, count, column.pool)
        else
            ast[name] = native.openIndices(data, count)
        end
        if not ast[name] then return nil end
    end
    if last then return ast, native.readGraphData(id, source, true) end
    return ast
end

return M
