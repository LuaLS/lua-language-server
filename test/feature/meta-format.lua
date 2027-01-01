TEST_FRAME([=[
local function run(...)
    printf('%s = \x25s', 'x')
    printf('%% %d %s', 1, ...)
    printf('%% %d', 1)
end
return run
]=], function (_, uri, scope)
    local rules = assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/format.lua'))
    local library = scope.uri / 'check-format.lua'
    local source = rules .. '\n---@tag Lua.Format ftm\nfunction printf(fmt, ...) end'
    local file <close> = ls.file.setServerText(library, source)
    assert(scope:awaitSnapshot(library))
    ---@async
    local function check(target, code, spelling)
        local document = assert(scope:getDocument(target))
        local count = 0
        for _, diag in ipairs(ls.feature.diagnostic(target)) do
            if diag.code == 'type-invalid-format' or diag.code == 'cats-invalid-format-tag' or diag.code == 'metaprogram' then
                lt.assertEquals(diag.code, code, diag.message)
                lt.assertEquals(document.text:sub(diag.start+1, diag.finish), spelling)
                count = count + 1
            end
        end
        lt.assertEquals(count, code and 1 or 0)
    end
    check(library, 'cats-invalid-format-tag', 'ftm')
    check(uri)
    file:setServerText(source:gsub('ftm', 'fmt'))
    assert(scope:awaitSnapshot(library))
    check(library)
    check(uri, 'type-invalid-format', '\\x25s')
    scope.vm:publish(library, nil)
end)

for _, version in ipairs { 'Lua 5.1', 'Lua 5.2', 'Lua 5.3', 'Lua 5.4', 'Lua 5.5', 'LuaJIT' } do
    local jit = version == 'LuaJIT'
    local strict = not jit and version >= 'Lua 5.3'
    local function marked(condition, code)
        if condition then return '<?' .. code .. '?>' end
        return code
    end
    TEST_FRAME([=[
local function pair() return 'label', false end
local function explicit() return 1, nil end
local function none() end
local function position()
    local line = 1
    while true do
        if finished() then return line, line + 1 end
        line = line + 1
    end
end
local function single() return 1 end
---@type integer|boolean
local mixed
---@type boolean|table
local invalid
---@type any
local unknown
---@type '%s%d'|'%s'
local alternate
local function run(fmt, ...)
    string.format('%% %d', <?false?>)
    string.format('%+08.2f', <?{}?>)
    string.format('%c %i', <?nil?>, <?'text'?>)
    string.format('%u', <?invalid?>)
    string.format('%d %x %f %c', '42', '0x10', '3.50', 65.0)
    string.format('%d', '1.00000001')
    string.format('%d', 1.0)
    string.format('%s', 'text', 'extra')
    string.format('%o%d%e', mixed, unknown, ...)
    string.format('%% %d', 42, false)
    string.format('%s%d', <?pair()?>)
    string.format('%d%d', position())
    string.format('%d%s', position(), 'x')
    string.format('%d%s', <?none()?>, 'x')
    string.format('%d%d', <?explicit()?>)
    string.format('%d<?%%f?>', single())
    string.format(']=] .. ('a'):rep(4097) .. [=[<?%%d?>')
    string.format('%d%f', <?false?>, ...)
    string.format(fmt, false)
    string.format(alternate, 1)
    string.format('%s', ]=] .. marked(version == 'Lua 5.1', 'false') .. [=[)
    string.format('%q', ]=] .. marked(not strict and not jit, 'true') .. [=[)
    string.format('%q', ]=] .. marked(not jit, '{}') .. [=[)
    string.format('%d', ]=] .. marked(strict, '1.5') .. [=[)
    string.format('%X', ]=] .. marked(strict, "'1.5'") .. [=[)
    string.format('%f', 1.5)
    string.format('%g', ]=] .. marked(not jit, "'0b101'") .. [=[)
    string.format('%g', <?'0b12'?>)
    string.format('%e', ]=] .. marked(version ~= 'Lua 5.1', "'1\\0x'") .. [=[)
    string.format('%g', ]=] .. marked(version ~= 'Lua 5.1' and not jit, "'-Inf'") .. [=[)
    string.format('%g', ]=] .. marked(version ~= 'Lua 5.1', "'nan(123)'") .. [=[)
    string.format('%e', <?'information'?>)
    string.format('%e', <?'x,y'?>)
    string.format('%e', '1,2')
    string.format('%q', ]=] .. marked(not strict and not jit, 'nil') .. [=[)
    string.format('%s', ]=] .. marked(version == 'Lua 5.1', '{}') .. [=[)
    string.format('%s%q', 'test', 42)
    local template = '%s %g'
    template:format('text', <?false?>)
end
local show = string.format
show('%E', <?'abc'?>)
---@tag Lua.Format fmt
local function log(level, fmt, ...) end
log('debug', '%% %d', <?false?>)
---@tag $Format fmt
---@tag MyLib.Format fmt
---@tag Format fmt
local function customLog(fmt, ...) end
customLog('%d', false)
local string = { format = function() end }
string.format('%i', false)
]=], function (marks, uri, scope)
        scope:buildRoots({})
        local dir = scope.roots[2].uri
        local strings <close> = test.openBuiltin(scope, dir / 'string.lua')
        local format <close> = test.openBuiltin(scope, dir / 'format.lua')
        local actual = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'type-invalid-format' then
                actual[#actual+1] = { diag.start, diag.finish }
            end
            assert(diag.code ~= 'metaprogram' and diag.code ~= 'cats-invalid-format-tag', diag.message)
        end
        lt.assertEquals(actual, marks['?'], version)
        scope.roots = {}
    end, {
        ['Lua.runtime.version'] = version,
        ['Lua.runtime.builtin'] = { ['string.pack'] = 'disable' },
    })
end

for _, version in ipairs { 'Lua 5.3', 'Lua 5.4', 'Lua 5.5' } do
    TEST_FRAME([=[
local function single() return 1 end
local tooLong = ']=] .. ('x'):rep(256) .. [=['
---@type integer|boolean
local mixed
---@type any
local unknown
local function example(fmt, n, ...)
    local id = string.match('12', '(%d+)')
    string.lower(<!id!>)
    if id then
        ---@type string
        local text = id
        string.pack('z', id)
        string.format('%s', id)
        string.format('%d', id)
        string.lower(id)
        string.lower(text .. id)
    end
    string.pack('bBI2fd', '-128', 255.0, '65535', '3.14', 7)
    string.pack('c0c4z', '', 123, 42, false)
    string.pack('< !4xXi4B XxXs2>', 255)
    string.pack('!3c2B', 'x', 1)
    string.pack('J I4', -1, -1)
    string.pack('B', '0x100000001')
    string.pack('i', '1.00000001')
    string.pack('s1', ']=] .. ('x'):rep(255) .. [=[')
    string.pack('!2i3', 42)
    string.pack('!4<?Xi3?>')
    string.pack('<?Xz?>')
    string.pack('I1', <?'0x100000100'?>)
    string.pack('i4', <?'4294967296'?>)
    string.pack('I4', <?4294967296?>)
    string.pack('B', 0x100000001)
    string.pack(']=] .. ('x'):rep(4097) .. [=[B')
    string.pack(']=] .. ('B'):rep(257) .. [=[')
    string.pack('B\0c', 1)
    string.pack(fmt, false)
    string.pack('iii', n, ...)
    string.pack('hI', n, n)
    string.pack('i', <?false?>)
    string.pack('d', <?nil?>)
    string.pack('z', <?{}?>)
    string.pack('i', <?'1.25'?>)
    string.pack('i', <?1.5?>)
    string.pack('f', <?'no'?>)
    string.pack('b', <?-129?>)
    string.pack('B', <?256?>)
    string.pack('I2', <?-1?>)
    string.pack('i2', <?32768?>)
    string.pack('c3', <?'甲a'?>)
    string.pack('c2', <?123?>)
    string.pack('z', <?'x\0'?>)
    string.pack('s1', <?tooLong?>)
    string.pack('B<?B?>', single())
    string.pack('B', mixed)
    string.pack('B', unknown)
    string.pack('c3', '甲')
    string.pack('c0', <?'x'?>)
    string.pack('xI2<?c4?>', 1)
    string.pack('<?c?>', 'abc')
    string.pack('<?i0?>', 0)
    string.pack('<?I17?>', 1)
    string.pack('<?Xc4?>')
    string.pack('!4<?i3?>', 1)
    string.pack('<?X?>')
    string.pack('<?\x3F?>')
    string.pack('BB', <?300?>, ...)
end
local function pair() return 1, 300 end
string.pack('BB', <?pair()?>)
local pack = string.pack
pack('B', <?-1?>)
---@tag Lua.Pack encoding
local function write(buffer, encoding, ...) end
write({}, 'B', <?256?>)
---@tag $Pack encoding
---@tag MyLib.Pack encoding
---@tag Pack encoding
local function customWrite(encoding, ...) end
customWrite('B', 256)
local string = { pack = function() end }
string.pack('B', 999)
]=], function (marks, uri, scope)
        scope:buildRoots({})
        local meta = assert(scope.roots[2])
        local strings <close> = test.openBuiltin(scope, meta.uri / 'string.lua')
        local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
        local format <close> = test.openBuiltin(scope, meta.uri / 'format.lua')
        local actual, parameters = {}, {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'type-invalid-format' then
                actual[#actual+1] = { diag.start, diag.finish }
            elseif diag.code == 'type-param-mismatch' then
                parameters[#parameters+1] = { diag.start, diag.finish }
            end
            assert(diag.code ~= 'metaprogram' and diag.code ~= 'type-assign-mismatch', diag.message)
        end
        lt.assertEquals(actual, marks['?'], version)
        lt.assertEquals(parameters, marks['!'], version)
        scope.roots = {}
    end, {
        ['Lua.runtime.version'] = version,
        ['Lua.runtime.builtin'] = version == 'Lua 5.4' and { ['string.unpack'] = 'disable' } or {},
        ['Lua.diagnostics.neededFileStatus'] = { ['type-param-mismatch'] = 'Any' },
    })
end
