local recordDefault = require 'vm.speculative-default'
local classInitializer = require 'vm.class-initializer'
local narrowRead = require 'vm.semantic-narrow'.narrowRead
local locals = require 'vm.semantic-local'

---@alias VM.Value number|boolean|string|table
---@alias VM.ValuePack {
---    n: integer,
---    variadic?: true,
---    speculative?: true,
---    signature?: VM.Signature,
---    genericPack?: VM.ValuePack,
---    parameters?: VM.SignatureEntry[],
---    parameterUri?: Uri,
---    [integer]: VM.Value?,
---    alternatives?: VM.ValuePack[],
---}

---@class VM
local M = Class 'VM'

--- 记录当前求值链遇到的递归占位，供外层求值判断是否能补全结果。
---@param context? VM.Evaluation
function ls.vm.markRecursion(context)
    if context then context.recursionCount = (context.recursionCount or 0) + 1 end
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@param fieldKey? string
---@return VM.Value?
---@return boolean
local function evaluateRead(context, uri, nodeId, fieldKey)
    local recursion = context.recursionCount
    local value, complete, skip = locals.evaluateWrittenRecord(context, uri, nodeId, fieldKey)
    local vm = context.vm
    local graph = vm.graphs[uri]
    if not skip and graph?.classTypes[graph.definitions[nodeId]] then
        local class, initializer = classInitializer.stableLocalClass(assert(vm.files[uri]), graph, nodeId)
        if class and ls.vm.isCall(initializer) then
            value, complete = classInitializer.factoryValue(vm, uri, class, value, complete)
        end
    end
    if not complete then
        local binding = graph?.definitions[nodeId]
        if not context.diagnostic and not skip and graph and binding and value == nil and recursion == context.recursionCount then
            local hint = ls.vm.speculateLocalReceiver(vm, uri, graph, binding)
            if hint and recursion == context.recursionCount then
                return narrowRead(vm, uri, graph, nodeId, hint)
            end
        end
        return value, false
    end
    if graph?.implicitMethodReads[nodeId] then
        local class = ls.vm.asType(value)
        if class then value = ls.vm.instanceView(class) end
    end
    if skip then return value, true end
    graph = assert(vm:getNodeGraph(uri, nodeId))
    local narrowed, ready = narrowRead(vm, uri, graph, nodeId, value)
    local binding = graph.definitions[nodeId]
    if not context.diagnostic and ready and binding and type(narrowed) == 'table' then
        narrowed = ls.vm.speculateLocalReceiver(vm, uri, graph, binding, narrowed)
    end
    return narrowed, ready
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@return VM.Value?
---@return boolean
local function evaluateFieldRead(context, uri, ast, nodeId)
    local recursion = context.recursionCount
    local value, complete, status, conditionOnly = ls.vm.evaluateField(context, uri, ast, nodeId)
    local vm = context.vm
    if conditionOnly then
        local graph = assert(vm:getNodeGraph(uri, nodeId))
        local result, matches = ls.vm.narrowRead(graph, nodeId, value)
        if matches == nil then return nil, false end
        if not matches then return ls.vm.typeValue('never'), true end
        return result, complete
    end
    if not complete then
        if not context.diagnostic and value == nil and ast.kind[nodeId] == 'field' and recursion == context.recursionCount then
            local receiver = ast.first[nodeId]
            if status == 'found' or status == 'unknown' and ast.kind[ast.next[receiver]] == 'read' then
                local graph = assert(vm:getNodeGraph(uri, nodeId))
                local hint
                if status == 'unknown' then
                    hint = recordDefault.infer(context, uri, ast, graph, nodeId)
                elseif graph.implicitMethodReads[receiver] then
                    hint = ls.vm.speculateInstanceField(vm, uri, ast, graph, nodeId)
                end
                if hint and recursion == context.recursionCount then
                    return narrowRead(vm, uri, graph, nodeId, hint)
                end
            end
        end
        return value, false
    end
    local graph = assert(vm:getNodeGraph(uri, nodeId))
    local narrowed, ready = narrowRead(vm, uri, graph, nodeId, value)
    if not context.diagnostic and ready and type(narrowed) == 'table' and ast.kind[nodeId] == 'field'
    and graph.implicitMethodReads[ast.first[nodeId]] then
        narrowed = ls.vm.speculateInstanceField(vm, uri, ast, graph, nodeId, narrowed)
    end
    return narrowed, ready
end

--- 在当前上下文中求指定节点的值，可选取指定返回槽位。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId? integer
---@param returnIndex? integer
---@param fieldKey? string 共享全局表只需读取的字段，不缓存为完整接收者
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateNode(context, uri, nodeId, returnIndex, fieldKey)
    local self = context.vm
    local ast = self.files[uri]
    if not ast or not nodeId then
        return nil, false
    end
    local kind = ast.kind[nodeId]
    if kind == 'environment-type' then
        return ls.vm.evaluateType(self, uri, nodeId)
    end
    if kind == 'unpack-source' then
        return ls.vm.evaluateNode(context, uri, ast.data[nodeId], 1, fieldKey)
    end
    local store = context.cache
    local cache = context.fieldQuery?.values or store.values
    if ls.vm.isCall(kind) and returnIndex ~= 0 then
        local results, complete = ls.vm.evaluateNode(context, uri, nodeId, 0)
        if not complete or type(results) ~= 'table' then
            return nil, false
        end
        return ls.vm.selectPackValue(results, returnIndex or 1), true
    end
    if kind == 'varargs' then
        return ls.vm.evaluateVarargs(
            context, uri, ast, nodeId,
            returnIndex ~= 0 and returnIndex or nil
        )
    end
    if kind == 'annotated-expression' then
        local expression = ast.first[nodeId]
        local annotation = ast.next[expression]
        if ast.kind[annotation] ~= 'cat-as' then
            return nil, false
        end
        return ls.vm.evaluateType(self, uri, ast.first[annotation])
    end
    if kind == 'paren' or kind == 'unary' or kind == 'binary' or kind == 'ternary' or kind == 'assignment-operator' then
        return ls.vm.evaluateOperation(context, uri, ast, nodeId, kind)
    end
    if kind == 'field' or kind == 'method' or kind == 'safe-field' or kind == 'safe-method' then
        local cached = cache[uri]?[nodeId]
        if cached ~= nil then
            return cached, true
        end
        local active = context.active[uri] or {}
        if active[nodeId] then
            ls.vm.markRecursion(context)
            return nil, false
        end
        context.active[uri] = active
        active[nodeId] = true
        local deferred = context.deferredWriteCount
        local ok, value, complete = pcall(evaluateFieldRead, context, uri, ast, nodeId)
        active[nodeId] = nil
        if not ok then
            error(value, 0)
        end
        local projection = context.fieldProjection
        if complete and value ~= nil and deferred == context.deferredWriteCount
        and not (projection and projection.uri == uri and projection.receivers?[nodeId]) then
            local values = cache[uri] or {}
            values[nodeId] = value
            cache[uri] = values
        end
        return value, complete
    end
    if kind == 'imaginary' then
        local value = ls.vm.createType('imaginary')
        value.real = 0
        value.imag = ast.data[nodeId]
        return value, true
    end
    if kind == 'integer' and ast.numberSuffixes[nodeId] then
        return ls.vm.typeValue('cdata'), true
    end
    if kind == 'integer' or kind == 'float' or kind == 'boolean' or kind == 'nil' or kind == 'string' then
        return ast.data[nodeId], true
    end
    if kind ~= 'read' and not ls.vm.isCall(kind) and kind ~= 'table' and kind ~= 'function' then
        return nil, false
    end
    local values = cache[uri]
    local cached = values?[nodeId]
    if kind == 'function' and context.fieldQuery and cached == nil then
        local signature = store.values[uri]?[nodeId]
        if ls.vm.isSignature(signature) and not signature.canInferReturns then
            return signature, true
        end
    end
    if cached ~= nil and not (fieldKey and ls.vm.asType(cached)?.classes) then
        return cached, true
    end
    local active = context.active[uri] or {}
    if active[nodeId] then
        ls.vm.markRecursion(context)
        return nil, false
    end
    context.active[uri] = active
    active[nodeId] = true
    local deferred = context.deferredWriteCount
    local evaluate = kind == 'read' and evaluateRead or locals.evaluateInitializer
    local ok, value, complete = pcall(evaluate, context, uri, nodeId, fieldKey)
    active[nodeId] = nil
    if not ok then
        error(value, 0)
    end
    if complete and value ~= nil and not fieldKey and deferred == context.deferredWriteCount then
        values = cache[uri] or {}
        values[nodeId] = value
        cache[uri] = values
    end
    return value, complete
end

--- 对快照节点求值，并区分结果为 nil 与未能完成求值。
---@async
---@param uri Uri
---@param nodeId? integer
---@return VM.Value? value
---@return boolean complete
function M:evaluate(uri, nodeId)
    return self:withEvaluation(ls.vm.evaluateNode, uri, nodeId)
end

--- 展示节点读点可确定的值及表字段。
---@async
---@param uri Uri
---@param nodeId integer
---@param singleQuoted? boolean
---@return string? view
---@return boolean complete
function M:viewValue(uri, nodeId, singleQuoted)
    return self:withEvaluation(function (context) ---@async
        local ast = self.files[uri]
        if not ast or not ast.kind[nodeId] then
            return nil, false
        end
        local value, complete = ls.vm.evaluateNode(context, uri, nodeId)
        if not complete then
            return nil, false
        end
        value, complete = ls.vm.evaluateTableValue(context, uri, ast, value, nil, nil, nodeId)
        if not complete then
            return nil, false
        end
        return ls.vm.viewValue(value, singleQuoted, true), true
    end)
end

--- 对调用节点的全部返回值求值。
---@async
---@param uri Uri
---@param nodeId integer
---@return VM.ValuePack? pack
---@return boolean complete
function M:evaluateReturns(uri, nodeId)
    return self:withEvaluation(function (context) ---@async
        return ls.vm.evaluateNode(context, uri, nodeId, 0)
    end)
end

--- 对声明节点（局部名、形参、循环变量）求值。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@return VM.Value? value
---@return boolean complete
local function declarationValue(context, uri, nodeId)
    local vm = context.vm
    local ast = assert(vm.files[uri])
    local graph = assert(vm:getBindings(uri))
    local declared = graph.declaredTypes[nodeId]
    if declared or graph.parameters[nodeId] then
        return locals.bindingType(vm, uri, ast, graph, nodeId, declared)
    end
    if graph.loopVariables[nodeId] then
        return ls.vm.evaluateLoopVariable(context, uri, ast, graph, nodeId)
    end
    local variadicFunction = graph.varargParameters?[nodeId]
    if variadicFunction then
        return ls.vm.evaluateVariadicValue(vm, uri, ast, graph, variadicFunction)
    end
    local write = graph.globalWrites?[nodeId]
    if write then
        if write.initializer == true then
            return nil, true
        end
        if type(write.initializer) ~= 'number' then
            return nil, false
        end
        local initializer = write.initializer
        return ls.vm.evaluateNode(context, uri, initializer, write.returnIndex)
    end
    local slot = graph.declaredReturnSlots[nodeId]
    if slot then
        return ls.vm.evaluateNode(context, uri, slot.call, slot.index)
    end
    local initializer = graph.initializers[nodeId]
    if initializer == nil then
        initializer = graph.declaredInitializers[nodeId]
    end
    if initializer == false then
        return nil, false
    end
    if not initializer then
        return nil, true
    end
    return ls.vm.evaluateNode(context, uri, initializer)
end

--- 求声明处的值，保留稳定局部变量从方法调用得到的推测。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@return VM.Value?
---@return boolean
function ls.vm.evaluateDeclaration(context, uri, nodeId)
    local recursion = context.recursionCount
    local value, complete = declarationValue(context, uri, nodeId)
    if context.diagnostic then return value, complete end
    if complete and type(value) == 'table'
    or not complete and value == nil and recursion == context.recursionCount then
        local graph = assert(context.vm:getBindings(uri))
        if graph.localOwners[nodeId] then
            local hint = ls.vm.speculateLocalReceiver(context.vm, uri, graph, nodeId, value)
            if complete or hint and recursion == context.recursionCount then return hint, true end
        end
    end
    return value, complete
end

--- 对声明节点求值，并区分结果为 nil 与未能完成求值。
---@async
---@param uri Uri
---@param nodeId integer
---@return VM.Value? value
---@return boolean complete
function M:evaluateDeclaration(uri, nodeId)
    return self:withEvaluation(ls.vm.evaluateDeclaration, uri, nodeId)
end

--- 求字段写入目标写入的值。
---@async
---@param uri Uri
---@param nodeId integer
---@param bindings? table<string, VM.ValuePack?>
---@return VM.Value? value
---@return boolean complete
function M:evaluateFieldWrite(uri, nodeId, bindings)
    local graph = self:getBindings(uri)
    local write = graph?.fieldWritesByNode?[nodeId] or graph?.globalFieldWritesByNode?[nodeId]
    if not write then
        return nil, false
    end
    if write.initializer == true then
        return nil, true
    end
    local initializer = write.initializer
    if type(initializer) ~= 'number' then
        return nil, false
    end
    return self:withEvaluation(function (context) ---@async
        local active = context.active[uri] or {}
        if active[nodeId] then
            ls.vm.markRecursion(context)
            return nil, false
        end
        context.active[uri] = active
        active[nodeId] = true
        local ast = self.files[uri]
        local ok, value, complete
        if bindings and graph and ast and ast.kind[initializer] == 'function' then
            local group = graph.metaOverloads?[initializer]
            if group then
                ok, value, complete = pcall(locals.evaluateMetaOverloads, self, uri, ast, graph, group, bindings)
            else
                ok, value, complete = pcall(ls.vm.evaluateFunction, self, uri, ast, graph, initializer, bindings)
            end
        else
            ok, value, complete = pcall(ls.vm.evaluateNode, context, uri, initializer, write.returnIndex)
        end
        active[nodeId] = nil
        if not ok then
            error(value, 0)
        end
        return value, complete
    end)
end
