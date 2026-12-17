local compatibility = require 'config.compatibility'

do
    ---@type table<string, string?>
    local codes = compatibility.codes
    codes['fixture-first'] = 'fixture-second'
    codes['fixture-second'] = 'break-outside'
    local cleanup <close> = function ()
        codes['fixture-first'] = nil
        codes['fixture-second'] = nil
    end

    TEST_FRAME([[
---@diagnostic disable-next-line: fixture-first
break
---@diagnostic disable-next-line: break-outside-loop
<?break?>
]], function (marks, uri)
        local reported, unknown = 0, 0
        for _, diag in ipairs(ls.feature.diagnostic(uri) or {}) do
            assert(diag.code ~= 'fixture-first' and diag.code ~= 'fixture-second')
            if diag.code == 'break-outside' then
                reported = reported + 1
                lt.assertEquals(diag.start, marks['?'][1][1])
            elseif diag.code == 'unknown-diag-code' then
                unknown = unknown + 1
                assert(diag.message:find('break-outside-loop', 1, true))
            end
        end
        lt.assertEquals(reported, 1)
        lt.assertEquals(unknown, 1)
    end)

    TEST_FRAME('break', function (_, uri)
        for _, diag in ipairs(ls.feature.diagnostic(uri) or {}) do
            assert(diag.code ~= 'break-outside')
        end
    end, { ['Lua.diagnostics.disable'] = { 'fixture-first' } })
end

local option = 'Lua.type.inferParamType'
for _, config in ipairs { {}, { [option] = false }, { [option] = true } } do
    TEST_FRAME([[
local function <?identity?>(<?x?>)
    print(x.<??>id)
    return x
end
local result = identity { id = 1 }
return result.<?id?>
]], function (marks, uri)
        local positions = marks['?']
        local signature = assert(ls.feature.hover(uri, positions[1][1]))
        lt.assertEquals(signature.items[2].label, 'function identity(x: { id: 1 })\n  -> { id: 1 }')
        local parameter = assert(ls.feature.hover(uri, positions[2][1]))
        assert(parameter.value:find('id: 1', 1, true), parameter.value)
        local found = false
        for _, item in ipairs(ls.feature.completion(uri, positions[3][1])) do
            if item.label == 'id' then
                found = true
            end
        end
        assert(found)
        local result = assert(ls.feature.hover(uri, positions[4][1]))
        lt.assertEquals(result.items[1].label, '(field) result.id: 1')
    end, config)

    TEST_FRAME([[
---@param callback fun(value: { id: integer })
local function use(callback) end
local function consume(<?value?>)
    return value.<??>id
end
use(consume)
]], function (marks, uri)
        local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
        assert(hover.value:find('id: integer', 1, true), hover.value)
        local found = false
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][2][1])) do
            if item.label == 'id' then
                found = true
            end
        end
        assert(found)
    end, config)

    TEST_FRAME([[
---@param x any
local function consume(<?x?>) end
consume { id = 1 }
]], function (marks, uri)
        local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
        lt.assertEquals(hover.items[1].label, '(parameter) x: any')
    end, config)
end
