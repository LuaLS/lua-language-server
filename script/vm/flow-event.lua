local literalOf = require 'vm.field-key'.literalOf
local appendFlow = require 'vm.flow-append'
local sourceFlow = require 'vm.flow-sources'
local linkedFlow = require 'vm.flow-linked'
local masks = require 'vm.flow-mask'
local subjects = require 'vm.flow-subject'

local truthy = masks.truthy
local nonNil = masks.nonNil
local all = masks.all
local fieldKey = ls.vm.getFixedFieldKey

--- 按求值顺序登记一个事件，读取与副作用的位置由此可比较。
---@param point VM.FlowPoint
---@param event VM.FlowEvent
local function addEvent(point, event)
    local events = point.events
    if not events then
        events = {}
        point.events = events
    end
    events[#events+1] = event
    if event.kind == 'call' and not point.firstCall then
        point.firstCall = #events
    elseif event.kind == 'write' and not point.firstWrite then
        point.firstWrite = #events
    end
    if not point.firstFieldWrite and (event.kind == 'field-write' or event.kind == 'clear-fields' or event.effects) then
        point.firstFieldWrite = #events
    end
    if event.capturedWrites and not point.firstCapturedWrite then
        point.firstCapturedWrite = #events
    end
end

--- 沿未被重绑的局部引用查找函数定义。
---@param build VM.FlowBuild
---@param node? integer
---@return integer?
local function stableFunction(build, node)
    local ast = build.ast
    local graph = build.graph
    while node do
        local kind = ast.kind[node]
        if kind == 'function' then
            return node
        elseif kind == 'paren' then
            node = ast.first[node]
        elseif kind == 'read' then
            local declaration = graph.definitions[node]
            if not declaration or graph.reassignedLocals[declaration] then
                return nil
            end
            node = graph.declaredInitializers[declaration]
        else
            return nil
        end
    end
end

---@param build VM.FlowBuild
---@param facts table<VM.FlowSubject, integer>
---@param node integer
---@param index integer
---@param call? integer
local function collectAssertedGuard(build, facts, node, index, call)
    local ast = build.ast
    local tested, value, equal, booleanTest
    if ast.kind[node] == 'call' then
        tested, value, equal, booleanTest = node, true, true, true
    else
        local left = ast.first[node]
        local right = ast.next[left]
        tested, value = left, literalOf(ast, right)
        if value == nil then
            tested, value = right, literalOf(ast, left)
        end
        if value == nil then return end
        equal = ast.data[node] == '=='
    end
    local target = subjects.comparisonSubjectOf(build, tested, value)
    if type(target) ~= 'table' or target.shortCircuit or build.graph.capturedWrites[target.root] then return end
    local inner = target.call or target.fieldCall
    if not inner then return end
    local field
    if target.fieldCall then
        field = build.fields[target.global or target.root][target.key]
        field.hasFieldAssertions = true
    end
    facts[{
        root = target.root, key = inner, call = inner, assertedField = field,
        guardedComparison = {
            call = inner, value = value, equal = equal, booleanTest = booleanTest,
            assertion = call, argument = index,
        },
    }] = truthy
end

---@param build VM.FlowBuild
---@param facts table<VM.FlowSubject, integer>
---@param node integer
---@param index integer
---@param call? integer
local function collectArgumentTruth(build, facts, node, index, call)
    local ast = build.ast
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    if ast.kind[node] == 'binary' and ast.data[node] == 'and' then
        local left = ast.first[node]
        local right = ast.next[left]
        if left and right then
            collectArgumentTruth(build, facts, left, index, call)
            collectArgumentTruth(build, facts, right, index, call)
        end
        return
    end
    local operator = ast.kind[node] == 'binary' and ast.data[node]
    if operator == '==' or ast.kind[node] == 'call' then
        collectAssertedGuard(build, facts, node, index, call)
        return
    end
    local fact = truthy
    if operator == '~=' or operator == '!=' then
        local left = ast.first[node]
        local right = ast.next[left]
        if ast.kind[left] == 'nil' then
            node = right
        elseif ast.kind[right] == 'nil' then
            node = left
        else
            collectAssertedGuard(build, facts, node, index, call)
            return
        end
        fact = nonNil
    end
    local subject = subjects.subjectOf(build, node, true)
    if not subject then return end
    local root = type(subject) == 'number' and subject or subject.root
    if build.graph.capturedWrites[root] then return end
    if call then
        local field = type(subject) == 'table' and subject or nil
        if field then
            if build.unreachable or not build.mayRepeat and build.lastFieldReads?[field.key] == node then return end
            field.hasFieldAssertions = true
        end
        subject = { root = root, key = call, call = call, argument = index, assertedField = field }
    end
    facts[subject] = (facts[subject] or all) & fact
end

--- 将调用对实参的断言加入当前流点。
---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param callee? integer
---@param signature? table<integer, VM.NarrowArgument>
---@param call? integer
local function collectArgumentAssertions(build, point, callee, signature, call)
    local ast = build.ast
    local graph = build.graph
    local types = build.types
    local argument = ast.next[callee]
    local index = 1
    local facts = {}
    while argument do
        local assertion = signature?[index]
        if call or assertion?.truthy then
            collectArgumentTruth(build, facts, argument, index, call)
        end
        local declaration = ast.kind[argument] == 'read' and graph.definitions[argument]
        if assertion and declaration then
            for _, typeNode in ipairs(assertion.types or {}) do
                local known = types[declaration] or {}
                local name = ast.data[typeNode]
                local subject = known[name] or { root = declaration, key = name, typeNode = typeNode }
                known[name] = subject
                types[declaration] = known
                facts[subject] = truthy
            end
        end
        argument = ast.next[argument]
        index = index + 1
    end
    if next(facts) then
        point.assertions = facts
    end
end

--- 记录局部变量的写入及其值来源。
---@param point VM.FlowPoint
---@param declaration? integer
---@param source? integer
local function addWrite(point, declaration, source)
    if declaration then
        addEvent(point, { kind = 'write', declaration = declaration, source = source or declaration })
    end
end

--- 记录字段写入影响的根和子路径。
---@param point VM.FlowPoint
---@param key? VM.FlowKey
---@param write? VM.FieldWrite
---@param root? integer
---@param childRoot? integer
---@param separate? true
---@param build? VM.FlowBuild
local function addFieldWrite(point, key, write, root, childRoot, separate, build)
    if key == nil then
        addEvent(point, {
            kind = 'clear-fields',
            isolatedRoot = root,
            childRoot = childRoot,
            write = write,
            separate = separate,
            dynamic = build,
        })
        if not write then
            return
        end
    end
    addEvent(point, { kind = 'field-write', key = key, write = write, separate = separate })
end

--- 判断当前写入是否与词法环境分离。
---@param build VM.FlowBuild
---@param receiver? integer
---@param key? VM.FlowKey
---@return true?
local function separateFromEnvironment(build, receiver, key)
    local graph = build.graph
    if not receiver or not (key == nil and next(graph.globalGuardNames) or graph.globalGuardNames[key]) then
        return nil
    end
    local binding = graph.definitions[receiver]
    if binding and not ls.vm.mayAliasEnvironment(graph, build.ast, binding) then
        return true
    end
    return nil
end

--- 按赋值目标登记局部、字段或环境写入。
---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param target? integer
---@param sequence? integer
local function addTargetWrite(build, point, target, sequence)
    if not target then return end
    local ast = build.ast
    local graph = build.graph
    local declaration = graph.definitions[target]
    if graph.implicitEnvironmentWrites[target] then
        declaration = 0
    end
    addWrite(point, declaration, target)
    if declaration then
        if not build.unreachable then linkedFlow.write(build, point, declaration, target, sequence) end
        local initializer = graph.declaredInitializers[target]
        local node = type(initializer) == 'number' and initializer or nil
        while ast.kind[node] == 'paren' do
            node = ast.first[node]
        end
        local source = ast.kind[node] == 'read' and graph.definitions[node]
        while ast.kind[node] == 'binary' and (ast.data[node] == 'or' or ast.data[node] == '??') do
            local left = ast.first[node]
            local right = ast.next[left]
            while ast.kind[left] == 'paren' do left = ast.first[left] end
            if graph.definitions[left] == declaration then break end
            node = right
            while ast.kind[node] == 'paren' do node = ast.first[node] end
        end
        local value, isLiteral = literalOf(ast, node)
        local kind = ast.kind[node]
        if kind == 'table' or kind == 'function' or isLiteral and value ~= nil then
            point.writeFacts = point.writeFacts or {}
            point.writeFacts[declaration] = true
        elseif  source and source ~= declaration and not graph.capturedWrites[source]
        and     (graph.declaredTypes[declaration] or graph.parameters[declaration]) then
            point.writeFacts = point.writeFacts or {}
            point.writeFacts[declaration] = source
        elseif point.writeFacts then
            point.writeFacts[declaration] = nil
        end
    end
    local kind = ast.kind[target]
    if kind == 'field' or kind == 'safe-field' or kind == 'method' then
        local write = graph.fieldWritesByNode[target]
        local global = graph.globalWrites?[target]
        if not write and global then
            write = {
                target = target,
                finish = global.finish,
                initializer = global.initializer,
                returnIndex = global.returnIndex,
                scope = graph.fieldWriteScope,
                conditional = global.conditional,
            }
            global.flowWrite = write
        end
        local receiver = ast.first[target]
        local key = fieldKey(ast, receiver)
        local root, childRoot
        if key == nil and receiver and ast.kind[receiver] == 'field' then
            childRoot = sourceFlow.childRoot(build, receiver)
        elseif key == nil and receiver and ast.kind[receiver] == 'read' then
            local localId = graph.definitions[receiver]
            if localId and ast.kind[graph.declaredInitializers[localId]] == 'table' then
                if not graph.reassignedLocals[localId] and not graph.capturedWrites[localId] then
                    root = localId
                    build.hasIsolatedWrites = true
                end
                if appendFlow.isAppendIndex(ast, receiver) or appendFlow.loopIndex(ast, graph, receiver, localId) then
                    build.hasAppends = true
                end
            end
        end
        if write and key ~= nil
        and (graph.definitions[receiver] or sourceFlow.globalName(ast, graph, receiver)) then
            local written = build.writtenKeys or {}
            written[key] = true
            build.writtenKeys = written
        end
        addFieldWrite(point, key, write, root, childRoot, separateFromEnvironment(build, receiver, key), build)
    elseif kind == 'read' and not declaration then
        addFieldWrite(point, ast.data[target], graph.fieldWritesByNode[target])
    end
end

return {
    addEvent = addEvent,
    stableFunction = stableFunction,
    collectArgumentAssertions = collectArgumentAssertions,
    addWrite = addWrite,
    addFieldWrite = addFieldWrite,
    separateFromEnvironment = separateFromEnvironment,
    addTargetWrite = addTargetWrite,
}
