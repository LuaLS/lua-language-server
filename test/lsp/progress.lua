require 'language-server'

local previous = ls.server
local restore <close> = ls.gc.node(function ()
    ls.server = previous
end)

local sent = {}
local values = {}
local response
local client = {
    capabilities = { window = {} },
    request = function (_, method, params, callback)
        assert(method == 'window/workDoneProgress/create')
        sent[#sent+1] = params.token
        response = callback
        return true
    end,
    notify = function (_, method, params)
        assert(method == '$/progress')
        sent[#sent+1] = params.value.kind
        values[#values+1] = params.value
        return true
    end,
}
ls.server = { client = client } --[[@as LanguageServer]]

local disabled <close> = ls.progress.create(nil, 'disabled', 0)
disabled:setMessage('test')
assert(#sent == 0)

client.capabilities.window.workDoneProgress = true
local failed <close> = ls.progress.create(nil, 'failed', 0)
failed:setMessage('test')
assert(#sent == 1)
response(nil, { code = -32601 })
assert(failed:isRemoved() and #sent == 1)

local late <close> = ls.progress.create(nil, 'late', 0)
late:setMessage('test')
late:remove()
response(nil)
assert(#sent == 2)

local progress <close> = ls.progress.create(nil, 'ok', 0)
progress:setMessage('first')
progress:setMessage('second')
assert(#sent == 3)
response(nil)
assert(sent[4] == 'begin')
progress:remove()
progress:remove()
assert(#sent == 5 and sent[5] == 'end')

local task <close> = ls.task.create { params = { workDoneToken = 'client' } }
local linked <close> = ls.progress.request(task, nil, 'linked', 1)
assert(sent[6] == 'begin')
ls.progress.cancel('client')
assert(task.resolved and linked:isRemoved() and sent[7] == 'end')

local count <close> = ls.progress.create(nil, 'files', 0)
count:setCount(0, 3)
count:setCount(1, 3)
response(nil)
lt.assertEquals(values[#values].message, '1/3')
lt.assertEquals(values[#values].percentage, 33)
count:setCount(3, 3)
lt.assertEquals(values[#values].kind, 'report')
lt.assertEquals(values[#values].message, '3/3')
lt.assertEquals(values[#values].percentage, 100)

local before = #sent
local fast <close> = ls.task.create { params = { workDoneToken = 'fast' } }
local quick = ls.progress.slow(fast, test.fileUri, 'fast')
quick:remove()
lt.assertEquals(#sent, before)
local slow <close> = ls.task.create { params = { workDoneToken = 'slow' } }
local delayed <close> = ls.progress.slow(slow, test.fileUri, 'slow')
lt.assertEquals(#sent, before)
do
    local time = require 'bee.time'
    local clock = time.monotonic
    local restoreClock <close> = function () time.monotonic = clock end
    time.monotonic = function () return clock() + 501 end
    delayed:update()
end
lt.assertEquals(sent[before + 1], 'begin')
ls.progress.cancel('slow')
assert(slow.resolved and delayed:isRemoved())
lt.assertEquals(sent[before + 2], 'end')
