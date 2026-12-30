local parser = require 'parser'
local returnRead = require 'test.vm.return-read'
local vm = ls.vm.create()

local function publish(uri, text)
    local ast = parser.parse(text)
    lt.assertEquals(ast.errors, {}, text)
    vm:publish(uri, ast)
    return ast
end

local consumer = publish('use', [[
---@type Box
local box
return box.env.external, box.env.id, box.env.sub.ok, box.env.self.id, box.unknown
]])
---@async
local function check(index, status, view)
    local node = assert(returnRead(consumer))
    for _ = 2, index do node = assert(consumer.next[node]) end
    lt.assertEquals(vm:getFieldStatus('use', node), status, index)
    local value, complete = vm:evaluate('use', node)
    if view then
        assert(complete)
        lt.assertEquals(ls.vm.viewValue(value), view, index)
    end
end

local prefix = [[
---@class Box
local Box = {}
function Box:setup()
    local env = {}
    self.env = env
]]
local code = prefix .. [[
    local before = env.id
    env.self = env
    env.id = 1
    env.sub = {}
    env.sub.ok = false
end
]]
local ast = publish('box', code)
check(1, 'unknown', 'any')
check(2, 'found', '1')
check(3, 'found', 'false')
check(4, 'found', '1')
check(5, 'missing')
local checkedBefore = false
for node, kind in ipairs(ast.kind) do
    if kind == 'field' and ast.data[ast.next[ast.first[node]]] == 'id' then
        lt.assertEquals(vm:getFieldStatus('box', node), 'missing')
        checkedBefore = true
        break
    end
end
assert(checkedBefore)

assert(vm:releaseValues())
check(3, 'found', 'false')
check(1, 'unknown', 'any')
publish('box', prefix .. 'end')
check(1, 'unknown', 'any')
check(2, 'unknown', 'any')
publish('box', (code:gsub('env.id = 1', 'env.id = 2')))
check(2, 'found', '2')
publish('box', (prefix:gsub('local env = {}', 'local env = { id = 3 }')) .. [[
    env.sub = { ok = true }
    env.sub = {}
    env.sub.ok = false
end
]])
check(2, 'found', '3')
check(3, 'found', 'false')
publish('box', (code:gsub('local env = {}', '---@type { id?: integer }\n    local env = {}')))
check(1, 'missing')
publish('box', (code:gsub('self.env = env', '---@type { id?: integer }\n    self.env = env')))
check(1, 'missing')
publish('box', (code:gsub('local Box = {}', '---@field env { id: integer }\nlocal Box = {}')))
check(1, 'missing')
check(2, 'found', 'integer')
publish('box', prefix .. [[
    env = {}
    env.id = 3
end
]])
check(1, 'missing')
check(2, 'missing')
publish('box', prefix .. [[
    local other = {}
    other.id = 1
end
]])
check(1, 'unknown', 'any')
check(2, 'unknown', 'any')
publish('box', prefix .. [[
    env[key] = 42
end
]])
check(1, 'unknown', 'any')

local direct = [[
---@class Box
local Box = {}
function Box:setup()
    self.env = { id = false }
end
]]
publish('box', direct)
check(1, 'unknown', 'any')
check(2, 'found', 'false')
check(5, 'missing')
consumer = publish('use', [[
---@type Box
local box
local env = box.env
env.erased = nil
env.present = 42
return env.external, env.erased, env.present, env[1]
]])
check(1, 'unknown', 'any')
check(2, 'missing', 'nil')
check(3, 'found', '42')
check(4, 'unknown', 'any')

local empty = direct:gsub('{ id = false }', '{}')
publish('box', empty)
consumer = publish('use', [[
---@type Box
local box
---@type string
local key
local env = box.env
return env[key], box.env[key], env.extra
]])
check(1, 'unknown', 'any')
check(2, 'unknown', 'any')
check(3, 'unknown', 'any')
publish('box', (empty:gsub('self.env = {}', '---@type { id: integer }\n    self.env = {}')))
check(3, 'missing')
publish('box', empty)
check(1, 'unknown', 'any')
assert(vm:releaseValues())
check(3, 'unknown', 'any')

local filled = empty .. [[
---@class Entry
---@field id integer
local Entry = {}
---@param key string
---@param entry Entry
function Box:fill(key, entry)
    self.env = {}
    self.env[key] = entry
end
---@class Other
local Other = {}
function Other:fill(key)
    self.env = {}
    self.env[key] = false
end
]]
---@async
local function checkEntry(index)
    local node = assert(returnRead(consumer))
    for _ = 2, index do node = assert(consumer.next[node]) end
    local value, complete = vm:evaluate('use', node)
    assert(complete)
    local union = assert(ls.vm.asUnion(value))
    lt.assertEquals(union.n, 2)
    local names = { ls.vm.viewValue(union[1]), ls.vm.viewValue(union[2]) }
    table.sort(names)
    lt.assertEquals(names, { 'Entry', 'nil~' })
end
publish('box', filled)
checkEntry(1)
checkEntry(2)
checkEntry(3)
publish('box', empty)
check(1, 'unknown', 'any')

publish('box', empty .. [[
---@param key string
function Box:fill(key)
    self.env = {}
    local row = {}
    self.env[key] = row
    row.id = 42
end
]])
consumer = publish('use', [[
---@type Box
local box
---@type string
local key
local row = box.env[key]
if not row then return end
return row.id, row.external
]])
check(1, 'found', '42')
check(2, 'unknown', 'any')

publish('box', empty .. [[
---@param key string
function Box:update(key)
    local previous = self.env[key]
    self.env[key] = { changed = true }
end
]])
consumer = publish('use', [[
---@type Box
local box
---@type string
local key
return box.env[key], box.env[key].changed
]])
check(1, 'unknown', '(table?)~')
check(2, 'found', 'true~')

local moduleText = [[
---@class Settings
local Settings = {}
Settings.groups = {}
Settings.typed = {} ---@type { id?: integer }
return Settings
]]
vm:setParseState('module', 1, 1)
assert(vm:parseSnapshot({
    awaitRequest = function () return parser.parse(moduleText) end,
}, 'module', { text = moduleText, version = 1, configRevision = 1 }))
local settings, resolved = vm:getModuleReturn('module')
assert(resolved)
local groups, known = ls.vm.evaluateTypeField(vm, settings, 'groups', 'use')
assert(known)
local item, complete, status = ls.vm.evaluateTypeField(vm, groups, ls.vm.typeValue('string'), 'use')
assert(complete)
lt.assertEquals(status, 'unknown')
lt.assertEquals(ls.vm.viewValue(item), 'any')
local typed = ls.vm.evaluateTypeField(vm, settings, 'typed', 'use')
local _, _, typedStatus = ls.vm.evaluateTypeField(vm, typed, 'typo', 'use')
local _, _, outerStatus = ls.vm.evaluateTypeField(vm, settings, 'typo', 'use')
lt.assertEquals(typedStatus, 'missing')
lt.assertEquals(outerStatus, 'missing')

do
    local api = [[
---@class PublicAPI
---@field version string
Public = { build = 12 }
]]
    ---@async
    ---@param text string
    ---@param version integer
    ---@param named boolean
    local function checkModule(text, version, named)
        vm:setParseState('api', version, 1)
        assert(vm:parseSnapshot({
            awaitRequest = function () return parser.parse(text) end,
        }, 'api', { text = text, version = version, configRevision = 1 }))
        local exported, complete = vm:getModuleReturn('api')
        assert(complete)
        local field, found, status = ls.vm.evaluateTypeField(vm, exported, 'version', 'use')
        assert(found)
        if named then
            lt.assertEquals(ls.vm.viewValue(exported), 'PublicAPI')
            lt.assertEquals(status, 'found')
            lt.assertEquals(ls.vm.viewValue(field), 'string')
            local build = ls.vm.evaluateTypeField(vm, exported, 'build', 'use')
            lt.assertEquals(ls.vm.viewValue(build), '12')
        else
            lt.assertEquals(status, 'missing')
        end
    end
    checkModule(api .. 'return Public', 1, true)
    checkModule(api .. 'Public = { other = true }\nreturn Public', 2, false)
    checkModule(api .. 'local Public = { other = true }\nreturn Public', 3, false)
    checkModule(api .. 'local _ENV = { Public = { other = true } }\nreturn Public', 4, false)
    checkModule('return { other = true }', 5, false)
    publish('public', api)
    checkModule('return Public', 6, true)
    vm:publish('public', nil)
    publish('ext', [[
---@class Public.Vector
Public.Vector = {}
---@return Public.Vector
function Public.Vector() end
]])
    checkModule(api .. 'return Public', 7, true)
end

-- 通过稳定的局部类表和它挂载的静态路径定义方法。
do
    local body = [[
---@class Package
local pkg = {}
---@class Stream
---@field id integer
local Stream = {}
pkg.Stream = Stream
---@return boolean
function Stream:ready() end
---@param count integer
---@return string
function pkg.Stream:read(count) end
---@return number
function pkg.Stream.size() end
]]
    local user = publish('consumer', [[
---@type Package
local p
---@type Stream
local s
return p.Stream:read(1), s:read(1), p.Stream.size(), s.size(), p.Stream:ready(), p.Stream.id, p.Stream
]])
    local first = returnRead(user)
    local other = assert(user.next[first])
    local function callResult(call) ---@async
        local value, complete = vm:evaluate('consumer', call)
        return complete and ls.vm.viewValue(value) or nil
    end
    local function verify(result) ---@async
        local node = first
        for _, expected in ipairs { result, result, 'number', 'number', 'boolean', 'integer', 'Stream' } do
            lt.assertEquals(callResult(node), expected)
            node = user.next[node]
        end
        for _, call in ipairs { first, other } do
            local field = assert(user.first[call])
            local receiver = assert(user.first[field])
            local names = vm:getFieldCompletionNames('consumer', receiver)
            assert(names.read and names.size and names.ready and names.id)
            local defs = assert(vm:getFieldDefinitions('consumer', field))
            lt.assertEquals(#assert(defs['module']), 1)
        end
    end
    publish('module', body)
    verify('string')
    assert(vm:releaseValues())
    verify('string')
    publish('module', body:gsub('return string', 'return boolean'))
    verify('boolean')
    publish('module', body:gsub('pkg%.Stream = Stream', 'pkg["Stream"] = Stream\npkg.other = {}'))
    verify('string')
    local function replaced(replacement) ---@async
        publish('module', body:gsub('pkg%.Stream = Stream', replacement))
        assert(callResult(other) ~= 'string', replacement)
    end
    replaced('pkg.Stream = Stream\npkg.Stream = {}')
    replaced('pkg.Stream = Stream\npkg = {}')
    replaced('pkg.Stream = Stream\npkg[key] = {}')
    replaced('pkg.Stream = Stream\nlocal other = pkg\nother.Stream = {}')
    replaced('pkg.Stream = Stream\nlocal other = pkg\nother[key] = {}')
    replaced('pkg.Stream = Stream\nif active then pkg.Stream = {} end')
    replaced('if active then pkg.Stream = Stream end')
    replaced('Stream = {}\npkg.Stream = Stream')
    replaced('pkg.Stream = Stream\nlocal function reset() Stream = {} end')
    replaced('---@type table\npkg.Stream = Stream')
    replaced('local other = {}\npkg.Stream = other')
    local initial = body:gsub('%-%-%-@class Package\nlocal pkg = {}\n', '')
    publish('module', (initial:gsub('pkg%.Stream = Stream', '---@class Package\nlocal pkg = { Stream = Stream }')))
    verify('string')
    vm:publish('module', nil)
    assert(callResult(other) ~= 'string')
    publish('module', body)
    verify('string')
end

-- 父类的普通子表在挂载后仍有写入，文件外应能看到原成员和新增方法。
do
    local user = publish('direct-use', [[
---@type Direct
local p
return p.font:get(1), p.font.ok(), p.font.code, p.font.child.flag, p.font.missing
]])
    local function result(index) ---@async
        local node = assert(returnRead(user))
        for _ = 2, index do node = assert(user.next[node]) end
        local value, complete = vm:evaluate('direct-use', node)
        return complete and ls.vm.viewValue(value) or nil, node
    end
    local function verify() ---@async
        for index, expected in ipairs { 'string', 'boolean', '4', 'false', 'any' } do
            local actual, node = result(index)
            lt.assertEquals(actual, expected, index)
            if index <= 2 then
                local field = assert(user.first[node])
                local receiver = assert(user.first[field])
                local names = vm:getFieldCompletionNames('direct-use', receiver)
                assert(names.get and names.ok and names.code and names.child)
                local defs = assert(vm:getFieldDefinitions('direct-use', field))
                lt.assertEquals(#assert(defs['direct']), 1)
            end
        end
    end
    local function set(init, prefix, fields)
        local code = [[
---@class Direct
local p = {}
]] .. init .. [[

local before = p.font.ok
]] .. (prefix or '') .. [[

---@param index integer
---@return string
function p.font:get(index) end
---@return boolean
function p.font.ok() end
]] .. (fields or [[
p.font.child = {}
p.font.child.flag = false
]])
        return publish('direct', code)
    end
    local direct = 'p.font = { code = 4 }'
    local ast = set(direct)
    verify()
    for node, kind in ipairs(ast.kind) do
        if kind == 'field' and ast.data[ast.next[ast.first[node]]] == 'ok' then
            lt.assertEquals(vm:getFieldStatus('direct', node), 'missing')
            break
        end
    end
    assert(vm:releaseValues())
    verify()
    set('p["font"] = { code = 4 }', 'p.other = {}')
    verify()
    set('local f = {}\nf.code = 4\np.font = f')
    verify()
    set('local f = { code = 1 }\np.font = f', 'p.font.code = 2\nf.code = 4', 'f.child = {}\np.font.child.flag = false')
    verify()
    local filled = [[
local f = { child = { flag = false } }
f.code = 4
---@return boolean
function f.ok() end
---@return string
function f:get(index) end
]]
    publish('direct', '---@class Direct\nlocal p = {}\n' .. filled .. 'p.font = f')
    verify()
    publish('direct', filled .. '---@class Direct\nlocal p = { font = f }')
    verify()
    publish('direct', filled .. '---@class Direct\nlocal p = { ["font"] = f }')
    verify()
    publish('direct', [[
---@class Direct
local p = { font = { child = { flag = false }, code = 4 } }
---@return boolean
function p.font.ok() end
---@return string
function p.font:get(index) end
]])
    verify()
    publish('direct', filled .. '---@class Direct\nlocal p = {\n---@type table\nfont = f }')
    assert(result(1) ~= 'string')
    publish('direct', filled .. '---@class Direct\nlocal p = { font = f }\nf = {}')
    assert(result(1) ~= 'string')
    set(direct, 'p.font = {}')
    assert(result(3) ~= '4')
    set(direct, 'p[dynamic] = {}')
    assert(result(1) ~= 'string')
    set(direct, 'if enabled then p.font = {} end')
    assert(result(1) ~= 'string')
    set(direct, 'local other = p\nother.font = {}')
    assert(result(1) ~= 'string')
    set('---@type table\n' .. direct)
    assert(result(1) ~= 'string')
    set(direct)
    verify()
end

-- 跨文件取得同一个共享表时，保留调用方写入和声明文件里的方法。
do
    local body = [[
local env = {}
---@return string
function env.read() end
---@class Outlet
---@field id integer
local Outlet = {}
---@return boolean
function Outlet:write() end
---@class State
local state = { env = env, out = Outlet }
function getState()
    return state
end
function getOutlet()
    return Outlet
end
function getEnv()
    return env
end
return state
]]
    publish('state', body)
    local before = publish('shared-first', 'return getEnv().read(), getOutlet():write()')
    local function checkShared() ---@async
        local node = returnRead(before)
        for i, expected in ipairs { 'string', 'boolean' } do
            local value, complete = vm:evaluate('shared-first', node)
            lt.assertEquals(complete and ls.vm.viewValue(value) or nil, expected, i)
            node = before.next[node]
        end
    end
    checkShared()
    local use = publish('read-state', [[
local s = getState()
local alias = s.env
alias.extra = 42
return s.env.extra, alias.extra, s.env.read(), s.out:write(), s.out.id
]])
    local function verify() ---@async
        local node = returnRead(use)
        for i, expected in ipairs { '42', '42', 'string', 'boolean', 'integer' } do
            local value, complete = vm:evaluate('read-state', node)
            lt.assertEquals(complete and ls.vm.viewValue(value) or nil, expected, i)
            if i == 3 then
                local field = assert(use.first[node])
                local names = vm:getFieldCompletionNames('read-state', assert(use.first[field]))
                assert(names.read)
                local defs = assert(vm:getFieldDefinitions('read-state', field))
                lt.assertEquals(#assert(defs['state']), 1)
            end
            node = use.next[node]
        end
    end
    verify()
    assert(vm:releaseValues())
    verify()
    checkShared()
    publish('state', (body:gsub('env = env', '["env"] = env')))
    verify()
    local updated = publish('read-state', [[
local first = getState()
local other = getState()
local alias = first.env
alias.read = nil
other.env.id = 1
local out = first.out
out.test = 10
return other.env.read, first.env.id, getEnv().id, getOutlet().test, other.out.test
]])
    local read = returnRead(updated)
    lt.assertEquals(vm:getFieldStatus('read-state', read), 'missing')
    for _, expected in ipairs { 1, 1, 10, 10 } do
        read = assert(updated.next[read])
        local value, ready = vm:evaluate('read-state', read)
        assert(ready)
        lt.assertEquals(value, expected)
    end
    local peek = publish('read-state', 'return getState().env.read()')
    for _, change in ipairs {
        'state.env = {}',
        'state[dynamic] = {}',
        'if maybe then state.env = {} end',
        'local alias = state\nalias.env = {}',
        'local alias = state.env\nalias.read = nil',
    } do
        publish('state', (body:gsub('function getState', change .. '\nfunction getState')))
        local actual, complete = vm:evaluate('read-state', returnRead(peek))
        assert(not complete or ls.vm.viewValue(actual) ~= 'string', change)
    end
end

-- 展开实例表时，方法会再次读取正在构造的表。完成后仍能从方法和局部别名取回已知字段。
do
    local body = publish('cycle', [[
---@class Container
local Holder = {}
function Holder:init()
    local data = {}
    self.data = data
    data.id = 7
    data.copy = self:read()
    data.cycle = self:cycle()
end
function Holder:read()
    local data = self.data
    return data.id
end
function Holder:cycle()
    return self.data.cycle
end
]])
    local use = publish('outside', [[
---@type Container
local obj
return obj.data.id, obj:read(), obj.data.cycle
]])
    local statement = assert(require 'parser.guide'.eachKind(body, 'return')())
    local read = assert(body.first[statement])
    local member = returnRead(use)
    local call = assert(use.next[member])
    ---@async
    local function checkValue(uri, node)
        local value, complete = vm:evaluate(uri, node)
        assert(complete)
        lt.assertEquals(value, 7)
    end
    local valueCache = require 'vm.value-cache'
    for _, diagnostic in ipairs { false, true } do
        local guard <close> = diagnostic and valueCache.beginDiagnostic(vm)
        checkValue('outside', member)
        assert(valueCache.current(vm).values['outside']?[member] == 7)
        local unknown, ready = vm:evaluate('outside', assert(use.next[call]))
        lt.assertEquals(ready and ls.vm.viewValue(unknown), 'any')
        checkValue('cycle', read)
        checkValue('outside', call)
        assert(vm:releaseValues())
        checkValue('cycle', read)
        checkValue('outside', member)
        checkValue('outside', call)
    end
end

-- 预热返回闭包的方法时，构造中的回调数组会反向依赖当前方法。
do
    publish('populate', [[
---@class Deferred
local Holder = {}
function Holder:init()
    local data = {}
    self.data = data
    data.id = 7
    data.callbacks = { self:make() }
end
function Holder:make()
    return function () return self.data.id end
end
]])
    publish('lookup', [[
---@type Deferred
local obj
return obj.data.callbacks[1]
]])
    publish('owner', [[
local data = {}
---@class NamedTable
local owner = { data = data }
data.id = 7
data.callbacks = { makeEntry() }
function getData() return data end
]])
    publish('maker', [[
function makeEntry()
    return function () return getData().id end
end
]])
    publish('shared-lookup', 'return getData().callbacks[1]')
    ---@async
    local function checkCallback(source, uri)
        vm:getGraph(source)
        ls.vm.prepareFunctionSignatures(vm, source, function () end)
        local callback, ready = vm:getMainReturn(uri)
        assert(ready and ls.vm.isSignature(callback))
        assert(vm:releaseValues())
        callback, ready = vm:getMainReturn(uri)
        assert(ready and ls.vm.isSignature(callback))
    end
    checkCallback('populate', 'lookup')
    checkCallback('maker', 'shared-lookup')
end

-- 展开中的类字段只影响当前求值，暂停与取消都不能给其他协程留下占位。
do
    local store = ls.vm.create()
    store:publish('pause', parser.parse([[
---@class Pause
local Holder = {}
function Holder:init()
    local data = {}
    self.data = data
    data.id = request
end
---@type Pause
local holder
return holder.data.id
]]))
    for _, cancel in ipairs { true, false } do
        local pending = true
        store.resolveEnvironment = function (_, _, _, name) ---@async
            if name ~= 'request' then return nil end
            if pending then
                pending = false
                coroutine.yield()
            end
            return 7, true
        end
        ---@async
        local function checkMember()
            local value, complete = store:getMainReturn('pause')
            assert(complete)
            lt.assertEquals(value, 7)
        end
        local job = coroutine.create(checkMember)
        assert(coroutine.resume(job))
        assert(coroutine.status(job) == 'suspended')
        if cancel then assert(coroutine.close(job)) end
        checkMember()
        if not cancel then assert(coroutine.resume(job)) end
        assert(coroutine.status(job) == 'dead' and store:releaseValues())
    end
end
