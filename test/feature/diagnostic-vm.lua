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

expectDiagnostics([[
local function _()
    return
end
]], { 'redundant-return' })

expectDiagnostics([[
local function _()
    return 1
end
]], {})

expectDiagnostics([[
local function _()
    if true then
        return
    end
end
]], {})

expectDiagnostics([[
while true do
    break
    print('x')
end
]], { 'code-after-break' })

expectDiagnostics([[
while true do
    break
end
]], {})

expectDiagnostics([[
while true do
    if true then
        break
        print('x')
    end
end
]], { 'code-after-break' })

expectDiagnostics([[
---@diagnostic disable: unknown-rule-xyz
local x = 1
print(x)
]], { 'unknown-diag-code' })

expectDiagnostics([[
---@diagnostic disable: unused-local
local x = 1
]], {})

expectDiagnostics([[
---@diagnostic disable-next-line: missing-fields
local x = 1
print(x)
]], {})

expectDiagnostics([[
---@param x number
---@param x string
local function _(x)
end
]], { 'duplicate-doc-param' })

expectDiagnostics([[
---@param x number
---@return number
---@param x string
local function _(x)
end
]], { 'duplicate-doc-param' })

expectDiagnostics([[
---@param x number
local function f(x)
end

---@param x number
local function g(x)
end

f(1)
g(1)
]], {})
