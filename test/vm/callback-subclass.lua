local parse = require 'parser'.parse
local returnRead = require 'test.vm.return-read'
local vm = ls.vm.create()

local function publish(uri, text)
    local ast = parse(text)
    lt.assertEquals(#ast.errors, 0, text)
    vm:publish(uri, ast)
    return ast
end

local prefix = [[
---@class Parent
---@class Child: Parent
---@class Sibling: Parent
---@class GrandChild: Child
---@class Unrelated
---@param obj Child
local function start(obj) end
---@param obj Sibling
local function other(obj) end
---@param obj Parent
local function wide(obj) end
---@param obj Unrelated
local function wrong(obj) end
---@param obj string
local function text(obj) end
---@type Parent
local parent
---@type Child
local child
---@type Sibling
local sibling
]]

---@async
local function check(code, expected)
    local ast = publish('main.lua', prefix .. code)
    local node = returnRead(ast)
    for index, view in ipairs(expected) do
        local value, ready = vm:evaluate('main.lua', node)
        lt.assertEquals(ready, true, index)
        lt.assertEquals(ls.vm.viewValue(value, true), view, index)
        node = ast.next[node]
    end
end

check([[
---@generic T: Parent
---@param init fun(obj:T)
---@return T
local function build(init) end
---@generic T: Parent
---@param options {init:fun(obj:T)}
---@return T
local function make(options) end
local cfg = {}
cfg.init = start
local a = make(cfg)
cfg.init = other
return build(start), build(other), build(wrong), a, make(cfg), build(start)
]], { 'Child', 'Sibling', 'Parent', 'Child', 'Sibling', 'Child' })

check([[
---@generic T: Parent
---@param init (fun(obj:T))|T
---@return T
local function before(init) end
---@generic T: Parent
---@param init T|(fun(obj:T))
---@return T
local function after(init) end
---@generic T: Parent
---@param options {init:fun(obj:T)}|T
---@return T
local function options(options) end
return before(start), after(other), before(child), after(parent), before(text), options({init=start})
]], { 'Child', 'Sibling', 'Child', 'Parent', 'Parent', 'Child' })

check([[
---@generic T: Parent
---@param init fun(obj:T)
---@param obj T
---@return T
local function build(init, obj) end
---@generic T: Parent
---@param obj T
---@param options {init:fun(obj:T)}
---@return T
local function make(obj, options) end
return build(start, parent), build(wide, child), make(sibling, {init=start}), make(child, {init=wide})
]], { 'Parent', 'Child', 'Sibling', 'Child' })

local declarations = [[
---@class Bound
---@class Item: Bound
---@generic T: Bound
---@param init fun(obj:T)
---@return T
function fromCallback(init) end
]]
local caller = [[
---@param obj Item
local function init(obj) end
return fromCallback(init)
]]
publish('declarations.lua', declarations)
check(caller, { 'Item' })
publish('declarations.lua', declarations:gsub('Item: Bound', 'Item'))
check(caller, { 'Bound' })
publish('declarations.lua', declarations)
check(caller, { 'Item' })

check([[
---@generic T: Parent
---@param options T|{init:fun(obj:T)}
---@return T
local function create(options) end
local options = {}
options.init = start
local first = create(options)
options.init = other
return first, create(options)
]], { 'Child', 'Sibling' })

check([[
---@generic T
---@param arg {left:T}|{right:T}
---@return T
local function get(arg) end
---@generic T
---@param arg {right:string}|{left:T}
---@return T
local function fixed(arg) end
local t = {right='old'}
local initial = get(t)
t.right = nil
t.left = false
local left = get(t)
local updated = fixed(t)
t.left = nil
t.right = 4
return initial, left, updated, get(t)
]], { "'old'", 'false', 'false', '4' })
