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
    self.task?:reject(ls.task.REJECT_CANCELED)

    local scope = self.scope
    self.task = ls.task.create()
        ---@async
        : execute(function (task)
            ls.scope.waitReady(scope.uri)
            local prog <close> = ls.progress.create(scope.uri, ('正在诊断工作区: %s'):format(scope.name), 0.1)
            prog:onCancel(function ()
                task:reject(ls.task.REJECT_CANCELED)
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
                    local fileResults, err = diagnostic:refreshNow():await()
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

    return self.task
end
