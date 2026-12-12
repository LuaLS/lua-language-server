local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

--- 收集写入目标节点。
---@async
---@param ast LuaParser.Ast
---@return table<integer, true>
local function collectTargets(ast)
    local targets = {}
    local checkpoint = newCheckpoint(500)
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
        elseif kind == 'function-declaration' or kind == 'global-function' then
            local target = ast.first[node]
            if target then
                targets[target] = true
            end
        end
    end
    return targets
end

--- 判断接收者能否按已知字段检查：类或注解记录，以及普通表值的具名字段读取。
---@param value? VM.Value
---@param kind string
---@return boolean
local function isCheckable(value, kind)
    local abstract = ls.vm.asType(value)
    if abstract then
        return abstract.classes ~= nil or abstract.fields ~= nil
    end
    return kind == 'field' and type(value) == 'table' and getmetatable(value) == nil
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function undefinedFieldProvider(param, callback)
    local ast, uri = param.ast, param.uri
    local vm = param.scope.vm
    local targets = collectTargets(ast)
    local checkpoint = newCheckpoint(500)
    local beforeQuery = newCheckpoint(1)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'field' or kind == 'method' then
            local key = ast.next[ast.first[node]]
            if  key
            and ast.kind[key] == 'field-name'
            and not targets[node] then
                local receiver = ast.first[node]
                local base, complete
                if receiver then
                    base, complete = vm:evaluate(uri, receiver)
                end
                if complete and isCheckable(base, kind) then
                    beforeQuery()
                    local status = vm:getFieldStatus(uri, node)
                    if status == 'missing' then
                        local start, finish = guide.getRange(ast, key)
                        callback {
                            code    = 'undefined-field',
                            level   = 0,
                            start   = start,
                            finish  = finish,
                            message = 'Undefined field `{}`.' % { ast.data[key] },
                        }
                    end
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(undefinedFieldProvider)
