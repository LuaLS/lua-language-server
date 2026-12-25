local native = require 'luals.native'
local thread = require 'bee.thread'
local channel = require 'bee.channel'
local createChannel = require 'tools.channel'.create
local serialization = require 'bee.serialization'
local memory = require 'tools.memory'

local run = [[
local path, name, data, id, slot, jobs, single = ...
package.path = path
local out = require 'bee.channel'.query(name)
local clock = require 'bee.time'.monotonic
local nextReport = 0
local processed
local function report(completed)
    processed = completed or processed
    local now = clock()
    if now < nextReport then return end
    nextReport = now + 100
    out:push('memory', slot, collectgarbage('count'), processed)
end
local ok, err = xpcall(function ()
    report()
    local response = require 'feature.diagnostic.worker' (data, jobs, report, function (files)
        out:push('modules', slot, files)
    end, name .. ':' .. slot)
    if single then require 'luals.native'.endGraphTransfer(id) end
    out:push(true, slot, response, response and #jobs)
end, debug.traceback)
if not ok then out:push(false, slot, err) end
]]

local supervise = [[
local source, path, name, data, id, queues = ...
local thread = require 'bee.thread'
local out = require 'bee.channel'.query(name)
out:push('monitor', 0, collectgarbage('count'))
local handles = {}
for slot, jobs in ipairs(queues) do
    local ok, worker = pcall(thread.create, source, path, name, data, id, slot, jobs, #queues == 1)
    if ok then
        handles[#handles+1] = worker
    else
        out:push(false, slot, worker)
    end
end
for _, worker in ipairs(handles) do thread.wait(worker) end
if #queues > 1 then require 'luals.native'.endGraphTransfer(id) end
out:push('closed')
]]

local M = {}
---@type table<string, fun()>
local running = {}
---@type Task?
local group

--- 服务退出前撤销共享读取，等待临时线程退出。
function M.shutdown()
    for _, finish in pairs(running) do finish() end
end

--- 大批次轮流使用整组线程。避免另一个根刚好占满额度时把后续整轮锁成单线程。
---@async
---@return fun() release
function M.reserve()
    if group then
        local wait <close> = ls.watch.begin('wait-workers')
        while group do group:await() end
        wait?:finish()
    end
    local owner = ls.task.create()
    group = owner
    return function ()
        group = nil
        owner:resolve()
    end
end

---@param options Feature.Diagnostic.Input
---@param queues Uri[][]
---@param work Feature.Diagnostic.Parallel
---@param release? fun()
function M.launch(options, queues, work, release)
    local id = options.id
    local name = 'diagnostic-' .. id
    local monitor = name .. '-monitor'
    local bytes = serialization.packstring(options)
    local out = assert(createChannel(name))
    local ok, handle = pcall(thread.create, supervise, run, package.path, name, bytes, id, queues)
    if not ok then
        channel.destroy(name)
        error(handle)
    end
    ls.watch.event('launch', name .. ' slots=' .. #queues)
    local promise, preview = work.promise, work.modulePreview
    local count = #queues
    local answers, names, completed = {}, {}, {}
    local reports, previews, used = 0, 0, 0
    local modules = {}
    for slot = 1, count do
        names[slot] = slot == 1 and name or name .. '-' .. slot
    end

    local timer = ls.timer.loop(0.01, function ()
        while true do
            local received, event, slot, value, current = out:pop()
            if not received then return end
            local progress = work.onProgress
            if current and progress and current > (completed[slot] or 0) then
                used = used + current - (completed[slot] or 0)
                completed[slot] = current
                progress(used)
            end
            if event == 'closed' then
                running[name]()
                if IsValid(promise) then promise:resolve(reports == count and answers or false) end
                return
            elseif event == 'monitor' then
                memory.report(monitor, value)
            elseif event == 'memory' then
                local worker = names[slot]
                if worker then memory.report(worker, value) end
            elseif event == 'modules' then
                ls.watch.event('modules', name .. ':' .. slot)
                if value and preview and IsValid(preview) then
                    for uri, loads in pairs(value) do modules[uri] = loads end
                    previews = previews + 1
                    if previews == count then preview:resolve(modules) end
                end
            elseif not event then
                ls.watch.event('worker-error', name .. ':' .. slot)
                if IsValid(promise) then log.warn(value) end
            elseif value then
                ls.watch.event('received', name .. ':' .. slot)
                answers[slot] = value
                reports = reports + 1
                if count == 1 and IsValid(promise) then promise:resolve(answers) end
            end
        end
    end)
    running[name] = function ()
        running[name] = nil
        preview?:cancel()
        timer:remove()
        native.endGraphTransfer(id)
        thread.wait(handle)
        ls.watch.event('joined', name)
        release?()
        for _, worker in ipairs(names) do memory.report(worker) end
        memory.report(monitor)
        channel.destroy(name)
    end
end

return M
