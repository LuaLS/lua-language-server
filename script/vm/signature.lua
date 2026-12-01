---@alias VM.SignatureEntry { name?: string, type: string, value?: VM.Value, optional?: true, variadic?: boolean, spread?: boolean, generic?: true }

---@class VM.Signature
---@field [table] boolean?
---@field parameters VM.SignatureEntry[]
---@field returns VM.SignatureEntry[]
---@field generics table<string, true>
---@field variadic? boolean
---@field noReturn? true
---@field narrowArguments? table<integer, VM.NarrowArgument>

local signatureKind = {}

---@param ast LuaParser.AstSnapshot
---@param nodeId? integer
---@return integer?
local function unwrapSignatureType(ast, nodeId)
    while ast.kind[nodeId] == 'cat-paren' or ast.kind[nodeId] == 'cat-described' do
        nodeId = ast.first[nodeId]
    end
    return nodeId
end

---@param ast LuaParser.AstSnapshot
---@param nodeId? integer
---@return boolean
local function isFixedSignatureType(ast, nodeId)
    local kind = ast.kind[unwrapSignatureType(ast, nodeId)]
    return kind == 'cat-name'
        or kind == 'cat-integer'
        or kind == 'cat-string'
        or kind == 'cat-boolean'
        or kind == 'cat-optional'
        or kind == 'cat-union'
        or kind == 'cat-intersection'
end

---@param ast LuaParser.AstSnapshot
---@param nodeId? integer
---@param generics table<string, true>
---@return boolean
local function usesGeneric(ast, nodeId, generics)
    nodeId = unwrapSignatureType(ast, nodeId)
    local kind = ast.kind[nodeId]
    if kind == 'cat-name' then
        return generics[ast.data[nodeId]] == true
    end
    if kind == 'cat-optional' or kind == 'cat-union' or kind == 'cat-intersection' then
        local child = ast.first[nodeId]
        return usesGeneric(ast, child, generics)
            or kind ~= 'cat-optional' and usesGeneric(ast, ast.next[child], generics)
    end
    return false
end

---@param vm VM
---@param uri Uri
---@param ast LuaParser.AstSnapshot
---@param entry integer
---@param generics table<string, true>
---@return VM.SignatureEntry? result
local function signatureEntry(vm, uri, ast, entry, generics)
    local nodeId = ast.first[entry]
    local name
    if ast.kind[nodeId] == 'cat-entry-name' then
        name = ast.data[nodeId]
        nodeId = ast.next[nodeId]
    end
    nodeId = unwrapSignatureType(ast, nodeId)
    local mode = ast.data[entry]
    local kind = ast.kind[nodeId]
    local generic = kind == 'cat-name' and generics[ast.data[nodeId]] or nil
    local typeName = 'any'
    local value
    if generic or kind == 'cat-name' and ls.vm.isBasicType(ast.data[nodeId]) then
        typeName = ast.data[nodeId]
    elseif kind == 'cat-integer' or kind == 'cat-string' or kind == 'cat-boolean' then
        value = ast.data[nodeId]
        if value ~= nil then
            typeName = ls.vm.valueType(value)
        end
    elseif isFixedSignatureType(ast, nodeId) and not usesGeneric(ast, nodeId, generics) then
        local complete
        value, complete = ls.vm.evaluateType(vm, uri, nodeId)
        if not complete then
            return nil
        end
        typeName = ls.vm.valueType(value)
    end
    return {
        name = name,
        type = typeName,
        value = value,
        generic = generic,
        optional = mode == 'optional' or nil,
        variadic = mode == 'variadic' or mode == 'variadic-optional',
        spread = mode == 'spread' or mode == 'spread-optional',
    }
end

---@param vm VM
---@param uri Uri
---@param ast LuaParser.AstSnapshot
---@param nodeId integer
---@return VM.Signature? signature
---@return boolean complete
local function annotatedSignature(vm, uri, ast, nodeId)
    local signature = { [signatureKind] = true, parameters = {}, returns = {}, generics = {} }
    local group = ast.first[nodeId]
    while group do
        local kind = ast.kind[group]
        local entry = ast.first[group]
        while entry do
            if kind == 'cat-generics' then
                local name = ast.data[ast.first[entry]]
                signature.generics[name] = true
            elseif kind == 'cat-params' or kind == 'cat-returns' then
                local slot = signatureEntry(vm, uri, ast, entry, signature.generics)
                if not slot then
                    return nil, false
                end
                local slots = kind == 'cat-params' and signature.parameters or signature.returns
                slots[#slots+1] = slot
            end
            entry = ast.next[entry]
        end
        group = ast.next[group]
    end
    return signature, true
end

---@param ast LuaParser.AstSnapshot
---@param entry? integer
---@param typeNode? integer
---@return integer?
local function fixedSignatureNode(ast, entry, typeNode)
    local mode = ast.data[entry]
    if (not mode or mode == 'optional') and isFixedSignatureType(ast, typeNode) then
        return typeNode
    end
end

---@param vm VM
---@param uri Uri
---@param typeNode integer|false|nil
---@return string name
---@return VM.Value? value
---@return boolean complete
local function fixedSignatureType(vm, uri, typeNode)
    if not typeNode then
        return 'any', nil, true
    end
    local ast = assert(vm.files[uri])
    if ast.kind[typeNode] == 'cat-name' then
        local name = ast.data[typeNode]
        if ls.vm.isBasicType(name) then
            return name, nil, true
        end
    end
    local value, complete = ls.vm.evaluateType(vm, uri, typeNode)
    return ls.vm.valueType(value), value, complete
end

---@param vm VM
---@param uri Uri
---@param ast LuaParser.AstSnapshot
---@param nodeId integer
---@param annotation? integer
---@return VM.Signature? signature
---@return boolean complete
local function declaredSignature(vm, uri, ast, nodeId, annotation)
    local parameterEntries = annotation and {} or nil
    local returns = {}
    local group = ast.annotationGroups[annotation]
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
                local typeNode = fixedSignatureNode(ast, entry, ast.next[nameNode])
                if typeNode then
                    if parameterEntries[name] == nil then
                        parameterEntries[name] = entry
                    else
                        parameterEntries[name] = false
                    end
                end
            end
        elseif kind == 'cat-return' then
            local entry = ast.first[annotation]
            while ast.kind[entry] == 'cat-return-entry' do
                if not ast.data[entry] then
                    local typeNode = ast.first[entry]
                    if ast.kind[typeNode] == 'cat-entry-name' then
                        typeNode = ast.next[typeNode]
                    end
                    if not isFixedSignatureType(ast, typeNode) then
                        typeNode = nil
                    end
                    local name, value, complete = fixedSignatureType(vm, uri, typeNode)
                    if not complete then
                        return nil, false
                    end
                    returns[#returns+1] = { type = name, value = value }
                end
                entry = ast.next[entry]
            end
        end
        annotation = ast.next[annotation]
        ::continue::
    end
    local parameters = {}
    local parameter = ast.first[ast.first[nodeId]]
    local variadic = false
    while parameter do
        if ast.kind[parameter] == 'param' then
            local name = ast.data[parameter]
            local entry = parameterEntries?[name]
            local typeNode = entry and ast.next[ast.first[entry]] or nil
            local typeName, value, complete = fixedSignatureType(vm, uri, typeNode)
            if not complete then
                return nil, false
            end
            parameters[#parameters+1] = {
                name = name,
                type = typeName,
                value = value,
                optional = ast.data[entry] == 'optional' or nil,
            }
        else
            variadic = true
        end
        parameter = ast.next[parameter]
    end
    if #returns == 0 then
        returns[1] = { type = 'any' }
    end
    return { [signatureKind] = true, parameters = parameters, variadic = variadic, returns = returns, generics = {} }, true
end

---@alias VM.GenericArgument string|VM.Type|VM.Union

---@param value? VM.Value
---@return VM.GenericArgument
local function argumentType(value)
    local abstract = ls.vm.asType(value)
    if abstract and (abstract.classes or abstract.aliases) then
        return abstract
    end
    return ls.vm.asUnion(value) or ls.vm.valueType(value)
end

---@param left VM.GenericArgument
---@param right VM.GenericArgument
---@return boolean
local function sameArgumentType(left, right)
    if ls.vm.sameTypeMember(left, right) then
        return true
    end
    local leftUnion, rightUnion = ls.vm.asUnion(left), ls.vm.asUnion(right)
    if not leftUnion or not rightUnion or leftUnion.n ~= rightUnion.n then
        return false
    end
    for index, member in leftUnion:each() do
        if not ls.vm.sameTypeMember(member, rightUnion[index]) then
            local found = false
            for _, candidate in rightUnion:each() do
                if ls.vm.sameTypeMember(member, candidate) then
                    found = true
                    break
                end
            end
            if not found then
                return false
            end
        end
    end
    return true
end

---@param binding VM.GenericArgument
---@return VM.Value?
local function boundValue(binding)
    if type(binding) == 'string' then
        return ls.vm.typeValue(binding)
    end
    return binding
end

---@param signature VM.Signature
---@param arguments { n: integer, [integer]: VM.GenericArgument? }
---@return VM.ValuePack
local function applySignature(signature, arguments)
    local bindings = {}
    local packs = {}
    for index, parameter in ipairs(signature.parameters) do
        local name = parameter.type
        if parameter.generic then
            if parameter.variadic then
                local pack = {}
                for position = index, arguments.n do
                    pack[#pack+1] = arguments[position]
                end
                packs[name] = pack
            else
                local actual = arguments[index] or 'nil'
                local previous = bindings[name]
                bindings[name] = previous and not sameArgumentType(previous, actual) and 'any' or actual
            end
        end
    end
    local results = { n = 0 }
    for _, result in ipairs(signature.returns) do
        local name = result.type
        if result.generic and result.spread and packs[name] then
            for _, item in ipairs(packs[name]) do
                results.n = results.n + 1
                results[results.n] = boundValue(item)
            end
        else
            results.n = results.n + 1
            local value = result.value
            if value == nil then
                value = boundValue(result.generic and (bindings[name] or 'any') or name)
            end
            results[results.n] = value
        end
    end
    return results
end

---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.AstSnapshot
---@param callee? integer
---@param signature VM.Signature
---@return VM.ValuePack? results
---@return boolean complete
local function evaluateSignature(context, uri, ast, callee, signature)
    local arguments = { n = 0 }
    if next(signature.generics) then
        if ast.kind[callee] == 'method' then
            local receiver, complete = ls.vm.evaluateNode(context, uri, ast.first[callee])
            if not complete then
                return nil, false
            end
            arguments.n = 1
            arguments[1] = argumentType(receiver)
        end
        local argument = ast.next[callee]
        while argument do
            local following = ast.next[argument]
            local expand = not following and ast.kind[argument] == 'call'
            local value, complete = ls.vm.evaluateNode(context, uri, argument, expand and 0 or nil)
            if not complete then
                return nil, false
            end
            if expand then
                if type(value) ~= 'table' then
                    return nil, false
                end
                for index = 1, value.n do
                    arguments.n = arguments.n + 1
                    arguments[arguments.n] = argumentType(value[index])
                end
            else
                arguments.n = arguments.n + 1
                arguments[arguments.n] = argumentType(value)
            end
            argument = following
        end
    end
    return applySignature(signature, arguments), true
end

--- 判断值是否为函数签名。
---@param value? VM.Value
---@return boolean
function ls.vm.isSignature(value)
    return type(value) == 'table' and value[signatureKind] == true
end

--- 从函数声明构造签名，不读取函数体。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.AstSnapshot
---@param graph VM.Graph
---@param nodeId integer
---@return VM.Signature? signature
---@return boolean complete
function ls.vm.evaluateFunction(vm, uri, ast, graph, nodeId)
    local annotation = graph.signatures[nodeId]
    local signature, complete
    if ast.kind[annotation] == 'cat-function' then
        signature, complete = annotatedSignature(vm, uri, ast, annotation)
    else
        signature, complete = declaredSignature(vm, uri, ast, nodeId, annotation)
    end
    if signature then
        signature.noReturn = graph.noReturnSignatures[nodeId]
        signature.narrowArguments = graph.narrowSignatures[nodeId]
    end
    return signature, complete
end

--- 根据被调函数的签名求取调用返回值。
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.AstSnapshot
---@param nodeId integer
---@return VM.ValuePack? results
---@return boolean complete
function ls.vm.evaluateCall(context, uri, ast, nodeId)
    local callee = ast.first[nodeId]
    local signature, complete = ls.vm.evaluateNode(context, uri, callee)
    if complete and ls.vm.isSignature(signature) then
        ---@cast signature VM.Signature
        return evaluateSignature(context, uri, ast, callee, signature)
    end
    return nil, false
end
