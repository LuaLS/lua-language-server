TEST_FRAME([[
---@class Product
---@field id integer
local Product = {}
---@param name string
---@param count? integer
function Product:setup(name, count) end
---@type Lua.Constructor<Product, 'setup'>
local make
local item = make('ok', 2)
make('ok')
make(false)
make()
make('name', 1, 2)
---@overload Lua.Constructor<Product, 'setup'>
local function build(...) end
local other = build('ok')
build(42)
---@class Builder
---@overload Lua.Constructor<Product, 'setup'>
---@type Builder
local builder
builder(true)
return item.id
]], function (_, uri, scope)
    scope:buildRoots({})
    local builtin = scope.roots[2].uri / 'tools-lua.lua'
    local library <close> = ls.file.setServerText(builtin, assert(ls.afs.read(builtin)))
    assert(scope:awaitSnapshot(builtin))
    local document = assert(scope:getDocument(uri))
    local ast = assert(document.ast)
    local text = document.text
    local value, complete = scope.vm:getMainReturn(uri)
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), 'integer')
    local help = assert(ls.feature.calls.help(scope, uri, ast, text, assert(text:find(', 2', 1, true))))
    lt.assertEquals(help.activeParameter, 1)
    local signature = help.signatures[1]
    lt.assertEquals(signature.parameters, { { label = 'name' }, { label = 'count' } })
    local hover = assert(ls.feature.hover(uri, assert(text:find("make('ok'", 1, true))))
    for _, label in ipairs { signature.label, hover.value } do
        assert(label:find('name: string', 1, true), label)
        assert(label:find('count?: integer', 1, true), label)
        assert(label:find('-> Product', 1, true), label)
        assert(not label:find('self', 1, true), label)
    end
    local factory = assert(ls.feature.calls.help(scope, uri, ast, text, assert(text:find("'ok')\nbuild", 1, true))))
    assert(factory.signatures[1].label:find('-> Product', 1, true), factory.signatures[1].label)
    local result = assert(ls.feature.hover(uri, assert(text:find('other', 1, true))))
    assert(result.value:find('other: Product', 1, true), result.value)
    local classHelp = assert(ls.feature.calls.help(scope, uri, ast, text, assert(text:find('true)', 1, true))))
    lt.assertEquals(classHelp.signatures[1].parameters, signature.parameters)
    local classHover = assert(ls.feature.hover(uri, assert(text:find('builder(true)', 1, true))))
    assert(classHover.value:find('builder: Builder', 1, true), classHover.value)
    assert(classHover.value:find('-> Product', 1, true), classHover.value)
    local file = document.file
    ls.file.setClientText(uri, text, file.clientVersion + 1)
    local mismatches = {}
    local missing, redundant = 0, 0
    for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
        if diagnostic.code == 'type-param-mismatch' then
            mismatches[#mismatches+1] = diagnostic.start
        elseif diagnostic.code == 'missing-parameter' then
            missing = missing + 1
        elseif diagnostic.code == 'redundant-parameter' then
            redundant = redundant + 1
        end
    end
    file:removeByClient()
    table.sort(mismatches)
    lt.assertEquals(mismatches, {
        assert(text:find('false', 1, true)) - 1,
        assert(text:find('42', 1, true)) - 1,
        assert(text:find('true)', 1, true)) - 1,
    })
    lt.assertEquals(missing, 1)
    lt.assertEquals(redundant, 1)
    scope.vm:publish(builtin, nil)
    scope.roots = {}
end)

TEST_FRAME([=[
---@class BaseWidget
local BaseWidget = {}
---@param name string
function BaseWidget:__init(name) end

---@class Widget: BaseWidget
---@overload Lua.Constructor<Widget, '__alloc'>
---@field id integer
local Widget = {}
---@param size integer
function Widget:__alloc(size) end

---@type Widget
local class
local allocated = class(23)
local item = New 'Widget'
local id = item.id
local made = item('hello')
item()
item(false)
local gc = New 'GCHost'
local bind = gc:bindGC({})
local host = gc()
gc(1)

---@class DirectWidget: BaseWidget
---@field level integer
local DirectWidget = Class 'DirectWidget'
local direct = New(DirectWidget, {})
local directLevel = direct.level
local initialized = direct('direct-call')

---@class PlainWidget
---@field title string
local PlainWidget = { version = 17 }
---@param size integer
function PlainWidget:__init(size) end
local plain = New(PlainWidget)
local built = plain(12)
local plainTitle = built.title
local plainVersion = built.version
local chained = New(PlainWidget)(13)
local invalidPlain = New(PlainWidget)('wrong size')

--[[@@@ alias(transparent) SelectWidget<T: string | table>
    local kind = T:valueType()
    if kind == 'string' then return lua.type(T) end
    if kind == 'table' then return T end
    return lua.type(kind) or T
]]
---@alias(transparent) WidgetFactory<T: table> T & Lua.Constructor<T, '__init', fun(): T>
---@generic T: string | table
---@param name T
---@return WidgetFactory<SelectWidget<T>>
local function create(name) end
local viaAlias = create(PlainWidget)
local viaAliasValue = viaAlias(14)
local viaAliasChained = create(PlainWidget)(15)

---@class BareWidget
---@field title string
local BareWidget = { version = 17 }
local bare = New(BareWidget)
local defaultBuilt = bare()
local defaultTitle = defaultBuilt.title

local seeded = New('DirectWidget', {})
local missingClass = New('UnknownWidget')
---@param name string
local function byName(name)
    local dynamic = New(name)
    return dynamic
end
New(false)
New('Widget', false)

---@generic T
---@param className `T`
---@return Lua.Constructor<T, '__init', fun(): T> & T
local function allocate(className) end
local second = allocate('Widget')
local secondId = second.id
second('world')

---@generic T = integer
---@param v? T
---@return T
local function choose(v) end
local choice = choose()
local explicit = choose('test')

---@class Window
---@field primary Button?
local Window = Class 'Window'
function Window:__init(root)
    local name = root:get_child('button')
    self.primary = nil
    ---@type Button?
    self.secondary = nil
    if name then
        local created = New 'Button' (name)
        self.primary = New 'Button' (name)
        local primaryId = self.primary.id
        self.primary:register(function() self.primary = nil end)
        self.secondary = New 'Button' (name)
        local secondaryId = self.secondary.id
        self.secondary:register(function() self.secondary = nil end)
    end
end
return made.id
]=], function (_, uri, scope)
    scope:buildRoots({})
    local root = scope.roots[1]
    local builtin = scope.roots[2].uri / 'tools-lua.lua'
    local packageUri = scope.roots[2].uri / 'package.lua'
    local library <close> = ls.file.setServerText(builtin, assert(ls.afs.read(builtin)))
    local packageFile <close> = ls.file.setServerText(packageUri, assert(ls.afs.read(packageUri)))
    local class = root.uri / 'class.lua'
    local gc = root.uri / 'gc.lua'
    local globals = root.uri / 'globals.lua'
    local classSource <close> = assert(io.open('script/class.lua', 'rb'))
    local gcSource <close> = assert(io.open('script/tools/gc.lua', 'rb'))
    local classFile <close> = ls.file.setServerText(class, assert(classSource:read('a')))
    local gcFile <close> = ls.file.setServerText(gc, assert(gcSource:read('a')))
    local globalFile <close> = ls.file.setServerText(globals, [[
Class = require 'class'.declare
New = require 'class'.new
]])
    local button = root.uri / 'button.lua'
    local buttonFile <close> = ls.file.setServerText(button, [[
---@class BaseButton
local BaseButton = Class 'BaseButton'
---@class Button: BaseButton
---@field id integer
local Button = Class 'Button'
function Button:__init(root)
    if not root then error('missing root') end
    self.root = root
end
---@param cb fun()
function Button:register(cb) end
]])
    local paths = { builtin, packageUri, class, globals, gc, button }
    for _, path in ipairs(paths) do
        root.uriSet[path] = true
        assert(scope:awaitSnapshot(path))
    end
    local document = assert(scope:getDocument(uri))
    local ast = assert(document.ast)
    local text = document.text
    local function at(token)
        return assert(text:find(token, 1, true))
    end
    ---@async
    local function hover(token, expected)
        local result = assert(ls.feature.hover(uri, at(token)), token)
        assert(result.value:find(expected, 1, true), token .. ' ' .. result.value)
    end
    hover('allocated =', 'Widget')
    hover('item =', 'Widget')
    hover('made =', 'Widget')
    hover('host =', 'GCHost')
    hover('direct =', 'DirectWidget')
    hover('directLevel =', 'integer')
    hover('initialized =', 'DirectWidget')
    hover('plain =', 'local plain: PlainWidget')
    hover('plain =', 'function (size: integer)')
    hover('built =', 'local built: PlainWidget')
    hover('plainTitle =', 'string')
    hover('plainVersion =', '17')
    hover('chained =', 'local chained: PlainWidget')
    hover('viaAlias =', 'local viaAlias: PlainWidget')
    hover('viaAliasValue =', 'local viaAliasValue: PlainWidget')
    hover('viaAliasChained =', 'local viaAliasChained: PlainWidget')
    hover('bare =', 'local bare: BareWidget')
    hover('defaultBuilt =', 'local defaultBuilt: BareWidget')
    hover('defaultTitle =', 'string')
    hover('seeded =', 'DirectWidget')
    hover('missingClass =', 'any')
    hover('dynamic =', 'any')
    hover('created =', 'Button')
    hover('primaryId =', 'integer')
    hover('secondaryId =', 'integer')
    hover('choice =', 'integer')
    hover('explicit =', 'test')
    for _, token in ipairs { 'item.id', 'second.id', 'direct.level', 'built.title', 'defaultBuilt.title', 'gc:bindGC' } do
        local name, key = token:match('(%w+)[.:](%w+)')
        assert(name and key)
        local pos = at(token) + #name
        local labels = {}
        local found = false
        for _, candidate in ipairs(ls.feature.completion(uri, pos)) do
            labels[#labels+1] = candidate.label
            if candidate.label == key or candidate.label == key .. '(obj)' then
                found = true
            end
        end
        assert(found, token .. " " .. table.concat(labels, ", "))
        local defs = ls.feature.definition(uri, pos + 1)
        assert(#defs > 0, token)
        lt.assertEquals(defs[1].uri, name == 'gc' and gc or uri)
    end
    ---@async
    local function help(token)
        local result = assert(ls.feature.calls.help(scope, uri, ast, text, at(token)), token)
        lt.assertEquals(#result.signatures, 1, token)
        return result.signatures[1]
    end
    lt.assertEquals(help('23)').parameters, { { label = 'size' } })
    for _, token in ipairs { "'hello'", "'world'" } do
        local signature = help(token)
        lt.assertEquals(signature.parameters, { { label = 'name' } })
        assert(signature.label:find('-> Widget', 1, true), signature.label)
    end
    local plain = help('12)')
    lt.assertEquals(plain.parameters, { { label = 'size' } })
    assert(plain.label:find('-> PlainWidget', 1, true), plain.label)
    local direct = help("'direct-call'")
    lt.assertEquals(direct.parameters, { { label = 'name' } })
    assert(direct.label:find('-> DirectWidget', 1, true), direct.label)
    lt.assertEquals(#help('1)').parameters, 0)
    local defaultHelp = help('()\nlocal explicit')
    assert(defaultHelp.label:find('-> integer', 1, true), defaultHelp.label)
    hover('choose()', 'integer')
    local result, complete = scope.vm:getMainReturn(uri)
    assert(complete)
    lt.assertEquals(ls.vm.viewValue(result), 'integer')
    local file = document.file
    ls.file.setClientText(uri, text, file.clientVersion + 1)
    local errors = {}
    local wrongSize = false
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-param-mismatch' and diag.start == at("'wrong size'") - 1 then
            wrongSize = true
        end
        assert(diag.code ~= 'type-need-check-nil', text:sub(diag.start+1, diag.finish))
        if diag.code == 'missing-parameter' or diag.code == 'type-param-mismatch'
        or diag.code == 'redundant-parameter' then
            errors[diag.code] = (errors[diag.code] or 0) + 1
        end
    end
    file:removeByClient()
    assert(wrongSize)
    lt.assertEquals(errors, {
        ['missing-parameter'] = 1,
        ['type-param-mismatch'] = 4,
        ['redundant-parameter'] = 1,
    })
    for _, path in ipairs(paths) do
        scope.vm:publish(path, nil)
        root.uriSet[path] = nil
    end
    scope.roots = {}
end)

TEST_FRAME([[
---@class Handler
---@overload fun(owner: table, name: string): integer
local Handler = {}
---@class Action
---@operator call(table): boolean
local Action = {}
local host = {}
host.use = Handler
host.try = Action
host:use('ok')
host:use()
host:use(false)
host:use('ok', 333)
host.use(host,'ok')
host.use(42, 'ok')
host:try { flag = 1 }
host:try()
host.try({ })
---@param target table
---@param env table
---@param id integer
local function invoke(target, env, id) end
host.meta = setmetatable({}, { __call = invoke })
host:meta(1)
host:meta('bad')
host:meta()
host:meta(1, true)
host.meta(host, 1)
]], function (_, uri, scope)
    scope:buildRoots({})
    local dir = scope.roots[2].uri
    local tools <close> = test.openBuiltin(scope, dir / 'tools-lua.lua')
    local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
    local text = assert(scope:getDocument(uri)).text
    local found = {
        ['missing-parameter'] = {},
        ['redundant-parameter'] = {},
        ['type-param-mismatch'] = {},
    }
    for _, issue in ipairs(ls.feature.diagnostic(uri)) do
        local targets = found[issue.code]
        if targets then
            targets[#targets+1] = text:sub(issue.start+1, issue.finish)
        end
    end
    for code, expected in pairs {
        ['missing-parameter'] = { 'host:meta()', 'host:use()' },
        ['redundant-parameter'] = { '333', 'true', '{ flag = 1 }' },
        ['type-param-mismatch'] = { "'bad'", '42', 'false' },
    } do
        table.sort(found[code])
        lt.assertEquals(found[code], expected, code)
    end
end, {
    ['Lua.diagnostics.neededFileStatus'] = {
        ['missing-parameter'] = 'Any',
        ['redundant-parameter'] = 'Any',
        ['type-param-mismatch'] = 'Any',
    },
})
