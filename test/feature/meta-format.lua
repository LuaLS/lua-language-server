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
    local source = rules .. '\n---@tag $Format ftm\nfunction printf(fmt, ...) end'
    local file <close> = ls.file.setServerText(library, source)
    assert(scope:awaitSnapshot(library))
    ---@async
    local function check(target, code, spelling)
        local count = 0
        for _, diag in ipairs(ls.feature.diagnostic(target)) do
            if diag.code == 'type-invalid-format' or diag.code == 'doc-invalid-format-tag' or diag.code == 'metaprogram' then
                lt.assertEquals(diag.code, code, diag.message)
                lt.assertEquals(scope:getDocument(target).text:sub(diag.start+1, diag.finish), spelling)
                count = count + 1
            end
        end
        lt.assertEquals(count, code and 1 or 0)
    end
    check(library, 'doc-invalid-format-tag', 'ftm')
    check(uri)
    file:setServerText(source:gsub('ftm', 'fmt'))
    assert(scope:awaitSnapshot(library))
    check(library)
    check(uri, 'type-invalid-format', '\\x25s')
    scope.vm:publish(library, nil)
end)
