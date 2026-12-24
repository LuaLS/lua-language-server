---@alias VM.SignatureEntry { bound?: true, name?: string, type: string, value?: VM.Value, inputValue?: VM.Value, optional?: true, deferred?: true, readonly?: true, mutable?: true, variadic?: boolean, spread?: boolean, generic?: true, genericPack?: true, typeNameExpression?: integer, expression?: integer, sourceType?: integer|false, pack?: VM.ValuePack }

---@class VM.Signature
---@field completionWrite? integer # 仅补全列表使用，详情按此写入重新求值
---@field [table] boolean?
---@field fieldDepth? integer # 合并函数字段时相对首个声明的继承深度
---@field uri? Uri
---@field node? integer # 创建该函数值的函数字面量或函数类型注解
---@field name? string
---@field parameters VM.SignatureEntry[]
---@field receiver? VM.SignatureEntry
---@field returns VM.SignatureEntry[]
---@field generics table<string, true|integer>
---@field genericPacks? table<string, true>
---@field genericDefaults? table<string, integer>
---@field outerBindings? table<string, VM.ValuePack?>
---@field forwarding? VM.Forwarding
---@field forwardedParameters? { first: integer, signature: VM.Signature }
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
---@field noReturn? true
---@field async? true
---@field asyncParameters? table<string, true>
---@field nodiscard? true
---@field narrowArguments? table<integer, VM.NarrowArgument>
---@field constructorView? true # 工厂类上返回自身实例的类重载
---@field classFactory? { index: integer, node: integer, generic?: string, typed?: true, prototype?: true, arguments?: table<integer, string> }
---@field canInferReturns? true
---@field returnsInferred? true
---@field inferredReturnCount? integer
---@field variadicReturns? true
---@field variadicReturnPrefix? integer

local signatureKind = {}
---@type VM.AnnotationHelpers
local annotation = require 'vm.annotation'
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
    if mode == 'spread' and boundPack then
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
            expression = nodeId
        else
            local complete
            value, complete = ls.vm.evaluateType(vm, uri, nodeId, seen, bindings, nil, generics)
            if not complete then
                return nil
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
    signature.forwarding = ls.vm.forwardingOf(ast, signature)
    return ls.vm.expandSignaturePacks(signature)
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
    if (not mode or mode == 'optional' or mode == 'variadic')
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
    if typeNode and isGenericTypeNode(ast, typeNode, generics) then
        return { type = ast.data[typeNode], generic = true, sourceType = sourceType }, true
    end
    if typeNode and containsGeneric(ast, typeNode, generics) then
        return { type = 'any', expression = typeNode, sourceType = sourceType }, true
    end
    local name, value, complete = fixedSignatureType(vm, uri, typeNode, generics, bindings)
    return { type = name, value = value, sourceType = sourceType }, complete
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
    local noReturn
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
    if receiverEntry and (next(generics) or parameterAttribute(ast, receiverEntry, 'mutable')) then
        local graph = vm:getBindings(uri)
        if graph?.methodSignatures[nodeId] then
            local typeNode = ast.next[ast.first[receiverEntry]]
            local mutable = parameterAttribute(ast, receiverEntry, 'mutable')
            if not explicitSelf and typeNode and (mutable or isGenericTypeNode(ast, typeNode, generics)) then
                receiver = signatureTypeEntry(vm, uri, ast, typeNode, generics, true, outerBindings)
                receiver.name = 'self'
                receiver.mutable = mutable
            end
        elseif graph?.methodOwners[nodeId] and parameters[1]?.name == 'self' and parameters[1]?.generic then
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
            local target = ast.first[node]
            local key = ast.next[target]
            if ast.kind[target] == 'cat-entry-name' and ast.kind[key] == 'cat-entry-name' then
                reader = { receiver = ast.data[target], key = ast.data[key] }
            end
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
    return ls.vm.expandSignaturePacks {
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
        returns = returns,
        generics = generics,
        genericPacks = genericPacks,
        genericDefaults = defaults,
        outerBindings = outerBindings,
        classFactory = classFactory,
        reader = reader,
        effects = ls.vm.signatureWrites(uri, ast, groupNodes(ast, group), parameters),
        canInferReturns = canInferReturns,
        variadicReturns = variadicReturns or nil,
        variadicReturnPrefix = variadicReturnPrefix,
        async = async,
        asyncParameters = asyncParameters,
        nodiscard = nodiscard,
        noReturn = noReturn,
    }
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
        local keyName, valueName = annotation.genericClassIndexField(vm, declaration)
        if not keyName or not valueName then
            return false
        end
        local argumentNodes = {}
        local argument = ast.next[nameNode]
        while argument do
            argumentNodes[#argumentNodes+1] = argument
            argument = ast.next[argument]
        end
        local target = self:genericArgumentScope(scope, declaration.uri, parameters, defaults, argumentNodes)
        if not target or not target.generics[keyName] or not target.generics[valueName] then
            return false
        end
        local expanded, complete = ls.vm.expandAliases(actual)
        if not complete then
            return false
        end
        local actualType = ls.vm.asType(expanded)
        local indexer = actualType?.indexer
        local actualArguments, actualClasses = actualType?.arguments, actualType?.classes
        if not indexer and actualArguments and actualClasses then
            local actualDeclaration = actualClasses[1]
            if actualDeclaration
            and #actualClasses == 1
            and actualDeclaration.uri == declaration.uri
            and actualDeclaration.node == declaration.node then
                local values = {}
                for position, parameter in ipairs(parameters) do
                    values[parameter] = { actualArguments[position] }
                end
                indexer = { values[keyName][1], values[valueName][1], n = 2 }
            end
        end
        if not indexer then
            return true
        end
        return self:addCandidate(target, keyName, indexer[1], side)
           and self:addCandidate(target, valueName, indexer[2], side)
    end
    if kind == 'cat-function' then
        local expanded, complete = ls.vm.expandAliases(actual)
        if not complete then
            return false
        end
        if not ls.vm.isSignature(expanded) then
            return true
        end
        local group = ast.first[nodeId]
        if ast.kind[group] == 'cat-generics' or next(expanded.generics) then
            return true
        end
        while group do
            local isParameter = ast.kind[group] == 'cat-params'
            local slots = isParameter and expanded.parameters or expanded.returns
            local slotSide = side or 'returns'
            if isParameter then
                slotSide = side == 'parameters' and 'returns' or 'parameters'
            end
            local entry, index = ast.first[group], 1
            while entry do
                local slot = slots[index]
                local mode = ast.data[entry]
                local child = ast.first[entry]
                if ast.kind[child] == 'cat-entry-name' then
                    child = ast.next[child]
                end
                if not isParameter and mode == 'spread'
                and ast.kind[child] == 'cat-name' and generics[ast.data[child]] then
                    local pack = ls.vm.unresolvedCallbackReturns(expanded)
                    if pack then
                        return self:bindPack(ast.data[child], pack)
                    end
                    pack = { n = 0 }
                    for position = index, #slots do
                        local item = slots[position]
                        if item.pack then
                            pack = ls.vm.appendCallTail(pack, item.pack)
                        else
                            pack.n = pack.n + 1
                            local value = item.value
                            if value == nil then
                                value = ls.vm.typeValue(item.type)
                            end
                            pack[pack.n] = value
                            if item.spread or item.variadic then
                                pack.variadic = true
                            end
                        end
                    end
                    if expanded.variadicReturns and not pack.variadic then
                        return false
                    end
                    return self:bindPack(ast.data[child], pack)
                end
                if not slot or slot.variadic or slot.spread or (mode and mode ~= 'optional') then
                    break
                end
                local value = slot.value
                if value == nil then
                    value = ls.vm.typeValue(slot.type)
                end
                if child and not self:inferCompoundArgument(scope, child, value, nil, slotSide) then
                    return false
                end
                entry, index = ast.next[entry], index + 1
            end
            group = ast.next[group]
        end
        return true
    end
    local indexFields = ls.vm.indexTableFieldNodes(ast, nodeId)
    if indexFields and tableLiteral then
        return self:inferIndexedTableLiteral(scope, indexFields, actual, side)
    end
    local keyNode, valueNode = ls.vm.indexTableNodes(ast, nodeId, vm, uri)
    if keyNode and valueNode then
        if tableLiteral and kind == 'cat-generic' then
            return self:inferIndexedTableLiteral(scope, { { key = keyNode, value = valueNode } }, actual, side)
        end
        local expanded, complete = ls.vm.expandAliases(actual)
        if not complete then
            return false
        end
        local abstract = ls.vm.asType(expanded)
        local key, value
        local indexer, array, tuple = abstract?.indexer, abstract?.array, abstract?.tuple
        local classes = abstract?.classes
        if not indexer and classes and #classes == 1 then
            local declaration = classes[1]
            local targetAst = assert(vm.files[declaration.uri])
            local base = annotation.declarationBody(targetAst, declaration.node)
            local bindings
            if targetAst.kind[base] == 'cat-generics' then
                bindings = annotation.classBindings(vm, declaration, abstract?.arguments)
                if not bindings then
                    return false
                end
                base = targetAst.next[base]
            end
            if base and targetAst.kind[base] == 'cat-table' then
                local following = targetAst.next[base]
                if not following or targetAst.kind[following] == 'cat-tail' then
                    local shape, shapeComplete = ls.vm.evaluateType(vm, declaration.uri, base, nil, bindings)
                    if not shapeComplete then
                        return false
                    end
                    indexer = ls.vm.asType(shape)?.indexer
                end
            end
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
        local abstract = ls.vm.asType(expanded)
        for _, field in ipairs(recordFields) do
            local value, found
            local actualFields = abstract?.fields
            if actualFields then
                for _, actualField in ipairs(actualFields) do
                    if actualField.name == field.name then
                        value, found = actualField.value, true
                        break
                    end
                end
            elseif tableLiteral and type(expanded) == 'table' then
                value = rawget(expanded, field.name)
                found = value ~= nil
            else
                return true
            end
            if found and not self:inferCompoundArgument(scope, field.type, value, nil, side) then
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
        local array = abstract?.array
        local tuple = abstract?.tuple
        if kind == 'cat-tuple' then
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
        if array then
            return self:inferCompoundArgument(scope, assert(ast.first[nodeId]), array[1], nil, side, typeName)
        end
        if abstract?.classes then
            local item, found = ls.vm.classArrayElement(abstract)
            if found then
                return self:inferCompoundArgument(scope, assert(ast.first[nodeId]), item, nil, side, typeName)
            end
        end
        local indexer = abstract?.indexer
        if indexer then
            local key, keyComplete = ls.vm.expandAliases(indexer[1])
            if not keyComplete then
                return false
            end
            local keyType = ls.vm.asType(key)?.type
            if keyType == 'integer' or keyType == 'number' then
                return self:inferCompoundArgument(scope, assert(ast.first[nodeId]), indexer[2], nil, side, typeName)
            end
        end
        if tuple then
            if tuple.n == 0 then
                return true
            end
            local elements = ls.vm.createUnion()
            for index = 1, tuple.n do
                elements:add(tuple[index])
            end
            return self:inferCompoundArgument(scope, assert(ast.first[nodeId]), elements:result(), nil, side, typeName)
        end
        if tableLiteral and type(expanded) == 'table' then
            local elements = ls.vm.getTableArrayElements(expanded)
            if elements.n > 0 then
                return self:inferCompoundArgument(scope, assert(ast.first[nodeId]), elements:result(), nil, side, typeName)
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
        local compatible = ls.vm.isSubtype(actual, constraint)
        if not compatible then
            return compatible == false
        end
    else
        local expanded, expandedComplete = ls.vm.expandAliases(actual)
        if not expandedComplete then
            return false
        end
        local union = ls.vm.asUnion(expanded)
        if union then
            local remaining = ls.vm.createUnion()
            for _, member in union:each() do
                local covered = ls.vm.isSubtype(member, constraint)
                if covered == nil then
                    return false
                end
                if not covered then
                    remaining:add(member)
                end
            end
            if remaining.n == 0 then
                return true
            end
            actual = remaining:result()
        elseif not (tableLiteral and constraint == nil) then
            local covered = ls.vm.isSubtype(expanded, constraint)
            if covered ~= false then
                return covered == true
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
        local ast = assert(self.vm.files[assert(self.signature.uri)])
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
        local pack = { n = candidate.n, variadic = candidate.variadic }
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
    local constraint = self.constraints[name]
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
        local family = self:literalFamily(actual)
        if family and family == self:literalFamily(previous[1]) then
            local members = ls.vm.createUnion()
            members:add(previous[1])
            members:add(actual)
            actual = members:result()
        elseif constraint then
            actual = constraint[1]
        else
            actual = ls.vm.typeValue('any')
        end
    end
    self.bindings[name] = { actual, n = 1 }
    return true
end

---@async
---@param arguments VM.ValuePack
---@param tableLiterals table<integer, true?>
---@param incompleteArgument? integer 补全位置，不参与类型推断
---@return table<string, VM.ValuePack?>? bindings
---@return table<string, VM.ValuePack?>? packs
function Inference:inferTypeArguments(arguments, tableLiterals, incompleteArgument)
    local vm = self.vm
    local signature = self.signature
    for name, node in pairs(signature.generics) do
        if node ~= true then
            local value, complete = ls.vm.evaluateType(vm, assert(signature.uri), node, nil, signature.outerBindings)
            if not complete then
                return nil
            end
            self.constraints[name] = { value, n = 1 }
        end
    end
    local offset = ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0
    local receiver = signature.receiver
    if offset == 1 and receiver?.generic and arguments.n > 0 and incompleteArgument ~= 1 then
        local actual = ls.vm.operatorOperand(vm, ls.vm.selectPackValue(arguments, 1))
        if not self:addCandidate(self.scope, receiver.type, actual) then
            return nil
        end
    end
    for slot, parameter in ipairs(signature.parameters) do
        local index = slot + offset
        if incompleteArgument and (index == incompleteArgument or index > arguments.n) then
            goto continue
        end
        local name = parameter.generic and parameter.type or nil
        local actual = ls.vm.selectPackValue(arguments, index)
        if actual == nil and parameter.optional and not parameter.variadic then
            if signature.inferredParams?[slot] then
                self.bindings[parameter.type] = { n = 1 }
            end
            goto continue
        end
        if parameter.typeNameExpression then
            if not self:inferCompoundArgument(self.scope, parameter.typeNameExpression, actual, tableLiterals[index], nil, true) then
                return nil
            end
        elseif parameter.expression and not parameter.variadic then
            if not self:inferCompoundArgument(self.scope, parameter.expression, actual, tableLiterals[index]) then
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
    for name in pairs(signature.generics) do
        if not self.bindings[name] then
            local input, output = self.callbackInputs[name], self.callbackOutputs[name]
            if input and not output then
                self.bindings[name] = input
            elseif output and not input then
                self.bindings[name] = { output:result(), n = 1 }
            elseif not signature.genericDefaults?[name] then
                self.bindings[name] = self.constraints[name] or { ls.vm.typeValue('any'), n = 1 }
            end
        end
    end
    local defaults = signature.genericDefaults
    if defaults and not annotation.applyFunctionDefaults(vm, assert(signature.uri), defaults, self.bindings, signature.outerBindings) then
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
        local value, complete = ls.vm.evaluateTableValue(
            context, uri, ast, binding[1], call.tableValueNodes, seen
        )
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
    local inference = New 'VM.SignatureInference' (context.vm, signature)
    local bindings = inference:inferTypeArguments(call.arguments, call.tableLiterals or {}, incompleteArgument)
    if not bindings then
        return nil, false
    end
    if entry.generic then
        return bindings[entry.type]?[1], true
    end
    local types = expressionBindings(context, uri, ast, inference, bindings, call)
    if not types then
        return nil, false
    end
    return ls.vm.evaluateType(context.vm, assert(signature.uri), assert(entry.expression), nil, types)
end

---@async
---@param inference VM.SignatureInference
---@param bindings table<string, VM.ValuePack?>
---@param packs table<string, VM.ValuePack?>
---@param typeBindings? table<string, VM.ValuePack?>
---@param callUri Uri
---@param callee integer
---@return VM.Signature?
local function instantiateSignature(inference, bindings, packs, typeBindings, callUri, callee)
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
        parameters = {},
        returns = {},
        generics = {},
        variadic = signature.variadic,
        variadicName = signature.variadicName,
        variadicType = signature.variadicType,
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
        nodiscard = signature.nodiscard,
        narrowArguments = signature.narrowArguments,
        effects = signature.effects,
    }
    for group = 1, 2 do
        local isReturn = group == 2
        local slots = isReturn and instance.returns or instance.parameters
        local entries = isReturn and signature.returns or signature.parameters
        for index, entry in ipairs(entries) do
            if entry.generic or entry.expression then
                local value, pack
                if entry.expression then
                    local resolved
                    if isReturn and typeBindings then
                        value, resolved = inference:arrayHeadReturn(entry.expression, typeBindings, callUri, callee)
                    end
                    if not resolved then
                        value, resolved = ls.vm.evaluateType(vm, uri, entry.expression, nil, typeBindings, isReturn and callUri or nil)
                        if not resolved then return nil end
                    end
                else
                    local binding = assert(bindings[entry.type])
                    value = binding[1]
                    if entry.spread or entry.variadic then
                        pack = packs[entry.type]
                    end
                end
                slots[index] = {
                    name = entry.name,
                    type = ls.vm.valueType(value),
                    bound = true,
                    value = value,
                    optional = entry.optional,
                    deferred = entry.deferred,
                    readonly = entry.readonly,
                    mutable = entry.mutable,
                    variadic = entry.variadic,
                    spread = entry.spread,
                    pack = pack,
                }
            else
                slots[index] = entry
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
            ls.vm.inferFunctionReturns(
                context,
                signatureUri,
                signatureAst,
                graph,
                signature.node,
                signature
            )
        end
    end
    if not next(signature.generics) then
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
    if arguments.alternatives then
        local results = {}
        for _, alternative in ipairs(arguments.alternatives) do
            local pack, complete = evaluateSignature(context, uri, ast, callee, signature, {
                arguments = alternative,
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
    if signature.forwarding then
        signature = ls.vm.forwardedSignature(context, uri, ast, callee, signature, call)
        if not next(signature.generics) then return getReturnPack(signature), true end
    end
    local inference = New 'VM.SignatureInference' (context.vm, signature)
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
    local hasExpression, spreadExpression = false, false
    for _, entry in ipairs(signature.returns) do
        if entry.expression then
            hasExpression = true
            if entry.spread then spreadExpression = true end
        end
        local constraint = signature.generics[entry.type]
        if entry.spread and entry.generic and not packs[entry.type]
        and type(constraint) == 'number' then
            local signatureAst = assert(context.vm.files[assert(signature.uri)])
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
            if entry.expression then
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
    local instance = instantiateSignature(inference, bindings, packs, typeBindings, uri, callee)
    if not instance then
        return nil, false
    end
    return getReturnPack(instance, arguments), true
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
---@param signature VM.Signature
---@param graph VM.Graph
---@param ast LuaParser.Ast
---@param node integer
---@param annotation? integer
local function bindAsync(signature, graph, ast, node, annotation)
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
            if entry and entry.name and ls.vm.isAsyncCallback(entry.value) then
                signature.asyncParameters = signature.asyncParameters or {}
                signature.asyncParameters[entry.name] = true
            end
        end
        param = ast.next[param]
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
                bindAsync(member, graph, ast, nodeId, contract)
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
        signature.forwarding = signature.forwarding or ls.vm.forwardingOf(ast, signature)
        if signature.parameterAlternatives and #signature.returns == 0 then
            signature.canInferReturns = true
        end
        signature.node = nodeId
        signature.name = graph.functionNames?[nodeId]
        signature.narrowArguments = graph.narrowSignatures[nodeId]
        bindAsync(signature, graph, ast, nodeId, ast.asyncFunctions?[nodeId])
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
            if  not displayOnly and ast.kind[child] == 'read' and graph.definitions[child]
            and graph.fieldReadWrites[child] and type(value) == 'table' then
                local source = context.vm.tableSources[value]
                if source?.uri == uri then
                    local points = returnedTables[source] or {}
                    points[#points+1] = child
                    returnedTables[source] = points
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
    for source, points in pairs(returnedTables) do
        source.returns = points
    end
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

---@async
---@param vm VM
---@param signature VM.Signature
---@param entry VM.SignatureEntry
---@return VM.Value? value
---@return boolean complete
local function parameterInput(vm, signature, entry)
    local value = entry.value
    if value == nil and (entry.expression or entry.generic and type(signature.generics[entry.type]) == 'number') then
        local signatureUri = assert(signature.uri)
        local bindings = {}
        for name, binding in pairs(signature.outerBindings or {}) do
            bindings[name] = binding
        end
        for name in pairs(signature.generics) do
            bindings[name] = { ls.vm.typeValue('any'), n = 1 }
        end
        for name, constraint in pairs(signature.generics) do
            if type(constraint) == 'number' then
                local constrained, constraintComplete = ls.vm.evaluateType(
                    vm, signatureUri, constraint, nil, bindings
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
        value, complete = ls.vm.evaluateType(vm, signatureUri, entry.expression, nil, bindings)
        if not complete then
            return nil, false
        end
    end
    if value == nil then
        value = ls.vm.typeValue(entry.type)
    end
    return value, true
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
        return nil, false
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
        local inferred = ls.vm.contextParameter(vm, uri, ast, graph, slot.functionNode, slot.index)
        if inferred ~= nil then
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
    local hasValue, hasNil, complete, nilMember
    signature, hasValue, hasNil, complete, nilMember = ls.vm.splitOptional(signature)
    if not complete then
        return nil, false
    end
    if not hasValue then
        return { nilMember, n = 1 }, true
    end
    local shortCircuit = hasNil and { nilMember, n = 1 } or nil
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

--- 展示函数名、泛型和形参，供补全标题和完整签名复用。
---@async
---@param signature VM.Signature
---@param singleQuoted? boolean
---@param viewConstraint? fun(node: integer): string?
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
    local parameters = {}
    for _, entry in ipairs(signature.parameters) do
        local name = entry.name or ''
        local typeName = entry.type
        local displayed = ls.vm.displayValue(entry.value)
        local preview = viewUnion?(displayed)
        if preview then
            typeName = preview
        elseif entry.bound or not rawequal(displayed, entry.value)
        or ls.vm.asType(displayed)?.tuple or ls.vm.asUnion(displayed)?.speculative then
            typeName = ls.vm.viewValue(displayed, singleQuoted)
        end
        if entry.genericPack then
            name = name .. typeName
            typeName = signature.variadicType or 'any'
        end
        if entry.optional then
            name = name .. '?'
        end
        if showAttributes then name = parameterLabel(name, entry.readonly, entry.mutable, entry.deferred) end
        parameters[#parameters+1] = '{}: {}' % { name, typeName }
    end
    if signature.variadic then
        local name = signature.variadicName and '...' .. signature.variadicName or '...'
        if showAttributes then name = parameterLabel(name, signature.variadicReadonly, signature.variadicMutable, signature.variadicDeferred) end
        local value = signature.variadicValue
        local typeName = viewUnion?(value)
                      or ls.vm.asUnion(value)?.speculative and ls.vm.viewValue(value, singleQuoted)
                      or signature.variadicType or 'any'
        parameters[#parameters+1] = '{}: {}' % { name, typeName }
    end
    local genericNames = {}
    for name, constraint in pairs(signature.generics) do
        if not (genericPacks[name] and constraint == true and not signature.genericPacks?[name]) then
            genericNames[#genericNames+1] = name
        end
    end
    table.sort(genericNames)
    if viewConstraint then
        for index, name in ipairs(genericNames) do
            local constraint = signature.generics[name]
            local text = type(constraint) == 'number' and viewConstraint(constraint)
            if text then
                genericNames[index] = genericPacks[name]
                    and '{}:{}' % { name, text }
                    or '{}: {}' % { name, text }
            end
            local default = signature.genericDefaults?[name]
            local defaultText = default and viewConstraint(default)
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
            if entry.name and asyncParameters[entry.name] then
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
---@param viewConstraint? fun(node: integer): string?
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
        local typeText = empty and '{}'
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
---@param viewConstraint? fun(node: integer): string?
---@param viewUnion? VM.SignatureUnionView
---@param showAttributes? boolean
---@return string
function ls.vm.viewSignature(signature, singleQuoted, showEmptyTable, viewConstraint, viewUnion, showAttributes)
    local label = ls.vm.viewSignatureParts(signature, singleQuoted, showEmptyTable, viewConstraint, viewUnion, showAttributes)
    return label
end
