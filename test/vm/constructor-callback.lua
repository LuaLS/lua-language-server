local parse = require 'parser'.parse
local vm = test.newIndexVM()
local uri = 'constructor-callback.lua'
local types = [[
---@alias Handler<T> fun(id: T, ...: boolean)
---@alias OnChange Handler<integer>
---@alias Params { onChange: OnChange }
---@class Options
---@field onChange? OnChange
---@field list? OnChange[]
---@field nested? Params
---@field optional? Params?
---@type Options
local options
---@type fun(config: Options)
local register
---@type fun<...P, ...R>(fn: fun(...P): (...R), ...P): (...R)
local relay
]]

---@async
---@param code string
---@param expected? string
local function check(code, expected)
    local ast = parse(types .. code)
    lt.assertEquals(ast.errors, {}, code)
    vm:publish(uri, ast)
    local found = 0
    for id, kind in ipairs(ast.kind) do
        if ast.data[id] == 'input' and (kind == 'param' or kind == 'read') then
            local value, ready
            if kind == 'param' then
                value, ready = vm:evaluateDeclaration(uri, id)
            else
                value, ready = vm:evaluate(uri, id)
            end
            lt.assertEquals(ready, true, code)
            lt.assertEquals(ls.vm.viewValue(value), expected or 'integer', code)
            found = found + 1
        end
    end
    lt.assertEquals(found, 2, code)
end

local fn = 'function(input) return input end'
for _, code in ipairs {
    '---@type OnChange\nlocal change = <fn>',
    '---@type OnChange\nlocal change = (<fn>)\nchange(false)',
    '---@type OnChange\nlocal function change(input) return input end',
    '---@type OnChange\nfunction change(input) return input end',
    '---@type OnChange\nlocal change\nchange = <fn>',
    '---@type string, OnChange\nlocal tag, change = "a", <fn>',
    '---@type OnChange\nchange = <fn>',
    '---@type OnChange\noptions.extra = <fn>',
    '---@type OnChange[]\nlocal list = { <fn> }',
    '---@type (string | fun(input: integer))[]\nlocal list = { <fn> }',
    '---@alias Item string | OnChange\n---@type Item[]\nlocal list = { [1] = <fn> }',
    '---@type { onChange: OnChange | number | false }\nlocal opts = { onChange = <fn> }',
    '---@type fun(opt: { cb: table | OnChange })\nlocal use\nuse { cb = <fn> }',
    '---@return (string | OnChange)[]\nlocal function build() return { <fn> } end',
    'local function listen(input) return input end\n---@type (OnChange | string)[]\nlocal list = { listen }',
    '---@class WithHandler\n---@field change OnChange\nlocal value = { change = <fn> }',
    '---@type table<boolean, OnChange>\nlocal value = { [false] = <fn> }',
    '---@alias Factory fun(): Options\n---@type Factory\nlocal make = function() return {onChange=<fn>} end',
    '---@type fun(make: fun(): Options)\nlocal store\nstore(function() return { onChange = <fn> } end)',
    '---@type fun(make: fun(): Options)\nlocal store\nlocal function make() return { onChange = <fn> } end\nrelay(store, make)',
    '---@type { make: fun(): Options }\nlocal store\nstore.make = function() return { onChange = <fn> } end',
    '---@class Provider\n---@field make fun(self: Provider): Options\n---@type Provider\nlocal provider\nfunction provider:make() return { onChange = <fn> } end',
    '---@type Options | Params\nlocal value = { onChange = <fn> }',
    '---@overload fun(x: 1): Options\n---@overload fun(x: 2): Params\nlocal function factory(x) return { onChange = <fn> } end',
    '---@generic T: integer\n---@param seed T\n---@return { onChange: Handler<T> }\nlocal function factory(seed) return { onChange = <fn> } end',
    '---@return fun(): Options\nlocal function make() return function() return {onChange=<fn>} end end',
    '---@type OnChange[]\nlocal list = { [2] = (<fn>) }',
    '---@type Params\nlocal value = { onChange = <fn> }',
    '---@type Options\nlocal value = { onChange = <fn> }',
    '---@type { onChange: OnChange }\nlocal value = { ["onChange"] = <fn> }',
    '---@type table<string, OnChange>\nlocal value = { key = <fn> }',
    '---@type table<integer, Params>\nlocal value = { { onChange = <fn> } }',
    '---@type string, Options\nlocal tag, value = "", { onChange = <fn> }',
    'options = { nested = { onChange = <fn> } }',
    'options.optional = { onChange = <fn> }',
    'options.list = { <fn> }',
    'register { optional = { onChange = <fn> } }',
    'register(({ list = { function() end, <fn> } }))',
    'relay(relay, register, { list = { <fn> } })',
    '---@return Options\nlocal function make() return { list = { <fn> } } end',
    '---@return string, Options\nlocal function make() return "", { nested = { onChange = <fn> } } end',
    '---@return OnChange\nlocal function make() return <fn> end',
    'local function listen(input) return input end\nregister { onChange = listen }',
    '---@type fun<T>(x: T, opt: { cb: Handler<T> })\nlocal submit\n---@type integer\nlocal n\nsubmit(n, { cb = <fn> })',
    '---@type fun(...: Options)\nlocal attach\nattach({}, { onChange = <fn> })',
    '---@class Receiver\n---@field register fun(self: Receiver, opt: Options)\n---@type Receiver\nlocal r\nr:register { onChange = <fn> }',
    '---@overload fun(which: "n", opt: Options)\n---@overload fun(which: "s", opt: { onChange: Handler<string> })\nlocal function attach(...) end\nattach("n", { onChange = <fn> })',
} do
    check((code:gsub('<fn>', fn)))
end

check('register { onChange = function(id, input) return input end }', 'boolean')
check('register {\n---@param input string\nonChange = ' .. fn .. '\n}', 'string')
check('register {\n---@type Handler<string>\nonChange = ' .. fn .. '\n}', 'string')
check('register {\n---@type { onChange: Handler<string> }\nnested = { onChange = ' .. fn .. ' } }', 'string')
check('register {\n---@param input any\nonChange = ' .. fn .. '\n}', 'any')

for _, code in ipairs {
    'local value = { onChange = <fn> }',
    '---@type Options\nlocal value = { unknown = <fn> }',
    '---@type table<string, Options>\nlocal values\nvalues[key] = { onChange = <fn> }',
    '---@type OnChange[]\nlocal value = { [0] = <fn> }',
    '---@type table<string, OnChange>\nlocal value = { [name] = <fn> }',
    '---@type Options | { onChange: Handler<string> }\nlocal value = { onChange = <fn> }',
    '---@type Options | table\nlocal value = { onChange = <fn> }',
    '---@overload fun(x: 1): Options\n---@overload fun(x: 2): { onChange: Handler<string> }\nlocal function factory(x) return { onChange = <fn> } end',
    '---@type fun(make: fun(): Options | { onChange: Handler<string> })\nlocal store\nstore(function() return { onChange = <fn> } end)',
    '---@type { onChange: fun(id: integer): string } | { onChange: fun(id: integer): boolean }\nlocal value = { onChange = <fn> }',
    '---@type { onChange: OnChange | Handler<string> }\nlocal value = { onChange = <fn> }',
    '---@type { onChange: OnChange | function }\nlocal value = { onChange = <fn> }',
    '---@type { onChange: OnChange | any }\nlocal value = { onChange = <fn> }',
    '---@type (string | OnChange | Handler<string>)[]\nlocal list = { <fn> }',
    '---@type (string | OnChange | function)[]\nlocal list = { <fn> }',
    '---@type (string | OnChange | any)[]\nlocal list = { <fn> }',
    '---@type (string | OnChange | unknown)[]\nlocal list = { <fn> }',
    '---@type (string | OnChange | Missing)[]\nlocal list = { <fn> }',
    '---@alias Forward Missing\n---@type (Forward | OnChange)[]\nlocal list = { <fn> }',
    'local function listen(input) return input end\nregister { onChange = listen }\nregister { onChange = listen }',
    'local function listen(input) return input end\nlisten = function() end\nregister { onChange = listen }',
    'local function make() return { onChange = <fn> } end',
    '---@return string, Options\nlocal function make() return { onChange = <fn> }, {} end',
    '---@overload fun(opt: Options)\n---@overload fun(opt: { onChange: Handler<string> })\nlocal function attach(...) end\nattach { onChange = <fn> }',
} do
    check((code:gsub('<fn>', fn)), 'any')
end
