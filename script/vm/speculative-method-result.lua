---@alias VM.MethodCandidate { owner: VM.Type, signature: VM.Signature }
---@alias VM.MethodResultHint { methods: VM.MethodCandidate[], value: VM.Value }
---@alias VM.MethodCandidates async fun(vm: VM, uri: Uri, key: string): VM.MethodCandidate[]?

---@class VM
---@field methodResultHints? table<Uri, table<string, VM.MethodResultHint>>

---@async
---@param vm VM
---@param uri Uri
---@param signature VM.Signature
---@return VM.Type?
---@return boolean? optional
local function resultClass(vm, uri, signature)
    if signature.returnsInferred or signature.returnsSelf or signature.returnCases
    or signature.returnAlternatives or signature.variadicReturns or signature.forwarding
    or signature.parameterAlternatives or signature.variadic or next(signature.generics)
    or ls.vm.isSpeculative(signature) or not ls.vm.hasImplicitReceiver(vm, signature) then return nil end
    local entries = ls.vm.returnEntries(signature)
    if #entries ~= 1 or entries[1].variadic or entries[1].spread then return nil end
    local value = ls.vm.declaredReturnAt(vm, signature, 1)
    local member, hasValue, optional, complete = ls.vm.splitNil(value)
    if not complete or not hasValue or ls.vm.isSpeculative(member) then return nil end
    local result = ls.vm.asType(member)
    if not result?.classes or result.arguments or ls.vm.isBasicType(result.type) then return nil end
    if not ls.vm.sameTypeDeclarations(result.classes, vm:getTypeDeclarations(uri, result.type)) then return nil end
    return result, optional
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param key string
---@param find VM.MethodCandidates
---@return VM.MethodResultHint?
local function commonResult(context, uri, key, find)
    local vm = context.vm
    local cached = vm.methodResultHints?[uri]?[key]
    if cached then return cached end
    local generation, recursion = vm.generation, context.recursionCount
    local methods = find(vm, uri, key)
    if not methods then return nil end
    local common, optional
    for _, method in ipairs(methods) do
        local result, nullable = resultClass(vm, uri, method.signature)
        if not result or common and not ls.vm.sameTypeMember(common, result) then return nil end
        common = result
        optional = optional or nullable
    end
    if not common or recursion ~= context.recursionCount or generation ~= vm.generation then return nil end
    local result = ls.vm.createUnion()
    result:add(common)
    if optional then result:add(nil) end
    local value = result:result()
    if value == nil then return nil end
    ---@type VM.MethodResultHint
    local hint = { methods = methods, value = value }
    if not context.fieldQuery then
        vm.methodResultHints = vm.methodResultHints or {}
        local cache = vm.methodResultHints[uri] or {}
        cache[key] = hint
        vm.methodResultHints[uri] = cache
    end
    return hint
end

---@param value? VM.Value
---@return boolean broad
---@return VM.Type? known
local function receiverType(value)
    local union = ls.vm.asUnion(value)
    if not union then
        local member = ls.vm.asType(value)
        return member?.type == 'any' or member?.truthyOrigin == 'any'
    end
    if union.n > 4 then return false end
    local broad, known = false, nil
    for _, member in union:each() do
        local class = ls.vm.asType(member)
        if class?.type == 'any' or class?.truthyOrigin == 'any' then
            broad = true
        elseif not ls.vm.isNilMember(member) and ls.vm.speculativeBase(member) ~= false then
            if known or not class?.classes or class.arguments then return false end
            known = class
        end
    end
    return broad, known
end

--- 检查同名方法的可见声明和本次实参，只给共同的单返回值添加推测标记。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param find VM.MethodCandidates
---@return VM.ValuePack?
local function methodResult(context, uri, ast, callee, find)
    local receiver = ast.first[callee]
    local key = receiver and ls.vm.getFixedFieldKey(ast, receiver)
    if type(key) ~= 'string' or not context.vm.declarations['field-write:' .. key] then return nil end
    local root = receiver
    while ast.kind[root] == 'field' or ast.kind[root] == 'paren' do
        local parent = ast.first[root]
        if ast.kind[root] == 'field' and ls.vm.getFixedFieldKey(ast, parent) == nil then return nil end
        root = parent
    end
    if ast.kind[root] ~= 'read' or not context.vm:getBindings(uri)?.definitions[root] then return nil end
    local value, ready = ls.vm.evaluateNode(context, uri, receiver)
    if not ready then return nil end
    local broad, known = receiverType(value)
    if not broad then return nil end
    local hint = commonResult(context, uri, key, find)
    if not hint then return nil end
    local call, complete = ls.vm.evaluateCallArguments(context, uri, ast, callee)
    if not complete or not call or call.arguments.variadic then return nil end
    local matched = not known
    for _, method in ipairs(hint.methods) do
        if known and ls.vm.sameTypeMember(known, method.owner) then matched = true end
        local selected = ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, { method.signature }, call, true)
        if not selected?[1] then return nil end
    end
    if not matched then return nil end
    return ls.vm.speculatePack { n = 1, hint.value }
end

return methodResult
