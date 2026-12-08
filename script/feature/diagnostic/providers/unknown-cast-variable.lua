local guide = require 'parser.guide'
local globalScope = require 'feature.diagnostic.global-scope'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function unknownCastVariableProvider(param, callback)
    local ast = param.ast
    local graph = param.scope.vm:getGraph(param.uri)
    local scope = globalScope.build(ast)
    for node, kind in ipairs(ast.kind) do
        if kind == 'cat-cast' then
            local target = ast.first[node]
            while ast.kind[target] == 'field' or ast.kind[target] == 'paren' do
                target = ast.first[target]
            end
            if target and ast.kind[target] == 'read' then
                local name = ast.data[target]
                local environment = graph?.environments[target]
                local shared = environment == true
                if type(environment) == 'number' then
                    local value, complete = param.scope.vm:evaluate(param.uri, environment)
                    shared = complete and value == param.scope.vm.environment
                end
                local writes
                if shared then
                    writes = param.scope.vm:getSharedEnvironmentWrites(param.uri, target, name)
                elseif type(environment) == 'number' then
                    if param.scope.vm:getEnvironmentNameDeclarationStatus(param.uri, target) ~= 'missing' then
                        goto continue
                    end
                elseif environment == false then
                    goto continue
                end
                if  name ~= '_ENV'
                and not (graph and graph.definitions[target])
                and not next(writes or {})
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
