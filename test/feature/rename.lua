TEST_FRAME([[
---@class Class.Base: Class.Registered
---@class Class.Registered

---@declareclass name: Class.Registered
---@param name string
function Declare(name) end

---@param obj Class.Registered
function flush(obj) end

---@param obj Class.Registered
function preset(obj) end

---@class Class.RegisteredExtra
local label = 'Class.Registered'
return label
]], function (_, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    local name = 'Class.Registered'
    local offsets = {}
    local pos = 1
    for i = 1, 5 do
        pos = assert(doc.text:find(name, pos, true))
        offsets[pos-1] = true
        pos = pos + #name
    end
    ---@async
    local function rename(offset, replacement)
        local target = assert(ls.feature.rename.target(scope, ast, doc.text, offset))
        return ls.feature.rename.locations(scope, uri, target, replacement, ls.task.create())
    end
    for offset in pairs(offsets) do
        local edits = assert(rename(offset + 7, 'Class.Object'))
        lt.assertEquals(#edits, 5)
        local edited = {}
        for _, edit in ipairs(edits) do
            lt.assertEquals(edit.uri, uri)
            lt.assertEquals(edit.range[2] - edit.range[1], #name)
            edited[edit.range[1]] = true
        end
        lt.assertEquals(edited, offsets)
    end
    local declaration = assert(doc.text:find('Registered\n\n', 1, true))
    for _, invalid in ipairs { 'Class.Base', '.Object', 'Class.', 'Class..Object', 'Class.1', 'Class.Object()' } do
        assert(not rename(declaration, invalid), invalid)
    end
    assert(not rename(assert(doc.text:find('local label', 1, true)) + 6, 'Class.Object'))
end)

TEST_FRAME([==[
local service = { ['<!run!>'] = true, ["taken"] = false }
service.<!run!> = 1
print(service["<!run!>"], service[ [=[<!run!>]=] ])
do
    local service = {}
    service.run = 2
end
]==], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    local function rename(offset, name) ---@async
        local target = assert(ls.feature.rename.target(scope, ast, doc.text, offset))
        return ls.feature.rename.locations(scope, uri, target, name, ls.task.create())
    end
    for _, mark in ipairs(marks['!']) do
        local offset = mark[1]
        local edits = assert(rename(offset, 'start'))
        lt.assertEquals(#edits, #marks['!'])
        local changed = {}
        for _, edit in ipairs(edits) do
            lt.assertEquals(edit.uri, uri)
            changed[edit.range[1]] = edit.range[2]
        end
        for _, range in ipairs(marks['!']) do
            lt.assertEquals(changed[range[1]], range[2])
        end
        assert(not rename(offset, 'taken'))
    end
end)

TEST_FRAME([[
local api = {}
api.run = 1
print(api['r\117n'], 'run')
]], function (_, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    local offset = assert(doc.text:find('run', 1, true))
    local target = assert(ls.feature.rename.target(scope, ast, doc.text, offset))
    assert(not ls.feature.rename.locations(scope, uri, target, 'start', ls.task.create()))
    assert(not ls.feature.rename.target(scope, ast, doc.text, assert(doc.text:find("'run'", 1, true))))
end)

TEST_FRAME([[
---@class RenamePanel
local Panel = {}
function Panel:<!show!>() end
function Panel:use() self:<!show!>() end
---@type RenamePanel, RenamePanel
local a, b
a:<!show!>()
b['<!show!>'](b)
---@class ChildPanel: RenamePanel
local Child = {}
function Child:show() end
Child:show()
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    for _, mark in ipairs(marks['!']) do
        local target = assert(ls.feature.rename.target(scope, ast, doc.text, mark[1]))
        local edits = assert(ls.feature.rename.locations(scope, uri, target, 'open', ls.task.create()))
        lt.assertEquals(#edits, #marks['!'])
        local changed = {}
        for _, edit in ipairs(edits) do
            lt.assertEquals(edit.uri, uri)
            changed[edit.range[1]] = edit.range[2]
        end
        for _, range in ipairs(marks['!']) do
            lt.assertEquals(changed[range[1]], range[2])
        end
        assert(not ls.feature.rename.locations(scope, uri, target, 'use', ls.task.create()))
    end
end)

TEST_FRAME([[
---@class RenameLeft
local Left = {}
function Left:<!zoom!>() end
---@class RenameRight
local Right = {}
function Right:<!zoom!>() end
---@type RenameLeft, RenameRight, RenameLeft | RenameRight
local a, b, both
a:<!zoom!>()
b:<!zoom!>()
both:<!zoom!>()
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    for _, mark in ipairs(marks['!']) do
        local target = assert(ls.feature.rename.target(scope, ast, doc.text, mark[1]))
        assert(not ls.feature.rename.locations(scope, uri, target, 'open', ls.task.create()))
    end
end)

TEST_FRAME([[
---@meta
---@class RenameParent
RenameParent = {}
---@class RenameMixed: RenameParent
RenameMixed = RenameParent:derive()
function RenameMixed:<!create!>() end
]], function (marks, uri, scope)
    local second = scope.uri / 'mixed-rename-write.lua'
    local reader = scope.uri / 'mixed-rename-read.lua'
    local code, writes = test.catch([[
---@meta
---@class RenameMixed
local Prototype = {}
RenameMixed = {}
function RenameMixed.<!create!>() end
RenameMixed.<!create!>()
]], '!')
    local text, calls = test.catch([[
---@type RenameMixed
local x
x:<!create!>()
RenameMixed.<!create!>()
]], '!')
    local other <close> = ls.file.setServerText(second, code)
    local file <close> = ls.file.setServerText(reader, text)
    assert(scope:awaitSnapshot(second))
    assert(scope:awaitSnapshot(reader))
    local function reject(path, ranges) ---@async
        local doc = assert(scope:getDocument(path))
        local ast = assert(doc.ast)
        for _, mark in ipairs(ranges) do
            local target = assert(ls.feature.rename.target(scope, ast, doc.text, mark[1]))
            assert(not ls.feature.rename.locations(scope, path, target, 'produce', ls.task.create()))
        end
    end
    reject(uri, marks['!'])
    reject(second, writes['!'])
    reject(reader, calls['!'])
    other:setServerText(code:match('^(.-)\nRenameMixed.create%(%)') or code)
    file:setServerText(text:match('^(.-)\nRenameMixed.create%(%)') or text)
    assert(scope:awaitSnapshot(second))
    assert(scope:awaitSnapshot(reader))
    reject(reader, { calls['!'][1] })
    other:setServerText('---@meta')
    assert(scope:awaitSnapshot(second))
    local doc = assert(scope:getDocument(reader))
    local target = assert(ls.feature.rename.target(scope, assert(doc.ast), doc.text, calls['!'][1][1]))
    lt.assertEquals(#assert(ls.feature.rename.locations(scope, reader, target, 'produce', ls.task.create())), 2)
end)

TEST_FRAME([[
---@class InstanceMethod
local Panel = {}
function Panel:<!show!>() end
---@type InstanceMethod, InstanceMethod
local a, b
a:<!show!>()
local alias = b
b:<!show!>()
alias.<!show!> = function () end
b:<!show!>()
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    for _, mark in ipairs(marks['!']) do
        local target = assert(ls.feature.rename.target(scope, ast, doc.text, mark[1]))
        assert(not ls.feature.rename.locations(scope, uri, target, 'display', ls.task.create()))
    end
end)

TEST_FRAME([[
---@class RenameEmitter
---@field <!on!> fun(name: string)
local Emitter = {}
function Emitter:<!on!>(name) end
---@class RenameWidget: RenameEmitter
---@field <!on!> fun(name: 'first')
---@field <!on!> fun(name: 'second')
---@field taken number
local Widget = {}
---@class RenameOwn: RenameEmitter
---@field on fun(name: 'other')
local Own = {}
function Own:on(name) end
Emitter:<!on!>('key')
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    for _, mark in ipairs(marks['!']) do
        local target = assert(ls.feature.rename.target(scope, ast, doc.text, mark[1]))
        local edits = assert(ls.feature.rename.locations(scope, uri, target, 'subscribe', ls.task.create()))
        lt.assertEquals(#edits, #marks['!'])
        for i, range in ipairs(marks['!']) do
            lt.assertEquals(edits[i].range, range)
        end
        assert(not ls.feature.rename.locations(scope, uri, target, 'taken', ls.task.create()))
    end
end)

for _, code in ipairs {
    'local Panel = { <!show!> = function(self) end }',
    "local Panel = { ['<!show!>'] = function(self) end }",
    'local Panel = {}\nPanel.<!show!> = function(self) end',
    "local Panel = {}\nPanel['<!show!>'] = function(self) end",
} do
    TEST_FRAME([[
---@class RenameLiteral
---@field <!show!> fun(self: RenameLiteral)
---@field taken number
]] .. code .. [[

---@type RenameLiteral, RenameLiteral
local a, b
a:<!show!>()
b['<!show!>'](b)
Panel:<!show!>()
]], function (marks, uri, scope)
        local doc = assert(scope:getDocument(uri))
        local ast = assert(doc.ast)
        for _, mark in ipairs(marks['!']) do
            local target = assert(ls.feature.rename.target(scope, ast, doc.text, mark[1]))
            local edits = assert(ls.feature.rename.locations(scope, uri, target, 'display', ls.task.create()))
            lt.assertEquals(#edits, #marks['!'], code)
            for i, range in ipairs(marks['!']) do
                lt.assertEquals(edits[i].range, range)
            end
            assert(not ls.feature.rename.locations(scope, uri, target, 'taken', ls.task.create()))
        end
    end)
end

TEST_FRAME([[
---@class RenamedLiteral
local Panel = { <!run!> = function(self) end }
---@type RenamedLiteral, RenamedLiteral
local a, b
a:<!run!>()
b.<!run!> = function() end
b:<!run!>()
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    for _, mark in ipairs(marks['!']) do
        local target = assert(ls.feature.rename.target(scope, ast, doc.text, mark[1]))
        assert(not ls.feature.rename.locations(scope, uri, target, 'execute', ls.task.create()))
    end
end)

for _, code in ipairs {
    'local C = { <!run!> = function() end, [key] = 1 }',
    'local C = { <!run!> = function() end, <!run!> = function() end }',
    'local C = { <!run!> = function() end }\nlocal alias = C\nalias[key] = 1',
    'local C = { <!run!> = function() end }\nC = {}',
    'local C = { <!run!> = function() end }\nif flag then C.<!run!> = function() end end',
    'local C = { <!run!> = 0 }\nfunction C:<!run!>() end',
    'local C = {}\nC.<!run!> = function() end\nC.<!run!> = false',
    'local C = {}\nC.<!run!> = 0\nC.<!run!> = function() end',
    'local C = { <!run!> = function() end }\n---@type GuardedMethod\nlocal other\nother.<!run!> = function() end',
    'local C = {}\nfunction C:<!run!>() end\n---@type GuardedMethod\nlocal other\nother.<!run!> = 1',
    'C = {}\nfunction C:<!run!>() end\n---@type GuardedMethod\nlocal C\nfunction C:<!run!>() end',
} do
    TEST_FRAME('---@class GuardedMethod\n' .. code .. [[

---@type GuardedMethod
local a
a:<!run!>()
]], function (marks, uri, scope)
        local doc = assert(scope:getDocument(uri))
        local ast = assert(doc.ast)
        for _, mark in ipairs(marks['!']) do
            local target = assert(ls.feature.rename.target(scope, ast, doc.text, mark[1]))
            assert(not ls.feature.rename.locations(scope, uri, target, 'runTask', ls.task.create()), code)
        end
    end)
end

TEST_FRAME([[
local data = { x = { { ['<!type!>'] = ENUM.VALUE1 }, { type = ENUM.VALUE1 } } }
print(data.x[1].<!type!>, data.x[2].type)
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    for _, mark in ipairs(marks['!']) do
        local target = assert(ls.feature.rename.target(scope, ast, doc.text, mark[1]))
        local edits = assert(ls.feature.rename.locations(scope, uri, target, 'kind', ls.task.create()))
        lt.assertEquals(#edits, 2)
        lt.assertEquals(edits[1].range, marks['!'][1])
        lt.assertEquals(edits[2].range, marks['!'][2])
    end
end)

TEST_FRAME([[
local parent = { <!key!> = 1 }
local child = setmetatable({}, { __index = parent })
local alias = child
local inherited = alias.<!key!>
child.<?key?> = 2
local current = child.<?key?>
local viaAlias = alias.<?key?>
local original = parent.<!key!>
]], function (marks, uri, scope)
    scope:buildRoots({})
    local meta = scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local basic <close> = test.openBuiltin(scope, meta.uri / 'basic.lua')
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    for _, group in ipairs { '?', '!' } do
        local expected = marks[group]
        for _, mark in ipairs(expected) do
            local offset = mark[1] + 1
            local target = assert(ls.feature.rename.target(scope, ast, doc.text, offset))
            local edits = assert(ls.feature.rename.locations(scope, uri, target, 'updated', ls.task.create()))
            lt.assertEquals(#edits, #expected)
            local changed = {}
            for _, edit in ipairs(edits) do
                lt.assertEquals(edit.uri, uri)
                changed[edit.range[1]] = edit.range[2]
            end
            for _, range in ipairs(expected) do
                lt.assertEquals(changed[range[1]], range[2])
            end
            lt.assertEquals(#ls.feature.references(uri, offset, false), #expected - 1)
            local writes = ls.feature.implementation(uri, offset)
            lt.assertEquals(#writes, 1)
            lt.assertEquals(writes[1].range, expected[1])
        end
    end
    scope.roots = {}
end)

TEST_FRAME([[
local parent = { key = true }
local child = setmetatable({ <!key!> = false }, { __index = parent })
child.<!key!> = 2
local function separate(opt) return { key = 3 } end
local other = separate({ <?key?> = 4 })
print(parent.key, child.<!key!>, other.key)
]], function (marks, uri, scope)
    scope:buildRoots({})
    local meta = scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local basic <close> = test.openBuiltin(scope, meta.uri / 'basic.lua')
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    for _, mark in ipairs(marks['!']) do
        local offset = mark[1] + 1
        local target = assert(ls.feature.rename.target(scope, ast, doc.text, offset))
        local edits = assert(ls.feature.rename.locations(scope, uri, target, 'other', ls.task.create()))
        lt.assertEquals(#edits, 3)
        lt.assertEquals(#ls.feature.implementation(uri, offset), 2)
    end
    lt.assertEquals(#ls.feature.references(uri, marks['?'][1][1], true), 0)
    scope.roots = {}
end)
