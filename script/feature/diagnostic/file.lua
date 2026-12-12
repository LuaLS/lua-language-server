local converter = require 'feature.diagnostic.converter'
local track = require 'feature.diagnostic.generation'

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
function M:refreshThrottle(delay)
    self.refreshTask?:cancel()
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
    self.refreshTimer?:remove()
    self.refreshTimer = nil
    self.refreshTask?:cancel()
    local refresh = ls.task.create()
    self.refreshTask = refresh
    refresh
        : onRejected(function ()
            self:stop()
            self.contributions = {}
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
            local generation = scope.vm.generation
            track(scope.vm, task)
            local version = document.version
            if  self.pullResults
            and self.version == version
            and self.generation == generation then
                self.contributions = table.move(self.pullResults, 1, #self.pullResults, 1, {})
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

    return refresh
end

---@package
M.pushTimer = nil

function M:schedulePush()
    if ls.server?.pullDiagnostics then
        return
    end
    if self.pushTimer then
        return
    end
    self.pushTimer = ls.timer.wait(0.2, function ()
        self.pushTimer = nil
        self:pushNow()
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

function M:pushNow()
    if ls.server?.pullDiagnostics then
        return
    end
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
