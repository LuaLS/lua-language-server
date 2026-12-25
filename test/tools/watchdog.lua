local thread = require 'bee.thread'
local path = ls.env.LOG_PATH / 'watchdog.test.log'
local server = { scopes = {} } --[[@as LanguageServer]]
local cleanup <close> = ls.gc.node(ls.watch.stop)
assert(ls.watch.start(server, path, 100))
local span <close> = assert(ls.watch.begin('workspace', 'file:///test'))
local uri = 'file:///test/stuck-' .. require 'bee.time'.monotonic() .. '.lua'
span:stage('checking', uri)
local captured
for _ = 1, 40 do
    thread.sleep(50)
    local logText = ls.fsu.loadFile(path)
    if logText and logText:find('stage=checking ' .. uri, 1, true) then
        captured = logText
        break
    end
end
ls.await.call(function ()
    ls.await.diagnosticBudget({ true })
    local time = require 'bee.time'
    local clock = time.monotonic
    local restore <close> = function () time.monotonic = clock end
    time.monotonic = function () return clock() + 510 end
    local step = ls.await.step(1)
    step()
    step()
end)
span:finish(1)
ls.watch.heartbeat(server)
do
    local request <close> = ls.watch.begin('textDocument/hover', 'file:///test/a.lua')
end
ls.watch.stop()
assert(captured and captured:find('NO PROGRESS', 1, true))
local result = assert(ls.fsu.loadFile(path))
local _, stacks = result:gsub('main stack ', '')
lt.assertEquals(stacks, 1)
assert(result:find('stack traceback', 1, true))
assert(result:find(' done ', 1, true))
assert(result:find(' cancel ', 1, true))
assert(result:find('progress resumed', 1, true))
assert(result:find('watchdog stopped', 1, true))

-- 外层请求等待超过阈值时，仍在前进的诊断不触发停滞报告。
local channel = require 'bee.channel'
local queue = channel.create('watchdog-test-events')
local credits = channel.create('watchdog-test-permits')
local release <close> = ls.gc.node(function ()
    channel.destroy('watchdog-test-events')
    channel.destroy('watchdog-test-permits')
end)
local now = require 'bee.time'.monotonic()
queue:push(now - 8000, 'begin', 'main/1', 'workspace/diagnostic', '', 0)
queue:push(now - 8000, 'begin', 'main/2', 'workspace', 'file:///test', 0)
queue:push(now, 'stage', 'main/2', 'collect', uri, 0)
queue:push(now, 'stop')
local writer = require 'tools.watchdog-writer'
assert(not writer(path, queue, credits, 4096, 5000))
assert(writer(path / 'unavailable', queue, credits, 4096, 5000))
local active = assert(ls.fsu.loadFile(path))
assert(active:find('stage=collect', 1, true))
assert(not active:find('NO PROGRESS', 1, true))
os.remove(path)
