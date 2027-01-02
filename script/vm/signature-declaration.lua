local guide = require 'parser.guide'
local classCall = require 'vm.generic-class-call'
local hasTypeArgumentCountError = require 'vm.signature-arity'
---@type table<LuaParser.Ast, table<integer, integer[]>>
local groupsBySnapshot = setmetatable({}, { __mode = 'k' })

local signatureInfo = require 'vm.signature'
local signatureKind = signatureInfo.signatureKind
local unwrapSignatureType = signatureInfo.unwrapSignatureType
local factoryTypeParameter = signatureInfo.factoryTypeParameter
local isFixedSignatureType = signatureInfo.isFixedSignatureType
local usesGeneric = signatureInfo.usesGeneric
local typeNameParameter = signatureInfo.typeNameParameter
local isGenericTypeNode = signatureInfo.isGenericTypeNode
local containsGeneric = signatureInfo.containsGeneric

---@param ast LuaParser.Ast
---@param typeNode? integer
---@return string?
local function parameterDefault(ast, typeNode)
    local node = ast.next[typeNode]
    if ast.kind[node] == 'cat-param-default' then return ast.data[node] end
    return nil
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

--- 按接收者绑定和声明约束求出函数体内的形参类型。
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

--- 在函数体入口为可省略的形参补上空值分支。
---@param value? VM.Value
---@return VM.Value?
local function optionalInput(value)
    local kind = ls.vm.asType(value)?.type
    if kind == 'any' or kind == 'unknown' then return value end
    local members = ls.vm.createUnion()
    members:add(value)
    members:add(nil)
    return members:result()
end

--- 从函数类型注解构造签名，保留外层泛型作用域。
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
                    if slot.sourceType then slot.defaultText = parameterDefault(ast, slot.sourceType) end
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

--- 取同一快照内指定注解组的节点。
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

--- 结合函数形参和注解组构造声明签名。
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
    local primary = annotation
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
    if parameterEntries and ast.argumentSignatures then
        local entries, rest = ls.vm.argumentParameterEntries(ast, nodeId, primary)
        if entries then
            for name, entry in pairs(entries) do
                parameterEntries[name] = entry
            end
            varargType = rest or varargType
        end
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
                defaultText = parameterDefault(ast, typeNode),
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
    local async, asyncParameters, nodiscard, nodiscardReason, classFactory, reader
    for _, node in ipairs(groupNodes(ast, group) or {}) do
        local kind = ast.kind[node]
        if kind == 'cat-async' then
            asyncParameters = asyncNames(ast, node)
            async = not asyncParameters or nil
        elseif kind == 'cat-nodiscard' then
            nodiscard = true
            nodiscardReason = guide.annotationReason(ast, node)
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
        nodiscardReason = nodiscardReason,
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

return {
    asyncNames = asyncNames,
    parameterInput = parameterInput,
    optionalInput = optionalInput,
    annotatedSignature = annotatedSignature,
    groupNodes = groupNodes,
    signatureTypeEntry = signatureTypeEntry,
    declaredSignature = declaredSignature,
}
