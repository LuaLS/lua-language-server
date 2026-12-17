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

-- 两个实例在同一份启动文件上交错写入时，各自只带走自己的消息。
local shared = dir / 'workspace-log-start.test'
local destination = dir / 'workspace-log-target.test'
local first = New 'Log' { path = shared, captureStartup = true }
first:write('first startup\n')
local second = New 'Log' { path = shared, captureStartup = true }
second:write('second startup\n')
assert(first:finishStartup(destination))
first:write('first running\n')
lt.assertEquals(first:finishStartup(shared), false)
first:close()
lt.assertEquals(ls.fsu.loadFile(destination), 'first startup\nfirst running\n')
local ok, err = second:finishStartup(dir)
assert(not ok and err)
second:write('still active\n')
second:close()
assert(assert(ls.fsu.loadFile(shared)):find('still active', 1, true))

local fixed = New 'Log' { path = shared }
lt.assertEquals(fixed:finishStartup(destination), false)
fixed:close()
os.remove(shared)
os.remove(destination)
