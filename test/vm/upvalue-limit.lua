local parse = require 'parser'.parse

local function names(prefix, count)
    local t = {}
    for i = 1, count do t[i] = prefix .. i end
    return table.concat(t, ', ')
end

local function expect(source, version, expected)
    if version == 'Lua 5.5' then
        local compiled, reason = load(source, 'upvalue-limit', 't', {})
        if #expected == 0 then
            assert(compiled, reason)
        else
            assert(not compiled and reason and reason:find('upvalues', 1, true), reason or source:sub(-90))
        end
    end
    local ast = parse(source, { version = version == 'LuaJIT' and 'Lua 5.1' or version, jit = version == 'LuaJIT' })
    lt.assertEquals(#ast.errors, 0, source:sub(1, 100))
    local vm = ls.vm.create()
    vm:publish('upvalues.lua', ast)
    local found = {}
    for _, err in ipairs(assert(vm:getGraph('upvalues.lua')).bindingDiagnostics) do
        lt.assertEquals(err.code, 'UPVALUE_LIMIT')
        found[#found+1] = ast.data[err.node]
    end
    lt.assertEquals(found, expected, version)
end

local sixty = names('v', 60)
local prefix = 'local ' .. sixty .. ', extra, last\n'
for _, version in ipairs { 'Lua 5.1', 'LuaJIT' } do
    expect(prefix .. 'return function() print(' .. sixty .. ', v1, v1) v1 = 3 end', version, {})
    expect(prefix .. 'return function() print(' .. sixty .. ') extra = 1 last = 2 end', version, { 'extra' })
    expect(prefix .. 'return function(extra) print(' .. sixty .. ', extra) end', version, {})
    expect(prefix .. 'return function() print(' .. sixty .. ') return function() return extra end end', version, { 'extra' })
    expect(prefix .. 'return function() return function() print(' .. sixty .. ', extra) end end', version, { 'extra', 'extra' })
    expect(prefix .. 'return function() print(' .. sixty .. ') end, function() return extra end', version, {})
    expect(prefix .. 'function obj:foo() print(' .. sixty .. ', self) end', version, {})
    expect(prefix .. 'function obj:foo() return function() print(' .. sixty .. ', self) end end', version, { 'self' })
end

local function nested(last, body)
    local lines = {
        'local ' .. names('a', 130),
        'return function()',
        'local ' .. names('b', 125),
        last,
        'return function()',
        'local t',
    }
    for i = 1, 130 do lines[#lines+1] = 't = a' .. i end
    for i = 1, 125 do lines[#lines+1] = 't = b' .. i end
    lines[#lines+1] = body
    lines[#lines+1] = 'end end'
    return table.concat(lines, '\n')
end

for _, version in ipairs { 'Lua 5.2', 'Lua 5.3', 'Lua 5.4', 'Lua 5.5' } do
    expect(nested('', 't = b125'), version, {})
    expect(nested('local x', 'x = 3'), version, { 'x' })
    expect(nested('', 'print(t)'), version, { 'print' })
    expect(nested('local _ENV = {}', 'local _ENV = {} print(t)'), version, {})
    expect(nested('local _ENV = {}', 'print(t)'), version, { 'print' })
end
for _, version in ipairs { 'Lua 5.4', 'Lua 5.5' } do
    expect(nested('local x <const> = 42', 't = x'), version, {})
    expect(nested('local x <const> = 6 * 7', 't = x'), version, {})
    expect(nested('local x <const> = {}', 't = x'), version, { 'x' })
    expect(nested('local x <close> = nil', 't = x'), version, { 'x' })
    expect(nested('local x <const>, y = 1, 2', 't = x'), version, { 'x' })
end
expect(nested('local <const> x = 42', 't = x'), 'Lua 5.5', {})
expect(nested('', 'global x = 3'), 'Lua 5.5', { 'x' })
expect(nested('', 'global function x() end'), 'Lua 5.5', { 'x' })
expect(nested('', 'global x'), 'Lua 5.5', {})
expect(nested('local x <const> = f() + 1', 't = x'), 'Lua 5.5', { 'x' })
expect(nested('local x <const> = -b1', 't = x'), 'Lua 5.5', { 'x' })
expect(nested('local x <const> = b1', 't = x'), 'Lua 5.5', { 'x' })
expect(nested('local x <const> = 1.5', 't = x'), 'Lua 5.5', {})
expect(nested('local x <const> = true', 't = x'), 'Lua 5.5', {})
expect(nested('local x <const> = nil', 't = x'), 'Lua 5.5', {})
expect(nested('local x <const> = "XX"', 't = x'), 'Lua 5.5', {})
expect(nested('local x <const> = 2 local y <const> = x', 't = y'), 'Lua 5.5', {})
