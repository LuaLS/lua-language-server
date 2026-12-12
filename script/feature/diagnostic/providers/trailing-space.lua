local syntax = require 'feature.diagnostic.providers.syntax'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function trailingSpaceProvider(param, callback)
    local ast = param.ast
    local text = param.text
    local pos = 1
    local checkpoint = newCheckpoint(500)
    while pos <= #text do
        checkpoint()
        local lineEnd = text:find('[\r\n]', pos)
        local lineText
        if lineEnd then
            lineText = text:sub(pos, lineEnd - 1)
        else
            lineText = text:sub(pos)
        end
        if #lineText > 0 and (lineText:sub(-1) == ' ' or lineText:sub(-1) == '\t') then
            local first = 1
            for i = #lineText, 1, -1 do
                checkpoint()
                local ch = lineText:sub(i, i)
                if ch ~= ' ' and ch ~= '\t' then
                    first = i + 1
                    break
                end
            end
            local start  = pos + first - 2
            local finish = pos + #lineText - 1
            if not syntax.isInStringOrComment(ast, start, finish) then
                callback {
                    code    = 'trailing-space',
                    level   = 0,
                    start   = start,
                    finish  = finish,
                    message = first == 1 and 'Line contains only whitespace.' or 'Trailing whitespace.',
                    tags    = { ls.spec.DiagnosticTag.Unnecessary },
                }
            end
        end
        if not lineEnd then
            break
        end
        pos = lineEnd + 1
    end
end

ls.feature.provider.diagnostic(trailingSpaceProvider)
