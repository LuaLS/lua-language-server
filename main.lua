collectgarbage('generational')
collectgarbage('param', 'minormul', 20)
collectgarbage('param', 'minormajor', 100)
collectgarbage('param', 'majorminor', 20)

require 'luals'

local exitCode = require 'cli'.run()
if exitCode ~= nil then
    os.exit(exitCode, true)
end

require 'master'

if ls.args.TEST then
    dofile 'test.lua'
    return
end

if not package.searchpath('vm', package.path) or not package.searchpath('parser', package.path) then
    error('The new AST and VM are not connected to the language server yet.', 0)
end

xpcall(function ()
    if not ls.args.DEVELOP then
        return
    end
    local dbg = require 'debugger'
    dbg:start(ls.args.DBGADDRESS .. ':' .. ls.args.DBGPORT)
    if ls.args.DBGWAIT then
        dbg:event 'wait'
    end
end, log.warn)

print = log.debug

require 'scope'
ls.scope.watchFiles()

collectgarbage('incremental')
collectgarbage('param', 'pause', 125)
collectgarbage('param', 'stepmul', 118)
collectgarbage('param', 'stepsize', 12 * 1024)

local languageServer = require 'language-server'
local server = languageServer.create()
ls.server = server
if ls.args.SERVE_PATH then
    local ok, err = require 'service.host'.start(server)
    if not ok then
        log.error(err)
        os.exit(2, true)
    end
elseif ls.args.SOCKET > 0 then
    server:start { transport = 'socket', port = ls.args.SOCKET }
elseif ls.args.LISTEN_LOCAL > 0 then
    server:start { transport = 'socket', localId = ls.args.LISTEN_LOCAL }
else
    server:start()
end

ls.eventLoop.start(nil, log.error)
ls.watch.stop()
