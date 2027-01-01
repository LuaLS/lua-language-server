TEST_FRAME([[
---@class User
local User = {}
---@param value integer
---@return integer
function User:<!id!>(value) end
---@class Guest
local Guest = {}
function Guest:id() end
---@class Input
---@field player? User
---@class Options
---@field run? fun(param: Input)
---@param options Options | function
local function register(options) end
---@type User
local current
local hub = {}
function hub:on(key, handler)
    register {
        run = function(<?param?>)
            local <?player?> = param.<?player?> or current
            handler(player, key)
        end
    }
end
hub:on('load', function(<?p?>)
    local <?id?> = <!p!>:<?id?>(false)
end)
hub:on('save', function(<?q?>) end)
]], function (marks, uri, scope)
    local results = {}
    for i, m in ipairs(marks['?']) do
        results[i] = assert(ls.feature.hover(uri, m[1])).items[1].label
    end
    lt.assertEquals(results, {
        '(parameter) param: Input~',
        'local player: User',
        '(field) param.player: (User?)~',
        '(parameter) p: User~',
        'local id: integer~',
        '(method) p.id: function',
        '(parameter) q: User~',
    })
    local locations = ls.feature.definition(uri, marks['?'][6][1])
    lt.assertEquals(#locations, 1)
    lt.assertEquals(locations[1].range, marks['!'][1])
    local document = assert(scope:getDocument(uri))
    local read = assert(document:findSnapshotNode(marks['!'][2][1], 'read'))
    do
        local guard <close> = require 'vm.value-cache'.beginDiagnostic(scope.vm)
        local value, ready = scope.vm:evaluate(uri, read)
        assert(ready)
        lt.assertEquals(ls.vm.viewValue(value), 'any')
    end
    local hint, ready = scope.vm:evaluate(uri, read)
    assert(ready)
    lt.assertEquals(ls.vm.viewValue(hint), 'User~')
    for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
        assert(not diagnostic.code:match('^type%-'), diagnostic.message)
    end
end)

TEST_FRAME([[
---@class Model
local Model = {}
---@type Model
local model

local function invoke(callback) callback(model) end
invoke(function(<?plain?>) end)
---@param cb any
local function explicit(cb) cb(model) end
explicit(function(<?untyped?>) end)
---@param cb fun(item: string)
local function specified(cb) cb(model) end
specified(function(<?typed?>) end)
local function conflict(cb)
    cb(model)
    cb('x')
end
conflict(function(<?ambiguous?>) end)
local function reassign(cb)
    cb = other
    cb(model)
end
reassign(function(<?rebound?>) end)
local function capture(cb)
    local function mutate() cb = other end
    cb(model)
end
capture(function(<?captured?>) end)
local function unbound(cb) cb(missing) end
unbound(function(<?absent?>) end)
local function many(cb, ...) cb(...) end
many(function(<?empty?>) end)
local function cycle(cb) cb(cb) end
cycle(function(<?recursive?>) end)
local function choose(cb) cb(model) end
---@param item any
local function preserve(<?item?>) end
choose(preserve)
]], function (marks, uri)
    local labels = {}
    for i, m in ipairs(marks['?']) do
        labels[i] = assert(ls.feature.hover(uri, m[1])).items[1].label
    end
    lt.assertEquals(labels, {
        '(parameter) plain: Model~',
        '(parameter) untyped: any',
        '(parameter) typed: string',
        '(parameter) ambiguous: any',
        '(parameter) rebound: any',
        '(parameter) captured: any',
        '(parameter) absent: any',
        '(parameter) empty: any',
        '(parameter) recursive: any',
        '(parameter) item: any',
    })
end)

TEST_FRAME([[
---@class Options
---@field run fun(i: integer)
---@class Other
---@field run fun(i: string)
---@type Options | function
local first = { run = function(<?number?>) end }
---@return (fun()) | Options
local function make()
    return { run = function(<?returned?>) end }
end
---@param settings { nested: Options | function }
local function register(settings) end
register { nested = { run = function(<?nested?>) end } }
---@type Options | Other | function
local mixed = { run = function(<?conflict?>) end }
---@type Options | table | function
local loose = { run = function(<?unknown?>) end }
---@type Options | any | function
local broad = { run = function(<?wide?>) end }
---@type Options | function
local dynamic = { [field] = function(<?key?>) end }
---@type { run: (fun(value: integer)) | function }
local ambiguous = { run = function(<?inner?>) end }
]], function (marks, uri)
    local labels = {}
    for i, m in ipairs(marks['?']) do
        labels[i] = assert(ls.feature.hover(uri, m[1])).items[1].label
    end
    lt.assertEquals(labels, {
        '(parameter) number: integer~',
        '(parameter) returned: integer~',
        '(parameter) nested: integer~',
        '(parameter) conflict: any',
        '(parameter) unknown: any',
        '(parameter) wide: any',
        '(parameter) key: any',
        '(parameter) inner: any',
    })
end)

TEST_FRAME([[
emit(function(<?value?>) end)
]], function (marks, uri, scope)
    local provider = scope.uri / 'invoke.lua'
    local parse = require 'parser'.parse
    local source = [=[
---@class Remote
local Remote = {}
---@type Remote
local obj
function emit(callback)
    callback(obj)
end
]=]
    local function check(code, expected) ---@async
        scope.vm:publish(provider, parse(code))
        local h = assert(ls.feature.hover(uri, marks['?'][1][1]))
        lt.assertEquals(h.items[1].label, '(parameter) value: ' .. expected)
    end
    check(source, 'Remote~')
    check(source:gsub('callback%(obj%)', 'callback(obj)\n    callback(false)'), 'any')
    check(source:gsub('class Remote', 'class(local) Remote'), 'any')
    check(source:gsub('Remote', 'Updated'), 'Updated~')
    scope.vm:publish(provider, nil)
end)

TEST_FRAME([[
---@class Event.Hit
---@field damage integer
---@generic T = any
---@param name Event.`T`
---@param entity table
---@param handler fun(data: T)
---@param source? string
local function listen(name, entity, handler, source) end
listen('Hit', missing(), function(<?hit?>)
    local <?damage?> = hit.damage
    ---@type boolean
    local value = hit.damage
end)
listen('Hit', {}, function(<?normal?>) end)
listen('Hit', {}, function(<?other?>) end, missing.field)
listen('Hit', {}, function(<?last?>) end, missing())
listen('Nothing', missing(), function(<?absent?>) end)
listen(missing(), {}, function(<?key?>) end)
---@param hit string
local function handle(<?hit?>) end
listen('Hit', missing(), handle)
]], function (marks, uri)
    local before = ls.feature.diagnostic(uri)
    local labels = {}
    for i, mark in ipairs(marks['?']) do
        labels[i] = assert(ls.feature.hover(uri, mark[1])).items[1].label
    end
    lt.assertEquals(labels, {
        '(parameter) hit: Event.Hit~',
        'local damage: integer~',
        '(parameter) normal: Event.Hit',
        '(parameter) other: Event.Hit~',
        '(parameter) last: any',
        '(parameter) absent: any',
        '(parameter) key: any',
        '(parameter) hit: string',
    })
    lt.assertEquals(ls.feature.diagnostic(uri), before)
    for _, diagnostic in ipairs(before) do
        assert(diagnostic.code ~= 'type-assign-mismatch', diagnostic.message)
    end
end)

TEST_FRAME([[
---@class Data
---@field key integer
---@type Data
local row
---@generic T
---@param record T
---@param extra T
---@param fn fun(arg: T)
local function together(record, extra, fn) end
together(row, missing(), function(<?conflict?>) end)
---@generic T
---@param record T
---@param extra string
---@param fn fun(arg: T)
---@overload fun(record: Data, extra: integer, fn: fun(arg: string))
local function overloaded(record, extra, fn) end
overloaded(row, missing(), function(<?ambiguous?>) end)
---@generic T
---@param record T
---@param extra string
---@param fn fun(arg: T)
local function pick(record, extra, fn) end
---@type table<integer, Data?>
local values
pick(row, missing(), function(<?valid?>)
    local <?optional?> = values[valid.key]
end)
pick(missing(), '', function(<?none?>) end)
]], function (marks, uri)
    local labels = {}
    for i, mark in ipairs(marks['?']) do
        labels[i] = assert(ls.feature.hover(uri, mark[1])).items[1].label
    end
    lt.assertEquals(labels, {
        '(parameter) conflict: any',
        '(parameter) ambiguous: any',
        '(parameter) valid: Data~',
        'local optional: (Data?)~',
        '(parameter) none: any',
    })
end)

TEST_FRAME([[
---@param callback fun(ok: boolean, result?: table, err: string?)
local function request(callback) end
local api = {}
function api:send(done)
    request(function(status, value, message)
        local copy = value
        if type(done) == 'function' then
            done(copy, status, message)
        end
    end)
end
api:send(function(<?response?>, <?success?>, <?errorText?>)
    local confirmed = <!success!>
end)
local function changed(cb)
    request(function(status, value)
        local copy = status
        copy = false
        cb(copy)
    end)
end
changed(function(<?mutated?>) end)
local function duplicate(cb)
    request(function(status)
        cb(status)
        cb(status)
    end)
end
duplicate(function(<?ambiguous?>) end)
local function plain(cb) cb(true) end
plain(function(<?literal?>) end)
local function explicit(cb)
    request(function(status) cb(status) end)
end
---@param value string
local function handle(<?value?>) end
explicit(handle)
]], function (marks, uri, scope)
    local labels = {}
    for i, m in ipairs(marks['?']) do
        labels[i] = assert(ls.feature.hover(uri, m[1])).items[1].label
    end
    lt.assertEquals(labels, {
        '(parameter) response: (table?)~',
        '(parameter) success: boolean~',
        '(parameter) errorText: (string?)~',
        '(parameter) mutated: any',
        '(parameter) ambiguous: any',
        '(parameter) literal: any',
        '(parameter) value: string',
    })
    local document = assert(scope:getDocument(uri))
    local read = assert(document:findSnapshotNode(marks['!'][1][1], 'read'))
    local guard <close> = require 'vm.value-cache'.beginDiagnostic(scope.vm)
    local value, ready = scope.vm:evaluate(uri, read)
    assert(ready)
    lt.assertEquals(ls.vm.viewValue(value), 'any')
end)

TEST_FRAME([[
send(function(<?ok?>) end)
]], function (marks, uri, scope)
    local provider = scope.uri / 'forward.lua'
    local parse = require 'parser'.parse
    ---@async
    local function check(input, expected)
        scope.vm:publish(provider, parse([[
---@param finish fun(success: {})
local function query(finish) end
function send(callback)
    query(function(success)
        local a = success
        local b = a
        callback(b)
    end)
end
]] % { input }))
        local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
        lt.assertEquals(hover.items[1].label, '(parameter) ok: ' .. expected)
    end
    check('boolean', 'boolean~')
    check('integer', 'integer~')
    check('any', 'any')
    scope.vm:publish(provider, nil)
end)
