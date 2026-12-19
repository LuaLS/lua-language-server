local diagnostic = require 'feature.diagnostic'
local parallel = require 'feature.diagnostic.parallel'

---@class Feature.Diagnostic.Pending
---@field file Feature.Diagnostic.File
---@field previous? Feature.Diagnostic[]
---@field refresh? Task
---@field version integer
---@field session integer
---@field revision integer
---@field ast LuaParser.Ast

---@class Feature.Diagnostic.Batch
---@field scope Scope
---@field generation integer
---@field config integer
---@field epoch? integer
---@field loads Feature.ModuleFiles
---@field pending table<Uri, Feature.Diagnostic.Pending>
---@field worker? Feature.Diagnostic.Parallel
local Batch = {}
Batch.__index = Batch

--- 在工作区检查期间共享模块引用清单，只有存在引用的报告需要延迟发布。
---@async
---@param scope Scope
---@param uris Uri[]
---@param task Task
---@return Feature.Diagnostic.Batch
function Batch.start(scope, uris, task)
    local graphs = scope.graphBatch
    if not graphs and not scope.diagnosticInput then diagnostic.modules.refresh(scope) end
    local dispatch = (graphs?.shared or scope.diagnosticInput or scope.diagnosticPlan) and ls.task.create()
    if dispatch then scope.diagnosticDispatch = dispatch end
    local release <close> = dispatch and ls.gc.node(function ()
        if scope.diagnosticDispatch == dispatch then scope.diagnosticDispatch = nil end
        dispatch:resolve()
    end)
    graphs?.task?:awaitChild()
    local loads = {}
    if ls.server then ls.await.diagnosticBudget(scope.vm.evaluations) end
    return setmetatable({
        scope = scope,
        generation = scope.vm.generation,
        config = scope.configRevision,
        epoch = scope.vm.metaEpoch,
        pending = {},
        loads = loads,
        worker = parallel.start(scope, uris, task, loads),
    }, Batch)
end

---@param self Feature.Diagnostic.Batch
---@param item Feature.Diagnostic.Pending
---@return Document?
local function current(self, item)
    local scope = self.scope
    local vm = scope.vm
    local uri = item.file.uri
    local doc = scope:getDocument(uri)
    if doc and doc.diagnostic == item.file and doc.version == item.version
    and doc.file.clientSession == item.session and not doc.file:isOpenedByClient()
    and scope.configRevision == self.config and vm.generation == self.generation
    and vm.metaEpoch == self.epoch and vm:diagnosticRevision(uri) == item.revision
    and item.file.refreshTask == item.refresh and item.file.fullResults == item.previous
    and item.file:canCollect() and vm:getCurrentSnapshot(uri) == item.ast then
        return doc
    end
end

--- 文件有前台请求或检查条件变化时，交由常规单文件任务处理。
---@async
---@param file Feature.Diagnostic.File
---@param doc Document
---@return Feature.Diagnostic[]?
function Batch:collect(file, doc)
    if doc.file:isOpenedByClient() or not file:canCollect() or file:isCurrent(doc) then return nil end
    local vm = self.scope.vm
    local uri = file.uri
    local ast = vm:getCurrentSnapshot(uri)
    if not ast then return nil end
    local item = {
        file = file,
        previous = file.fullResults,
        refresh = file.refreshTask,
        version = doc.version,
        session = doc.file.clientSession,
        revision = vm:diagnosticRevision(uri),
        ast = ast,
    }
    local results = self.worker?:receive(file)
    if not results then
        if not current(self, item) then return nil end
        results = diagnostic.collect(uri, self.loads)
    end
    if not current(self, item) then
        self.loads[uri] = nil
        return nil
    end
    if not self.loads[uri] or #self.loads[uri] == 0 then
        return file:acceptResults(doc, results)
    end
    self.pending[uri] = item
    return results
end

--- 只有引用冲突已汇总且版本仍一致的文件才可进入推送与拉取缓存。
---@async
---@param results table<Uri, Feature.Diagnostic[]>
---@return boolean
function Batch:finish(results)
    if not next(self.pending) then return true end
    if not diagnostic.finish(self.scope, self.loads, results) then return false end
    local checkpoint = ls.await.step(16)
    for uri, item in pairs(self.pending) do
        checkpoint()
        local doc = current(self, item)
        if not doc then return false end
        item.file:acceptResults(doc, results[uri])
    end
    return true
end

return Batch
