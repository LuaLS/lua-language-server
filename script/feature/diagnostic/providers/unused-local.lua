local guide = require 'parser.guide'

--- 收集赋值目标读点，纯写入不算使用。
---@param ast LuaParser.Ast
---@return table<integer, true>
local function writeTargets(ast)
    local targets = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'assign' then
            local target = ast.first[node]
            for _ = 1, ast.data[node] do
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
    local attributes = ast.next[name]
    if not attributes or ast.kind[attributes] ~= 'cat-attributes' then
        return false
    end
    local attribute = ast.first[attributes]
    while attribute do
        if ast.data[attribute] == 'close' then
            return true
        end
        attribute = ast.next[attribute]
    end
    return false
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function unusedLocalProvider(param, callback)
    local ast = param.ast
    local graph = param.scope.vm:getGraph(param.uri)
    local targets = writeTargets(ast)
    local used = {}
    for read, readKind in ipairs(ast.kind) do
        if readKind == 'read' and not targets[read] then
            local declaration = graph?.definitions?[read]
            if declaration then
                used[declaration] = true
            end
        end
    end
    for node, kind in ipairs(ast.kind) do
        if kind == 'local' then
            local name = ast.first[node]
            while name and ast.kind[name] == 'name' do
                if  ast.data[name] ~= '_'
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
