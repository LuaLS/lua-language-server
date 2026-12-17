--- 多根工作区共享一个服务进程，初始化时只选择一次日志路径。
--- 优先使用工作区列表，兼容只提供 rootUri 或 rootPath 的旧客户端。
---@param params {workspaceFolders?: LSP.WorkspaceFolder[], rootUri?: Uri, rootPath?: string}
---@return string?
return function (params)
    local uri = params.workspaceFolders?[1]?.uri or params.rootUri
    if not uri and params.rootPath then
        uri = ls.uri.encode(params.rootPath)
    end
    if not uri or uri == '' then
        return nil
    end
    -- 与 v3 保持相同的常规文件名，并处理非文件 URI 及过长路径。
    local name = uri:gsub('[/:\\]+', '_'):gsub('[%c<>"|?*]', '_')
    if #name > 180 then
        local hash = 0
        for i = 1, #uri do
            hash = (hash * 31 + uri:byte(i)) & 0xFFFFFFFF
        end
        name = name:sub(1, 160) .. ('_%08x'):format(hash)
    end
    return ls.env.LOG_PATH / (name .. '.log')
end
