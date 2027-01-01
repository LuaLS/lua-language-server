---@class Capability
ls.capability = {}

---@class Capability.Options
---@field needInitialized?    boolean
---@field validAfterShutdown? boolean

---@type Capability.Options
ls.capability.defaultOptions = {
    needInitialized    = true,
    validAfterShutdown = false,
}

---@class LuaLS.ServerCapabilities: LSP.ServerCapabilities
---@field offsetEncoding? LSP.PositionEncodingKind
ls.capability.serverCapabilities = {}

---@type LSP.ServerCapabilities
ls.capability.registerCapability = setmetatable({}, {
    __newindex = function (t, k, v)
        ls.util.tableExtends(ls.capability.serverCapabilities, { [k] = v }, true)
    end
})

---@alias Capability.Callback async fun(server: LanguageServer, params: table, task: Task)

---@type table<string, { callback: Capability.Callback, options: Capability.Options }?>
ls.capability.registered = {}

---@param method string
---@param callback Capability.Callback
---@param options? Capability.Options
function ls.capability.register(method, callback, options)
    ls.capability.registered[method] = {
        callback = callback,
        options  = ls.util.tableDefault(options or {}, ls.capability.defaultOptions),
    }
end

---将文档请求的本地路径对齐到文件表中已登记的 URI。
---@param uri Uri
---@return Uri
function ls.capability.documentUri(uri)
    uri = ls.uri.normalize(uri)
    if ls.env.IGNORE_CASE and ls.uri.isFile(uri) then
        return ls.file.getRealUri(uri)
    end
    return uri
end
