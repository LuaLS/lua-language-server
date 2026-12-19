local packColumn = require 'luals.native'.packGraphColumn

---@class VM.Graph
---@field packedColumns? table<string, fun(): table>
local Graph = Class 'VM.Graph'
local VM = Class 'VM'

local columns = {
    'definitions', 'initializers', 'declaredInitializers', 'parameters',
    'localOwners', 'fieldReadScopes', 'fieldScopeParents', 'functionParents',
    'methodOwners', 'implicitEnvironmentReads', 'implicitMethodReads',
    'fieldReadWrites', 'valueReads', 'flowReads', 'returnFlows',
    'returnSlots', 'declaredReturnSlots', 'signatures', 'methodSignatures', 'functionNames',
}

---@param graph VM.Graph
---@param name string
---@return table?
local function restore(graph, name)
    local packed = graph.packedColumns
    if not packed then return nil end
    local open = packed[name]
    if not open then return nil end
    local column = assert(open())
    packed[name] = nil
    if not next(packed) then graph.packedColumns = nil end
    graph[name] = column
    if name == 'fieldReadScopes' then
        graph.readOwners = column
    end
    return column
end

if packColumn then
    for _, name in ipairs(columns) do
        ---@param self VM.Graph
        ---@return table?
        Graph.__getter[name] = function (self)
            return restore(self, name)
        end
    end
    Graph.__getter.readOwners = Graph.__getter.fieldReadScopes
end

---@alias VM.TransferredColumns table<string, { pins: table, key: integer }>

---@param graph VM.Graph
---@param transfer? integer
---@return VM.TransferredColumns?
local function compactColumns(graph, transfer)
    local moved = transfer and {} or nil
    for _, name in ipairs(columns) do
        local column = rawget(graph, name)
        if column and next(column) then
            local open, key = packColumn(column, transfer)
            if open then
                if moved then
                    moved[name] = { pins = open, key = key }
                else
                    local packed = graph.packedColumns or {}
                    graph.packedColumns = packed
                    packed[name] = open
                end
                graph[name] = nil
                if name == 'fieldReadScopes' then
                    graph.readOwners = nil
                end
            end
        end
    end
    return moved
end

--- 压缩已完成流分析且未在编辑器打开的文件，读取时只恢复访问到的列。
---@param uri Uri
function VM:compactGraph(uri)
    local graph = self.graphs[uri]
    if not packColumn or not graph?.flowReady or next(self.evaluations) then return end
    local scope = self.metaScope
    if scope?.documents[uri]?.file:isOpenedByClient() or scope?:findRoot(uri)?.kind == 'builtin' then return end
    compactColumns(graph)
end

--- 空闲回收前释放可重算的值，重新压缩诊断结束后访问过的图列。
---@async
---@param checkpoint? async fun()
function VM:compactIdle(checkpoint)
    if not self:releaseValues() or not packColumn then return end
    local files = {}
    for uri in pairs(self.graphs) do
        files[#files+1] = uri
    end
    for _, uri in ipairs(files) do
        self:compactGraph(uri)
        checkpoint?()
    end
end

return compactColumns
