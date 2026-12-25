local nodeCount = require 'parser.shared-snapshot'.nodeCount
local time = require 'bee.time'
local track = require 'feature.diagnostic.generation'
local batchSize = 128

---@class Feature.Diagnostic.Scope: Class.Base
---@field scope Scope
---@field awaitingReport? boolean
---@field completedRevision? integer
---@field runningRevision? integer
---@field runningGeneration? integer
---@field deferredRefresh? boolean
---@field orderChanged? boolean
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

---@type fun(self: Feature.Diagnostic.Scope, resume: boolean): Task
local refreshWorkspace

---@param self Feature.Diagnostic.Scope
---@param sec number
---@param resume boolean
---@param merge? boolean
local function scheduleRefresh(self, sec, resume, merge)
    self.refreshTimer?:remove()
    self.refreshTimer = ls.timer.wait(sec, function ()
        self.refreshTimer = nil
        -- 只合并已开始跟踪代次的工作区事件。显式刷新、配置更新和首诊重试仍立即执行。
        if merge and self.task and not self.task.resolved
        and self.runningGeneration == self.scope.vm.generation
        and self.runningRevision == self.scope.configRevision then
            self.deferredRefresh = true
            return
        end
        refreshWorkspace(self, resume)
    end)
end

---@param sec number
function M:refreshAfter(sec)
    scheduleRefresh(self, sec, false)
end

--- 按工作区事件和空闲等待时间合并跨文件检查。
---@param event 'OnChange' | 'OnSave'
function M:schedule(event)
    local config = self.scope.config
    local uri = self.scope.uri
    local mode = config:get(uri, 'Lua.diagnostics.workspaceEvent')
    local delay = config:get(uri, 'Lua.diagnostics.workspaceDelay')
    if delay < 0 then return end
    if mode == event or mode == 'OnChange' then
        scheduleRefresh(self, delay / 1000, false, true)
    elseif self.scope.diagnosticPlan and self.refreshTimer and self.task?.context.diagnosticInvalidated then
        -- 连续输入时推迟因代次变化安排的首诊重试，避免读取半更新的快照。
        scheduleRefresh(self, 0.35, true)
    end
end

---@param uris Uri[]
---@param first integer
local function prioritizeOpen(uris, first)
    local active = ls.server?.activeUri
    local opened = {}
    local write = first
    for i = first, #uris do
        local uri = uris[i]
        if ls.file.get(uri)?:isOpenedByClient() then
            if uri == active then
                table.insert(opened, 1, uri)
            else
                opened[#opened+1] = uri
            end
        else
            uris[write] = uri
            write = write + 1
        end
    end
    if #opened > 0 then
        table.move(uris, first, write - 1, first + #opened)
        table.move(opened, 1, #opened, first, uris)
    end
end

--- 合并扫描结果与编辑器文档。优先检查活动和打开的文件，其余文件保留大文件分段建图的顺序。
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
        local count = ast and nodeCount(ast)
        if count and count >= 16384 and not vm.graphs[uri]?.flowReady then
            large[uri] = count
        end
    end
    local uris = ls.util.getTableKeys(seen, not next(large) or function (a, b)
        local left, right = large[a] or 0, large[b] or 0
        if left == right then
            return a < b
        end
        return left > right
    end)
    prioritizeOpen(uris, 1)
    return uris
end

---@param uris Uri[]
---@return boolean
function M:needsRefresh(uris)
    for _, uri in ipairs(uris) do
        local document = self.scope:getDocument(uri)
        if document and not document.diagnostic?:isCurrent(document) then
            return true
        end
    end
    return false
end

---@return Task
function M:refreshNow()
    return refreshWorkspace(self, false)
end

refreshWorkspace = function (self, resume)
    self.refreshTimer?:remove()
    self.refreshTimer = nil
    self.task?:cancel()
    self.runningGeneration = nil
    self.deferredRefresh = nil

    local scope = self.scope
    local refresh = ls.task.create { background = true }
    self.task = refresh
    refresh
        : onRejected(function ()
            if refresh.context.diagnosticInvalidated and self.task == refresh and IsValid(self)
            and not self.refreshTimer and (self.awaitingReport
            or scope.config:get(scope.uri, 'Lua.diagnostics.workspaceDelay') >= 0) then
                scheduleRefresh(self, 0.35, not self.deferredRefresh)
            end
        end)
        ---@async
        : executeSync(function (task)
            local run <close> = ls.watch.begin('workspace', scope.uri)
            run?:stage('wait-ready')
            ls.scope.waitReady(scope.uri)
            self.runningRevision = scope.configRevision
            local prog <close> = ls.progress.create(scope.uri, ('正在诊断工作区: %s'):format(scope.name), 0.1)
            prog:onCancel(function ()
                task:cancel()
            end)

            run?:stage('collect-files')
            local uris = self:collectUris()
            local total = #uris
            prog:setCount(0, total)
            local prepare = ls.await.step(64)
            for _, uri in ipairs(uris) do
                prepare()
                run?:stage('snapshot', uri)
                if scope:getDocument(uri) and not scope:awaitSnapshot(uri) then
                    task:cancel()
                    return
                end
            end
            track(scope.vm, task)
            self.runningGeneration = scope.vm.generation
            run?:stage('dispatch', total)
            local batch = require 'feature.diagnostic.batch'.start(scope, uris, task)
            ls.watch.event('batch', '{} generation={} files={} group={}' % {
                scope.name, scope.vm.generation, total, batch.worker?.id or '-',
            })
            local checkpoint = ls.await.step(16)
            local status = { current = 0, total = total, state = 'running' }
            scope.diagnosticStatus = status
            local finishStatus <close> = ls.gc.node(function ()
                status.state = status.current == total and 'done' or 'cancelled'
            end)
            local refreshed = 0
            local localDone, workerDone = 0, 0
            local function progress(count)
                if count <= status.current then return end
                status.current = count
                prog:setCount(count, total)
            end
            if batch.worker then
                batch.worker.onProgress = function (completed)
                    workerDone = completed
                    run?:stage('worker-progress', completed)
                    -- 全部报告仍要在主线程核对版本后才能显示完成。
                    progress(math.min(total - 1, localDone + workerDone))
                end
            end

            ---@type table<Uri, Feature.Diagnostic[]>
            local results = {}

            local resumeMissing = resume and not self.awaitingReport
                               and scope.config:get(scope.uri, 'Lua.diagnostics.workspaceEvent') ~= 'OnChange'
            local rate = scope.config:get(scope.uri, 'Lua.diagnostics.workspaceRate')
            local pause = rate > 0 and math.max(0, 100 / rate - 1) or 0
            for i = 1, total do
                if self.orderChanged then
                    self.orderChanged = nil
                    prioritizeOpen(uris, i)
                end
                local uri = uris[i]
                run?:stage('collect', uri)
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
                        -- 后台线程的签名缓存不回传，避免主线程在收取报告时重新求值。
                        if not self.awaitingReport and not batch.worker?.versions[uri]?.accepted then
                            ls.vm.prepareFunctionSignatures(scope.vm, uri, checkpoint)
                        end
                        scope.vm:compactGraph(uri)
                        if refreshed % batchSize == 0 and scope.vm:releaseValues() then
                            collectgarbage('step', 128)
                        end
                    end
                end

                if i == total then
                    run?:stage('merge', total)
                    ls.watch.event('merge', scope.uri)
                end
                if i == total and not batch:finish(results) then
                    task.context.diagnosticInvalidated = true
                    task:cancel()
                    return
                end
                if batch.worker and i < total and not batch.worker.versions[uri] then
                    localDone = localDone + 1
                    progress(math.min(total - 1, localDone + workerDone))
                else
                    progress(i)
                end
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
            -- 同一代内仍可能打开新文件或改变文件版本，完成后再核对一次。
            if self.deferredRefresh and not self.refreshTimer and self:needsRefresh(self:collectUris()) then
                scheduleRefresh(self, 0, false)
            end
            run?:finish(total)
            task:resolve(results)
        end)

    return refresh
end
