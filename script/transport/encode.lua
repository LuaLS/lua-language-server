local json = require 'tools.json'
local native = require 'luals.native'
local objectMt = getmetatable(json.createEmptyObject())

--- 编码协议消息，旧宿主和原生编码不支持的值沿用 Lua 编码规则。
---@param message table
---@return string
return function (message)
    return native.encodeJSON?(message, json.null, objectMt) or json.encode(message)
end
