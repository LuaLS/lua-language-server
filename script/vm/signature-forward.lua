---@alias VM.Forwarding { callback: integer, first: integer, pack: string, node: integer, returns?: integer, fallback?: string, acceptsAsync?: boolean }

---@class VM.ForwardedInput
---@field first integer
---@field signature VM.Signature
---@field alternatives? { signatures: VM.Signature[], active: VM.Signature[], groupedParameters?: true }

---@class VM.ForwardedParameters
---@field first integer
---@field signature VM.Signature
---@field forwarding VM.Forwarding
---@field arguments VM.ValuePack
---@field results? VM.ValuePack

---@async
---@param vm? VM
---@param signature VM.Signature
---@param node integer
---@param seen? table<Uri, table<integer, true?>>
---@return boolean
local function nonFunctionBranch(vm, signature, node, seen)
    if not vm or not signature.uri then return false end
    local ast = assert(vm.files[signature.uri])
    local bindings = signature.outerBindings
    for name, constraint in pairs(signature.generics) do
        if ls.vm.signatureUsesGeneric(ast, node, name) then
            if bindings == signature.outerBindings then bindings = ls.util.tableMerge({}, bindings or {}) end
            local value, complete = ls.vm.typeValue('any'), true
            if constraint ~= true then
                value, complete = ls.vm.evaluateGenericConstraint(vm, signature, name, constraint, signature.outerBindings, seen)
            end
            if not complete then return false end
            bindings[name] = { value, n = 1 }
        end
    end
    local value, complete = ls.vm.evaluateType(vm, signature.uri, node, seen, bindings)
    if not complete then return false end
    value, complete = ls.vm.expandAliases(value, seen)
    if not complete then return false end
    local members = ls.vm.asUnion(value) or { value, n = 1 }
    for i = 1, members.n do
        local kind = ls.vm.valueType(members[i])
        if  kind ~= 'nil' and kind ~= 'string' and kind ~= 'boolean' and kind ~= 'table'
        and kind ~= 'number' and kind ~= 'integer' and kind ~= 'float' then
            return false
        end
    end
    return true
end

---@async
---@param vm? VM
---@param ast LuaParser.Ast
---@param signature VM.Signature
---@param node? integer
---@param seen? table<Uri, table<integer, true?>>
---@return integer? callback
---@return string? fallback
local function callbackNode(vm, ast, signature, node, seen)
    if not node then return nil end
    if ast.kind[node] == 'cat-function' then return node end
    local found, others
    local function collect(part) ---@async
        while ast.kind[part] == 'cat-paren' or ast.kind[part] == 'cat-described' or ast.kind[part] == 'cat-optional' do
            part = ast.first[part]
        end
        if not part then return false end
        if ast.kind[part] == 'cat-union' then
            local left = ast.first[part]
            return collect(left) and collect(ast.next[left])
        end
        if ast.kind[part] ~= 'cat-function' then
            others = others or {}
            others[#others+1] = part
            return true
        end
        if found then return false end
        found = part
        return true
    end
    if not collect(node) or not found then return nil end
    local fallback
    for _, part in ipairs(others or {}) do
        local name = ast.data[part]
        if ast.kind[part] == 'cat-name' and signature.generics[name] == true and not signature.genericPacks?[name] then
            if fallback and fallback ~= name then return nil end
            fallback = name
        elseif not nonFunctionBranch(vm, signature, part, seen) then
            return nil
        end
    end
    return found, fallback
end

---@param ast LuaParser.Ast
---@param node integer
---@return string?
---@return integer?
---@return integer?
local function callbackPack(ast, node)
    local params = ast.first[node]
    if ast.kind[params] == 'cat-async-params' then params = ast.next[params] end
    if ast.kind[params] ~= 'cat-params' then return nil end
    local entry = ast.first[params]
    if not entry or ast.next[entry] then return nil end
    local pack = ast.first[entry]
    if ast.kind[pack] == 'cat-entry-name' then pack = ast.next[pack] end
    if ast.kind[pack] ~= 'cat-param-pack' then return nil end
    return ast.data[pack], ast.next[params], pack
end

---@param ast LuaParser.Ast
---@param node? integer
---@return string?
---@return string?
local function callbackPacks(ast, node)
    while ast.kind[node] == 'cat-paren' or ast.kind[node] == 'cat-described' do
        node = ast.first[node]
    end
    if not node or ast.kind[node] ~= 'cat-function' then return nil end
    local input, returns, pack = callbackPack(ast, node)
    if not input or ast.next[pack] or ast.kind[returns] ~= 'cat-returns' or ast.next[returns] then return nil end
    local entry = ast.first[returns]
    if ast.data[entry] ~= 'spread' or ast.next[entry] then return nil end
    local name = ast.first[entry]
    if ast.kind[name] == 'cat-entry-name' then name = ast.next[name] end
    if ast.kind[name] ~= 'cat-name' or ast.next[name] then return nil end
    return input, ast.data[name]
end

---@async
---@param vm VM
---@param source VM.Signature
---@param result VM.Signature
---@return VM.Signature
local function returnedSignature(vm, source, result)
    local full = ls.vm.signatureWithReceiver(vm, source)
    local wrapped = ls.vm.forwardSignature(vm, full, full.returns)
    wrapped.async = result.async
    wrapped.asyncParameters = result.asyncParameters
    wrapped.receiver = full.receiver
    wrapped.returnsSelf = full.returnsSelf
    wrapped.returnAlternatives = full.returnAlternatives
    wrapped.returnCases = full.returnCases
    wrapped.passthrough = full.passthrough
    wrapped.inferredParams = full.inferredParams
    wrapped.inferredReturnCount = full.inferredReturnCount
    wrapped.variadicReturns = full.variadicReturns
    wrapped.variadicReturnPrefix = full.variadicReturnPrefix
    wrapped.noReturn = full.noReturn
    if full.forwarding then
        wrapped.forwarding = ls.vm.forwardingOf(assert(vm.files[assert(full.uri)]), wrapped, vm)
    end
    return wrapped
end

--- 返回函数完整复用同一回调的两个泛型包时，保留后续调用才能选择的签名。
---@async
---@param vm VM
---@param signature VM.Signature
---@param arguments VM.ValuePack
---@param expression integer
---@param result VM.Signature
---@return VM.Signature|VM.OverloadSet|nil
function ls.vm.returnedCallback(vm, signature, arguments, expression, result)
    local ast = assert(vm.files[assert(signature.uri)])
    local input, output = callbackPacks(ast, expression)
    if not input or not output or input == output
    or not signature.genericPacks?[input] or not signature.genericPacks?[output]
    or signature.generics[input] ~= true or signature.generics[output] ~= true
    or signature.genericDefaults?[input] or signature.genericDefaults?[output] then
        return nil
    end
    local position
    for index, entry in ipairs(signature.parameters) do
        if entry.generic and (entry.type == input or entry.type == output) then return nil end
        if entry.expression and (ls.vm.signatureUsesGeneric(ast, entry.expression, input)
        or ls.vm.signatureUsesGeneric(ast, entry.expression, output)) then
            local params, returns = callbackPacks(ast, entry.expression)
            if position or params ~= input or returns ~= output then return nil end
            position = index
        end
    end
    if not position then return nil end
    if ls.vm.hasImplicitReceiver(vm, signature) then position = position + 1 end
    local source, ready = ls.vm.expandAliases(ls.vm.selectPackValue(arguments, position))
    if not ready then return nil end
    if ls.vm.isSignature(source) and source.parameterAlternatives then
        source = ls.vm.resolveCallable(vm, source)
    end
    if ls.vm.isSignature(source) and (next(source.generics) or source.passthrough) then
        return returnedSignature(vm, source, result)
    end
    if ls.vm.isOverloadSet(source) then
        local signatures = {}
        for index, callback in ipairs(source.signatures) do
            signatures[index] = returnedSignature(vm, callback, result)
        end
        local overloads = ls.vm.createOverloadSet(signatures)
        overloads.groupedParameters = source.groupedParameters
        return overloads
    end
    return nil
end

--- 从回调和外层变参共享的泛型包识别转发关系。
---@async
---@param ast LuaParser.Ast
---@param signature VM.Signature
---@param vm? VM
---@param seen? table<Uri, table<integer, true?>>
---@return VM.Forwarding?
function ls.vm.forwardingOf(ast, signature, vm, seen)
    local parameters = signature.parameters
    local tail = parameters[#parameters]
    if not tail?.genericPack then return nil end
    local function identify(i, parameter) ---@async
        local node, fallback = callbackNode(vm, ast, signature, parameter.expression or parameter.sourceType, seen)
        if not node then return nil end
        local name, returns = callbackPack(ast, node)
        if name ~= tail.type then return nil end
        return {
            callback = i, first = #parameters, pack = tail.type, node = node,
            returns = returns, fallback = fallback, acceptsAsync = ast.data[node] == true,
        }
    end
    for i, parameter in ipairs(parameters) do
        local forwarding = identify(i, parameter)
        if forwarding then return forwarding end
    end
    return nil
end

---@async
---@param pack VM.ValuePack
---@param first integer
---@return VM.ValuePack
local function packTail(pack, first)
    if first == 1 then return pack end
    if pack.alternatives then
        local tails = {}
        for index, alternative in ipairs(pack.alternatives) do
            tails[index] = packTail(alternative, first)
        end
        return ls.vm.mergeReturnPacks(tails)
    end
    if pack.variadic and first > pack.n then
        return { pack[pack.n], n = 1, variadic = true }
    end
    local tail = { n = math.max(0, pack.n - first + 1), variadic = pack.variadic }
    table.move(pack, first, pack.n, 1, tail)
    return tail
end

---@class VM.SignatureInference
local Inference = Class 'VM.SignatureInference'

--- 按调用点绑定转发的实参包，并从已选回调的返回位置取得普通泛型和返回包。
---@async
---@param source VM.ForwardedParameters
---@return boolean complete
function Inference:bindForwarded(source)
    local forwarding = source.forwarding
    if not self:bindPack(forwarding.pack, source.arguments) then return false end
    local results = source.results
    if not results or not forwarding.returns then return true end
    local ast = assert(self.vm.files[self.scope.uri])
    local entry, index = ast.first[forwarding.returns], 1
    while entry do
        local node = ast.first[entry]
        if ast.kind[node] == 'cat-entry-name' then node = ast.next[node] end
        local mode = ast.data[entry]
        if mode == 'spread' and ast.kind[node] == 'cat-name' and self.scope.generics[ast.data[node]] then
            return self:bindPack(ast.data[node], packTail(results, index))
        end
        if node and self:usesGeneric(self.scope, node) then
            local value = ls.vm.selectPackValue(results, index)
            if not self:inferCompoundArgument(self.scope, node, value, nil, 'returns') then return false end
        end
        index, entry = index + 1, ast.next[entry]
    end
    return true
end

--- 截取转发给内层调用的实参，保留字面量和表值的来源。
---@async
---@param call VM.CallArguments
---@param first integer
---@return VM.CallArguments
function ls.vm.forwardedCall(call, first)
    local values = call.arguments
    local tail = packTail(values, first)
    ---@type VM.ParameterQuery?
    local query = call.parameterQuery
    if query and values.alternatives and tail.alternatives and #values.alternatives ~= #tail.alternatives then
        query = {}
    end
    local literals = {}
    if call.tableLiterals then
        table.move(call.tableLiterals, first, values.n, 1, literals)
    end
    local bases = call.literalBases and table.move(call.literalBases, first, values.n, 1, {})
    local position = call.editingArgument
    return {
        arguments = tail,
        ambiguousCallbacks = call.ambiguousCallbacks and table.move(call.ambiguousCallbacks, first, values.n, 1, {}),
        incompleteTail = call.incompleteTail,
        signatureHelp = call.signatureHelp,
        editingArgument = position and position >= first and position - first + 1 or nil,
        tableLiterals = literals,
        literalBases = bases,
        tableValueNodes = call.tableValueNodes,
        deferredCallbacks = call.deferredCallbacks,
        parameterQuery = query,
    }
end

---@async
---@param vm VM
---@param signature VM.Signature
---@param forwarding VM.Forwarding
---@param arguments VM.ValuePack
---@return VM.Signature?
local function callbackContract(vm, signature, forwarding, arguments)
    local inference = New 'VM.SignatureInference' (vm, signature)
    if not inference:bindReceiver({ n = 0 }) then return nil end
    local bindings = ls.util.tableMerge({}, signature.outerBindings or {})
    for name in pairs(signature.generics) do
        local binding = inference.constraints[name] or { ls.vm.typeValue('any'), n = 1 }
        if name == forwarding.pack or signature.genericPacks?[name] then
            local pack = name == forwarding.pack and arguments or { binding[1], n = 1, variadic = true }
            binding = { ls.vm.createTuple(pack), n = 1, genericPack = pack }
        end
        bindings[name] = binding
    end
    return (ls.vm.evaluateFunctionType(vm, assert(signature.uri), forwarding.node, nil, bindings))
end

---@param signature VM.Signature
---@param forwarding VM.Forwarding
---@param name string
---@return VM.Signature
local function fallbackSignature(signature, forwarding, name)
    local instance = ls.util.tableMerge({}, signature)
    instance.forwarding = nil
    instance.parameters = ls.util.tableMerge({}, signature.parameters)
    local entry = ls.util.tableMerge({}, signature.parameters[forwarding.callback])
    entry.expression, entry.type, entry.generic = nil, name, true
    instance.parameters[forwarding.callback] = entry
    return instance
end

--- 查询指定形参的异步契约，假值表示允许异步回调且不传播。
---@param signature VM.Signature
---@param index integer
---@return boolean?
function ls.vm.asyncParameter(signature, index)
    if signature.asyncSlots then return signature.asyncSlots[index] end
    return signature.asyncParameters?[signature.parameters[index]?.name]
end

---@param instance VM.Signature
---@param selected VM.Signature
---@param first integer
local function projectAsync(instance, selected, first)
    if not instance.asyncParameters and not selected.asyncParameters and not selected.asyncSlots then return end
    local slots = {}
    for index = 1, first - 1 do
        slots[index] = ls.vm.asyncParameter(instance, index)
    end
    for index = 1, #selected.parameters do
        if ls.vm.asyncParameter(selected, index) ~= nil then slots[first + index - 1] = false end
    end
    instance.asyncSlots = slots
end

---@async
---@param vm VM
---@param active VM.Signature[]
---@param preferred? integer
---@param arguments VM.ValuePack
---@return boolean
local function callbackYields(vm, active, preferred, arguments)
    for index = preferred and 2 or 1, #active do
        local candidate = active[index]
        if candidate.async then return true end
        if candidate.asyncParameters then
            local full = ls.vm.signatureForCall(vm, candidate, false)
            for i, entry in ipairs(full.parameters) do
                if ls.vm.asyncParameter(full, i)
                and (entry.callbackAsync or entry.callbackAsync == nil and ls.vm.isAsyncCallback(arguments[i])) then
                    return true
                end
            end
        end
    end
    return false
end

---@param instance VM.Signature
---@param selected VM.Signature
---@param first integer
local function copyParameters(instance, selected, first)
    table.move(selected.parameters, 1, #selected.parameters, first, instance.parameters)
    instance.variadic = selected.variadic
    instance.variadicType = selected.variadicType
    instance.variadicValue = selected.variadicValue
    instance.variadicSource = selected.variadicSource
    instance.variadicName = selected.variadicName
    instance.variadicDeferred = selected.variadicDeferred
    instance.variadicReadonly = selected.variadicReadonly
    instance.variadicMutable = selected.variadicMutable
end

---@param vm VM
---@param first integer
---@param signatures VM.Signature[]
---@param active VM.Signature[]
---@param index integer
---@param preferred? integer
---@param grouped? true
---@return VM.ForwardedInput?
local function inputSource(vm, first, signatures, active, index, preferred, grouped)
    local original = signatures[index]
    local input = active[index].forwardedInput
    if input then
        local receiver = ls.vm.hasImplicitReceiver(vm, original)
        for i = preferred and 2 or 1, #signatures do
            local other = active[i].forwardedInput
            if not other or other.signature ~= input.signature or other.first ~= input.first
            or ls.vm.hasImplicitReceiver(vm, signatures[i]) ~= receiver then
                return nil
            end
        end
        return {
            first = first + (receiver and 1 or 0) + input.first - 1,
            signature = input.signature,
            alternatives = input.alternatives,
        }
    end
    if #signatures == 1 then
        if not original.forwarding and next(original.generics) then
            return { first = first, signature = original }
        end
        return nil
    end
    for _, candidate in ipairs(signatures) do
        if candidate.forwarding then return nil end
    end
    return {
        first = first,
        signature = original,
        alternatives = { signatures = signatures, active = active, groupedParameters = grouped },
    }
end

---@async
local function specialize(context, uri, ast, callee, signature, call, forwarding)
    local offset = ls.vm.hasImplicitReceiver(context.vm, signature) and 1 or 0
    local callback = call.arguments[forwarding.callback + offset]
    local callable = ls.vm.resolveCallable(context.vm, callback)
    if not callable then return signature end
    local inner = ls.vm.forwardedCall(call, forwarding.first + offset)
    local signatures = callable.signatures or { callable }
    if #signatures > 1 then
        signatures = ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, signatures, inner)
        if not signatures or not signatures[1] then return signature end
    end
    local returns, active, first = {}, {}, nil
    for index, candidate in ipairs(signatures) do
        local result = ls.vm.evaluateSignatureCall(context, uri, ast, callee, candidate, inner)
        local resolved = result?.signature or candidate
        if inner.parameterQuery and candidate.forwarding and inner.arguments.alternatives and result and not result.signature then
            resolved = ls.vm.forwardedSignature(context, uri, ast, callee, candidate, inner)
        end
        active[index] = resolved
        if result then
            first = first or index
            returns[#returns+1] = ls.vm.unresolvedCallbackReturns(resolved) or result
        end
    end
    local preferred
    if inner.parameterQuery and #signatures > 1 and callee then
        preferred = ls.vm.forwardedOverride(context, uri, ast, callee, signatures, active, inner)
    end
    local index = preferred or first or 1
    local original = signatures[index]
    local declaration = ls.vm.signatureForCall(context.vm, original, false)
    local selected = active[index] == original and declaration
                  or ls.vm.signatureForCall(context.vm, active[index], false)
    local fallback = forwarding.fallback
    if fallback then
        local expected = callbackContract(context.vm, signature, forwarding, inner.arguments)
        if expected and ls.vm.signatureCanCast(selected, expected) == false then
            return fallbackSignature(signature, forwarding, fallback)
        end
    end
    local instance = ls.util.tableMerge({}, signature)
    instance.forwarding = nil
    if inner.signatureHelp then
        instance.forwardedView = selected
        instance.forwardedOverloads = selected.forwardedOverloads or callable.signatures and #callable.signatures > 1
    elseif inner.parameterQuery then
        instance.forwardedInput = inputSource(context.vm, forwarding.first, signatures, active, index, preferred, callable.groupedParameters)
    end
    instance.forwardedParameters = {
        first = forwarding.first,
        signature = declaration,
        forwarding = forwarding,
        arguments = inner.arguments,
        results = #returns == 1 and returns[1] or #returns > 1 and ls.vm.mergeReturnPacks(returns) or nil,
    }
    instance.parameters = table.move(signature.parameters, 1, forwarding.first-1, 1, {})
    instance.parameters[forwarding.callback] = {
        name = signature.parameters[forwarding.callback].name,
        deferred = signature.parameters[forwarding.callback].deferred,
        readonly = signature.parameters[forwarding.callback].readonly,
        mutable = signature.parameters[forwarding.callback].mutable,
        type = 'function', value = callback, bound = true,
    }
    if inner.parameterQuery and not inner.signatureHelp then
        local entry = instance.parameters[forwarding.callback]
        entry.acceptsAsync = forwarding.acceptsAsync
        entry.callbackAsync = callbackYields(context.vm, active, preferred, inner.arguments)
        projectAsync(instance, selected, forwarding.first)
    end
    copyParameters(instance, selected, forwarding.first)
    local inputs = call.arguments
    if call.signatureHelp and inputs.alternatives then
        local view = ls.util.tableMerge({}, call)
        view.arguments = table.move(inputs, 1, inputs.n, 1, { n = inputs.n, variadic = inputs.variadic })
        local projected = ls.vm.evaluateSignatureCall(context, uri, ast, callee, instance, view)
        return projected?.signature or instance
    end
    return instance
end

--- 按本次转发实参选择回调签名，重用其形参和返回序列。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee? integer
---@param signature VM.Signature
---@param call VM.CallArguments
---@return VM.Signature
function ls.vm.forwardedSignature(context, uri, ast, callee, signature, call)
    local forwarding = signature.forwarding
    if not forwarding or context.forwarding?[signature] then return signature end
    if call.signatureHelp and not call.parameterQuery then call.parameterQuery = {} end
    if call.parameterQuery and (not call.arguments.variadic or call.arguments.n > 1) then
        local count = call.arguments.n
        local cache = call.parameterQuery[count] or {}
        call.parameterQuery[count] = cache
        if cache[signature] then return cache[signature] end
        cache[signature] = signature
        local result = specialize(context, uri, ast, callee, signature, call, forwarding)
        cache[signature] = result
        return result
    end
    local active = context.forwarding or {}
    context.forwarding = active
    active[signature] = true
    local result = specialize(context, uri, ast, callee, signature, call, forwarding)
    active[signature] = nil
    return result
end

---@param vm VM
---@param signature VM.Signature
---@param position integer
---@return boolean
local function openCallback(vm, signature, position)
    local uri = signature.uri
    if not uri then return false end
    local ast = vm.files[uri]
    if not ast or ast.kind[signature.node] ~= 'function' then return false end
    local annotation = vm:getBindings(uri)?.signatures[signature.node]
    if not annotation or not ls.vm.hasOverloads(ast, annotation) then return false end
    local parameter = ls.vm.signatureForCall(vm, signature, false).parameters[position]
    if not parameter or parameter.expression or parameter.type ~= 'function' then return false end
    local value = parameter.value
    if not ls.vm.isSignature(value) then return value == nil or ls.vm.asType(value)?.type == 'function' end
    local output = value.returns[1]
    if output and (output.type ~= 'any' or output.expression or not (output.spread or output.variadic)) then return false end
    local first = value.parameters[1]
    return first ~= nil and first.variadic == true and first.type == 'any' and not first.expression
end

---@param vm? VM
---@param signatures VM.Signature[]
---@param position integer
---@param selected? boolean
---@return integer?
local function commonFirst(vm, signatures, position, selected)
    local first
    for _, signature in ipairs(signatures) do
        local forwarding = signature.forwarding
        if not forwarding then
            if selected and vm and openCallback(vm, signature, position) then goto continue end
            return nil
        end
        local offset = vm and ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0
        if forwarding.callback + offset ~= position then return nil end
        local start = forwarding.first + offset
        if first and first ~= start then return nil end
        first = start
        ::continue::
    end
    return first
end

--- 按唯一读点将转发的实参位置映射到未注解的回调形参。
---@param callable VM.Value
---@param position integer
---@param index integer
---@param vm? VM
---@return integer?
function ls.vm.forwardedPosition(callable, position, index, vm)
    if not ls.vm.isFunctionSignature(callable) then return nil end
    local first = commonFirst(vm, callable.signatures or { callable }, position)
    return first and first + index - 1 or nil
end

--- 用筛选后重载共同转发的实参确定回调输入。
---@async
---@param vm VM
---@param matches VM.Signature[]
---@param position integer
---@param arguments VM.ValuePack
---@return VM.Signature?
function ls.vm.forwardedInputs(vm, matches, position, arguments)
    local first = commonFirst(vm, matches, position, true)
    if not first then return nil end
    return (ls.vm.expandSignaturePacks {
        parameters = { { type = 'any', pack = packTail(arguments, first) } },
        returns = {},
        generics = {},
    })
end

--- 按包装函数声明的返回契约检查已选回调的实际结果，不重复检查其转发输入。
---@async
---@param vm VM
---@param signature VM.Signature
---@param source VM.ForwardedParameters
---@param comparisons table<any, any>
---@return VM.Signature? expected 不匹配时的预期签名
function ls.vm.forwardedReturnMismatch(vm, signature, source, comparisons)
    local results = source.results
    local forwarding = source.forwarding
    if not results or not forwarding.returns then return nil end
    local uri = assert(signature.uri)
    local ast = assert(vm.files[uri])
    local first = ast.first[forwarding.returns]
    if not first then return nil end
    local child = ast.first[first]
    if ast.kind[child] == 'cat-entry-name' then child = ast.next[child] end
    if ast.data[first] == 'spread' and ast.kind[child] == 'cat-name'
    and signature.generics[ast.data[child]] == true then return nil end
    local expected = callbackContract(vm, signature, forwarding, source.arguments)
    if not expected then return nil end
    if ls.vm.acceptsReturnPack(expected, results, comparisons) ~= false then return nil end
    expected.parameters = source.signature.parameters
    expected.variadic = source.signature.variadic
    expected.variadicType = source.signature.variadicType
    expected.variadicValue = source.signature.variadicValue
    return expected
end

--- 确定比宽主签名更具体、且已从本次回调取得形参的转发重载。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param signatures VM.Signature[]
---@param active VM.Signature[]
---@param call VM.CallArguments
---@return integer? index
function ls.vm.forwardedOverride(context, uri, ast, callee, signatures, active, call)
    local vm, base = context.vm, signatures[1]
    if not base.variadic or base.variadicType and base.variadicType ~= 'any' then return nil end
    local position
    for index, signature in ipairs(signatures) do
        local forwarding = signature.forwarding
        if forwarding and active[index].parameters[forwarding.callback]?.bound then
            local offset = ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0
            position = forwarding.callback + offset
            break
        end
    end
    if not position or not openCallback(vm, base, position) then return nil end
    local matches = ls.vm.selectCallbackOverloads(context, uri, ast, callee, signatures, ls.util.tableMerge({}, call), position)
    if not matches then return nil end
    local first = commonFirst(vm, matches, position, true)
    if not first then return nil end
    local parameters = ls.vm.signatureForCall(vm, base, false).parameters
    for index = first, #parameters do
        local entry = parameters[index]
        if not entry.optional or entry.type ~= 'any' or entry.expression then return nil end
    end
    local selected = {}
    for _, match in ipairs(matches) do selected[match] = true end
    for index, candidate in ipairs(signatures) do
        local forwarding = candidate.forwarding
        if forwarding and selected[candidate] and active[index].parameters[forwarding.callback]?.bound then
            return index
        end
    end
    return nil
end

---@param vm VM
---@param signatures VM.Signature[]
---@return VM.Signature|VM.OverloadSet
local function parameterChoices(vm, signatures)
    if #signatures == 1 and not signatures[1].forwardedInput?.alternatives then return signatures[1] end
    local choices = {}
    local grouped = true
    for _, signature in ipairs(signatures) do
        local input = signature.forwardedInput
        local alternatives = input?.alternatives
        if not alternatives?.groupedParameters then grouped = nil end
        if input and alternatives then
            for index, declaration in ipairs(alternatives.signatures) do
                local variant = ls.util.tableMerge({}, signature)
                variant.parameters = table.move(signature.parameters, 1, input.first - 1, 1, {})
                variant.forwardedInput = { first = input.first, signature = declaration }
                local source = signature.forwardedParameters
                if source and source.first == input.first then
                    variant.forwardedParameters = ls.util.tableMerge({}, source)
                    variant.forwardedParameters.signature = ls.vm.signatureForCall(vm, declaration, false)
                end
                local selected = ls.vm.signatureForCall(vm, alternatives.active[index], false)
                projectAsync(variant, selected, input.first)
                copyParameters(variant, selected, input.first)
                choices[#choices+1] = variant
            end
        else
            choices[#choices+1] = signature
        end
    end
    if #choices == 1 then return choices[1] end
    local overloads = ls.vm.createOverloadSet(choices)
    overloads.groupedParameters = grouped
    return overloads
end

--- 为当前调用的诊断取出实际转发的回调形参，后续检查共用同一结果。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param callable? VM.Signature|VM.OverloadSet
---@return VM.Signature|VM.OverloadSet|nil
function ls.vm.callSiteParameters(vm, uri, ast, callee, callable)
    if not callable then return nil end
    local signatures = callable.signatures
    if not callable.forwarding then
        if not signatures then return callable end
        local found = false
        for _, candidate in ipairs(signatures) do
            if candidate.forwarding then found = true break end
        end
        if not found then return callable end
    end
    return vm:withEvaluation(function (context) ---@async
        local call = ls.vm.evaluateCallArguments(context, uri, ast, callee)
        if not call then return callable end
        call.parameterQuery = {}
        if ls.vm.isSignature(callable) then
            return parameterChoices(vm, { ls.vm.forwardedSignature(context, uri, ast, callee, callable, call) })
        end
        local result = {}
        for index, candidate in ipairs(callable.signatures) do
            result[index] = ls.vm.forwardedSignature(context, uri, ast, callee, candidate, call)
        end
        if ls.vm.forwardedOverride(context, uri, ast, callee, callable.signatures, result, call) then
            table.remove(result, 1)
        end
        return parameterChoices(vm, result)
    end)
end

--- 按调用签名的形参位置找原始声明，转发位置沿用回调的类型参数和声明文件。
---@param signature VM.Signature
---@param index integer
---@return VM.Signature
---@return VM.SignatureEntry?
function ls.vm.parameterOrigin(signature, index)
    local source = signature.forwardedParameters
    if source and index >= source.first and not source.signature.forwarding then
        index = index - source.first + 1
        signature = source.signature
    end
    return signature, index > 0 and ls.vm.signatureParameterAt(signature, index) or nil
end
