local time = require 'bee.time'
local native = require 'luals.native'

---@class LanguageServer
local M = Class 'LanguageServer'

local idleSeconds = 5
local minGrowthKB = 64 * 1024

local pressureKB = 384 * 1024
local recoveryKB = 256 * 1024

---@param server LanguageServer
local function restoreCollector(server)
    local saved = server.savedGC
    if not saved then return end
    collectgarbage('param', 'pause', saved.pause)
    collectgarbage('param', 'stepmul', saved.stepmul)
    server.savedGC = nil
end

---@param server LanguageServer
---@param heapKB number
local function adjustCollector(server, heapKB)
    if server.savedGC then
        if heapKB <= recoveryKB then restoreCollector(server) end
    elseif heapKB >= pressureKB then
        server.savedGC = {
            pause   = collectgarbage('param', 'pause', 100),
            stepmul = collectgarbage('param', 'stepmul', 200),
        }
    end
end

--- 停止空闲回收，恢复主线程原有的增量回收参数。
function M:stopIdleGC()
    self.idleGCTimer?:remove()
    self.idleGCTimer = nil
    restoreCollector(self)
end

--- 计算事件循环、任务和工作区都空闲的连续时长。
---@return number seconds
---@return integer? since # 本轮空闲开始时的单调时钟毫秒数
function M:getIdleTime()
    local tasks = ls.task.idleSince()
    local loop = ls.eventLoop.idleSince()
    if self.status ~= 'initialized' or not tasks or not loop then
        return 0, nil
    end
    for _, scope in ipairs(self.scopes) do
        if not scope.ready or scope.loadingProgress then
            return 0, nil
        end
    end
    local since = math.max(tasks, loop)
    return (time.monotonic() - since) / 1000, since
end

local sliceMS = 4
local stepInterval = 0.008

---@async
---@param scope Scope
---@param checkpoint async fun()
local function compactFiles(scope, checkpoint)
    local vm = scope.vm
    if not native.packColdData or not scope.loaded or not vm then return end
    local snapshots = require 'parser.shared-snapshot'
    local class = require 'class'
    for _, uri in ipairs(scope.uris) do
        if next(vm.evaluations) then return end
        local ast = vm.files[uri]
        local file = ls.file.get(uri)
        if ast and file and not file:isOpenedByClient()
        and not vm.trustedCustomSnapshots[ast] and scope:findRoot(uri)?.kind == 'workspace' then
            local doc = scope.documents[uri]
            if doc and (rawget(doc, 'positionConverter') or rawget(doc, 'words')) then
                class.flush(doc)
            end
            file:compactServerText()
            snapshots.compact(ast, not vm.graphs[uri] and not vm:hasGraphReferences(uri))
        end
        checkpoint()
    end
end

---@param server LanguageServer
---@return fun(): boolean
local function collector(server)
    local deadline = 0
    ---@async
    local function checkpoint()
        if time.monotonic() >= deadline then
            coroutine.yield(false)
        end
    end
    local worker = coroutine.create(function () ---@async
        for _, scope in ipairs(server.scopes) do
            scope.vm?:compactIdle(checkpoint)
            compactFiles(scope, checkpoint)
            checkpoint()
        end
        for _ = 1, 2 do
            repeat
                local finished = collectgarbage('step', 0)
                checkpoint()
            until finished
        end
        native.trimHeap?()
        return true
    end)
    return function ()
        deadline = time.monotonic() + sliceMS
        local ok, finished = coroutine.resume(worker)
        if not ok then error(finished, 0) end
        return finished
    end
end

--- 合并各工作区的回收请求，只有同一段空闲才继续上一轮压缩和回收。
function M:startIdleGC()
    local baseline = collectgarbage('count')
    local checked
    local start, before, last = 0, 0, 0
    ---@type (fun(): boolean)?
    local advance

    local function poll()
        if self.status == 'shutdown' then return end
        local heapKB = collectgarbage('count')
        adjustCollector(self, heapKB)
        local seconds, since = self:getIdleTime()
        if advance and since ~= checked then
            advance = nil
        end
        if seconds >= idleSeconds and since ~= checked then
            checked = since
            before = heapKB
            if self.pendingFullGC or before - baseline >= math.max(minGrowthKB, baseline / 4) then
                self.pendingFullGC = true
                start = time.monotonic()
                last = 0
                advance = collector(self)
            end
        end
        local step = advance
        if step and time.monotonic() > last then
            local finished = step()
            last = time.monotonic()
            if finished then
                advance = nil
                self.pendingFullGC = nil
                baseline = collectgarbage('count')
                log.info('[Idle GC] {%.2f} -> {%.2f} MiB in {} ms' % { before / 1024, baseline / 1024, last - start })
            end
        end
        self.idleGCTimer = ls.timer.wait(advance and stepInterval or 1, poll)
    end
    self.idleGCTimer = ls.timer.wait(1, poll)
end
