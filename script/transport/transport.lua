local jsonrpc = require 'transport.jsonrpc'

---@alias Transport.Stream { read: async fun(self: table, size: 'L'|integer): string?, write: fun(self: table, data: string) }

---@class Transport
---@field io Transport.Stdio|Transport.Socket|Transport.Stream
local M = Class 'Transport'

M.requestID = 0

function M:__init()
    self.requestMap = {}
    ---@type table<integer|string, Task>
    self.pendingMap = {}
    ---@type table<Task, true>
    self.clientCanceled = ls.util.weakKTable()
    ---@type table<Task, table>
    self.serverCancelData = ls.util.weakKTable()
end

--- 按客户端的 $/cancelRequest 取消等待中的请求。
---@param id integer|string
function M:cancelByClient(id)
    local task = self.pendingMap[id]
    if not task then
        return
    end
    self.clientCanceled[task] = true
    task:cancel()
end

--- 声明请求可由服务端取消，服务端取消时以 ServerCancelled 携带 data 响应。
---@param task Task
---@param data table
function M:allowServerCancel(task, data)
    self.serverCancelData[task] = data
end

function M:write(data)
    if ls.args.TRACE_RPC then
        log.info('RPC >>>', ls.inspect(data))
    end
    self.io:write(jsonrpc.encode(data))
end

---@param method string
---@param params? table
function M:notify(method, params)
    self:write {
        method = method,
        params = params,
    }
end

---@param method string
---@param params? table
---@param callback function
function M:request(method, params, callback)
    self.requestID = self.requestID + 1
    local data = {
        id = self.requestID,
        method = method,
        params = params,
    }
    self:write(data)
    self.requestMap[self.requestID] = {
        request  = data,
        callback = callback,
    }
end

---@async
---@param method string
---@param params? table
---@return any
function M:awaitRequest(method, params)
    return ls.await.yield(function (resume)
        self:request(method, params, resume)
    end)
end

--- 撤销断连或关闭时等待中的请求，保留正在处理的 shutdown 响应。
---@param except? Task
function M:cancelPending(except)
    for _, task in pairs(self.pendingMap) do
        if task ~= except then
            task:cancel(ls.task.CLOSED)
        end
    end
    local requests = self.requestMap
    self.requestMap = {}
    for _, request in pairs(requests) do
        request.callback(nil, { code = ls.spec.ErrorCodes.RequestCancelled, message = 'Transport closed.' })
    end
end

---@async
---@return string?
function M:readContent()
    if self.io.readContent then
        return self.io:readContent()
    end
    return jsonrpc.readContent(function (size)
        return self.io:read(size)
    end)
end

---@async
---@return Task?
---@return integer?
function M:next()
    while true do
        local data, failure = jsonrpc.decodeContent(self:readContent())
        if failure then
            self:write { id = ls.json.null, error = failure }
            goto continue
        end
        if not data then
            return nil, nil
        end
        ---@cast data -?
        if ls.args.TRACE_RPC then
            log.info('RPC <<<', ls.inspect(data))
        end
        if type(data.method) == 'string' then
            local id = data.id
            -- request or notification

            local function handlePending()
                if not id then
                    return false
                end
                if not self.pendingMap[id] then
                    return false
                end
                self.pendingMap[id] = nil
                return true
            end

            local task
            task = ls.task.create(data)
                : onResolved(function (result)
                    if not handlePending() then
                        return
                    end
                    if result == nil then
                        result = ls.json.null
                    end
                    self:write {
                        id     = id,
                        result = result,
                    }
                end)
                : onRejected(function (err)
                    if not handlePending() then
                        return
                    end

                    local function pushError(code, message, errData)
                        self:write {
                            id    = id,
                            error = {
                                code    = code,
                                message = message,
                                data    = errData,
                            },
                        }
                    end
                    if err == ls.task.REJECT_CLOSED then
                        pushError(ls.spec.ErrorCodes.InternalError, 'Method `{method}` forgot response.' % data)
                        return
                    end
                    if err == ls.task.REJECT_CANCELED then
                        local serverCancelData = not self.clientCanceled[task] and self.serverCancelData[task]
                        if serverCancelData then
                            pushError(ls.spec.ErrorCodes.ServerCancelled, 'Request `{method}` was cancelled by server.' % data, serverCancelData)
                            return
                        end
                        pushError(ls.spec.ErrorCodes.RequestCancelled, 'Request `{method}` was cancelled.' % data)
                        return
                    end
                    if type(err) == 'table' then
                        xpcall(function ()
                            pushError(err.code, err.message, err.data)
                        end, function (...)
                            local msg = log.error(...)
                            pushError(ls.spec.ErrorCodes.InternalError, msg)
                        end)
                        return
                    end
                    pushError(ls.spec.ErrorCodes.InternalError, ls.inspect(err))
                end)

            if data.id then
                self.pendingMap[data.id] = task
            end
            return task, data.id
        end
        if data.id then
            ---@cast data LSP.ResponseMessage
            local request = self.requestMap[data.id]
            if not request then
                goto continue
            end
            self.requestMap[data.id] = nil
            request.callback(data.result, data.error)
            if data.error then
                log.warn(data.error.code, data.error.message)
            end
        end
        ::continue::
    end
end

---@async
---@return (async fun(): Task?), nil, nil, fun(err?: string)
function M:listen()
    ---@async
    local function nextTask()
        return self:next()
    end
    return nextTask, nil, nil, function ()
        self:cancelPending()
    end
end

function M:useStdio()
    self.io = require 'transport.stdio'.create()
end

---@class Transport.API
local API = {}

function API.create()
    return New 'Transport' ()
end

return API
