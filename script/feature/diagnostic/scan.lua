---@alias Feature.ReportSink fun(uri: Uri, document: Document, diagnostics: Feature.Diagnostic[])

---@class Feature.Diagnostic.Scan
---@field scope Scope
---@field generation integer
---@field revision integer
---@field epoch? integer
---@field count integer
---@field loads Feature.ModuleFiles
---@field results table<Uri, Feature.Diagnostic[]>
---@field pending { uri: Uri, document: Document, version: integer }[]
local Scan = {}
Scan.__index = Scan

--- 为命令行的一个作用域收集跨文件诊断，独立于编辑器的推送任务。
---@param scope Scope
---@return Feature.Diagnostic.Scan
function Scan.new(scope)
    return setmetatable({
        scope = scope,
        generation = scope.vm.generation,
        revision = scope.configRevision,
        epoch = scope.vm.metaEpoch,
        count = 0,
        loads = {},
        pending = {},
        results = {},
    }, Scan)
end

---@param self Feature.Diagnostic.Scan
---@return boolean
local function current(self)
    local scope = self.scope
    return IsValid(scope) and self.generation == scope.vm.generation
       and self.epoch == scope.vm.metaEpoch and self.revision == scope.configRevision
end

--- 立即交付无需核对其他文件的报告，保留依赖模块名称的候选。
---@async
---@param uri Uri
---@param document Document
---@param submit Feature.ReportSink
---@return boolean
function Scan:visit(uri, document, submit)
    local version = document.version
    local items = require 'feature.diagnostic'.collect(uri, self.loads)
    if not current(self) or not IsValid(document) or version ~= document.version then return false end
    if self.loads[uri] and #self.loads[uri] > 0 then
        self.pending[#self.pending+1] = { uri = uri, document = document, version = version }
        self.results[uri] = items
    else
        submit(uri, document, items)
    end
    local vm = self.scope.vm
    vm:compactGraph(uri)
    self.count = self.count + 1
    if self.count % 128 == 0 and vm:releaseValues() then
        if self.scope.checkAllFiles then
            collectgarbage('collect')
        else
            collectgarbage('step', 128)
        end
    end
    return true
end

--- 汇总模块名称后再按访问顺序交付其余报告，拒绝跨版本结果。
---@async
---@param submit Feature.ReportSink
---@return boolean
function Scan:finish(submit)
    if #self.pending == 0 then return true end
    if not current(self) or not require 'feature.diagnostic'.finish(self.scope, self.loads, self.results) then
        return false
    end
    local checkpoint = ls.await.step(32)
    for _, item in ipairs(self.pending) do
        checkpoint()
        local document = item.document
        if not current(self) or not IsValid(document) or document.version ~= item.version then return false end
        submit(item.uri, document, self.results[item.uri])
    end
    return true
end

return Scan
