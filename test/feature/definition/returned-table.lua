TEST_FRAME('', function (_, uri, scope)
    scope:buildRoots({})
    local root = scope.roots[1]
    local source = root.uri / 'factory.lua'
    root.uriSet[source] = true
    root.uriSet[uri] = true
    local text = [[
function MakeContainer()
    local obj = {}
    local alias = obj
    ---@param count integer
    ---@return string
    function obj.fetch(count) end
    return (alias)
end
]]
    local code = [[
local first = MakeContainer()
local second = MakeContainer()
first.fetch = nil
local value = second.fetch(false)
local deleted = first.fetch
]]
    local factory <close> = ls.file.setServerText(source, text)
    local user <close> = ls.file.setServerText(uri, code)
    assert(scope:awaitSnapshot(source))
    assert(scope:awaitSnapshot(uri))
    local function verify(returnType) ---@async
        local offset = assert(code:find('fetch(false)', 1, true))
        local hover = assert(ls.feature.hover(uri, assert(code:find('value', 1, true)))).value
        assert(hover:find('value: ' .. returnType, 1, true), hover)
        local definitions = ls.feature.definition(uri, offset)
        lt.assertEquals(#definitions, 1)
        lt.assertEquals(definitions[1].uri, source)
        lt.assertEquals(definitions[1].range[1], assert(text:find('fetch(count)', 1, true)) - 1)
        local function contains(pos) ---@async
            for _, item in ipairs(ls.feature.completion(uri, pos)) do
                if item.label:match('^[%w_]+') == 'fetch' then return true end
            end
            return false
        end
        lt.assertEquals(contains(offset), true)
        lt.assertEquals(contains(assert(code:find('first.fetch\n', 1, true)) + 6), false)
        local errors = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code:find('^type%-') then
                errors[diag.start+1] = diag.code .. '/' .. code:sub(diag.start+1, diag.finish)
            end
        end
        lt.assertEquals(errors, {
            [code:find('false', 1, true)] = 'type-param-mismatch/false',
            [assert(code:find('first.fetch\n', 1, true)) + 6] = 'type-undefined-field/fetch',
        })
    end
    verify('string')
    text = '\n' .. text:gsub('return string', 'return boolean')
    factory:setServerText(text)
    assert(scope:awaitSnapshot(source))
    verify('boolean')
    for _, expression in ipairs { 'tree.leaf', 'alias' } do
        text = [[
function MakeContainer()
    local tree = { leaf = { tag = 1 } }
    local alias = tree.leaf
    ---@param count integer
    ---@return number
    function tree.leaf.fetch(count) end
    return ]] .. expression .. '\nend\n'
        factory:setServerText(text)
        assert(scope:awaitSnapshot(source))
        verify('number')
    end
    root.uriSet[source] = nil
    root.uriSet[uri] = nil
    scope.vm:publish(source, nil)
end)

TEST_FRAME('', function (_, uri, scope)
    scope:buildRoots({})
    local root = scope.roots[1]
    local source = root.uri / 'nested.lua'
    root.uriSet[source] = true
    root.uriSet[uri] = true
    local text = [[
function BuildTree()
    local leaf = {}
    ---@param count integer
    ---@return string
    function leaf:lookup(count) end
    return { rows = { leaf } }
end
]]
    local code = [[
local function forward() return BuildTree() end
local a = BuildTree()
local b = forward()
a.rows[1].lookup = nil
local result = b.rows[1]:lookup(false)
local removed = a.rows[1].lookup
]]
    local factory <close> = ls.file.setServerText(source, text)
    local user <close> = ls.file.setServerText(uri, code)
    assert(scope:awaitSnapshot(source))
    assert(scope:awaitSnapshot(uri))
    local function verify(expected) ---@async
        local hover = assert(ls.feature.hover(uri, assert(code:find('result', 1, true)))).value
        assert(hover:find('result: ' .. expected, 1, true), hover)
        local offset = assert(code:find('lookup(false)', 1, true))
        local definitions = ls.feature.definition(uri, offset)
        lt.assertEquals(#definitions, 1)
        lt.assertEquals(definitions[1].uri, source)
        lt.assertEquals(definitions[1].range[1], assert(text:find('lookup(count)', 1, true)) - 1)
        local count = 0
        for _, item in ipairs(ls.feature.completion(uri, offset)) do
            if item.label:match('^[%w_]+') == 'lookup' then count = count + 1 end
        end
        lt.assertEquals(count, 1)
        local errors = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code:find('^type%-') then
                errors[diag.code] = code:sub(diag.start+1, diag.finish)
            end
        end
        lt.assertEquals(errors, { ['type-param-mismatch'] = 'false', ['type-undefined-field'] = 'lookup' })
    end
    verify('string')
    text = '\n' .. text:gsub('return string', 'return integer')
    factory:setServerText(text)
    assert(scope:awaitSnapshot(source))
    verify('integer')
    root.uriSet[source] = nil
    root.uriSet[uri] = nil
    scope.vm:publish(source, nil)
end)

TEST_FRAME([[
local function pick(active)
    local rows = {}
    rows[#rows + 1] = { threshold = 1, title = 'first' }
    local selected
    if active then selected = rows[1] end
    return true, selected
end
local ok, item = pick(enabled)
local count = item and item.threshold
]], function (_, uri, scope)
    local code = assert(scope:getDocument(uri)).text
    local offset = assert(code:find('threshold\n', 1, true))
    local definition = ls.feature.definition(uri, offset)
    lt.assertEquals(#definition, 1)
    lt.assertEquals(definition[1].range[1], assert(code:find('threshold =', 1, true)) - 1)
    local names = {}
    for _, item in ipairs(ls.feature.completion(uri, offset)) do
        names[item.label:match('^[%w_]+')] = true
    end
    assert(names.threshold and names.title)
    assert(not names.__class__ and not names.fields and not names.inferredFields)
    local hover = assert(ls.feature.hover(uri, offset)).value
    assert(hover:find('threshold: integer', 1, true), hover)
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(diag.code ~= 'type-undefined-field')
    end
end)
