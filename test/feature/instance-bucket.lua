local source = [[
---@class Row
---@field name string
local Row = {}
---@return integer
function Row:<!count!>() end
---@class Catalog
local Catalog = {}
function Catalog:init()
    self.groups = {}
end
---@param key string
---@param other string
---@param item Row
---@param obj { key: string }
function Catalog:add(key, other, item, obj)
    <add>
end
]]
local append = [[
    if not self.groups[key] then
        self.groups[key] = {}
    end
    local alias = self.groups[key]
    alias[#alias+1] = item
]]
local store = [[
    local alias = self.groups[key] or {}
    alias[#alias+1] = item
    self.groups[key] = alias
]]

local direct = [[
    if not self.groups[key] then
        self.groups[key] = {}
    end
    self.groups[key][#self.groups[key]+1] = item
]]

local code, declarations = test.catch(source, '!?')
TEST_FRAME([[
---@type Catalog
local catalog
---@type string
local key
local <?map?> = catalog.groups
local <?list?> = catalog.groups[key]
local <?row?> = list[1]
table.sort(list, function(<?a?>, b) return a.name < b.name end)
for _, <?entry?> in ipairs(list) do
    local <?n?> = entry:<?count?>()
end
for i, <?items?> in pairs(map) do
    for _, <?child?> in ipairs(items) do
        local <?value?> = child:count()
    end
end
]], function (marks, uri, scope)
    scope:buildRoots({})
    local dir = scope.roots[2].uri
    local tbl <close> = test.openBuiltin(scope, dir / 'table.lua')
    local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
    local tools <close> = test.openBuiltin(scope, dir / 'tools.lua')
    local path = scope.uri / 'catalog.lua'
    local parse = require 'parser'.parse
    for _, body in ipairs { append, direct, store, append:gsub('key', 'obj.key'), (store:gsub('key', 'obj.key')) } do
        scope.vm:publish(path, parse((code:gsub('<add>', body))))
        local results = {}
        for i, m in ipairs(marks['?']) do
            results[i] = assert(ls.feature.hover(uri, m[1])).items[1].label
        end
        lt.assertEquals(results, {
            'local map: { [string]: Row[] }~',
            'local list: (Row[]?)~',
            'local row: Row~',
            '(parameter) a: Row~',
            'local entry: Row~',
            'local n: integer~',
            '(method) entry.count: function',
            'local items: Row[]~',
            'local child: Row~',
            'local value: integer~',
        })
        local locations = ls.feature.definition(uri, marks['?'][7][1])
        lt.assertEquals(#locations, 1)
        lt.assertEquals(locations[1].uri, path)
        lt.assertEquals(locations[1].range, declarations['!'][1])
        for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
            assert(not diagnostic.code:match('^type%-'), diagnostic.message)
        end
    end
    scope.vm:publish(path, nil)
    scope.roots = {}
end)

local input = [[
---@type Catalog
local catalog
---@type string
local key
local <?map?> = catalog.groups
local <?list?> = catalog.groups[key]
---@generic T
---@param t T[]
---@return T
local function first(t) end
local <?row?> = first(list)
]]
TEST_FRAME(input, function (marks, uri, scope)
    local path = scope.uri / 'bucket.lua'
    local parse = require 'parser'.parse
    local function check(body, expected) ---@async
        scope.vm:publish(path, parse((code:gsub('<add>', body))))
        local h = assert(ls.feature.hover(uri, marks['?'][3][1]))
        lt.assertEquals(h.items[1].label, 'local row: ' .. expected, body)
    end
    check(append, 'Row~')
    check([[
    local alias = self.groups[key] or {}
    self.groups[key] = alias
    alias[#alias+1] = item
]], 'Row~')
    for _, body in ipairs {
        append:gsub('local alias = self.groups%[key%]', 'local alias = self.groups[other]'),
        append:gsub('local alias =', 'key = other\n    local alias ='),
        append:gsub('    alias%[', '    alias = {}\n    alias['),
        append:gsub('#alias', '#self.groups[other]'),
        append:gsub('local alias =', 'local key = other\n    local alias ='),
        append:gsub('local alias =', 'local ref = function() key = other end\n    local alias ='),
        append:gsub('local alias =', '---@type Row[]\n    local alias ='),
        append:gsub('local alias =', 'self.groups[key] = unknown()\n    local alias ='),
        append:gsub('key', 'obj.key'):gsub('local alias =', 'obj.key = other\n    local alias ='),
        append .. '    alias[1] = false\n',
        append .. '    self.groups[key].extra = 5\n',
        append:gsub('= item', '= self.groups[key][1]'),
        direct:gsub('#self.groups%[key%]', '#self.groups[other]'),
        store:gsub('self.groups%[key%] = alias', 'self.groups[other] = alias'),
        store:gsub('    alias%[', '    key = other\n    alias['),
        store:gsub('    alias%[', '    alias = {}\n    alias['),
        store:gsub('#alias', '#self.groups[other]'),
        store:gsub('key', 'obj.key'):gsub('    alias%[', '    obj.key = other\n    alias['),
        store .. '    alias[1] = false\n',
    } do
        check(body, 'any')
    end
    check(append:gsub('= item', '= unknown()'), 'any')
    local map = assert(ls.feature.hover(uri, marks['?'][1][1]))
    lt.assertEquals(map.items[1].label, 'local map: { [string]: table }~')
    check(store, 'Row~')
    scope.vm:publish(path, nil)
end)

TEST_FRAME([[
---@type Catalog
local catalog
---@type string
local key
for _, record in ipairs(catalog.groups[key]) do
    local <?name?> = record.name
    local <?count?> = record.value:<?count?>()
end
]], function (marks, uri, scope)
    scope:buildRoots({})
    local dir = scope.roots[2].uri
    local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
    local tools <close> = test.openBuiltin(scope, dir / 'tools.lua')
    local path = scope.uri / 'bucket.lua'
    local parse = require 'parser'.parse
    local body = 'local data = { name = item.name, value = item }\n    ' .. append:gsub('= item', '= data')
    scope.vm:publish(path, parse((code:gsub('<add>', body))))
    local names = {}
    for i, mark in ipairs(marks['?']) do
        names[i] = assert(ls.feature.hover(uri, mark[1])).items[1].label
    end
    lt.assertEquals(names, { 'local name: string~', 'local count: integer~', '(method) record.value.count: function' })
    local locations = ls.feature.definition(uri, marks['?'][3][1])
    lt.assertEquals(#locations, 1)
    lt.assertEquals(locations[1].uri, path)
    lt.assertEquals(locations[1].range, declarations['!'][1])
    scope.vm:publish(path, nil)
    scope.roots = {}
end)
