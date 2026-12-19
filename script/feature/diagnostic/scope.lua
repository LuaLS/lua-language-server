local time = require 'bee.time'
local track = require 'feature.diagnostic.generation'
local batchSize = 128

---@class Feature.Diagnostic.Scope: Class.Base
---@field scope Scope
---@field awaitingReport? boolean
---@field completedRevision? integer
---@field runningRevision? integer
local M = Class 'Feature.Diagnostic.Scope'

---@type Scope
M.scope = nil
---@type Task?
M.task = nil

---@param scope Scope
function M:__init(scope)
    self.scope = scope
    scope:bindGC(self)
end

function M:__del()
    self.refreshTimer?:remove()
    self.task?:cancel()
end

---@package
---@type Timer?
M.refreshTimer = nil

--- 按工作区事件和空闲等待时间合并跨文件检查。
---@param event 'OnChange' | 'OnSave'
function M:schedule(event)
    local config = self.scope.config
    local uri = self.scope.uri
    local mode = config:get(uri, 'Lua.diagnostics.workspaceEvent')
    local delay = config:get(uri, 'Lua.diagnostics.workspaceDelay')
    if delay >= 0 and (mode == event or mode == 'OnChange') then
        self:refreshAfter(delay / 1000)
    end
end

---@type fun(self: Feature.Diagnostic.Scope, resume: boolean): Task
local refreshWorkspace

---@param self Feature.Diagnostic.Scope
---@param sec number
---@param resume boolean
local function scheduleRefresh(self, sec, resume)
    self.refreshTimer?:remove()
    self.refreshTimer = ls.timer.wait(sec, function ()
        refreshWorkspace(self, resume)
    end)
end

---@param sec number
function M:refreshAfter(sec)
    scheduleRefresh(self, sec, false)
end

--- 合并扫描结果与编辑器文档。优先让超大文件分段建图，减少其他文件查询其导出时同步建图的机会。
---@return Uri[]
function M:collectUris()
    local seen = ls.util.arrayToHash(self.scope.uris)
    for uri in pairs(self.scope.documents) do
        seen[uri] = true
    end
    for uri in pairs(seen) do
        if ls.scope.find(uri) ~= self.scope then
            seen[uri] = nil
        end
    end
    local vm = self.scope.vm
    local large = {}
    for uri in pairs(seen) do
        local ast = vm.files[uri]
        if ast and #ast.kind >= 16384 and not vm.graphs[uri]?.flowReady then
            large[uri] = #ast.kind
        end
    end
    if not next(large) then
        return ls.util.getTableKeys(seen, true)
    end
    return ls.util.getTableKeys(seen, function (a, b)
        local left, right = large[a] or 0, large[b] or 0
        if left == right then
            return a < b
        end
        return left > right
    end)
end

---@return Task
function M:refreshNow()
    return refreshWorkspace(self, false)
end

refreshWorkspace = function (self, resume)
    self.refreshTimer?:remove()
    self.refreshTimer = nil
    self.task?:cancel()

    local scope = self.scope
    local refresh = ls.task.create { background = true }
    self.task = refresh
    refresh
        : onRejected(function ()
            if refresh.context.diagnosticInvalidated and self.task == refresh and IsValid(self)
            and not self.refreshTimer and (self.awaitingReport
            or scope.config:get(scope.uri, 'Lua.diagnostics.workspaceDelay') >= 0) then
                scheduleRefresh(self, 0.35, true)
            end
        end)
        ---@async
        : executeSync(function (task)
            ls.scope.waitReady(scope.uri)
            self.runningRevision = scope.configRevision
            local prog <close> = ls.progress.create(scope.uri, ('正在诊断工作区: %s'):format(scope.name), 0.1)
            prog:onCancel(function ()
                task:cancel()
            end)

            local uris = self:collectUris()
            for _, uri in ipairs(uris) do
                if scope:getDocument(uri) and not scope:awaitSnapshot(uri) then
                    task:cancel()
                    return
                end
            end
            track(scope.vm, task)
            scope.graphBatch?.task?:awaitChild()
            local batch = require 'feature.diagnostic.batch'.start(scope, uris, task)
            local checkpoint = ls.await.step(16)
            local total = #uris
            local status = { current = 0, total = total, state = 'running' }
            scope.diagnosticStatus = status
            local finishStatus <close> = ls.gc.node(function ()
                status.state = status.current == total and 'done' or 'cancelled'
            end)
            local refreshed = 0
            prog:setMessage('{}/{}' % { 0, total })

            ---@type table<Uri, Feature.Diagnostic[]>
            local results = {}

            local resumeMissing = resume and not self.awaitingReport
                               and scope.config:get(scope.uri, 'Lua.diagnostics.workspaceEvent') ~= 'OnChange'
            local rate = scope.config:get(scope.uri, 'Lua.diagnostics.workspaceRate')
            local pause = rate > 0 and math.max(0, 100 / rate - 1) or 0
            for i, uri in ipairs(uris) do
                local start = time.monotonic()
                local document = scope:getDocument(uri)
                if document then
                    local diagnostic = document.diagnostic
                    if not diagnostic then
                        diagnostic = New 'Feature.Diagnostic.File' (scope, uri)
                        document.diagnostic = diagnostic
                    end
                    if diagnostic:isCurrent(document)
                    or resumeMissing and diagnostic.fullResults and diagnostic.version == document.version
                    and diagnostic.opened == document.file:isOpenedByClient()
                    and diagnostic.configRevision == scope.configRevision then
                        results[uri] = diagnostic.fullResults
                    else
                        local fileResults = batch:collect(diagnostic, document)
                        local err
                        if not fileResults then
                            fileResults, err = diagnostic:ensureRefresh():await()
                        end
                        if err then
                            task:reject(err)
                            return
                        end
                        results[uri] = fileResults
                        refreshed = refreshed + 1
                        if not self.awaitingReport then
                            ls.vm.prepareFunctionSignatures(scope.vm, uri, checkpoint)
                        end
                        scope.vm:compactGraph(uri)
                        if refreshed % batchSize == 0 and scope.vm:releaseValues() then
                            collectgarbage('step', 128)
                        end
                    end
                end

                if i == total and not batch:finish(results) then
                    task.context.diagnosticInvalidated = true
                    task:cancel()
                    return
                end
                prog:setMessage('{}/{}' % { i, total })
                status.current = i
                prog:setPercentage(i / total * 100)
                if pause > 0 then
                    ls.await.sleep((time.monotonic() - start) * pause / 1000)
                end
                task:delay()
            end

            self.awaitingReport = false
            if refreshed > 0 and not scope.standalone and ls.server
            and (refreshed == total or self.completedRevision ~= scope.configRevision) then
                ls.server.pendingFullGC = true
            end
            self.completedRevision = scope.configRevision
            task:resolve(results)
        end)

    return refresh
end
