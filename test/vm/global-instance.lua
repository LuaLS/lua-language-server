local returnRead = require 'test.vm.return-read'
local parse = require 'parser'.parse
local vm = ls.vm.create()
local source = [[
---@class Panel
local Panel = {}
---@return integer
function Panel:id() end
---@alias Result Panel
---@return Result
local function create() end
]]

local function publish(uri, code)
    local ast = parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    return ast
end

publish('environment.lua', '_G = _ENV')

---@async
local function checkInstance(base, extra)
    local body = source .. base .. '\n' .. extra .. '\n'
    local query = 'local current = panel\nreturn current:id()'
    for _, uri in ipairs { 'main.lua', 'use.lua' } do
        publish('main.lua', body .. (uri == 'main.lua' and query or ''))
        if uri == 'use.lua' then publish(uri, query) end
        local result, ready = vm:getMainReturn(uri)
        lt.assertEquals(ready, true, uri .. body)
        lt.assertEquals(ls.vm.viewValue(result), 'integer', uri .. body)
    end
end

for _, name in ipairs { 'panel', '_G.panel', '_ENV.panel', '_G["panel"]', 'env.panel' } do
    local prefix = name == 'env.panel' and 'local env = _ENV\n' or ''
    for _, extra in ipairs { '', 'panel.ready = true', 'local function set() panel.ready = unknown() end' } do
        checkInstance(prefix .. name .. ' = create()', extra)
        checkInstance(prefix .. name .. ' = ' .. name .. ' or create()', extra)
    end
end

local function change(base, expected) ---@async
    publish('main.lua', source .. base .. '\npanel.ready = true')
    publish('use.lua', 'return panel:id()')
    local result, ready = vm:getMainReturn('use.lua')
    lt.assertEquals(ready and ls.vm.viewValue(result) == 'integer' or false, expected, base)
end
local init = '_G.panel = _G.panel or create()'
change(init, true)
change('---@return Panel?\nlocal function maybe() end\n_G.panel = maybe()', false)
change('---@type { [string]: Panel }\nlocal items\n_G.panel = items[key]', false)
change('local other = false\n_G.panel = other or create()', false)
change('local _G = {}\n' .. init, false)
change('local _ENV = {}\npanel = create()', false)
change('if maybe then _G.panel = create() end', false)
change('local function start() _G.panel = create() end', false)
change('_G.panel = create()\n_G.panel = {}', false)
change('_G.panel = create()\npanel = {}', false)
change('panel = create()\n_G.panel = {}', false)
change('_G.panel = choose() or create()', false)
change('_G.panel = create()\n_G.panel = create()', false)
change('panel = {}\n_G.panel = create()', false)
change('_G.panel = {}\npanel = create()', false)
change('panel = {}\npanel = panel or create()', false)
change(init, true)
publish('other.lua', '_G.panel = {}')
change(init, false)
vm:publish('other.lua', nil)
change(init, true)

local call = publish('use.lua', 'return panel:id()')
local node = returnRead(call)
local method = assert(call.first[node])
local receiver = assert(call.first[method])
local definitions = assert(vm:getFieldDefinitions('use.lua', method))
lt.assertEquals(#definitions['main.lua'], 1)
local names = vm:getFieldCompletionNames('use.lua', receiver)
assert(names.id and names.ready)
local other = publish('use.lua', '---@type Panel\nlocal other\nreturn other')
local separate = vm:getFieldCompletionNames('use.lua', returnRead(other))
assert(separate.id and not separate.ready)

publish('main.lua', 'panel = { old = 1 }\n_G.panel = { current = 2 }\npanel.extra = true')
publish('use.lua', 'return panel.current')
lt.assertEquals(vm:getMainReturn('use.lua'), 2)
