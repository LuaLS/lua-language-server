local native = require 'luals.native'

---@class LuaParser.GraphInput
---@field batch integer
---@field shared? boolean
---@field uris? Uri[]
---@field shapes? VM.WriteEffect[]
---@field aliases? table<string, VM.Declarations>

---@class LuaParser.GraphBatch
---@field files table<Uri, { ast: LuaParser.Ast, packed?: LuaParser.PackedColumns }>
---@field vm? VM

---@type table<integer, LuaParser.GraphBatch>
local batches = {}
local M = {}

--- 只保留已登记批次的原始快照，撤销后的解析请求不会重建批次。
---@param id integer
---@param uri Uri
---@param ast LuaParser.Ast
---@param packed? LuaParser.PackedColumns
---@return boolean
function M.retain(id, uri, ast, packed)
    local batch = batches[id]
    if not batch or batch.vm or batch.files[uri] then return false end
    batch.files[uri] = { ast = ast, packed = packed }
    return true
end

---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param packed? LuaParser.PackedColumns
---@param id integer
---@return string?
local function build(vm, uri, ast, packed, id)
    local zone <close> = ls.tracy and ls.tracy.zone('vm.worker.flow')
    for name, data in pairs(packed or {}) do
        local column = native.openIndices(data, #ast.kind)
        if not column then return nil end
        ast[name] = column
    end
    local remaining = 1
    ---@async
    local function checkpoint()
        remaining = remaining - 1
        if remaining > 0 then return end
        remaining = 512
        if not native.graphTransferActive(id) then coroutine.yield() end
    end
    vm.files[uri] = ast
    local co = coroutine.create(vm.prepareGraph)
    local ok, graph = coroutine.resume(co, vm, uri, checkpoint)
    vm.files[uri] = nil
    vm.graphs[uri] = nil
    if not ok then
        log.error(debug.traceback(co, graph))
    end
    if coroutine.status(co) ~= 'dead' or not ok then
        coroutine.close(co)
        return nil
    end
    if not graph or not native.graphTransferActive(id) then return nil end
    return require 'vm.graph-transfer'.pack(graph, id)
end

--- 用本批声明摘要构造文件内流图，清理时释放未消费的快照。
---@param method string
---@param input LuaParser.GraphInput
---@return table<Uri, string|integer>?
function M.resolve(method, input)
    local id = input.batch
    if method == 'beginGraphs' then
        batches[id] = { files = {} }
        return nil
    end
    local batch = batches[id]
    if not batch then return nil end
    if method == 'endGraphs' then
        batches[id] = nil
        batch = nil
        if not next(batches) then collectgarbage('collect') end
        return nil
    end
    if not native.graphTransferActive(id) then return nil end
    if input.shapes and input.aliases then
        require 'vm'
        local vm = ls.vm.create()
        vm.writeShapes = input.shapes
        vm.declarations = input.aliases
        batch.vm = vm
    end
    local vm = batch.vm
    if not vm or not input.uris then return nil end
    local results = {}
    for _, uri in ipairs(input.uris) do
        local file = batch.files[uri]
        batch.files[uri] = nil
        if file then
            local data = build(vm, uri, file.ast, file.packed, id)
            if not data then break end
            results[uri] = input.shared and native.storeGraphData(id, data) or data
        end
    end
    return results
end

return M
