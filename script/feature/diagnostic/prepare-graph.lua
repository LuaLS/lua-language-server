local nodeCount = require 'parser.shared-snapshot'.nodeCount
local time = require 'bee.time'

--- 大文件的首次求值也可能来自其他文件的语义诊断。
--- 复用可让出的流分析，只发布完整的绑定图。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param checkpoint? async fun()
---@return VM.Graph?
return function (vm, uri, ast, checkpoint)
    local task = ls.task.getCurrentTask()
    if not task or nodeCount(ast) < 4096 then
        return vm:getGraph(uri)
    end
    if not checkpoint then
        local deadline = time.monotonic() + 8
        ---@async
        checkpoint = function ()
            if time.monotonic() < deadline then return end
            task:delay()
            deadline = time.monotonic() + 8
        end
    end
    return vm:prepareGraph(uri, checkpoint)
end
