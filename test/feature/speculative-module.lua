local loader = [[
---@param path string
---@return any, any
local function open(path) end
]]

local library = [[
---@class Player
local Player = {}
function Player:message() end
local api = {}
---@param cb fun(user: Player)
function api.listen(cb) end
---@return integer
function api.count() end
return api
]]

---@async
local function withModule(text, check, duplicate)
    TEST_FRAME(loader .. text, function (_, uri, scope)
        scope:buildRoots({})
        local root = scope.roots[1]
        local source = root.uri / 'pkg/tool.lua'
        local other = root.uri / 'alt/pkg/tool.lua'
        root.uriSet[uri] = true
        root.uriSet[source] = true
        if duplicate then root.uriSet[other] = true end
        local target = assert(ls.file.get(uri))
        ls.file.setClientText(uri, assert(target.serverText), target.clientVersion + 1)
        local file <close> = ls.file.setServerText(source, library)
        local extra <close> = duplicate and ls.file.setServerText(other, library) or nil
        assert(scope:awaitSnapshot(source))
        if extra then assert(scope:awaitSnapshot(other)) end
        lt.assertEquals(#scope:searchFiles('pkg.tool', uri), duplicate and 2 or 1)
        local code = assert(scope:getDocument(uri)).text
        ---@async
        local function view(part, expected)
            local offset = assert(code:find(part, 1, true), part)
            local hover = assert(ls.feature.hover(uri, offset), part)
            assert(hover.value:find(expected, 1, true), part .. '\n' .. hover.value)
        end
        check(uri, view, code, function (newText) ---@async
            file:setServerText(newText)
            assert(scope:awaitSnapshot(source))
        end, source)
        root.uriSet[source] = nil
        root.uriSet[uri] = nil
        root.uriSet[other] = nil
        scope.vm:publish(source, nil)
        if extra then scope.vm:publish(other, nil) end
        scope.roots = {}
    end)
end

withModule([[
local lib = open('pkg.tool')
local register = lib.listen
register(function (player)
    local who = player
    return who
end)
local other = open('pkg/tool')
local count = other.count()
lib.listen(false)
return count
]], function (uri, view, code, change, source) ---@async
    view('who =', 'Player~')
    view('count =', 'integer~')
    local dot = assert(code:find('lib.listen', 1, true)) + 3
    local names = {}
    for _, item in ipairs(ls.feature.completion(uri, dot)) do
        names[item.label:match('^%w+')] = true
    end
    assert(names.listen and names.count)
    local defs = ls.feature.definition(uri, dot + 1)
    assert(#defs == 1 and defs[1].uri == source)
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(not diag.code:match('^type%-'), diag.code)
    end
    change('return { listen = 1 }')
    view('who =', 'any')
    view('lib =', 'any')
    change(library)
    view('who =', 'Player~')
end)

withModule([[
local lib = open('pkg.tool')
lib.count()
]], function (_, view) ---@async
    view('lib =', 'any')
end, true)

withModule([[
local idle = open('pkg.tool')
local copied = idle.listen
local noMatch = open('pkg.tool')
noMatch.absent()
local missing = open('pkg.missing')
missing.listen()
local path = 'pkg.tool'
local dynamic = open(path)
dynamic.listen()
---@type any
local explicit = open('pkg.tool')
explicit.listen()
local mutable = open('pkg.tool')
mutable = open('pkg.other')
mutable.listen()
local _, later = open('pkg.tool')
later.listen()
local modified = open('pkg.tool')
modified.listen = function () end
modified.listen()
local redirected = open('pkg.tool')
local call = redirected.listen
call = function () end
call()
---@param path string
---@param flag boolean
---@return any
local function query(path, flag) end
local arity = query('pkg.tool')
arity.count()
local shadow = open('pkg.tool')
do
    local shadow = open('pkg.other')
    shadow.listen()
end
return copied
]], function (_, view) ---@async
    for _, name in ipairs {
        'idle', 'noMatch', 'missing', 'dynamic', 'explicit', 'mutable', 'later', 'modified',
        'redirected', 'arity', 'shadow',
    } do
        view(name .. ' =', 'any')
    end
end)

local bootstrap = [[
Host = {}
Host.tools = {}
Host.tools.lib = open('pkg.tool')
]]

---@async
local function publishLoader(uri, text)
    local scope = assert(ls.scope.find(uri))
    local entry = scope.uri / 'bootstrap.lua'
    scope.vm:publish(entry, text and require 'parser'.parse(loader .. text) or nil)
end

withModule([[
local api = Host.tools.lib
local count = Host.tools.lib.count()
Host.tools.lib.listen(function(user)
    local who = user
end)
local other = api.count()
local plain = open('pkg.tool')
]], function (uri, view, code, change, source) ---@async
    publishLoader(uri, bootstrap)
    view('count =', 'integer~')
    view('who =', 'Player~')
    view('other =', 'integer~')
    view('plain =', 'any')
    local scope = assert(ls.scope.find(uri))
    local reader = scope.uri / 'viewer.lua'
    local tree = require 'parser'.parse('local lib = Host.tools.lib')
    scope.vm:publish(reader, tree)
    local checked = false
    for node in require 'parser.guide'.eachKind(tree, 'field') do
        if tree.data[tree.next[tree.first[node]]] == 'lib' then
            checked = true
            local raw, complete = scope.vm:evaluate(reader, node)
            assert(complete and ls.vm.asType(raw)?.type == 'any' and not ls.vm.isSpeculative(raw))
        end
    end
    assert(checked)
    scope.vm:publish(reader, nil)
    local point = assert(code:find('count()', 1, true))
    local defs = ls.feature.definition(uri, point)
    lt.assertEquals(#defs, 1)
    lt.assertEquals(defs[1].uri, source)
    local found = {}
    for _, entry in ipairs(ls.feature.completion(uri, point - 1)) do
        found[entry.label:match('^%w+')] = true
    end
    assert(found.listen and found.count)
    change('return { count = 1 }')
    view('count =', 'any')
    local classLibrary = library:gsub('local api = {}', '---@class Api\nlocal api = {}')
    change(classLibrary)
    view('count =', 'integer~')
    view('who =', 'Player~')
    change((classLibrary:gsub('function api.count', '---@private\nfunction api.count')))
    view('count =', 'any')
    change((library:gsub('function api.count', '---@private\nfunction api.count')))
    view('count =', 'any')
    change(library)
    view('count =', 'integer~')
    publishLoader(uri, bootstrap:gsub('pkg.tool', 'pkg.missing'))
    view('count =', 'any')
    publishLoader(uri, bootstrap)
    view('count =', 'integer~')
    publishLoader(uri)
end)

withModule([[
local count = Host.tools.lib.count()
]], function (uri, view) ---@async
    publishLoader(uri, bootstrap)
    view('count =', 'any')
    publishLoader(uri)
end, true)

withModule([[
local count = Host.tools.lib.count()
]], function (uri, view) ---@async
    local scope = assert(ls.scope.find(uri))
    local other = scope.uri / 'changed.lua'
    publishLoader(uri, bootstrap)
    scope.vm:publish(other, require 'parser'.parse(loader .. "Host.tools.lib = open('pkg.missing')"))
    view('count =', 'any')
    scope.vm:publish(other, nil)
    view('count =', 'integer~')
    scope.vm:publish(other, require 'parser'.parse("Host.tools.lib.count = false"))
    view('count =', 'any')
    scope.vm:publish(other, nil)
    view('count =', 'integer~')
    for _, setup in ipairs {
        "local p = 'pkg.tool'\nHost.tools.lib = open(p)",
        "if enabled then Host.tools.lib = open('pkg.tool') end",
        "---@type any\nHost.tools.lib = open('pkg.tool')",
        "Host.tools.lib = open('pkg.missing')",
        "local x\nx, Host.tools.lib = open('pkg.tool')",
        "Host.tools.lib = open('pkg.tool')\nHost.tools[key] = false",
        "Host.tools.lib = open('pkg.tool')\nHost.tools.lib.removed = nil",
        "Host.tools.lib = open('pkg.other')\nHost.tools.lib = open('pkg.tool')",
        "Host.tools.lib = open('pkg.tool')\nHost.tools.lib = open('pkg.other')",
    } do
        publishLoader(uri, 'Host = {}\nHost.tools = {}\n' .. setup)
        view('count =', 'any')
    end
    publishLoader(uri)
end)

for _, setup in ipairs {
    'Host.tools[key] = false',
    'Host[key] = {}',
    'local tools = Host.tools\ntools.lib = false',
    'local api = Host.tools.lib\nlocal copy = api\ncopy.count = false',
    'local api = Host.tools.lib\nlocal copy = api.unknown\ncopy()',
    'Host.tools.lib.unknown()',
    'Host.tools.lib.bad = true',
    'Host.tools.lib[key] = true',
    'local module = Host.tools.lib\nmodule.count = false',
    'Host.tools.lib:unknown()',
    'local Host = {}',
    'local _ENV = {}',
} do
    withModule(setup .. '\nlocal answer = Host.tools.lib.count()\n', function (uri, view) ---@async
        publishLoader(uri, bootstrap)
        view('answer =', 'any')
        publishLoader(uri)
    end)
end

withModule([[
local alias = Host.tools.lib
local copy = Host.tools.lib.count
]], function (uri, view) ---@async
    publishLoader(uri, bootstrap)
    view('alias =', 'any')
    publishLoader(uri)
end)

withModule([[
local widget = open('pkg.tool')
local count = widget.count()
]], function (_, view, _, change) ---@async
    change([[
---@class Flexible: { [string]: fun(): integer }
local api = {}
return api
]])
    view('count =', 'any')
    change([[
---@class Closed
---@field count? fun(): integer
local api = {}
return api
]])
    view('count =', 'any')
    change([[
---@class Library
local api = {}
---@return integer
function api.count() end
return api
]])
    view('count =', 'integer~')
end)

withModule([[
local answer = Host.tools.lib.count()
Host.tools.lib.
]], function (uri, view) ---@async
    publishLoader(uri, bootstrap)
    view('answer =', 'integer~')
    publishLoader(uri)
end)

withModule([[
Host.tools.options = {}
Host.tools.other[key] = 1
local lookup = Host.tools.lib.count
local result = lookup()
]], function (uri, view) ---@async
    publishLoader(uri, bootstrap)
    view('result =', 'integer~')
    publishLoader(uri)
end)
