local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'
local assignment = require 'feature.diagnostic.assignment'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function unbalancedAssignmentsProvider(param, callback)
    local ast = param.ast
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'local' or kind == 'global' or kind == 'assign' then
            local targets, values = assignment.split(ast, node)
            if  values[1]
            and #targets > #values
            and not assignment.expands(ast, values) then
                for index = #values + 1, #targets do
                    checkpoint()
                    local start, finish = guide.getRange(ast, targets[index])
                    callback {
                        code    = 'unbalanced-assignments',
                        level   = 0,
                        start   = start,
                        finish  = finish,
                        message = 'The value is assigned as `nil` because the number of values is not enough.',
                    }
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(unbalancedAssignmentsProvider)
