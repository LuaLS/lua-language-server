local channel = require 'bee.channel'
local thread = require 'bee.thread'
local M = {}

local attempts = 3

--- 创建线程通道，仅在底层报重名但未登记通道时重试。
---@param name string
---@return bee.channel.box?
---@return string?
function M.create(name)
    for attempt = 1, attempts do
        local ok, result = pcall(channel.create, name)
        if ok then return result end
        local message = tostring(result)
        local duplicate = "Duplicate channel '{}'" % { name }
        if message:sub(-#duplicate) ~= duplicate or channel.query(name) then
            return nil, message
        end
        if attempt < attempts then
            thread.sleep(1)
        end
    end
    return nil, "Cannot create notification event for channel '{}' after {} attempts" % { name, attempts }
end

--- 为同一工作线程建立请求和响应通道，失败时撤回本次创建的通道。
---@param name string
---@return bee.channel.box?
---@return bee.channel.box?
---@return string?
function M.openWorker(name)
    local requestName = name .. '-request'
    log.info('Create channel: {}' % { requestName })
    local request, requestError = M.create(requestName)
    if not request then return nil, nil, requestError end
    local responseName = name .. '-response'
    log.info('Create channel: {}' % { responseName })
    local response, responseError = M.create(responseName)
    if not response then
        channel.destroy(requestName)
        return nil, nil, responseError
    end
    return request, response
end

return M
