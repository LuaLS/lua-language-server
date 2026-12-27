TEST_FRAME('', function (_, uri, scope)
    scope:buildRoots({})
    local root = scope.roots[1]
    local source = root.uri / 'season.lua'
    root.uriSet[source] = true
    root.uriSet[uri] = true
    local text = [[
---@class SeasonData
---@field declared { enabled: boolean }
SeasonTable = {}
SeasonTable.days = {}
SeasonTable.days[1] = {}
SeasonTable.days[1].high = 34
SeasonTable.days[1].high = 36
SeasonTable.weather = {}
SeasonTable.weather.rain = {}
SeasonTable.weather.rain.temp = -2
---@param id integer
---@return string
function SeasonTable.weather.describe(id) end
SeasonTable.declared = {}
SeasonTable.declared.enabled = 1
]]
    local code = [[
local seasons = SeasonTable
local also = (seasons)
local high = seasons.days[1].high
local rain = also["weather"].rain.temp
local name = also.weather.describe(false)
local enabled = also.declared.enabled
---@type SeasonData
local instance
local unknown = instance.days[1].high
local replaced = SeasonTable
replaced = { days = { { high = 14 } } }
local saved = replaced.days[1].high
]]
    local file <close> = ls.file.setServerText(source, text)
    local user <close> = ls.file.setServerText(uri, code)
    assert(scope:awaitSnapshot(source))
    assert(scope:awaitSnapshot(uri))
    local function hover(name, kind) ---@async
        local pos = assert(code:find('local ' .. name .. ' =', 1, true)) + 6
        local label = assert(ls.feature.hover(uri, pos)).value
        assert(label:find(name .. ': ' .. kind, 1, true), label)
    end
    local function verify(value) ---@async
        hover('high', value)
        hover('rain', '-2')
        hover('name', 'string')
        hover('enabled', 'boolean')
        hover('unknown', 'any')
        hover('saved', '14')
        local function check(use, target) ---@async
            local pos = assert(code:find(use, 1, true))
            local defs = ls.feature.definition(uri, pos)
            lt.assertEquals(#defs, 1, use)
            lt.assertEquals(defs[1].uri, source)
            lt.assertEquals(defs[1].range[1], assert(text:find(target, 1, true)) - 1, use)
        end
        check('high\n', 'high = ' .. value)
        check('rain.temp', 'rain = {}')
        check('describe(false)', 'describe(id)')
        local position = assert(code:find('describe(false)', 1, true))
        local found = false
        for _, item in ipairs(ls.feature.completion(uri, position)) do
            if item.label:match('^[%w_]+') == 'describe' then found = true end
        end
        lt.assertEquals(found, true)
        local errors = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code:find('^type%-') then errors[diag.start+1] = diag.code end
        end
        lt.assertEquals(errors, {
            [code:find('false', 1, true)] = 'type-param-mismatch',
        })
    end
    verify('36')
    text = '\n' .. text:gsub('high = 36', 'high = 38')
    file:setServerText(text)
    assert(scope:awaitSnapshot(source))
    verify('38')
end)

TEST_FRAME('', function (_, uri, scope)
    scope:buildRoots({})
    local root = scope.roots[1]
    local source = root.uri / 'environment.lua'
    root.uriSet[source] = true
    root.uriSet[uri] = true
    local text = [[
---@class Library: table
Library = {}
---@type table
Library.var = { default = 17 }
---@type string
Library.var.addr = nil
---@type number
Library.var.bytes = nil
Library.status = {}
Library.status.flag = false
Library.settings = {}
Library.settings.current = 0
---@alias Bag table
---@type Bag
Settings = { count = 2 }
Settings.extra = true
]]
    local code = [[
local api = Library
local other = api
local direct = Library.var.addr
local copied = api.var.addr
local bytes = other.var.bytes
local fallback = api.var.default
local unknown = api.var.missing
local count = Settings.count
local extra = Settings.extra
api.status.flag = "saved"
local flag = other.status.flag
local prefs = other.settings
prefs.current = 42
local current = api.settings.current
]]
    local file <close> = ls.file.setServerText(source, text)
    local user <close> = ls.file.setServerText(uri, code)
    assert(scope:awaitSnapshot(source))
    assert(scope:awaitSnapshot(uri))
    local function hover(name, kind) ---@async
        local pos = assert(code:find('local ' .. name .. ' =', 1, true)) + 6
        local label = assert(ls.feature.hover(uri, pos)).value
        assert(label:find(name .. ': ' .. kind, 1, true), label)
    end
    hover('direct', 'string')
    hover('copied', 'string')
    hover('bytes', 'number')
    hover('fallback', '17')
    hover('unknown', 'any')
    hover('count', '2')
    hover('extra', 'true')
    hover('flag', "'saved'")
    hover('current', '42')
    local start = assert(code:find('other.var.bytes', 1, true)) + #'other.var.'
    local defs = ls.feature.definition(uri, start)
    lt.assertEquals(#defs, 1)
    lt.assertEquals(defs[1].uri, source)
    lt.assertEquals(defs[1].range[1], assert(text:find('bytes = nil', 1, true)) - 1)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, start)) do
        if item.label == 'bytes' then found = true end
    end
    lt.assertEquals(found, true)
    file:setServerText((text:gsub('type number', 'type boolean')))
    assert(scope:awaitSnapshot(source))
    hover('bytes', 'boolean')
end)
