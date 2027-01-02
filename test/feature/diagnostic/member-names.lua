---@async
local function checkInvisible(marks, uri)
    local found = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'invisible' then
            found[#found+1] = { diag.start, diag.finish }
        end
    end
    lt.assertEquals(found, marks['?'])
end

TEST_FRAME([[
---@class ByName
---@field _id integer
---@field public _label string
---@field (get) _value integer
---@field (public, set) _value integer
---@field (readonly) _token string
---@field sharedKey boolean
---@field localKey string
local ByName = {}
function ByName:_hide() end
---@public
function ByName:_show() end
---@type ByName
local obj
---@class Derived: ByName
local Derived = {}
function Derived:test()
    return self.<?_id?>, self.sharedKey
end
obj.<?_id?> = 3
obj._value = 2
obj:<?_hide?>()
obj:_show()
return obj.<?_id?>, obj._label, obj.<?_value?>, obj.<?_token?>, obj.<?sharedKey?>, obj.localKey
]], checkInvisible, {
    ['Lua.doc.privateName'] = { '_*' },
    ['Lua.doc.protectedName'] = { '_*', 'shared*' },
    ['Lua.doc.packageName'] = { '*' },
})

TEST_FRAME([[
---@type NamedRemote
local obj
return obj.<?secret?>, obj.<?localOnly?>, obj.visible
]], function (marks, uri, scope)
    local source = scope.uri / 'named' / 'remote.lua'
    scope.config:set(ls.fs.parent(source), 'Lua.doc.packageName', { '^local' })
    scope.config:set(ls.fs.parent(source), 'Lua.doc.privateName', { '[', '^secret$' })
    scope.config:set(ls.fs.parent(source), 'Lua.doc.regengine', 'lua')
    local file <close> = ls.file.setServerText(source, [[
---@class NamedRemote
---@field secret integer
---@field localOnly integer
---@field visible integer
]])
    assert(scope:awaitSnapshot(source))
    checkInvisible(marks, uri)
    scope.vm:publish(source, nil)
    for _, key in ipairs { 'packageName', 'privateName', 'regengine' } do
        scope.config:set(ls.fs.parent(source), 'Lua.doc.' .. key, nil)
    end
end)

do
    local parse = require 'parser'.parse
    local root = 'file:///name-access'
    local a <close> = ls.scope.create('a', root)
    local b <close> = ls.scope.create('b', root)
    local uri, lib = root / 'caller.lua', root / 'lib.lua'
    local declarations = parse([[
---@class SharedClass
---@field _secret integer
---@field public _visible integer
SharedClass = {}
SharedClass._extra = 1
SharedClass['_literal'] = 2
function SharedClass:_method() end
]])
    local caller = parse('---@type SharedClass\nlocal obj\nreturn obj')
    local read = require 'test.vm.return-read'(caller)
    ---@async
    local function check(scope, hidden)
        local vm = scope.vm
        local names = vm:getFieldCompletionNames(uri, read)
        lt.assertEquals(names._visible ~= nil, true)
        for _, key in ipairs { '_secret', '_method', '_extra', '_literal' } do
            lt.assertEquals(vm:canAccessMember(uri, read, key), not hidden)
            lt.assertEquals(names[key] ~= nil, not hidden)
        end
    end
    local function publish(scope, pattern)
        scope.config:setClient('Lua.doc.privateName', pattern)
        scope.vm:publish(lib, declarations)
        scope.vm:publish(uri, caller)
    end
    publish(a, { '_*' })
    publish(b, nil)
    check(a, true)
    check(b, false)
    check(a, true)
    a.vm:publish(lib, nil)
    publish(a, nil)
    check(a, false)
    b.vm:publish(lib, nil)
    publish(b, { '_*' })
    check(b, true)
    check(a, false)
end

TEST_FRAME([[
---@class LiteralAccess
---@field private ['secret'] integer
---@field protected ['guarded'] integer
---@field ['_internal'] integer
---@field public ['_public'] integer
local Base = {}
function Base:test()
    return self.secret, self._internal, self.guarded
end
---@class LiteralChild: LiteralAccess
local Child = {}
function Child:read()
    return self.<?secret?>, self.guarded
end
---@type LiteralAccess
local obj
obj[<?'secret'?>] = 1
return obj.<?secret?>, obj.<?guarded?>, obj.<?_internal?>, obj._public
]], checkInvisible, {
    ['Lua.doc.privateName'] = { '_*' },
})

TEST_FRAME([=[
---@class VowelNames
local C = {}
C._A, C._Z = 1, 2
C._a = 3
C['_e'] = 4
C._z = 5
C._AA = 6
C._aa = 7
---@public
C._i = 8
---@public
C['_o'] = 9
function C:read()
    return self._a, self['_e']
end
local plain = {}
plain._a = 1
---@type VowelNames
local obj
obj.<?_A?> = 2
return obj.<?_Z?>, obj[<?'_a'?>], obj.<?_e?>, obj._i, obj._o, obj._z, obj._AA, obj._aa, plain._a
]=], checkInvisible, {
    ['Lua.doc.privateName'] = { '_[aeiouA-Z]' },
})

TEST_FRAME([=[
---@class SuffixNames
---@field public _visible integer
local C = {}
C._a = 1
C._a1 = 2
C.__a = 3
C.__a1 = 4
C._visible = 5
C._end_ = 6
---@type SuffixNames
local obj
return obj.<?_a?>, obj.<?_a1?>, obj.<?__a?>, obj.<?__a1?>, obj._visible, obj._end_
]=], checkInvisible, {
    ['Lua.doc.privateName'] = { '_*[a-zA-Z0-9]' },
})

TEST_FRAME([[
---@class BasePrototype
---@field private hidden string
local Base = {}
---@class Prototype: BasePrototype
---@field private own integer
local Prototype = {}
local alias = Prototype
print(alias.own)
print(alias.<?hidden?>)
---@type Prototype
local obj
print(obj.<?own?>)
alias = { hidden = true }
print(alias.hidden)
]], checkInvisible)
