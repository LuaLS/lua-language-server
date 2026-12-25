local guide = require 'parser.guide'
local annotationScope = require 'feature.diagnostic.annotation-scope'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function docFieldNoClassProvider(param, callback)
    local ast = param.ast
    local annotations = annotationScope.get(param)
    local checkpoint = ls.await.step(500)
    for _, node in ipairs(param.nodes['cat-field'] or {}) do
        checkpoint()
        local group = ast.annotationGroups[node]
        local hasClass = false
        if group then
            for _, annotation in ipairs(annotations.groups[group] or {}) do
                checkpoint()
                if ast.kind[annotation] == 'class' or ast.kind[annotation] == 'cat-declareclass' then
                    hasClass = true
                    break
                end
            end
        end
        if not hasClass then
            local start, finish = guide.getRange(ast, node)
            callback {
                code    = 'cats-field-no-class',
                level   = 0,
                start   = start,
                finish  = finish,
                message = ~'Doc field must belong to a class.',
            }
        end
    end
end

ls.feature.provider.diagnostic(docFieldNoClassProvider)
