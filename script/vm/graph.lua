local nodeCount = require 'parser.shared-snapshot'.nodeCount
local valueCache = require 'vm.value-cache'
local largeGraphNodes = 4096

local Graph = Class 'VM.Graph'
local VM = Class 'VM'

--- 统一大文件的前台流分析、后台建图和缓存预算分界。
---@param ast LuaParser.Ast
---@return boolean
function ls.vm.isLargeGraph(ast)
    return nodeCount(ast) >= largeGraphNodes
end

--- 声明索引只需词法绑定。枚举跨文件候选时不分析每个候选文件的控制流。
---@param uri Uri
---@return VM.Graph?
function VM:getBindings(uri)
    local graph = self.graphs[uri]
    if not graph then
        local ast = self.files[uri]
        if not ast then
            return nil
        end
        local zone <close> = ls.tracy and ls.tracy.zone('vm.bind')
        graph = New 'VM.Graph' (ast)
        self.graphs[uri] = graph
    end
    return graph
end

--- 仅为当前语法版本提供词法绑定，不切换连续补全持有的语义版本。
---@param uri Uri
---@param ast LuaParser.Ast
---@return VM.Graph?
function VM:getSyntaxBindings(uri, ast)
    local request = self.parseRequests[uri]
    if request and request.ast == ast then
        if not request.bindings then
            request.bindings = New 'VM.Graph' (ast)
        end
        return request.bindings
    end
    if self:getCurrentSnapshot(uri) == ast then
        return self:getBindings(uri)
    end
    return nil
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param previous? VM.PreviousFlow
---@param node? integer
local function resolveFlow(ast, graph, previous, node)
    ls.vm.analyzeFlow(ast, graph, previous, node)
    if not graph.pendingFlow then
        graph.flowCheckpoint = nil
        graph:collectBindingDiagnostics(ast)
        graph.flowReady = true
    end
end

--- 后台分段计算，直到图完整才发布。前台请求可独立完成当前快照的分析。
---@async
---@param uri Uri
---@param checkpoint async fun()
---@return VM.Graph?
function VM:prepareGraph(uri, checkpoint)
    local ast = self.files[uri]
    if not ast or self.graphs[uri]?.flowReady then
        return self.graphs[uri]
    end
    local previous = self.previousFlows[uri]
    local graph = New 'VM.Graph' (ast)
    graph.flowCheckpoint = checkpoint
    checkpoint()
    local generation = self.generation
    ls.vm.prepareSignatureWrites(self, ast, graph)
    resolveFlow(ast, graph, previous)
    if self.files[uri] ~= ast or self.generation ~= generation then
        return nil
    end
    if self.graphs[uri]?.flowReady then
        return self.graphs[uri]
    end
    self.previousFlows[uri] = nil
    self.graphs[uri] = graph
    return graph
end

--- 跨函数索引读取其他作用域的流事实前，补齐同一张图中尚未计算的读点。
---@param ast LuaParser.Ast
---@param node integer
function Graph:resolvePendingFlow(ast, node)
    if self.pendingFlow then resolveFlow(ast, self, nil, node) end
end

---@param self VM
---@param uri Uri
---@param node? integer
---@return VM.Graph?
local function queryGraph(self, uri, node)
    local graph = self:getBindings(uri)
    if not graph or graph.flowReady then return graph end
    local ast = assert(self.files[uri])
    local zone <close> = ls.tracy and ls.tracy.zone('vm.flow')
    local previous = self.previousFlows[uri]
    if not graph.pendingFlow then
        self.previousFlows[uri] = nil
        ls.vm.prepareSignatureWrites(self, ast, graph)
    end
    if node and valueCache.diagnostic(self) then node = nil end
    resolveFlow(ast, graph, previous, node)
    return graph
end

--- 获取读点和所属函数所需的流事实，其他函数可能尚未分析。
---@param uri Uri
---@param node integer
---@return VM.Graph?
function VM:getNodeGraph(uri, node)
    return queryGraph(self, uri, node)
end

--- 补全同一快照的全部流分析和绑定诊断。
---@param uri Uri
---@return VM.Graph?
function VM:getGraph(uri)
    return queryGraph(self, uri)
end
