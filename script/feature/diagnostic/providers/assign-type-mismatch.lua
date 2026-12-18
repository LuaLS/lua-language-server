local assignment = require 'feature.diagnostic.assignment'

---@param value? VM.Value
---@return string?
local function callbackView(value)
    local union = ls.vm.asUnion(value)
    if union and union.n == 2 then
        for index = 1, 2 do
            if union[index] == nil then
                local view = callbackView(union[3 - index])
                if view then return view .. ' | nil' end
            end
        end
    end
    if ls.vm.isSignature(value) then
        ---@cast value VM.Signature
        return (ls.vm.viewSignature(value):gsub('%s*\n%s*', ' '))
    end
    return nil
end

---@param actual? VM.Value
---@param expected? VM.Value
---@return string
local function assignmentMessage(actual, expected)
    local source, destination = ls.vm.viewValue(actual), ls.vm.viewValue(expected)
    if source == destination then
        if ls.vm.asType(actual)?.prototype then source = '(prototype) ' .. source end
        if ls.vm.asType(expected)?.prototype then destination = '(prototype) ' .. destination end
    end
    local from = callbackView(actual)
    if from then
        local to = callbackView(expected)
        if to then source, destination = from, to end
    end
    return ~'Cannot assign `{}` to `{}`.' % { source, destination }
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
    local ok, mismatch = ls.vm.canAssign(vm, uri, valueNode, actual, expect, param.comparisons)
    if ok ~= false then
        return
    end
    local message = assignmentMessage(actual, expect)
    callback(assignment.mismatch(ast, 'assign-type-mismatch', target, message, mismatch))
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
                    if blocked or known and direction then
                        local actual, complete = vm:evaluate(param.uri, value)
                        local ok, mismatch
                        if not blocked and complete and (direction == 'set' or actual ~= nil) then
                            local assigned = actual
                            if direction == 'element' and (ls.vm.asUnion(actual) or ls.vm.asType(actual)?.aliases) then
                                local present, hasValue, hasNil = ls.vm.splitNil(actual)
                                if hasNil and hasValue then assigned = present end
                            end
                            ok, mismatch = ls.vm.canAssign(vm, param.uri, value, assigned, expected, param.comparisons)
                        end
                        if blocked or ok == false then
                            local message = blocked and ~'Cannot assign to a read-only field.'
                                or assignmentMessage(actual, expected)
                            local target = ast.next[ast.first[current]]
                            callback(assignment.mismatch(ast, 'assign-type-mismatch', target, message, mismatch))
                        end
                    end
                end
                value = value and ast.next[value]
            end
        end
    end
end

ls.feature.provider.diagnostic(assignTypeMismatchProvider, 'assign-type-mismatch')
