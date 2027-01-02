local prepareGraph = require 'feature.diagnostic.prepare-graph'
local guide = require 'parser.guide'
local syntax = require 'feature.diagnostic.providers.syntax'

local relatedMessages = {
    REDEFINED_LABEL  = 'The previous label is defined here.',
    JUMP_LOCAL_SCOPE = 'The jump skips this local declaration.',
    SET_CONST        = 'The constant is declared here.',
    DECLARE_CONST    = 'The constant is declared here.',
}

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function bindingProvider(param, callback)
    local vm = param.scope.vm
    local graph = prepareGraph(vm, param.uri, param.ast)
    if not graph then
        return
    end
    for _, err in ipairs(graph.bindingDiagnostics) do
        local code, message = syntax.describe(err.code)
        if err.limit then message = message % { err.limit } end
        local start, finish = guide.getRange(param.ast, err.node)
        ---@type Feature.Diagnostic.Related[]?
        local related
        if err.relatedNode then
            local relatedStart, relatedFinish = guide.getRange(param.ast, err.relatedNode)
            related = {{
                uri     = param.uri,
                start   = relatedStart,
                finish  = relatedFinish,
                message = ~relatedMessages[err.code],
            }}
        end
        syntax.push(callback, code, start, finish, message, related)
    end
end

ls.feature.provider.diagnostic(bindingProvider)
