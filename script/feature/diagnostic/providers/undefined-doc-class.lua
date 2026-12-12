local guide = require 'parser.guide'
local docType = require 'feature.diagnostic.doc-type'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

--- 去掉括号，返回基础类型表达式。
---@param ast LuaParser.Ast
---@param node integer
---@return integer
local function unwrapParen(ast, node)
    while ast.kind[node] == 'cat-paren' do
        local child = ast.first[node]
        if not child then
            break
        end
        node = child
    end
    return node
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function undefinedDocClassProvider(param, callback)
    local ast = param.ast
    local vm, uri = param.scope.vm, param.uri
    local types = docType.fileTypes(ast)
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'class' then
            for _, base in ipairs(docType.classBases(ast, node)) do
                checkpoint()
                local target = unwrapParen(ast, base)
                if ast.kind[target] == 'cat-name' then
                    local name = ast.data[target]
                    if not docType.isDefined(vm, uri, types, name) then
                        local start, finish = guide.getRange(ast, target)
                        callback {
                            code    = 'undefined-doc-class',
                            level   = 0,
                            start   = start,
                            finish  = finish,
                            message = 'Undefined class `{}`.' % { name },
                        }
                    end
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(undefinedDocClassProvider)
