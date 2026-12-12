---@class LuaLS.Tracy
---@field zone fun(name: string): table
---@field message fun(text: string)

--- 仅供开发启动时调用。DLL 缺失时仍可正常启动服务。
---@param root string
---@return LuaLS.Tracy?
return function (root)
    local open, err = package.loadlib(root .. '/bin/luatracy.dll', 'luaopen_luatracy')
    if not open then
        log.warn('Tracy unavailable: ' .. tostring(err))
        return nil
    end
    local ok, api = pcall(open)
    if not ok then
        log.warn('Tracy unavailable: ' .. tostring(api))
        return nil
    end
    -- 只在同步段使用 zone。跨协程挂起的等待用消息标记，不能嵌套到其他请求。
    local close = setmetatable({}, { __close = api.ZoneEnd })
    return {
        zone = function (name)
            api.ZoneBeginN(name)
            return close
        end,
        message = api.Message,
    }
end
