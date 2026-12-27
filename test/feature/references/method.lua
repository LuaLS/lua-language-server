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
