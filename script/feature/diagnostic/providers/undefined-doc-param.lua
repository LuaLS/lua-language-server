local guide = require 'parser.guide'
local textUtil = require 'feature.diagnostic.text'
local annotationScope = require 'feature.diagnostic.annotation-scope'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

--- 收集方法声明对应的函数节点。
---@async
---@param ast LuaParser.Ast
---@return table<integer, true>
local function collectMethodFunctions(ast)
    local methods = {}
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'function-declaration' then
            local target = ast.first[node]
            local value = target and ast.next[target]
            if  target
            and value
            and ast.kind[target] == 'method'
            and ast.kind[value] == 'function' then
                methods[value] = true
            end
        end
    end
    return methods
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function undefinedDocParamProvider(param, callback)
    local ast, text = param.ast, param.text
    local annotations = annotationScope.build(ast, text)
    local methods = collectMethodFunctions(ast)
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'function' then
            local parameters = ast.first[node]
            local start = guide.getRange(ast, node)
            local row = textUtil.rowOf(text, start)
            local group = annotationScope.groupAbove(annotations, row)
            if parameters and group then
                local paramSet = {}
                if methods[node] then
                    paramSet.self = true
                end
                local parameter = ast.first[parameters]
                while parameter do
                    checkpoint()
                    local name
                    if ast.kind[parameter] == 'vararg-param' then
                        paramSet['...'] = true
                    else
                        name = ast.kind[parameter] == 'param' and parameter or ast.first[parameter]
                    end
                    if name then
                        paramSet[ast.data[name]] = true
                    end
                    parameter = ast.next[parameter]
                end
                for _, annotation in ipairs(annotations.groups[group]) do
                    checkpoint()
                    if ast.kind[annotation] == 'cat-param' then
                        local entry = ast.first[annotation]
                        local keyNode = entry and ast.first[entry]
                        if keyNode and ast.kind[keyNode] == 'cat-entry-name' then
                            local name = ast.data[keyNode]
                            if not paramSet[name] then
                                local start, finish = guide.getRange(ast, keyNode)
                                callback {
                                    code    = 'undefined-doc-param',
                                    level   = 0,
                                    start   = start,
                                    finish  = finish,
                                    message = 'Undefined param `{}`.' % { name },
                                }
                            end
                        end
                    end
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(undefinedDocParamProvider)
