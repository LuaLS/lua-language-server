local converter = require 'feature.diagnostic.converter'
local reports = require 'feature.diagnostic.reports'
local track = require 'feature.diagnostic.generation'
local pushDelay = 0.2

---@class Feature.Diagnostic.File: Class.Base
---@field uri Uri
---@field scope Scope
---@field contributions Feature.Diagnostic[]
---@field lastResults Feature.Diagnostic[]?
---@field report? { resultId: string, items: LSP.Diagnostic[], encoding: Encoder.Encoding }
---@field reportRead? boolean
---@field publishedVersion? integer
---@field publishedClientVersion? integer
---@field version integer
---@field generation integer
---@field metaEpoch? integer
---@field refreshTask Task?
---@field pushTimer Timer?
local M = Class 'Feature.Diagnostic.File'

---@type Uri
M.uri = nil
---@type Scope
M.scope = nil
---@type Feature.Diagnostic[]
M.contributions = nil
---@type Feature.Diagnostic[]?
M.lastResults = nil
---@type integer
M.version = -1
---@type integer
M.generation = -1
M.workspaceGeneration = -1
M.configRevision = -1
M.opened = false
---@public
---@type Feature.Diagnostic[]?
M.fullResults = nil

---@param scope Scope
---@param uri Uri
function M:__init(scope, uri)
    self.scope = scope
    self.uri = uri
    self.contributions = {}
    scope:getDocument(uri)?:bindGC(self)
end

function M:__del()
    self.refreshTimer?:remove()
    self.refreshTask?:cancel()
    self:stop()
    self.contributions = {}
    self:pushNow()
end

function M:stop()
    self.pushTimer?:remove()
    self.pushTimer = nil
end

---@param item Feature.Diagnostic
function M:contribute(item)
    self.contributions[#self.contributions+1] = item
    self:schedulePush()
end

---@private
---@type Timer?
M.refreshTimer = nil

---@param delay number
function M:refreshAfter(delay)
    self.refreshTask?:cancel()
    -- 连续输入期间不启动中间版本的诊断。
    self.refreshTimer?:remove()
    self.refreshTimer = ls.timer.wait(delay, function ()
        self.refreshTimer = nil
        self:refreshNow()
    end)
end

---@param document Document
---@return boolean
function M:matchesDocument(document)
    return self.fullResults ~= nil
       and self.opened == document.file:isOpenedByClient()
       and self.version == document.version
       and self.generation == self.scope.vm:diagnosticRevision(self.uri)
       and self.metaEpoch == self.scope.vm.metaEpoch
       and self.configRevision == self.scope.configRevision
end

---@param document Document
---@return boolean
function M:isCurrent(document)
    return self:matchesDocument(document)
       and (not self.scope.vm.moduleConsumers[self.uri] or self.workspaceGeneration == self.scope.vm.generation)
end

--- 未开始本地刷新且没有当前报告时，允许工作区分派。旧报告保留到交付。
---@param document? Document
---@return boolean
function M:canDelegate(document)
    return self:canCollect() and (not self.fullResults or document ~= nil and not self:isCurrent(document))
end

--- 主线程可重新收集旧报告，但不能接手已有刷新任务的文件。
---@return boolean
function M:canCollect()
    local refresh = self.refreshTask
    if self.refreshTimer then return false end
    return not refresh or refresh.resolved and not refresh.err and self.fullResults ~= nil
end

--- 发布已核对会话和版本的后台文件结果。
---@param document Document
---@param results Feature.Diagnostic[]
---@return Feature.Diagnostic[]
function M:acceptResults(document, results)
    self.refreshTask = nil
    local vm = self.scope.vm
    self.metaEpoch = vm.metaEpoch
    self.fullResults = results
    self.opened = false
    self.version = document.version
    self.generation = vm:diagnosticRevision(self.uri)
    self.workspaceGeneration = vm.generation
    self.configRevision = self.scope.configRevision
    self.contributions = table.move(results, 1, #results, 1, {})
    self:pushNow()
    return results
end

--- 共享后台任务。一个请求取消时，其他等待者仍可取得结果。
---@return Task
function M:ensureRefresh()
    local active = self.refreshTask
    if active and not active.resolved then
        return active
    end
    return self:refreshNow()
end

function M:scheduleRefresh()
    if not self.refreshTimer and (not self.refreshTask or self.refreshTask.resolved) then
        self:refreshAfter(0.35)
    end
end

---@param callback? fun(results: Feature.Diagnostic[])
---@return Task
function M:refreshNow(callback)
    self.refreshTimer?:remove()
    self.refreshTimer = nil
    self.refreshTask?:cancel()
    local refresh = ls.task.create { background = true }
    self.refreshTask = refresh
    refresh
        : onRejected(function ()
            self:stop()
            self.contributions = {}
            local server = ls.server
            if refresh.context.diagnosticInvalidated and self.reportRead
            and server and reports.supportsRefresh(server) then
                self:scheduleRefresh()
            end
        end)
        : onResolved(function (result)
            self:pushNow()
            callback?(result)
        end)
        ---@async
        : executeSync(function (task)
            local uri = self.uri
            local document = self.scope:getDocument(uri)
            if not document then
                task:cancel()
                return
            end
            local snapshot, _, scope = ls.feature.helper.awaitSnapshot(uri)
            if not snapshot or not scope then
                task:cancel()
                return
            end
            local generation = scope.vm:diagnosticRevision(uri)
            local epoch = scope.vm.metaEpoch
            track(scope.vm, task)
            local version = document.version
            local opened = document.file:isOpenedByClient()
            local cached = self.fullResults
            if cached and self:isCurrent(document) then
                self.contributions = table.move(cached, 1, #cached, 1, {})
                task:resolve(cached)
                return
            end
            self:stop()
            self.contributions = {}
            if ls.server and not opened then ls.await.diagnosticBudget(scope.vm.evaluations) end
            local workspace = scope.diagnostic?.task
            local progress <close> = opened and ls.server and (not workspace or workspace.resolved)
                and ls.progress.slow(task, uri, '正在诊断 ' .. (uri:match('[^/]+$') or uri))
            local results = require 'feature.diagnostic'.collectDocument(scope, uri, function (item)
                self:contribute(item)
            end, function (items)
                if not opened then return end
                self:stop()
                self.pushTimer = ls.timer.wait(pushDelay, function ()
                    self.pushTimer = nil
                    if self.refreshTask == task and document.version == version and scope.vm.metaEpoch == epoch then
                        self:publish(items)
                    end
                end)
            end)

            if not results or epoch ~= scope.vm.metaEpoch then
                task.context.diagnosticInvalidated = true
                ls.task.wake(function ()
                    if IsValid(self) then self:scheduleRefresh() end
                end)
                task:cancel()
                return
            end
            if #self.contributions ~= #results then
                table.move(results, 1, #results, 1, self.contributions)
            end
            self.metaEpoch = epoch
            self.fullResults = results
            self.opened = opened
            self.version = version
            self.generation = generation
            self.workspaceGeneration = scope.vm.generation
            self.configRevision = scope.configRevision
            task:resolve(results)
        end)

    return refresh
end

---@package
M.pushTimer = nil

function M:schedulePush()
    if self.pushTimer then
        return
    end
    self.pushTimer = ls.timer.wait(pushDelay, function ()
        self.pushTimer = nil
        self:pushPartial()
    end)
end

---@param contributions Feature.Diagnostic[]
---@return Feature.Diagnostic[]
local function organize(contributions)
    local results = table.move(contributions, 1, #contributions, 1, {})
    table.sort(results, function (a, b)
        if a.start == b.start then
            if a.finish == b.finish then
                return a.code < b.code
            end
            return a.finish < b.finish
        end
        return a.start < b.start
    end)

    return results
end

---@private
---@param contributions Feature.Diagnostic[]
function M:publish(contributions)
    local results = organize(contributions)
    local document = self.scope.documents[self.uri]
    local server = ls.server
    local clientVersion = document?.file?:isOpenedByClient() and document?.file?.clientVersion or nil
    local versioned = clientVersion and not server?.pullDiagnostics
                  and server?.client?.capabilities?.textDocument?.publishDiagnostics?.versionSupport
    if (not versioned or self.publishedClientVersion == clientVersion)
    and (#results == 0 or self.publishedVersion == document?.version)
    and ls.util.equal(self.lastResults, results) then
        self.publishedVersion = document?.version
        return
    end
    self.lastResults = results
    self.publishedVersion = document?.version

    self.publishedClientVersion = clientVersion
    if not server or server.status == 'shutdown' then
        return
    end
    local owner = ls.scope.find(self.uri)
    if owner and owner ~= self.scope then
        return
    end
    local items = {}
    if #results > 0 then
        if not document then
            return
        end
        items = converter.convert(document, results, server.positionEncoding)
    end
    if server.pullDiagnostics then
        reports.publish(server, self, items)
    else
        server.client:notify('textDocument/publishDiagnostics', {
            uri         = self.uri,
            version     = clientVersion,
            diagnostics = items,
        })
    end
    ls.watch.event(server.pullDiagnostics and 'report' or 'publish', '{} count={}' % { self.uri, #items })
end

function M:pushNow()
    self:stop()
    self:publish(self.contributions)
end

--- 各阶段均带有完整的解析器结果。未跑完的规则沿用上次报告，完整发布时再移除过期项。
---@param syntax? Feature.Diagnostic[]
function M:pushPartial(syntax)
    local current = syntax or self.contributions
    local results = table.move(current, 1, #current, 1, {})
    local updated = {}
    if not syntax then
        for _, item in ipairs(current) do
            local starts = updated[item.code] or {}
            starts[item.start] = true
            updated[item.code] = starts
        end
    end
    local changed = #current > 0
    for _, previous in ipairs(self.lastResults or {}) do
        if previous.fromParser then
            changed = true
        elseif not updated[previous.code]?[previous.start] then
            results[#results+1] = previous
        end
    end
    if changed then
        self:publish(results)
    end
end

function M:remove()
    Delete(self)
end
