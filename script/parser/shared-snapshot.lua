local native = require 'luals.native'
local serialization = require 'bee.serialization'
local values = { kind = true, positions = true, data = true }
local indices = { first = true, next = true, annotationComments = true, annotationGroups = true }
local M = {}

-- 只保存主 VM 已持有的只读列引用，列本身被回收时随之移除。
---@type table<table, { data: string|userdata, pool?: table, count: integer, cold?: boolean }>
local buffers = setmetatable({}, { __mode = 'k' })

---@alias LuaParser.SnapshotColumn { data?: string|userdata, key?: integer, pool?: table, delta?: boolean }
---@alias LuaParser.SnapshotArchive { data: userdata, count: integer }
---@type table<LuaParser.Ast, LuaParser.SnapshotArchive>
local archives = setmetatable({}, { __mode = 'k' })

--- 只统计节点时不展开共享快照。
---@param ast LuaParser.Ast
---@return integer
function M.nodeCount(ast)
    return archives[ast]?.count or #ast.kind
end

---@param name string
---@param data string
---@param count integer
---@param pool? table
---@return table?
local function openColumn(name, data, count, pool)
    if values[name] then
        return native.openSnapshotColumn(data, count, pool)
    end
    return native.openIndices(data, count)
end

---@param data string
---@param count integer
---@param remember boolean
---@return LuaParser.Ast
local function unpackArchive(data, count, remember)
    ---@type LuaParser.Ast, table<string, LuaParser.SnapshotColumn>
    local ast, columns = serialization.unpack(data)
    for name, column in pairs(columns) do
        local bytes = assert(column.data)
        ---@cast bytes string
        if column.delta then
            bytes = assert(native.positionDelta(bytes, count, true))
        end
        local view = assert(openColumn(name, bytes, count, column.pool))
        ast[name] = view
        if remember then
            buffers[view] = { data = bytes, pool = column.pool, count = count }
        end
    end
    return ast
end

---@param archive LuaParser.SnapshotArchive
---@param remember boolean
---@return LuaParser.Ast
local function openArchive(archive, remember)
    local bytes = assert(native.openGraphData(archive.data))
    return unpackArchive(bytes, archive.count, remember)
end

--- 为单文件只读扫描临时打开快照，不把归档的列留在工作区中。
---@param ast LuaParser.Ast
---@return LuaParser.Ast
function M.inspect(ast)
    local archive = archives[ast]
    if not archive then return ast end
    return openArchive(archive, false)
end

---@param ast LuaParser.Ast
---@return LuaParser.Ast
local function expand(ast)
    local full = openArchive(assert(archives[ast]), true)
    archives[ast] = nil
    setmetatable(ast, nil)
    for key, value in pairs(full) do ast[key] = value end
    return ast
end

local deferredAst = {
    __index = function (ast, name)
        if name == 'metaBlocks' or name == 'customOffsets' then return nil end
        return expand(ast)[name]
    end,
    __pairs = function (ast)
        return pairs(expand(ast))
    end,
    __newindex = function (ast, name, value)
        expand(ast)[name] = value
    end,
}

---@param id integer
---@param ref userdata
---@param count integer
---@param text string|userdata
---@return integer?
---@return integer?
local function storeArchive(id, ref, count, text)
    local key = native.storeGraphData(id, ref)
    if not key then return nil end
    local source = native.storeGraphData(id, text, nil, true)
    if not source then return nil end
    return native.storeGraphData(id, serialization.packstring(key, count, nil, source)), source
end

local coldColumns = { 'positions', 'data', 'first', 'next', 'annotationComments', 'annotationGroups' }

---@param open fun(bytes: string, count: integer, pool?: table): table?
---@return table
local function deferredView(open)
    local function restore(column)
        local buffer = assert(buffers[column])
        local bytes = assert(native.openGraphData(buffer.data))
        local view = assert(open(bytes, buffer.count, buffer.pool))
        setmetatable(column, getmetatable(view))
        if buffer.cold then
            buffer.cold = nil
            buffer.data = bytes
        end
    end
    return {
        __index = function (column, key)
            restore(column)
            return column[key]
        end,
        __len = function (column)
            restore(column)
            return #column
        end,
        __pairs = function (column)
            restore(column)
            return pairs(column)
        end,
    }
end

local deferredValues  = deferredView(native.openSnapshotColumn)
local deferredIndices = deferredView(native.openIndices)

---@param ast LuaParser.Ast
---@param count integer
---@return boolean
local function canArchive(ast, count)
    return count >= 48 and count < 32768 and not ast.metaBlocks and not ast.customOffsets
end

---@param ast LuaParser.Ast
---@param count integer
---@param packed? LuaParser.PackedColumns
---@return table
---@return table<string, LuaParser.SnapshotColumn>
---@return boolean borrowed
local function encodeColumns(ast, count, packed)
    local borrowed = false
    ---@type table, table<string, LuaParser.SnapshotColumn>
    local raw, columns = {}, {}
    for name, value in pairs(ast) do
        local data, pool
        local buffer = buffers[value]
        if buffer and buffer.count == count and not next(value) then
            data, pool = buffer.data, buffer.pool
            borrowed = true
        elseif packed and packed[name] then
            data = packed[name]
        elseif values[name] and count >= 48 then
            pool, data = native.packSnapshotColumn(value, count, name == 'positions')
        end
        if not data and (indices[name] or values[name]) and type(value) == 'table' and getmetatable(value) then
            local copy = {}
            for i, item in pairs(value) do copy[i] = item end
            -- 原生列的迭代器只枚举底层缓冲，表上的局部覆盖优先。
            for i, item in next, value do copy[i] = item end
            value = copy
            if indices[name] then
                data = native.packIndices(copy, count)
            elseif count >= 48 then
                pool, data = native.packSnapshotColumn(copy, count, name == 'positions')
            end
        end
        if data then
            columns[name] = { data = data, pool = pool }
        else
            raw[name] = value
        end
    end
    return raw, columns, borrowed
end

---@param raw table
---@param columns table<string, LuaParser.SnapshotColumn>
---@param count integer
---@return userdata?
local function packArchive(raw, columns, count)
    local positions = columns.positions
    local delta = positions and native.positionDelta?(positions.data, count)
    if delta then columns.positions = { data = delta, delta = true } end
    local ref = native.packColdData(serialization.packstring(raw, columns))
    columns.positions = positions
    return ref
end

---@param ast LuaParser.Ast
---@return boolean
local function rearchive(ast)
    if getmetatable(ast) then return false end
    local count = #ast.kind
    if not canArchive(ast, count) then return false end
    for name, column in pairs(ast) do
        local buffer = buffers[column]
        if buffer then
            if buffer.count ~= count or type(buffer.data) ~= 'string' or next(column) then return false end
        elseif type(column) == 'table' and getmetatable(column) then
            if not indices[name] or next(column) then return false end
        end
    end
    local raw, columns = encodeColumns(ast, count)
    local ref = packArchive(raw, columns, count)
    if not ref then return false end
    for name in pairs(ast) do ast[name] = nil end
    archives[ast] = { data = ref, count = count }
    setmetatable(ast, deferredAst)
    return true
end

--- 已脱离绑定图的快照可以整份归档，其他快照只压缩无覆盖的冷列。
---@param ast LuaParser.Ast
---@param detached? boolean
function M.compact(ast, detached)
    if not native.packColdData or archives[ast] then return end
    if detached and rearchive(ast) then return end
    for _, name in ipairs(coldColumns) do
        local column = ast[name]
        local buffer = buffers[column]
        if buffer and not buffer.cold and type(column) == 'table' and not next(column) then
            local packed = native.packColdData(buffer.data, name == 'positions' and buffer.count or nil)
            if packed then
                buffer.data = packed
                buffer.cold = true
                setmetatable(column, indices[name] and deferredIndices or deferredValues)
            end
        end
    end
end

--- 编码一次文件输入，多个 VM 共用数字列和文本，分别展开字典。
---@param id integer
---@param ast LuaParser.Ast
---@param packed? LuaParser.PackedColumns
---@param text string|userdata
---@param lastColumns? table<string, integer> # 同一解析线程和批次中上次写入的列，字节相同时共用底层缓冲
---@return integer?
---@return integer? source
function M.store(id, ast, packed, text, lastColumns)
    if type(text) == 'string' then text = native.packColdData?(text) or text end
    local archive = archives[ast]
    if archive then return storeArchive(id, archive.data, archive.count, text) end
    local count = #ast.kind
    local raw, columns, borrowed = encodeColumns(ast, count, packed)
    if lastColumns and native.packColdData and not borrowed and canArchive(ast, count) then
        local ref = packArchive(raw, columns, count)
        if ref then return storeArchive(id, ref, count, text) end
    end
    for name, column in pairs(columns) do
        local key = native.storeGraphData(id, column.data, lastColumns?[name], name ~= 'kind')
        if not key then return nil end
        if lastColumns then lastColumns[name] = key end
        column.data, column.key = nil, key
    end
    local source = native.storeGraphData(id, text, nil, true)
    if not source then return nil end
    return native.storeGraphData(id, serialization.packstring(raw, count, columns, source)), source
end

---@param id integer
---@param key integer
---@param count integer
---@param last? boolean
---@param remember? boolean
---@return LuaParser.Ast?
local function readArchive(id, key, count, last, remember)
    if remember then
        local ref = native.retainGraphData(id, key, last)
        if not ref then return nil end
        local ast = setmetatable({}, deferredAst)
        ---@cast ast LuaParser.Ast
        archives[ast] = { data = ref, count = count }
        return ast
    end
    local data = native.readGraphData(id, key, last)
    if not data then return nil end
    return unpackArchive(data, count, false)
end

---@alias LuaParser.SnapshotIndex table<string, { key: integer, pool?: table }>

---@param id integer
---@param ast LuaParser.Ast
---@param count integer
---@param columns LuaParser.SnapshotIndex
---@param last? boolean
---@param remember? boolean
---@return LuaParser.Ast?
local function readColumns(id, ast, count, columns, last, remember)
    for name, column in pairs(columns) do
        local data, ref
        if remember and name ~= 'kind' and native.retainGraphData then
            ref = native.retainGraphData(id, column.key, last)
            if not ref then return nil end
            ast[name] = setmetatable({}, indices[name] and deferredIndices or deferredValues)
        else
            data, ref = native.readGraphData(id, column.key, last, remember)
            if not data then return nil end
            ast[name] = openColumn(name, data, count, column.pool)
        end
        if not ast[name] then return nil end
        if remember then
            buffers[ast[name]] = { data = ref or data, pool = column.pool, count = count }
        end
    end
    return ast
end

--- 恢复快照视图。最后一个读者取走文本与快照的批次引用。
---@param id integer
---@param key integer
---@param last? boolean
---@param remember? boolean
---@return LuaParser.Ast?
---@return string?
---@return integer? source
function M.read(id, key, last, remember)
    local bytes = native.readGraphData(id, key, last)
    if not bytes then return nil end
    ---@type LuaParser.Ast|integer, integer, LuaParser.SnapshotIndex?, integer
    local payload, count, columns, source = serialization.unpack(bytes)
    local ast
    if type(payload) == 'number' then
        ast = readArchive(id, payload, count, last, remember)
    elseif columns then
        ast = readColumns(id, payload, count, columns, last, remember)
    end
    if not ast then return nil end
    if last then return ast, native.readGraphData(id, source, true) end
    return ast, nil, source
end

return M
