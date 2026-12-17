---@class Runtime.VersionParser
local M = {}

--- 读取安装目录中的服务端版本号，保留预发布后缀。
---@param rootPath string
---@return string
function M.getVersion(rootPath)
    local text = ls.util.loadFile(rootPath .. '/VERSION')
    return text?:match('^(%d+%.%d+%.%d+[%w.+%-]*)\r?\n?$') or '<Unknown>'
end

return M
