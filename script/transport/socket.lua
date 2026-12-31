local socket = require 'bee.socket'
local fs = require 'bee.filesystem'
local select = require 'bee.select'

---@class Transport.Socket
---@field peer? bee.socket.fd
---@field resume? fun()
---@field buffer string
---@field output string[]
---@field first integer
---@field last integer
local M = {}
M.__index = M

---@param self Transport.Socket
local function wakeReader(self)
    local resume = self.resume
    self.resume = nil
    resume?()
end

--- 注销套接字，关闭连接并唤醒等待读取的协程。
function M:close()
    local peer = self.peer
    if not peer then return end
    self.peer = nil
    ls.eventLoop.unwatch(peer)
    peer:close()
    wakeReader(self)
end

---@param self Transport.Socket
local function flush(self)
    local peer = self.peer
    if not peer then return end
    while self.first <= self.last do
        local data = self.output[self.first]
        local n = peer:send(data)
        ---@cast n integer|false|nil
        if n == nil then
            self:close()
            return
        end
        if not n or n < #data then
            if n and n > 0 then
                self.output[self.first] = data:sub(n + 1)
            end
            ls.eventLoop.modify(peer, select.SELECT_READ | select.SELECT_WRITE)
            return
        end
        self.output[self.first] = nil
        self.first = self.first + 1
    end
    self.first, self.last = 1, 0
    ls.eventLoop.modify(peer, select.SELECT_READ)
end

--- 顺序写入协议帧，套接字可写时继续发送队列中的剩余数据。
---@param data string
function M:write(data)
    if not self.peer then return end
    self.last = self.last + 1
    self.output[self.last] = data
    if self.first == self.last then
        flush(self)
    end
end

---@param peer bee.socket.fd
---@return Transport.Socket
local function attach(peer)
    local self = setmetatable({ peer = peer, buffer = '', output = {}, first = 1, last = 0 }, M)
    ls.eventLoop.watch(peer, function (mask)
        if mask & select.SELECT_WRITE ~= 0 then flush(self) end
        if mask & select.SELECT_READ ~= 0 then wakeReader(self) end
    end)
    return self
end

---@async
---@param fd bee.socket.fd
---@param mask integer
---@param timeout? number
---@return boolean
local function waitReady(fd, mask, timeout)
    return ls.await.yield(function (resume)
        local timer
        if timeout then
            timer = ls.timer.wait(timeout, function ()
                ls.eventLoop.unwatch(fd)
                resume(false)
            end)
        end
        ls.eventLoop.watch(fd, function ()
            ls.eventLoop.unwatch(fd)
            timer?:remove()
            resume(true)
        end, mask)
    end)
end

--- 连接编辑器在本机监听的 TCP 端口。
---@async
---@param port integer
---@return Transport.Socket?
---@return string? reason
function M.connect(port)
    local peer, reason = socket.create('tcp')
    if peer then
        local connected
        connected, reason = peer:connect('127.0.0.1', port)
        if connected == false then
            if waitReady(peer, select.SELECT_WRITE, 5) then
                connected, reason = peer:status()
            else
                reason = 'connection timed out'
            end
        end
        if connected then
            return attach(peer)
        end
        peer:close()
    end
    return nil, 'Cannot connect to 127.0.0.1:{}: {}' % { port, reason }
end

--- 在日志目录的 unix 子目录接收单个本地客户端。
---@async
---@param id integer
---@return Transport.Socket?
---@return string? reason
function M.create(id)
    local dir = ls.env.LOG_PATH .. '/unix'
    fs.create_directories(fs.path(dir))
    local path = dir .. '/' .. tostring(id)
    local listener = socket.create('unix')
    if not listener or fs.exists(fs.path(path)) or not listener:bind(path) then
        listener?:close()
        return nil, 'Cannot bind local socket: ' .. path
    end
    local _ <close> = ls.util.defer(function ()
        listener:close()
        fs.remove(fs.path(path))
    end)
    if not listener:listen() then
        return nil, 'Cannot listen on local socket: ' .. path
    end
    log.info('Listening on local socket', path)
    while true do
        waitReady(listener, select.SELECT_READ)
        local peer, reason = listener:accept()
        if peer == nil then
            return nil, reason
        end
        if type(peer) ~= 'boolean' then
            return attach(peer)
        end
    end
end

---@async
---@param self Transport.Socket
---@return string?
local function receive(self)
    while self.peer do
        local data = self.peer:recv(65536)
        if data == nil or data == '' then
            self:close()
            return nil
        end
        if type(data) == 'string' then return data end
        ls.await.yield(function (resume)
            self.resume = resume
        end)
    end
    return nil
end

--- 按 JSON-RPC 的表头行或正文长度读取，保留同批收到的后续消息。
---@async
---@param size 'L' | integer
---@return string?
function M:read(size)
    local parts
    while self.peer do
        local data = self.buffer
        if data == '' then
            data = receive(self)
            if not data then return nil end
        end
        local count = type(size) == 'number' and size or data:find('\n', 1, true)
        if count and count <= #data then
            self.buffer = data:sub(count + 1)
            local tail = data:sub(1, count)
            if not parts then return tail end
            parts[#parts+1] = tail
            return table.concat(parts)
        end
        self.buffer = ''
        parts = parts or {}
        parts[#parts+1] = data
        if type(size) == 'number' then
            size = size - #data
        end
    end
    return nil
end

return M
