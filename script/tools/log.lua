---@class Log
---@field private file? Lua.File
---@field private fileLock? Lua.File
---@field private startup? string[]
---@field private option Log.Option
---@field private logLevel table<Log.Level, integer>
---@field private needTraceBack table<Log.Level, boolean>
---@field verb  fun(...): string, string
---@field trace fun(...): string, string
---@field debug fun(...): string, string
---@field info  fun(...): string, string
---@field warn  fun(...): string, string
---@field error fun(...): string, string
---@field fatal fun(...): string, string
---@field print fun(...): string, string
local M = Class 'Log'
local roll = require 'tools.log-roll'

-- 设置日志文件的最大大小
M.maxSize = 100 * 1024 * 1024

---@private
M.usedSize = 0

---@type Log.Level
M.level = 'debug'

---@private
M.clock = os.clock

---@private
M.messageFormat = '[%s][%5s][%s]: %s\n'

---@enum (key) Log.Level
M.logLevel = {
    verb  = 0,
    trace = 1,
    debug = 2,
    info  = 3,
    warn  = 4,
    error = 5,
    fatal = 6,
}

M.needTraceBack = {
    trace = true,
    error = true,
    fatal = true,
}

--是否打印到日志文件中
M.enable = true

---@param a  table
---@param b? table
---@return table
local function merge(a, b)
    local new = {}
    for k, v in pairs(a) do
        new[k] = v
    end
    if b then
        for k, v in pairs(b) do
            new[k] = v
        end
    end
    return new
end

---@class Log.Option
---@field captureStartup? boolean # 保留本进程初始化前的日志，供工作区选定后迁移
---@field maxSize? integer # 日志文件的最大大小
---@field path? string # 日志文件的路径，与file二选一
---@field file? Lua.File # 日志文件对象，与path二选一
---@field print? fun(timeStamp: string, level: string, sourceStr: string, message: string): boolean? # 额外的打印回调，返回true可以阻止原来的日志输出
---@field level? Log.Level # 日志等级，低于此等级的日志将不会被记录
---@field logLevel? table<Log.Level, integer> # 自定义日志等级
---@field needTraceBack? table<Log.Level, boolean> # 是否需要打印堆栈信息
---@field clock? fun(): number # 获取当前时间，需要精确到毫秒
---@field startTime? integer # 日志开始的时间戳，若不提供则会使用`os.time`获取
---@field traceback? (fun(message: string, level: integer): string) # 获取堆栈的函数，默认为debug.traceback

---@param path string
---@param mode Lua.OpenMode
---@return Lua.File?
---@return string? errmsg
local function ioOpen(path, mode)
    if not io then
        return nil, 'No io module'
    end
    if not io.open then
        return nil, 'No io.open'
    end
    local file, err
    local suc, res = pcall(function ()
        file, err = io.open(path, mode)
    end)
    if not suc then
        return nil, res
    end
    return file, err
end

local maxLogSlots = 32

---@alias Log.Target {path: string, file: Lua.File, lock?: Lua.File}

---@param path string
---@param exclusive boolean
---@return Log.Target?
---@return string?
local function openTarget(path, exclusive)
    local lock, err
    if exclusive then
        lock, err = require 'bee.sys'.filelock(path .. '.lock')
        if not lock then
            return nil, err
        end
    end
    local file, message = ioOpen(path, 'w+b')
    if not file then
        if lock then lock:close() end
        return nil, message
    end
    file:setvbuf 'no'
    return { path = path, file = file, lock = lock }
end

---@param path string
---@param automatic boolean
---@return Log.Target?
---@return string?
local function openLog(path, automatic)
    local target, err = openTarget(path, automatic)
    if target or not automatic then
        return target, err
    end
    local stem = path:match('^(.*)%.log$')
    if stem then
        for i = 2, maxLogSlots do
            target = openTarget('{}.{}.log' % { stem, i }, true)
            if target then return target end
        end
    end
    return nil, err
end

---@param option Log.Option
function M:__init(option)
    self.maxSize = option.maxSize or (option.captureStartup and 8 * 1024 * 1024 or M.maxSize)
    self.level   = option.level
    self.clock = option.clock or os.clock
    ---@private
    self.option = option
    if option.captureStartup then
        self.startup = {}
    end
    if option.file then
        self.file = option.file
    elseif option.path then
        local target, err = openLog(option.path, option.captureStartup == true)
        if target then
            self.file = target.file
            self.fileLock = target.lock
            self.path = target.path
        else
            self.openError = err
        end
    end
    ---@private
    self.logLevel = merge(M.logLevel, option.logLevel)
    ---@private
    self.needTraceBack = merge(M.needTraceBack, option.needTraceBack)

    for level in pairs(self.logLevel) do
        self[level] = function (...)
            return self:build(level, 0, ...)
        end
    end
    self.print = function (...)
        return self:build('debug', 1, ...)
    end
    ---@private
    self.startClock = self.clock()
    ---@private
    self.startTime  = option.startTime or os.time()
end

---@private
---@return string
function M:getTimeStamp()
    local deltaClock = self.clock() - self.startClock
    local deltaSec, ms = math.modf(deltaClock)
    local sec = self.startTime + deltaSec
    local timeStamp = os.date('%m-%d %H:%M:%S', sec)
    timeStamp = ('%s.%03.f'):format(timeStamp, ms * 1000)
    return timeStamp
end

---@private
M.lockPrint = false

---@private
---@param timeStamp string
---@param level string
---@param sourceStr string
---@param message string
---@return boolean?
function M:applyPrint(timeStamp, level, sourceStr, message)
    local output = self.option.print
    if output then
        if M.lockPrint then
            return
        end
        M.lockPrint = true
        local suc, prevent = pcall(output, timeStamp, level, sourceStr, message)
        M.lockPrint = false
        return suc and prevent
    end
end

--- 判断指定的日志级别是否达到当前实例的输出阈值。
---@param level Log.Level
---@return boolean
function M:allowsLevel(level)
    local rank = self.logLevel[level]
    local threshold = self.logLevel[self.level]
    return rank ~= nil and threshold ~= nil and rank >= threshold
end

---@private
---@param level Log.Level
---@param exStack integer
---@param ... any
---@return string message
---@return string timestamp
function M:build(level, exStack, ...)
    local t = table.pack(...)
    for i = 1, t.n do
        t[i] = tostring(t[i])
    end
    local message = table.concat(t, '\t', 1, t.n)

    if self.needTraceBack[level] then
        if debug.getinfo(1, "t").istailcall then
            message = (self.option.traceback or debug.traceback)(message, 2 + exStack)
        else
            message = (self.option.traceback or debug.traceback)(message, 3 + exStack)
        end
    end

    local timeStamp = self:getTimeStamp()

    if not self:allowsLevel(level) then
        return message, timeStamp
    end

    if not self.enable then
        return message, timeStamp
    end

    local info = debug.getinfo(2 + exStack, 'Sl')
    local sourceStr
    if not info or info.currentline == -1 then
        sourceStr = '?'
    else
        sourceStr = ('%s:%d'):format(info.short_src, info.currentline)
    end
    local fullMessage = self.messageFormat:format(timeStamp, level, sourceStr, message)

    local prevent = self:applyPrint(timeStamp, level, sourceStr, message)

    if not prevent then
        self:write(fullMessage)
    end

    return message, timeStamp
end

--- 把本实例的启动记录迁移到工作区日志，迁移失败时保留原句柄。
---@param path? string
---@return boolean switched
---@return string? errorMessage
function M:finishStartup(path)
    local startup = self.startup
    self.startup = nil
    if not startup or not path or path == self.path then
        return false
    end
    local target, err = openLog(path, true)
    if not target then
        return false, err
    end
    local history = table.concat(startup)
    local written, message = target.file:write(history)
    if not written or not target.file:flush() then
        target.file:close()
        if target.lock then target.lock:close() end
        return false, message or 'Cannot flush log file'
    end
    self.info('Log path: ', target.path)
    self:close()
    self.file = target.file
    self.fileLock = target.lock
    self.path = target.path
    self.openError = nil
    self.usedSize = #history
    return true
end

function M:close()
    if self.file then
        self.file:close()
        self.file = nil
    end
    if self.fileLock then
        self.fileLock:close()
        self.fileLock = nil
    end
    self.path = nil
    self.startup = nil
end

---@param message string
function M:write(message)
    local file = self.file
    if not self.enable or (not file and not self.startup) then
        return
    end
    if file and self.path and self.option.captureStartup and self.usedSize + #message > self.maxSize then
        if #message > self.maxSize then
            message = '[Oversized log entry omitted]\n'
        end
        file = roll(self.path, file)
        self.file = file
        if not file then return end
        file:setvbuf 'no'
        self.usedSize = 0
    end
    self.usedSize = self.usedSize + #message
    if self.usedSize > self.maxSize then
        if file then file:write('[REACH MAX SIZE]!') end
        self:close()
    else
        local startup = self.startup
        if startup and self.usedSize <= 1024 * 1024 then
            startup[#startup+1] = message
        end
        if file then file:write(message) end
    end
end
