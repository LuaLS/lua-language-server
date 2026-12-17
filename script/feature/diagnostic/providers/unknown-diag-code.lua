local guide = require 'parser.guide'
local define = require 'feature.diagnostic.define'
local syntax = require 'feature.diagnostic.providers.syntax'

local retiredCodes = require 'config.compatibility'.retiredCodes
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
    local checkpoint = ls.await.step(500)
    local names = require 'metaprogram.registry'.diagnosticNames(param.scope.vm)
    for _, node in ipairs(param.nodes['cat-diagnostic'] or {}) do
        checkpoint()
        local modeNode = ast.first[node]
        local child = modeNode and ast.next[modeNode]
        while child do
            checkpoint()
            if ast.kind[child] == 'cat-diagnostic-name' then
                local name = ast.data[child]
                local code = name and define.canonicalName(name)
                if code and not code:find('*', 1, true) and not validCodes[code] and not names[name] then
                    local start, finish = guide.getRange(ast, child)
                    local message = retiredCodes[code] and ~'Diagnostic `{}` has been removed.'
                                 or ~'Unknown diagnostic code `{}`.'
                    callback {
                        code    = 'unknown-diag-code',
                        level   = 0,
                        start   = start,
                        finish  = finish,
                        message = message % { name },
                    }
                end
            end
            child = ast.next[child]
        end
    end
end

ls.feature.provider.diagnostic(unknownDiagCodeProvider)
