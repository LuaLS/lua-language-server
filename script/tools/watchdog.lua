local channel = require 'bee.channel'
local thread = require 'bee.thread'
local clock = require 'bee.time'.monotonic
local M = {}

local name = 'luals-watchdog'
local tokens = name .. '-permits'
local owner = 'main'
local serial = 0
local dropped = 0
---@type bee.channel.box?
local queue
---@type bee.channel.box?
local permits
---@type lightuserdata?
local handle
---@type Timer?
local pulse

local function send(event, id, label, detail)
    if not queue or not permits then return false end
    if event ~= 'done' and event ~= 'cancel' and not permits:pop() then
        dropped = dropped + 1
        return false
    end
    queue:push(clock(), event, id, label, detail, dropped)
    dropped = 0
    return true
end

---@class Watchdog.Span
---@field id string
---@field finished? boolean
local Span = {}
Span.__index = Span

--- 更新当前步骤供卡顿快照读取。
---@param stage string
---@param detail? string|integer
function Span:stage(stage, detail)
    send('stage', self.id, stage, detail)
end

--- 标记操作正常完成。
---@param result? string|integer
function Span:finish(result)
    if self.finished then return end
    self.finished = true
    send('done', self.id, result)
end

function Span:__close()
    if not self.finished then
        self.finished = true
        send('cancel', self.id)
    end
end

--- 在当前线程登记操作，离开作用域时未完成的操作按取消记录。
---@param kind string
---@param subject? string|integer
---@return Watchdog.Span?
function M.begin(kind, subject)
    if not queue then return nil end
    serial = serial + 1
    local id = owner .. '/' .. serial
    if not send('begin', id, kind, subject) then return nil end
    return setmetatable({ id = id }, Span)
end

--- 记录一个无需等待完成的事件。
---@param label string
---@param detail? string|integer
function M.event(label, detail)
    send('event', owner, label, detail)
end

local function stack(elapsed)
    send('stack', owner, elapsed .. 'ms', debug.traceback('', 2))
end

--- 连接服务端创建的看护通道。
---@param worker string
function M.attach(worker)
    owner = worker
    queue = channel.query(name)
    permits = channel.query(tokens)
    if queue and permits then
        ls.await.observeSlowSteps(stack)
    end
end

local run = [[
local path, name, tokens, output, limit, timeout = ...
package.path = path
require 'utility'.enableFormatString()
require 'bee.thread'.setname('watchdog')
local channel = require 'bee.channel'
local err = require 'tools.watchdog-writer'(output, channel.query(name), channel.query(tokens), limit, timeout)
if err then
    local message = 'Watchdog log unavailable: ' .. output .. ' (' .. err .. ')'
    local logger = channel.query('log')
    if logger then
        logger:push('watchdog', os.date('%m-%d %H:%M:%S'), 'warn', 'watchdog', message)
    else
        io.stderr:write(message, '\n')
    end
end
]]

--- 发送主线程心跳及当前工作区进度。
---@param server LanguageServer
function M.heartbeat(server)
    local state = {}
    local transport = server.transport
    if transport then
        state[#state+1] = 'RPC in={} out={}' % {
            ls.util.countTable(transport.pendingMap), ls.util.countTable(transport.requestMap),
        }
    end
    for _, scope in ipairs(server.scopes) do
        local status = scope.diagnosticStatus
        if status and status.state == 'running' then
            state[#state+1] = '{} {}/{}' % { scope.name, status.current, status.total }
        end
    end
    send('beat', owner, table.concat(state, ' '))
end

--- 在工作区日志选定后启动独立看护，失败时语言服务继续运行。
---@param server LanguageServer
---@param path string
---@param timeout? integer
---@return boolean
function M.start(server, path, timeout)
    if handle then return false end
    local create = require 'tools.channel'.create
    local out = create(name)
    if not out then return false end
    local credits = create(tokens)
    if not credits then
        channel.destroy(name)
        return false
    end
    for _ = 1, 4096 do credits:push(true) end
    local ok, worker = pcall(thread.create, run, package.path, name, tokens, path, 2 * 1024 * 1024, timeout or 5000)
    if not ok then
        channel.destroy(name)
        channel.destroy(tokens)
        return false
    end
    handle = worker
    M.attach('main')
    pulse = ls.timer.loop(1, function () M.heartbeat(server) end)
    return true
end

--- 停止心跳并等待已提交的现场记录落盘。
function M.stop()
    if not handle or not queue then return end
    if pulse then pulse:remove() end
    ls.await.observeSlowSteps(nil)
    queue:push(clock(), 'stop')
    thread.wait(handle)
    channel.destroy(name)
    channel.destroy(tokens)
    handle, pulse, queue, permits = nil, nil, nil, nil
end

return M
