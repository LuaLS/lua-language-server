local guide = require 'parser.guide'
local textUtil = require 'feature.diagnostic.text'
local annotationScope = require 'feature.diagnostic.annotation-scope'
local documentation = require 'feature.documentation'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function missingGlobalDocProvider(param, callback)
    local ast = param.ast
    local graph = param.scope.vm:getGraph(param.uri)
    local annotations = annotationScope.get(param)
    local checkpoint = ls.await.step(500)
    for _, node in ipairs(param.nodes.declarations) do
        local kind = ast.kind[node]
        checkpoint()
        if kind == 'function-declaration' or kind == 'global-function' then
            local target = ast.first[node]
            local value = target and ast.next[target]
            if  value
            and ast.kind[value] == 'function'
            and ast.kind[target] == 'read'
            and not (graph and graph.definitions[target]) then
                local parameters = ast.first[value]
                local start = guide.getRange(ast, value)
                local row = textUtil.rowOf(param, start)
                local group = parameters and annotationScope.groupAbove(annotations, row)
                local paramDocs = {}
                local returnCount = 0
                local hasDoc = false
                if group then
                    for _, annotation in ipairs(annotations.groups[group]) do
                        checkpoint()
                        local annotationKind = ast.kind[annotation]
                        if annotationKind == 'cat-param' then
                            local entry = ast.first[annotation]
                            local keyNode = entry and ast.first[entry]
                            if keyNode and ast.kind[keyNode] == 'cat-entry-name' then
                                paramDocs[ast.data[keyNode]] = true
                            end
                            hasDoc = true
                        elseif annotationKind == 'cat-return' then
                            local entry = ast.first[annotation]
                            while entry do
                                checkpoint()
                                if ast.kind[entry] == 'cat-return-entry' then
                                    returnCount = returnCount + annotationScope.returnWidth(ast, entry)
                                end
                                entry = ast.next[entry]
                            end
                            hasDoc = true
                        end
                    end
                end

                local hasParam = ast.first[parameters] ~= nil
                local hasReturn = false
                local body = ast.next[parameters]
                local statement = body and ast.first[body]
                while statement do
                    checkpoint()
                    if ast.kind[statement] == 'return' and ast.first[statement] then
                        hasReturn = true
                        break
                    end
                    statement = ast.next[statement]
                end

                if  not hasDoc and not hasParam and not hasReturn
                and not documentation.hasDescription(ast, param.text, node) then
                    local functionStart, functionFinish = guide.getRange(ast, node)
                    callback {
                        code    = 'cats-missing-global',
                        level   = 0,
                        start   = functionStart,
                        finish  = functionFinish,
                        message = ~'Missing documentation for global function.',
                    }
                else
                    if hasParam then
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
                                        code    = 'cats-missing-global',
                                        level   = 0,
                                        start   = parameterStart,
                                        finish  = parameterFinish,
                                        message = ~'Missing documentation for parameter `{}`.' % { name },
                                    }
                                end
                            end
                            parameter = ast.next[parameter]
                        end
                    end
                    if hasReturn then
                        local value2 = body and ast.first[body]
                        while value2 do
                            checkpoint()
                            if ast.kind[value2] == 'return' then
                                local expression = ast.first[value2]
                                local index = 0
                                while expression do
                                    checkpoint()
                                    index = index + 1
                                    if index > returnCount then
                                        local expressionStart, expressionFinish = guide.getRange(ast, expression)
                                        callback {
                                            code    = 'cats-missing-global',
                                            level   = 0,
                                            start   = expressionStart,
                                            finish  = expressionFinish,
                                            message = ~'Missing documentation for return value #{}.' % { index },
                                        }
                                    end
                                    expression = ast.next[expression]
                                end
                            end
                            value2 = ast.next[value2]
                        end
                    end
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(missingGlobalDocProvider)
