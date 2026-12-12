local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'
local assignment = require 'feature.diagnostic.assignment'

local TAG_UNNECESSARY = ls.spec.DiagnosticTag.Unnecessary

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function redundantValueProvider(param, callback)
    local ast = param.ast
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'local' or kind == 'global' or kind == 'assign' then
            local targets, values = assignment.split(ast, node)
            if #values > #targets then
                local message = 'Only has {} variables, but you set {} values.'
                    % { #targets, #values }
                for index = #targets + 1, #values do
                    checkpoint()
                    local start, finish = guide.getRange(ast, values[index])
                    callback {
                        code    = 'redundant-value',
                        level   = 0,
                        start   = start,
                        finish  = finish,
                        message = message,
                        tags    = { TAG_UNNECESSARY },
                    }
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(redundantValueProvider)
