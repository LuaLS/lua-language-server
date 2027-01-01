TEST_REF [[
local mt = {}
function mt.<!m1!>() end
mt.<?<!m1!>?>()
]]

TEST_REF [[
local mt = {}
function mt:<!m1!>() end
mt:<?<!m1!>?>()
]]

TEST_REF [[
local mt = {}
<?function?> mt:<!m1!>()
end
mt:<!m1!>()
]]

TEST_REF [[
function <!foo!>()
end
<?<!foo!>?>()
]]

TEST_REF [[
<?function?> <!foo!>()
end

<!foo!>()
]]

TEST_REF [[
local f = <?function?> () end
<!f()!>
]]

TEST_REF [[
<!(<?function?> () end)()!>
]]

TEST_REF [[
local function foo()
    return <?function?> () end
end

<!foo()()!>
]]

TEST_REF [[
---@class RefPanel
local Panel = {}
function Panel:<!open!>() end
function Panel:run() self:<!open!>() end
---@type RefPanel, RefPanel
local a, b
a:<?<!open!>?>()
b.<!open!>(b)
Panel:<!open!>()
local other = {}
function other:open() end
other:open()
]]

TEST_REF([[
---@class RefPanel
local Panel = {}
function Panel:<?open?>() end
---@type RefPanel, RefPanel
local a, b
a:<!open!>()
b[<!'open'!>](b)
]], false)

TEST_REF [[
---@class BasePanel
local Base = {}
function Base:<!show!>() end
---@class ChildPanel: BasePanel
local Child = {}
---@class OwnPanel: BasePanel
local Own = {}
function Own:show() end
---@type ChildPanel, OwnPanel, BasePanel
local child, own, base
child:<?<!show!>?>()
Child:<!show!>()
own:show()
base:<!show!>()
]]

TEST_REF [[
---@class BasePanel
local Base = {}
function Base:show() end
---@class OwnPanel: BasePanel
local Own = {}
function Own:<?<!show!>?>() end
---@type OwnPanel, BasePanel
local own, base
own:<!show!>()
base:show()
]]

TEST_REF [[
---@class RefPanel
local Panel = {}
function Panel:<!open!>() end
---@class OtherPanel
local Other = {}
function Other:open() end
---@type RefPanel, RefPanel | OtherPanel
local a, both
a:<?<!open!>?>()
both:open()
]]

TEST_REF [[
---@class RefPanel
local Panel = {}
function Panel:open() end
---@class OtherPanel
local Other = {}
function Other:open() end
---@type RefPanel, RefPanel | OtherPanel
local a, both
a:open()
both:<?<!open!>?>()
both:<!open!>()
]]

TEST_REF [[
---@class PanelBase
local Base = {}
function Base:<!show!>() end
---@class FirstPanel: PanelBase
local First = {}
---@class SecondPanel: PanelBase
local Second = {}
---@type FirstPanel | SecondPanel
local both
both:<?<!show!>?>()
]]

TEST_REF [[
---@class PanelParent
local Parent = {}
function Parent:<!show!>() end
---@class PanelChild: PanelParent
local Other = {}
Other.show = 1
print(Other.show)
---@class PanelValue: PanelParent
local Value = { show = false }
print(Value.show)
---@class PanelOverride: PanelParent
local Override = {}
Override.show = function () end
Override:show()
Parent:<?<!show!>?>()
]]

TEST_REF [[
---@class RefDeclaredBase
---@field show fun(self: RefDeclaredBase)
local Base = {}
function Base:show() end
---@class RefDeclaredChild: RefDeclaredBase
local Child = {}
function Child:<!show!>() end
---@type RefDeclaredChild
local value
value:<?<!show!>?>()
]]

TEST_REF [[
---@class RefRoot
local Root = {}
function Root:<!render!>() end
---@class RefNumber: RefRoot
local Number = {}
Number.render = 1
---@class RefDeclared: RefRoot
---@field render number
local Declared = {}
---@class RefConstructed: RefRoot
local Constructed = { render = 1 }
---@class RefDeep: RefConstructed
local Deep = {}
---@type RefRoot, RefNumber, RefDeclared, RefConstructed, RefDeep
local root, a, b, c, d
print(a.render, b.render, c.render, d.render)
root:<?<!render!>?>()
]]

TEST_REF [[
---@class RefInstance
local Panel = {}
function Panel:<!show!>() end
---@type RefInstance, RefInstance, RefInstance
local plain, first, second
first:show()
first.show = function () end
first:show()
function second:show() end
second:show()
plain:<?<!show!>?>()
]]

TEST_REF [[
---@class ReferenceEmitter
---@field <!on!> fun(name: string)
local Emitter = {}
function Emitter:<!on!>(name) end
---@class ReferenceWidget: ReferenceEmitter
---@field <!on!> fun(name: 'first')
---@field <?<!on!>?> fun(name: 'second')
local Widget = {}
---@alias ReferenceHandler fun(name: 'alias')
---@class ReferenceButton: ReferenceEmitter
---@field <!on!> ReferenceHandler
local Button = {}
---@class ReferenceOtherWidget: ReferenceEmitter
---@field on fun(name: 'other')
local Other = {}
function Other:on(name) end
---@type ReferenceWidget, ReferenceButton, ReferenceOtherWidget
local w, b, o
w:<!on!>('first')
b:<!on!>('alias')
o:on('other')
]]

TEST_REF [[
---@class LiteralPanel
local Panel = { <!open!> = function(self) end }
---@class ChildPanel: LiteralPanel
local Child = {}
---@class OtherPanel: LiteralPanel
local Other = { open = function(self) end }
---@type LiteralPanel, ChildPanel, OtherPanel
local a, b, c
a:<?<!open!>?>()
b:<!open!>()
c:open()
Panel:<!open!>()
]]

TEST_REF [[
---@class LiteralIndex
local Panel = { [<?<!'show'!>?>] = function(self) end }
---@type LiteralIndex, LiteralIndex
local a, b
a:<!show!>()
b[<!"show"!>](b)
]]

TEST_REF([[
---@class LiteralAssignment
local Panel = {}
Panel.<?show?> = function(self) end
---@type LiteralAssignment, LiteralAssignment
local a, b
a:<!show!>()
b[<!'show'!>](b)
]], false)

TEST_REF [[
---@class LiteralAssignment
local Panel = {}
Panel[<!'show'!>] = function(self) end
---@type LiteralAssignment, LiteralAssignment
local a, b
a:<?<!show!>?>()
b.<!show!>(b)
]]

TEST_FRAME([[
local a = require 'ref-first'
local b = require 'ref-second'
local copy = a
a.<?pick?>(1)
copy.<?pick?>(2)
b.pick(3)
]], function (marks, uri, scope)
    scope:buildRoots({})
    local root, meta = scope.roots[1], scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local packageUri = meta.uri / 'package.lua'
    local library <close> = ls.file.setServerText(packageUri, assert(ls.afs.read(packageUri)))
    assert(scope:awaitSnapshot(packageUri))
    local first = root.uri / 'ref-first.lua'
    local second = root.uri / 'ref-second.lua'
    root.uriSet[first] = true
    root.uriSet[second] = true
    root.uriSet[uri] = true
    local text, definition = test.catch([[
local lib = {}
function lib.<!pick!>(value) return value end
return lib
]], '!')
    local firstFile <close> = ls.file.setServerText(first, text)
    local secondFile <close> = ls.file.setServerText(second, text)
    assert(scope:awaitSnapshot(first))
    assert(scope:awaitSnapshot(second))
    local declaration = definition['!'][1]
    local targets = ls.feature.definition(uri, marks['?'][1][1])
    lt.assertEquals(#targets, 1)
    lt.assertEquals(targets[1].uri, first)
    lt.assertEquals(targets[1].range, declaration)
    ---@async
    local function check(origin, offset, includeDeclaration)
        local hits = ls.feature.references(origin, offset, includeDeclaration)
        lt.assertEquals(#hits, includeDeclaration and 3 or 2)
        for _, hit in ipairs(hits) do
            if hit.uri == uri then
                assert(hit.range[1] == marks['?'][1][1] or hit.range[1] == marks['?'][2][1])
            else
                assert(includeDeclaration and hit.uri == first)
                lt.assertEquals(hit.range, declaration)
            end
        end
    end
    check(first, declaration[1], true)
    check(uri, marks['?'][1][1], true)
    check(uri, marks['?'][2][1], false)
    local renamed = assert(ls.feature.helper.renameReferences(scope, uri, marks['?'][1][1]))
    lt.assertEquals(#renamed, 3)
    secondFile:setServerText([[
local addon = require 'ref-first'
addon.pick = function () end
]])
    assert(scope:awaitSnapshot(second))
    lt.assertEquals(#ls.feature.helper.renameReferences(scope, first, declaration[1]), 0)
    secondFile:setServerText([[
local lib = {}
function lib.pick() end
local choice = flag and require 'ref-first' or lib
choice.pick()
return lib
]])
    assert(scope:awaitSnapshot(second))
    lt.assertEquals(#ls.feature.helper.renameReferences(scope, first, declaration[1]), 0)
    secondFile:setServerText(text)
    assert(scope:awaitSnapshot(second))
    lt.assertEquals(#ls.feature.helper.renameReferences(scope, first, declaration[1]), 3)
    local conditional = text:gsub('return lib', 'if flag then return lib end\nreturn {}')
    firstFile:setServerText(conditional)
    assert(scope:awaitSnapshot(first))
    local hits = ls.feature.references(first, declaration[1], true)
    lt.assertEquals(#hits, 1)
    lt.assertEquals(hits[1].uri, first)
    firstFile:setServerText('return {}')
    assert(scope:awaitSnapshot(first))
    for _, hit in ipairs(ls.feature.references(uri, marks['?'][1][1], true)) do
        lt.assertEquals(hit.uri, uri)
    end
    root.uriSet[first] = nil
    root.uriSet[second] = nil
    root.uriSet[uri] = nil
    scope.vm:publish(first, nil)
    scope.vm:publish(second, nil)
    scope.vm:publish(packageUri, nil)
end)
