local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

--- 收集赋值目标读点，纯写入不算使用。
---@async
---@param ast LuaParser.Ast
---@return table<integer, true>
local function writeTargets(ast)
    local checkpoint = newCheckpoint(500)
    local targets = {}
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'assign' then
            local target = ast.first[node]
            for _ = 1, ast.data[node] do
                checkpoint()
                if not target then
                    break
                end
                targets[target] = true
                target = ast.next[target]
            end
        end
    end
    return targets
end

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
    local targets = writeTargets(ast)
    local used = {}
    local checkpoint = newCheckpoint(500)
    for read, readKind in ipairs(ast.kind) do
        checkpoint()
        if readKind == 'read' and not targets[read] then
            local declaration = graph?.definitions?[read]
            if declaration then
                used[declaration] = true
            end
        end
    end
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'local' then
            local name = ast.first[node]
            while name and ast.kind[name] == 'name' do
                checkpoint()
                if  ast.data[name] ~= '_'
                and ast.data[name] ~= '_ENV'
                and not used[name]
                and not hasCloseAttribute(ast, name)
                then
                    local start, finish = guide.getRange(ast, name)
                    callback {
                        code    = 'unused-local',
                        level   = 0,
                        start   = start,
                        finish  = finish,
                        message = 'Unused local `{}`.' % { ast.data[name] },
                        tags    = { ls.spec.DiagnosticTag.Unnecessary },
                    }
                end
                name = ast.next[name]
            end
        end
    end
end

ls.feature.provider.diagnostic(unusedLocalProvider)
