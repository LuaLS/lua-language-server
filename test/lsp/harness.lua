require 'config'
require 'scope'
require 'feature'
require 'language-server.capability'
local languageServer = require 'language-server.language-server'

local API = {}

--- 在当前进程直接调用已注册的 LSP handler，返回任务结果。
---@async
---@param method string
---@param params table
---@param encoding Encoder.Encoding
---@param server? LanguageServer
---@return any
function API.invoke(method, params, encoding, server)
    local registered = ls.capability.registered[method]
    assert(registered, '未注册 LSP 方法: ' .. method)
    if not server then
        server = languageServer.create()
        server.positionEncoding = encoding
        server.client.capabilities = {}
    end
    local task <close> = ls.task.create({ method = method, params = params })
    registered.callback(server, params, task)
    task:resolve(nil)
    local result, err = task:await()
    if err then
        error(err, 0)
    end
    return result
end

return API
