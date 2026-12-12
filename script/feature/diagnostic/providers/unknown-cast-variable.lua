local guide = require 'parser.guide'
local globalScope = require 'feature.diagnostic.global-scope'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function unknownCastVariableProvider(param, callback)
    local ast = param.ast
    local graph = param.scope.vm:getGraph(param.uri)
    local scope = globalScope.get(param)
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'cat-cast' then
            local target = ast.first[node]
            while ast.kind[target] == 'field' or ast.kind[target] == 'paren' do
                target = ast.first[target]
            end
            if target and ast.kind[target] == 'read' then
                local name = ast.data[target]
                if name == '_ENV' or graph?.definitions[target] then
                    goto continue
                end
                local vm = param.scope.vm
                local environment, complete = vm:withEvaluation(ls.vm.evaluateReadEnvironment, param.uri, target)
                if not complete then
                    goto continue
                end
                local writes
                if environment == vm.environment then
                    writes = vm:getSharedEnvironmentWrites(param.uri, target, name)
                elseif vm:getEnvironmentNameDeclarationStatus(param.uri, target) ~= 'missing' then
                    goto continue
                end
                if  not next(writes or {})
                and globalScope.isNewGlobal(ast, scope, graph?.definitions, target, name) then
                    local start, finish = guide.getRange(ast, target)
                    callback {
                        code    = 'unknown-cast-variable',
                        level   = 0,
                        start   = start,
                        finish  = finish,
                        message = 'Undefined variable `{}`.' % { name },
                    }
                end
            end
        end
        ::continue::
    end
end

ls.feature.provider.diagnostic(unknownCastVariableProvider)
