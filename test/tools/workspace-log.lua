local workspaceLog = require 'language-server.workspace-log'
local dir = ls.env.LOG_PATH
local root = 'file:///d%3A/Github/example'
---@type LSP.WorkspaceFolder[]
local folders = { { name = 'first', uri = root }, { name = 'second', uri = 'file:///second' } }
local path = dir / 'file_d%3A_Github_example.log'
lt.assertEquals(workspaceLog { rootUri = root }, path)
lt.assertEquals(workspaceLog { workspaceFolders = folders }, path)
lt.assertEquals(workspaceLog { rootUri = 'file:///other', workspaceFolders = folders }, path)
lt.assertEquals(workspaceLog { rootPath = '/example' }, dir / 'file_example.log')
lt.assertEquals(workspaceLog {}, nil)
local long = root .. ('/segment'):rep(32)
local a = assert(workspaceLog { rootUri = long .. 'a' })
local b = assert(workspaceLog { rootUri = long .. 'b' })
assert(a ~= b and #a < #dir + 200)

-- 并发启动不能截断其他实例的日志，切换后可以复用原路径。
local shared = dir / 'workspace-log-start.test.log'
local alternate = dir / 'workspace-log-start.test.2.log'
local destination = dir / 'workspace-log-target.test.log'
local other = dir / 'workspace-log-target.test.2.log'
local threshold = New 'Log' { level = 'info' }
assert(not threshold:allowsLevel('debug'))
assert(threshold:allowsLevel('info'))
assert(threshold:allowsLevel('warn'))
local custom = New 'Log' { level = 'warn', logLevel = { info = 5 } }
assert(custom:allowsLevel('info'))
assert(not custom:allowsLevel('debug'))

local first = New 'Log' { path = shared, captureStartup = true }
first:write('first startup\n')
local second = New 'Log' { path = shared, captureStartup = true }
second:write('second startup\n')
lt.assertEquals(ls.fsu.loadFile(shared), 'first startup\n')
lt.assertEquals(ls.fsu.loadFile(alternate), 'second startup\n')
assert(first:finishStartup(destination))
first:write('first running\n')
lt.assertEquals(first:finishStartup(shared), false)

local third = New 'Log' { path = shared, captureStartup = true }
third:write('third startup\n')
lt.assertEquals(ls.fsu.loadFile(shared), 'third startup\n')
assert(third:finishStartup(destination))
third:close()
lt.assertEquals(ls.fsu.loadFile(other), 'third startup\n')
first:close()
lt.assertEquals(ls.fsu.loadFile(destination), 'first startup\nfirst running\n')
local unavailable = shared / 'unavailable.log'
local ok, err = second:finishStartup(unavailable)
assert(not ok and err)
second:write('still active\n')
second:close()
lt.assertEquals(ls.fsu.loadFile(alternate), 'second startup\nstill active\n')

-- 启动文件不可写时，仍能把启动记录迁移到工作区日志。
local deferred = New 'Log' { path = unavailable, captureStartup = true }
assert(deferred.openError)
deferred:write('deferred startup\n')
assert(deferred:finishStartup(destination))
deferred:close()
lt.assertEquals(ls.fsu.loadFile(destination), 'deferred startup\n')

-- 首选路径无法写入时释放锁，后续实例能重新使用首选路径。
local fs = require 'bee.filesystem'
local blocked = dir / 'workspace-log-blocked.test.log'
local fallback = dir / 'workspace-log-blocked.test.2.log'
fs.create_directories(blocked)
local redirected = New 'Log' { path = blocked, captureStartup = true }
lt.assertEquals(redirected.path, fallback)
fs.remove(blocked)
local retry = New 'Log' { path = blocked, captureStartup = true }
lt.assertEquals(retry.path, blocked)
retry:close()
redirected:close()

local rolling = New 'Log' { path = shared, captureStartup = true, maxSize = 32 }
rolling:finishStartup()
rolling:write(('a'):rep(24))
rolling:write(('b'):rep(24))
rolling:write(('c'):rep(24))
local concurrent = New 'Log' { path = shared, captureStartup = true }
lt.assertEquals(concurrent.path, alternate)
concurrent:close()
rolling:close()
lt.assertEquals(ls.fsu.loadFile(shared), ('c'):rep(24))
lt.assertEquals(ls.fsu.loadFile(shared .. '.1'), ('b'):rep(24))
os.remove(shared .. '.1')

local fixed = New 'Log' { path = shared }
lt.assertEquals(fixed:finishStartup(destination), false)
fixed:close()
for _, file in ipairs { shared, alternate, destination, other, blocked, fallback } do
    os.remove(file)
    os.remove(file .. '.lock')
end
