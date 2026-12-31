local guide = require 'parser.guide'
local clock = require 'luals.native'
local slowThresholdMs <const> = 500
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
    if running > slowThresholdMs * 1000 then
        stats.slow = stats.slow + 1
        stats.peak = math.max(stats.peak, running)
    end
end

local phases = { { 'initialization', 'Initialization' }, { 'callback', 'Callback' } }
local events = { value = 'Evaluation', hover = 'Hover', definition = 'Definition', completion = 'Completion' }

--- 为一个别名分段定位统计和诊断范围，不编译回调。
---@param ast LuaParser.Ast
---@param id integer
---@param event string
---@param body string
---@return table
function M.aliasEntry(ast, id, event, body)
    local first, last = guide.getRange(ast, id)
    local offset = ast.customOffsets?[id]?[event] or first
    return {
        event = event, cache = {},
        block = {
            alias = true, body = body,
            start = event == 'value' and first or offset,
            bodyStart = offset,
            finish = math.max(last, offset + #body),
        },
    }
end

---@param headers table<integer, string>
---@return table<string, integer|false>
local function uniqueHeaders(headers)
    local ids = {}
    for id, header in pairs(headers) do
        if ids[header] == nil then
            ids[header] = id
        else
            ids[header] = false
        end
    end
    return ids
end

--- 快照替换时只为声明与正文均未变的别名分段保留累计值。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
function M.retainAliases(vm, uri, ast)
    local old = vm.files[uri]
    local aliases = vm.metaAliases
    if not old or not aliases then return end
    local previous = aliases[old]
    if not previous then return end
    local before, after, offsets = old.customHeaders, ast.customHeaders, ast.customOffsets
    if not before or not after or not offsets then return end
    local oldIds = uniqueHeaders(before)
    local entries = {}
    for header, id in pairs(uniqueHeaders(after)) do
        local prior = oldIds[header]
        if id and prior then
            for event in pairs(offsets[id]) do
                local entry = previous[event .. prior]
                local body = event == 'value' and ast.data[id] or ast.customSections[id]?[event]
                if entry?.callback and body and body == entry.block.body then
                    local retained = M.aliasEntry(ast, id, event, body)
                    retained.callback = entry.callback
                    entries[event .. id] = retained
                end
            end
        end
    end
    if next(entries) then aliases[ast] = entries end
end

--- 按源码位置收集当前快照中的别名回调，展示时可包含还未求值的入口。
---@param vm VM
---@param uri Uri
---@param includeIdle? boolean
---@return table[]
function M.aliasEntries(vm, uri, includeIdle)
    local entries = {}
    local ast = vm.files[uri]
    local executed = vm.metaAliases?[ast]
    if includeIdle and ast?.customOffsets and (vm.enableCustomAliases or vm.trustedCustomSnapshots[ast]) then
        for id, sections in pairs(ast.customOffsets) do
            for event, offset in pairs(sections) do
                local start = event == 'value' and guide.getRange(ast, id) or offset
                entries[#entries+1] = executed?[event .. id] or { event = event, block = { start = start } }
            end
        end
    elseif executed then
        for _, entry in pairs(executed) do entries[#entries+1] = entry end
    end
    table.sort(entries, function (a, b)
        if a.block.start == b.block.start then return a.event < b.event end
        return a.block.start < b.block.start
    end)
    return entries
end

---@param label string
---@param stats? Meta.Timing
---@return string
local function title(label, stats)
    if not stats then
        return ~'{} · Executions 0 | CPU time 0 ms | Wall time 0 ms' % { label }
    end
    return ~'{} · Executions {} | CPU time {%.3f} ms (avg {%.3f} ms) | Wall time {%.3f} ms (avg {%.3f} ms)' % {
        label, stats.count,
        stats.running / 1000, stats.running / stats.count / 1000,
        stats.wall / 1000, stats.wall / stats.count / 1000,
    }
end

--- 输出元编程入口分阶段的累计耗时与均值。
---@param vm VM
---@param uri Uri
---@param emit function
function M.lenses(vm, uri, emit)
    for _, entry in ipairs(vm.meta?.files[uri] or {}) do
        if entry.initialization then
            emit(entry.block.start, title(~'Initialization', entry.initialization))
        end
        if entry.fn then
            emit(entry.block.start, title(~'Callback', entry.callback))
        end
    end
    for _, entry in ipairs(M.aliasEntries(vm, uri, true)) do
        emit(entry.block.start, title(ls.locale.get(events[entry.event]), entry.callback))
    end
end

--- 按阶段报告单次协程运行时间超过阈值的最慢执行。
---@param entry table
---@param accept function
function M.diagnostics(entry, accept)
    for index, phase in ipairs(phases) do
        local stats = entry[phase[1]]
        if stats and stats.slow > 0 then
            local block = entry.block
            local start = index == 1 and block.start or block.bodyStart
            local finish = block.finish
            local first = index == 2 and block.body?:find('%S')
            if first then
                start = block.bodyStart + first - 1
                finish = block.bodyStart + (block.body:find('[\r\n]', first) or #block.body+1) - 1
            end
            accept {
                code = 'slow-metaprogram',
                start = start,
                finish = finish,
                message = ~'{} peak CPU time was {%.3f} ms. Executions over {} ms: {}.' % {
                    ls.locale.get(phase[2]), stats.peak / 1000, slowThresholdMs, stats.slow,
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
