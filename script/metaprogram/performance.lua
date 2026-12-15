local clock = require 'luals.native'
local active = setmetatable({}, { __mode = 'k' })
local M = {}

---@class Meta.Timing
---@field cpu integer
---@field wall integer
---@field count integer
---@field slow integer
---@field peak integer

--- 暂停当前协程各层入口的线程 CPU 计时。
---@param co thread
function M.pause(co)
    local frame = active[co]
    if not frame then return end
    local now = clock.cpu()
    while frame do
        if frame.started and now then
            frame.cpu = frame.cpu + now - frame.started
        end
        frame.started = nil
        frame = frame.parent
    end
end

--- 恢复入口计时，不包含其他任务占用线程的时间。
---@param co thread
function M.resume(co)
    local frame = active[co]
    if not frame then return end
    local now = clock.cpu()
    while frame do
        frame.started = now
        frame = frame.parent
    end
end

--- 开始记录一次初始化或回调。
---@param entry table
---@param phase string
---@return table
function M.start(entry, phase)
    local co = coroutine.running()
    local frame = { parent = active[co], cpu = 0, entry = entry, phase = phase, wall = clock.wall(), started = clock.cpu() }
    active[co] = frame
    return frame
end

--- 将一次执行按微秒计入原入口，并更新本阶段的超限记录。
---@param frame table
function M.finish(frame)
    local now = clock.cpu()
    local elapsed = clock.wall() - frame.wall
    active[coroutine.running()] = frame.parent
    local cpu = frame.cpu
    if frame.started and now then cpu = cpu + now - frame.started end
    local entry, phase = frame.entry, frame.phase
    local stats = entry[phase] or { count = 0, cpu = 0, wall = 0, slow = 0, peak = 0 }
    entry[phase] = stats
    stats.count = stats.count + 1
    stats.cpu = stats.cpu + cpu
    stats.wall = stats.wall + elapsed
    if cpu > 50000 then
        stats.slow = stats.slow + 1
        stats.peak = math.max(stats.peak, cpu)
    end
end

local phases = { { 'initialization', '初始化' }, { 'callback', '回调' } }

--- 按源码位置收集当前快照中已执行的别名回调。
---@param vm VM
---@param uri Uri
---@return table[]
function M.aliasEntries(vm, uri)
    local entries = {}
    for _, entry in pairs(vm.metaAliases?[vm.files[uri]] or {}) do
        entries[#entries+1] = entry
    end
    table.sort(entries, function (a, b)
        if a.block.start == b.block.start then return a.event < b.event end
        return a.block.start < b.block.start
    end)
    return entries
end

--- 输出元编程入口分阶段的累计耗时与均值。
---@param vm VM
---@param uri Uri
---@param emit function
function M.lenses(vm, uri, emit)
    local function show(entry)
        for _, phase in ipairs(phases) do
            local stats = entry[phase[1]]
            if stats then
                emit(entry.block.start, '{} {} 次 · CPU {%.3f} ms（均 {%.3f}） · wall {%.3f} ms（均 {%.3f}）' % {
                    entry.block.alias and entry.event or phase[2], stats.count,
                    stats.cpu / 1000, stats.cpu / stats.count / 1000,
                    stats.wall / 1000, stats.wall / stats.count / 1000,
                })
            end
        end
    end
    for _, entry in ipairs(vm.meta?.files[uri] or {}) do show(entry) end
    for _, entry in ipairs(M.aliasEntries(vm, uri)) do show(entry) end
end

--- 按阶段报告单次 CPU 时间超过阈值的最慢执行。
---@param entry table
---@param accept function
function M.diagnostics(entry, accept)
    for index, phase in ipairs(phases) do
        local stats = entry[phase[1]]
        if stats and stats.slow > 0 then
            local block = entry.block
            accept {
                code = 'slow-metaprogram',
                start = index == 1 and block.start or block.bodyStart,
                finish = block.finish,
                message = '{}单次 CPU 时间最高 {%.3f} ms，超过 50 ms 共 {} 次。' % {
                    phase[2], stats.peak / 1000, stats.slow,
                },
            }
        end
    end
end

ls.await.observeExecution(M)
return M
