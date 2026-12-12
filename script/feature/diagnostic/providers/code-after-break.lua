local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function codeAfterBreakProvider(param, callback)
    local ast = param.ast
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'block' then
            local statement = ast.first[node]
            while statement and ast.kind[statement] ~= 'break' do
                checkpoint()
                statement = ast.next[statement]
            end
            local first = statement and ast.next[statement]
            if first then
                local last = first
                while ast.next[last] do
                    checkpoint()
                    last = ast.next[last]
                end
                local start = guide.getRange(ast, first)
                local _, finish = guide.getRange(ast, last)
                callback {
                    code    = 'code-after-break',
                    level   = 0,
                    start   = start,
                    finish  = finish,
                    message = 'Unable to execute code after `break`.',
                    tags    = { ls.spec.DiagnosticTag.Unnecessary },
                }
            end
        end
    end
end

ls.feature.provider.diagnostic(codeAfterBreakProvider)
