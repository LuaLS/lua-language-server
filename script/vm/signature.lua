---@alias VM.TupleInput { expression: integer, length: integer, branch?: integer, alternatives?: integer }
---@alias VM.ArgumentSource { uri: Uri, node: integer }
---@alias VM.SignatureEntry { argumentSource?: VM.ArgumentSource, tupleInput?: VM.TupleInput, bound?: true, name?: string, type: string, value?: VM.Value, inputValue?: VM.Value, optional?: true, defaultText?: string, deferred?: true, readonly?: true, mutable?: true, variadic?: boolean, repeated?: true, spread?: boolean, generic?: true, genericPack?: true, typeNameExpression?: integer, expression?: integer, sourceType?: integer|false, pack?: VM.ValuePack, acceptsAsync?: boolean, callbackAsync?: boolean }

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
---@field nodiscardReason? string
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

--- 去掉签名类型节点外层的括号。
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

--- 提取类型名模板中的泛型名和固定前后缀。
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

--- 识别构造函数使用的类型名形参。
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

--- 判断签名节点是否可按固定类型求值。
---@async
---@param ast LuaParser.Ast
---@param nodeId? integer
---@return boolean
local function isFixedSignatureType(ast, nodeId)
    nodeId = unwrapSignatureType(ast, nodeId)
    local kind = ast.kind[nodeId]
    return kind == 'cat-name'
        or kind == 'cat-integer' or kind == 'cat-float'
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

--- 检查类型表达式是否引用给定的泛型。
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

--- 解析形参类型中引用的类型名模板。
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

--- 判断类型节点是否直接引用泛型名。
---@param ast LuaParser.Ast
---@param typeNode? integer
---@param generics table<string, true|integer>
---@return boolean
local function isGenericTypeNode(ast, typeNode, generics)
    return ast.kind[typeNode] == 'cat-name' and generics[ast.data[typeNode]] ~= nil
end

--- 从交集的任一侧识别独立的表泛型和记录约束。
---@async
---@param ast LuaParser.Ast
---@param node integer
---@param generics table<string, true|integer>
---@return integer? generic
---@return integer? record
local function genericRecord(ast, node, generics)
    if ast.kind[node] ~= 'cat-intersection' then return nil end
    local first = ast.first[node]
    local generic = unwrapSignatureType(ast, first)
    local record = unwrapSignatureType(ast, ast.next[first])
    if not generic or not record then return nil end
    if ast.kind[generic] == 'cat-table' then generic, record = record, generic end
    if ast.kind[record] == 'cat-table' and isGenericTypeNode(ast, generic, generics)
    and not ls.vm.signatureUsesGeneric(ast, record, ast.data[generic]) then
        return generic, record
    end
end

--- 检查类型子树中是否包含泛型节点。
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

---@alias VM.CallbackSlot 'parameters' | 'returns'

--- 为未确定的回调返回值保留指定数量的槽位。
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
        if entry.defaultText then
            typeName = typeName .. ' = ' .. entry.defaultText
        elseif entry.optional then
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

return {
    signatureKind = signatureKind,
    unwrapSignatureType = unwrapSignatureType,
    typeNameGeneric = typeNameGeneric,
    factoryTypeParameter = factoryTypeParameter,
    isFixedSignatureType = isFixedSignatureType,
    usesGeneric = usesGeneric,
    typeNameParameter = typeNameParameter,
    isGenericTypeNode = isGenericTypeNode,
    genericRecord = genericRecord,
    containsGeneric = containsGeneric,
    unknownReturnSlots = unknownReturnSlots,
}
