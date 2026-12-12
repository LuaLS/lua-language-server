local time = require 'bee.time'
local guide = require 'parser.guide'
local syntax = require 'feature.diagnostic.providers.syntax'

local relatedMessages = {
    REDEFINED_LABEL  = ~'The previous label is defined here.',
    JUMP_LOCAL_SCOPE = ~'The jump skips this local declaration.',
    SET_CONST        = ~'The constant is declared here.',
}

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function bindingProvider(param, callback)
    local vm = param.scope.vm
    local task = ls.task.getCurrentTask()
    local graph
    if task and #param.ast.kind >= 4096 then
        local deadline = time.monotonic() + 8
        graph = vm:prepareGraph(param.uri, function () ---@async
            if time.monotonic() < deadline then
                return
            end
            task:delay()
            while param.scope.activeCompletions > 0 do
                ls.await.sleep(0.01)
            end
            deadline = time.monotonic() + 8
        end)
    else
        graph = vm:getGraph(param.uri)
    end
    if not graph then
        return
    end
    for _, err in ipairs(graph.bindingDiagnostics) do
        local code, message = syntax.describe(err.code)
        local start, finish = guide.getRange(param.ast, err.node)
        local related
        if err.relatedNode then
            local relatedStart, relatedFinish = guide.getRange(param.ast, err.relatedNode)
            related = {{
                uri     = param.uri,
                start   = relatedStart,
                finish  = relatedFinish,
                message = relatedMessages[err.code],
            }}
        end
        syntax.push(callback, code, start, finish, message, related)
    end
end

ls.feature.provider.diagnostic(bindingProvider)
