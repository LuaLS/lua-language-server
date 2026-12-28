local config = { ['Lua.runtime.environment'] = 'Sandbox' }

TEST_FRAME([[
---@class Sandbox
---@field <!publish!> fun(name: string)
<?publish?>('valid')
publish(42)
_ENV.publish(42)
missing()
do
    local _ENV = { publish = function() end }
    publish()
end
]], function (marks, uri)
    local read = marks['?'][1][1]
    local codes = {}
    for _, d in ipairs(ls.feature.diagnostic(uri)) do
        if d.code ~= 'unused-local' then
            codes[#codes+1] = d.code
        end
    end
    table.sort(codes)
    lt.assertEquals(codes, { 'type-param-mismatch', 'type-param-mismatch', 'undefined-env-child' })
    local hover = assert(ls.feature.hover(uri, read))
    assert(hover.value:find('string', 1, true), hover.value)
    assert(hover.value:find('_ENV.publish', 1, true), hover.value)
    local definitions = ls.feature.definition(uri, read)
    lt.assertEquals(#definitions, 1)
    lt.assertEquals(definitions[1].range[1], marks['!'][1][1])
end, config)

TEST_FRAME([[
---@class ExplicitEnv
---@field publish fun(name: string)
---@type ExplicitEnv
local _ENV = ...
local function nested()
    publish(123)
end
nested()
]], function (_, uri)
    local codes = {}
    for _, d in ipairs(ls.feature.diagnostic(uri)) do
        if d.code == 'type-param-mismatch' then codes[#codes+1] = d.code end
    end
    lt.assertEquals(codes, { 'type-param-mismatch' })
end)

TEST_FRAME([[
---@class Sandbox
---@field publish fun(name: string)
<?publish?>('ok')
<?_ENV?>.<?publish?>('ok')
]], function (marks, uri, scope)
    local tokens = marks['?']
    local refs = ls.feature.references(uri, tokens[2][1], true)
    lt.assertEquals(#refs, 1)
    lt.assertEquals(refs[1].range[1], tokens[2][1])
    local ast = assert(scope.vm:getCurrentSnapshot(uri))
    local document = assert(scope.documents[uri])
    for _, mark in ipairs(tokens) do
        local target = assert(ls.feature.rename.target(scope, ast, document.text, mark[1]))
        local task <close> = ls.task.create()
        assert(not ls.feature.rename.locations(scope, uri, target, 'renamed', task))
    end
end, config)

TEST_FRAME('run()', function (_, uri)
    local diagnostics = ls.feature.diagnostic(uri)
    lt.assertEquals(#diagnostics, 1)
    lt.assertEquals(diagnostics[1].code, 'cats-undefined-name')
    assert(diagnostics[1].message:find('Sandbox', 1, true))
end, config)

TEST_FRAME([[
---@alias Sandbox { publish: fun(name: string) }
local function nested()
    publish(123)
end
nested()
]], function (_, uri)
    local diagnostics = ls.feature.diagnostic(uri)
    lt.assertEquals(#diagnostics, 1)
    lt.assertEquals(diagnostics[1].code, 'type-param-mismatch')
end, config)

TEST_FRAME([[
---@class Sandbox
---@field publish fun(name: string)
publish(123)
_ENV.publish(123)
_ENV = { publish = function(x) end }
publish(123)
_ENV.publish(123)
]], function (_, uri)
    local mismatches = 0
    for _, d in ipairs(ls.feature.diagnostic(uri)) do
        if d.code == 'type-param-mismatch' then mismatches = mismatches + 1 end
    end
    lt.assertEquals(mismatches, 2)
end, config)

for _, word in ipairs { 'pub', '' } do
    TEST_FRAME([[
---@class Sandbox
---@field publish fun(name: string)
---@field public_key string
---@field ['pub-invalid'] string
local public_key = 1
local value = ]] .. word .. '<??>', function (marks, uri)
        local found = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            if item.label:match('^publish') then found.publish = true end
            assert(item.label ~= 'pub-invalid')
            assert(item.label ~= 'print')
        end
        assert(found.publish, word)
    end, config)
end
