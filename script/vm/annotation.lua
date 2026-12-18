local guide = require 'parser.guide'
local generic = require 'vm.generic'

--- 当紧凑差集含未定义的操作数时，尝试查找同名的旧式连字符类型。
---@param vm VM
---@param uri Uri
---@param node integer
---@param isGeneric? fun(name: string, node: integer): boolean
---@return string? name
---@return integer[]? parts
---@return string[]? suffixes
function ls.vm.resolveCompactTypeName(vm, uri, node, isGeneric)
    local ast = assert(vm.files[uri])
    if ast.kind[node] ~= 'cat-subtract' then
        return nil
    end
    local left = ast.first[node]
    local right = ast.next[left]
    local suffixes = {}
    while ast.kind[right] == 'cat-array' or ast.kind[right] == 'cat-optional'
    or ast.kind[right] == 'cat-described' do
        suffixes[#suffixes+1] = ast.kind[right]
        right = ast.first[right]
    end
    if not right or ast.kind[right] ~= 'cat-name' then
        return nil
    end
    local parts = { right }
    while ast.kind[left] == 'cat-subtract' do
        local operand = ast.first[left]
        local part = ast.next[operand]
        if not part or ast.kind[part] ~= 'cat-name' then
            return nil
        end
        parts[#parts+1] = part
        left = operand
    end
    if not left or ast.kind[left] ~= 'cat-name' then
        return nil
    end
    parts[#parts+1] = left
    local names = {}
    local previousFinish
    for index = #parts, 1, -1 do
        local part = parts[index]
        local start, finish = guide.getRange(ast, part)
        local name = ast.data[part]
        if finish - start ~= #name or previousFinish and start ~= previousFinish + 1 then
            return nil
        end
        names[#names+1] = name
        previousFinish = finish
    end
    local name = table.concat(names, '-')
    if #vm:getTypeDeclarations(uri, name) == 0 then
        return nil
    end
    local unresolved = false
    for index, part in ipairs(parts) do
        local name = names[#parts - index + 1]
        if isGeneric?(name, part) then
            return nil
        end
        if not ls.vm.isBasicType(name) and #vm:getTypeDeclarations(uri, name) == 0 then
            unresolved = true
        end
    end
    if unresolved then
        return name, parts, suffixes
    end
    return nil
end

local intersectTypes

---@param field VM.RecordField
---@return VM.Value?
local function optionalFieldValue(field)
    if not field.optional then
        return field.value
    end
    local values = ls.vm.createUnion()
    values:add(field.value)
    values:add(nil)
    return values:result()
end

---@param left VM.RecordField[]
---@param right VM.RecordField[]
---@param seen? table<Uri, table<integer, true?>>
---@param active { left: VM.Value?, right: VM.Value? }[]
---@return VM.Type? value
---@return boolean complete
local function intersectRecords(left, right, seen, active)
    local fields = {}
    local indexes = {}
    for _, field in ipairs(left) do
        fields[#fields+1] = field
        indexes[field.name] = #fields
    end
    for _, field in ipairs(right) do
        local index = indexes[field.name]
        if not index then
            fields[#fields+1] = field
        else
            local previous = fields[index]
            local value, complete = intersectTypes(
                optionalFieldValue(previous), optionalFieldValue(field), seen, active
            )
            if not complete then
                return nil, false
            end
            fields[index] = {
                name = field.name,
                value = value,
                optional = previous.optional and field.optional,
                sources = ls.vm.mergeFieldSources(previous.sources, field.sources),
            }
        end
    end
    return ls.vm.createRecord(fields), true
end

---@param left? VM.Value
---@param right? VM.Value
---@param never VM.Type
---@param seen? table<Uri, table<integer, true?>>
---@param active { left: VM.Value?, right: VM.Value? }[]
---@return VM.Value? value
---@return boolean complete
local function intersectTypeMember(left, right, never, seen, active)
    local leftType, rightType = ls.vm.asType(left), ls.vm.asType(right)
    local leftClasses, rightClasses = leftType?.classes, rightType?.classes
    if leftClasses or rightClasses then
        if not leftClasses or not rightClasses then
            local class = leftClasses and leftType or rightType
            local callable = leftClasses and right or left
            if not class or not ls.vm.isFunctionSignature(callable) then
                return nil, false
            end
            ---@cast callable VM.Signature|VM.OverloadSet
            local result = ls.vm.createType(class.type)
            for key, field in pairs(class) do
                result[key] = field
            end
            result.callSignatures = ls.vm.isSignature(callable)
                and ls.vm.createOverloadSet({ callable }) or callable
            return result, true
        end
        local classes = {}
        for _, declaration in ipairs(leftClasses) do
            classes[#classes+1] = declaration
        end
        for _, declaration in ipairs(rightClasses) do
            classes[#classes+1] = declaration
        end
        local left = assert(leftType)
        local right = assert(rightType)
        local leftName = left.type
        local rightName = right.type
        local result = ls.vm.createType(leftName .. ' & ' .. rightName, classes)
        local owner = left.owner
        if owner and owner == right.owner
        and left.generation == right.generation
        and owner.valueGeneration == left.generation then
            result.owner = owner
            result.generation = owner.valueGeneration
        end
        return result, true
    end
    local leftKind, rightKind = ls.vm.valueType(left), ls.vm.valueType(right)
    if leftKind == 'never' or rightKind == 'never' then
        return never, true
    end
    if leftKind == 'any' then
        return right, true
    end
    if ls.vm.sameTypeMember(left, right) then
        return ls.vm.mergeEqualFieldSources(right, left), true
    end
    if rightKind == 'any' then
        return left, true
    end
    local leftFields, rightFields = leftType?.fields, rightType?.fields
    local leftTuple, rightTuple = leftType?.tuple, rightType?.tuple
    local leftIndex = leftType?.indexer or leftType?.indexers
    local rightIndex = rightType?.indexer or rightType?.indexers
    if  (leftFields and rightIndex or rightFields and leftIndex)
    and not (leftIndex and rightIndex)
    and not (leftTuple or rightTuple)
    then
        local result, complete
        if leftFields and rightFields then
            result, complete = intersectRecords(leftFields, rightFields, seen, active)
        else
            result, complete = ls.vm.createRecord(assert(leftFields or rightFields)), true
        end
        if not complete or not result then
            return nil, false
        end
        result.indexer = leftType?.indexer or rightType?.indexer
        result.indexerSources = leftType?.indexerSources or rightType?.indexerSources
        result.indexers = leftType?.indexers or rightType?.indexers
        return result, true
    end
    if leftFields and rightFields or leftFields and rightTuple or rightFields and leftTuple then
        if leftTuple and rightTuple
        and not ls.vm.sameTypeMember(ls.vm.createTuple(leftTuple), ls.vm.createTuple(rightTuple)) then
            return nil, false
        end
        local result, complete
        if leftFields and rightFields then
            result, complete = intersectRecords(leftFields, rightFields, seen, active)
        else
            result, complete = ls.vm.createRecord(assert(leftFields or rightFields)), true
        end
        if not complete or not result then
            return nil, false
        end
        result.tuple = leftTuple or rightTuple
        return result, true
    end
    if leftKind == 'unknown' or rightKind == 'unknown' then
        if leftKind == 'nil' or rightKind == 'nil' then
            return never, true
        end
        if leftKind == 'unknown' then
            return right, true
        end
        return left, true
    end
    local forward = ls.vm.isSubtype(left, right)
    local backward = ls.vm.isSubtype(right, left)
    if forward then
        return left, true
    end
    if backward then
        return right, true
    end
    if forward == nil or backward == nil then
        return nil, false
    end
    return never, true
end

---@param left? VM.Value
---@param right? VM.Value
---@param seen? table<Uri, table<integer, true?>>
---@param active { left: VM.Value?, right: VM.Value? }[]
---@return VM.Value? value
---@return boolean complete
local function intersectTypeValues(left, right, seen, active)
    local leftComplete, rightComplete
    left, leftComplete = ls.vm.expandAliases(left, seen)
    right, rightComplete = ls.vm.expandAliases(right, seen)
    if not leftComplete or not rightComplete then
        return nil, false
    end
    local leftMembers = ls.vm.asUnion(left) or { left, n = 1 }
    local rightMembers = ls.vm.asUnion(right) or { right, n = 1 }
    local never = ls.vm.createType('never')
    local members = ls.vm.createUnion()
    for i = 1, leftMembers.n do
        for j = 1, rightMembers.n do
            local member, complete = intersectTypeMember(leftMembers[i], rightMembers[j], never, seen, active)
            if not complete then
                return nil, false
            end
            if member ~= never then
                members:add(member)
            end
        end
    end
    if members.n == 0 then
        return never, true
    end
    return members:result(), true
end

---@param left? VM.Value
---@param right? VM.Value
---@param seen? table<Uri, table<integer, true?>>
---@param active { left: VM.Value?, right: VM.Value? }[]
---@return VM.Value? value
---@return boolean complete
intersectTypes = function (left, right, seen, active)
    for _, pair in ipairs(active) do
        if ls.vm.sameTypeMember(left, pair.left) and ls.vm.sameTypeMember(right, pair.right) then
            return nil, false
        end
    end
    active[#active+1] = { left = left, right = right }
    local value, complete = intersectTypeValues(left, right, seen, active)
    active[#active] = nil
    return value, complete
end

--- 求两个注解类型的交集；无法判定时保持未完成。
---@param left? VM.Value
---@param right? VM.Value
---@param seen? table<Uri, table<integer, true?>>
---@return VM.Value? value
---@return boolean complete
function ls.vm.intersectTypes(left, right, seen)
    return intersectTypes(left, right, seen, {})
end

--- 求两个注解类型的差集，保留无法确认应移除的成员。
---@param left VM.Value?
---@param right VM.Value?
---@return VM.Value?
function ls.vm.subtractTypes(left, right)
    local leftType = ls.vm.asType(left)
    local rightType = ls.vm.asType(right)
    if leftType?.type == 'never' then
        return left
    end
    if ls.vm.sameTypeMember(left, right) then
        return ls.vm.createType('never')
    end
    if rightType?.type == 'never' or rightType?.type == 'any' then
        return left
    end
    local sourceMembers = ls.vm.asUnion(left) or { left, n = 1 }
    local remaining = ls.vm.createUnion()
    for index = 1, sourceMembers.n do
        local member = sourceMembers[index]
        local memberType = ls.vm.asType(member)
        if memberType?.type == 'any' or memberType?.type == 'unknown'
        or ls.vm.isSubtype(member, right) ~= true then
            remaining:add(member)
        end
    end
    if remaining.n == 0 then
        return ls.vm.createType('never')
    end
    return remaining:result()
end

---@alias VM.RecordFieldNode { name: string, nameNode: integer, type: integer, optional?: true }
---@alias VM.IndexFieldNode { key: integer, value: integer, optional?: boolean }

--- 取得仅包含索引声明的表注解节点。
---@param ast LuaParser.Ast
---@param nodeId? integer
---@return VM.IndexFieldNode[]?
function ls.vm.indexTableFieldNodes(ast, nodeId)
    if ast.kind[nodeId] ~= 'cat-table' then
        return
    end
    local fields = {}
    local field = ast.first[nodeId]
    while field do
        if ast.data[field] == 'index' or ast.data[field] == 'index-optional' then
            local key = ast.first[field]
            local value = key and ast.next[key]
            if not key or not value then
                return
            end
            fields[#fields+1] = { key = key, value = value, optional = ast.data[field] == 'index-optional' }
        end
        field = ast.next[field]
    end
    if #fields > 0 then
        return fields
    end
end

--- 取得单索引表的键和值节点。
---@param ast LuaParser.Ast
---@param nodeId? integer
---@return integer? key
---@return integer? value
function ls.vm.indexTableNodes(ast, nodeId)
    if ast.kind[nodeId] == 'cat-generic' then
        local name = ast.first[nodeId]
        if ast.kind[name] == 'cat-name' and ast.data[name] == 'table' then
            local key = ast.next[name]
            local value = ast.next[key]
            if key and value and not ast.next[value] then
                return key, value
            end
        end
        return
    end
    if ast.kind[nodeId] ~= 'cat-table' then
        return
    end
    local field = ast.first[nodeId]
    if (ast.data[field] == 'index' or ast.data[field] == 'index-optional') and not ast.next[field] then
        local key = ast.first[field]
        local value = ast.next[key]
        if value then
            return key, value
        end
    end
end

--- 取得具名记录注解中的字段节点。
---@param ast LuaParser.Ast
---@param nodeId? integer
---@return VM.RecordFieldNode[]?
function ls.vm.recordFieldNodes(ast, nodeId)
    if ast.kind[nodeId] ~= 'cat-table' then
        return
    end
    local fields = {}
    local field = ast.first[nodeId]
    while field do
        if ast.kind[field] == 'cat-table-field'
        and ast.data[field] ~= 'index' and ast.data[field] ~= 'index-optional' then
            local name = ast.first[field]
            local typeNode = name and ast.next[name]
            if ast.kind[name] ~= 'cat-entry-name' or not typeNode then
                return
            end
            fields[#fields+1] = {
                name = ast.data[name],
                nameNode = name,
                type = typeNode,
                optional = ast.data[field] == 'optional' or nil,
            }
        end
        field = ast.next[field]
    end
    if #fields > 0 or not ast.first[nodeId] then
        return fields
    end
end

---@param value? VM.Value
---@param seen? table<table, VM.Type>
---@return VM.Value? value
---@return boolean complete
local function abstractTypeValue(value, seen)
    local union = ls.vm.asUnion(value)
    if union then
        local members = ls.vm.createUnion()
        for _, member in union:each() do
            local abstract, complete = abstractTypeValue(member, seen)
            if not complete then
                return nil, false
            end
            members:add(abstract)
        end
        return members:result(), true
    end
    if type(value) ~= 'table' or getmetatable(value) ~= nil
    or ls.vm.asType(value) or ls.vm.isFunctionSignature(value) then
        return value, true
    end
    seen = seen or {}
    if seen[value] then
        return seen[value], true
    end
    local abstract = ls.vm.createType('table')
    seen[value] = abstract
    local fields = {}
    local numericKeys = {}
    for key in pairs(value) do
        if type(key) == 'string' then
            fields[#fields+1] = { name = key }
        elseif type(key) == 'number' and key >= 1 and math.tointeger(key) then
            numericKeys[#numericKeys+1] = key
        else
            return nil, false
        end
    end
    table.sort(fields, function (left, right)
        return left.name < right.name
    end)
    table.sort(numericKeys)
    if numericKeys[#numericKeys] and numericKeys[#numericKeys] > #numericKeys then
        return nil, false
    end
    for index, field in ipairs(fields) do
        local member, complete = abstractTypeValue(rawget(value, field.name), seen)
        if not complete then
            return nil, false
        end
        fields[index] = { name = field.name, value = member }
    end
    if #numericKeys > 0 then
        local tuple = { n = #numericKeys }
        for index = 1, tuple.n do
            local member, complete = abstractTypeValue(rawget(value, index), seen)
            if not complete then
                return nil, false
            end
            tuple[index] = member
        end
        abstract.tuple = tuple
    end
    abstract.fields = fields
    return abstract, true
end

---@param vm VM
---@param ast LuaParser.Ast
---@param uri Uri
---@param nodeId integer
---@param arguments VM.ValuePack
---@param seen? table<Uri, table<integer, true?>>
---@param callUri? Uri
---@return VM.Value? value
---@return boolean complete
local function evaluateFunctionTypeCall(vm, ast, uri, nodeId, arguments, seen, callUri)
    local generics = {}
    local defaults
    local params
    local returns
    local child = ast.first[nodeId]
    while child do
        local kind = ast.kind[child]
        if kind == 'cat-generics' then
            local parameter = ast.first[child]
            while parameter do
                local nameNode = ast.first[parameter]
                local nameKind = ast.kind[nameNode]
                if nameKind == 'cat-name' or nameKind == 'cat-entry-name' then
                    local name, _, default = ls.vm.genericParameter(ast, parameter)
                    generics[name] = true
                    if default then
                        defaults = defaults or {}
                        defaults[name] = default
                    end
                end
                parameter = ast.next[parameter]
            end
        elseif kind == 'cat-params' then
            params = child
        elseif kind == 'cat-returns' then
            returns = child
        end
        child = ast.next[child]
    end
    if not params or not returns then
        return nil, false
    end
    local callBindings = {}
    local parameter = ast.first[params]
    local index = 1
    while parameter and index <= arguments.n do
        if ast.kind[parameter] == 'cat-param' then
            local nameNode = ast.first[parameter]
            local typeNode = nameNode and ast.next[nameNode]
            if typeNode and ast.kind[typeNode] == 'cat-name' then
                local name = ast.data[typeNode]
                if generics[name] then
                    callBindings[name] = { arguments[index], n = 1 }
                end
            end
            index = index + 1
        end
        parameter = ast.next[parameter]
    end
    if defaults and not generic.applyFunctionDefaults(vm, uri, defaults, callBindings, nil, seen, callUri) then
        return nil, false
    end
    local firstReturn = ast.first[returns]
    local returnType = firstReturn and ast.first[firstReturn]
    if not returnType then
        return nil, false
    end
    return ls.vm.evaluateType(vm, uri, returnType, seen, callBindings, callUri)
end

---@param uri Uri
---@param field VM.RecordFieldNode
---@param value? VM.Value
---@return VM.RecordField
local function recordEntry(uri, field, value)
    local optional = field.optional or value == nil or nil
    local union = ls.vm.asUnion(value)
    if union then
        for index = 1, union.n do
            if union[index] == nil then
                optional = true
                if union.n == 2 then
                    value = union[3 - index]
                else
                    local members = ls.vm.createUnion()
                    table.move(union, 1, index - 1, 1, members)
                    table.move(union, index + 1, union.n, index, members)
                    members.n = union.n - 1
                    value = members:result()
                end
                break
            end
        end
    end
    return {
        name = field.name,
        value = value,
        optional = optional,
        sources = { [uri] = { field.nameNode } },
    }
end

---@param key? VM.Value
---@return VM.Union?
local function optionalIndexKeys(key)
    local keys = ls.vm.asUnion(key)
    if not keys then return nil end
    for i = 1, keys.n do
        if keys[i] == nil then return keys end
    end
    return nil
end

---@param vm VM
---@param uri Uri
---@param base? VM.Value
---@param key? VM.Value
---@return VM.Value?
---@return boolean
local function annotationIndex(vm, uri, base, key)
    local keys = optionalIndexKeys(key)
    if keys then
        local values = ls.vm.createUnion()
        for _, member in keys:each() do
            local value, complete = annotationIndex(vm, uri, base, member)
            if not complete then return nil, false end
            values:add(value)
        end
        return values:result(), true
    end
    if key == nil then
        local expanded, known = ls.vm.expandAliases(base)
        local map = known and ls.vm.asType(expanded)
        if map and (map.indexer or map.indexers) then
            local value, complete, _, exact = ls.vm.findIndexField(map, nil)
            if exact then return value, complete end
        end
    end
    local value, complete = ls.vm.evaluateTypeField(vm, base, key, uri)
    return value, complete
end

--- 在声明文件中解析注解类型，按需代入泛型绑定。
---@param vm VM
---@param uri Uri
---@param nodeId integer|false|nil
---@param seen? table<Uri, table<integer, true?>>
---@param bindings? table<string, VM.ValuePack?>
---@param callUri? Uri
---@param generics? table<string, true|integer>
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateType(vm, uri, nodeId, seen, bindings, callUri, generics)
    local ast = assert(vm.files[uri])
    local kind = ast.kind[nodeId]
    if kind == 'cat-integer' or kind == 'cat-string' or kind == 'cat-boolean' then
        local value = ast.data[nodeId]
        return value, value ~= nil
    end
    if kind == 'cat-enum-values' or kind == 'cat-enum-keys' then
        local tableNode = ast.data[nodeId]
        if type(tableNode) == 'number' then
            return vm:withEvaluation(ls.vm.evaluateEnumUnion, uri, tableNode, kind == 'cat-enum-keys')
        end
        return nil, false
    end
    if kind == 'cat-paren' or kind == 'cat-described' then
        return ls.vm.evaluateType(vm, uri, ast.first[nodeId], seen, bindings, callUri, generics)
    end
    if kind == 'cat-reference' then
        local referenceNode = ast.first[nodeId]
        if not referenceNode then
            return nil, false
        end
        local value, complete = vm:evaluate(uri, referenceNode)
        if not complete then
            return nil, false
        end
        return abstractTypeValue(value, nil)
    end
    if nodeId and kind == 'cat-function' then
        return ls.vm.evaluateFunctionType(vm, uri, nodeId, seen, bindings)
    end
    if kind == 'cat-call' then
        local calleeNode = ast.first[nodeId]
        if not calleeNode or ast.kind[calleeNode] ~= 'cat-name' then
            return nil, false
        end
        local arguments = { n = 0 }
        local argument = ast.next[calleeNode]
        while argument do
            local value, complete = ls.vm.evaluateType(vm, uri, argument, seen, bindings, callUri, generics)
            if not complete then
                return nil, false
            end
            arguments.n = arguments.n + 1
            arguments[arguments.n] = value
            argument = ast.next[argument]
        end
        local declarations = vm:getTypeDeclarations(uri, ast.data[calleeNode])
        for _, declaration in ipairs(declarations) do
            local targetAst = assert(vm.files[declaration.uri])
            local _, body = generic.genericAliasBody(targetAst, declaration.node)
            if body and targetAst.kind[body] == 'cat-function' then
                seen = seen or {}
                local visited = seen[declaration.uri] or {}
                if visited[body] then
                    return nil, false
                end
                seen[declaration.uri] = visited
                visited[body] = true
                local result, complete = evaluateFunctionTypeCall(
                    vm, targetAst, declaration.uri, body, arguments, seen, callUri
                )
                visited[body] = nil
                if complete then
                    return result, true
                end
            end
        end
        return nil, false
    end
    if nodeId and kind == 'cat-generic' then
        local nameNode = ast.first[nodeId]
        if ast.kind[nameNode] ~= 'cat-name' then
            return nil, false
        end
        local name = ast.data[nameNode]
        if name == 'table' then
            local keyNode, valueNode = ls.vm.indexTableNodes(ast, nodeId)
            if not keyNode or not valueNode then
                return nil, false
            end
            local key, keyComplete = ls.vm.evaluateType(vm, uri, keyNode, seen, bindings, callUri, generics)
            if not keyComplete then
                return nil, false
            end
            local value, valueComplete = ls.vm.evaluateType(vm, uri, valueNode, seen, bindings, callUri, generics)
            if not valueComplete then
                return nil, false
            end
            local result = ls.vm.createIndexTable(key, value)
            result.declaredContainer = true
            return result, true
        end
        local declarations, isClass, pending = vm:getTypeDeclarations(uri, name)
        if pending then return nil, false end
        if isClass then
            local arguments = { n = 0 }
            local argument = ast.next[nameNode]
            while argument do
                local value, complete = ls.vm.evaluateType(vm, uri, argument, seen, bindings, callUri, generics)
                if not complete then
                    return nil, false
                end
                arguments.n = arguments.n + 1
                arguments[arguments.n] = value
                argument = ast.next[argument]
            end
            return generic.instantiateClass(vm, name, declarations, arguments, seen, callUri)
        end

        local argumentNodes = {}
        local argument = ast.next[nameNode]
        while argument do
            argumentNodes[#argumentNodes+1] = argument
            argument = ast.next[argument]
        end
        local aliasDeclarations = generic.genericAliasDeclarations(vm, uri, name, #argumentNodes, declarations)
        if not aliasDeclarations then
            return nil, false
        end
        local arguments = { n = #argumentNodes }
        for index, argumentNode in ipairs(argumentNodes) do
            local value, complete = ls.vm.evaluateType(vm, uri, argumentNode, seen, bindings, callUri, generics)
            if not complete then
                return nil, false
            end
            arguments[index] = value
        end
        local declarations = {}
        for index, alias in ipairs(aliasDeclarations) do
            declarations[index] = alias.declaration
        end
        local result = ls.vm.createType(name)
        result.aliases = declarations
        result.arguments = arguments
        result.owner = vm
        result.generation = vm.valueGeneration
        result.callUri = callUri
        return result, true
    end

    if kind == 'cat-index' then
        local baseNode = ast.first[nodeId]
        local keyNode = ast.next[baseNode]
        if not keyNode then
            return nil, false
        end
        local base, baseComplete = ls.vm.evaluateType(vm, uri, baseNode, seen, bindings, callUri, generics)
        if not baseComplete then
            return nil, false
        end
        local key, keyComplete = ls.vm.evaluateType(vm, uri, keyNode, seen, bindings, callUri, generics)
        if not keyComplete then
            return nil, false
        end
        return annotationIndex(vm, uri, base, key)
    end

    local indexFields = ls.vm.indexTableFieldNodes(ast, nodeId or nil)
    if indexFields then
        local fields = {}
        for index, field in ipairs(indexFields) do
            local key, keyComplete = ls.vm.evaluateType(vm, uri, field.key, seen, bindings, callUri, generics)
            if not keyComplete then
                return nil, false
            end
            local value, complete = ls.vm.evaluateType(vm, uri, field.value, seen, bindings, callUri, generics)
            if not complete then
                return nil, false
            end
            if field.optional then
                local values = ls.vm.createUnion()
                values:add(value)
                values:add(nil)
                value = values:result()
            end
            fields[index] = { key = key, value = value, sources = { [uri] = { field.key } } }
        end
        local result
        if #fields == 1 then
            result = ls.vm.createIndexTable(fields[1].key, fields[1].value, fields[1].sources)
        else
            result = ls.vm.createMultiIndexTable(fields)
        end
        local recordFields = ls.vm.recordFieldNodes(ast, nodeId or nil)
        if recordFields then
            local entries = {}
            for index, field in ipairs(recordFields) do
                local value, complete = ls.vm.evaluateType(vm, uri, field.type, seen, bindings, callUri, generics)
                if not complete then
                    return nil, false
                end
                entries[index] = recordEntry(uri, field, value)
            end
            result.fields = entries
        end
        if kind == 'cat-table' and nodeId then
            result.typeSources = { [uri] = { nodeId } }
        end
        return result, true
    end
    local recordFieldNodes = ls.vm.recordFieldNodes(ast, nodeId or nil)
    if recordFieldNodes then
        local fields = {}
        for index, field in ipairs(recordFieldNodes) do
            local value, complete = ls.vm.evaluateType(vm, uri, field.type, seen, bindings, callUri, generics)
            if not complete then
                return nil, false
            end
            fields[index] = recordEntry(uri, field, value)
        end
        local result = ls.vm.createRecord(fields)
        if nodeId then
            result.typeSources = { [uri] = { nodeId } }
        end
        return result, true
    end
    if kind == 'cat-array' then
        local element, complete = ls.vm.evaluateType(vm, uri, ast.first[nodeId], seen, bindings, callUri, generics)
        if not complete then
            return nil, false
        end
        local result = ls.vm.createArray(element)
        result.declaredContainer = true
        return result, true
    end
    if kind == 'cat-tuple' then
        local slots = { n = 0 }
        local child = ast.first[nodeId]
        while child do
            local value, complete = ls.vm.evaluateType(vm, uri, child, seen, bindings, callUri, generics)
            if not complete then
                return nil, false
            end
            slots.n = slots.n + 1
            slots[slots.n] = value
            child = ast.next[child]
        end
        return ls.vm.createTuple(slots), true
    end
    if kind == 'cat-union' or kind == 'cat-optional'
    or kind == 'cat-intersection' or kind == 'cat-subtract' then
        if kind == 'cat-subtract' and nodeId then
            local name, _, suffixes = ls.vm.resolveCompactTypeName(vm, uri, nodeId, function (name)
                return bindings?[name] ~= nil or generics?[name] ~= nil
            end)
            if name and suffixes then
                local value, complete = ls.vm.evaluateNamedType(vm, uri, name, callUri, seen)
                if not complete then
                    return nil, false
                end
                for index = #suffixes, 1, -1 do
                    local suffix = suffixes[index]
                    if suffix == 'cat-array' then
                        value = ls.vm.createArray(value)
                    elseif suffix == 'cat-optional' then
                        local members = ls.vm.createUnion()
                        members:add(value)
                        members:add(nil)
                        value = members:result()
                    end
                end
                return value, true
            end
        end
        local child = ast.first[nodeId]
        local left, leftComplete = ls.vm.evaluateType(vm, uri, child, seen, bindings, callUri, generics)
        if not leftComplete then
            return nil, false
        end
        local right
        if kind ~= 'cat-optional' then
            local rightComplete
            right, rightComplete = ls.vm.evaluateType(vm, uri, ast.next[child], seen, bindings, callUri, generics)
            if not rightComplete then
                return nil, false
            end
        end
        if kind == 'cat-subtract' then
            return ls.vm.subtractTypes(left, right), true
        end
        if kind == 'cat-intersection' and nodeId then
            local value, complete = ls.vm.intersectTypes(left, right, seen)
            if not complete then
                return nil, false
            end
            local members = ls.vm.asUnion(value) or { value, n = 1 }
            local result = ls.vm.createUnion()
            for index = 1, members.n do
                local member = members[index]
                local abstract = ls.vm.asType(member)
                if abstract and (abstract.fields or abstract.indexer or abstract.indexers) then
                    local copy = ls.vm.createType(abstract.type)
                    for key, field in pairs(abstract) do
                        copy[key] = field
                    end
                    copy.typeSources = { [uri] = { nodeId } }
                    member = copy
                end
                result:add(member)
            end
            return result:result(), true
        end
        local members = ls.vm.createUnion()
        members:add(left)
        members:add(right)
        return members:result(), true
    end
    if kind ~= 'cat-name' and kind ~= 'class' then
        return nil, false
    end
    local name = ast.data[nodeId]
    local binding = bindings?[name]
    if binding then
        return abstractTypeValue(binding[1])
    end
    local code = type(name) == 'string' and name:match('^`([^`]+)`$')
    if code then
        if generics?[code] or bindings?[code] then
            return ls.vm.typeValue('string'), true
        end
        local value = ls.vm.createType(name)
        value.completionCode = code
        return value, true
    end
    return ls.vm.evaluateNamedType(vm, uri, name, callUri, seen)
end

--- 按文件可见性解析非参数化的注解类型名。
---@param vm VM
---@param uri Uri
---@param name string
---@param callUri? Uri
---@param seen? table<Uri, table<integer, true?>>
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateNamedType(vm, uri, name, callUri, seen)
    if ls.vm.isBasicType(name) then
        return ls.vm.typeValue(name), true
    end
    local declarations, isClass, pending = vm:getTypeDeclarations(uri, name)
    if pending then return nil, false end
    if #declarations == 0 then
        return ls.vm.createType(name), true
    end
    if isClass then
        for _, declaration in ipairs(declarations) do
            local targetAst = assert(vm.files[declaration.uri])
            if targetAst.kind[generic.declarationBody(targetAst, declaration.node)] == 'cat-generics' then
                return generic.instantiateClass(vm, name, declarations, { n = 0 }, seen, callUri)
            end
        end
        local result = ls.vm.createType(name, declarations)
        result.owner = vm
        result.generation = vm.valueGeneration
        return result, true
    end
    local selected = generic.genericAliasDeclarations(vm, uri, name, 0, declarations)
    if not selected then
        return nil, false
    end
    local aliases = {}
    for index, candidate in ipairs(selected) do
        aliases[index] = candidate.declaration
    end
    local alias = ls.vm.createType(name)
    alias.aliases = aliases
    alias.owner = vm
    alias.generation = vm.valueGeneration
    alias.callUri = callUri
    return alias, true
end

---@param literal string|number|boolean|nil
---@return Custom.Node
local function customLiteral(literal)
    local kind = type(literal)
    assert(kind == 'string' or kind == 'number' or kind == 'boolean' or kind == 'nil')
    return ls.vm.wrapCustomNode(literal)
end

---为每个 Custom 代码块创建独立的全局环境。
---@return { path: LuaLS.Path }
function ls.vm.createCustomEnvironment()
    ---@type LuaLS.Path
    local path = ls.util.deepCopy(ls.path)
    return { path = path }
end

---@param vm VM
---@param declarationUri Uri
---@param callUri? Uri
---@param body string
---@param arguments? VM.ValuePack
---@param parameters? string[]
---@param seen table<Uri, table<integer, true?>>
---@return VM.Value? value
---@return boolean complete
---@param target integer
local function evaluateCustomAlias(vm, declarationUri, callUri, body, arguments, parameters, seen, target)
    local args = {}
    local function wrap(value)
        return ls.vm.wrapCustomNode(value, seen, vm)
    end
    for index, name in ipairs(parameters or {}) do
        local node = wrap(arguments?[index])
        args[index] = node
        args[name] = node
    end
    local function resolve(node)
        if not ls.vm.isCustomNode(node) then
            return nil, false
        end
        local value, complete = ls.vm.unwrapCustomNode(node)
        if not complete then
            return nil, false
        end
        return ls.vm.expandAliases(value, seen)
    end
    local moduleReturn
    local resolveModule = vm.resolveModule
    if callUri and resolveModule then
        moduleReturn = function (name)
            if ls.vm.isCustomNode(name) then
                name = ls.vm.unwrapCustomNode(name)
            end
            if type(name) ~= 'string' then
                return nil
            end
            local uri = resolveModule(name, callUri)
            if not uri then
                return nil
            end
            local value, complete = vm:getModuleReturn(uri)
            return complete and wrap(value) or nil
        end
    end
    ---@type table<table, VM.RecordField>
    local handles = {}
    local function copyField(handle, attribute, enabled)
        local field = handles[handle] or ls.vm.customFieldValue(handle)
        if not field then return nil end
        local result, copy = {}, ls.util.tableMerge({}, field)
        copy[attribute] = enabled
        handles[result] = copy
        return result
    end
    local incompleteFields = false
    local ok, result = require 'metaprogram.runtime'.alias(vm, declarationUri, target, 'value', body, callUri or declarationUri, {
        args = args,
        value = customLiteral,
        literal = function (node)
            local value, complete = resolve(node)
            if complete and (type(value) == 'number' or type(value) == 'string' or type(value) == 'boolean') then
                return value
            end
            return nil
        end,
        moduleReturn = moduleReturn,
        fileReturn = function (path)
            if ls.vm.isCustomNode(path) then
                path = ls.vm.unwrapCustomNode(path)
            end
            if not callUri or type(path) ~= 'string' then return nil end
            local target = vm.metaScope?:findFilesByPath(path, true)?[1]
            if not target then return nil end
            vm:observeFile(callUri, target.uri)
            local value, complete = vm:getModuleReturn(target.uri)
            return complete and wrap(value) or nil
        end,
        type = function (name)
            if ls.vm.isCustomNode(name) then
                local complete
                name, complete = ls.vm.unwrapCustomNode(name)
                if not complete then
                    return nil
                end
            end
            if type(name) ~= 'string' then
                return nil
            end
            if not ls.vm.isBasicType(name) and #vm:getTypeDeclarations(declarationUri, name) == 0 then
                return nil
            end
            local value, complete = ls.vm.evaluateNamedType(vm, declarationUri, name, callUri)
            return complete and wrap(value) or nil
        end,
        member = function (node, key)
            local base, complete = resolve(node)
            if ls.vm.isCustomNode(key) then
                key = resolve(key)
            end
            if not complete or type(key) ~= 'string' then
                return nil
            end
            local value, ready, status = ls.vm.evaluateTypeField(vm, base, key, declarationUri)
            if status == 'missing' then
                local abstract = ls.vm.asType(base)
                if abstract and abstract.type == 'table' and not abstract.classes
                and not abstract.fields and not abstract.array and not abstract.tuple
                and not abstract.indexer and not abstract.indexers then
                    return nil, 'unknown'
                end
            end
            if not ready or status ~= 'found' then
                return nil, status
            end
            return wrap(value)
        end,
        signature = function (node, options)
            local source, complete = resolve(node)
            if not complete or not ls.vm.isFunctionSignature(source) then
                return nil
            end
            if not options then
                return wrap(source)
            end
            local returns = {}
            for index, slot in ipairs(options.returns) do
                local value, ready = ls.vm.unwrapCustomNode(slot)
                if not ready then
                    return nil
                end
                returns[index] = { type = ls.vm.valueType(value), value = value }
            end
            if ls.vm.isSignature(source) then
                return wrap(ls.vm.forwardSignature(vm, source, returns, options.omitReceiver))
            end
            local signatures = {}
            for index, signature in ipairs(source.signatures) do
                signatures[index] = ls.vm.forwardSignature(vm, signature, returns, options.omitReceiver)
            end
            return wrap(ls.vm.createOverloadSet(signatures))
        end,
        array = ls.vm.customArray,
        tuple = function (nodes)
            if type(nodes) ~= 'table' then return nil end
            local values = { n = #nodes }
            for index, node in ipairs(nodes) do
                local value, complete = ls.vm.unwrapCustomNode(node)
                if not complete then return nil end
                values[index] = value
            end
            return wrap(ls.vm.createTuple(values))
        end,
        fallback = function (raw, base)
            local value, complete = resolve(raw)
            if not complete then return nil end
            if base == nil or type(value) ~= 'table' then return raw end
            local original = ls.vm.asType(value)
            if original and not original.classes and original.type ~= 'table' then return raw end
            local parent, resolved = resolve(base)
            if not resolved then return nil end
            local result = ls.vm.createFallback(vm, callUri or declarationUri, value, parent)
            return result and wrap(result)
        end,
        raw = function (node)
            local value, complete = resolve(node)
            if not complete then return nil end
            return wrap(ls.vm.asType(value)?.original or value)
        end,
        field = ls.vm.customField,
        table = function (entries)
            return ls.vm.customTable(entries, seen, vm)
        end,
        fields = function (node)
            local value, complete = ls.vm.unwrapCustomNode(node)
            local fields = complete and ls.vm.getNamedRecordFields(vm, value, seen)
            if not fields then
                incompleteFields = true
                return function () end
            end
            local index = 0
            ---@return table?
            local function nextField()
                index = index + 1
                local field = fields[index]
                if field then
                    local handle = {}
                    handles[handle] = field
                    return handle
                end
            end
            return nextField
        end,
        optional = function (handle)
            return copyField(handle, 'optional', true)
        end,
        required = function (handle)
            return copyField(handle, 'optional', nil)
        end,
        readonly = function (handle)
            return copyField(handle, 'readonly', true)
        end,
        matchesKey = function (handle, key)
            local field = handles[handle] or ls.vm.customFieldValue(handle)
            local expected, complete = resolve(key)
            if not field or not complete then return false end
            return ls.vm.isSubtype(field.name, expected)
        end,
        record = function (entries)
            local fields, names = {}, {}
            for _, handle in ipairs(entries) do
                local field = handles[handle] or ls.vm.customFieldValue(handle)
                if not field or names[field.name] then return nil end
                names[field.name] = true
                fields[#fields+1] = field
            end
            return ls.vm.wrapCustomNode(ls.vm.createRecord(fields), seen)
        end,
    })
    if not ok or incompleteFields or not ls.vm.isCustomNode(result) then
        return nil, false
    end
    return ls.vm.commitCustomNode(result)
end

--- 合并同名别名时，只采用所有声明共有的属性。
---@param vm VM
---@param declarations VM.TypeDeclaration[]
---@param name string
---@return boolean
local function hasAliasAttribute(vm, declarations, name)
    for _, declaration in ipairs(declarations) do
        local ast = assert(vm.files[declaration.uri])
        local attributes = ast.first[declaration.node]
        local attribute = ast.kind[attributes] == 'cat-attributes' and ast.first[attributes]
        while attribute and ast.data[attribute] ~= name do
            attribute = ast.next[attribute]
        end
        if not attribute then
            return false
        end
    end
    return true
end

---@param value? VM.Value
---@param seen? table<Uri, table<integer, true?>>
---@param displayOnly? boolean
---@return VM.Value? value
---@return boolean complete
local function expandAliases(value, seen, displayOnly)
    local union = ls.vm.asUnion(value)
    if union then
        local result
        for index, member in union:each() do
            local expanded, complete = expandAliases(member, seen, displayOnly)
            if not complete then
                return nil, false
            end
            if not result and not rawequal(expanded, member) then
                result = ls.vm.createUnion()
                for previous = 1, index - 1 do
                    result:add(union[previous])
                end
            end
            if result then
                result:add(expanded)
            end
        end
        if result then
            return result:result(), true
        end
        return value, true
    end
    local alias = ls.vm.asType(value)
    if not alias or not alias.aliases then
        return value, true
    end
    local declarations = assert(alias.aliases)
    local vm = assert(alias.owner)
    if alias.generation ~= vm.valueGeneration then
        return nil, false
    end
    if displayOnly and not hasAliasAttribute(vm, declarations, 'transparent') then
        return value, true
    end
    seen = seen or {}
    local members = ls.vm.createUnion()
    for _, declaration in ipairs(declarations) do
        local targetUri, target = declaration.uri, declaration.node
        local targetAst = assert(vm.files[targetUri])
        local generics, aliasedType = generic.genericAliasBody(targetAst, target)
        local body = targetAst.data[target]
        if  type(body) == 'string'
        and not vm.enableCustomAliases
        and not vm.trustedCustomSnapshots[targetAst] then
            return nil, false
        end
        if type(body) ~= 'string' then
            if not aliasedType then
                return nil, false
            end
            local following = targetAst.next[aliasedType]
            if following and targetAst.kind[following] ~= 'cat-tail' then
                return nil, false
            end
        end
        local visited = seen[targetUri] or {}
        if visited[target] then
            return nil, false
        end
        seen[targetUri] = visited
        visited[target] = true
        local bindings, parameters, defaults, arguments
        if generics then
            parameters, defaults = generic.genericAliasParameters(vm, declaration)
            if parameters then
                bindings, arguments = generic.bindTypeArguments(vm, targetUri, parameters, defaults,
                    alias.arguments or { n = 0 }, seen, alias.callUri)
            end
            if not bindings then
                visited[target] = nil
                return nil, false
            end
        end
        local value, complete
        if type(body) == 'string' then
            value, complete = evaluateCustomAlias(vm, targetUri, alias.callUri, body, arguments, parameters, seen, target)
        else
            value, complete = ls.vm.evaluateType(vm, targetUri, aliasedType, seen, bindings, alias.callUri)
        end
        if complete then
            value, complete = expandAliases(value, seen, displayOnly)
        end
        visited[target] = nil
        if not complete then
            return nil, false
        end
        local array = ls.vm.asType(value)
        if array?.array and not array.nonEmpty and hasAliasAttribute(vm, declarations, 'nonempty') then
            local refined = ls.vm.createType('table')
            refined.array, refined.nonEmpty = array.array, array
            value = refined
        end
        members:add(value)
    end
    return members:result(), true
end

--- 查找普通别名直接引用的类型，保留下一层的声明身份。
---@param vm VM
---@param declaration VM.TypeDeclaration
---@param alias table
---@return VM.Value?
function ls.vm.aliasBase(vm, declaration, alias)
    local uri, id = declaration.uri, declaration.node
    local ast = vm.files[uri]
    if not ast or type(ast.data[id]) == 'string' then return nil end
    local generics, value = generic.genericAliasBody(ast, id)
    if not value then return nil end
    local bindings
    if generics then
        local parameters, defaults = generic.genericAliasParameters(vm, declaration)
        if not parameters then return nil end
        bindings = generic.bindTypeArguments(vm, uri, parameters, defaults, alias.arguments or { n = 0 }, {}, alias.callUri)
        if not bindings then return nil end
    end
    local base, complete = ls.vm.evaluateType(vm, uri, value, {}, bindings, alias.callUri)
    if complete then return base end
end

--- 展开当前查询需要的别名，保留完整的 nil 或 false。
---@param value? VM.Value
---@param seen? table<Uri, table<integer, true?>>
---@return VM.Value? value
---@return boolean complete
function ls.vm.expandAliases(value, seen)
    return expandAliases(value, seen)
end

--- 只在展示时展开显式透明的别名，失败时保留绑定及其实参。
---@param value? VM.Value
---@return VM.Value?
function ls.vm.displayValue(value)
    if not ls.vm.asType(value)?.aliases and not ls.vm.asUnion(value) then
        return value
    end
    local expanded, complete = expandAliases(value, nil, true)
    if complete then
        return expanded
    end
    return value
end

return generic
