local assignment = require 'feature.diagnostic.assignment'
local meta = require 'feature.diagnostic.meta'
local readonly = require 'feature.diagnostic.readonly-parameter'
local classInitializer = require 'vm.class-initializer'
local namespaceField = require 'vm.namespace-field'
local fieldWriteTarget = require 'vm.field-type'.fieldWriteTarget

---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param actual? VM.Value
---@param expected? VM.Value
---@return string
local function assignmentMessage(vm, uri, node, actual, expected)
    actual = ls.vm.displayValue(actual)
    expected = ls.vm.displayValue(expected)
    local source = assignment.sourceView(vm, uri, node, actual)
    local destination = assignment.typeView(expected)
    return ~'Cannot assign `{}` to `{}`.' % { source, destination }
end

--- 比较一次赋值的实际值与声明类型。
---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
---@param valueNode integer
---@param declared integer
---@param comparisons table
---@param initializingClass? boolean
local function checkAssignment(param, callback, valueNode, declared, comparisons, initializingClass)
    local ast, uri = param.ast, param.uri
    local vm = param.scope.vm
    if  ast.kind[declared] == 'class'
    and ast.kind[valueNode] == 'table' and not ast.first[valueNode]
    and vm.graphs[uri]?.tableClassBindings[valueNode]
    and meta.isFile(param.scope, uri) then
        return
    end
    local expect, expectComplete
    if ast.kind[declared] == 'param' then
        expect, expectComplete = vm:evaluateDeclaration(uri, declared)
        local container = expectComplete and ls.vm.asType(ls.vm.splitNil(expect))
        if not container or not container.array and not container.tuple then return end
    else
        expect, expectComplete = ls.vm.evaluateType(vm, uri, declared)
    end
    if not expectComplete or expect == nil then
        return
    end
    local actual, actualComplete = vm:evaluate(uri, valueNode)
    if not actualComplete or actual == nil then
        return
    end
    local expression = valueNode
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
        elseif initializingClass and classInitializer.isFactoryBase(class, result) then
            return
        end
    end
    local ok, mismatch = ls.vm.canAssign(vm, uri, valueNode, actual, expect, comparisons)
    if ok ~= false then
        return
    end
    local message = assignmentMessage(vm, uri, valueNode, actual, expect)
    callback(assignment.mismatch(ast, 'assign-type-mismatch', expression, message, mismatch))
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
    local blockedWrites = readonly.check(param, graph, callback)
    local comparisons = ls.util.tableMerge({ classAssignments = {} }, param.comparisons or {})
    for field in pairs(ast.tableFieldAnnotations) do
        checkpoint()
        local declared, value = ls.vm.tableFieldDeclaration(ast, field)
        if declared and value then
            beforeQuery()
            checkAssignment(param, callback, value, declared, comparisons)
        end
    end
    for _, node in ipairs(param.nodes.assignments) do
        checkpoint()
        local kind = ast.kind[node]
        if kind == 'local' or kind == 'global' then
            local targets, values = assignment.split(ast, node)
            for index, target in ipairs(targets) do
                checkpoint()
                local declared = graph.declaredTypes[target] or graph.classTypes[target]
                local value = values[index]
                if declared and value then
                    beforeQuery()
                    checkAssignment(param, callback, value, declared, comparisons, graph.classTypes[target] == declared)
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
                if blockedWrites?[current] then
                    value = value and ast.next[value]
                    goto continue
                end
                local declared = graph.declaredTypes[current]
                if not declared and ast.kind[current] == 'read' then
                    local declaration = graph.definitions[current]
                    if declaration then
                        declared = graph.declaredTypes[declaration] or graph.classTypes[declaration]
                                or graph.parameters[declaration]?.typeNode and declaration
                    end
                end
                if declared and value then
                    beforeQuery()
                    checkAssignment(param, callback, value, declared, comparisons)
                end
                local write = graph.fieldWritesByNode[current]
                if not declared and value and write
                and (graph.environmentBindings[current] or type(graph.environments[current]) == 'number'
                 or ast.first[current] and not namespaceField(param.scope.vm, param.uri, current)) then
                    beforeQuery()
                    local vm = param.scope.vm
                    local expected, known, direction, named = fieldWriteTarget(vm, param.uri, current)
                    local blocked = direction == 'readonly'
                    if blocked or known and direction then
                        local actual, complete = vm:evaluate(param.uri, value)
                        local ok, mismatch
                        if not blocked and complete
                        and (actual ~= nil or direction == 'set' or named and not write.declaredType) then
                            local assigned = actual
                            if direction == 'element' and (ls.vm.asUnion(actual) or ls.vm.asType(actual)?.aliases) then
                                local present, hasValue, hasNil = ls.vm.splitNil(actual)
                                if hasNil and hasValue then assigned = present end
                            end
                            ok, mismatch = ls.vm.canAssign(vm, param.uri, value, assigned, expected, comparisons)
                        end
                        if blocked or ok == false then
                            local message = blocked and ~'Cannot assign to a read-only field.'
                                or assignmentMessage(vm, param.uri, value, actual, expected)
                            local forbidden = direction == 'element'
                                          and ls.vm.asType(ls.vm.expandAliases(expected))?.type == 'never'
                            local location = value
                            if blocked or forbidden then
                                location = ast.first[current] and ast.next[ast.first[current]] or current
                            end
                            callback(assignment.mismatch(ast, 'assign-type-mismatch', location, message, mismatch))
                        end
                    end
                end
                value = value and ast.next[value]
                ::continue::
            end
        end
    end
end

ls.feature.provider.diagnostic(assignTypeMismatchProvider, 'assign-type-mismatch')
