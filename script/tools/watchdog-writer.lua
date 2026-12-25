local clock = require 'bee.time'.monotonic
local select = require 'bee.select'
local roll = require 'tools.log-roll'

local waitsForDiagnostics = {
    ['workspace/diagnostic'] = true,
    ['textDocument/diagnostic'] = true,
    ['wait-workers'] = true,
    ['wait-modules'] = true,
    ['wait-results'] = true,
}

local function clean(value)
    local text = tostring(value or '')
    if #text > 512 then text = '...' .. text:sub(-509) end
    return (text:gsub('[%c]', ' '))
end

---@class Watchdog.Entry
---@field kind string
---@field subject string
---@field started integer
---@field changed integer
---@field stage string
---@field detail string

--- 独立消费各线程的现场记录，主线程停止调度时仍能写出最后已知状态。
---@param path string
---@param queue bee.channel.box
---@param permits bee.channel.box
---@param limit integer
---@param timeout integer
---@return string? errorMessage
return function (path, queue, permits, limit, timeout)
    local file, err = io.open(path, 'wb')
    if not file then return tostring(err) end
    local bytes = 0
    local started = clock()
    local beat, lastFlush, lastReport = started, started, started
    local wall = require 'bee.time'.time() - started
    local second, stamp
    local nextCheck = started
    local dirty = false
    local stalled = false
    local missedBeat = false
    local status = ''
    ---@type table<string, Watchdog.Entry>
    local active = {}

    local function write(now, message)
        if not file then return end
        local timestamp = wall + now
        local current = timestamp // 1000
        if second ~= current then
            second = current
            stamp = os.date('%Y-%m-%d %H:%M:%S', current)
        end
        local line = '{}.{%03d} {}\n' % { stamp, timestamp % 1000, message }
        if bytes + #line > limit then
            file, err = roll(path, file)
            if not file then return end
            bytes = 0
        end
        local written, message = file:write(line)
        if not written then
            err = message
            file:close()
            file = nil
            return
        end
        bytes = bytes + #line
        dirty = true
    end

    local function snapshot(now, reason)
        write(now, '{} mainHeartbeat={}ms {}' % { reason, now - beat, status })
        for id, item in pairs(active) do
            write(now, '  {} {} {} elapsed={}ms stage={} {} unchanged={}ms' % {
                id, item.kind, item.subject, now - item.started,
                item.stage, item.detail, now - item.changed,
            })
        end
        lastReport = now
    end

    local function check(now, stopping)
        if now < nextCheck and not stopping then return end
        nextCheck = now + math.min(250, timeout)
        local silent = now - beat >= timeout
        local stuck = silent
        if not silent then
            local waiting, advancing = false, false
            for _, item in pairs(active) do
                if now - item.changed < timeout then
                    if item.kind == 'workspace' or item.kind == 'worker' then advancing = true end
                elseif waitsForDiagnostics[item.kind] then
                    waiting = true
                else
                    stuck = true
                    break
                end
            end
            stuck = stuck or waiting and not advancing
        end
        local alert = stuck and (not stalled or silent and not missedBeat or now - lastReport >= 60000)
        missedBeat = silent
        if alert then
            snapshot(now, 'NO PROGRESS')
        elseif not stuck and stalled then
            write(now, 'progress resumed')
        elseif next(active) and now - lastReport >= 60000 then
            snapshot(now, 'status')
        end
        stalled = stuck
        if dirty and file and (alert or now - lastFlush >= 1000) then
            local flushed, message = file:flush()
            if not flushed then
                err = message
                file:close()
                file = nil
                return
            end
            dirty = false
            lastFlush = now
        end
    end

    local function receive(now, event, id, name, detail, lost)
        if lost > 0 then
            write(now, 'dropped {} events on {}' % { lost, id })
        end
        if event == 'beat' then
            beat = now
            status = clean(name)
        elseif event == 'begin' then
            local subject = clean(detail)
            active[id] = { kind = name, subject = subject, started = now, changed = now, stage = 'start', detail = '' }
            write(now, '{} begin {} {}' % { id, name, subject })
        elseif event == 'stage' then
            local item = active[id]
            if item then
                item.stage = name
                item.detail = clean(detail)
                item.changed = now
            end
        elseif event == 'done' or event == 'cancel' then
            local item = active[id]
            active[id] = nil
            if item then
                write(now, '{} {} {}ms {} {}' % { id, event, now - item.started, item.stage, clean(name) })
            end
        elseif event == 'stack' then
            write(now, '{} stack {}\n{}' % { id, name, detail:sub(1, 8192) })
        else
            write(now, '{} {} {}' % { id, name, clean(detail) })
        end
    end

    local events = select.create()
    assert(events:event_add(queue:fd(), select.SELECT_READ))
    write(started, 'LuaLS watchdog started')
    local stop = false
    while not stop and file do
        for _ in events:wait(math.min(250, timeout)) do
            for _ = 1, 512 do
                local ok, now, event, id, name, detail, lost = queue:pop()
                if not ok then break end
                if event == 'stop' then
                    stop = true
                    break
                end
                receive(now, event, id, name, detail, lost)
                if event ~= 'begin' then permits:push(true) end
            end
        end
        if file then check(clock(), stop) end
    end
    events:close()
    if file then
        if next(active) then snapshot(clock(), 'shutdown') end
        write(clock(), 'watchdog stopped')
        if file then
            local closed, message = file:close()
            if closed then return nil end
            err = message
        end
    end
    return err or 'Unable to write watchdog log'
end
