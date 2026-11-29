local snapshot = require 'parser.snapshot'

--- 在线程中解析 AST 快照。
---@param method 'parse'
---@param input VM.ParseInput
---@return LuaParser.AstSnapshot
local function resolve(method, input)
    assert(method == 'parse')
    return snapshot.parse(input.text, input.options)
end

return { resolve = resolve }
