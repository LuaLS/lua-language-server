print(_VERSION)
local thread = require 'bee.thread'

package.path = package.path.. ';./?.lua;./?/init.lua'

---@class Test
---@field scope Scope
test = {}

test.arg = {}
test.failures = {}

require 'master'
require 'filesystem'
require 'vm'

test.rootPath = ls.env.ROOT_PATH .. '/test_root'
test.rootUri  = ls.uri.encode(test.rootPath)
test.fileUri  = ls.uri.encode(test.rootPath .. '/unittest.lua')

do
    local testTarget = ls.args.TEST
    if type(testTarget) == 'string' then
        -- 去掉 .lua 后缀，替换斜杠为点
        test.filter = 'test.' .. testTarget:gsub('%.lua$', ''):gsub('[/\\]', '.')
        print('测试过滤器：' .. test.filter)
    end
end

--- 支持协程穿透的模块加载器（不经过 package.loaded 缓存）
--- 使用 package.searchpath 定位文件，io.open 读取，load 编译后执行
---@param modname string
---@return any
---@return string?
local function testRequire(modname)
    if package.loaded[modname] ~= nil then
        return package.loaded[modname]
    end
    local path, err = package.searchpath(modname, package.path)
    if not path then
        error('module not found: ' .. modname .. '\n' .. (err or ''), 2)
        return
    end
    local f, ferr = io.open(path, 'r')
    if not f then
        error('cannot open: ' .. path .. '\n' .. (ferr or ''), 2)
        return
    end
    local src, readError = f:read('*a')
    f:close()
    assert(src, readError)
    local chunk, lerr = load(src, '@' .. path, 't')
    if not chunk then
        error(lerr, 2)
        return
    end
    package.loaded[modname] = false
    package.loaded[modname] = chunk()
    return package.loaded[modname], path
end

--- 带过滤器的 require，只有 modname 匹配过滤器时才执行
---@param modname Lua.ModName
function test.require(modname)
    local selected = not test.filter
                  or modname == test.filter
                  or modname:sub(1, #test.filter + 1) == test.filter .. '.'
    if not selected and test.filter:sub(1, #modname + 1) ~= modname .. '.' then
        return
    end
    print(('[%s] 测试中...'):format(modname))
    local start = os.clock()
    testRequire(modname)
    if selected then
        test.loadedAnyFile = true
    end
    local elapsed = os.clock() - start
    if elapsed > 0.05 then
        print(('[%s] 测试完毕 (%.2fs)'):format(modname, elapsed))
    else
        print(('[%s] 测试完毕'):format(modname))
    end
end

-- 测试模式下，将子线程/异步 worker 里的错误也打印到终端
ls.await.setErrorHandler(function (traceback)
    log.error(traceback)
    io.write('\n[ASYNC ERROR]\n' .. traceback .. '\n')
    io.flush()
end)

---@async
ls.await.call(function ()
    local suc, err = xpcall(function ()
        require 'tools.mem-guard'.enable(ls.args.MEM_LIMIT)

        -- 加载一些工具
        require 'test.include'
        test.catch = require 'test.catch'
        ---@diagnostic disable-next-line
        lt = require 'test.ltest'

        print('开始测试（基础工具、快照和进程内 LSP 测试）')
        test.require 'test.tools'
        test.require 'test.parser.lexical'
        test.require 'test.parser.guide'
        test.require 'test.parser.grammar'
        test.require 'test.parser.syntax_check'
        test.require 'test.parser.snapshot'
        test.require 'test.parser.snapshot-grammar'
        test.require 'test.parser.luajit-extensions'
        test.require 'test.vm'
        test.require 'test.project'
        test.require 'test.file'
        test.require 'test.config'
        test.require 'test.lsp.capability'
        test.require 'test.lsp.progress'
        test.require 'test.lsp.idle-gc'
        test.require 'test.lsp.related'
        test.require 'test.lsp.navigation'
        test.require 'test.lsp.completion'
        test.require 'test.lsp.completion-defaults'
        test.require 'test.lsp.whitespace'
        test.require 'test.lsp.incremental'
        test.require 'test.lsp.value-cache'
        test.require 'test.lsp.diagnostic-edit'
        test.require 'test.lsp.hover'
        test.require 'test.feature'
        if test.filter and not test.loadedAnyFile then
            error('过滤器 "' .. test.filter .. '" 没有匹配到任何测试文件，请检查路径是否正确')
        end
    end, function (e)
        return debug.traceback(e, 2)
    end)
    ls.await.sleep(1)
    ls.eventLoop.stop()
    if suc and #test.failures > 0 then
        suc = false
        err = table.concat(test.failures, '\n')
    end
    if suc then
        print('测试完成')
    else
        print('测试失败：\n' .. tostring(err))
        local lastUri = rawget(_G, 'LAST_URI')
        if type(lastUri) == 'string' then
            print('最后处理的文件：' .. tostring(lastUri))
        end
        ---@type string?
        local lastCode = rawget(_G, 'LAST_CODE')
        if type(lastCode) == 'string' then
            ls.fs.write(ls.env.ROOT_URI / 'tmp' / 'LAST_CODE', lastCode)
        end
    end
    thread.sleep(1000)
    os.exit(suc)
end)

ls.eventLoop.start(function ()
    ls.timer.update(1000)
    thread.sleep(1)
end, log.error)
