local native = require 'luals.native'
local serialization = require 'bee.serialization'
local declarations = require 'vm.declarations'

---@class VM.DeclarationRow
---@field data userdata
---@field uris? Uri[]
---@field count integer
---@field changes? table<Uri, integer[]|false>

---@type table<table, VM.DeclarationRow>
local rows = setmetatable({}, { __mode = 'k' })
local M = {}

---@param row VM.DeclarationRow
---@return table
local function decode(row)
    return serialization.unpack(assert(native.openGraphData(row.data)))
end

---@type table<table, table>
local decoded = setmetatable({}, { __mode = 'kv' })

--- 按需展开一行只读索引，保留原始数据供下一轮分派。
---@generic T: table
---@param values T
---@return T
function M.open(values)
    local row = rows[values]
    if not row then return values end
    local result = decoded[values]
    if result then return result end
    local lists = declarations.openLists(decode(row))
    local uris = row.uris
    if uris then
        result = {}
        for id, nodes in pairs(lists) do
            result[uris[id]] = nodes
        end
        for uri, nodes in pairs(row.changes or {}) do
            result[uri] = nodes or nil
        end
    else
        result = lists
    end
    decoded[values] = result
    return result
end

local deferred = {
    __index = function (values, key) return M.open(values)[key] end,
    __pairs = function (values) return pairs(M.open(values)) end,
}

--- 保留批次中的只读数据，按名字保存的索引还需记录文件编号所属的目录。
---@param data userdata
---@param uris? Uri[]
---@param count? integer
---@return table
function M.defer(data, uris, count)
    local values = setmetatable({}, deferred)
    rows[values] = { data = data, uris = uris, count = count or 0 }
    return values
end

--- 取不超过指定节点数的声明，来源文件过多时保持索引压缩。
---@param sources? VM.Declarations
---@param limit integer
---@return VM.Declarations?
---@return integer?
function M.limited(sources, limit)
    if not sources then return nil end
    local row = rows[sources]
    if row and row.count > limit then return nil end
    local lists = M.open(sources)
    local count = 0
    for _, nodes in pairs(lists) do
        count = count + #nodes
        if count > limit then return nil end
    end
    return lists, count
end

--- 移除已存在或加入尚不存在的来源，返回该名字是否还有声明。
---@param sources VM.Declarations
---@param uri Uri
---@param nodes? integer[]
---@return boolean
function M.update(sources, uri, nodes)
    local row = rows[sources]
    if not row then
        sources[uri] = nodes
        return nodes ~= nil or next(sources) ~= nil
    end
    local live = decoded[sources]
    if live then live[uri] = nodes end
    row.changes = row.changes or {}
    row.changes[uri] = nodes or false
    row.count = row.count + (nodes and 1 or -1)
    return row.count > 0
end

--- 取文件当前的共享声明，已展开的文件沿用普通节点列表。
---@param values table<string, integer[]>
---@return userdata?
function M.fileData(values)
    return rows[values]?.data
end

--- 复用未改动的批次数据。文件目录改变时，按原 URI 换算编号并覆盖变化的来源。
---@async
---@param sources VM.Declarations
---@param ids table<Uri, integer>
---@param matches async fun(uris: Uri[]): boolean
---@param checkpoint async fun()
---@return userdata|table<integer, VM.StoredNodes>?
---@return integer?
function M.encode(sources, ids, matches, checkpoint)
    local row = rows[sources]
    local uris = row?.uris
    if not row or not uris then
        local result, count = {}, 0
        for uri, nodes in pairs(sources) do
            checkpoint()
            local id = ids[uri]
            if not id then return nil end
            result[id] = rawget(nodes, 'bytes') or nodes
            count = count + 1
        end
        return result, count
    end
    local same = matches(uris)
    if same and not row.changes then return row.data, row.count end
    local base = decode(row)
    local result = base
    if not same then
        result = {}
        for old, nodes in pairs(base) do
            checkpoint()
            local id = ids[uris[old]]
            if id then result[id] = nodes end
        end
    end
    for uri, nodes in pairs(row.changes or {}) do
        checkpoint()
        local id = ids[uri]
        if id then result[id] = nodes and (rawget(nodes, 'bytes') or nodes) or nil end
    end
    return result, row.count
end

return M
