local converter = require 'feature.diagnostic.converter'

---@class Feature.Diagnostic.File: Class.Base
---@field uri Uri
---@field scope Scope
---@field contributions Feature.Diagnostic[]
---@field lastResults Feature.Diagnostic[]?
---@field version integer
---@field generation integer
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
---@private
---@type Feature.Diagnostic[]?
M.pullResults = nil

---@param scope Scope
---@param uri Uri
function M:__init(scope, uri)
    self.scope = scope
    self.uri = uri
    self.contributions = {}
end

function M:__del()
    self.refreshTask?:reject(ls.task.REJECT_CANCELED)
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
function M:refreshThrottle(delay)
    if self.refreshTimer then
        return
    end
    self.refreshTimer = ls.timer.wait(delay, function ()
        self.refreshTimer = nil
        self:refreshNow()
    end)
end

---@param callback? fun(results: Feature.Diagnostic[])
---@return Task
function M:refreshNow(callback)
    self.refreshTask?:reject(ls.task.REJECT_CANCELED)
    self.refreshTask = ls.task.create()
        ---@async
        : execute(function (task)
            local uri = self.uri
            local document = self.scope:getDocument(uri)
            if not document then
                task:resolve({})
                return
            end
            local snapshot, _, scope = ls.feature.helper.awaitSnapshot(uri)
            if not snapshot or not scope then
                task:resolve({})
                return
            end
            local generation = scope.vm.generation
            local version = document.version
            if  self.pullResults
            and self.version == version
            and self.generation == generation then
                task:resolve(self.pullResults)
                return
            end
            self:stop()
            self.contributions = {}
            local results = ls.feature.diagnostic(uri, function (item)
                self:contribute(item)
            end)

            self.pullResults = results
            self.version = version
            self.generation = generation
            task:resolve(results)
        end)
        : onResolved(function (result)
            self:pushNow()
            callback?(result)
        end)

    return self.refreshTask
end

---@package
M.pushTimer = nil

function M:schedulePush()
    if self.pushTimer then
        return
    end
    self.pushTimer = ls.timer.wait(0.2, function ()
        self.pushTimer = nil
        self:pushNow()
    end)
end

---@param results Feature.Diagnostic[]
---@return Feature.Diagnostic[]
local function organize(results)
    table.sort(results, function (a, b)
        if a.start == b.start then
            return a.finish < b.finish
        end
        return a.start < b.start
    end)

    local deduped = {}
    local i = 1
    while i <= #results do
        local best = results[i]
        local j = i + 1
        while j <= #results
        and results[j].start == best.start
        and results[j].finish == best.finish do
            if results[j].level < best.level then
                best = results[j]
            end
            j = j + 1
        end
        deduped[#deduped+1] = best
        i = j
    end
    return deduped
end

function M:pushNow()
    self.pushTimer?:remove()
    self.pushTimer = nil
    local results = organize(self.contributions)
    if ls.util.equal(self.lastResults, results) then
        return
    end
    self.lastResults = results

    local server = ls.server
    if not server then
        return
    end
    local items = {}
    if #results > 0 then
        local document = self.scope:getDocument(self.uri)
        if not document then
            return
        end
        items = converter.convert(document, results, server.positionEncoding)
    end
    server.client:notify('textDocument/publishDiagnostics', {
        uri         = self.uri,
        diagnostics = items,
    })
end

function M:remove()
    Delete(self)
end
