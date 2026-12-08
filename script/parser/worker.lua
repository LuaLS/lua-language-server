local snapshot = require 'parser'

--- 在线程中解析 AST 快照。
---@param method string
---@param input VM.ParseInput
---@return LuaParser.Ast?
local function resolve(method, input)
    if method ~= 'parse' then
        return nil
    end
    return snapshot.parse(input.text, input.options)
end

return { resolve = resolve }
