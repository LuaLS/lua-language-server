local fs = require 'bee.filesystem'

--- 在持有当前日志槽位期间保留上一卷，无法改名时继续使用当前路径。
---@param path string
---@param file Lua.File
---@return Lua.File?
---@return string? errorMessage
return function (path, file)
    file:close()
    pcall(fs.rename, path, path .. '.1')
    local ok, nextFile, err = pcall(io.open, path, 'wb')
    if ok then return nextFile, err end
    return nil, tostring(nextFile)
end
