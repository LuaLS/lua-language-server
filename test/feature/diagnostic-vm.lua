---@diagnostic disable: await-in-sync

---@param script string
---@param expected string[]
local function expectDiagnostics(script, expected)
    script = script:gsub('\n$', '')
    local results = TEST_FRAME(script, function (catched, uri)
        local file = ls.file.get(uri)
        if file then
            ls.file.setClientText(uri, file.serverText, file.clientVersion + 1)
        end
        return ls.feature.diagnostic(uri)
    end)
    results = results or {}
    local details = {}
    for index, diag in ipairs(results) do
        details[index] = '{}: {}' % { diag.code, diag.message }
    end
    lt.assertEquals(#results, #expected, script .. '\n' .. table.concat(details, '\n'))
    for index, code in ipairs(expected) do
        lt.assertEquals(results[index].code, code, script)
    end
end

expectDiagnostics([[
break
]], { 'break-outside' })

expectDiagnostics([[
local _ =
]], { 'miss-exp' })

expectDiagnostics([[
local _ = "a\qb"
]], { 'err-esc' })

expectDiagnostics([[
if true then
    x = 1
]], { 'miss-end' })

expectDiagnostics([[
while true do
end
]], { 'empty-block' })

expectDiagnostics([[
repeat
until true
]], { 'empty-block' })

expectDiagnostics([[
for i = 1, 2 do
end
]], { 'empty-block' })

expectDiagnostics([[
if true then
else
end
]], { 'empty-block' })

expectDiagnostics([[
while true do
    ---@type number
end
]], { 'empty-block' })

expectDiagnostics([[
while true do
    ---@type number
    local x = 1
end
]], {})

expectDiagnostics('local x = 1 \n', { 'trailing-space' })

expectDiagnostics('local x = 1\n', {})

expectDiagnostics('-- comment \n', {})
