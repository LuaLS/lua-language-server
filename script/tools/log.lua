---@class Log
---@field private file? file*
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
---@overload fun(option: Log.Option): Log
local M = Class 'Log'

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
---@field file? file* # 日志文件对象，与path二选一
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

---@param option Log.Option
function M:__init(option)
    self.maxSize = option.maxSize
    self.level   = option.level
    self.clock = option.clock or os.clock
    ---@private
    self.option = option
    if option.captureStartup then
        self.startup = {}
    end
    if option.file then
        self.file = option.file
    else
        if option.path then
            self.file = assert(ioOpen(option.path, 'w+b'))
            self.file:setvbuf 'no'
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
    local timeStamp = os.date('%m-%d %H:%M:%S', sec) --[[@as string]]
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
    if self.option.print then
        if M.lockPrint then
            return
        end
        M.lockPrint = true
        local suc, prevent = pcall(self.option.print, timeStamp, level, sourceStr, message)
        M.lockPrint = false
        return suc and prevent
    end
end

---@private
---@param level string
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

    if self.logLevel[level] < self.logLevel[self.level] then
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

--- 切换前先打开目标文件，失败时保留原句柄。启动文件可能正被其他进程使用，
--- 只复制本实例写出的内容，不回读共享文件。
---@param path? string
---@return boolean switched
---@return string? errorMessage
function M:finishStartup(path)
    local startup = self.startup
    self.startup = nil
    if not startup or not path or path == self.option.path or not self.file then
        return false
    end
    local file, err = ioOpen(path, 'w+b')
    if not file then
        return false, err
    end
    file:setvbuf 'no'
    local history = table.concat(startup)
    local written, message = file:write(history)
    if not written or not file:flush() then
        file:close()
        return false, message or 'Cannot flush log file'
    end
    self.info('Log path: ', path)
    self:close()
    self.file = file
    self.usedSize = #history
    self.option.path = path
    return true
end

function M:close()
    if self.file then
        self.file:close()
        self.file = nil
    end
end

---@param message string
function M:write(message)
    local file = self.file
    if not file or not self.enable then
        return
    end
    self.usedSize = self.usedSize + #message
    if self.usedSize > self.maxSize then
        file:write('[REACH MAX SIZE]!')
        self:close()
    else
        local startup = self.startup
        if startup and self.usedSize <= 1024 * 1024 then
            startup[#startup+1] = message
        end
        file:write(message)
    end
end
