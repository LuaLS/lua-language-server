local packColumn = require 'luals.native'.packGraphColumn
local nodeCount = require 'parser.shared-snapshot'.nodeCount
local idleGraphBudget = 512 * 1024
local minimumGraphCost = 2048
local largeGraphNodes = 4096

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

--- 检查其他文件、模块观察或上一版流分析是否仍依赖这份图。
---@param uri Uri
---@return boolean
function VM:hasGraphReferences(uri)
    return self.fileReaders[uri] ~= nil
        or self.observedModules[uri] ~= nil
        or self.previousFlows[uri] ~= nil
end

--- 仅可重建的工作区文件图参与空闲预算，其余图仍按原规则压缩。
---@param vm VM
---@param uri Uri
---@return integer?
local function graphCost(vm, uri)
    local scope = vm.metaScope
    local ast = vm.files[uri]
    if not scope?.loaded or not ast or vm.trustedCustomSnapshots[ast] then return nil end
    if vm:hasGraphReferences(uri) then return nil end
    if ls.file.get(uri)?:isOpenedByClient() or scope:findRoot(uri)?.kind ~= 'workspace' then return nil end
    return math.max(minimumGraphCost, nodeCount(ast))
end

--- 优先保留重建代价高的大图。超出预算时仅丢弃图，保留快照和声明。
---@async
---@param checkpoint? async fun()
function VM:compactIdle(checkpoint)
    if not self:releaseValues() or not packColumn then return end
    self.diagnosticGraphs = nil
    local large, small = {}, {}
    for uri in pairs(self.graphs) do
        local ast = self.files[uri]
        local files = ast and nodeCount(ast) >= largeGraphNodes and large or small
        files[#files+1] = uri
    end
    local budget = idleGraphBudget
    for _, files in ipairs { large, small } do
        for _, uri in ipairs(files) do
            if next(self.evaluations) then return end
            local cost = graphCost(self, uri)
            if cost and cost > budget then
                self.graphs[uri] = nil
            else
                budget = budget - (cost or 0)
                self:compactGraph(uri)
            end
            checkpoint?()
        end
    end
end

return compactColumns
