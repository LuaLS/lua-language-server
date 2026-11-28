local snapshot = require 'parser.snapshot'

--- 在解析工作线程中处理 AST 快照请求。
---@param method 'parse'
---@param input VM.Snapshot.ParseInput
---@return LuaParser.AstSnapshot
local function resolve(method, input)
    assert(method == 'parse')
    return snapshot.parse(input.text, input.options)
end

return { resolve = resolve }
