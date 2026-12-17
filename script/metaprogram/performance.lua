local clock = require 'luals.native'
---@type table<thread, Meta.TimingFrame>
local active = setmetatable({}, { __mode = 'k' })
local M = {}

---@class Meta.Timing
---@field running integer
---@field wall integer
---@field count integer
---@field slow integer
---@field peak integer

---@class Meta.TimingFrame
---@field parent? Meta.TimingFrame
---@field entry table
---@field phase string
---@field wall integer
---@field started? integer
---@field running integer

---@param frame Meta.TimingFrame
local function detach(frame)
    local co = coroutine.running()
    if active[co] == frame then
        active[co] = frame.parent
    end
end

local frameMT = { __close = detach }

--- 结算当前协程各层入口的运行区间。
---@param co thread
function M.pause(co)
    local frame = active[co]
    if not frame then return end
    local now = clock.wall()
    while frame do
        if frame.started then
            frame.running = frame.running + now - frame.started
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
    local now = clock.wall()
    while frame do
        frame.started = now
        frame = frame.parent
    end
end

--- 开始记录一次初始化或回调。
---@param entry table
---@param phase string
---@return Meta.TimingFrame
function M.start(entry, phase)
    local co = coroutine.running()
    local now = clock.wall()
    local frame = setmetatable({
        parent  = active[co],
        entry   = entry,
        phase   = phase,
        wall    = now,
        started = now,
        running = 0,
    }, frameMT)
    active[co] = frame
    return frame
end

--- 将一次执行按微秒计入原入口，并更新本阶段的超限记录。
---@param frame Meta.TimingFrame
function M.finish(frame)
    local now = clock.wall()
    detach(frame)
    local running = frame.running
    if frame.started then running = running + now - frame.started end
    local entry, phase = frame.entry, frame.phase
    local stats = entry[phase] or { count = 0, running = 0, wall = 0, slow = 0, peak = 0 }
    entry[phase] = stats
    stats.count = stats.count + 1
    stats.running = stats.running + running
    stats.wall = stats.wall + (now - frame.wall)
    if running > 50000 then
        stats.slow = stats.slow + 1
        stats.peak = math.max(stats.peak, running)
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
                emit(entry.block.start, '{} {} 次 · 协程运行 {%.3f} ms（均 {%.3f}） · wall {%.3f} ms（均 {%.3f}）' % {
                    entry.block.alias and entry.event or phase[2], stats.count,
                    stats.running / 1000, stats.running / stats.count / 1000,
                    stats.wall / 1000, stats.wall / stats.count / 1000,
                })
            end
        end
    end
    for _, entry in ipairs(vm.meta?.files[uri] or {}) do show(entry) end
    for _, entry in ipairs(M.aliasEntries(vm, uri)) do show(entry) end
end

--- 按阶段报告单次协程运行时间超过阈值的最慢执行。
---@param entry table
---@param accept function
function M.diagnostics(entry, accept)
    for index, phase in ipairs(phases) do
        local stats = entry[phase[1]]
        if stats and stats.slow > 0 then
            local block = entry.block
            local finish = block.finish
            if index == 2 and block.body then
                finish = block.bodyStart + (block.body:find('[\r\n]') or #block.body+1) - 1
            end
            accept {
                code = 'slow-metaprogram',
                start = index == 1 and block.start or block.bodyStart,
                finish = finish,
                message = '{}单次协程运行时间最高 {%.3f} ms，超过 50 ms 共 {} 次。' % {
                    phase[2], stats.peak / 1000, stats.slow,
                },
            }
        end
    end
end

ls.await.observeExecution {
    resume = M.resume,
    pause = M.pause,
}
return M
