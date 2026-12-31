local socket = require 'bee.socket'
local thread = require 'bee.thread'
local time = require 'bee.time'

local deadline = time.monotonic() + 5000
local function pause()
    assert(time.monotonic() < deadline, 'socket timeout')
    thread.sleep(2)
end

local peer
repeat
    peer = assert(socket.create 'unix')
    if peer:connect(arg[1]) == nil then
        peer:close()
        peer = nil
        pause()
    end
until peer

local connection = assert(peer)
local function write(message)
    local data = 'Content-Length: ' .. #message .. '\r\n\r\n' .. message
    while #data > 0 do
        local sent = connection:send(data)
        ---@cast sent integer|false|nil
        assert(sent ~= nil)
        data = data:sub((sent or 0) + 1)
        pause()
    end
end

local received = ''
local function waitFor(pattern)
    while not received:find(pattern, 1, true) do
        local data = connection:recv(65536)
        assert(data ~= nil)
        received = received .. (data or '')
        pause()
    end
end

write [[{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}]]
waitFor('"serverInfo"')
write [[{"jsonrpc":"2.0","method":"initialized","params":{}}]]
write [[{"jsonrpc":"2.0","id":2,"method":"shutdown"}]]
waitFor('"id":2')
if arg[2] == 'exit' then
    write [[{"jsonrpc":"2.0","method":"exit"}]]
end
connection:close()
