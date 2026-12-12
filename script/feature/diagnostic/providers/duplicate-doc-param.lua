local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function duplicateDocParamProvider(param, callback)
    local ast = param.ast
    local seen = {}
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'cat-param' then
            local group = ast.annotationGroups[node]
            local entry = ast.first[node]
            local keyNode = entry and ast.first[entry]
            if group and keyNode and ast.kind[keyNode] == 'cat-entry-name' then
                local name = ast.data[keyNode]
                local groupSeen = seen[group]
                if not groupSeen then
                    groupSeen = {}
                    seen[group] = groupSeen
                end
                if groupSeen[name] then
                    local start, finish = guide.getRange(ast, keyNode)
                    callback {
                        code    = 'duplicate-doc-param',
                        level   = 0,
                        start   = start,
                        finish  = finish,
                        message = 'Duplicate params `{}`.' % { name },
                    }
                else
                    groupSeen[name] = true
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(duplicateDocParamProvider)
