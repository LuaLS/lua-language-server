local socket = require 'bee.socket'
local fs = require 'bee.filesystem'

---@class Transport.Socket
---@field path string
local M = {}
M.__index = M

--- 在日志目录的 unix 子目录接收单个本地客户端。
---@param port integer
---@return Transport.Socket?
function M.create(port)
    local dir = ls.env.LOG_PATH .. '/unix'
    fs.create_directories(fs.path(dir))
    local path = dir .. '/' .. tostring(port)
    local listener = socket.create('unix')
    if not listener or not listener:bind(path) or not listener:listen() then
        listener?:close()
        log.error('Cannot listen on local socket', path)
        return nil
    end
    log.info('Listening on local socket', path)
    return setmetatable({ listener = listener, path = path, buffer = '', output = '' }, M)
end

--- 关闭连接并清理本次创建的本地套接字。
function M:close()
    self.peer?:close()
    self.listener?:close()
    self.peer = nil
    self.listener = nil
    if fs.exists(fs.path(self.path)) then
        fs.remove(fs.path(self.path))
    end
end

local function flush(self)
    while self.peer and #self.output > 0 do
        local n = self.peer:send(self.output)
        if n == nil then
            self:close()
            return
        end
        if not n or n == 0 then
            return
        end
        self.output = self.output:sub(n + 1)
    end
end

--- 写入完整协议帧，保留尚未发送的尾部。
---@param data string
function M:write(data)
    self.output = self.output .. data
    flush(self)
end

--- 按 JSON-RPC 的表头行或正文长度读取，等待期间让出主线程。
---@async
---@param size 'L' | integer
---@return string?
function M:read(size)
    while not self.peer and self.listener do
        self.peer = self.listener:accept()
        if not self.peer then
            ls.await.sleep(0.01)
        end
    end
    while self.peer do
        flush(self)
        if not self.peer then
            return nil
        end
        local count = type(size) == 'number' and size or self.buffer:find('\n', 1, true)
        if count and #self.buffer >= count then
            local data = self.buffer:sub(1, count)
            self.buffer = self.buffer:sub(count + 1)
            return data
        end
        local data = self.peer:recv(65536)
        if data == nil or data == '' then
            self:close()
            return nil
        elseif data then
            self.buffer = self.buffer .. data
        else
            ls.await.sleep(0.001)
        end
    end
    return nil
end

return M
