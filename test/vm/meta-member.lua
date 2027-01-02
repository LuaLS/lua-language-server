local snapshot = require 'parser'
local returnRead = require 'test.vm.return-read'

local function publish(vm, uri, code)
    local ast = snapshot.parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    return ast
end

local builtin = [[
---@meta
---@class ExampleLib
Example = {}
---@param value integer
---@return integer
function Example.convert(value) end
---@return boolean
function Example.original() end
Example.nested = {}
---@return integer
function Example.nested.run() end
]]

local addon = [[
---@meta
Example = {}
---@param value string
---@return string
function Example.convert(value) end
---@return string
function Example.nested.run() end
---@return string
function Example.extra() end
]]

local function roots(uri)
    if uri == 'builtin' or uri == 'internal' then return { priority = -100, kind = 'builtin' } end
    return { priority = 0, kind = uri == 'caller' and 'workspace' or 'library' }
end

local function create()
    local vm = ls.vm.create()
    vm:setTypeRootResolver(roots)
    publish(vm, 'builtin', builtin)
    return vm
end

---@async
local function check(vm, uri, ast, expected, source)
    local call = returnRead(ast)
    for i, want in ipairs(expected) do
        local field = assert(ast.first[call])
        local value, complete = vm:evaluate(uri, call)
        lt.assertEquals(complete and ls.vm.viewValue(value) or 'unknown', want, i)
        if source and source[i] then
            local function only(locations)
                assert(locations and locations[source[i]], i)
                lt.assertEquals(#locations[source[i]], 1, i)
                lt.assertEquals(next(locations), source[i], i)
                assert(not next(locations, source[i]), i)
            end
            only(vm:getDefinitions(uri, field))
            only(vm:getFieldDefinitions(uri, field, true))
            local _, implementations = vm:getClassFieldNavigation(uri, field)
            only(implementations)
            local receiver = assert(ast.first[field])
            local key = ast.data[ast.next[receiver]]
            local names, records = vm:getFieldCompletionList(uri, receiver, nil, key)
            assert(names[key], i)
            local entries = assert(records[key], i)
            lt.assertEquals(#entries, 1, i)
            only(ls.vm.fieldSources(entries[1]))
        end
        call = ast.next[call]
    end
end

do
    local vm = create()
    local ast = publish(vm, 'caller', [[
local a = Example
local b = a
---@type ExampleLib
local typed
return Example.convert('1'), a.convert('1'), b['convert']('1'), typed.convert(1), a.original(), Example.extra(), a.extra()
]])
    local internal = publish(vm, 'internal', 'return Example.convert(1)')
    for _, start in ipairs { 'Example = {}', 'Example = Example or {}', '---@type table\nExample = Example or {}', '' } do
        publish(vm, 'addon', (addon:gsub('Example = {}', start)))
        check(vm, 'caller', ast, { 'string', 'string', 'string', 'integer', 'boolean', 'string', 'string' },
            { 'addon', 'addon', 'addon', 'builtin', 'builtin', 'addon', 'addon' })
        check(vm, 'internal', internal, { 'integer' }, { 'builtin' })
        vm:publish('addon', nil)
        check(vm, 'caller', ast, { 'integer', 'integer', 'integer', 'integer', 'boolean' })
    end
end

do
    local vm = create()
    local ast = publish(vm, 'caller', [[
local alias = Example
local saved = Example.convert
return Example.convert(1), alias.convert(1), saved(1)
]])
    local wrapper = [[
local original = Example.convert
local function replace()
    if enabled then
        Example.convert = function(value)
            return original(value)
        end
    end
end
]]
    publish(vm, 'project', wrapper)
    check(vm, 'caller', ast, { 'integer', 'integer', 'integer' })
    local call = returnRead(ast)
    for _ = 1, 2 do
        local field = assert(ast.first[call])
        local value, ready = vm:evaluate('caller', field)
        assert(ready and ls.vm.isSignature(value), ast.kind[call] .. ' at ' .. call)
        lt.assertEquals(value.uri, 'builtin')
        lt.assertEquals(value.parameters[1].type, 'integer')
        local locations = vm:getDefinitions('caller', field)
        assert(locations?.builtin and locations?.project)
        call = ast.next[call]
    end
    for _, body in ipairs { 'return external(value)', 'return 42', 'return value' } do
        publish(vm, 'project', (wrapper:gsub('return original%(value%)', body)))
        check(vm, 'caller', ast, { 'integer', 'integer', 'integer' })
        local value, ready = vm:evaluate('caller', ast.first[returnRead(ast)])
        assert(ready and ls.vm.isSignature(value) and value.uri == 'builtin', body)
    end
    for _, patch in ipairs {
        'function Example.convert() return 1 end',
        'function Example.convert(a, b) return 1 end',
        'function Example.convert(value) end',
        'function Example.convert(value) return 1, true end',
        'function Example.convert(value) return nil end',
        'function Example.convert(value) return false end',
        '---@param value string\nfunction Example.convert(value) return 1 end',
        '---@return integer\nfunction Example.convert(value) return 1 end',
    } do
        publish(vm, 'project', patch)
        local value, ready = vm:evaluate('caller', ast.first[returnRead(ast)])
        local group = ready and ls.vm.asUnion(value)
        assert(group and group.n == 2, patch)
    end
    publish(vm, 'project', (wrapper:gsub('return original%(value%)', 'return true')))
    check(vm, 'caller', ast, { 'integer | true', 'integer | true', 'integer | true' })
    publish(vm, 'project', 'function Example.convert(value) return 1 end')
    publish(vm, 'third', 'function Example.convert(value) return 2 end')
    check(vm, 'caller', ast, { 'integer', 'integer', 'integer' })
    publish(vm, 'third', 'function Example.convert(value) return true end')
    local mixed = ls.vm.asUnion(vm:evaluate('caller', ast.first[returnRead(ast)]))
    assert(mixed and mixed.n == 3)
    vm:publish('third', nil)
    publish(vm, 'project', 'Example.convert = false')
    check(vm, 'caller', ast, { 'unknown' })
    vm:publish('project', nil)
    check(vm, 'caller', ast, { 'integer', 'integer', 'integer' }, { 'builtin' })
end

do
    local vm = create()
    publish(vm, 'addon', addon)
    local ast = publish(vm, 'caller', [[
local lib = Example
local nested = lib.nested
return Example.nested.run(), lib.nested.run(), nested.run()
]])
    check(vm, 'caller', ast, { 'string', 'string', 'string' }, { 'addon', 'addon', 'addon' })
end

do
    local vm = create()
    publish(vm, 'addon', addon)
    local ast = publish(vm, 'caller', [[
local alias = Example
local other = { convert = function() return true end }
alias = other
local Example = other
return alias.convert(), Example.convert()
]])
    check(vm, 'caller', ast, { 'true', 'true' })
end

do
    local vm = create()
    publish(vm, 'addon', addon)
    local ast = publish(vm, 'caller', [[
local alias = Example
---@type ExampleLib
local typed
return Example.convert('1'), alias.convert('1'), typed.convert(1)
]])
    publish(vm, 'other', (addon:gsub('return string', 'return boolean')))
    check(vm, 'caller', ast, { 'unknown', 'unknown', 'integer' })
    vm:publish('other', nil)
    check(vm, 'caller', ast, { 'string', 'string', 'integer' })
    vm:setTypeRootResolver(function () return { priority = 0, kind = 'library' } end)
    check(vm, 'caller', ast, { 'unknown' })
    vm:setTypeRootResolver(roots)
    check(vm, 'caller', ast, { 'string', 'string', 'integer' })
end

do
    local vm = create()
    publish(vm, 'addon', addon)
    local ast = publish(vm, 'caller', [[
local a = Example
local before = a.convert('x')
a.convert = function () return false end
return before, _ENV.Example.extra()
]])
    local field
    for node, kind in ipairs(ast.kind) do
        if kind == 'call' and ast.data[ast.next[ast.first[ast.first[node]]]] == 'convert' then
            field = ast.first[node]
        end
    end
    assert(field and vm:getDefinitions('caller', field)?.addon)
    local value = returnRead(ast)
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('caller', value)), 'string')
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('caller', ast.next[value])), 'string')
end

do
    local vm = create()
    publish(vm, 'project', [[
---@meta
---@class ExampleLib
---@field flag integer
---@field ["fixed"] boolean
Example = {}
function Example.flag() end
function Example.fixed() end
---@return string
function Example.convert(word) end
]])
    local ast = publish(vm, 'caller', [[
local alias = Example
---@type ExampleLib
local typed
return Example.flag, alias.flag, Example.fixed, alias.fixed, typed.convert('x')
]])
    local field = returnRead(ast)
    for i, expected in ipairs { 'integer', 'integer', 'boolean', 'boolean', 'string' } do
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('caller', field)), expected, i)
        field = ast.next[field]
    end
end

for _, entry in ipairs {
    'convert = function() return true end',
    '["convert"] = function() return true end',
} do
    local vm = create()
    publish(vm, 'addon', '---@meta\nExample = { ' .. entry .. ', nested = { run = function() return true end } }')
    local ast = publish(vm, 'caller', [[
local alias = Example
local nested = alias.nested
---@type ExampleLib
local typed
return Example.convert(), alias.convert(), nested.run(), typed.convert(1)
]])
    check(vm, 'caller', ast, { 'true', 'true', 'true', 'integer' }, { 'addon', 'addon', 'addon', 'builtin' })
    publish(vm, 'addon', '---@meta\nExample = { ' .. entry .. ', ' .. entry .. ' }')
    check(vm, 'caller', ast, { 'unknown', 'unknown' })
end

for _, code in ipairs {
    'Example = {}\nfunction Example.convert() return true end',
    '---@meta\nlocal Example = {}\nfunction Example.convert() return true end',
    '---@meta\nExample = {}\nif cond then function Example.convert() return true end end',
    '---@meta\nExample = {}\nExample[key] = 1\nfunction Example.convert() return true end',
    '---@meta\nExample = {}\nfunction Example.convert() return true end\nExample = {}',
} do
    local vm = create()
    publish(vm, 'addon', code)
    local ast = publish(vm, 'caller', [[
local alias = Example
return Example.convert(1), alias.convert(1)
]])
    local first = returnRead(ast)
    for _, call in ipairs { first, ast.next[first] } do
        local value, ready = vm:evaluate('caller', call)
        assert(not ready or ls.vm.viewValue(value) ~= 'true', code)
    end
end

do
    local vm = create()
    publish(vm, 'addon', addon)
    local ast = publish(vm, 'caller', [[
local m = Example
---@type ExampleLib
local typed = m
local _ENV = { Example = { convert = function() return true end } }
return m.convert('x'), typed.convert(1), Example.convert(), _ENV.Example.convert()
]])
    check(vm, 'caller', ast, { 'string', 'integer', 'true', 'true' })
end

do
    local vm = create()
    publish(vm, 'root', [[
---@meta
---@class Host
Host = {}
]])
    local declarations = [[
---@meta
---@class Vector
Host.Engine.Vector = {}
---@class Box<T>
Host.Engine.Box = {}
function Host.Engine.Box:clear() end
]]
    publish(vm, 'library', declarations)
    local usage = publish(vm, 'caller', 'return Host.Engine.Vector')
    local field = returnRead(usage)
    local parent = assert(usage.first[field])
    local root = assert(usage.first[parent])
    ---@async
    local function check()
        local names = vm:getFieldCompletionNames('caller', root)
        assert(names.Engine)
        local children = vm:getFieldCompletionList('caller', parent, nil, nil, 'V')
        assert(children.Vector)
        lt.assertEquals(vm:getGlobalFieldSource('caller', field), 'library')
    end
    check()
    vm:resetValues()
    check()
    local shadow = publish(vm, 'shadow', 'local Host = {}\nreturn Host.Engine')
    assert(not vm:getFieldCompletionNames('shadow', assert(shadow.first[returnRead(shadow)])).Engine)
    vm:publish('library', nil)
    assert(not vm:getFieldCompletionNames('caller', root).Engine)
    publish(vm, 'library', declarations)
    publish(vm, 'bridge', '---@meta\nHost.Engine = {}')
    check()
    vm:publish('bridge', nil)
    for _, conflict in ipairs {
        'function Host.Events.Action() end\nfunction Host.Events.Action.run() end',
        'function Host.Events.Action.run() end\nfunction Host.Events.Action() end',
    } do
        publish(vm, 'events', '---@meta\n' .. conflict)
        check()
    end
    vm:publish('events', nil)
    publish(vm, 'library', '---@meta\nHost.Engine.Vector = {}\nHost.Engine = {}')
    assert(not vm:getFieldCompletionNames('caller', parent).Vector)
    publish(vm, 'library', '---@meta\nHost.Engine = {}\nHost.Engine.Vector = {}\nHost.Engine = {}')
    assert(not vm:getFieldCompletionNames('caller', parent).Vector)
    publish(vm, 'library', 'Host.Engine.Vector = {}')
    assert(not vm:getFieldCompletionNames('caller', root).Engine)
    publish(vm, 'library', '---@meta\nHost.Engine.Vector = {}\nHost[key] = {}')
    assert(not vm:getFieldCompletionNames('caller', root).Engine)
end
