TEST_FRAME([=[
---@param age integer = 18 # Years
local function create(age)
    age = age or 18
    return age + 1
end
create()
create(nil)
create(false)
]=], function (_, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    lt.assertEquals(#ast.errors, 0)
    local pos = assert(doc.text:find('create()', 1, true))
    local expected = 'create(age: integer = 18)'
    local hover = assert(ls.feature.hover(uri, pos))
    assert(hover.value:find(expected, 1, true), hover.value)
    local help = assert(ls.feature.calls.help(scope, uri, ast, doc.text, pos + 6))
    local first = help.signatures[1]
    assert(first.label:find(expected, 1, true), first.label)
    lt.assertEquals(first.parameters[1].documentation, 'Years')
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, pos + 3)) do
        if item.label:find('create', 1, true) and item.detail?:find(expected, 1, true) then
            found = true
        end
    end
    assert(found)
    local errors = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'missing-parameter' or diag.code:find('^type%-') then
            errors[#errors+1] = diag.code .. '/' .. doc.text:sub(diag.start + 1, diag.finish)
        end
    end
    table.sort(errors)
    lt.assertEquals(errors, { 'type-param-mismatch/false' })
end)

TEST_FRAME([=[
---@type fun(mode: string = "a,b", n?: number = -0.5, flag: boolean = false)
local open
open()

---@overload fun(key: string, limit: number = math.huge): number
---@param key integer
local function lookup(key) end
lookup('a')

---@param config table = {}
---@param clock number = `os.clock()`
---@param label string = [==[a,b]==]
---@param fallback any = nil
local function setup(config, clock, label, fallback) end
setup()
]=], function (_, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    lt.assertEquals(#ast.errors, 0)
    local function check(call, expected) ---@async
        local offset = assert(doc.text:find(call, 1, true))
        local pos = assert(doc.text:find('(', offset, true))
        local help = assert(ls.feature.calls.help(scope, uri, ast, doc.text, pos))
        local labels = {}
        for _, signature in ipairs(help.signatures) do
            labels[#labels+1] = signature.label
        end
        local text = table.concat(labels, '\n')
        assert(text:find(expected, 1, true), text)
    end
    check('open()', 'mode: string = "a,b", n: number = -0.5, flag: boolean = false')
    check("lookup('a')", 'key: string, limit: number = math.huge')
    check('setup()', 'config: table = {}, clock: number = os.clock(), label: string = [==[a,b]==], fallback: any = nil')
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(diag.code ~= 'missing-parameter' and diag.code ~= 'type-param-mismatch', diag.code)
    end
end)

TEST_FRAME([=[
---@generic T
---@param item T
---@param (readonly) fallback? T = nil
---@return T
local function identity(item, fallback) return item end
local got = identity(1)
---@param strict boolean =
local function unfinished(strict) end
unfinished()
---@param value integer = 'text'
local function raw(value) end
raw()
]=], function (_, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    lt.assertEquals(#ast.errors, 0)
    local pos = assert(doc.text:find('identity(1)', 1, true))
    local help = assert(ls.feature.calls.help(scope, uri, ast, doc.text, pos + 8))
    local label = help.signatures[1].label
    assert(label:find(' = nil', 1, true), label)
    local result = assert(ls.feature.hover(uri, assert(doc.text:find('got =', 1, true))))
    assert(result.value:find('local got: 1', 1, true), result.value)
    local missing = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'missing-parameter' then
            missing[#missing+1] = doc.text:sub(diag.start + 1, diag.finish)
        end
        assert(diag.code ~= 'type-param-mismatch', diag.code)
    end
    lt.assertEquals(#missing, 1)
end)

do
    local parse = require 'parser'.parse
    local ast = parse([=[
---@class Options
---@field age integer = 18
---@alias Mode<T = integer> T
---@param value string = "a,b" # description
---@param flag boolean = false
---@param limit number = 1e-3
---@param plain integer
---@param options table = { a = 1 }
---@param name string = obj['key']
---@param limit number = 1 - 2
---@param flag boolean = ok and enabled
---@param value any = ` `
---@param result any = call()
---@param ... number = 0
local function create(value, flag, limit, plain, options, ...) end
]=])
    lt.assertEquals(#ast.errors, 0)
    local defaults = {}
    local genericDefaults = 0
    for node, kind in ipairs(ast.kind) do
        if kind == 'cat-param-default' then
            defaults[#defaults+1] = ast.data[node]
        elseif kind == 'cat-default' then
            genericDefaults = genericDefaults + 1
        elseif kind == 'cat-field-entry' then
            lt.assertEquals(ast.data[node], nil)
        end
    end
    lt.assertEquals(defaults, { '"a,b"', 'false', '1e-3' })
    lt.assertEquals(genericDefaults, 1)
end

TEST_FRAME([[
---@param a? integer
---@param b integer = 18
---@param c integer?
local function compare(a, b, c)
    local x = a + 1
    local y = b + 1
    local z = c + 1
    if a and b and c then
        return a + b + c
    end
end
compare()
compare(nil, nil, nil)
compare('a', 'b', 'c')
]], function (_, uri, scope)
    local text = assert(scope:getDocument(uri)).text
    local operators, mismatches = {}, {}
    for _, name in ipairs { 'a', 'b', 'c' } do
        local position = assert(text:find(name .. ' + 1', 1, true))
        local hover = assert(ls.feature.hover(uri, position))
        assert(hover.value:find('nil', 1, true), hover.value)
    end
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-invalid-operator' then
            operators[#operators+1] = text:sub(diag.start + 1, diag.finish)
        elseif diag.code == 'type-param-mismatch' then
            mismatches[#mismatches+1] = text:sub(diag.start + 1, diag.finish)
        end
        assert(diag.code ~= 'missing-parameter')
    end
    table.sort(mismatches)
    lt.assertEquals(mismatches, { "'a'", "'b'", "'c'" })
    lt.assertEquals(operators, { '+', '+', '+' })
end)

TEST_FRAME([=[
---@type fun(n: integer = 1)
local compute = function(n)
    return n + 1
end
compute()
compute(nil)

---@param handle fun(v?: integer)
local function visit(handle) end
visit(function(v)
    return v + 1
end)
]=], function (_, uri)
    local count = 0
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-invalid-operator' then count = count + 1 end
        assert(diag.code ~= 'missing-parameter' and diag.code ~= 'type-param-mismatch', diag.code)
    end
    lt.assertEquals(count, 2)
end)
