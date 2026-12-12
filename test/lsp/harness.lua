require 'config'
require 'scope'
require 'feature'
require 'language-server.capability'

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
    server = server or {
        positionEncoding = encoding,
        client = { capabilities = {} },
    }
    ---@cast server LanguageServer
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
