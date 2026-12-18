local guide = require 'parser.guide'
local assignment = require 'feature.diagnostic.assignment'

---@param value VM.Value
---@param short string
---@return string
local function distinguish(value, short)
    if ls.vm.asType(value)?.prototype then
        return '(prototype) ' .. short
    end
    if ls.vm.isSignature(value) then
        ---@cast value VM.Signature
        return (ls.vm.viewSignature(value):gsub('%s*\n%s*', ' '))
    end
    return short
end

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
    if ast.kind[declared] == 'class' and ls.vm.asType(actual)?.prototype
    and ls.vm.asType(actual)?.type == ast.data[declared] then
        return
    end
    if ast.kind[declared] == 'class' and ast.kind[valueNode] == 'call' then
        local expanded, ready = ls.vm.expandAliases(actual)
        if not ready then return end
        local result = ls.vm.asType(expanded)
        local original = result?.original or expanded
        local source = vm.tableSources[original]
        local class = ls.vm.asType(expect)
        if source and source.uri == uri and ast.kind[source.node] == 'table'
        and source.node == ast.next[ast.first[valueNode]]
        and (not result?.classes or class and ls.vm.classBase(class, result)) then
            valueNode, actual = source.node, original
        end
    end
    local ok = ls.vm.canAssign(vm, uri, valueNode, actual, expect, param.comparisons)
    if ok ~= false then
        return
    end
    local source, destination = ls.vm.viewValue(actual), ls.vm.viewValue(expect)
    if source == destination then
        source = distinguish(actual, source)
        destination = distinguish(expect, destination)
    end
    local start, finish = guide.getRange(ast, target)
    callback {
        code    = 'assign-type-mismatch',
        level   = 0,
        start   = start,
        finish  = finish,
        message = ~'Cannot assign `{}` to `{}`.' % { source, destination },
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
    local checkpoint = ls.await.step(500)
    local beforeQuery = ls.await.step(1)
    for _, node in ipairs(param.nodes.assignments) do
        checkpoint()
        local kind = ast.kind[node]
        if kind == 'local' then
            local targets, values = assignment.split(ast, node)
            for index, target in ipairs(targets) do
                checkpoint()
                local declared = graph.declaredTypes[target] or graph.classTypes[target]
                local value = values[index]
                if declared and value then
                    beforeQuery()
                    checkAssignment(param, callback, target, value, declared)
                end
            end
        elseif kind == 'assign' then
            local target = ast.first[node]
            local targets = {}
            for _ = 1, ast.data[node] do
                checkpoint()
                if not target then
                    break
                end
                targets[#targets+1] = target
                target = ast.next[target]
            end
            local value = target
            for _, current in ipairs(targets) do
                checkpoint()
                local declared = graph.declaredTypes[current]
                if not declared and ast.kind[current] == 'read' then
                    local declaration = graph.definitions[current]
                    if declaration then
                        declared = graph.declaredTypes[declaration] or graph.classTypes[declaration]
                    end
                end
                if declared and value then
                    beforeQuery()
                    checkAssignment(param, callback, current, value, declared)
                end
                if not declared and value and ast.first[current] and graph.fieldWritesByNode[current] then
                    beforeQuery()
                    local vm = param.scope.vm
                    local expected, known, direction = ls.vm.getFieldExpectedValue(vm, param.uri, current)
                    local blocked = direction == 'readonly'
                    if blocked or known and (direction == 'set' or direction == 'field') then
                        local actual, complete = vm:evaluate(param.uri, value)
                        if blocked or complete and (direction == 'set' or actual ~= nil)
                        and ls.vm.canAssign(vm, param.uri, value, actual, expected, param.comparisons) == false then
                            local start, finish = guide.getRange(ast, ast.next[ast.first[current]])
                            callback {
                                code = 'assign-type-mismatch',
                                level = 0,
                                start = start,
                                finish = finish,
                                message = blocked and ~'Cannot assign to a read-only field.'
                                    or ~'Cannot assign `{}` to `{}`.' % { ls.vm.viewValue(actual), ls.vm.viewValue(expected) },
                            }
                        end
                    end
                end
                value = value and ast.next[value]
            end
        end
    end
end

ls.feature.provider.diagnostic(assignTypeMismatchProvider, 'assign-type-mismatch')
