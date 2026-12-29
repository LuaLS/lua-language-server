---@alias VM.TupleInput { expression: integer, length: integer, branch?: integer, alternatives?: integer }
---@alias VM.ArgumentSource { uri: Uri, node: integer }
---@alias VM.SignatureEntry { argumentSource?: VM.ArgumentSource, tupleInput?: VM.TupleInput, bound?: true, name?: string, type: string, value?: VM.Value, inputValue?: VM.Value, optional?: true, deferred?: true, readonly?: true, mutable?: true, variadic?: boolean, repeated?: true, spread?: boolean, generic?: true, genericPack?: true, typeNameExpression?: integer, expression?: integer, sourceType?: integer|false, pack?: VM.ValuePack, acceptsAsync?: boolean, callbackAsync?: boolean }

---@class VM.Signature
---@field completionWrite? integer # 仅补全列表使用，详情按此写入重新求值
---@field displayBindings? table<string, string> # 部分实例化的签名帮助使用的类型文本
---@field forwardedView? VM.Signature # 签名帮助中转发参数的原始展示上下文
---@field forwardedOverloads? boolean
---@field [table] boolean?
---@field fieldDepth? integer # 合并函数字段时相对首个声明的继承深度
---@field uri? Uri
---@field node? integer # 创建该函数值的函数字面量或函数类型注解
---@field name? string
---@field parameters VM.SignatureEntry[]
---@field receiver? VM.SignatureEntry
---@field methodOrigin? { uri: Uri, node: integer } # 异文件重载别名对应的方法声明
---@field returnsSelf? true
---@field returns VM.SignatureEntry[]
---@field generics table<string, true|integer>
---@field genericPacks? table<string, true>
---@field genericDefaults? table<string, integer>
---@field outerBindings? table<string, VM.ValuePack?>
---@field forwarding? VM.Forwarding
---@field forwardedParameters? VM.ForwardedParameters
---@field forwardedInput? VM.ForwardedInput
---@field checkedInputs? table<integer, VM.SignatureEntry> # 仅参数诊断使用的逐位置约束
---@field parameterAlternatives? VM.SignatureEntry[][]
---@field returnAlternatives? VM.ValuePack[]
---@field returnCases? VM.ReturnCases
---@field variadic? boolean
---@field variadicName? string
---@field variadicDeferred? true
---@field variadicReadonly? true
---@field variadicMutable? true
---@field variadicType? string
---@field variadicValue? VM.Value
---@field variadicExpression? integer
---@field variadicSource? VM.ArgumentSource
---@field noReturn? true
---@field async? true
---@field asyncParameters? table<string, true>
---@field asyncSlots? table<integer, boolean> # 转发后的形参是否向本层传播异步调用
---@field nodiscard? true
---@field narrowArguments? table<integer, VM.NarrowArgument>
---@field constructorView? true # 工厂类上返回自身实例的类重载
---@field classFactory? { index: integer, node: integer, generic?: string, typed?: true, prototype?: true, arguments?: table<integer, string> }
---@field canInferReturns? true
---@field returnsInferred? true
---@field returnedTables? table<table, VM.ReturnedTablePlan>
---@field inferredReturnCount? integer
---@field variadicReturns? true
---@field variadicReturnPrefix? integer

local signatureKind = {}
---@type VM.AnnotationHelpers
local annotation = require 'vm.annotation'
local classCall = require 'vm.generic-class-call'
local returnedTable = require 'vm.returned-table'
local hasTypeArgumentCountError = require 'vm.signature-arity'
---@type table<LuaParser.Ast, table<integer, integer[]>>
local groupsBySnapshot = setmetatable({}, { __mode = 'k' })
---@class VM.SignatureInference
local Inference = Class 'VM.SignatureInference'

--- 判断值是否为函数签名。
---@generic T: VM.Value?
---@param value T
---@return Is<T, VM.Signature>
function ls.vm.isSignature(value)
    return type(value) == 'table' and value[signatureKind] == true
end

--- 判断函数类型注解是否显式列出方法接收者。
---@param ast LuaParser.Ast
---@param signature VM.Signature
---@return boolean
function ls.vm.hasExplicitReceiver(ast, signature)
    local first = signature.parameters[1]
    return ast.kind[signature.node] == 'cat-function'
       and (first?.name == 'self' or first?.type == 'self')
end

--- 复用原函数的参数和泛型作用域，以指定返回槽构造独立的调用签名。
---@param vm VM
---@param source VM.Signature
---@param returns VM.SignatureEntry[]
---@param omitReceiver? boolean
---@return VM.Signature
function ls.vm.forwardSignature(vm, source, returns, omitReceiver)
    local parameters = source.parameters
    local first = parameters[1]
    if omitReceiver and (first?.name == 'self' or first?.type == 'self') then
        local ast = source.uri and vm.files[source.uri]
        if not ast or ast.kind[source.node] == 'cat-function' or not ls.vm.isMethodSignature(vm, source) then
            parameters = table.move(parameters, 2, #parameters, 1, {})
        end
    end
    return {
        [signatureKind] = true,
        uri = source.uri,
        fieldDepth = source.fieldDepth,
        async = source.async,
        asyncParameters = source.asyncParameters,
        parameters = parameters,
        returns = returns,
        generics = source.generics,
        genericPacks = source.genericPacks,
        genericDefaults = source.genericDefaults,
        outerBindings = source.outerBindings,
        variadic = source.variadic,
        variadicName = source.variadicName,
        variadicDeferred = source.variadicDeferred,
        variadicReadonly = source.variadicReadonly,
        variadicMutable = source.variadicMutable,
        variadicType = source.variadicType,
        variadicValue = source.variadicValue,
        variadicExpression = source.variadicExpression,
        variadicSource = source.variadicSource,
    }
end

--- 返回实参位置对应的固定或变参签名槽。
---@param signature VM.Signature
---@param index integer
---@return VM.SignatureEntry?
function ls.vm.signatureParameterAt(signature, index)
    local parameter = signature.parameters[index]
    if parameter then
        return parameter
    end
    local last = signature.parameters[#signature.parameters]
    if last?.variadic or last?.spread then
        return last
    end
    if signature.variadic then
        local name = signature.variadicType or 'any'
        return {
            type = name,
            value = signature.variadicValue,
            expression = signature.variadicExpression,
            argumentSource = signature.variadicSource,
            deferred = signature.variadicDeferred,
            readonly = signature.variadicReadonly,
            mutable = signature.variadicMutable,
            generic = signature.variadicValue == nil and signature.generics[name] ~= nil or nil,
        }
    end
end

---@param ast LuaParser.Ast
---@param nodeId? integer
---@return integer?
local function unwrapSignatureType(ast, nodeId)
    while ast.kind[nodeId] == 'cat-paren' or ast.kind[nodeId] == 'cat-described' do
        nodeId = ast.first[nodeId]
    end
    return nodeId
end

---@param ast LuaParser.Ast
---@param annotation integer
---@return true?
function ls.vm.declaresNeverReturn(ast, annotation)
    local entry = ast.first[annotation]
    if ast.kind[annotation] == 'cat-function' then
        while entry and ast.kind[entry] ~= 'cat-returns' do
            entry = ast.next[entry]
        end
        entry = entry and ast.first[entry]
    end
    while entry do
        if not ast.data[entry] and (ast.kind[entry] == 'cat-return-entry' or ast.kind[entry] == 'cat-return') then
            local value = ast.first[entry]
            if ast.kind[value] == 'cat-entry-name' then
                value = ast.next[value]
            end
            value = unwrapSignatureType(ast, value)
            if ast.kind[value] == 'cat-name' and ast.data[value] == 'never' then
                return true
            end
        end
        entry = ast.next[entry]
    end
end

---@param ast LuaParser.Ast
---@param nodeId? integer
---@param generics table<string, true|integer>
---@return string? name
---@return string prefix
---@return string suffix
local function typeNameGeneric(ast, nodeId, generics)
    local template = ast.first[nodeId]
    if ast.kind[nodeId] == 'cat-name' and ast.kind[template] == 'cat-template' and not ast.next[template] then
        local prefix, name, suffix = ast.data[nodeId]:match('^([^`]*)`([^`]+)`([^`]*)$')
        if name and generics[name] then
            return name, prefix, suffix
        end
    end
    return nil, '', ''
end

---@param ast LuaParser.Ast
---@param node? integer
---@param generics table<string, true|integer>
---@return string?
local function factoryTypeParameter(ast, node, generics)
    node = unwrapSignatureType(ast, node)
    if ast.kind[node] == 'cat-union' then
        local left = ast.first[node]
        return factoryTypeParameter(ast, left, generics) or factoryTypeParameter(ast, ast.next[left], generics)
    end
    local name, prefix, suffix = typeNameGeneric(ast, node, generics)
    if prefix == '' and suffix == '' then return name end
    return nil
end

---@async
---@param ast LuaParser.Ast
---@param nodeId? integer
---@return boolean
local function isFixedSignatureType(ast, nodeId)
    nodeId = unwrapSignatureType(ast, nodeId)
    local kind = ast.kind[nodeId]
    return kind == 'cat-name'
        or kind == 'cat-integer'
        or kind == 'cat-string'
        or kind == 'cat-boolean'
        or kind == 'cat-array'
        or kind == 'cat-index'
        or kind == 'cat-tuple'
        or kind == 'cat-table'
        or kind == 'cat-generic'
        or kind == 'cat-call'
        or ls.vm.indexTableNodes(ast, nodeId) ~= nil
        or kind == 'cat-function'
        or kind == 'cat-optional'
        or kind == 'cat-maybe'
        or kind == 'cat-union'
        or kind == 'cat-intersection'
        or kind == 'cat-subtract'
end

---@async
---@param ast LuaParser.Ast
---@param nodeId? integer
---@param generics table<string, true|integer>
---@return boolean
local function usesGeneric(ast, nodeId, generics)
    nodeId = unwrapSignatureType(ast, nodeId)
    local kind = ast.kind[nodeId]
    if kind == 'cat-name' or kind == 'cat-param-pack' then
        return generics[ast.data[nodeId]] ~= nil
            or typeNameGeneric(ast, nodeId, generics) ~= nil
    end
    if kind == 'cat-generic' or kind == 'cat-call' then
        local argument = ast.next[ast.first[nodeId]]
        while argument do
            if usesGeneric(ast, argument, generics) then
                return true
            end
            argument = ast.next[argument]
        end
        return false
    end
    if kind == 'cat-index' then
        local base = ast.first[nodeId]
        return usesGeneric(ast, base, generics)
            or usesGeneric(ast, ast.next[base], generics)
    end

    local indexFields = ls.vm.indexTableFieldNodes(ast, nodeId)
    if indexFields then
        for _, field in ipairs(indexFields) do
            if usesGeneric(ast, field.key, generics) or usesGeneric(ast, field.value, generics) then
                return true
            end
        end
        return false
    end
    local key, value = ls.vm.indexTableNodes(ast, nodeId)
    if key and value then
        return usesGeneric(ast, key, generics) or usesGeneric(ast, value, generics)
    end
    local fields = ls.vm.recordFieldNodes(ast, nodeId)
    if fields then
        for _, field in ipairs(fields) do
            if usesGeneric(ast, field.type, generics) then
                return true
            end
        end
        return false
    end
    if kind == 'cat-array' or kind == 'cat-optional' or kind == 'cat-maybe' then
        return usesGeneric(ast, ast.first[nodeId], generics)
    end
    if kind == 'cat-tuple' then
        local child = ast.first[nodeId]
        while child do
            if usesGeneric(ast, child, generics) then
                return true
            end
            child = ast.next[child]
        end
    end
    if kind == 'cat-function' then
        local group = ast.first[nodeId]
        if ast.kind[group] == 'cat-generics' then
            local outer = {}
            for name, value in pairs(generics) do
                outer[name] = value
            end
            local entry = ast.first[group]
            while entry do
                local name = ast.first[entry]
                outer[ast.data[name]] = nil
                entry = ast.next[entry]
            end
            entry = ast.first[group]
            while entry do
                local constraint = ast.next[ast.first[entry]]
                if constraint and usesGeneric(ast, constraint, outer) then
                    return true
                end
                entry = ast.next[entry]
            end
            generics = outer
            group = ast.next[group]
        end
        while group do
            local entry = ast.first[group]
            while entry do
                local child = ast.first[entry]
                if ast.kind[child] == 'cat-entry-name' then
                    child = ast.next[child]
                end
                if usesGeneric(ast, child, generics) then
                    return true
                end
                entry = ast.next[entry]
            end
            group = ast.next[group]
        end
    end
    if kind == 'cat-union' or kind == 'cat-intersection' or kind == 'cat-subtract' then
        local child = ast.first[nodeId]
        return usesGeneric(ast, child, generics)
            or usesGeneric(ast, ast.next[child], generics)
    end
    return false
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId? integer
---@param generics table<string, true|integer>
---@param bindings? table<string, VM.ValuePack?>
---@param seen? table<Uri, table<integer, true?>>
---@return VM.Value? value
local function typeNameParameter(vm, uri, ast, nodeId, generics, bindings, seen)
    if not nodeId or not next(generics) then return nil end
    nodeId = unwrapSignatureType(ast, nodeId)
    local kind = ast.kind[nodeId]
    if kind == 'cat-union' then
        local left = ast.first[nodeId]
        local right = ast.next[left]
        if not left or not right then return nil end
        local template = typeNameParameter(vm, uri, ast, left, generics, bindings, seen)
        local fixed = right
        if not template then
            template = typeNameParameter(vm, uri, ast, right, generics, bindings, seen)
            fixed = left
        end
        if not template or usesGeneric(ast, fixed, generics) then return nil end
        local other, complete = ls.vm.evaluateType(vm, uri, fixed, seen, bindings, nil, generics)
        if not complete then return nil end
        local members = ls.vm.createUnion()
        members:add(template)
        members:add(other)
        return members:result()
    end
    if kind == 'cat-array' or kind == 'cat-optional' or kind == 'cat-maybe' then
        local value = typeNameParameter(vm, uri, ast, ast.first[nodeId], generics, bindings, seen)
        if not value then
            return nil
        end
        if kind == 'cat-array' then
            return ls.vm.createArray(value)
        end
        if kind == 'cat-maybe' then return ls.vm.speculate(value) end
        local members = ls.vm.createUnion()
        members:add(value)
        members:add(ast.data[nodeId] == '~' and ls.vm.speculate(nil) or nil)
        return members:result()
    end
    if typeNameGeneric(ast, nodeId, generics) then
        return ls.vm.typeValue('string')
    end
end

--- 检查签名中的类型表达式是否引用指定泛型，排除内层声明的同名参数。
---@async
---@param ast LuaParser.Ast
---@param nodeId integer
---@param name string
---@return boolean
function ls.vm.signatureUsesGeneric(ast, nodeId, name)
    return usesGeneric(ast, nodeId, { [name] = true })
end

---@async
---@param scope VM.SignatureInferenceScope
---@param nodeId integer
---@return boolean
function Inference:usesGeneric(scope, nodeId)
    return usesGeneric(assert(self.vm.files[scope.uri]), nodeId, scope.generics)
end

---@param ast LuaParser.Ast
---@param node? integer
---@param name string
---@return true?
local function parameterAttributeFrom(ast, node, name)
    while node and ast.kind[node] ~= 'cat-attributes' do
        node = ast.next[node]
    end
    local attribute = ast.first[node]
    while attribute do
        if ast.data[attribute] == name then return true end
        attribute = ast.next[attribute]
    end
    return nil
end

local function parameterAttribute(ast, entry, name)
    return parameterAttributeFrom(ast, ast.next[ast.first[entry]], name)
end

--- 判断函数体内的形参是否受只读约束，重载按实现的形参位置对齐。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding integer
---@param varargIndex? integer
---@return boolean
function ls.vm.isReadonlyParameter(vm, uri, ast, graph, binding, varargIndex)
    local slot = graph.parameters[binding]
    local fn = slot?.functionNode or graph.varargs[binding]
    if not fn then
        return ast.kind[binding] == 'cat-entry-name'
           and parameterAttributeFrom(ast, graph.declaredTypes[binding], 'readonly') == true
    end
    local source = slot?.typeNode
    if not slot then source = graph.varargTypeSources[fn] end
    if source then return parameterAttributeFrom(ast, source, 'readonly') == true end
    local annotation = graph.signatures[fn]
    if not annotation or ast.kind[annotation] ~= 'cat-function' and not ls.vm.hasOverloads(ast, annotation) then return false end
    local index = slot?.index
    if not index then
        index = varargIndex or 1
        local param = ast.first[ast.first[fn]]
        while param and ast.kind[param] == 'param' do
            index = index + 1
            param = ast.next[param]
        end
    end
    local value, ready = vm:evaluate(uri, fn)
    local callable = ready and ls.vm.resolveCallable(vm, value)
    if not callable then return false end
    local colon = graph.methodSignatures[fn] ~= nil
    for _, signature in ipairs(callable.signatures or { callable }) do
        local view = ls.vm.signatureForCall(vm, signature, colon)
        if not ls.vm.signatureParameterAt(view, index)?.readonly then return false end
    end
    return true
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param entry integer
---@param generics table<string, true|integer>
---@param seen? table<Uri, table<integer, true?>>
---@param bindings? table<string, VM.ValuePack?>
---@param keepSourceType? boolean
---@return VM.SignatureEntry? result
local function signatureEntry(vm, uri, ast, entry, generics, seen, bindings, keepSourceType)
    local nodeId = ast.first[entry]
    local name
    if ast.kind[nodeId] == 'cat-entry-name' then
        name = ast.data[nodeId]
        nodeId = ast.next[nodeId]
    end
    local packName
    if ast.kind[nodeId] == 'cat-param-pack' then
        packName = ast.data[nodeId]
        nodeId = ast.next[nodeId]
    end
    if ast.kind[nodeId] == 'cat-attributes' then nodeId = nil end
    local sourceType = keepSourceType and nodeId
    nodeId = unwrapSignatureType(ast, nodeId)
    local mode = ast.data[entry]
    if packName and not generics[packName] and not nodeId then
        local binding = bindings?[packName]
        if binding then
            if binding.genericPack then
                return { name = name, type = 'any', variadic = true, pack = binding.genericPack }
            end
            return { name = name, type = ls.vm.valueType(binding[1]), value = binding[1], variadic = true }
        end
        local value, complete = ls.vm.evaluateNamedType(vm, uri, packName)
        if complete then
            return { type = packName, value = value, variadic = true }
        end
    end
    if packName then
        generics[packName] = generics[packName] or true
        return {
            name = name,
            type = packName,
            generic = true,
            genericPack = true,
            variadic = true,
            sourceType = sourceType,
        }
    end
    local typeName = ast.kind[entry] == 'cat-param' and (not mode or mode == 'optional')
                 and typeNameParameter(vm, uri, ast, nodeId, generics, bindings, seen)
    if typeName then
        return {
            name = name,
            type = ls.vm.valueType(typeName),
            value = typeName,
            optional = mode == 'optional' or nil,
            typeNameExpression = nodeId,
            sourceType = sourceType,
        }
    end
    local kind = ast.kind[nodeId]
    local generic = kind == 'cat-name' and generics[ast.data[nodeId]] ~= nil or nil
    local boundPack = kind == 'cat-name' and bindings?[ast.data[nodeId]]?.genericPack
    if mode == 'spread' and boundPack and not generic then
        return {
            name = name,
            type = 'any',
            spread = true,
            pack = boundPack,
            sourceType = sourceType,
        }
    end
    local typeName = 'any'
    local value
    local expression
    if generic or kind == 'cat-name' and not bindings?[ast.data[nodeId]] and ls.vm.isBasicType(ast.data[nodeId]) then
        typeName = ast.data[nodeId]
    elseif isFixedSignatureType(ast, nodeId) then
        if usesGeneric(ast, nodeId, generics) then
            if not hasTypeArgumentCountError(vm, uri, ast, nodeId, generics, bindings) then
                expression = nodeId
            end
        else
            local complete
            value, complete = ls.vm.evaluateType(vm, uri, nodeId, seen, bindings, nil, generics)
            if not complete then
                if not hasTypeArgumentCountError(vm, uri, ast, nodeId, generics, bindings) then return nil end
                value = ls.vm.typeValue('any')
            end
            typeName = ls.vm.valueType(value)
        end
    end
    return {
        name = name,
        type = typeName,
        value = value,
        generic = generic,
        expression = expression,
        sourceType = sourceType,
        optional = mode == 'optional' or nil,
        variadic = mode == 'variadic' or mode == 'variadic-optional',
        repeated = ast.variadicElements?[entry],
        spread = mode == 'spread' or mode == 'spread-optional',
    }
end

---@param bindings? table<string, VM.ValuePack?>
---@param generics table<string, true|integer>
---@return table<string, VM.ValuePack?>?
local function unshadowedBindings(bindings, generics)
    if not bindings then
        return nil
    end
    local outer = {}
    for name, binding in pairs(bindings) do
        if not generics[name] then
            outer[name] = binding
        end
    end
    return outer
end

--- 空表保留显式契约，即使引用的形参名全部拼错也不推断其他形参。
---@param ast LuaParser.Ast
---@param node integer
---@return table<string, true>?
local function asyncNames(ast, node)
    local names = ast.kind[node] == 'cat-async-params' and {} or nil
    local child = ast.first[node]
    while child do
        if ast.kind[child] == 'cat-async-param' then
            names = names or {}
            names[ast.data[child]] = true
        end
        child = ast.next[child]
    end
    return names
end

---@async
---@param vm VM
---@param signature { uri?: Uri, generics: table<string, true|integer>, outerBindings?: table<string, VM.ValuePack?>, classCall?: VM.GenericClassCall }
---@param entry VM.SignatureEntry
---@param receiverBindings? table<string, VM.ValuePack?>
---@param seen? table<Uri, table<integer, true?>>
---@return VM.Value? value
---@return boolean complete
local function parameterInput(vm, signature, entry, receiverBindings, seen)
    local fixed = entry.generic and receiverBindings?[entry.type]
    if fixed then return fixed[1], true end
    local value = entry.value
    if value == nil and (entry.expression or entry.generic and type(signature.generics[entry.type]) == 'number') then
        local signatureUri = assert(signature.uri)
        local bindings = {}
        for name, binding in pairs(signature.outerBindings or {}) do
            bindings[name] = binding
        end
        for name in pairs(signature.generics) do
            bindings[name] = receiverBindings?[name] or { ls.vm.typeValue('any'), n = 1 }
        end
        for name, constraint in pairs(signature.generics) do
            if type(constraint) == 'number' and not receiverBindings?[name] then
                local constrained, constraintComplete = ls.vm.evaluateGenericConstraint(
                    vm, signature, name, constraint, bindings, seen
                )
                if not constraintComplete then
                    return nil, false
                end
                bindings[name] = { constrained, n = 1 }
            end
        end
        if entry.generic then
            return bindings[entry.type][1], true
        end
        local complete
        value, complete = ls.vm.evaluateType(vm, signatureUri, entry.expression, seen, bindings)
        if not complete then
            return nil, false
        end
    end
    if value == nil then
        value = ls.vm.typeValue(entry.generic and 'any' or entry.type)
    end
    return value, true
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param seen? table<Uri, table<integer, true?>>
---@param bindings? table<string, VM.ValuePack?>
---@param outerGenerics? table<string, true|integer>
---@param outerGenericPacks? table<string, true>
---@param outerDefaults? table<string, integer>
---@return VM.Signature? signature
---@return boolean complete
local function annotatedSignature(vm, uri, ast, nodeId, seen, bindings, outerGenerics, outerGenericPacks, outerDefaults)
    local genericPacks = {}
    ---@type VM.Signature
    local signature = {
        [signatureKind] = true,
        uri             = uri,
        node            = nodeId,
        parameters      = {},
        returns         = {},
        generics        = {},
        genericPacks    = genericPacks,
        async           = ast.data[nodeId] and true or nil,
        noReturn        = ls.vm.declaresNeverReturn(ast, nodeId),
    }
    for name, constraint in pairs(outerGenerics or {}) do
        if usesGeneric(ast, nodeId, { [name] = constraint }) then
            signature.generics[name] = constraint
            genericPacks[name] = outerGenericPacks?[name]
            if outerDefaults?[name] then
                signature.genericDefaults = signature.genericDefaults or {}
                signature.genericDefaults[name] = outerDefaults[name]
            end
        end
    end
    local group = ast.first[nodeId]
    while group do
        local kind = ast.kind[group]
        local entry = ast.first[group]
        if kind == 'cat-async-params' then
            signature.asyncParameters = asyncNames(ast, group)
        end
        while entry do
            if kind == 'cat-generics' then
                local name, constraint, default = ls.vm.genericParameter(ast, entry)
                signature.generics[name] = constraint or true
                genericPacks[name] = ast.data[entry] == 'pack' and true or nil
                if default or signature.genericDefaults then
                    signature.genericDefaults = signature.genericDefaults or {}
                    signature.genericDefaults[name] = default
                end
            elseif kind == 'cat-params' or kind == 'cat-returns' then
                local slot = signatureEntry(
                    vm, uri, ast, entry, signature.generics, seen, bindings, kind == 'cat-params'
                )
                if not slot then
                    return nil, false
                end
                if kind == 'cat-params' then
                    slot.deferred = parameterAttribute(ast, entry, 'deferred')
                    slot.readonly = parameterAttribute(ast, entry, 'readonly')
                    slot.mutable = parameterAttribute(ast, entry, 'mutable')
                end
                local slots = kind == 'cat-params' and signature.parameters or signature.returns
                slots[#slots+1] = slot
            end
            entry = ast.next[entry]
        end
        group = ast.next[group]
    end
    signature.outerBindings = unshadowedBindings(bindings, signature.generics)
    for index, entry in ipairs(signature.parameters) do
        if entry.variadic and entry.expression and not entry.repeated then
            local value, complete = parameterInput(vm, signature, entry, nil, seen)
            if complete then
                local sequence, valid = ls.vm.expandSequence(value, index == #signature.parameters, seen)
                if not valid then return nil, false end
                if sequence and not sequence.variadic then entry.pack = sequence end
            end
        end
    end
    signature.forwarding = ls.vm.forwardingOf(ast, signature, vm, seen)
    return ls.vm.expandSignaturePacks(signature, seen)
end

--- 从类型注解构造函数签名，可代入外层泛型。
---@async
---@param vm VM
---@param uri Uri
---@param nodeId integer
---@param seen? table<Uri, table<integer, true?>>
---@param bindings? table<string, VM.ValuePack?>
---@param outerGenerics? table<string, true|integer>
---@param outerGenericPacks? table<string, true>
---@param outerDefaults? table<string, integer>
---@return VM.Signature? signature
---@return boolean complete
function ls.vm.evaluateFunctionType(vm, uri, nodeId, seen, bindings, outerGenerics, outerGenericPacks, outerDefaults)
    return annotatedSignature(vm, uri, assert(vm.files[uri]), nodeId, seen, bindings, outerGenerics, outerGenericPacks, outerDefaults)
end

---@async
---@param ast LuaParser.Ast
---@param entry? integer
---@param typeNode? integer
---@return integer?
local function fixedSignatureNode(ast, entry, typeNode)
    local mode = ast.data[entry]
    if (not mode or mode == 'optional' or mode == 'variadic' or mode == 'variadic-optional')
    and isFixedSignatureType(ast, typeNode) then
        return typeNode
    end
end

---@param ast LuaParser.Ast
---@param group? integer
---@return integer[]?
local function groupNodes(ast, group)
    if not group then
        return nil
    end
    local groups = groupsBySnapshot[ast]
    if not groups then
        groups = {}
        for node in ipairs(ast.kind) do
            local id = ast.annotationGroups[node]
            if id then
                local nodes = groups[id]
                if not nodes then
                    nodes = {}
                    groups[id] = nodes
                end
                nodes[#nodes+1] = node
            end
        end
        groupsBySnapshot[ast] = groups
    end
    return groups[group]
end

--- 收集注解组声明的泛型及其约束。
---@param ast LuaParser.Ast
---@param annotation? integer
---@return table<string, true|integer>
---@return table<string, true>
---@return table<string, integer>?
function ls.vm.collectSignatureGenerics(ast, annotation)
    local generics = {}
    local defaults
    local packs = {}
    for _, node in ipairs(groupNodes(ast, ast.annotationGroups[annotation]) or {}) do
        local kind = ast.kind[node]
        if kind == 'cat-generics' or kind == 'cat-generic' then
            local entry = ast.first[node]
            while entry do
                local name, constraint, default = ls.vm.genericParameter(ast, entry)
                generics[name] = constraint or true
                if default then
                    defaults = defaults or {}
                    defaults[name] = default
                end
                if ast.data[entry] == 'pack' then
                    packs[name] = true
                end
                entry = ast.next[entry]
            end
        elseif kind == 'cat-param' then
            local entry = ast.first[node]
            local pack = ast.next[ast.first[entry]]
            if ast.kind[pack] == 'cat-param-pack' then
                local name = ast.data[pack]
                generics[name] = generics[name] or true
            end
        end
    end
    return generics, packs, defaults
end

--- 根据声明组找出唯一可能承载类名的形参，完整签名仍由调用时求值。
---@param ast LuaParser.Ast
---@param marker integer
---@return string?
function ls.vm.factoryParameterName(ast, marker)
    local name = ast.data[ast.first[marker]]
    if type(name) ~= 'string' or ast.trailingAnnotations[marker] then return nil end
    local generics = ls.vm.collectSignatureGenerics(ast, marker)
    if not generics[name] then return name end
    local parameter
    for _, annotation in ipairs(groupNodes(ast, ast.annotationGroups[marker]) or {}) do
        if ast.kind[annotation] == 'cat-param' then
            local key = ast.first[ast.first[annotation]]
            if ast.kind[key] == 'cat-entry-name'
            and factoryTypeParameter(ast, ast.next[key], generics) == name then
                if parameter then return nil end
                parameter = ast.data[key]
            end
        end
    end
    return parameter
end

---@async
---@param vm VM
---@param uri Uri
---@param typeNode integer|false|nil
---@param generics? table<string, true|integer>
---@param bindings? table<string, VM.ValuePack?>
---@return string name
---@return VM.Value? value
---@return boolean complete
local function fixedSignatureType(vm, uri, typeNode, generics, bindings)
    if not typeNode then
        return 'any', nil, true
    end
    local ast = assert(vm.files[uri])
    if ast.kind[typeNode] == 'cat-name' then
        local name = ast.data[typeNode]
        if generics?[name] then
            return name, nil, true
        end
        if not bindings?[name] and ls.vm.isBasicType(name) then
            return name, nil, true
        end
    end
    local value, complete = ls.vm.evaluateType(vm, uri, typeNode, nil, bindings, nil, generics)
    return ls.vm.valueType(value), value, complete
end

---@param ast LuaParser.Ast
---@param typeNode? integer
---@param generics table<string, true|integer>
---@return boolean
local function isGenericTypeNode(ast, typeNode, generics)
    return ast.kind[typeNode] == 'cat-name' and generics[ast.data[typeNode]] ~= nil
end

---@param ast LuaParser.Ast
---@param typeNode? integer
---@param generics table<string, true|integer>
---@return boolean
local function containsGeneric(ast, typeNode, generics)
    if not typeNode then
        return false
    end
    if ast.kind[typeNode] == 'cat-name' and generics[ast.data[typeNode]] then
        return true
    end
    local child = ast.first[typeNode]
    while child do
        if containsGeneric(ast, child, generics) then
            return true
        end
        child = ast.next[child]
    end
    return false
end

--- 构造声明式签名的类型槽位：纯泛型名按名字绑定，复合泛型延迟到实例化。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param typeNode? integer
---@param generics table<string, true|integer>
---@param keepSourceType? boolean
---@param bindings? table<string, VM.ValuePack?>
---@return VM.SignatureEntry entry
---@return boolean complete
local function signatureTypeEntry(vm, uri, ast, typeNode, generics, keepSourceType, bindings)
    local sourceType = keepSourceType and typeNode
    typeNode = unwrapSignatureType(ast, typeNode)
    if typeNode and isGenericTypeNode(ast, typeNode, generics) then
        return { type = ast.data[typeNode], generic = true, sourceType = sourceType }, true
    end
    if typeNode and containsGeneric(ast, typeNode, generics) then
        if hasTypeArgumentCountError(vm, uri, ast, typeNode, generics, bindings) then
            return { type = 'any', sourceType = sourceType }, true
        end
        return { type = 'any', expression = typeNode, sourceType = sourceType }, true
    end
    local name, value, complete = fixedSignatureType(vm, uri, typeNode, generics, bindings)
    if not complete and typeNode and hasTypeArgumentCountError(vm, uri, ast, typeNode, generics, bindings) then
        return { type = 'any', sourceType = sourceType }, true
    end
    return { type = name, value = value, sourceType = sourceType }, complete
end

--- 对显式展开的变长输入取一次元素，保留普通变参的完整类型。
---@async
---@param entry VM.SignatureEntry
---@param value? VM.Value
---@return VM.Value? element
---@return boolean expanded
function ls.vm.signatureInputElement(entry, value)
    if entry.variadic and not entry.repeated and entry.expression then
        local pack = ls.vm.expandSequence(value, true)
        if pack and pack.variadic and pack.n == 1 then return pack[1], true end
    end
    return value, false
end

--- 查询函数实现明确声明的返回位置，未实例化的泛型仅使用声明约束。
---@async
---@param vm VM
---@param signature VM.Signature
---@param position integer
---@return VM.Value?
function ls.vm.declaredReturnAt(vm, signature, position)
    if signature.canInferReturns then return nil end
    local entries = ls.vm.returnEntries(signature)
    local entry = entries[position]
    if not entry and entries[#entries]?.variadic then entry = entries[#entries] end
    if not entry then return nil end
    if not entry.generic and not entry.expression then return entry.value end
    if not signature.uri or entry.spread or entry.variadic then return nil end
    local value, ready = parameterInput(vm, signature, entry)
    if ready then return value end
    return nil
end

--- 按实参位置取得声明的具名类型，保留泛型约束所属文件和可空类型的声明身份。
---@async
---@param vm VM
---@param signature VM.Signature
---@param index integer
---@return VM.Type?
function ls.vm.argumentDeclarationType(vm, signature, index)
    local input = signature.forwardedInput
    if input and index >= input.first then
        signature = input.signature
        index = index - input.first + 1 - (ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0)
    end
    local owner, slot = ls.vm.parameterOrigin(signature, index)
    if not slot then return nil end
    local value = slot.value
    if slot.generic or slot.expression then
        if not owner.uri or slot.generic and type(owner.generics[slot.type]) ~= 'number' then return nil end
        local complete
        value, complete = parameterInput(vm, owner, slot)
        if not complete then return nil end
        value = ls.vm.signatureInputElement(slot, value)
    end
    local union = ls.vm.asUnion(value)
    if union and union.n == 2 then
        if ls.vm.isNilMember(union[1]) then return ls.vm.asType(union[2]) end
        if ls.vm.isNilMember(union[2]) then return ls.vm.asType(union[1]) end
    end
    return ls.vm.asType(value)
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param annotation? integer
---@param bindings? table<string, VM.ValuePack?>
---@param viewTuple? fun(node: integer): string?
---@return VM.Signature? signature
---@return boolean complete
local function declaredSignature(vm, uri, ast, nodeId, annotation, bindings, viewTuple)
    local parameterEntries = annotation and {} or nil
    local returns = {}
    local variadicReturns = false
    local variadicReturnPrefix
    local varargType
    local group = ast.annotationGroups[annotation]
    local generics, genericPacks, defaults = ls.vm.collectSignatureGenerics(ast, annotation)
    local outerBindings = unshadowedBindings(bindings, generics)
    local noReturn, hasReturn
    while parameterEntries and annotation and ast.annotationGroups[annotation] == group do
        local kind = ast.kind[annotation]
        if ast.trailingAnnotations[annotation] then
            annotation = ast.next[annotation]
            goto continue
        end
        if kind == 'cat-param' then
            local entry = ast.first[annotation]
            local nameNode = ast.first[entry]
            if ast.kind[nameNode] == 'cat-entry-name' then
                local name = ast.data[nameNode]
                local typeNode = ast.next[nameNode]
                if ast.kind[typeNode] ~= 'cat-param-pack' and not isGenericTypeNode(ast, typeNode, generics) then
                    typeNode = fixedSignatureNode(ast, entry, typeNode)
                end
                if typeNode then
                    if parameterEntries[name] == nil then
                        parameterEntries[name] = entry
                    else
                        parameterEntries[name] = false
                    end
                end
            end
        elseif kind == 'cat-vararg' then
            varargType = ast.first[annotation]
        elseif kind == 'cat-return' then
            hasReturn = true
            noReturn = noReturn or ls.vm.declaresNeverReturn(ast, annotation)
            local child = ast.first[annotation]
            while child do
                local entry = child
                child = ast.next[entry]
                if ast.kind[entry] ~= 'cat-return-entry' then
                    goto NEXT_RETURN_ENTRY
                end
                local mode = ast.data[entry]
                if not mode then
                    local nameNode = ast.first[entry]
                    local typeNode = nameNode
                    if ast.kind[nameNode] == 'cat-entry-name' then
                        typeNode = ast.next[nameNode]
                    end
                    if not typeNode
                    or not containsGeneric(ast, typeNode, generics)
                    and not isFixedSignatureType(ast, typeNode) then
                        typeNode = nil
                    end
                    local typed, complete = signatureTypeEntry(vm, uri, ast, typeNode, generics, nil, outerBindings)
                    if not complete then
                        return nil, false
                    end
                    if ast.kind[nameNode] == 'cat-entry-name' then
                        typed.name = ast.data[nameNode]
                    end
                    returns[#returns+1] = typed
                elseif mode == 'spread' or mode == 'spread-optional' or mode == 'variadic' or mode == 'variadic-optional' then
                    local typed = signatureEntry(vm, uri, ast, entry, generics, nil, outerBindings)
                    if not typed then
                        return nil, false
                    end
                    if not typed.generic then
                        variadicReturns = true
                        variadicReturnPrefix = #returns
                    end
                    returns[#returns+1] = typed
                end
                ::NEXT_RETURN_ENTRY::
            end
        end
        annotation = ast.next[annotation]
        ::continue::
    end
    ---@type VM.SignatureEntry[]
    local parameters = {}
    local explicitSelf = false
    local parameter = ast.first[ast.first[nodeId]]
    local variadic = false
    local variadicName
    while parameter do
        if ast.kind[parameter] == 'param' then
            local name = ast.data[parameter]
            if name == 'self' then explicitSelf = true end
            local entry = parameterEntries?[name]
            local typeNode = entry and ast.next[ast.first[entry]] or nil
            local typeName = typeNameParameter(vm, uri, ast, typeNode, generics, outerBindings)
            local typed, complete
            if typeName then
                typed, complete = {
                    type = ls.vm.valueType(typeName),
                    value = typeName,
                    typeNameExpression = typeNode,
                    sourceType = typeNode,
                }, true
            else
                typed, complete = signatureTypeEntry(vm, uri, ast, typeNode, generics, true, outerBindings)
            end
            if not complete then
                local text = typeNode and ast.kind[typeNode] == 'cat-tuple' and viewTuple?(typeNode)
                if not text then
                    return nil, false
                end
                typed = { type = text, sourceType = typeNode }
            end
            parameters[#parameters+1] = {
                name = name,
                type = typed.type,
                value = typed.value,
                generic = typed.generic,
                typeNameExpression = typed.typeNameExpression,
                expression = typed.expression,
                sourceType = typed.sourceType,
                optional = ast.data[entry] == 'optional' or nil,
                deferred = entry and parameterAttribute(ast, entry, 'deferred') or nil,
                readonly = entry and parameterAttribute(ast, entry, 'readonly') or nil,
                mutable = entry and parameterAttribute(ast, entry, 'mutable') or nil,
            }
        else
            variadic = true
            local name = ast.first[parameter]
            if name and ast.kind[name] == 'name' then
                variadicName = ast.data[name]
            end
        end
        parameter = ast.next[parameter]
    end
    local receiver
    local receiverEntry = parameterEntries?.self
    if receiverEntry then
        local graph = vm:getBindings(uri)
        if graph?.methodSignatures[nodeId] then
            local typeNode = ast.next[ast.first[receiverEntry]]
            if not explicitSelf and typeNode then
                local typed, complete = signatureTypeEntry(vm, uri, ast, typeNode, generics, true, outerBindings)
                receiver = complete and typed or { type = 'any', sourceType = typeNode }
                receiver.name = 'self'
                receiver.mutable = parameterAttribute(ast, receiverEntry, 'mutable') or nil
                receiver.readonly = parameterAttribute(ast, receiverEntry, 'readonly') or nil
            end
        elseif graph?.methodOwners[nodeId] and parameters[1]?.name == 'self'
        and (parameters[1]?.generic or ast.kind[parameters[1]?.expression] == 'cat-generic') then
            receiver = parameters[1]
        end
    end
    local variadicEntry = parameterEntries?['...']
    local variadicType = variadicEntry and ast.next[ast.first[variadicEntry]] or varargType
    local packName
    if ast.kind[variadicType] == 'cat-param-pack' then
        packName = ast.data[variadicType]
        variadicType = ast.next[variadicType]
        if ast.kind[variadicType] == 'cat-attributes' then variadicType = nil end
        if not variadicType and not genericPacks[packName] and #vm:getTypeDeclarations(uri, packName) > 0 then
            local value, complete = ls.vm.evaluateNamedType(vm, uri, packName)
            if not complete then return nil, false end
            parameters[#parameters+1] = {
                type = packName, value = value, variadic = true,
                readonly = variadicEntry and parameterAttribute(ast, variadicEntry, 'readonly') or nil,
                mutable = variadicEntry and parameterAttribute(ast, variadicEntry, 'mutable') or nil,
            }
            generics[packName] = nil
        else
            generics[packName] = generics[packName] or true
            parameters[#parameters+1] = {
                name = '...', type = packName, generic = true, genericPack = true, variadic = true,
                deferred = variadicEntry and parameterAttribute(ast, variadicEntry, 'deferred') or nil,
                readonly = variadicEntry and parameterAttribute(ast, variadicEntry, 'readonly') or nil,
                mutable = variadicEntry and parameterAttribute(ast, variadicEntry, 'mutable') or nil,
            }
        end
        variadic = false
    end
    local variadicTyped, variadicComplete = signatureTypeEntry(vm, uri, ast, variadicType, generics, nil, outerBindings)
    if not variadicComplete then
        return nil, false
    end
    local variadicExpression
    if variadic and (variadicTyped.generic or variadicTyped.expression) then
        variadicExpression = variadicType
        if variadicTyped.generic and generics[variadicTyped.type] == true then
            variadicTyped.value = ls.vm.typeValue('any')
        else
            variadicTyped.value, variadicComplete = parameterInput(vm, {
                uri = uri, generics = generics, outerBindings = outerBindings,
            }, variadicTyped)
            if not variadicComplete then return nil, false end
        end
        variadicTyped.type = ls.vm.valueType(variadicTyped.value)
    end
    local canInferReturns
    if #returns == 0 then
        if variadicReturns then
            returns = {}
        else
            returns[1] = { type = 'any' }
        end
        canInferReturns = not variadicReturns or nil
    end
    local async, asyncParameters, nodiscard, classFactory, reader
    for _, node in ipairs(groupNodes(ast, group) or {}) do
        local kind = ast.kind[node]
        if kind == 'cat-async' then
            asyncParameters = asyncNames(ast, node)
            async = not asyncParameters or nil
        elseif kind == 'cat-nodiscard' then
            nodiscard = true
        elseif kind == 'cat-reads' and not ast.trailingAnnotations[node] then
            reader = node
        elseif kind == 'cat-declareclass' and not ast.trailingAnnotations[node] then
            local name = ast.data[ast.first[node]]
            local typed = generics[name] ~= nil
            local arguments
            for index, entry in ipairs(parameters) do
                local generic = factoryTypeParameter(ast, entry.typeNameExpression, generics)
                if not classFactory and name and (typed and generic == name or not typed and entry.name == name) then
                    classFactory = {
                        index = index,
                        node = node,
                        generic = generic,
                        typed = typed or nil,
                        prototype = not typed or returns[1]?.generic and returns[1].type == name or nil,
                    }
                end
                if typed and generic and usesGeneric(ast, ast.next[ast.first[node]], { [generic] = true }) then
                    arguments = arguments or {}
                    arguments[index] = generic
                end
            end
            if classFactory then classFactory.arguments = arguments end
        end
    end
    ---@type VM.Signature
    local signature = {
        [signatureKind] = true,
        uri = uri,
        node = nodeId,
        parameters = parameters,
        receiver = receiver,
        variadic = variadic,
        variadicName = variadicName,
        variadicType = variadicTyped.type,
        variadicDeferred = variadicEntry and parameterAttribute(ast, variadicEntry, 'deferred') or nil,
        variadicReadonly = variadicEntry and parameterAttribute(ast, variadicEntry, 'readonly') or nil,
        variadicMutable = variadicEntry and parameterAttribute(ast, variadicEntry, 'mutable') or nil,
        variadicValue = variadicTyped.value,
        variadicExpression = variadicExpression,
        variadicSource = variadic and variadicType and { uri = uri, node = variadicType } or nil,
        returns = returns,
        generics = generics,
        genericPacks = genericPacks,
        genericDefaults = defaults,
        outerBindings = outerBindings,
        classFactory = classFactory,
        effects = ls.vm.signatureWrites(uri, ast, groupNodes(ast, group), parameters),
        canInferReturns = canInferReturns,
        variadicReturns = variadicReturns or nil,
        variadicReturnPrefix = variadicReturnPrefix,
        async = async,
        asyncParameters = asyncParameters,
        nodiscard = nodiscard,
        noReturn = noReturn,
    }
    if reader then
        local key = ast.next[ast.first[reader]]
        ls.vm.bindSignatureReader(vm, signature, ast, reader, hasReturn or false, containsGeneric(ast, key, generics))
    end
    return ls.vm.expandSignaturePacks(signature)
end

--- 仅供签名提示使用，在唯一声明的元组形参求值失败时保留注解原文。
---@async
---@param vm VM
---@param uri Uri
---@param callee integer
---@param viewTuple fun(owner: Uri, node: integer): string?
---@return VM.Signature?
function ls.vm.unresolvedTupleSignature(vm, uri, callee, viewTuple)
    if vm.files[uri]?.kind[callee] ~= 'read' then
        return nil
    end
    local definitions = vm:getDefinitions(uri, callee)
    if not definitions then
        return nil
    end
    local owner, targets = next(definitions)
    if not owner or not targets or #targets ~= 1 or next(definitions, owner) then
        return nil
    end
    local ast = assert(vm.files[owner])
    local graph = assert(vm:getBindings(owner))
    local declaration = targets[1]
    if graph.reassignedLocals[declaration] then
        return nil
    end
    local initializer = graph.declaredInitializers[declaration] or graph.globalWrites?[declaration]?.initializer
    if type(initializer) ~= 'number' or ast.kind[initializer] ~= 'function' then
        return nil
    end
    local annotation = graph.signatures[initializer]
    if not annotation or ls.vm.hasOverloads(ast, annotation) then
        return nil
    end
    local unresolved = false
    local signature = declaredSignature(vm, owner, ast, initializer, annotation, nil, function (node)
        unresolved = true
        return viewTuple(owner, node)
    end)
    if signature and unresolved then
        signature.name = graph.functionNames?[initializer]
        return signature
    end
    return nil
end

--- 从函数声明注解构造基础签名。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param annotation? integer
---@param bindings? table<string, VM.ValuePack?>
---@return VM.Signature? signature
---@return boolean complete
function ls.vm.evaluateDeclaredSignature(vm, uri, ast, nodeId, annotation, bindings)
    return declaredSignature(vm, uri, ast, nodeId, annotation, bindings)
end

---@alias VM.CallbackSlot 'parameters' | 'returns'

---@param count integer
---@return VM.ValuePack
local function unknownReturnSlots(count)
    local pack = { n = count }
    for index = 1, count do
        pack[index] = ls.vm.typeValue('any')
    end
    return pack
end

--- 区分已确认的空返回与尚不能确定长度的回调返回序列。
---@param signature VM.Signature
---@return VM.ValuePack?
function ls.vm.unresolvedCallbackReturns(signature)
    if not signature.canInferReturns or signature.returnsInferred then
        return nil
    end
    if signature.inferredReturnCount then
        return unknownReturnSlots(signature.inferredReturnCount)
    end
    return { ls.vm.typeValue('any'), n = 1, variadic = true }
end

---@async
---@param scope VM.SignatureInferenceScope
---@param nodeId integer
---@param actual? VM.Value
---@param tableLiteral true?
---@param side? VM.CallbackSlot
---@param typeName? boolean
---@return boolean complete
function Inference:inferCompoundArgument(scope, nodeId, actual, tableLiteral, side, typeName)
    local vm = self.vm
    local uri = scope.uri
    local generics = scope.generics
    local ast = assert(vm.files[uri])
    nodeId = assert(unwrapSignatureType(ast, nodeId))
    local kind = ast.kind[nodeId]
    if kind == 'cat-maybe' then
        return self:inferCompoundArgument(scope, assert(ast.first[nodeId]), actual, tableLiteral, side, typeName)
    end
    if typeName then
        if kind == 'cat-optional' then
            return self:inferCompoundArgument(scope, assert(ast.first[nodeId]), actual, tableLiteral, side, typeName)
        end
        if kind == 'cat-name' then
            local name, prefix, suffix = typeNameGeneric(ast, nodeId, generics)
            local members = ls.vm.asUnion(actual) or { actual, n = 1 }
            for index = 1, members.n do
                local member = members[index]
                if name and type(member) == 'string' then
                    local typeName = prefix .. member .. suffix
                    local candidate, complete = ls.vm.evaluateNamedType(vm, uri, typeName)
                    if complete and scope == self.scope and self.signature.genericDefaults?[name]
                    and not ls.vm.isBasicType(typeName) then
                        local declared = ls.vm.asType(candidate)
                        if not declared?.classes and not declared?.aliases then
                            goto continue
                        end
                    end
                    if complete and not self:addCandidate(scope, name, candidate, side) then
                        return false
                    end
                end
                ::continue::
            end
            return true
        end
    end
    if kind == 'cat-name' then
        local name = ast.data[nodeId]
        if generics[name] then
            return self:addCandidate(scope, name, actual, side)
        end
    end
    if kind == 'cat-generic' and ast.data[ast.first[nodeId]] ~= 'table' then
        local nameNode = ast.first[nodeId]
        if not nameNode or ast.kind[nameNode] ~= 'cat-name' then
            return false
        end
        local declaration, parameters, defaults = annotation.genericClassDeclaration(vm, uri, ast.data[nameNode])
        if not declaration then
            return self:inferGenericAliasArgument(scope, nodeId, actual, tableLiteral, side)
        end
        if not parameters then
            return false
        end
        local argumentNodes = {}
        local argument = ast.next[nameNode]
        while argument do
            argumentNodes[#argumentNodes+1] = argument
            argument = ast.next[argument]
        end
        local target = self:genericArgumentScope(scope, declaration.uri, parameters, defaults, argumentNodes)
        if not target then return false end
        local expanded, complete = ls.vm.expandAliases(actual)
        if not complete then return false end
        local arguments = ls.vm.classArgumentTypes(vm, declaration, expanded)
        if arguments then
            if arguments.n ~= #parameters then return false end
            for index, parameter in ipairs(parameters) do
                if not self:addCandidate(target, parameter, arguments[index], side) then return false end
            end
            return true
        end
        local indexer = ls.vm.asType(expanded)?.indexer
        if not indexer then return true end
        local keyName, valueName = annotation.genericClassIndexField(vm, declaration)
        if not keyName or not valueName or not target.generics[keyName] or not target.generics[valueName] then
            return true
        end
        return self:addCandidate(target, keyName, indexer[1], side)
           and self:addCandidate(target, valueName, indexer[2], side)
    end
    if kind == 'cat-function' then
        return self:inferCallbackArgument(scope, assert(ast.first[nodeId]), actual, side)
    end
    if (kind == 'cat-array' or kind == 'cat-table' or kind == 'cat-generic')
    and type(actual) == 'table' and vm.tableSources[actual] then
        local complete = self:inferNestedIndex(scope, nodeId, actual, tableLiteral, side)
        if complete ~= nil then return complete end
    end
    local indexFields = ls.vm.indexTableFieldNodes(ast, nodeId)
    if indexFields then
        local fields = tableLiteral and actual or self:localIndexFields(actual)
        if fields then return self:inferIndexedTableLiteral(scope, indexFields, fields, side) end
    end
    local keyNode, valueNode = ls.vm.indexTableNodes(ast, nodeId, vm, uri)
    if keyNode and valueNode then
        if kind == 'cat-generic' then
            local fields = tableLiteral and actual or self:localIndexFields(actual)
            if fields then
                return self:inferIndexedTableLiteral(scope, { { key = keyNode, value = valueNode } }, fields, side)
            end
        end
        local expanded, complete = ls.vm.expandAliases(actual)
        if not complete then
            return false
        end
        local abstract = ls.vm.asType(expanded)
        local key, value
        local indexer, array, tuple = abstract?.indexer, abstract?.array, abstract?.tuple
        if not indexer and abstract?.classes then
            indexer = self:classArgumentIndex(abstract)
        end
        if indexer then
            key, value = indexer[1], indexer[2]
        elseif array then
            key, value = ls.vm.typeValue('integer'), array[1]
        elseif tuple and tuple.n > 0 then
            local keys, values = ls.vm.createUnion(), ls.vm.createUnion()
            for index = 1, tuple.n do
                keys:add(index)
                values:add(tuple[index])
            end
            key, value = keys:result(), values:result()
        else
            return true
        end
        return self:inferCompoundArgument(scope, keyNode, key, nil, side)
           and self:inferCompoundArgument(scope, valueNode, value, nil, side)
    end
    if kind == 'cat-generic' then
        return false
    end
    local recordFields = ls.vm.recordFieldNodes(ast, nodeId)
    if recordFields then
        local expanded, complete = ls.vm.expandAliases(actual)
        if not complete then
            return false
        end
        if type(expanded) ~= 'table' then return true end
        local actualFields = ls.vm.asType(expanded)?.fields
        local fields
        if not actualFields then
            fields = tableLiteral and expanded or self:localIndexFields(expanded, nil, nil, recordFields)
            if not fields then return true end
        end
        for _, field in ipairs(recordFields) do
            local value, found
            if actualFields then
                for _, actualField in ipairs(actualFields) do
                    if actualField.name == field.name then
                        value, found = actualField.value, true
                        break
                    end
                end
            elseif fields then
                value = rawget(fields, field.name)
                found = value ~= nil
            end
            if found and not self:inferRecordMember(scope, field, expanded, value, tableLiteral, side) then
                return false
            end
        end
        return true
    end
    if kind == 'cat-tuple' or kind == 'cat-array' then
        local expanded, complete = ls.vm.expandAliases(actual)
        if not complete then
            return false
        end
        local abstract = ls.vm.asType(expanded)
        if kind == 'cat-tuple' then
            local array = abstract?.array
            local tuple = abstract?.tuple
            local child, index = ast.first[nodeId], 1
            while child do
                local slot, found
                if array then
                    slot, found = array[1], true
                elseif tuple then
                    slot, found = tuple[index], index <= tuple.n
                elseif abstract and (abstract.indexer or abstract.indexers) then
                    local complete
                    slot, complete, found = ls.vm.findIndexField(abstract, index)
                    if not complete then
                        return false
                    end
                end
                if found and not self:inferCompoundArgument(scope, child, slot, nil, side) then
                    return false
                end
                child, index = ast.next[child], index + 1
            end
            return true
        end
        if abstract then
            local element, ready, found = ls.vm.arrayArgumentElement(abstract)
            if not ready then return false end
            if found then
                return self:inferCompoundArgument(scope, assert(ast.first[nodeId]), element, nil, side, typeName)
            end
        end
        if type(expanded) == 'table' and getmetatable(expanded) == nil then
            local child = assert(unwrapSignatureType(ast, ast.first[nodeId]))
            local depth = 1
            while ast.kind[child] == 'cat-array' do
                depth = depth + 1
                child = assert(unwrapSignatureType(ast, ast.first[child]))
            end
            local projected = 0
            if self.signature.classCall and scope == self.scope and ast.kind[child] == 'cat-name' then
                projected = classCall.arrayDepth(self.signature, ast.data[child])
                depth = depth + projected
            end
            local fieldsAtRead
            if not tableLiteral then
                fieldsAtRead = function (row) ---@async
                    return self:localIndexFields(row, expanded, depth)
                end
            end
            local elements = ls.vm.getTableArrayElements(expanded, vm, depth, fieldsAtRead)
            if elements.n > 0 then
                local element = elements:result()
                for _ = 1, projected do element = ls.vm.createArray(element) end
                return self:inferCompoundArgument(scope, child, element, nil, side, typeName)
            end
        end
        return true
    end
    local branch, constraint
    if kind == 'cat-optional' then
        branch = ast.first[nodeId]
    elseif kind == 'cat-union' or kind == 'cat-intersection' then
        local left = ast.first[nodeId]
        local right = ast.next[left]
        if not left or not right then
            return false
        end
        local leftGeneric = self:usesGeneric(scope, left)
        local rightGeneric = self:usesGeneric(scope, right)
        if leftGeneric and rightGeneric and kind == 'cat-union' then
            return self:inferUnionBranches(scope, nodeId, actual, tableLiteral, side, typeName)
        end
        if leftGeneric == rightGeneric then
            return true
        end
        branch = leftGeneric and left or right
        local fixed = leftGeneric and right or left
        local complete
        constraint, complete = ls.vm.evaluateType(vm, uri, fixed, nil, scope.bindings)
        if not complete then
            return false
        end
    else
        return true
    end
    if kind == 'cat-intersection' then
        local compatible = ls.vm.isSubtype(self:branchInput(actual, constraint, tableLiteral), constraint)
        if not compatible then
            return compatible == false
        end
    else
        local expanded, expandedComplete = ls.vm.expandAliases(actual)
        if not expandedComplete then
            return false
        end
        local union = ls.vm.asUnion(expanded)
        local overlap = false
        if kind == 'cat-union' and type(constraint) == 'table' and not typeName then
            local generic = assert(unwrapSignatureType(ast, branch))
            overlap = ast.kind[generic] ~= 'cat-name' or self.constraints[ast.data[generic]] ~= nil
        end
        if union then
            local remaining = ls.vm.createUnion()
            local shared
            for _, member in union:each() do
                local covered = ls.vm.isSubtype(self:branchInput(member, constraint, tableLiteral), constraint)
                if covered == nil then return false end
                if not covered then
                    remaining:add(member)
                elseif overlap then
                    shared = shared or ls.vm.createUnion()
                    shared:add(member)
                end
            end
            if shared and not self:inferUnionBranches(scope, nodeId, shared:result(), tableLiteral, side) then
                return false
            end
            if remaining.n == 0 then return true end
            actual = remaining:result()
        elseif not (tableLiteral and constraint == nil) then
            local covered = ls.vm.isSubtype(self:branchInput(expanded, constraint, tableLiteral), constraint)
            if covered == nil then return false end
            if covered then
                return not overlap or self:inferUnionBranches(scope, nodeId, expanded, tableLiteral, side)
            end
        end
    end
    return self:inferCompoundArgument(scope, assert(branch), actual, tableLiteral, side, typeName)
end

---@async
---@param actual? VM.Value
---@param constraint? VM.Value
---@return VM.Value? candidate
---@return boolean? compatible
local function constrainedCandidate(actual, constraint)
    local expanded, complete = ls.vm.expandAliases(constraint)
    if not complete then
        return nil, nil
    end
    if ls.vm.asType(expanded)?.type == 'truly' then
        local value, resolved = ls.vm.expandAliases(actual)
        if not resolved then
            return nil, nil
        end
        local members = ls.vm.asUnion(value) or { value, n = 1 }
        for index = 1, members.n do
            if ls.vm.canCast(members[index], expanded) == nil then
                return nil, nil
            end
        end
        return ls.vm.filterTruth(actual, true)
    end
    local compatible = ls.vm.canCast(actual, constraint)
    if compatible ~= false then
        return actual, compatible
    end
    local members = ls.vm.asUnion(actual)
    if not members then
        return actual, compatible
    end
    local retained = ls.vm.createUnion()
    local removed = false
    for index = 1, members.n do
        local member = members[index]
        if ls.vm.canCast(member, constraint) == false then
            removed = true
        else
            retained:add(member)
        end
    end
    if not removed or retained.n == 0 then
        return actual, compatible
    end
    actual = retained:result()
    return actual, ls.vm.canCast(actual, constraint)
end

---@async
---@param name string
---@param candidates VM.ValuePack
---@return boolean complete
function Inference:bindPack(name, candidates)
    local constraint = self.constraints[name]
    local node = self.signature.generics[name]
    if constraint and type(node) == 'number' and not self.signature.genericPacks?[name] then
        local ast = assert(self.vm.files[assert(ls.vm.genericConstraintSource(self.signature, name))])
        if ast.kind[node] == 'cat-array' then
            local array = ls.vm.asType(constraint[1])?.array
            if not array then
                return false
            end
            constraint = { array[1], n = 1 }
        end
    end
    local alternatives = {}
    for _, candidate in ipairs(candidates.alternatives or { candidates }) do
        local pack = {
            n = candidate.n,
            variadic = candidate.variadic,
            parameters = candidate.parameters,
            parameterUri = candidate.parameterUri,
        }
        for index = 1, candidate.n do
            local actual = candidate[index]
            if constraint then
                local compatible
                actual, compatible = constrainedCandidate(actual, constraint[1])
                if compatible == nil then
                    return false
                end
                if not compatible then
                    actual = constraint[1]
                    pack.parameters = nil
                end
            end
            pack[index] = actual
        end
        alternatives[#alternatives+1] = pack
    end
    local pack = #alternatives == 1 and alternatives[1] or ls.vm.mergeReturnPacks(alternatives)
    local previous = self.packs[name]
    if previous then
        pack = ls.vm.mergeReturnPacks { previous, pack }
    end
    self.packs[name] = pack
    local tuples = ls.vm.createUnion()
    for _, alternative in ipairs(pack.alternatives or { pack }) do
        tuples:add(ls.vm.createTuple(alternative))
    end
    self.bindings[name] = { tuples:result(), n = 1, genericPack = pack }
    return true
end

---@async
---@param scope VM.SignatureInferenceScope
---@param name string
---@param actual? VM.Value
---@param side? VM.CallbackSlot
---@return boolean complete
function Inference:addCandidate(scope, name, actual, side)
    local current = scope
    while current do
        local forwarding = current.forwardings?[name]
        if forwarding then
            return self:inferCompoundArgument(forwarding.scope, forwarding.node, actual, nil, side)
        end
        current = current.parent
    end
    if self.receiverBindings?[name] then return true end
    local constraint = self.constraints[name]
    if self.checkingExpression and side == 'parameters' and constraint then
        local checks = assert(self.callbackChecks)
        local names = checks[self.checkingExpression] or {}
        checks[self.checkingExpression] = names
        names[name] = constraint
    end
    if constraint then
        local compatible
        actual, compatible = constrainedCandidate(actual, constraint[1])
        if compatible ~= true then
            return compatible == false
        end
    end
    if side == 'parameters' then
        local previous = self.callbackInputs[name]
        if previous and not self:sameArgumentType(previous[1], actual) then
            local complete
            actual, complete = ls.vm.intersectTypes(previous[1], actual)
            if not complete then
                return false
            end
        end
        self.callbackInputs[name] = { actual, n = 1 }
        return true
    end
    if side == 'returns' then
        local members = self.callbackOutputs[name] or ls.vm.createUnion()
        members:add(actual)
        self.callbackOutputs[name] = members
        return true
    end
    local previous = self.bindings[name]
    if previous and not self:sameArgumentType(previous[1], actual) then
        local merged = self:mergeScalars(previous[1], actual)
        if merged ~= nil then
            actual = merged
        elseif constraint then
            actual = constraint[1]
        else
            actual = ls.vm.typeValue('any')
        end
    end
    self.bindings[name] = { actual, n = 1 }
    return true
end

--- 绑定声明约束和接收者，返回普通形参在实参序列中的偏移。
---@async
---@param arguments VM.ValuePack
---@param incompleteArgument? integer
---@return integer? offset
function Inference:bindReceiver(arguments, incompleteArgument)
    local vm = self.vm
    local signature = self.signature
    for name, node in pairs(signature.generics) do
        if node ~= true then
            local value, complete = ls.vm.evaluateGenericConstraint(vm, signature, name, node, signature.outerBindings)
            if not complete then
                return nil
            end
            self.constraints[name] = { value, n = 1 }
        end
    end
    local offset = ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0
    local receiver = signature.receiver
    if arguments.n == 0 or incompleteArgument == 1 or not (receiver or signature.returnsSelf) then
        return offset
    end
    local actual = ls.vm.operatorOperand(vm, ls.vm.selectPackValue(arguments, 1))
    if signature.returnsSelf then
        local class = ls.vm.asType(actual)
        self.bindings.self = { class and ls.vm.instanceView(class) or actual, n = 1 }
    end
    if receiver?.expression then
        if not self:inferClassReceiver(receiver.expression, actual) then return nil end
    elseif offset == 1 and receiver?.generic then
        if not self:addCandidate(self.scope, receiver.type, actual) then return nil end
    end
    return offset
end

---@param ast LuaParser.Ast
---@param node? integer
---@param generics table<string, true|integer>
---@return boolean
local function hasBareGeneric(ast, node, generics)
    node = unwrapSignatureType(ast, node)
    if ast.kind[node] ~= 'cat-intersection' then
        return isGenericTypeNode(ast, node, generics)
    end
    local left = ast.first[node]
    return hasBareGeneric(ast, left, generics) or hasBareGeneric(ast, ast.next[left], generics)
end

---@async
---@param vm VM
---@param signature VM.Signature
---@param entry VM.SignatureEntry
---@return string? name
---@return integer? check
local function dependentInput(vm, signature, entry)
    if not entry.expression or entry.variadic then return nil end
    local ast = vm.files[signature.uri]
    if not ast or ast.kind[entry.expression] ~= 'cat-intersection' then return nil end
    local first = ast.first[entry.expression]
    local left = unwrapSignatureType(ast, first)
    local right = unwrapSignatureType(ast, ast.next[first])
    if not left or not right then return nil end
    if not isGenericTypeNode(ast, left, signature.generics) then
        if not isGenericTypeNode(ast, right, signature.generics) then return nil end
        left, right = right, left
    end
    local name = ast.data[left]
    if signature.genericPacks?[name] or hasBareGeneric(ast, right, signature.generics) then return nil end
    if ls.vm.signatureUsesGeneric(ast, right, name) then return name, right end
end

---@async
---@param self VM.SignatureInference
---@param arguments VM.ValuePack
---@param tableLiterals table<integer, true?>
---@param incompleteArgument? integer
---@param classParameters? table<integer, VM.Type>
---@return integer? offset
---@return VM.PendingCallback[]? pending
local function collectInputs(self, arguments, tableLiterals, incompleteArgument, classParameters)
    local vm, signature = self.vm, self.signature
    local offset = self:bindReceiver(arguments, incompleteArgument)
    if not offset then return nil end
    local receiver = signature.receiver
    local forwarded = signature.forwardedParameters
    if forwarded and not self:bindForwarded(forwarded) then return nil end
    local pending
    local open = self.openGenerics
    for slot, parameter in ipairs(signature.parameters) do
        if forwarded and slot >= forwarded.first then break end
        local index = slot + offset
        if index == incompleteArgument or classParameters?[slot]
        or classParameters and (parameter.variadic or arguments.variadic and index == arguments.n)
        or (incompleteArgument or classParameters) and index > arguments.n then
            goto continue
        end
        local name = parameter.generic and parameter.type or nil
        if open and index > arguments.n and not parameter.variadic and not parameter.optional
        and not signature.inferredParams?[slot] then
            if name then
                open[name] = signature.generics[name]
            elseif parameter.expression then
                local ast = assert(vm.files[self.scope.uri])
                for generic, constraint in pairs(signature.generics) do
                    if not signature.genericPacks?[generic] and ls.vm.signatureUsesGeneric(ast, parameter.expression, generic) then
                        open[generic] = constraint
                    end
                end
            end
            goto continue
        end
        if name and signature.classCall?.generics[name] and index > arguments.n
        and not arguments.variadic and not parameter.variadic then
            goto continue
        end
        local actual = ls.vm.selectPackValue(arguments, index)
        if actual == nil and parameter.optional and not parameter.variadic then
            if signature.inferredParams?[slot] then
                self.bindings[parameter.type] = { n = 1 }
            end
            goto continue
        end
        if parameter == receiver and self.receiverBindings then goto continue end
        if parameter.typeNameExpression then
            if not self:inferCompoundArgument(self.scope, parameter.typeNameExpression, actual, tableLiterals[index], nil, true) then
                return nil
            end
        elseif parameter.expression and not parameter.variadic then
            local generic, check = dependentInput(vm, signature, parameter)
            if generic and check then
                local inputs = self.dependentInputs or {}
                self.dependentInputs = inputs
                local group = inputs[generic] or {}
                inputs[generic] = group
                group[#group+1] = { expression = parameter.expression, check = check, index = index }
                goto continue
            end
            local callback = ls.vm.pendingCallback(actual)
            if callback and not self.ambiguousCallbacks?[index] then
                pending = pending or {}
                pending[#pending+1] = { node = parameter.expression, value = callback, original = actual }
            elseif not self:inferParameterExpression(parameter.expression, actual, tableLiterals[index]) then
                return nil
            end
        elseif name then
            local constraint = self.constraints[name]
            if parameter == receiver then
                actual = ls.vm.operatorOperand(vm, actual)
            end
            if parameter.variadic then
                local pack = {
                    n = math.max(arguments.variadic and 1 or 0, arguments.n - index + 1),
                    variadic = arguments.variadic,
                }
                for position = index, arguments.n do
                    local actual = arguments[position]
                    if constraint and not parameter.genericPack then
                        local compatible
                        actual, compatible = constrainedCandidate(actual, constraint[1])
                        if compatible == nil then
                            return nil
                        end
                        if not compatible then
                            actual = constraint[1]
                        end
                    end
                    pack[position - index + 1] = actual
                end
                if arguments.variadic and index > arguments.n then
                    pack[1] = arguments[arguments.n]
                end
                if parameter.genericPack then
                    if not self:bindPack(name, pack) then
                        return nil
                    end
                else
                    self.packs[name] = pack
                end
            elseif not self:addCandidate(self.scope, name, actual) then
                return nil
            end
        end
        ::continue::
    end
    return offset, pending
end

---@async
---@param arguments VM.ValuePack
---@param tableLiterals table<integer, true?>
---@param incompleteArgument? integer 补全位置，不参与类型推断
---@param requiredInputs? integer
---@return table<string, VM.ValuePack?>? bindings
---@return table<string, VM.ValuePack?>? packs
function Inference:inferTypeArguments(arguments, tableLiterals, incompleteArgument, requiredInputs)
    local vm, signature = self.vm, self.signature
    local offset, pending = collectInputs(self, arguments, tableLiterals, incompleteArgument)
    if not offset then return nil end
    if pending and not self:inferPendingCallbacks(pending) then return nil end
    if self.dependentInputs and not self:bindDependentInputs(arguments) then return nil end
    local open = self.openGenerics
    for name in pairs(signature.generics) do
        if self.bindings[name] and self.callbackInputs[name] and self.callbackOutputs[name] then
            for slot, parameter in ipairs(signature.parameters) do
                local actual = arguments[slot + offset]
                if parameter.expression and ls.vm.isSignature(actual) then
                    self:widenCallbackInput(parameter.expression, name, actual)
                end
            end
        elseif not self.bindings[name] then
            if requiredInputs and containsGeneric(assert(vm.files[self.scope.uri]), requiredInputs, { [name] = true }) then
                return nil
            end
            local input, output = self.callbackInputs[name], self.callbackOutputs[name]
            if input and not output then
                self.bindings[name] = input
            elseif output and (not input or ls.vm.isSubtype(output:result(), input[1])) then
                self.bindings[name] = { output:result(), n = 1 }
            elseif not signature.genericDefaults?[name] and not signature.classCall?.aliases?[name]
            and not signature.classCall?.projections?[name] then
                if open?[name] then
                    self.bindings[name] = { ls.vm.createType(name), n = 1 }
                    goto continue
                end
                local constraint = not signature.classCall?.generics[name] and self.constraints[name]
                self.bindings[name] = constraint or { ls.vm.typeValue('any'), n = 1 }
            end
        end
        if open then open[name] = nil end
        ::continue::
    end
    local defaults = signature.genericDefaults
    if defaults and not annotation.applyFunctionDefaults(vm, assert(signature.uri), defaults, self.bindings, signature.outerBindings) then
        return nil
    end
    if signature.classCall and not classCall.finish(self, arguments, tableLiterals, offset, incompleteArgument) then
        return nil
    end
    return self.bindings, self.packs
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param value? VM.Value
---@return VM.Value?
---@return boolean
local function tupleArgument(context, uri, ast, node, value)
    local union = ls.vm.asUnion(value)
    if union then
        local result
        for index, member in union:each() do
            local current, complete = tupleArgument(context, uri, ast, node, member)
            if not complete then return nil, false end
            if not result and current ~= member then
                result = ls.vm.createUnion()
                for i = 1, index - 1 do result:add(union[i]) end
            end
            if result then result:add(current) end
        end
        if not result then return value, true end
        return result:result(), true
    end
    local source = ls.vm.asType(value)
    if not source or not source.tuple then return value, true end
    local tuple = ls.vm.sequenceAtRead(context, uri, ast, node, source.tuple)
    if not tuple then return nil, false end
    if tuple == source.tuple then return value, true end
    local copy = ls.util.tableMerge(ls.vm.createType('table'), source)
    copy.tuple = tuple
    return copy, true
end

--- 在类型表达式中使用实参表的结构类型，并保留外层泛型。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param inference VM.SignatureInference
---@param bindings table<string, VM.ValuePack?>
---@param call VM.CallArguments
---@param spread? boolean
---@return table<string, VM.ValuePack?>?
local function expressionBindings(context, uri, ast, inference, bindings, call, spread)
    local signature = inference.signature
    local result = {}
    for name, binding in pairs(signature.outerBindings or {}) do
        result[name] = binding
    end
    local seen = {}
    for name, binding in pairs(bindings) do
        local value, complete = ls.vm.evaluateIndexedArgument(
            context, uri, ast, binding[1], call.tableValueNodes, seen
        )
        if not complete then
            local actual = binding[1]
            local point = call.tableValueNodes?[actual]
            if point and type(actual) == 'table' and not getmetatable(actual) and not ls.vm.asType(actual) then
                local keys = inference:argumentIndexKeys(name, bindings)
                if keys then
                    seen = {}
                    value, complete = ls.vm.evaluateArgumentIndexes(context, uri, ast, actual, point, keys)
                end
            end
        end
        if not complete then
            local signatureAst = context.vm.files[signature.uri]
            if not signatureAst then return nil end
            local generic = { [name] = true }
            for _, entry in ipairs(signature.parameters) do
                if containsGeneric(signatureAst, entry.expression, generic) then return nil end
            end
            value = binding[1]
            for _, entry in ipairs(signature.returns) do
                local expression = entry.expression
                if expression and containsGeneric(signatureAst, expression, generic) then
                    local constraint = inference.constraints[name]?[1]
                    if not ls.vm.asType(constraint)?.array or inference:arrayHeadName(expression) ~= name then
                        return nil
                    end
                    value = constraint
                end
            end
            seen = {}
        end
        local node = spread and call.tableValueNodes?[binding[1]]
        if node and ast.kind[node] == 'read' and (ls.vm.asType(binding[1])?.tuple or ls.vm.asUnion(binding[1])) then
            value, complete = tupleArgument(context, uri, ast, node, value)
            if not complete then return nil end
        end
        result[name] = { value, n = 1, genericPack = binding.genericPack }
    end
    return result
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param signature VM.Signature
---@param entry VM.SignatureEntry
---@param call VM.CallArguments
---@param incompleteArgument? integer
---@param checks? table<string, VM.ValuePack?>
---@return VM.Value?
---@return boolean
local function expectedParameter(context, uri, ast, signature, entry, call, incompleteArgument, checks)
    local inference = New 'VM.SignatureInference' (context.vm, signature, uri, call.tableValueNodes)
    inference.ambiguousCallbacks = call.ambiguousCallbacks
    local requiredInputs
    if call.deferredCallbacks then
        local declaration = assert(context.vm.files[inference.scope.uri])
        local fn = unwrapSignatureType(declaration, entry.expression)
        requiredInputs = declaration.first[fn]
        if declaration.kind[fn] ~= 'cat-function' or declaration.kind[requiredInputs] ~= 'cat-params' then
            return nil, false
        end
    end
    local bindings = inference:inferTypeArguments(call.arguments, call.tableLiterals or {}, incompleteArgument, requiredInputs)
    if not bindings then
        return nil, false
    end
    if entry.generic then
        return bindings[entry.type]?[1], true
    end
    if checks then
        for name, binding in pairs(checks) do bindings[name] = binding end
    end
    local actual = call.arguments[incompleteArgument]
    local callback = ls.vm.isSignature(actual) and actual or nil
    for name in pairs(signature.generics) do
        inference:widenCallbackInput(entry.expression, name, callback)
    end
    local types = expressionBindings(context, uri, ast, inference, bindings, call)
    if not types then
        return nil, false
    end
    local check = inference.inputChecks?[entry.expression]
    if check == false then return ls.vm.typeValue('any'), true end
    return ls.vm.evaluateType(context.vm, assert(signature.uri), check or assert(entry.expression), nil, types)
end

--- 补全只实例化当前形参，不求返回值，也不改写共享声明。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param signature VM.Signature
---@param entry VM.SignatureEntry
---@param call VM.CallArguments
---@param incompleteArgument integer
---@return VM.Value?
---@return boolean
function ls.vm.inferExpectedParameter(context, uri, ast, signature, entry, call, incompleteArgument)
    return expectedParameter(context, uri, ast, signature, entry, call, incompleteArgument)
end

---@async
---@param vm VM
---@param uri Uri
---@param source VM.TupleInput
---@param bindings table<string, VM.ValuePack?>
---@return VM.ValuePack?
local function boundTuple(vm, uri, source, bindings)
    local value, complete = ls.vm.evaluateType(vm, uri, source.expression, nil, bindings)
    if not complete then return nil end
    local pack = ls.vm.expandSequence(value, true)
    if not pack or pack.variadic then return nil end
    if source.alternatives ~= (pack.alternatives and #pack.alternatives or nil) then return nil end
    if source.branch then pack = pack.alternatives?[source.branch] end
    if pack and pack.n == source.length then return pack end
end

---@async
---@param inference VM.SignatureInference
---@param bindings table<string, VM.ValuePack?>
---@param packs table<string, VM.ValuePack?>
---@param typeBindings? table<string, VM.ValuePack?>
---@param callUri Uri
---@param callee integer
---@param call VM.CallArguments
---@return VM.Signature?
local function instantiateSignature(inference, bindings, packs, typeBindings, callUri, callee, call)
    local vm, signature = inference.vm, inference.signature
    local uri = assert(signature.uri)
    if signature.outerBindings then
        local combined = {}
        for name, binding in pairs(signature.outerBindings) do
            combined[name] = binding
        end
        for name, binding in pairs(bindings) do
            combined[name] = binding
        end
        bindings = combined
    end
    ---@type VM.Signature
    local instance = {
        [signatureKind] = true,
        uri = uri,
        node = signature.node,
        name = signature.name,
        methodOrigin = signature.methodOrigin,
        parameters = {},
        returns = {},
        generics = inference.openGenerics or {},
        forwardedInput = signature.forwardedInput,
        forwardedView = signature.forwardedView,
        forwardedOverloads = signature.forwardedOverloads,
        variadic = signature.variadic,
        variadicName = signature.variadicName,
        variadicType = signature.variadicType,
        variadicValue = signature.variadicValue,
        variadicSource = signature.variadicSource,
        variadicDeferred = signature.variadicDeferred,
        variadicReadonly = signature.variadicReadonly,
        variadicMutable = signature.variadicMutable,
        noReturn = signature.noReturn,
        inferredReturnCount = signature.inferredReturnCount,
        returnAlternatives = signature.returnAlternatives,
        returnCases = signature.returnCases,
        passthrough = signature.passthrough,
        variadicReturns = signature.variadicReturns,
        variadicReturnPrefix = signature.variadicReturnPrefix,
        async = signature.async,
        asyncParameters = signature.asyncParameters,
        asyncSlots = signature.asyncSlots,
        nodiscard = signature.nodiscard,
        narrowArguments = signature.narrowArguments,
        reader = signature.reader,
        effects = signature.effects,
    }
    if inference.openGenerics and next(instance.generics) then
        local displayed = {}
        for name, binding in pairs(typeBindings or bindings) do
            if binding and not instance.generics[name] and not binding.genericPack then
                local value = binding[1]
                local text = ls.vm.viewValue(value, true)
                displayed[name] = (ls.vm.asUnion(value) or ls.vm.asType(value)?.refinement) and '(' .. text .. ')' or text
            end
        end
        instance.displayBindings = displayed
    end
    for group = 1, 2 do
        local isReturn = group == 2
        local slots = isReturn and instance.returns or instance.parameters
        local entries = isReturn and signature.returns or signature.parameters
        local first = not isReturn and signature.receiver and 0 or 1
        local forwarded = not isReturn and signature.forwardedParameters
        local tuple, start
        for index = first, #entries do
            local entry = index == 0 and assert(signature.receiver) or entries[index]
            local result = entry
            local own = not forwarded or index < forwarded.first
            if own and entry.tupleInput and call.signatureHelp and typeBindings then
                tuple = boundTuple(vm, uri, entry.tupleInput, typeBindings)
                start = index
            end
            if tuple then
                local position = index - start + 1
                result = ls.util.tableMerge({}, entry)
                result.value = tuple[position]
                result.type = ls.vm.valueType(result.value)
                if position == tuple.n then tuple = nil end
            elseif own and (entry.generic or entry.expression) then
                local value, pack
                local expression = entry.expression
                if expression then
                    local resolved
                    local check = inference.inputChecks?[expression]
                    if not isReturn and check ~= nil then
                        if check == false then
                            value, resolved = ls.vm.typeValue('any'), true
                        else
                            expression = check
                        end
                    elseif isReturn and typeBindings then
                        value, resolved = inference:arrayHeadReturn(expression, typeBindings, callUri, callee)
                    elseif not isReturn and entry.variadic then
                        value, resolved = parameterInput(vm, signature, entry, inference.receiverBindings)
                        if resolved then
                            local item = ls.vm.signatureInputElement(entry, value)
                            resolved = not ls.vm.callbackBranch(item, vm, signature, expression)
                                   and not ls.vm.genericParameterClass(item)
                        end
                    end
                    if not resolved then
                        value, resolved = ls.vm.evaluateType(vm, uri, expression, nil, typeBindings, isReturn and callUri or nil)
                        if not resolved then return nil end
                        if isReturn and signature.genericPacks and ls.vm.isSignature(value) then
                            value = ls.vm.returnedCallback(vm, signature, call.arguments, expression, value) or value
                        end
                    end
                elseif not isReturn and entry.repeated then
                    local ready
                    value, ready = parameterInput(vm, signature, entry, inference.receiverBindings)
                    if not ready then return nil end
                else
                    local binding = assert(bindings[entry.type])
                    value = binding[1]
                    if entry.spread or entry.variadic then
                        pack = packs[entry.type]
                    end
                end
                result = {
                    name = entry.name,
                    type = ls.vm.valueType(value),
                    bound = true,
                    expression = instance.displayBindings and entry.expression or nil,
                    value = value,
                    optional = entry.optional,
                    deferred = entry.deferred,
                    readonly = entry.readonly,
                    mutable = entry.mutable,
                    variadic = entry.variadic,
                    repeated = entry.repeated,
                    spread = entry.spread,
                    pack = pack,
                }
            end
            if index == 0 then
                instance.receiver = result
            else
                slots[index] = result
            end
        end
    end
    return ls.vm.expandSignaturePacks(instance)
end

---@async
---@param signature VM.Signature
---@param arguments? VM.ValuePack
---@return VM.ValuePack
local function getReturnPack(signature, arguments)
    if signature.inferredReturnCount and signature.inferredReturnCount > 1 then
        local results = unknownReturnSlots(signature.inferredReturnCount)
        results.signature = signature
        return results
    end
    local results = {
        n = 0,
        signature = signature,
    }
    if signature.variadicReturns then
        results.variadic = true
    end
    for _, result in ipairs(signature.returns) do
        local pack = result.pack
        if result.spread and pack then
            results = ls.vm.appendCallTail(results, pack)
            results.signature = signature
        else
            local value = result.value
            if value == nil then
                value = ls.vm.typeValue(result.type)
            end
            if results.alternatives then
                results = ls.vm.appendCallTail(results, { value, n = 1 })
                results.signature = signature
            else
                results.n = results.n + 1
                results[results.n] = value
            end
            if result.spread or result.variadic then
                results.variadic = true
            end
        end
    end
    local passthrough = signature.passthrough
    local alternatives = signature.returnAlternatives
    if signature.returnCases and arguments then
        local filtered = ls.vm.filterBodyReturns(signature.returnCases, arguments)
        if filtered then
            filtered.signature = signature
            if not passthrough then return filtered end
            for slot in pairs(passthrough) do
                filtered[slot] = results[slot]
            end
            results = filtered
            alternatives = filtered.alternatives
        end
    end
    if alternatives and passthrough then
        results.alternatives = {}
        for index, branch in ipairs(alternatives) do
            local copy = table.move(branch, 1, branch.n, 1, { n = branch.n })
            for slot in pairs(passthrough) do
                copy[slot] = results[slot]
            end
            results.alternatives[index] = copy
        end
    else
        results.alternatives = alternatives or results.alternatives
    end
    return results
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee? integer
---@param signature VM.Signature
---@param call? VM.CallArguments
---@return VM.ValuePack? results
---@return boolean complete
local function evaluateSignature(context, uri, ast, callee, signature, call)
    if signature.canInferReturns
    and not signature.returnsInferred
    and type(signature.node) == 'number' then
        local vm = context.vm
        local signatureUri = signature.uri or uri
        local signatureAst = vm.files[signatureUri]
        local graph = vm:getGraph(signatureUri)
        if signatureAst and graph then
            if context.inferring[signatureUri]?[signature.node] then
                ls.vm.markRecursion(context)
                return nil, false
            end
            local recursion = context.recursionCount
            ls.vm.inferFunctionReturns(
                context,
                signatureUri,
                signatureAst,
                graph,
                signature.node,
                signature
            )
            if not signature.returnsInferred and recursion ~= context.recursionCount then return nil, false end
        end
    end
    if not next(signature.generics) and not signature.reader?.infer then
        local arguments = call?.arguments
        if signature.returnCases and not arguments and callee then
            arguments = ls.vm.bodyCallArguments(context, uri, ast, callee, signature.returnCases)
        end
        return getReturnPack(signature, arguments), true
    end
    if not call then
        local complete
        call, complete = ls.vm.evaluateCallArguments(context, uri, ast, callee, nil, true)
        if not complete or not call then
            return nil, false
        end
    end
    local arguments = call.arguments
    local alternatives = arguments.alternatives
    if alternatives then
        local results = {}
        local ambiguous = ls.vm.ambiguousCallbacks(context, uri, ast, callee, signature, call)
        ---@type VM.ParameterQuery[]?
        local queries
        if signature.forwarding and call.signatureHelp and not call.parameterQuery then
            call.parameterQuery = {}
        end
        local query = call.parameterQuery
        if signature.forwarding and query then
            queries = query.alternatives or {}
            query.alternatives = queries
        end
        for index, alternative in ipairs(alternatives) do
            if queries then queries[index] = queries[index] or {} end
            local pack, complete = evaluateSignature(context, uri, ast, callee, signature, {
                arguments = alternative,
                ambiguousCallbacks = ambiguous,
                signatureHelp = call.signatureHelp,
                editingArgument = call.editingArgument,
                incompleteTail = call.incompleteTail,
                parameterQuery = queries?[index],
                tableLiterals = call.tableLiterals,
                literalBases = call.literalBases,
                tableValueNodes = call.tableValueNodes,
            })
            if not complete or not pack then
                return nil, false
            end
            results[#results+1] = pack
        end
        return ls.vm.mergeReturnPacks(results), true
    end
    if signature.reader?.infer and not next(signature.generics) then
        return getReturnPack(ls.vm.readReturnSignature(context, uri, ast, signature, call), arguments), true
    end
    if signature.forwarding then
        signature = ls.vm.forwardedSignature(context, uri, ast, callee, signature, call)
        if not next(signature.generics) then return getReturnPack(signature), true end
    end
    local inference = New 'VM.SignatureInference' (context.vm, signature, uri, call.tableValueNodes)
    inference.ambiguousCallbacks = call.ambiguousCallbacks
    if call.signatureHelp and not arguments.variadic then
        inference.openGenerics = {}
    end
    local bindings, packs = inference:inferTypeArguments(arguments, call.tableLiterals or {})
    if not bindings or not packs then
        return nil, false
    end
    if signature.projectedField then
        local actual = ls.vm.selectPackValue(arguments, 1)
        local literal = call.tableLiterals?[1]
        if not literal and type(actual) == 'table' and not getmetatable(actual) then
            local resolved, ready = ls.vm.evaluateTableValue(context, uri, ast, actual, call.tableValueNodes, nil, callee)
            if not ready then return nil, false end
            actual = resolved
        end
        local member = ls.vm.projectArgumentField(context.vm, actual, signature.projectedField, literal)
        bindings.T = { member, n = 1 }
    end
    local hasExpression = signature.receiver?.expression ~= nil or signature.reader?.infer == true
    local spreadExpression = false
    for _, entry in ipairs(signature.returns) do
        if entry.expression then
            hasExpression = true
            if entry.spread then spreadExpression = true end
        end
        local constraint = signature.generics[entry.type]
        if entry.spread and entry.generic and not packs[entry.type]
        and type(constraint) == 'number' then
            local source = assert(ls.vm.genericConstraintSource(signature, entry.type))
            local signatureAst = assert(context.vm.files[source])
            if signatureAst.kind[constraint] == 'cat-array' then
                local binding = assert(bindings[entry.type])
                local value, complete = ls.vm.evaluateTableValue(
                    context, uri, ast, binding[1], call.tableValueNodes, nil, callee
                )
                if not complete then
                    return nil, false
                end
                value, complete = ls.vm.expandAliases(value)
                if not complete then
                    return nil, false
                end
                local sequence = ls.vm.expandSequence(value, true)
                if sequence then
                    local node = call.tableValueNodes?[binding[1]]
                    if not node then
                        local argument = ast.next[callee]
                        for index, parameter in ipairs(signature.parameters) do
                            if parameter.generic and parameter.type == entry.type and arguments[index] then
                                node = call.tableValueNodes?[arguments[index]] or argument
                                break
                            end
                            argument = ast.next[argument]
                        end
                    end
                    packs[entry.type] = ls.vm.sequenceAtRead(context, uri, ast, node, sequence)
                    if not packs[entry.type] then return nil, false end
                elseif ls.vm.asType(value)?.fields then
                    packs[entry.type] = { n = 0 }
                else
                    return nil, false
                end
            end
        end
    end
    if not hasExpression then
        for _, entry in ipairs(signature.parameters) do
            if entry.expression or call.signatureHelp and entry.tupleInput then
                hasExpression = true
                break
            end
        end
    end
    local typeBindings
    if hasExpression then
        typeBindings = expressionBindings(context, uri, ast, inference, bindings, call, spreadExpression)
        if not typeBindings then
            return nil, false
        end
    end
    local instance = instantiateSignature(inference, bindings, packs, typeBindings, uri, callee, call)
    if not instance then
        return nil, false
    end
    if instance.reader?.infer then
        instance = ls.vm.readReturnSignature(context, uri, ast, instance, call, typeBindings)
    end
    return getReturnPack(instance, arguments), true
end

--- 为调用后验证的读写注解恢复本次调用的泛型绑定。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param signature VM.Signature
---@param write? VM.WriteEffect
---@return table<string, VM.ValuePack?>?
---@return boolean
function ls.vm.effectBindings(context, uri, ast, callee, signature, write)
    if not next(signature.generics) then return signature.outerBindings, true end
    local skip = write?.element and write.receiver or nil
    local call, ready = ls.vm.evaluateCallArguments(context, uri, ast, callee, skip, write ~= nil)
    if not call or not ready then return nil, false end
    local inference = New 'VM.SignatureInference' (context.vm, signature, uri, call.tableValueNodes)
    local inferred = inference:inferTypeArguments(call.arguments, call.tableLiterals or {}, skip)
    if not inferred then return nil, false end
    local bindings = expressionBindings(context, uri, ast, inference, inferred, call)
    return bindings, bindings ~= nil
end

--- 按本次调用的泛型绑定求出写入注解中的类型。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param signature VM.Signature
---@param effect VM.WriteEffect
---@param expression integer
---@return VM.Value?
---@return boolean
function ls.vm.evaluateWriteType(context, uri, ast, callee, signature, effect, expression)
    local bindings, ready = ls.vm.effectBindings(context, uri, ast, callee, signature, effect)
    if not ready then return nil, false end
    return ls.vm.evaluateType(context.vm, effect.uri, expression, nil, bindings, uri)
end

--- 根据已匹配的函数签名求取调用返回值。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee? integer
---@param signature VM.Signature
---@param call? VM.CallArguments 已形成的实参，省略时按需计算
---@return VM.ValuePack? results
---@return boolean complete
function ls.vm.evaluateSignatureCall(context, uri, ast, callee, signature, call)
    return evaluateSignature(context, uri, ast, callee, signature, call)
end

---@async
---@param value? VM.Value
---@return boolean
function ls.vm.isAsyncCallback(value)
    if ls.vm.asType(value)?.aliases then
        value = ls.vm.expandAliases(value)
    end
    local union = ls.vm.asUnion(value)
    if union then
        for _, member in union:each() do
            if ls.vm.isAsyncCallback(member) then
                return true
            end
        end
    end
    if ls.vm.isSignature(value) then
        return value.async == true
    end
    if ls.vm.isOverloadSet(value) then
        for _, signature in ipairs(value.signatures) do
            if signature.async then
                return true
            end
        end
    end
    return false
end

---@async
---@param vm VM
---@param signature VM.Signature
---@param graph VM.Graph
---@param ast LuaParser.Ast
---@param node integer
---@param annotation? integer
local function bindAsync(vm, signature, graph, ast, node, annotation)
    if annotation then
        signature.asyncParameters = asyncNames(ast, annotation)
        signature.async = not signature.asyncParameters or nil
    end
    if signature.async or signature.asyncParameters then
        return
    end
    local param = ast.first[ast.first[node]]
    while param do
        local slot = graph.parameters[param]
        if slot and slot.invoked and not graph.reassignedLocals[param] and not graph.capturedWrites[param] then
            local entry = signature.parameters[slot.index]
            if entry and entry.name and ls.vm.acceptsAsyncCallback(vm, signature, entry) then
                signature.asyncParameters = signature.asyncParameters or {}
                signature.asyncParameters[entry.name] = true
            end
        end
        param = ast.next[param]
    end
end

---@param signature VM.Signature
local function bindSelfReturns(signature)
    if signature.generics.self or signature.outerBindings?.self then return end
    for index, entry in ipairs(signature.returns) do
        if entry.type == 'self' then
            if not signature.returnsSelf then
                signature.returnsSelf = true
                signature.generics = ls.util.tableMerge({}, signature.generics)
                signature.generics.self = true
                signature.returns = ls.util.tableMerge({}, signature.returns)
            end
            local copy = ls.util.tableMerge({}, entry)
            copy.generic = true
            copy.value = nil
            signature.returns[index] = copy
        end
    end
end

--- 从函数声明构造签名，不读取函数体。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param nodeId integer
---@param bindings? table<string, VM.ValuePack?>
---@return (VM.Signature|VM.OverloadSet)? signature
---@return boolean complete
function ls.vm.evaluateFunction(vm, uri, ast, graph, nodeId, bindings)
    local annotation = graph.signatures[nodeId]
    if ast.kind[annotation] == 'cat-reference' then
        local original, complete = ls.vm.evaluateType(vm, uri, annotation)
        if not complete or not ls.vm.isFunctionSignature(original) then
            return nil, false
        end
        return ls.util.tableMerge({}, original), true
    end
    if annotation and ls.vm.hasOverloads(ast, annotation) then
        local signatures, complete = ls.vm.evaluateOverloadFunction(vm, uri, ast, graph, nodeId, annotation, bindings)
        if signatures then
            local contract = ast.asyncFunctions?[nodeId]
            for _, node in ipairs(groupNodes(ast, ast.annotationGroups[annotation]) or {}) do
                if ast.kind[node] == 'cat-async' then
                    contract = node
                end
            end
            for _, member in ipairs(signatures.signatures) do
                if graph.methodSignatures[nodeId] then bindSelfReturns(member) end
                bindAsync(vm, member, graph, ast, nodeId, contract)
            end
        end
        return signatures, complete
    end
    local signature, complete
    if ast.kind[annotation] == 'cat-function' then
        signature, complete = annotatedSignature(vm, uri, ast, annotation, nil, bindings)
        if signature then
            signature = ls.vm.bindMethodReceiver(vm, uri, graph, nodeId, signature)
        end
    else
        signature, complete = declaredSignature(vm, uri, ast, nodeId, annotation, bindings)
    end
    if signature then
        if graph.methodSignatures[nodeId] then bindSelfReturns(signature) end
        signature.forwarding = signature.forwarding or ls.vm.forwardingOf(ast, signature, vm)
        if signature.parameterAlternatives and #signature.returns == 0 then
            signature.canInferReturns = true
        end
        signature.node = nodeId
        signature.name = graph.functionNames?[nodeId]
        signature.narrowArguments = graph.narrowSignatures[nodeId]
        bindAsync(vm, signature, graph, ast, nodeId, ast.asyncFunctions?[nodeId])
    end
    return signature, complete
end

--- 从唯一的函数实现提取补全形参，需解释注解才能确定参数列表时走完整求值。
---@param vm VM
---@param writes VM.Declarations
---@return VM.Signature?
function ls.vm.completionSignature(vm, writes)
    local uri, targets = next(writes)
    if not uri or not targets or targets[2] or next(writes, uri) then return nil end
    local target = targets[1]
    local graph = assert(vm:getBindings(uri))
    local write = graph.fieldWritesByNode[target]
    local node = write?.initializer
    local ast = assert(vm.files[uri])
    if type(node) ~= 'number' or ast.kind[node] ~= 'function'
    or graph.classTypes[target] or write?.returnIndex or write?.declaredType then
        return nil
    end
    local annotation = graph.signatures[node]
    local optional
    if annotation then
        local group = ast.annotationGroups[annotation]
        while annotation and ast.annotationGroups[annotation] == group do
            local kind = ast.kind[annotation]
            if kind == 'cat-overload' or kind == 'cat-reference' or kind == 'cat-function' then
                return nil
            end
            if kind == 'cat-param' and not ast.trailingAnnotations[annotation] then
                local entry = ast.first[annotation]
                local name = ast.first[entry]
                if ast.kind[ast.next[name]] == 'cat-param-pack' then return nil end
                if ast.data[entry] == 'optional' and ast.data[name] then
                    optional = optional or {}
                    optional[ast.data[name]] = true
                end
            end
            annotation = ast.next[annotation]
        end
    end
    local parameters = {}
    local param = ast.first[ast.first[node]]
    while ast.kind[param] == 'param' do
        local name = ast.data[param]
        parameters[#parameters+1] = { name = name, type = 'any', optional = optional?[name] }
        param = ast.next[param]
    end
    return {
        [signatureKind] = true,
        completionWrite = target,
        uri = uri,
        node = node,
        name = graph.functionNames?[node],
        parameters = parameters,
        variadic = param ~= nil,
        returns = {},
        generics = {},
    }
end

--- 普通变参和具名变参都从实现的固定参数之后开始。
---@param ast LuaParser.Ast
---@param functionNode integer
---@return integer
function ls.vm.fixedParameterCount(ast, functionNode)
    local count = 0
    local parameter = ast.first[ast.first[functionNode]]
    while ast.kind[parameter] == 'param' do
        count = count + 1
        parameter = ast.next[parameter]
    end
    return count
end

--- 求函数 `...` 的元素值，或固定参数重载的指定位置；无注解时按 any 处理。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param functionNode integer
---@param index? integer 指定重载参数位置
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateVariadicValue(vm, uri, ast, graph, functionNode, index)
    local signature = ls.vm.evaluateFunction(vm, uri, ast, graph, functionNode)
    if ls.vm.isOverloadSet(signature) then
        local values = ls.vm.createUnion()
        local prefixCount = ls.vm.fixedParameterCount(ast, functionNode)
        local method = graph.methodSignatures[functionNode] ~= nil
        for _, member in ipairs(signature.signatures) do
            local first = prefixCount + 1
            if method and ls.vm.hasExplicitReceiver(ast, member) then
                first = first + 1
            end
            if index then
                local slot = first + index - 1
                local fixed = {}
                local variadicEntry
                for _, parameter in ipairs(member.parameters) do
                    if parameter.variadic or parameter.spread then
                        variadicEntry = parameter
                        break
                    end
                    fixed[#fixed+1] = parameter
                end
                if slot <= #fixed then
                    local parameter = fixed[slot]
                    values:add(parameter.value ~= nil and parameter.value or ls.vm.typeValue(parameter.type or 'any'))
                    if parameter.optional then
                        values:add(ls.vm.typeValue('nil'))
                    end
                else
                    local hasVariadic = variadicEntry ~= nil
                                     or member.variadic
                                     or member.variadicType ~= nil
                                     or member.variadicValue ~= nil
                    if hasVariadic then
                        local variadicValue
                        if variadicEntry and variadicEntry.value ~= nil then
                            variadicValue = variadicEntry.value
                        elseif variadicEntry and variadicEntry.type then
                            variadicValue = ls.vm.typeValue(variadicEntry.type)
                        elseif member.variadicValue ~= nil then
                            variadicValue = member.variadicValue
                        else
                            variadicValue = ls.vm.typeValue(member.variadicType or 'any')
                        end
                        values:add(variadicValue)
                        if #fixed > 0 or slot > 1 then
                            values:add(ls.vm.typeValue('nil'))
                        end
                    else
                        values:add(ls.vm.typeValue('nil'))
                    end
                end
            elseif member.variadicValue == nil then
                if member.variadicType then
                    values:add(ls.vm.typeValue(member.variadicType))
                elseif member.variadic then
                    values:add(ls.vm.typeValue('any'))
                else
                    for slot = first, #member.parameters do
                        local parameter = member.parameters[slot]
                        if parameter.value ~= nil then
                            values:add(parameter.value)
                        else
                            values:add(ls.vm.typeValue(parameter.type))
                        end
                    end
                end
            else
                values:add(member.variadicValue)
            end
        end
        return values:result(), true
    end
    if not ls.vm.isSignature(signature) then
        return nil, false
    end
    if signature.variadicValue ~= nil then
        return signature.variadicValue, true
    end
    return ls.vm.typeValue(signature.variadicType or 'any'), true
end

--- 求 `...` 表达式展开的元素值或指定重载槽位。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param index? integer 指定重载参数位置
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateVarargs(context, uri, ast, nodeId, index)
    local vm = context.vm
    local graph = assert(vm:getGraph(uri))
    local functionNode = graph.varargs?[nodeId]
    if not functionNode then
        return ls.vm.typeValue('any'), true
    end
    return ls.vm.evaluateVariadicValue(vm, uri, ast, graph, functionNode, index)
end

--- 按函数入口可达的返回位置推断返回类型；已有返回注解时跳过。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param nodeId integer
---@param signature VM.Signature
---@param displayOnly? boolean
local function inferReturns(context, uri, ast, graph, nodeId, signature, displayOnly)
    local flow = graph.returnFlows[nodeId]
    local inferring = context.inferring[uri]
    if not flow or inferring?[nodeId] or not signature.canInferReturns then
        return
    end
    inferring = inferring or {}
    context.inferring[uri] = inferring
    inferring[nodeId] = true
    local body = graph.bodySignatures[nodeId]
    if body and ls.vm.inferBodySignature(context, uri, body, signature) then
        inferring[nodeId] = nil
        return
    end
    local packs = {}
    local returnedTables = {}
    local logical
    local unresolved = displayOnly and {} or nil
    local complete = true
    for _, statement in ipairs(flow.returns) do
        local tail = ast.first[statement]
        while ast.next[tail] do
            tail = ast.next[tail]
        end
        ---@type { n: integer, unknownFrom?: integer, [integer]: VM.Value? }
        local values = { n = 0 }
        local child = ast.first[statement]
        while child do
            local following = ast.next[child]
            local value, childComplete = ls.vm.evaluateNode(context, uri, child, child == tail and 0 or nil)
            local multiple = child == tail and (ls.vm.isCall(ast.kind[child]) or ast.kind[child] == 'varargs')
            if not childComplete then
                if not displayOnly then
                    complete = false
                    break
                end
                value = unresolved
                if multiple then
                    values.unknownFrom = values.n + 1
                end
            end
            if childComplete and not multiple
            and (ast.kind[child] == 'read' or ast.kind[child] == 'paren' or ls.vm.asType(value)?.fieldInitializer) then
                value = ls.vm.exportDeclaredTable(context, uri, ast, child, value, true) or value
            end
            if not displayOnly and type(value) == 'table' then
                if multiple and value.n then
                    for i = 1, value.n do
                        returnedTable.record(context.vm, uri, ast, graph, nodeId, statement, value[i], returnedTables)
                    end
                else
                    returnedTable.record(context.vm, uri, ast, graph, nodeId, statement, value, returnedTables)
                end
            end
            if multiple and type(value) == 'table' and value.n then
                if value.variadic and not displayOnly then
                    complete = false
                    break
                end
                values = ls.vm.appendCallTail(values, value)
                if value.variadic then
                    values.n = values.n + 1
                    values.unknownFrom = values.n
                end
            else
                values.n = values.n + 1
                values[values.n] = value
            end
            child = following
        end
        if not complete then
            break
        end
        if not displayOnly then
            values = ls.vm.projectPackReads(context.vm, uri, ast, ast.first[statement], 0, values)
            if #flow.returns == 1 and not flow.fallsThrough and tail and ast.first[statement] == tail
            and (ast.kind[tail] == 'binary' or ast.kind[tail] == 'paren') then
                logical = ls.vm.logicalReturn(context, uri, ast, graph, nodeId, tail, values[1])
            end
        end
        packs[#packs+1] = values
    end
    inferring[nodeId] = nil
    if not complete then
        local count = 0
        for _, statement in ipairs(flow.returns) do
            local child = ast.first[statement]
            local width = 0
            while child do
                local following = ast.next[child]
                if not following and (ls.vm.isCall(ast.kind[child]) or ast.kind[child] == 'varargs') then
                    return
                end
                width = width + 1
                child = following
            end
            count = math.max(count, width)
        end
        signature.inferredReturnCount = count
        return
    end
    signature.inferredReturnCount = nil
    if next(returnedTables) then signature.returnedTables = returnedTables end
    if flow.fallsThrough then
        packs[#packs+1] = { n = 0 }
    end
    local count = 0
    for _, values in ipairs(packs) do
        count = math.max(count, values.n)
    end
    if count == 0 then
        if #packs > 0 then
            signature.inferredReturnCount = 0
        end
        return
    end
    local returns = {}
    for index = 1, count do
        local members = ls.vm.createUnion()
        for _, values in ipairs(packs) do
            if displayOnly and (values[index] == unresolved or values.unknownFrom and index >= values.unknownFrom) then
                returns[index] = { type = 'unknown?' }
                break
            end
            members:add(values[index])
        end
        if not returns[index] then
            local value = members:result()
            returns[index] = { type = ls.vm.valueType(value), value = value }
        end
    end
    if not displayOnly and count > 1 and (#packs > 1 or packs[1].alternatives) then
        signature.returnAlternatives = ls.vm.mergeReturnPacks(packs).alternatives
    end
    if not displayOnly and (flow.guards or logical) then
        signature.returnCases = { flow = flow, packs = packs, logical = logical }
    end
    signature.returns = returns
    signature.returnsInferred = true
    ls.vm.inferPassthrough(ast, graph, nodeId, signature)
end

--- 仅将完整的推断结果写入语义签名。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param nodeId integer
---@param signature VM.Signature
function ls.vm.inferFunctionReturns(context, uri, ast, graph, nodeId, signature)
    inferReturns(context, uri, ast, graph, nodeId, signature)
end

--- 为交互展示补齐无法完整推断的返回槽，不修改原签名。
---@async
---@param vm VM
---@param signature VM.Signature
---@return VM.Signature
function ls.vm.signatureForDisplay(vm, signature)
    local uri, node = signature.uri, signature.node
    if not signature.canInferReturns or signature.returnsInferred or signature.inferredReturnCount == 0
    or not uri or not node or vm.files[uri]?.kind[node] ~= 'function' then
        return ls.vm.contextSignature(vm, signature)
    end
    local copy = ls.util.tableMerge({}, signature)
    vm:withEvaluation(inferReturns, uri, vm.files[uri], assert(vm:getGraph(uri)), node, copy, true)
    return ls.vm.contextSignature(vm, copy)
end

--- 判断形参允许异步回调、只接收同步回调，或缺少明确的回调约束。
---@async
---@param vm VM
---@param signature VM.Signature
---@param entry VM.SignatureEntry
---@return boolean?
function ls.vm.acceptsAsyncCallback(vm, signature, entry)
    if entry.acceptsAsync ~= nil then return entry.acceptsAsync end
    local value = entry.value
    if value == nil and (entry.expression or entry.generic and type(signature.generics[entry.type]) == 'number') then
        local ast = signature.uri and vm.files[signature.uri]
        if ast?.kind[entry.expression] == 'cat-function' then
            return ast?.data[entry.expression] == true
        end
        local complete
        value, complete = parameterInput(vm, signature, entry)
        if not complete then return nil end
    end
    if ls.vm.isAsyncCallback(value) then return true end
    if entry.type == 'function' or ls.vm.isFunctionSignature(value)
    or ls.vm.asType(value)?.type == 'function' or ls.vm.callbackBranch(value) then
        return false
    end
    return nil
end

--- 为省略接收者的重载保留主签名约束，隔离别名及重载自身的同名泛型。
---@async
---@param vm VM
---@param signature VM.Signature
---@param overload VM.Signature
---@return VM.SignatureEntry
function ls.vm.overloadReceiver(vm, signature, overload)
    local receiver = assert(signature.receiver)
    if not receiver.generic and not receiver.expression then return receiver end
    local ast = assert(vm.files[assert(signature.uri)])
    if overload.uri == signature.uri and overload.node then
        local inherited
        for name, constraint in pairs(signature.generics) do
            local used = receiver.generic and receiver.type == name
                      or receiver.expression and ls.vm.signatureUsesGeneric(ast, receiver.expression, name)
            if used and not ls.vm.signatureUsesGeneric(ast, overload.node, name) then
                if overload.generics[name] then goto shadowed end
                inherited = inherited or ls.util.tableMerge({}, overload.generics)
                inherited[name] = constraint
            end
        end
        if inherited then overload.generics = inherited end
        return receiver
    end
    ::shadowed::
    local value, complete = parameterInput(vm, signature, receiver)
    if not complete or receiver.generic and signature.generics[receiver.type] == true then
        value = ls.vm.typeValue('any')
    end
    return {
        name = 'self', type = ls.vm.valueType(value), value = value, bound = true,
        readonly = receiver.readonly, mutable = receiver.mutable,
    }
end

---@param signature VM.Signature
---@param tail? VM.Signature
---@return integer
local function inputCount(signature, tail)
    if signature.variadic and (tail or signature).variadicExpression then
        return #signature.parameters + 1
    end
    return #signature.parameters
end

---@param signature VM.Signature
---@param slot integer
---@param tail? VM.Signature
---@return VM.SignatureEntry
local function inputDeclaration(signature, slot, tail)
    if slot == 0 then return assert(signature.receiver) end
    return signature.parameters[slot] or {
        type = 'any', expression = (tail or signature).variadicExpression, variadic = true, repeated = true,
    }
end

---@async
---@param vm VM
---@param uri Uri
---@param signature VM.Signature
---@param instance VM.Signature
---@param classes table<integer, VM.Type>
---@param call VM.CallArguments
---@param first? integer
local function checkClassInputs(vm, uri, signature, instance, classes, call, first)
    if call.arguments.alternatives then return end
    local inference = New 'VM.SignatureInference' (vm, signature, uri, call.tableValueNodes)
    local offset = collectInputs(inference, call.arguments, call.tableLiterals or {}, nil, classes)
    if not offset then return end
    local tail = signature.parameters[#signature.parameters]
    local expanded
    if tail?.variadic and not tail?.repeated and tail?.expression and not classes[#signature.parameters] then
        local value, complete = parameterInput(vm, signature, tail, inference.receiverBindings)
        if not complete then return end
        local _, array = ls.vm.signatureInputElement(tail, value)
        expanded = array
    end
    if not inference:collectVariadicInputs(call, offset, classes, expanded) then return end
    if not first and not next(inference.bindings) then return end
    for slot, class in pairs(classes) do
        local entry = inputDeclaration(signature, slot)
        local start = slot + offset
        local last = entry.variadic and call.arguments.n or start
        if start > last then goto continue end
        local value, complete = parameterInput(vm, signature, entry, inference.bindings)
        if not complete then goto continue end
        value = ls.vm.signatureInputElement(entry, value)
        local fallback
        if first and entry.variadic then
            local declared = parameterInput(vm, signature, entry, inference.receiverBindings)
            fallback = ls.vm.signatureInputElement(entry, declared)
        end
        local conflict, ordinary
        for position = start, last do
            local actual = call.arguments[position]
            if type(actual) ~= 'table' then goto nextPosition end
            local expected
            if ls.vm.classArgumentConflict(vm, actual, class, value) then
                conflict = conflict or { type = ls.vm.valueType(value), value = value, optional = entry.optional }
                expected = conflict
            elseif fallback ~= nil then
                ordinary = ordinary or { type = ls.vm.valueType(fallback), value = fallback, optional = entry.optional }
                expected = ordinary
            end
            if expected then
                local index = first and first + position - 1 or position - offset
                instance.checkedInputs = instance.checkedInputs or {}
                instance.checkedInputs[index] = expected
            end
            ::nextPosition::
        end
        ::continue::
    end
end

---@param signature VM.Signature
---@return VM.Signature
local function copyForCheck(signature)
    local instance = ls.util.tableMerge({}, signature)
    instance.parameters = table.move(signature.parameters, 1, #signature.parameters, 1, {})
    return instance
end

---@async
---@param vm VM
---@param target VM.Signature
---@return table<integer, VM.Type>?
local function forwardedClasses(vm, target)
    local classes
    for index = 1, inputCount(target) do
        local entry = inputDeclaration(target, index)
        if entry ~= target.receiver and entry.expression then
            local value, complete = parameterInput(vm, target, entry)
            local item = ls.vm.signatureInputElement(entry, value)
            local class = complete and ls.vm.genericParameterClass(item)
            if class then
                classes = classes or {}
                classes[index] = class
            end
        end
    end
    return classes
end

---@param signature VM.Signature
---@param item? VM.Value
---@return boolean
local function needsCallbackClasses(signature, item)
    local shape = ls.vm.asType(item)
    if not ls.vm.isSignature(item) and not ls.vm.asUnion(item) and not shape?.fields and not shape?.aliases then
        return false
    end
    for _, constraint in pairs(signature.generics) do
        if type(constraint) == 'number' then return true end
    end
    return false
end

---@async
---@param vm VM
---@param uri Uri
---@param signature VM.Signature
---@param call? VM.CallArguments
---@return table<integer, table<string, VM.ValuePack?>>
local function callbackClassChecks(vm, uri, signature, call)
    if not call or call.arguments.alternatives then return {} end
    local inference = New 'VM.SignatureInference' (vm, signature, uri, call.tableValueNodes)
    inference.ambiguousCallbacks = call.ambiguousCallbacks
    inference.callbackChecks = {}
    local offset, pending = collectInputs(inference, call.arguments, call.tableLiterals or {})
    if not offset or pending and not inference:inferPendingCallbacks(pending) then return {} end
    return inference:checkedCallbackClasses()
end

--- 按声明约束检查复合形参，回调与泛型类额外使用本次调用的独立输入。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param signature VM.Signature
---@return VM.Signature
function ls.vm.argumentCheckSignature(vm, uri, ast, callee, signature)
    if not next(signature.generics) then return signature end
    local receiverBindings
    local fullCall
    if signature.receiver?.expression then
        fullCall = vm:withEvaluation(ls.vm.evaluateCallArguments, uri, ast, callee)
        if fullCall and fullCall.arguments.n > 0 and not fullCall.arguments.alternatives then
            local inference = New 'VM.SignatureInference' (vm, signature, uri)
            if inference:bindReceiver(fullCall.arguments) then
                receiverBindings = inference.receiverBindings
            end
        end
    end
    local instance
    ---@type table<integer, VM.Type>?
    local classes
    local first = signature.receiver?.expression and 0 or 1
    local input = signature.forwardedInput
    local count = inputCount(signature, input?.signature)
    local directChecks, forwardedChecks
    local expand
    for index = first, count do
        local forwarded = input and index >= input.first and input.signature or nil
        local extra = index > #signature.parameters
        local entry = inputDeclaration(signature, index, forwarded)
        if not entry.expression and not (entry.generic and (forwarded or receiverBindings?[entry.type])) then goto continue end
        local value, complete, item, checks
        local dependent = index > 0 and entry ~= signature.receiver and dependentInput(vm, forwarded or signature, entry)
        if dependent then
            value, complete = vm:withEvaluation(function (context) ---@async
                fullCall = fullCall or ls.vm.evaluateCallArguments(context, uri, ast, callee)
                if not fullCall or fullCall.arguments.alternatives?[2] then return nil, false end
                local call = fullCall
                if forwarded and input then
                    local start = input.first + (ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0)
                    call = ls.vm.forwardedCall(fullCall, start)
                end
                return expectedParameter(context, uri, ast, forwarded or signature, entry, call)
            end)
        elseif forwarded then
            value, complete = parameterInput(vm, forwarded, entry)
        else
            value, complete = parameterInput(vm, signature, entry, receiverBindings)
        end
        if not complete then goto continue end
        if dependent then goto checked end
        item = ls.vm.signatureInputElement(entry, value)
        if index > 0 and entry.expression and entry ~= signature.receiver and needsCallbackClasses(forwarded or signature, item) then
            fullCall = fullCall or vm:withEvaluation(ls.vm.evaluateCallArguments, uri, ast, callee)
            if forwarded and input then
                if not forwardedChecks and fullCall and not fullCall.arguments.alternatives then
                    local start = input.first + (ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0)
                    forwardedChecks = callbackClassChecks(vm, uri, forwarded, ls.vm.forwardedCall(fullCall, start))
                end
                checks = forwardedChecks?[entry.expression]
            else
                directChecks = directChecks or callbackClassChecks(vm, uri, signature, fullCall)
                checks = directChecks[entry.expression]
            end
        end
        if (not forwarded or extra) and index > 0 and ls.vm.callbackBranch(item, vm, forwarded or signature, entry.expression) then
            local offset = ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0
            local position = index + offset
            local inferred, ready = vm:withEvaluation(function (context) ---@async
                fullCall = fullCall or ls.vm.evaluateCallArguments(context, uri, ast, callee)
                local call = fullCall or ls.vm.evaluateCallArguments(context, uri, ast, callee, position)
                if not call or call.arguments.alternatives then return nil, false end
                if forwarded and input then
                    call = ls.vm.forwardedCall(call, input.first + offset)
                    position = index - input.first + 1
                end
                return expectedParameter(context, uri, ast, forwarded or signature, entry, call, position, checks)
            end)
            if ready then value = inferred end
        elseif checks then
            local bindings = not forwarded and receiverBindings and ls.util.tableMerge(checks, receiverBindings) or checks
            local inferred, ready = parameterInput(vm, forwarded or signature, entry, bindings)
            if ready then value = inferred end
        elseif not forwarded and index > 0 and entry ~= signature.receiver and entry.expression and count > 1 then
            local class = ls.vm.genericParameterClass(item)
            if class then
                classes = classes or {}
                classes[index] = class
            end
        end
        ::checked::
        instance = instance or copyForCheck(signature)
        if extra then
            instance.variadicType = ls.vm.valueType(value)
            instance.variadicValue = value
            goto continue
        end
        if entry.variadic and not entry.repeated and entry.expression then expand = true end
        local parameter = ls.util.tableMerge({}, entry)
        parameter.type = ls.vm.valueType(value)
        parameter.value = value
        if index == 0 then
            instance.receiver = parameter
        else
            instance.parameters[index] = parameter
        end
        ::continue::
    end
    local innerClasses = input and inputCount(input.signature) > 1 and next(input.signature.generics)
                     and forwardedClasses(vm, input.signature)
    if classes or innerClasses then
        fullCall = fullCall or vm:withEvaluation(ls.vm.evaluateCallArguments, uri, ast, callee)
        if fullCall and not fullCall.arguments.alternatives then
            instance = instance or copyForCheck(signature)
            if classes then
                checkClassInputs(vm, uri, signature, instance, classes, fullCall)
            end
            if input and innerClasses then
                local first = input.first + (ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0)
                local inner = ls.vm.forwardedCall(fullCall, first)
                checkClassInputs(vm, uri, input.signature, instance, innerClasses, inner, input.first)
            end
        end
    end
    if expand and instance then return ls.vm.expandSignaturePacks(instance) or instance end
    return instance or signature
end

--- 以实现的形参顺序合并对外签名的输入，保留各签名独立的调用约束。
---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param fn integer
---@param index integer
---@return VM.Value? value
---@return boolean complete
function ls.vm.overloadInput(vm, uri, graph, fn, index)
    local overloads, complete = vm:evaluate(uri, fn)
    if not complete or not ls.vm.isOverloadSet(overloads) then return nil, false end
    local members = ls.vm.createUnion()
    local colon = graph.methodSignatures[fn] ~= nil
    for _, signature in ipairs(overloads.signatures) do
        local view = ls.vm.signatureForCall(vm, signature, colon)
        local entry = ls.vm.signatureParameterAt(view, index)
        if entry then
            if signature.uri == uri and signature.node == fn and not entry.sourceType then
                goto continue
            end
            if entry.spread or entry.generic and type(signature.generics[entry.type]) ~= 'number' then
                return ls.vm.typeValue('any'), true
            end
            local value, resolved = parameterInput(vm, signature, entry)
            if not resolved then return nil, false end
            if ls.vm.asType(value)?.type == 'any' then return value, true end
            members:add(value)
        end
        if not entry or entry.optional then
            members:add(nil)
        end
        ::continue::
    end
    if members.n == 0 then return ls.vm.typeValue('any'), true end
    return members:result(), true
end

--- 取得形参在所属函数签名上的声明类型；无确定注解时保持未求值状态。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param nodeId integer
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateParameter(vm, uri, ast, graph, nodeId)
    local slot = graph.parameters[nodeId]
    if not slot then
        local declared = graph.declaredTypes[nodeId]
        if not declared or ast.kind[nodeId] ~= 'cat-entry-name' then return nil, false end
        local method = graph.localOwners[nodeId]
        local generics = ls.vm.collectSignatureGenerics(ast, graph.signatures[method])
        if not next(generics) or not containsGeneric(ast, declared, generics) then
            return ls.vm.evaluateType(vm, uri, declared)
        end
        local entry = signatureTypeEntry(vm, uri, ast, declared, generics)
        return parameterInput(vm, { uri = uri, generics = generics }, entry)
    end
    local annotation = graph.signatures[slot.functionNode]
    if annotation and ls.vm.hasOverloads(ast, annotation) then
        return ls.vm.overloadInput(vm, uri, graph, slot.functionNode, slot.index)
    end
    local signature, complete = ls.vm.evaluateFunction(vm, uri, ast, graph, slot.functionNode)
    if not complete then
        return nil, false
    end
    if not signature or ls.vm.isOverloadSet(signature) then
        return nil, true
    end
    local entry = signature.parameters[slot.index]
    if not entry then
        return nil, true
    end
    if entry.type == 'any' and not entry.sourceType and not entry.expression then
        local inferred, knownNil = ls.vm.contextParameter(vm, uri, ast, graph, slot.functionNode, slot.index)
        if inferred ~= nil or knownNil then
            return inferred, true
        end
    end
    return parameterInput(vm, signature, entry)
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param signature? VM.Value
---@return VM.ValuePack? results
---@return boolean complete
local function evaluateCallTarget(context, uri, ast, nodeId, signature)
    local callee = ast.first[nodeId]
    local callable = ls.vm.resolveCallable(context.vm, signature)
    if not callable then
        return nil, false
    end
    if ls.vm.isSpeculative(signature) then
        local pack, complete = evaluateCallTarget(context, uri, ast, nodeId, ls.vm.speculativeBase(signature))
        if not complete or not pack then return nil, false end
        return ls.vm.speculatePack(pack), true
    end
    if ls.vm.isOverloadSet(callable) then
        return ls.vm.evaluateOverloadCall(context, uri, ast, nodeId, callable)
    end
    local results, resolved = evaluateSignature(context, uri, ast, callee, callable)
    if resolved and results and callee and callable.returnedTables then
        results = returnedTable.instantiate(context.vm, uri, ast, callee, callable.returnedTables, results)
    end
    if callable.classFactory?.prototype and callee then
        local literal = ls.vm.factoryNameNode(ast, callee, callable)
        if literal then
            local value, ready = ls.vm.evaluateNamedType(context.vm, uri, ast.data[literal])
            if ready and ls.vm.asType(value)?.classes then
                results = results or { n = 0 }
                local prototype = ls.vm.asType(value)
                if prototype then
                    prototype.prototype = true
                end
                results[1] = value
                results.n = math.max(results.n, 1)
                return results, true
            end
        end
    end
    return results, resolved
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param signature? VM.Value
---@param shortCircuit? VM.ValuePack
---@return VM.ValuePack? results
---@return boolean complete
local function evaluateCallTargets(context, uri, ast, nodeId, signature, shortCircuit)
    local union = ls.vm.asUnion(signature)
    if not union and not shortCircuit then
        return evaluateCallTarget(context, uri, ast, nodeId, signature)
    end
    if union?.n == 0 then
        return nil, false
    end
    local targets = union or { signature, n = 1 }
    local packs = {}
    for index = 1, targets.n do
        local results, complete = evaluateCallTarget(context, uri, ast, nodeId, targets[index])
        if not complete or not results then
            return nil, false
        end
        packs[index] = results
    end
    if shortCircuit then
        packs[#packs+1] = shortCircuit
    end
    return ls.vm.mergeReturnPacks(packs), true
end

--- 根据可选调用目标合并正常返回与短路路径。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param signature? VM.Value
---@return VM.ValuePack? results
---@return boolean complete
function ls.vm.evaluateOptionalCall(context, uri, ast, nodeId, signature)
    local hasValue, hasSkipped, complete, skipped
    signature, hasValue, hasSkipped, complete, skipped = ls.vm.splitChain(
        context.vm, uri, ast.first[nodeId], signature, ast.kind[nodeId] == 'safe-call', context.fieldQuery)
    if not complete then
        return nil, false
    end
    if not hasValue then
        if ast.optionalChainFalsy then
            ls.vm.recordOptionalStep(context, uri, nodeId, nil, false, skipped)
        end
        return { skipped, n = 1 }, true
    end
    local shortCircuit = hasSkipped and { skipped, n = 1 } or nil
    if ast.optionalChainFalsy and shortCircuit then
        local results, resolved = evaluateCallTargets(context, uri, ast, nodeId, signature)
        if not resolved or not results then return nil, false end
        ls.vm.recordOptionalStep(context, uri, nodeId, ls.vm.selectPackValue(results, 1), true, skipped)
        return ls.vm.mergeReturnPacks { results, shortCircuit }, true
    end
    return evaluateCallTargets(context, uri, ast, nodeId, signature, shortCircuit)
end

--- 根据被调函数的签名求取调用返回值。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@return VM.ValuePack? results
---@return boolean complete
function ls.vm.evaluateCall(context, uri, ast, nodeId)
    local callee = ast.first[nodeId]
    local signature, complete = ls.vm.evaluateNode(context, uri, callee)
    if not complete then
        return nil, false
    end
    if ast.kind[nodeId] == 'safe-call' or ls.vm.hasSafeChain(ast, callee) then
        return ls.vm.evaluateOptionalCall(context, uri, ast, nodeId, signature)
    end
    if ls.vm.isFunctionSignature(signature) then
        return evaluateCallTarget(context, uri, ast, nodeId, signature)
    end
    signature, complete = ls.vm.expandAliases(signature)
    if not complete then
        return nil, false
    end
    return evaluateCallTargets(context, uri, ast, nodeId, ls.vm.accessValue(signature))
end

---@alias VM.SignatureUnionView async fun(value?: VM.Value, render?: async fun(member?: VM.Value): string): string?

local function parameterLabel(name, readonly, mutable, deferred)
    local access = readonly and 'readonly' or mutable and 'mutable'
    if access then
        return '(' .. access .. (deferred and ', deferred) ' or ') ') .. name
    end
    if deferred then return '(deferred) ' .. name end
    return name
end

---@async
---@param value? VM.Value
---@param singleQuoted? boolean
---@return string?
local function structuredParameterView(value, singleQuoted)
    local abstract = ls.vm.asType(value)
    if abstract?.arguments or abstract?.array or abstract?.tuple or abstract?.fields
    or abstract?.indexer or abstract?.indexers or abstract?.refinement or ls.vm.asUnion(value)?.speculative then
        return ls.vm.viewValue(value, singleQuoted)
    end
end

--- 展示函数名、泛型和形参，供补全标题和完整签名复用。
---@async
---@param signature VM.Signature
---@param singleQuoted? boolean
---@param viewConstraint? fun(node: integer, owner?: VM.Signature): string?
---@param viewUnion? VM.SignatureUnionView
---@param showAttributes? boolean
---@return string head
---@return string prefix
---@return string[] parameters
function ls.vm.viewSignatureHead(signature, singleQuoted, viewConstraint, viewUnion, showAttributes)
    local genericPacks = {}
    for name in pairs(signature.genericPacks or {}) do
        genericPacks[name] = true
    end
    for _, entry in ipairs(signature.parameters) do
        if entry.genericPack then
            genericPacks[entry.type] = true
        end
    end
    ---@type table<VM.SignatureEntry|string, VM.Signature>?
    local owners
    local source = signature.forwardedView
    local variadicOwner = signature
    while source do
        if source.variadic then variadicOwner = source end
        owners = owners or {}
        for _, entry in ipairs(source.parameters) do owners[entry] = source end
        for name in pairs(source.generics) do
            if not signature.generics[name] then owners[name] = owners[name] or source end
        end
        source = source.forwardedView
    end
    local parameters = {}
    for _, entry in ipairs(signature.parameters) do
        local name = entry.name or ''
        local typeName = entry.type
        local displayed = ls.vm.displayValue(entry.value)
        local preview = viewUnion?(displayed)
        local owner = owners?[entry] or signature
        if entry.expression and viewConstraint and (owner.displayBindings or not entry.bound and entry.value == nil) then
            typeName = viewConstraint(entry.expression, owner) or typeName
        elseif preview then
            typeName = preview
        elseif entry.bound or not rawequal(displayed, entry.value) then
            typeName = ls.vm.viewValue(displayed, singleQuoted)
        else
            typeName = structuredParameterView(displayed, singleQuoted) or typeName
        end
        if entry.genericPack then
            name = name .. typeName
            typeName = structuredParameterView(signature.variadicValue, singleQuoted) or signature.variadicType or 'any'
        end
        local unnamed = name == ''
        if unnamed then name = typeName end
        if entry.optional then
            name = name .. '?'
        end
        if showAttributes then name = parameterLabel(name, entry.readonly, entry.mutable, entry.deferred) end
        parameters[#parameters+1] = unnamed and name or '{}: {}' % { name, typeName }
    end
    if signature.variadic then
        local name = signature.variadicName and '...' .. signature.variadicName or '...'
        if showAttributes then name = parameterLabel(name, signature.variadicReadonly, signature.variadicMutable, signature.variadicDeferred) end
        local value = signature.variadicValue
        local typeName = variadicOwner.variadicExpression and viewConstraint?(variadicOwner.variadicExpression, variadicOwner)
                      or viewUnion?(value)
                      or structuredParameterView(value, singleQuoted)
                      or signature.variadicType or 'any'
        parameters[#parameters+1] = '{}: {}' % { name, typeName }
    end
    local genericNames = {}
    for name, constraint in pairs(signature.generics) do
        if not (genericPacks[name] and constraint == true and not signature.genericPacks?[name]) then
            genericNames[#genericNames+1] = name
        end
    end
    if owners then
        for name in pairs(owners) do
            if type(name) == 'string' then genericNames[#genericNames+1] = name end
        end
    end
    table.sort(genericNames)
    if viewConstraint then
        for index, name in ipairs(genericNames) do
            local owner = owners?[name] or signature
            local constraint = owner.generics[name]
            local constraintOwner = owner
            local source = ls.vm.genericConstraintSource(owner, name)
            if source and source ~= owner.uri then
                constraintOwner = ls.util.tableMerge({}, owner)
                constraintOwner.uri = source
            end
            local text = type(constraint) == 'number' and viewConstraint(constraint, constraintOwner)
            if text then
                genericNames[index] = genericPacks[name]
                    and '{}:{}' % { name, text }
                    or '{}: {}' % { name, text }
            end
            local default = owner.genericDefaults?[name]
            local defaultText = default and viewConstraint(default, owner)
            if defaultText then
                genericNames[index] = genericNames[index] .. ' = ' .. defaultText
            end
        end
    end
    local generics = #genericNames > 0 and '<' .. table.concat(genericNames, ', ') .. '>' or ''
    local prefix = signature.async and 'async ' or ''
    local asyncParameters = signature.asyncParameters
    if asyncParameters then
        local names = {}
        for _, entry in ipairs(signature.parameters) do
            if entry.name and asyncParameters[entry.name] and not owners?[entry] then
                names[#names+1] = entry.name
            end
        end
        if #names > 0 then
            prefix = 'async[' .. table.concat(names, ', ') .. '] '
        end
    end
    local start = '{}function {}{}(' % { prefix, signature.name or '', generics }
    return start .. table.concat(parameters, ', ') .. ')', start, parameters
end

---@async
---@param alternatives VM.ValuePack[]
---@param singleQuoted? boolean
---@param viewUnion? VM.SignatureUnionView
---@return string
local function viewReturnGroup(alternatives, singleQuoted, viewUnion)
    ---@async
    local function render(value)
        local tuple = ls.vm.asType(value)?.tuple
        if not tuple then return 'nil' end
        if tuple.n == 1 then return ls.vm.viewValue(tuple[1], singleQuoted) end
        return '...' .. ls.vm.viewValue(value, singleQuoted)
    end
    local choices = ls.vm.createUnion()
    for _, branch in ipairs(alternatives) do
        if branch.n == 1 and branch[1] == nil then
            choices:add(nil)
        else
            choices:add(ls.vm.createTuple(branch))
        end
    end
    local preview = viewUnion?(choices, render)
    if preview then return preview end
    local parts = {}
    for index, value in choices:each() do
        parts[index] = render(value)
    end
    return table.concat(parts, ' | ')
end

--- 同时生成签名、首个形参前的文本和各形参的完整展示文本。
---@async
---@param signature VM.Signature
---@param singleQuoted? boolean
---@param showEmptyTable? boolean
---@param viewConstraint? fun(node: integer, owner?: VM.Signature): string?
---@param viewUnion? VM.SignatureUnionView
---@param showAttributes? boolean
---@return string label
---@return string prefix
---@return string[] parameters
function ls.vm.viewSignatureParts(signature, singleQuoted, showEmptyTable, viewConstraint, viewUnion, showAttributes)
    local head, start, parameters = ls.vm.viewSignatureHead(signature, singleQuoted, viewConstraint, viewUnion, showAttributes)
    if signature.canInferReturns and not signature.returnsInferred or #signature.returns == 0 then
        return head, start, parameters
    end
    local lines = { head }
    local index = 1
    for _, entry in ipairs(ls.vm.returnEntries(signature, true)) do
        local prefix = index == 1 and '  -> '
            or index < 10 and '  {}. ' % { index }
            or '  {} ' % { index }
        local pack = entry.spread and entry.pack
        if pack and pack.alternatives then
            lines[#lines+1] = prefix .. viewReturnGroup(pack.alternatives, singleQuoted, viewUnion)
            index = index + pack.n
            goto CONTINUE
        end
        local value = entry.value
        local empty = showEmptyTable and type(value) == 'table' and getmetatable(value) == nil and next(value) == nil
        local expression = entry.expression and viewConstraint and viewConstraint(entry.expression)
        local typeText = signature.displayBindings and expression
            or empty and '{}'
            or viewUnion?(value)
            or value ~= nil and ls.vm.viewValue(value, singleQuoted)
            or expression
            or entry.type
        local label = entry.spread and (entry.generic or entry.expression) and '...' .. typeText
                   or entry.name and '{}: {}' % { entry.name, typeText }
                   or typeText
        lines[#lines+1] = prefix .. label
        index = index + 1
        ::CONTINUE::
    end
    return table.concat(lines, '\n'), start, parameters
end

--- 展示函数签名，参数按声明顺序排列，返回注解另起一行。
---@async
---@param signature VM.Signature
---@param singleQuoted? boolean
---@param showEmptyTable? boolean
---@param viewConstraint? fun(node: integer, owner?: VM.Signature): string?
---@param viewUnion? VM.SignatureUnionView
---@param showAttributes? boolean
---@return string
function ls.vm.viewSignature(signature, singleQuoted, showEmptyTable, viewConstraint, viewUnion, showAttributes)
    local label = ls.vm.viewSignatureParts(signature, singleQuoted, showEmptyTable, viewConstraint, viewUnion, showAttributes)
    return label
end
