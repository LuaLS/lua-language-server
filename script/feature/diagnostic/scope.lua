local time = require 'bee.time'
local track = require 'feature.diagnostic.generation'

---@class Feature.Diagnostic.Scope: Class.Base
---@field scope Scope
---@field awaitingReport? boolean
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

---@param sec number
function M:refreshAfter(sec)
    self.refreshTimer?:remove()
    self.refreshTimer = ls.timer.wait(sec, function ()
        self:refreshNow()
    end)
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
    self.refreshTimer?:remove()
    self.refreshTimer = nil
    self.task?:cancel()

    local scope = self.scope
    local refresh = ls.task.create { background = true }
    self.task = refresh
    refresh
        : onRejected(function ()
            if self.awaitingReport and refresh.context.diagnosticInvalidated then
                self:refreshAfter(0.35)
            end
        end)
        ---@async
        : executeSync(function (task)
            ls.scope.waitReady(scope.uri)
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
            local total = #uris
            prog:setMessage('%d/%d' % { 0, total })

            ---@type table<Uri, Feature.Diagnostic[]>
            local results = {}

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
                    local fileResults, err = diagnostic:ensureRefresh():await()
                    if err then
                        task:reject(err)
                        return
                    end
                    results[uri] = fileResults
                end

                prog:setMessage(('%d/%d'):format(i, total))
                prog:setPercentage(i / total * 100)
                if pause > 0 then
                    ls.await.sleep((time.monotonic() - start) * pause / 1000)
                end
                task:delay()
            end

            self.awaitingReport = false
            task:resolve(results)
        end)

    return refresh
end
