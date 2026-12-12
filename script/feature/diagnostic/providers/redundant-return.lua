local guide = require 'parser.guide'
local returnVisitor = require 'feature.diagnostic.return-visitor'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@async
---@param param Feature.Diagnostic.Param
---@param owner integer
---@param statement integer
---@return boolean
local function makesExitExplicit(param, owner, statement)
    local vm, uri = param.scope.vm, param.uri
    local flow = vm:getGraph(uri)?.returnFlows[owner]
    return flow ~= nil
       and ls.util.arrayHas(flow.returns, statement)
       and returnVisitor.missingExitCode(vm, uri, param.ast, owner, flow) == 'implicit-return'
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function redundantReturnProvider(param, callback)
    local checkpoint = newCheckpoint(500)
    local ast = param.ast
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'function' then
            local parameters = ast.first[node]
            local body = parameters and ast.next[parameters]
            local last = body and ast.first[body]
            while last and ast.next[last] do
                checkpoint()
                last = ast.next[last]
            end
            if  last and ast.kind[last] == 'return' and not ast.first[last]
            and not makesExitExplicit(param, node, last) then
                local start, finish = guide.getRange(ast, last)
                callback {
                    code    = 'redundant-return',
                    level   = 0,
                    start   = start,
                    finish  = finish,
                    message = 'Redundant return.',
                    tags    = { ls.spec.DiagnosticTag.Unnecessary },
                }
            end
        end
    end
end

ls.feature.provider.diagnostic(redundantReturnProvider)
