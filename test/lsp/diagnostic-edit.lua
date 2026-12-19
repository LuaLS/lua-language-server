require 'test.lsp.harness'

local scope <close> = ls.scope.create('diagnostic-edit', test.rootUri / 'diagnostic-edit')
local uri = scope.uri / 'module.lua'
local file <close> = ls.file.setServerText(uri, '')
local reader <close> = ls.file.setServerText(scope.uri / 'reader.lua', 'return api.flag')
local input <close> = ls.file.setServerText(scope.uri / 'input.lua', 'return 1')
local vm = scope.vm
local version = 0
assert(scope:awaitSnapshot(reader.uri))
assert(scope:awaitSnapshot(input.uri))

local function position(text)
    local _, lines = text:gsub('\n', '')
    return { line = lines, character = #text:match('[^\n]*$') }
end

local function loadSource(text) ---@async
    version = version + 1
    file:setClientText(text, version)
    assert(scope:awaitSnapshot(uri))
end

local function edit(prefix, removed, inserted, suffix, full)
    version = version + 1
    if full then
        file:applyClientChanges({ { text = prefix .. inserted .. suffix } }, version, 'utf-16')
    else
        file:applyClientChanges({ {
            range = { start = position(prefix), ['end'] = position(prefix .. removed) },
            text = inserted,
        } }, version, 'utf-16')
    end
    lt.assertEquals(file:getText(), prefix .. inserted .. suffix)
end

--- 在有公开字段写入的模块上逐次修改再撤销，同时验证编辑文件自身的诊断必须刷新。
local function check(isolated, prefix, old, new, suffix, full) ---@async
    loadSource(prefix .. old .. suffix)
    local function replace(before, after) ---@async
        vm:observeFile(reader.uri, uri)
        local own, previous = vm:diagnosticRevision(uri), vm:diagnosticRevision(reader.uri)
        edit(prefix, before, after, suffix, full)
        assert(scope:awaitSnapshot(uri))
        assert(vm:diagnosticRevision(uri) > own)
        lt.assertEquals(vm:diagnosticRevision(reader.uri) == previous, isolated, prefix .. after .. suffix)
    end
    replace(old, new)
    replace(new, old)
end

local base = 'api = {}\napi.flag = true\n'
check(true, '', '', 'local probe = missing\n', base)
check(true, '', '', 'local probe = missing\r\n', '-- description\r\n' .. base)
check(true, 'api = {}\n', '', 'local probe = missing\n', 'api.flag = true\n')
check(true, base .. 'local probe = ', 'one', 'two', '\n')
check(true, base .. 'local probe = ', 'log', 'log.writer.error', '\n')
check(true, base, '', 'local probe = log.warn\n', '')
check(true, base .. 'local probe = ', '1', 'false', '\n')
check(true, base .. '-- note ', 'A', 'B', '\nreturn api\n')
check(true, base, '', '\n-- note\n', '', true)
check(true, '', '', 'local probe = missing\n', base, true)

-- 取修改所在的语句块和函数。外层赋值、参数和未修改的其他分支保持原状。
local body = base .. 'function api.get(ok)\n'
check(true, body, '', 'local x = missing\n', 'end\n')
check(true, body .. '    if ok then\n', '', '        local x = missing.field\n', '    end\nend\n')
check(true, body .. '    if ok then\n        local x = ', 'one', 'two', '\n    end\nend\n')
check(true, body .. '    do\n        local x = ', '1', 'false', '\n    end\nend\n')
check(true, 'local f = function ()\n', '', '    local x = missing\n', 'end\n' .. base)
check(true, base .. 'listen(function ()\n', '', '    local x = missing\n', 'end)\n')
check(true, body .. '    if ok then\n', '', '        local x = missing\n', '    end\n    return x\nend\n')
check(false, body, '', '    local ok = missing\n', '    return ok\nend\n')
check(false, body, '', '    local x = missing\n', '    return function () return x end\nend\n')
check(false, body .. '    goto done\n', '', '    local x = missing\n', '    ::done::\n    return ok\nend\n')
check(false, body .. '    ---@type string\n', '', '    local x = missing\n', '    local value = 1\n    return value\nend\n')
check(false, body, '', '    local x = ok\n', 'end\n')
check(false, body, '', '    local x = missing()\n', 'end\n')
check(false, body .. '    repeat\n', '', '        local x = missing\n', '    until x\nend\n')

-- 相同的行形状可能改写导出、遮蔽读写、改变注解归属，或者只是长字符串的一部分。
check(false, '', '', 'local probe = missing\n', base .. 'return probe\n')
check(false, '', '', 'local probe = missing\n', base .. 'probe = true\n')
check(false, '', '', 'local probe = missing\n', base .. 'function api.get() return probe end\n')
check(false, '', '', 'local probe = missing\n', base .. '---@type $probe\nlocal v\nreturn v\n')
check(false, '', '', 'local _ENV = other\n', base)
check(false, 'goto skip\n', '', 'local x = missing\n', '::skip::\n' .. base)
check(false, '---@type string\n', '-- note\n', '\n-- note\n', base)
check(false, 'local t = {}\n', '', 'local x = t.field\n', base)
check(false, '', '', 'local x = log.warn\n', 'x = other\n' .. base)
check(false, '', '', 'local x = missing\n', '---@cast x integer\n' .. base)
check(false, '', '', 'local x = f()\n', base)
check(false, '', '', 'local x <close> = other\n', base)
check(false, 'local t = {}\n', '', 'local x = t\n', base)
check(false, '---@type boolean\n', '', 'local x = true\n', base)
check(false, base .. 'return [=[\n', 'local v = 1', 'local v = 2', '\n]=]\n')
check(false, base .. 'return [=[\n', '-- note A', '-- note B', '\n]=]\n')
check(false, base, '', 'local probe =\n', '')
check(false, base, '', '---@class NewType\n', '')
check(false, base, '', 'local x = missing\napi.flag = x\n', '')
check(false, 'api = {}\napi.flag = ', 'true', 'false', '\n')

-- 只更新本文件时不可丢失旧依赖。原始输入稍后改变，仍要通过模块传播到调用方。
loadSource(base)
vm:observeFile(uri, input.uri)
vm:observeFile(reader.uri, uri)
local previous = vm:diagnosticRevision(reader.uri)
edit('', '', 'local probe = missing\n', base)
assert(scope:awaitSnapshot(uri))
lt.assertEquals(vm:diagnosticRevision(reader.uri), previous)
input:setServerText('return 2')
assert(scope:awaitSnapshot(input.uri))
assert(vm:diagnosticRevision(reader.uri) > previous)

-- 两次连续修改只发布最后一份树，不能用第二次的局部修改遮掉第一次的公开写入。
loadSource(base)
previous = vm:diagnosticRevision(reader.uri)
edit('api = {}\napi.flag = ', 'true', 'false', '\n')
edit('', '', 'local probe = missing\n', 'api = {}\napi.flag = false\n')
assert(scope:awaitSnapshot(uri))
assert(vm:diagnosticRevision(reader.uri) > previous)
lt.assertEquals((vm:getMainReturn(reader.uri)), false)

-- 同一行多次输入时用首尾两版校验。中间的预览树和未写完的成员不影响最终判定。
loadSource(base)
previous = vm:diagnosticRevision(reader.uri)
edit('', '', 'local v = log\n', base)
edit('local v = log', '', '.', '\n' .. base)
assert(scope:awaitSyntaxSnapshot(uri))
edit('local v = log.', '', 'w', '\n' .. base)
edit('local v = log.w', '', 'arn', '\n' .. base)
assert(scope:awaitSnapshot(uri))
lt.assertEquals(vm:diagnosticRevision(reader.uri), previous)
edit('local v = log', '.warn', '', '\n' .. base)
edit('', 'local v = log\n', '', base)
assert(scope:awaitSnapshot(uri))
lt.assertEquals(vm:diagnosticRevision(reader.uri), previous)

-- 相邻两行形状、长度相同也不能拼成一次编辑。第一行被闭包捕获，修改必须传播。
local tail = 'function api.get() return a end\n'
loadSource(base .. 'local a = 1\nlocal b = 1\n' .. tail)
previous = vm:diagnosticRevision(reader.uri)
edit(base .. 'local a = ', '1', '2', '\nlocal b = 1\n' .. tail)
edit(base .. 'local a = 2\nlocal b = ', '1', '3', '\n' .. tail)
assert(scope:awaitSnapshot(uri))
assert(vm:diagnosticRevision(reader.uri) > previous)

-- 原来的名字参与了调用，连续改名后不能只检查最后两版。
loadSource(base .. 'local a = 1\n' .. tail)
previous = vm:diagnosticRevision(reader.uri)
edit(base .. 'local ', 'a', 'b', ' = 1\n' .. tail)
edit(base .. 'local ', 'b', 'c', ' = 1\n' .. tail)
assert(scope:awaitSnapshot(uri))
assert(vm:diagnosticRevision(reader.uri) > previous)
