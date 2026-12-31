local socket = require 'bee.socket'
local select = require 'bee.select'
local time = require 'bee.time'
local registry = require 'service.registry'
local encode = require 'transport.encode'

local M = {}

local function decode(line)
    local ok, data = pcall(ls.json.decode, line)
    if ok and type(data) == 'table' then
        return data
    end
    return nil
end

--- 向单个会话发送请求，读取逐行事件直至最终结果。
---@param root string
---@param id integer
---@param request table
---@param emit? fun(event: table)
---@param timeout? integer
---@return table?
---@return string?
function M.request(root, id, request, emit, timeout)
    local fd <close> = socket.create('unix')
    if not fd or fd:connect(registry.address(root, id)) == nil then
        return nil, 'Session is not available: #' .. id
    end
    local wait <close> = select.create()
    local data = encode(request) .. '\n'
    local limit = timeout or 600000
    local deadline = time.monotonic() + limit
    local parts = {}
    wait:event_add(fd, select.SELECT_WRITE)
    while time.monotonic() < deadline do
        for _ in wait:wait(math.max(0, deadline - time.monotonic())) do
            if data then
                local n = fd:send(data)
                ---@cast n integer|false|nil
                if n == nil then return nil, 'Session disconnected.' end
                if n == #data then
                    wait:event_mod(fd, select.SELECT_READ)
                    data = nil
                elseif n then
                    data = data:sub(n + 1)
                end
            else
                local block = fd:recv(65536)
                if block == nil or block == '' then return nil, 'Session disconnected.' end
                if type(block) == 'string' then
                    deadline = time.monotonic() + limit
                    local pos = 1
                    while pos <= #block do
                        local nl = block:find('\n', pos, true)
                        parts[#parts+1] = block:sub(pos, nl and nl - 1 or -1)
                        if not nl then break end
                        local event = decode(table.concat(parts))
                        if not event then return nil, 'Invalid session response.' end
                        if event.type == 'result' then return event.data, event.error end
                        if emit then emit(event) end
                        parts = {}
                        pos = nl + 1
                    end
                end
            end
        end
    end
    return nil, 'Timed out waiting for session #' .. id
end

---@param fd bee.socket.fd
---@param dispatch async fun(request: table, emit: function): (table?, string?)
local function accept(fd, dispatch)
    local input = ''
    local queue, head, tail = {}, 1, 0
    local done = false
    local function close()
        if fd then
            ls.eventLoop.unwatch(fd)
            fd:close()
            fd = nil
        end
    end
    local timeout = ls.timer.wait(10, close)
    local function flush()
        while fd and head <= tail do
            local chunk = queue[head]
            local sent = fd:send(chunk)
            ---@cast sent integer|false|nil
            if sent == nil then return close() end
            if not sent or sent < #chunk then
                if sent then queue[head] = chunk:sub(sent + 1) end
                ls.eventLoop.modify(fd, select.SELECT_WRITE)
                return
            end
            queue[head] = nil
            head = head + 1
        end
        if done then
            close()
        elseif fd then
            ls.eventLoop.modify(fd, select.SELECT_READ)
        end
    end
    local function emit(event)
        if not fd then return end
        tail = tail + 1
        queue[tail] = encode(event) .. '\n'
        if head == tail then flush() end
    end
    local function onReady(mask)
        if not fd then return end
        if mask & select.SELECT_WRITE ~= 0 then return flush() end
        local data = fd:recv(65536)
        if data == nil or data == '' or not input then return close() end
        if not data then return end
        input = input .. data
        if #input > 1048576 then return close() end
        local nl = input:find('\n', 1, true)
        if not nl then return end
        timeout:remove()
        local request = decode(input:sub(1, nl - 1))
        input = nil
        if not request then return close() end
        ls.await.call(function () ---@async
            local ok, result, reason = xpcall(dispatch, debug.traceback, request, emit)
            if not ok then
                log.error(result)
                result, reason = nil, 'Session request failed.'
            end
            done = true
            emit { type = 'result', data = result, error = reason }
        end)
        return nil
    end
    ls.eventLoop.watch(fd, onReady)
end

--- 接受本用户会话目录内的短命令连接。
---@param path string
---@param dispatch async fun(request: table, emit: function): (table?, string?)
---@return function? close
---@return string? reason
function M.listen(path, dispatch)
    local fd = socket.create('unix')
    if not fd or not fd:bind(path) or not fd:listen(64) then
        if fd then fd:close() end
        return nil, 'Cannot listen on ' .. path
    end
    ls.eventLoop.watch(fd, function ()
        for _ = 1, 16 do
            local peer = fd:accept()
            if not peer or peer == true then break end
            accept(peer, dispatch)
        end
    end)
    return function ()
        ls.eventLoop.unwatch(fd)
        fd:close()
        require 'bee.filesystem'.remove(path)
    end
end

return M
