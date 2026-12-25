local beeTime = require 'bee.time'

local nextToken = ls.util.counter()

---@type table<integer|string, Progress>
local allProgress = {}

---@return LanguageClient?
local function getClient()
    local server = ls.server
    if not server then
        return nil
    end
    return server.client
end

---@param uri Uri?
---@return boolean
local function isProgressBarEnabled(uri)
    if not uri then
        return true
    end
    local scope = ls.scope.find(uri)
    if not scope then
        return true
    end
    return scope.config:get(uri, 'Lua.window.progressBar') ~= false
end

---@class Progress: Class.Base
---@field package _uri         Uri?
---@field package _token       integer|string
---@field package _provided? boolean
---@field package _title       string
---@field package _message     string?
---@field package _creating? boolean
---@field package _removed     boolean
---@field package _clock       number
---@field package _delay       number
---@field package _percentage  number
---@field package _showed      boolean
---@field package _dirty       boolean
---@field package _updated     number
---@field package _onCancel    fun(prog: Progress)?
local M = Class 'Progress'

M._removed    = false
M._clock      = 0.0
M._delay      = 0.0
M._percentage = 0.0
M._showed     = false
M._dirty      = true
M._updated    = 0.0

local updateTimer

local function updateAll()
    for _, prog in pairs(allProgress) do
        if not prog:isRemoved() then
            prog:update()
        end
    end
end

---@param uri Uri?
---@param title string
---@param delay number
---@param token? string|integer
function M:__init(uri, title, delay, token)
    self._provided = token ~= nil
    self._token = token or 'lua-progress-{}' % { nextToken() }
    self._title = title
    self._clock = beeTime.monotonic()
    self._delay = delay * 1000
    self._uri   = uri
    allProgress[self._token] = self
    updateTimer = updateTimer or ls.timer.loop(0.1, updateAll)
end

function M:remove()
    if self._removed then
        return
    end
    self._removed = true
    allProgress[self._token] = nil
    if not next(allProgress) and updateTimer then
        updateTimer:remove()
        updateTimer = nil
    end
    if self._showed then
        self._showed = false
        local client = getClient()
        if client then
            client:notify('$/progress', {
                token = self._token,
                value = {
                    kind = 'end',
                },
            })
        end
    end
end

---@return boolean
function M:isRemoved()
    return self._removed
end

---@param message string
function M:setMessage(message)
    if self._message == message then
        return
    end
    self._message = message
    self._dirty   = true
    self:update()
end

--- 同时更新文件计数和百分比，避免节流时两者错位。
---@param current integer
---@param total integer
function M:setCount(current, total)
    self._percentage = total > 0 and current * 100 // total or 0
    self:setMessage('{}/{}' % { current, total })
end

---@param per number
function M:setPercentage(per)
    if self._percentage == per then
        return
    end
    self._percentage = math.floor(per)
    self._dirty      = true
    self:update()
end

---@param callback fun(prog: Progress)
function M:onCancel(callback)
    self._onCancel = callback
    self:update()
end

function M:update()
    if self._removed then
        return
    end
    if not self._dirty then
        return
    end
    local now = beeTime.monotonic()
    if  not self._showed
    and self._clock + self._delay <= now then
        self._updated = now
        self._dirty   = false
        if not isProgressBarEnabled(self._uri) then
            return
        end
        local client = getClient()
        if not client or not client.capabilities?.window?.workDoneProgress then
            self:remove()
            return
        end
        if self._creating then
            return
        end
        local function begin(_, err)
            self._creating = false
            if err or self._removed or not isProgressBarEnabled(self._uri) then
                self:remove()
                return
            end
            self._showed = true
            self._dirty = false
            client:notify('$/progress', {
                token = self._token,
                value = {
                    kind        = 'begin',
                    title       = self._title,
                    cancellable = self._onCancel ~= nil,
                    message     = self._message,
                    percentage  = self._percentage,
                },
            })
        end
        if self._provided then
            begin(nil, nil)
            return
        end
        self._creating = true
        local sent = client:request('window/workDoneProgress/create', { token = self._token }, begin)
        if not sent then
            self:remove()
        end
        return
    end
    if not self._showed then
        return
    end
    if not isProgressBarEnabled(self._uri) then
        self:remove()
        return
    end
    if self._percentage < 100 and now - self._updated < 50 then
        return
    end
    self._dirty   = false
    self._updated = now
    local client = getClient()
    if not client then
        return
    end
    client:notify('$/progress', {
        token = self._token,
        value = {
            kind       = 'report',
            message    = self._message,
            percentage = self._percentage,
        },
    })
end

function M:__close()
    self:remove()
end

---@class LuaLS.Progress
ls.progress = {}

---@param uri Uri?
---@param title string
---@param delay number
---@return Progress
function ls.progress.create(uri, title, delay)
    return New 'Progress' (uri, title, delay)
end

---@param task Task
---@param uri? Uri
---@param title string
---@param delay number
---@return Progress
local function linked(task, uri, title, delay)
    local progress = New 'Progress' (uri, title, delay, task.context.params?.workDoneToken)
    progress:onCancel(function ()
        task:cancel()
    end)
    return progress
end

--- 将客户端进度关联到原始任务，完成或取消时由调用方关闭。
---@param task Task
---@param uri? Uri
---@param title string
---@param delay number
---@return Progress
function ls.progress.request(task, uri, title, delay)
    return linked(task, uri, title, task.context.params?.workDoneToken and 0 or delay)
end

--- 交互请求或单文件诊断持续半秒后才显示进度。
---@param task Task
---@param uri Uri
---@param title string
---@return Progress
function ls.progress.slow(task, uri, title)
    return linked(task, uri, title, 0.5)
end

---@param token integer | string
function ls.progress.cancel(token)
    local prog = allProgress[token]
    if not prog then
        return
    end
    if prog._onCancel then
        xpcall(prog._onCancel, log.error, prog)
    end
    prog:remove()
end

--- 结束尚未关闭的服务器进度。
function ls.progress.clear()
    for _, progress in pairs(allProgress) do
        progress:remove()
    end
end
