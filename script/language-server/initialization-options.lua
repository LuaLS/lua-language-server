--- 仅当客户端的初始化选项是表时读取 LuaLS 的扩展设置。
---@param params? LSP.InitializeParams
---@return table?
return function (params)
    local options = params?.initializationOptions
    if type(options) == 'table' then return options end
end
