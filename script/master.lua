local fs      = require 'bee.filesystem'
local time    = require 'bee.time'
local channel = require 'tools.channel'
local thread  = require 'bee.thread'

ls.threadName = 'master'
thread.setname('master')

--语言服务器自身的状态
require 'runtime'

local directoryOK, directoryError = pcall(fs.create_directories, ls.env.LOG_PATH)
if not directoryOK then
    io.stderr:write('Cannot create log directory: ', tostring(directoryError), '\n')
end

local logChannel = assert(channel.create('log'))

local function writeLog(name, timeStamp, level, sourceStr, message)
    local fullMessage = '[{}][{%5s}][{}]<{}>: {}\n' % {
        timeStamp,
        level,
        sourceStr,
        name,
        message,
    }
    if level == 'error' or level == 'fatal' then
        local server = ls.server
        if server then
            server.client:logMessage('Error', message)
        end
        if test then
            print(message)
        end
    end
    return log:write(fullMessage)
end

---@type Log
---@diagnostic disable-next-line: lowercase-global
log = New 'Log' {
    clock = function ()
        return time.monotonic() / 1000.0
    end,
    time  = function ()
        return time.time() // 1000
    end,
    path = ls.env.LOG_FILE,
    captureStartup = not ls.args.TEST and not ls.args.LOGFILE,
    level = ls.args.LOGLEVEL,
    print = function (timeStamp, level, sourceStr, message)
        writeLog('master', timeStamp, level, sourceStr, message)
        return true
    end
}
if log.path then
    ls.env.LOG_FILE = log.path
elseif log.openError then
    io.stderr:write('Cannot open log file: ', ls.env.LOG_FILE, ': ', log.openError, '\n')
end

ls.eventLoop.addTask(function ()
    while true do
        local ok, name, timeStamp, level, sourceStr, message = logChannel:pop()
        if ok then
            writeLog(name, timeStamp, level, sourceStr, message)
        else
            break
        end
    end
end)

ls.eventLoop.addTask(function ()
    local err = thread.errlog()
    if err then
        log.error(err)
    end
end)

if ls.args.TRACY then
    ls.tracy = require 'tools.tracy' (ls.env.ROOT_PATH)
    if ls.tracy then
        log.info('Tracy enabled')
    end
end

log.info('Lua Lsp startup!')
log.info('LUALS:', ls.env.ROOT_URI)
log.info('LOGPATH:', ls.env.LOG_URI)
log.info('METAPATH:', ls.env.META_URI)
log.info('VERSION:', ls.env.version)
log.info('LOGLEVEL:', ls.args.LOGLEVEL)

local function reportStatus()
    local server = ls.server
    if not server then
        return
    end
    local document = require 'scope.document'

    local lines = {}
    lines[#lines+1] = ''
    lines[#lines+1] = '======== LuaLS Status ========'
    local memory = require 'tools.memory'.snapshot()
    lines[#lines+1] = '  Lua heaps: {%.3f} MiB' % { memory.luaBytes / 1048576 }
    for _, name in ipairs(ls.util.getTableKeys(memory.threads, true)) do
        lines[#lines+1] = '    {}: {%.3f} MiB' % { name, memory.threads[name] / 1048576 }
    end
    if memory.residentBytes then
        lines[#lines+1] = '  Process resident: {%.3f} MiB' % { memory.residentBytes / 1048576 }
    end
    if memory.privateBytes then
        lines[#lines+1] = '  Process private commit: {%.3f} MiB' % { memory.privateBytes / 1048576 }
    end
    lines[#lines+1] = '  Idle Time: {%.3f} seconds' % { (server:getIdleTime()) }
    lines[#lines+1] = '  Scope Count: {}' % { #ls.scope.all }
    lines[#lines+1] = '  File Count: {} / {}' % { ls.util.countTable(ls.file.all), ls.util.countTable(ls.file.traceMap) }
    lines[#lines+1] = '  Document Count: {}' % { ls.util.countTable(document.traceDocumentMap) }
    lines[#lines+1] = '  AST Count: {}' % { ls.scope.countSnapshots() }
    lines[#lines+1] = '  Tasks: {}' % { ls.task.runningCount() }
    if server.transport then
        local transport = server.transport
        lines[#lines+1] = '  RPC: {} incoming, {} outgoing' % {
            ls.util.countTable(transport.pendingMap), ls.util.countTable(transport.requestMap),
        }
        for _, task in pairs(transport.pendingMap) do
            lines[#lines+1] = '    {} {}' % { task.context.method, task.context.params?.textDocument?.uri or '' }
        end
        for _, request in pairs(transport.requestMap) do
            lines[#lines+1] = '    waiting for {}' % { request.request.method }
        end
    end
    for _, scope in ipairs(server.scopes) do
        local current = scope.diagnosticStatus
        if current then
            lines[#lines+1] = '  Diagnostic: {} {} {}/{}' % { scope.name, current.state, current.current, current.total }
        end
    end
    lines[#lines+1] = '=============================='
    log.info(table.concat(lines, '\n'))
end

ls.timer.loop(60, reportStatus)
