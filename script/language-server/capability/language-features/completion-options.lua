local M = {}
local method = 'textDocument/completion'
local registrationId = 'lua.completion'

---@param server LanguageServer
---@return boolean
function M.dynamic(server)
    return server.client.capabilities.textDocument?.completion?.dynamicRegistration == true
end

--- 动态注册是客户端级别的，合并所有工作区的单字符触发器。
---@param scopes? Scope[]
---@return LSP.CompletionOptions?
function M.options(scopes)
    local triggers, seen = {}, {}
    local function add(char)
        if char and utf8.len(char) == 1 and not seen[char] then
            seen[char] = true
            triggers[#triggers+1] = char
        end
    end
    for char in ('\t\n.:(\'"[,#*@|=-{ +?/'):gmatch('.') do
        add(char)
    end
    if scopes and #scopes > 0 then
        local enabled = false
        for _, scope in ipairs(scopes) do
            if scope.config:get(scope.uri, 'Lua.completion.enable') then
                enabled = true
                add(scope.config:get(scope.uri, 'Lua.completion.postfix'))
                add(scope.config:get(scope.uri, 'Lua.completion.requireSeparator'))
            end
        end
        if not enabled then
            return nil
        end
    end
    return {
        resolveProvider = true,
        completionItem = { labelDetailsSupport = true },
        triggerCharacters = triggers,
    }
end

--- 串行更新注册，等待客户端响应期间只保留最新的配置。
---@param server LanguageServer
function M.refresh(server)
    if not M.dynamic(server) or server.status ~= 'initialized' then
        return
    end
    server.pendingCompletionOptions = M.options(server.scopes)
    if server.updatingCompletion then
        return
    end
    server.updatingCompletion = true
    ---@async
    ls.await.call(function ()
        while server.status == 'initialized'
        and not ls.util.equal(server.completionOptions, server.pendingCompletionOptions) do
            if server.completionOptions then
                server.client:awaitRequest('client/unregisterCapability', {
                    unregisterations = { { id = registrationId, method = method } },
                })
                server.completionOptions = nil
            else
                local options = server.pendingCompletionOptions
                server.client:awaitRequest('client/registerCapability', {
                    registrations = { { id = registrationId, method = method, registerOptions = options } },
                })
                server.completionOptions = options
            end
        end
        server.updatingCompletion = false
    end)
end

return M
