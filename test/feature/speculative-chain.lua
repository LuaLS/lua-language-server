local parse = require 'parser'.parse

local library = [[
---@class Basket
local Basket = {}
---@param count integer
---@return string
function Basket:take(count) end
---@return boolean
function Basket:clear() end
---@private
---@return string
function Basket:secret() end
]]

TEST_FRAME(library .. [[
---@return any
local function load() end
local <?text?> = load():<?take?>('invalid')
local <?independent?> = load()
local <?raw?> = load().take
]], function (marks, uri, scope)
    ---@async
    local function view(index)
        return assert(ls.feature.hover(uri, marks['?'][index][1])).items[1].label
    end
    ---@async
    local function checkDiagnostics()
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            assert(not d.code:match('^type%-'), d.code)
        end
    end
    checkDiagnostics()
    lt.assertEquals(view(1), 'local text: string~')
    lt.assertEquals(view(3), 'local independent: any')
    lt.assertEquals(view(4), 'local raw: any')
    local offset = marks['?'][2][1]
    local definitions = ls.feature.definition(uri, offset)
    lt.assertEquals(#definitions, 1)
    lt.assertEquals(definitions[1].uri, uri)
    local doc = assert(scope:getDocument(uri))
    local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, offset + 5))
    assert(help.signatures[1].label:find('count: integer', 1, true))
    local declaration = definitions[1].range[1]
    lt.assertEquals(#ls.feature.references(uri, declaration, false), 0)
    local target = assert(ls.feature.rename.target(scope, assert(doc.ast), doc.text, declaration))
    local edits = assert(ls.feature.rename.locations(scope, uri, target, 'changed', ls.task.create()))
    lt.assertEquals(#edits, 1)
    lt.assertEquals(edits[1].range, definitions[1].range)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, offset)) do
        if item.label:match('^clear') then found = true end
    end
    assert(found)
    checkDiagnostics()
    local rival = uri .. '.other.lua'
    scope.vm:publish(rival, parse([[
---@class Bin
local Bin = {}
---@return integer
function Bin:take(count) end
]]))
    lt.assertEquals(view(1), 'local text: any')
    scope.vm:publish(rival, nil)
    lt.assertEquals(view(1), 'local text: string~')
end)

TEST_FRAME(library .. [[
---@class Source
local Source = {}
---@return any
function Source:read() end
---@return unknown
function Source:opaque() end
---@generic T
---@return T
function Source:unbound() end
---@class Named
local Named = {}
---@return integer
function Named:take(count) end
---@return Named
function Source:known() end
local <?result?> = Source:read():clear()
local <?kept?> = Source:known():take(1)
local <?opaque?> = Source:opaque():clear()
local <?generic?> = Source:unbound():clear()
local <?private?> = Source:read():secret()
local <?optional?> = Source:read()?:clear()
]], function (marks, uri)
    ---@async
    local function expect(index, expected)
        local hover = assert(ls.feature.hover(uri, marks['?'][index][1]))
        lt.assertEquals(hover.items[1].label, 'local ' .. expected, index)
    end
    expect(1, 'result: boolean~')
    expect(2, 'kept: integer')
    expect(3, 'opaque: any')
    expect(4, 'generic: any')
    expect(5, 'private: any')
    expect(6, 'optional: any')
end)

TEST_FRAME(library .. [[
---@return any | nil | false, integer
local function load() end
load():take(1)
]], function (_, uri, scope)
    local vm = scope.vm
    local ast = assert(vm.files[uri])
    local found = false
    for node in require 'parser.guide'.eachKind(ast, 'call') do
        if ast.data[ast.first[node]] ~= 'load' then goto continue end
        local result, ready = vm:evaluate(uri, node)
        assert(ready)
        local members = {}
        for _, member in assert(ls.vm.asUnion(result)):each() do
            members[ls.vm.viewValue(member)] = true
        end
        lt.assertEquals(members, { ['Basket~'] = true, ['nil'] = true, ['false'] = true })
        local second, known = vm:withEvaluation(ls.vm.evaluateNode, uri, node, 2)
        assert(known)
        lt.assertEquals(ls.vm.viewValue(second), 'integer')
        found = true
        ::continue::
    end
    assert(found)
end)
