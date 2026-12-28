local jsonrpc = require 'transport.jsonrpc'
local methods = {}

---@param format integer | 'L'
---@return string?
local function read(format)
    local content = io.read(format)
    if type(content) == 'string' then return content end
    return nil
end

---@return string?
function methods.readContent()
    return jsonrpc.readContent(read)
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
