local declarations = [[
---@class LiteralKeys<T>
---@field ['port'] T
---@field ['content-type']? string
---@field ['end'] boolean
---@field ["O'Reilly"] string
---@field normal boolean
---@class Request: LiteralKeys<integer>
---@field user string
local Request = {}
---@type Request
local request
---@alias RequestAlias Request
---@type RequestAlias
local alias
---@return Request
local function make() end
---@param data Request
local function send(data) end
]]

---@async
local function complete(code, check)
    TEST_FRAME(code, function (marks, uri)
        local items = {}
        local offset = marks['?'][1][1]
        for _, item in ipairs(ls.feature.completion(uri, offset)) do
            items[item.label] = item
        end
        check(items, offset)
    end)
end

for _, receiver in ipairs { 'Request', 'request', 'alias', 'make()' } do
    complete(declarations .. receiver .. '.<??>', function (items, offset)
        assert(items.normal and items.user)
        lt.assertEquals(items.port.detail, 'integer')
        local key = items["'content-type'"]
        lt.assertEquals(key.detail, 'string')
        lt.assertEquals(key.filterText, 'content-type')
        lt.assertEquals(key.textEdit, { start = offset, finish = offset, newText = "['content-type']" })
        lt.assertEquals(key.additionalTextEdits, { { start = offset - 1, finish = offset, newText = '' } })
        lt.assertEquals(items["'end'"].textEdit.newText, "['end']")
        lt.assertEquals(items["'O\\'Reilly'"].textEdit.newText, "['O\\'Reilly']")
    end)
end

complete([[
---@class MixedKeys
---@field [string] table
---@field ['mode'] boolean
---@field [2] number
---@field ['2'] string
---@field ['id'] string
---@field id integer
---@type MixedKeys
local mixed
mixed.<??>
]], function (items)
    assert(not items.string and not items.table)
    lt.assertEquals(items.mode.detail, 'boolean')
    lt.assertEquals(items.id.detail, 'integer')
    lt.assertEquals(items['2'].textEdit.newText, '[2]')
    lt.assertEquals(items["'2'"].textEdit.newText, "['2']")
    lt.assertEquals(items["'2'"].detail, 'string')
end)

complete([[
---@type { ['content-type']: number, [string]: string, count: integer }
local value
value.<??>
]], function (items)
    lt.assertEquals(items["'content-type'"].detail, 'number')
    lt.assertEquals(items.count.detail, 'integer')
    assert(not items.string)
end)

for _, code in ipairs {
    'send { <??> }',
    '---@type Request\nlocal value = { <??> }',
    'request = { <??> }',
} do
    complete(declarations .. code, function (items)
        lt.assertEquals(items.port.textEdit.newText, 'port')
        lt.assertEquals(items['content-type?'].textEdit.newText, "['content-type']")
        lt.assertEquals(items['end'].textEdit.newText, "['end']")
        lt.assertEquals(items["O'Reilly"].textEdit.newText, "['O\\'Reilly']")
    end)
end

complete(declarations .. 'send { ["content-type"] = "abc", <??> }', function (items)
    assert(items.port and not items['content-type?'])
end)

complete([[
---@class OptionsWithIndex
---@field [integer] string
---@field ['directory-name'] string
---@field count? integer
---@param value OptionsWithIndex
local function use(value) end
use { "a", <??> }
]], function (items)
    lt.assertEquals(items['directory-name'].textEdit.newText, "['directory-name']")
    lt.assertEquals(items['count?'].textEdit.newText, 'count')
    assert(not items.integer)
end)

complete([[
---@type { ["cache-key"]?: integer, ["other"]: string? }
local config = { <??> }
]], function (items)
    lt.assertEquals(items['cache-key?'].textEdit.newText, "['cache-key']")
    lt.assertEquals(items.other.textEdit.newText, 'other')
    assert(not items['other?'])
end)

complete([[
---@param options { ["cache-key"]?: integer }
local function use(options) end
use { <??> }
]], function (items)
    lt.assertEquals(items['cache-key?'].textEdit.newText, "['cache-key']")
end)

local access = [[
---@class RestrictedKeys
---@field private ['secret'] string
---@field protected ['inherited'] string
---@field private internal integer
---@field public ['visible'] integer
local Base = {}
---@class ChildKeys: RestrictedKeys
local Child = {}
]]

for _, code in ipairs {
    '---@type RestrictedKeys\nlocal obj\nobj.<??>',
    '---@type ChildKeys\nlocal obj = { <??> }',
    '---@param value RestrictedKeys\nlocal function send(value) end\nsend { <??> }',
} do
    complete(access .. code, function (items)
        assert(items.visible and not items.secret and not items.internal and not items.inherited)
    end)
end
complete(access .. [[
function Base:init()
    ---@type RestrictedKeys
    local options = { <??> }
end
]], function (items)
    assert(items.secret and items.internal and items.inherited and items.visible)
end)
complete(access .. [[
function Child:init()
    ---@type ChildKeys
    local options = { <??> }
end
]], function (items)
    assert(not items.secret and not items.internal and items.inherited and items.visible)
end)

local mixed = [[
---@class MixedOptions
---@field [integer] string
---@field ["content-type"]? string
---@field mode string
---@class Container
---@field options MixedOptions
---@param options MixedOptions
local function send(options) end
---@type MixedOptions
local value
]]

for _, code in ipairs {
    'send { ["<?content-type?>"] = "ok" }',
    'value = { "arg", ["<?content-type?>"] = "ok" }',
    '---@type MixedOptions\nlocal options = { ["<?content-type?>"] = "ok" }',
    '---@type Container\nlocal wrapper = { options = { ["<?content-type?>"] = "ok" } }',
    '---@return MixedOptions\nlocal function make() return { ["<?content-type?>"] = "ok" } end',
} do
    TEST_FRAME(mixed .. code, function (marks, uri)
        local definitions = ls.feature.definition(uri, marks['?'][1][1] + 1)
        lt.assertEquals(#definitions, 1, code)
        lt.assertEquals(definitions[1].range[1], assert(mixed:find('"content-type"', 1, true)) - 1, code)
    end)
end

TEST_FRAME(mixed .. [[
send { ["<?mode?>"] = "<?content-type?>" }
local plain = { ["<?content-type?>"] = "ok" }
]], function (marks, uri)
    ---@async
    local function definitions(i)
        return ls.feature.definition(uri, marks['?'][i][1] + 1)
    end
    lt.assertEquals(definitions(1)[1].range[1], assert(mixed:find('mode string', 1, true)) - 1)
    lt.assertEquals(#definitions(2), 0)
    lt.assertEquals(#definitions(3), 0)
end)

for _, receiver in ipairs { 'request', 'alias', 'make()' } do
    complete(declarations .. receiver .. '["co<??>old"]', function (items, offset)
        local key = assert(items['content-type'])
        lt.assertEquals(key.detail, 'string')
        lt.assertEquals(key.textEdit, { start = offset - 2, finish = offset + 3, newText = 'content-type' })
        assert(not key.additionalTextEdits and not items.user)
    end)
end

complete(declarations .. "request['<??>']", function (items)
    lt.assertEquals(items["O\\'Reilly"].textEdit.newText, "O\\'Reilly")
    lt.assertEquals(items['end'].textEdit.newText, 'end')
    lt.assertEquals(items.port.detail, 'integer')
end)
complete(declarations .. 'request["O<??>', function (items)
    lt.assertEquals(items["O'Reilly"].textEdit.newText, "O'Reilly\"")
end)
complete(access .. '---@type RestrictedKeys\nlocal obj\nobj["<??>"]', function (items)
    assert(items.visible and not items.secret and not items.internal and not items.inherited)
end)
complete([[
---@class IndexNames
---@field [1] integer
---@field ["1"] boolean
---@field [2] string
---@field ['a"b\\c'] integer
---@field run fun()
---@type IndexNames
local obj
obj["<??>"]
]], function (items)
    lt.assertEquals(items['1'].detail, 'boolean')
    assert(not items['2'])
    lt.assertEquals(items['a\\"b\\\\c'].textEdit.newText, 'a\\"b\\\\c')
    lt.assertEquals(items.run.textEdit.newText, 'run')
end)
for _, code in ipairs {
    'send { mode = "a", ["<??>"] = "ok" }',
    'value = { mode = "a", ["<??>"] = "ok" }',
    '---@type Container\nlocal c = { options = { mode = "a", ["<??>"] = "ok" } }',
} do
    complete(mixed .. code, function (items)
        lt.assertEquals(items['content-type'].textEdit.newText, 'content-type')
        assert(not items.mode)
    end)
end
for _, code in ipairs {
    'request["<??>" .. suffix]',
    'request[lookup("<??>")]',
    'request[1] = "<??>"',
    'send { mode = "<??>" }',
} do
    complete(declarations .. code, function (items)
        assert(not items.port and not items['content-type'])
    end)
end

complete(declarations .. "request['O\\'<??>", function (items)
    lt.assertEquals(items["O\\'Reilly"].textEdit.newText, "O\\'Reilly'")
end)

local prototype = [[
---@class BasePrototype
---@field private hidden integer
---@class Prototype: BasePrototype
---@field title string
---@field enabled? boolean
---@field private secret integer
local Prototype = {}
---@generic T
---@param first T
---@param second T
---@return T
local function merge(first, second) end
---@generic T
---@param value T
---@return T
local function identity(value) return value end
local alias = Prototype
local copy = identity(Prototype)
]]

for _, receiver in ipairs { 'alias', 'copy' } do
    complete(prototype .. receiver .. '.<??>', function (items)
        assert(items.title and items.enabled and items.secret)
        assert(not items.hidden)
    end)
end

for _, args in ipairs { 'Prototype, {<??>}', '{<??>}, alias', 'copy, {<??>}' } do
    complete(prototype .. 'merge(' .. args .. ')', function (items)
        assert(items.title and items['enabled?'])
        assert(not items.secret and not items.hidden)
    end)
end

complete(prototype .. [[
alias = { other = 1 }
alias.<??>
]], function (items)
    assert(items.other and not items.title and not items.enabled)
end)
