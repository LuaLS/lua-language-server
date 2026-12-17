local jsonrpc = require 'transport.jsonrpc'
local methods = {}

---@return string?
function methods.readContent()
    return jsonrpc.readContent(io.read)
end

---@param std 'stdin' | 'stdout' |'stderr'
---@param ... string | number
---@return boolean
function methods.write(std, ...)
    if io[std]:write(...) then
        return true
    else
        return false
    end
end

return {
    resolve = function (method, params)
        return methods[method](table.unpack(params))
    end,
}
