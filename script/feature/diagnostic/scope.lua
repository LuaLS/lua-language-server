local track = require 'feature.diagnostic.generation'

---@class Feature.Diagnostic.Scope: Class.Base
---@field scope Scope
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

---@param sec number
function M:refreshAfter(sec)
    self.refreshTimer?:remove()
    self.refreshTimer = ls.timer.wait(sec, function ()
        self:refreshNow()
    end)
end

---@return Task
function M:refreshNow()
    self.refreshTimer?:remove()
    self.task?:cancel()

    local scope = self.scope
    local refresh = ls.task.create()
    self.task = refresh
    refresh
        ---@async
        : executeSync(function (task)
            ls.scope.waitReady(scope.uri)
            local prog <close> = ls.progress.create(scope.uri, ('正在诊断工作区: %s'):format(scope.name), 0.1)
            prog:onCancel(function ()
                task:cancel()
            end)

            local uris = {}
            for _, uri in ipairs(scope.uris) do
                uris[#uris+1] = uri
            end
            for uri in pairs(scope.documents) do
                local found = false
                for _, known in ipairs(uris) do
                    if known == uri then
                        found = true
                        break
                    end
                end
                if not found then
                    uris[#uris+1] = uri
                end
            end
            table.sort(uris)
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

            for i, uri in ipairs(uris) do
                local document = scope:getDocument(uri)
                if document then
                    local diagnostic = document.diagnostic
                    if not diagnostic then
                        diagnostic = New 'Feature.Diagnostic.File' (scope, uri)
                        document.diagnostic = diagnostic
                    end
                    local fileResults, err = diagnostic:refreshNow():awaitChild()
                    if err then
                        task:reject(err)
                        return
                    end
                    results[uri] = fileResults
                end

                prog:setMessage(('%d/%d'):format(i, total))
                prog:setPercentage(i / total * 100)
                task:delay()
            end

            task:resolve(results)
        end)

    return refresh
end
