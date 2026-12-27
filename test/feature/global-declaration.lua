---@async
---@param code string
---@param expected string[]
---@param diagnostics? string[]
local function check(code, expected, diagnostics)
    TEST_FRAME(code, function (marks, uri)
        local labels = {}
        for _, mark in ipairs(marks['?'] or {}) do
            local hover = assert(ls.feature.hover(uri, mark[1] + 1), code)
            labels[#labels+1] = hover.items[1].label
        end
        lt.assertEquals(labels, expected, code)
        local found = {}
        for _, item in ipairs(ls.feature.diagnostic(uri)) do
            if item.code == 'type-assign-mismatch' or item.code == 'type-param-mismatch'
            or item.code == 'redundant-value' or item.code == 'type-undefined-field'
            or item.code == 'undefined-global' then
                found[#found+1] = item.code
            end
        end
        table.sort(found)
        lt.assertEquals(found, diagnostics or {}, code)
    end)
end

check([[
global *
---@type integer, string
global<const> <?Count?>, <?Text?> = false, true
local a, b = <?Count?>, <?Text?>
---@type number
global <?Pending?>
local c = <?Pending?>
]], {
    'global Count: integer', 'global Text: string',
    'global Count: integer', 'global Text: string',
    'global Pending: number', 'global Pending: number',
}, { 'type-assign-mismatch', 'type-assign-mismatch' })

check('global<const> *', {})
check('global One = 1, 2', {}, { 'redundant-value' })

check([[
---@alias Options { on: fun(id: integer) }
---@type Options
global <?Config?> = { on = function(<?input?>) return <?input?> end }
local config = <?Config?>
Config = { on = function(<?other?>) end }
]], {
    'global Config: Options', '(parameter) input: integer',
    '(parameter) input: integer', 'global Config: Options', '(parameter) other: any',
})

check([[
---@param arg integer
---@return string
global Apply = function(<?arg?>) return 'ok' end
---@type fun(active: boolean): integer
global Run = function(<?active?>) return 1 end
local <?first?> = Apply(false)
local <?second?> = Run(1)
]], {
    '(parameter) arg: integer', '(parameter) active: boolean',
    'local first: string', 'local second: integer',
}, { 'type-param-mismatch', 'type-param-mismatch' })

check([[
---@class Service
---@field name string
global <?API?> = {}
local <?text?> = API.name
]], { 'global API: Service', 'local text: string' })

for _, environment in ipairs { 'local _ENV = {}', '_ENV = {}' } do
    check(environment .. '\n' .. [[
---@type integer
global <?Key?> = 1
local <?typed?> = Key
local function values() return 8, true end
global First, <?Second?> = values()
local <?first?>, <?second?> = First, _ENV.Second
Second = false
local <?updated?> = Second
]], {
        'global Key: integer', 'local typed: integer',
        'global Second: true', 'local first: 8', 'local second: true', 'local updated: false',
    })
end

check([[
global *
do
    local _ENV = {}
    ---@type string
    global Private = 'inside'
    local <?inside?> = Private
end
local <?outside?> = Private
]], { 'local inside: string', 'local outside: any' }, { 'undefined-global' })

TEST_FRAME([[
local value = <?SharedValue?>
local hidden = <?HiddenValue?>
]], function (marks, uri, scope)
    local library = scope.uri / 'explicit-global.lua'
    local file <close> = ls.file.setServerText(library, '')
    local function verify(kind) ---@async
        local text = kind and '---@type {}\n' % { kind } .. [[
global SharedValue
do
    local _ENV = {}
    ---@type integer
    global HiddenValue = 1
end
]] or ''
        file:setServerText(text)
        assert(scope:awaitSnapshot(library))
        local position = marks['?'][1][1] + 1
        local hidden = marks['?'][2][1] + 1
        local hover = assert(ls.feature.hover(uri, position))
        lt.assertEquals(hover.items[1].label, 'global SharedValue: ' .. (kind or 'any'))
        lt.assertEquals(ls.feature.definition(uri, position)[1]?.uri, kind and library or nil)
        lt.assertEquals(#ls.feature.definition(uri, hidden), 0)
        local missing = 0
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'undefined-global' then missing = missing + 1 end
        end
        lt.assertEquals(missing, kind and 1 or 2)
    end
    verify('integer')
    verify('string')
    verify(nil)
    verify('number')
    scope.vm:publish(library, nil)
end)
