local guide = require 'parser.guide'
local appendFlow = require 'vm.flow-append'
local callArguments = require 'vm.call-arguments'

---@param vm VM
---@param signature VM.Signature
---@param position integer
---@return boolean
local function deferredSlot(vm, signature, position)
    if ls.vm.hasImplicitReceiver(vm, signature) then position = position - 1 end
    return position > 0 and ls.vm.signatureParameterAt(signature, position)?.deferred == true
end

---@param signature VM.Signature
---@param slot integer
---@return boolean
local function writesSlot(signature, slot)
    if not signature.effects then return false end
    for _, effect in ipairs(signature.effects) do
        if effect.receiver == slot then return true end
    end
    return false
end

local function mutableSlot(vm, signature, position)
    if ls.vm.hasImplicitReceiver(vm, signature) then
        if position == 1 then return signature.receiver?.mutable == true end
        position = position - 1
    end
    local entry = ls.vm.signatureParameterAt(signature, position)
    return entry?.mutable == true and not entry?.readonly and not writesSlot(signature, position)
end

---@async
local function mayAddElements(vm, signature, position)
    local slot = position
    if ls.vm.hasImplicitReceiver(vm, signature) then slot = slot - 1 end
    if slot <= 0 or writesSlot(signature, slot) then return false end
    local entry = ls.vm.signatureParameterAt(signature, slot)
    if not entry or entry.readonly or not entry.value then return false end
    local item = ls.vm.filterNil(entry.value, false)
    return ls.vm.asType(ls.vm.expandAliases(item))?.array ~= nil
end

---@alias VM.ArgumentEffectTest async fun(vm: VM, signature: VM.Signature, position: integer, uri: Uri, ast: LuaParser.Ast, callee: integer): boolean

---@async
local function changesList(vm, signature, position, uri, ast, callee)
    if mutableSlot(vm, signature, position) then return true end
    if not signature.effects then return false end
    if ls.vm.hasImplicitReceiver(vm, signature) then position = position - 1 end
    for _, effect in ipairs(signature.effects) do
        if effect.receiver == position then
            if not effect.element then return true end
            local value, ready = vm:withEvaluation(ls.vm.evaluateWriteType, uri, ast, callee, signature, effect, effect.expression)
            if not ready or ls.vm.asType(ls.vm.expandAliases(value))?.type ~= 'never' then return true end
        end
    end
    return false
end

local function unknownEffect(test)
    return test ~= mayAddElements and test ~= mutableSlot and test ~= changesList
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param signatures VM.Signature[]
---@param position integer
---@param test VM.ArgumentEffectTest
---@return boolean
local function overloadEffect(context, uri, ast, callee, signatures, position, test)
    local incomplete = test == deferredSlot and position or nil
    local call, complete = ls.vm.evaluateCallArguments(context, uri, ast, callee, incomplete)
    if not complete or not call or call.arguments.alternatives then return unknownEffect(test) end
    local input = callArguments.forContext(call, incomplete)
    local matches = ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, signatures, input)
    if not matches or #matches == 0 then return unknownEffect(test) end
    for _, match in ipairs(matches) do
        if test(context.vm, match, position, uri, ast, callee) then return true end
    end
    return false
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param position integer
---@param value? VM.Value
---@param test VM.ArgumentEffectTest
---@return boolean
local function argumentEffect(vm, uri, ast, callee, position, value, test)
    local callable = ls.vm.resolveCallable(vm, value)
    if not callable then return test ~= deferredSlot and unknownEffect(test) end
    if ls.vm.isSignature(callable) then return test(vm, callable, position, uri, ast, callee) end
    local signatures = callable.signatures
    local result
    for _, signature in ipairs(signatures) do
        local current = test(vm, signature, position, uri, ast, callee)
        if result ~= nil and result ~= current then
            return vm:withEvaluation(overloadEffect, uri, ast, callee, signatures, position, test)
        end
        result = current
    end
    return result == true
end

---@async
local function canSkipWrite(vm, signature, position, uri, ast, callee)
    return not changesList(vm, signature, position, uri, ast, callee)
end

--- 只有所有匹配签名都承诺写入该实参时才认定调用违反只读约束。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param position integer
---@return boolean
function ls.vm.writesArgument(vm, uri, ast, callee, position)
    local value, ready = vm:evaluate(uri, callee)
    return ready and argumentEffect(vm, uri, ast, callee, position, value, canSkipWrite) == false
end

local function mayAddFields(vm, signature, position)
    local slot = position
    if ls.vm.hasImplicitReceiver(vm, signature) then slot = slot - 1 end
    if slot > 0 and ls.vm.signatureParameterAt(signature, slot)?.readonly then return false end
    return not writesSlot(signature, slot)
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param position integer
---@param test VM.ArgumentEffectTest
---@return boolean
local function callMayWrite(context, uri, ast, callee, position, test)
    local value, complete = ls.vm.evaluateNode(context, uri, callee)
    local expanded, resolved
    if complete then expanded, resolved = ls.vm.expandAliases(value) end
    if not resolved then return unknownEffect(test) end
    local union = ls.vm.asUnion(expanded)
    if not union then
        return argumentEffect(context.vm, uri, ast, callee, position, expanded, test)
    end
    for member in union:each() do
        if member and argumentEffect(context.vm, uri, ast, callee, position, member, test) then return true end
    end
    return false
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param receiver integer
---@return boolean
local function mayWriteBeforeCallback(context, uri, ast, graph, receiver)
    local binding = appendFlow.capturedEmptyTable(ast, graph, receiver)
    if not binding then return false end
    local sites = graph.uniqueCalls or ls.vm.indexCallUses(ast, graph)
    local site = sites[graph.readOwners[receiver]]
    if not site or site.position == 0 then return false end
    local callee = site.callee
    local method = ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method'
    local current, position = ast.next[callee], method and 2 or 1
    while current do
        local arg = current
        while ast.kind[arg] == 'paren' do arg = ast.first[arg] end
        if ast.kind[arg] == 'read' and graph.definitions[arg] == binding
        and callMayWrite(context, uri, ast, callee, position, mayAddFields) then
            return true
        end
        current, position = ast.next[current], position + 1
    end
    return false
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver? integer
---@param test VM.ArgumentEffectTest
---@return boolean
---@param depth? integer
local function mayWriteArgument(context, uri, ast, receiver, test, depth)
    if not receiver or ast.kind[receiver] ~= 'read' then return false end
    local graph = context.vm:getGraph(uri)
    if not graph then return false end
    local plan = graph.tableArguments?[receiver]
    while plan do
        for index, step in ipairs(plan.steps) do
            if plan.mask & (1 << (index - 1)) ~= 0
            and (not step.depth or depth and step.depth < depth)
            and callMayWrite(context, uri, ast, step.callee, step.position, test) then
                return true
            end
        end
        plan = plan.previous
    end
    return test == mayAddFields and mayWriteBeforeCallback(context, uri, ast, graph, receiver)
end

--- 按调用实际匹配的签名判断读点前是否显式允许改写这个实参。
---@async
---@param vm VM
---@param uri Uri
---@param changes VM.TableArgument[]
---@param after? integer 只检查断言之后的调用
---@return boolean
function ls.vm.argumentMutated(vm, uri, changes, after)
    local ast = assert(vm.files[uri])
    local start = after and guide.getRange(ast, after)
    for _, step in ipairs(changes) do
        if (not start or guide.getRange(ast, step.callee) > start)
        and vm:withEvaluation(callMayWrite, uri, ast, step.callee, step.position, mutableSlot) then
            return true
        end
    end
    return false
end

--- 检查局部列表在迭代前是否传给可能改写元素的调用。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver integer
---@return boolean
function ls.vm.mayChangeList(context, uri, ast, receiver)
    return mayWriteArgument(context, uri, ast, receiver, changesList)
end

---@async
local function invalidatesElements(vm, signature, position, uri, ast, callee)
    if changesList(vm, signature, position, uri, ast, callee) then return true end
    local offset = ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0
    return position > offset and not ls.vm.signatureParameterAt(signature, position - offset)
end

local function unprotectedSlot(vm, signature, position)
    if ls.vm.hasImplicitReceiver(vm, signature) then
        if position == 1 then return not signature.receiver?.readonly end
        position = position - 1
    end
    return not ls.vm.signatureParameterAt(signature, position)?.readonly or writesSlot(signature, position)
end

--- 追加时排除同时发生的记录写入，其他传参要求明确只读。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param use VM.RecordArgument
---@param node integer
---@return boolean
function ls.vm.preservesRecord(context, uri, ast, use, node)
    local test = use.node == node and invalidatesElements or unprotectedSlot
    return not callMayWrite(context, uri, ast, use.callee, use.position, test)
end

--- 检查局部数组传参前是否存在未知调用或声明的元素改写。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver integer
---@param depth integer
---@return boolean
function ls.vm.mayInvalidateElements(context, uri, ast, receiver, depth)
    return mayWriteArgument(context, uri, ast, receiver, invalidatesElements, depth)
end

--- 仅在未注解局部表缺少字段时检查可达调用是否可能补充未知字段。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver? integer
---@return boolean
function ls.vm.mayWriteTableArgument(context, uri, ast, receiver)
    return mayWriteArgument(context, uri, ast, receiver, mayAddFields)
end

--- 检查局部空表在读点前是否作为可写数组传入调用。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver? integer
---@return boolean
function ls.vm.mayWriteArrayArgument(context, uri, ast, receiver)
    return mayWriteArgument(context, uri, ast, receiver, mayAddElements)
end

--- 按调用实际匹配的形参检查内联回调是否可能延迟执行。
---@async
---@param vm VM
---@param uri Uri
---@param site VM.UniqueCall
---@return boolean
function ls.vm.isDeferredCallback(vm, uri, site)
    local ast = assert(vm.files[uri])
    local kind = ast.kind[site.callee]
    local position = site.position + ((kind == 'method' or kind == 'safe-method') and 1 or 0)
    local value, complete = vm:evaluate(uri, site.callee)
    if not complete then return false end
    local expanded, resolved = ls.vm.expandAliases(value)
    if not resolved then return false end
    local union = ls.vm.asUnion(expanded)
    if not union then return argumentEffect(vm, uri, ast, site.callee, position, expanded, deferredSlot) end
    for _, member in union:each() do
        if member and argumentEffect(vm, uri, ast, site.callee, position, member, deferredSlot) then return true end
    end
    return false
end
