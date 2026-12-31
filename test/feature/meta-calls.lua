local parser = require 'parser'
local guide = require 'parser.guide'
local calls = require 'metaprogram.calls'

local function setup(code, library)
    local vm = ls.vm.create()
    local uri = test.fileUri
    local lib = test.rootUri / 'tag-library.lua'
    local ast = parser.parse(code)
    assert(#ast.errors == 0)
    if library then
        vm:publish(lib, parser.parse(library))
    end
    vm:publish(uri, ast)
    vm:flushPublications()
    ---@type table
    local env = {}
    local function range(file, start, finish)
        local text = file == uri and code or library
        return { code = text:sub(start + 1, finish), start = start, finish = finish }
    end
    ---@async
    local function node(file, id, slot)
        local result = range(file, guide.getRange(assert(vm.files[file]), id))
        result.value, result.complete = vm:withEvaluation(ls.vm.evaluateNode, file, id, slot)
        return result
    end
    local param = {
        uri = uri,
        scope = { vm = vm },
        ast = ast,
        getCallable = function (id) ---@async
            return ls.vm.resolveCallable(vm, vm:evaluate(uri, id))
        end,
    }
    ---@cast param Feature.Diagnostic.Param
    calls.install(env, param, node, range)
    return env
end

do
    local library = [[
---@tag MyLib.Copy src,  dst
---@tag MyLib.Path src
---@tag MyLib.Path dst
---@tag Lua.Format
function copy(src, dst) end
]]
    local definitions = setup(library)
    local iter = definitions.functionsWithTag('MyLib.Path')
    local first, src = iter()
    local second, dst = iter()
    assert(first.start == second.start and src.code == 'src' and dst.code == 'dst')
    assert(src.start < dst.start and not iter())
    local env = setup([[
local alias = copy
alias(1, 2)
local function copy() end
copy()
]], library)
    assert(not env.functionsWithTag('MyLib.Copy')())
    assert(not env.callsWithTag('mylib.Copy')())
    assert(not env.callsWithTag('Format')())
    assert(not env.callsWithTag('MyLib.Format')())
    assert(not env.callsWithTag('$Format')())
    local _, empty = env.callsWithTag('Lua.Format')()
    assert(empty.text == '' and empty.code == 'Lua.Format')
    local query = env.callsWithTag('MyLib.Copy')
    local call, tag = query()
    assert(call.code == 'alias(1, 2)' and tag.text == 'src,  dst' and tag.code == tag.text)
    assert(not query())
    local paths = env.callsWithTag('MyLib.Path')
    for _, name in ipairs({ 'src', 'dst' }) do
        local current, path = paths()
        assert(current.start == call.start and path.text == name)
    end
    assert(not paths())
end

do
    local env = setup([[
local logger = {}
---@tag Lua.Format fmt
function logger:printf(level, fmt, ...) end
logger:printf('info', 'x')
logger.printf(logger, 'info', 'x')
logger:printf('info')
logger:printf('info', nil)
]])
    local iter = env.callsWithTag('Lua.Format')
    for _ = 1, 2 do
        local call, tag = iter()
        local min, max = call:argCount()
        assert(min == 3 and max == 3)
        for i, name in ipairs({ 'self', 'level', tag.text }) do
            local arg, index = call:arg(name)
            local other, pos = call:arg(i)
            assert(index == i and pos == i and arg.start == other.start and arg.finish == other.finish)
            assert(arg.code == ({ 'logger', "'info'", "'x'" })[i])
        end
    end
    local missing = iter()
    local arg, index = missing:arg('fmt')
    assert(not arg and index == 3)
    arg, index = missing:arg('ftm')
    assert(not arg and not index)
    local explicit = iter()
    arg, index = explicit:arg('fmt')
    assert(index == 3 and arg.code == 'nil' and arg.complete and arg.value == nil)
    assert(not iter())
end

do
    local env = setup([[
---@tag Test
local function accept(...) end
local function pair() return 1, false end
local function none() end
local function maybe(x)
    if x then return 1 end
    return 1, 'hello'
end
accept(0, pair())
accept((pair()))
accept(pair(), 0)
accept(none())
accept(maybe(unknown))
accept(nil)
accept(1, (...))
accept(0, ...)
]])
    local iter = env.callsWithTag('Test')
    local function check(low, high)
        local call = iter()
        local min, max = call:argCount()
        lt.assertEquals(math.type(min), 'integer', call.code)
        lt.assertEquals(min, low, call.code)
        lt.assertEquals(max, high, call.code)
        assert(not call:arg(0))
        if high < math.huge then
            assert(not call:arg(high + 1))
        end
        return call
    end
    local expanded = check(3, 3)
    local first, second = expanded:arg(2), expanded:arg(3)
    assert(first.value == 1 and second.value == false)
    assert(first.code == 'pair()' and second.start == first.start and second.finish == first.finish)
    check(1, 1)
    check(2, 2)
    check(0, 0)
    local maybe = check(1, 2)
    assert(maybe:arg(2).code == 'maybe(unknown)')
    local explicit = check(1, 1)
    local empty = assert(explicit:arg(1))
    assert(empty.complete and empty.value == nil and empty.code == 'nil')
    local single = check(2, 2)
    lt.assertEquals(single:arg(2).code, '(...)')
    local open = check(1, math.huge)
    assert(open:arg(10).code == '...' and not iter())
end

do
    local env = setup([[
---@tag Test
local function accept(...) end
---@type fun(t: integer[]): ...integer[]
local unpack
---@type integer[]
local list
accept(1, 'prefix', unpack(list))
]])
    local call = assert(env.callsWithTag('Test')())
    local low, high = call:argCount()
    lt.assertEquals(low, 2)
    lt.assertEquals(high, math.huge)
    lt.assertEquals(call:arg(1).value, 1)
    lt.assertEquals(call:arg(2).value, 'prefix')
    lt.assertEquals(call:arg(10).code, 'unpack(list)')
end

do
    local env = setup([[
---@tag MyLib.Range value 0 255
---@overload fun(value: string)
---@overload fun(value: integer)
local function check(value) end
check(1)
]])
    local iter = env.callsWithTag('MyLib.Range')
    local call, tag = iter()
    assert(call and tag.text == 'value 0 255' and not iter())
    assert(call:arg('value').value == 1)
end
