local guide = require 'parser.guide'
local define = require 'feature.diagnostic.define'
local syntax = require 'feature.diagnostic.providers.syntax'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

local validCodes = {}
for name in pairs(define.diagnosticDatas) do
    validCodes[name] = true
end
for name in pairs(syntax.validCodes) do
    validCodes[name] = true
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function unknownDiagCodeProvider(param, callback)
    local ast = param.ast
    local checkpoint = newCheckpoint(500)
    local names = require 'metaprogram.registry'.diagnosticNames(param.scope.vm)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'cat-diagnostic' then
            local modeNode = ast.first[node]
            local child = modeNode and ast.next[modeNode]
            while child do
                checkpoint()
                if ast.kind[child] == 'cat-diagnostic-name' then
                    local name = ast.data[child]
                    if name and not validCodes[define.canonicalName(name)] and not names[name] then
                        local start, finish = guide.getRange(ast, child)
                        callback {
                            code    = 'unknown-diag-code',
                            level   = 0,
                            start   = start,
                            finish  = finish,
                            message = 'Unknown diagnostic code `{}`.' % { name },
                        }
                    end
                end
                child = ast.next[child]
            end
        end
    end
end

ls.feature.provider.diagnostic(unknownDiagCodeProvider)
