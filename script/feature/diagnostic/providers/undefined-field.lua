local writeTargets = require 'feature.write-targets'
local guide = require 'parser.guide'
local builtinVersion = require 'feature.diagnostic.builtin-version'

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
    local checkpoint = ls.await.step(500)
    local targets = writeTargets.getAsync(ast, checkpoint)
    local beforeQuery = ls.await.step(1)
    for _, node in ipairs(param.nodes.accesses) do
        local kind = ast.kind[node]
        checkpoint()
        if kind == 'field' or kind == 'method' then
            local key = ast.next[ast.first[node]]
            if  key
            and ast.kind[key] == 'field-name'
            and not targets.assignments[node] and not targets.functions[node] then
                local receiver = ast.first[node]
                local base, complete
                if receiver then
                    base, complete = vm:evaluate(uri, receiver)
                end
                if receiver and complete and isCheckable(base, kind) then
                    beforeQuery()
                    local status = vm:getFieldStatus(uri, node)
                    if status == 'missing' then
                        local start, finish = guide.getRange(ast, key)
                        callback {
                            code    = 'undefined-field',
                            level   = 0,
                            start   = start,
                            finish  = finish,
                            message = builtinVersion.field(param, receiver, ast.data[key])
                                   or ~'Undefined field `{}`.' % { ast.data[key] },
                        }
                    end
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(undefinedFieldProvider)
