local guide = require 'parser.guide'
local textUtil = require 'feature.diagnostic.text'
local annotationScope = require 'feature.diagnostic.annotation-scope'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function incompleteSignatureDocProvider(param, callback)
    local ast, text = param.ast, param.text
    local annotations = annotationScope.build(ast, text)
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'function' then
            local parameters = ast.first[node]
            local start = guide.getRange(ast, node)
            local row = textUtil.rowOf(text, start)
            local group = parameters and annotationScope.groupAbove(annotations, row)
            if group then
                local paramDocs = {}
                local returnCount = 0
                local hasSignature = false
                for _, annotation in ipairs(annotations.groups[group]) do
                    checkpoint()
                    local annotationKind = ast.kind[annotation]
                    if annotationKind == 'cat-param' then
                        local entry = ast.first[annotation]
                        local keyNode = entry and ast.first[entry]
                        if keyNode and ast.kind[keyNode] == 'cat-entry-name' then
                            paramDocs[ast.data[keyNode]] = true
                        end
                        hasSignature = true
                    elseif annotationKind == 'cat-return' then
                        local entry = ast.first[annotation]
                        while entry do
                            checkpoint()
                            if ast.kind[entry] == 'cat-return-entry' then
                                returnCount = returnCount + 1
                            end
                            entry = ast.next[entry]
                        end
                        hasSignature = true
                    end
                end
                if hasSignature then
                    local parameter = ast.first[parameters]
                    while parameter do
                        checkpoint()
                        local nameNode = ast.kind[parameter] == 'param' and parameter
                                      or ast.first[parameter]
                        if nameNode then
                            local name = ast.data[nameNode]
                            if name ~= 'self' and name ~= '_' and not paramDocs[name] then
                                local parameterStart, parameterFinish = guide.getRange(ast, nameNode)
                                callback {
                                    code    = 'incomplete-signature-doc',
                                    level   = 0,
                                    start   = parameterStart,
                                    finish  = parameterFinish,
                                    message = 'Missing documentation for parameter `{}`.' % { name },
                                }
                            end
                        elseif ast.kind[parameter] == 'vararg-param' and not paramDocs['...'] then
                            local parameterStart, parameterFinish = guide.getRange(ast, parameter)
                            callback {
                                code    = 'incomplete-signature-doc',
                                level   = 0,
                                start   = parameterStart,
                                finish  = parameterFinish,
                                message = 'Missing documentation for parameter `...`.',
                            }
                        end
                        parameter = ast.next[parameter]
                    end
                    local body = ast.next[parameters]
                    local statement = body and ast.first[body]
                    while statement do
                        checkpoint()
                        if ast.kind[statement] == 'return' then
                            local value = ast.first[statement]
                            local index = 0
                            while value do
                                checkpoint()
                                index = index + 1
                                if index > returnCount then
                                    local valueStart, valueFinish = guide.getRange(ast, value)
                                    callback {
                                        code    = 'incomplete-signature-doc',
                                        level   = 0,
                                        start   = valueStart,
                                        finish  = valueFinish,
                                        message = 'Missing documentation for return value #{}.' % { index },
                                    }
                                end
                                value = ast.next[value]
                            end
                        end
                        statement = ast.next[statement]
                    end
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(incompleteSignatureDocProvider)
