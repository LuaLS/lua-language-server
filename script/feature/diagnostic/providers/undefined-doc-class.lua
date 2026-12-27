local guide = require 'parser.guide'
local docType = require 'feature.diagnostic.doc-type'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function undefinedDocClassProvider(param, callback)
    local ast = param.ast
    local vm, uri = param.scope.vm, param.uri
    local types = docType.fileTypes(ast)
    local checkpoint = ls.await.step(500)
    for _, node in ipairs(param.nodes['class'] or {}) do
        checkpoint()
        for _, base in ipairs(docType.classBases(ast, node)) do
            checkpoint()
            local target = docType.baseName(ast, base)
            if target then
                local name = ast.data[target]
                if not docType.isDefined(vm, uri, types, name) then
                    local start, finish = guide.getRange(ast, target)
                    callback {
                        code    = 'cats-undefined-class',
                        level   = 0,
                        start   = start,
                        finish  = finish,
                        message = ~'Undefined class `{}`.' % { name },
                    }
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(undefinedDocClassProvider)
