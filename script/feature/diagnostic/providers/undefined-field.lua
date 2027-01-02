local writeTargets = require 'feature.write-targets'
local guide = require 'parser.guide'
local builtinVersion = require 'feature.diagnostic.builtin-version'
local namespaceField = require 'vm.namespace-field'

--- 判断接收者能否按已知字段检查：类或注解记录，以及普通表值的具名字段读取。
---@async
---@param value? VM.Value
---@param kind string
---@return boolean
local function isCheckable(value, kind)
    local abstract = ls.vm.asType(value)
    if abstract?.aliases then
        value = ls.vm.displayValue(value)
        abstract = ls.vm.asType(value)
    end
    if abstract then
        return abstract.classes ~= nil or abstract.fields ~= nil
    end
    return kind == 'field' and type(value) == 'table' and getmetatable(value) == nil
end

---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param receiver integer
---@param kind string
---@return boolean
local function isMissing(vm, uri, node, receiver, kind)
    local status = namespaceField(vm, uri, node)
    if status then return status == 'missing' end
    if vm:getFieldStatus(uri, node) ~= 'missing' then return false end
    local base, complete = vm:withEvaluation(ls.vm.evaluateFieldReceiver, uri, receiver)
    if not complete then return false end
    return isCheckable(base, kind)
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
            while ast.kind[key] == 'paren' do key = ast.first[key] end
            if  key
            and (ast.kind[key] == 'field-name' or ast.kind[key] == 'string')
            and not targets.assignments[node] and not targets.functions[node] then
                local receiver = ast.first[node]
                -- 先按字段查询，命中时无需展开共享表上其他成员的值。
                beforeQuery()
                if receiver and isMissing(vm, uri, node, receiver, kind) then
                    local version = builtinVersion.field(param, receiver, ast.data[key])
                    if version and builtinVersion.isGuarded(param, node) then
                        goto continue
                    end
                    local start, finish = guide.getRange(ast, key)
                    callback {
                        code    = version and 'version-mismatch' or 'undefined-field',
                        level   = 0,
                        start   = start,
                        finish  = finish,
                        message = version or ~'Undefined field `{}`.' % { ast.data[key] },
                    }
                end
            end
        end
        ::continue::
    end
end

ls.feature.provider.diagnostic(undefinedFieldProvider)
