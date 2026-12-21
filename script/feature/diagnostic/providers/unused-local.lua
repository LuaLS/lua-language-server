local writeTargets = require 'feature.write-targets'
local guide = require 'parser.guide'

--- 判断局部名是否带 `close` 属性。
---@param ast LuaParser.Ast
---@param name integer
---@return boolean
local function hasCloseAttribute(ast, name)
    local attribute = ast.first[name]
    return ast.kind[attribute] == 'attribute' and ast.data[attribute] == 'close'
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function unusedLocalProvider(param, callback)
    local ast = param.ast
    local graph = param.scope.vm:getGraph(param.uri)
    local checkpoint = ls.await.step(500)
    local targets = writeTargets.getAsync(ast, checkpoint)
    local patterns = param.scope.config:get(param.uri, 'Lua.diagnostics.unusedLocalExclude')
    local exclude = patterns?[1] and ls.glob.glob(patterns)
    local used = {}
    for _, read in ipairs(param.nodes['read'] or {}) do
        checkpoint()
        if not targets.assignments[read] then
            local declaration = graph?.definitions?[read]
            if declaration then
                used[declaration] = true
            end
        end
    end
    for _, node in ipairs(param.nodes['local'] or {}) do
        checkpoint()
        local name = ast.first[node]
        while name and ast.kind[name] == 'name' do
            checkpoint()
            if  ast.data[name] ~= '_'
            and ast.data[name] ~= '_ENV'
            and not used[name]
            and not hasCloseAttribute(ast, name)
            and not exclude?:check(ast.data[name])
            then
                local start, finish = guide.getRange(ast, name)
                callback {
                    code    = 'unused-local',
                    level   = 0,
                    start   = start,
                    finish  = finish,
                    message = ~'Unused local `{}`.' % { ast.data[name] },
                    tags    = { ls.spec.DiagnosticTag.Unnecessary },
                }
            end
            name = ast.next[name]
        end
    end
end

ls.feature.provider.diagnostic(unusedLocalProvider)
