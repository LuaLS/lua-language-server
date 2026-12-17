local parse = require 'parser'.parse
local vm = ls.vm.create()
local uri = 'context.lua'

local function publish(code)
    local ast = parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    return ast
end

local function expect(code, expected)
    publish(code)
    local value, complete = vm:getMainReturn(uri)
    lt.assertEquals(complete, true, code)
    lt.assertEquals(ls.vm.viewValue(value), expected, code)
end

expect([[
local function identity(x) return x end
local a = identity(42)
local b = identity('s')
return a
]], '42')

expect([[
local function identity(x) return x end
local a = identity(42)
return identity('s')
]], '"s"')

expect([[
local function pair(x, y) return y, x end
local a, b = pair('text', 42)
return b
]], '"text"')

expect([[
local function overwrite(x) x = 2 return x end
return overwrite('s')
]], '2')

local source = [[
local function identity(x)
    print(x.id)
    return x
end
identity { id = 1 }
]]
for _, second in ipairs { false, true, false } do
    local ast = publish(source .. (second and 'identity(2)' or ''))
    for node, kind in ipairs(ast.kind) do
        if kind == 'param' then
            local value = vm:evaluateDeclaration(uri, node)
            if second then
                lt.assertEquals(ls.vm.viewValue(value), 'any')
            else
                lt.assertEquals(value.id, 1)
            end
        elseif kind == 'function' then
            local fn = vm:evaluate(uri, node)
            lt.assertEquals(fn.parameters[1].generic, true)
            local view = ls.vm.signatureForDisplay(vm, fn)
            lt.assertEquals(view.parameters[1].generic == true, second)
            lt.assertEquals(fn.parameters[1].generic, true)
        end
    end
end
local ast = publish [[
---@param callback fun(data: { id: integer })
local function observe(callback) end
local function handle(data)
    return data.id
end
observe(handle)
]]
for node, kind in ipairs(ast.kind) do
    if kind == 'field' then
        lt.assertEquals(ls.vm.viewValue(vm:evaluate(uri, node)), 'integer')
    end
end

local captured = publish [[
local registry = {}
function add(name, item)
    registry[name] = item
end
local function visit(entries)
    return entries
end
function run()
    visit(registry)
end
]]
for id, kind in ipairs(captured.kind) do
    if kind == 'read' and captured.data[id] == 'entries' then
        local value = vm:evaluate(uri, id)
        lt.assertEquals(ls.vm.asType(value)?.type, 'table')
    end
end

expect([[
local function copy(x)
    local y = (x)
    local z = y
    if flag then return x, z end
    return y, x
end
local a, b = copy(42)
local c, d = copy('s')
return d
]], '"s"')

publish [[
local function twice(x) return x, x end
local a, b = twice(1)
local c, d = twice(false)
return twice
]]
local twice = vm:getMainReturn(uri)
lt.assertEquals(twice.returns[1].type, twice.parameters[1].type)
lt.assertEquals(twice.returns[2].type, twice.parameters[1].type)
lt.assertEquals(ls.util.countTable(twice.generics), 1)

for _, body in ipairs {
    'local y = x if flag then y = 1 end return y',
    'if flag then return x end',
    'if flag then return x end return y',
    'local z = x\n---@cast z string\nreturn z',
    '---@type any\nlocal z = x\nreturn z',
} do
    publish('local function guarded(x, y)\n' .. body .. '\nend\nreturn guarded')
    local guarded = vm:getMainReturn(uri)
    lt.assertEquals(guarded.passthrough, nil, body)
end
