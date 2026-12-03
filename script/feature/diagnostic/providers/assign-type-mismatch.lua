local guide = require 'parser.guide'

--- 比较一次赋值的实际值与声明类型。
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
---@param target integer
---@param valueNode integer
---@param declared integer
local function checkAssignment(param, callback, target, valueNode, declared)
    local ast, uri = param.ast, param.uri
    local vm = param.scope.vm
    local actual, actualComplete = vm:evaluate(uri, valueNode)
    if not actualComplete or actual == nil then
        return
    end
    local expect, expectComplete = ls.vm.evaluateType(vm, uri, declared)
    if not expectComplete or expect == nil then
        return
    end
    local ok = ls.vm.canCast(actual, expect)
    if ok ~= false then
        return
    end
    local start, finish = guide.getRange(ast, target)
    callback {
        code    = 'assign-type-mismatch',
        level   = 0,
        start   = start,
        finish  = finish,
        message = 'Cannot assign `{}` to `{}`.' % {
            ls.vm.viewValue(actual),
            ls.vm.viewValue(expect),
        },
    }
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function assignTypeMismatchProvider(param, callback)
    local ast = param.ast
    local graph = param.scope.vm:getGraph(param.uri)
    if not graph then
        return
    end
    for node, kind in ipairs(ast.kind) do
        if kind == 'local' then
            local name = ast.first[node]
            if ast.kind[name] == 'prefix-attribute' then
                name = ast.next[name]
            end
            local names = {}
            while name and ast.kind[name] == 'name' do
                names[#names+1] = name
                name = ast.next[name]
            end
            local value = name
            for index, target in ipairs(names) do
                local declared = graph.declaredTypes[target] or graph.classTypes[target]
                if declared and value then
                    checkAssignment(param, callback, target, value, declared)
                end
                value = value and ast.next[value]
            end
        elseif kind == 'assign' then
            local target = ast.first[node]
            local targets = {}
            for _ = 1, ast.data[node] do
                if not target then
                    break
                end
                targets[#targets+1] = target
                target = ast.next[target]
            end
            local value = target
            for _, current in ipairs(targets) do
                local declared = graph.declaredTypes[current]
                if not declared and ast.kind[current] == 'read' then
                    local declaration = graph.definitions[current]
                    if declaration then
                        declared = graph.declaredTypes[declaration] or graph.classTypes[declaration]
                    end
                end
                if declared and value then
                    checkAssignment(param, callback, current, value, declared)
                end
                value = value and ast.next[value]
            end
        end
    end
end

ls.feature.provider.diagnostic(assignTypeMismatchProvider)
