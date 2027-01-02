local guide = require 'parser.guide'
local generic = require 'vm.generic'
local callableClass = require 'vm.callable-class'

--- 当紧凑差集含未定义的操作数时，尝试查找同名的旧式连字符类型。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param isGeneric? async fun(name: string, node: integer): boolean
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
    or ast.kind[right] == 'cat-maybe' or ast.kind[right] == 'cat-described' do
        suffixes[#suffixes+1] = ast.kind[right] == 'cat-optional' and ast.data[right] == '~'
                            and '?~' or ast.kind[right]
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

---@async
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
                ls.vm.recordFieldValue(previous), ls.vm.recordFieldValue(field), seen, active
            )
            if not complete then
                return nil, false
            end
            fields[index] = {
                name = field.name,
                value = value,
                optional = previous.optional and field.optional,
                readonly = previous.readonly or field.readonly,
                accessor = previous.accessor or field.accessor,
                write = previous.write or field.write,
                sources = ls.vm.mergeFieldSources(ls.vm.fieldSources(previous), ls.vm.fieldSources(field)),
            }
        end
    end
    return ls.vm.createRecord(fields), true
end

---@async
---@param class VM.Type
---@param record VM.Type
---@param seen? table<Uri, table<integer, true?>>
---@param active { left: VM.Value?, right: VM.Value? }[]
---@return VM.Type?
---@return boolean complete
local function refineClass(class, record, seen, active)
    if not record.fields or record.tuple or record.indexer or record.indexers then return nil, false end
    local fields = {}
    local known = {}
    for _, field in ipairs(class.refinement?.fields or {}) do
        fields[#fields+1] = field
        known[field.name] = true
    end
    for _, field in ipairs(record.fields) do
        if type(field.name) ~= 'string' then return nil, false end
        if not known[field.name] then
            local member, ready = ls.vm.getPublicRecordField(class, field.name)
            if not ready then return nil, false end
            if member then fields[#fields+1] = member end
        end
    end
    local refined, complete = intersectRecords(fields, record.fields, seen, active)
    if not complete then return nil, false end
    local result = ls.vm.createType(class.type)
    for key, value in pairs(class) do result[key] = value end
    result.refinement = refined
    return result, true
end

---@async
---@param left? VM.Value
---@param right? VM.Value
---@param never VM.Type
---@return VM.Value?
---@return boolean complete
local function intersectBySubtype(left, right, never)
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
---@return VM.Type?
local function transparentSource(value)
    local source = ls.vm.asType(value)
    if source?.aliases and source.owner and hasAliasAttribute(source.owner, source.aliases, 'transparent') then
        return source
    end
    return nil
end

---@async
---@param left? VM.Value
---@param right? VM.Value
---@param never VM.Type
---@param seen? table<Uri, table<integer, true?>>
---@param active { left: VM.Value?, right: VM.Value? }[]
---@param leftSource? VM.Value
---@param rightSource? VM.Value
---@return VM.Value? value
---@return boolean complete
local function intersectTypeMember(left, right, never, seen, active, leftSource, rightSource)
    local leftType, rightType = ls.vm.asType(left), ls.vm.asType(right)
    if leftType?.classOrigin?.classes and ls.vm.isFunctionSignature(right) then
        return callableClass(leftType.classOrigin, right, leftType, transparentSource(leftSource)), true
    end
    if rightType?.classOrigin?.classes and ls.vm.isFunctionSignature(left) then
        return callableClass(rightType.classOrigin, left, rightType, transparentSource(rightSource)), true
    end
    local leftClasses, rightClasses = leftType?.classes, rightType?.classes
    if leftClasses or rightClasses then
        if not leftClasses or not rightClasses then
            local class = assert(leftClasses and leftType or rightType)
            local member = right
            if not leftClasses then member = left end
            local other = ls.vm.asType(member)
            if other?.fields then return refineClass(class, other, seen, active) end
            local kind = ls.vm.valueType(member)
            if kind == 'nil' or kind == 'never' then return never, true end
            if kind == 'any' or kind == 'unknown' then return class, true end
            if not ls.vm.isFunctionSignature(member) then
                if kind == 'table' or kind == 'function' or not ls.vm.isBasicType(kind) then return nil, false end
                return intersectBySubtype(left, right, never)
            end
            return callableClass(class, member), true
        end
        if ls.vm.sameTypeMember(left, right) then return left, true end
        local left, right = assert(leftType), assert(rightType)
        local classes = {}
        local members = {}
        for _, side in ipairs { left, right } do
            if side.classIntersection then
                for _, member in ipairs(side.classIntersection) do
                    members[#members+1] = member
                end
            else
                members[#members+1] = side
            end
            for _, declaration in ipairs(assert(side.classes)) do
                if side.arguments then
                    declaration = ls.util.tableMerge({}, declaration)
                    declaration.instanceArguments = side.arguments
                end
                classes[#classes+1] = declaration
            end
        end
        local result = ls.vm.createType(left.type .. ' & ' .. right.type)
        result.classes = classes
        result.classIntersection = members
        local owner = left.owner
        if owner and owner == right.owner
        and left.generation == right.generation
        and owner.valueGeneration == left.generation then
            result.owner = owner
            result.generation = owner.valueGeneration
        end
        if left.refinement then
            local refined = refineClass(result, left.refinement, seen, active)
            if not refined then return nil, false end
            result = refined
        end
        if right.refinement then return refineClass(result, right.refinement, seen, active) end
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
        result.indexerOptional = leftType?.indexerOptional or rightType?.indexerOptional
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
        result.declaredContainer = leftType?.declaredContainer or rightType?.declaredContainer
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
    return intersectBySubtype(left, right, never)
end

---@async
---@param left? VM.Value
---@param right? VM.Value
---@param seen? table<Uri, table<integer, true?>>
---@param active { left: VM.Value?, right: VM.Value? }[]
---@return VM.Value? value
---@return boolean complete
local function intersectTypeValues(left, right, seen, active)
    local leftSource, rightSource = left, right
    local leftComplete, rightComplete
    left, leftComplete = ls.vm.expandAliases(left, seen)
    right, rightComplete = ls.vm.expandAliases(right, seen)
    if not leftComplete or not rightComplete then
        return nil, false
    end
    local leftMembers = ls.vm.asUnion(left) or { left, n = 1 }
    local rightMembers = ls.vm.asUnion(right) or { right, n = 1 }
    if leftMembers.n ~= 1 then leftSource = nil end
    if rightMembers.n ~= 1 then rightSource = nil end
    local never = ls.vm.createType('never')
    local members = ls.vm.createUnion()
    for i = 1, leftMembers.n do
        for j = 1, rightMembers.n do
            local member, complete = intersectTypeMember(
                leftMembers[i], rightMembers[j], never, seen, active, leftSource, rightSource
            )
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

---@async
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
---@async
---@param left? VM.Value
---@param right? VM.Value
---@param seen? table<Uri, table<integer, true?>>
---@return VM.Value? value
---@return boolean complete
function ls.vm.intersectTypes(left, right, seen)
    return intersectTypes(left, right, seen, {})
end

---@async
local function keepMember(member, excluded)
    local kind = ls.vm.asType(member)?.type
    return kind == 'any' or kind == 'unknown' or ls.vm.isSubtype(member, excluded) ~= true
end

---@async
---@param left VM.Value?
---@param right VM.Value?
---@param seen? table<Uri, table<integer, true?>>
---@return VM.Value?
local function subtractTypes(left, right, seen)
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
    if leftType?.type == 'any' then
        if right == nil then return ls.vm.typeValue('unknown') end
        if rightType?.type == 'truly' then return ls.vm.falsyValue() end
        local union = ls.vm.asUnion(right)
        if union and union.n == 2 and (union[1] == nil and union[2] == false or union[2] == nil and union[1] == false) then
            return ls.vm.typeValue('truly')
        end
        return left
    end
    local sourceMembers = ls.vm.asUnion(left) or { left, n = 1 }
    local remaining = ls.vm.createUnion()
    for index = 1, sourceMembers.n do
        local member = sourceMembers[index]
        if ls.vm.asType(member)?.aliases then
            local expanded, complete = ls.vm.expandAliases(member, seen)
            local parts = complete and ls.vm.asUnion(expanded)
            if parts then
                local filtered = ls.vm.createUnion()
                for _, part in parts:each() do
                    if keepMember(part, right) then filtered:add(part) end
                end
                if filtered.n == parts.n then
                    remaining:add(member)
                elseif filtered.n > 0 then
                    remaining:add(filtered:result())
                end
            elseif not complete or keepMember(expanded, right) then
                remaining:add(member)
            end
        elseif keepMember(member, right) then
            remaining:add(member)
        end
    end
    if remaining.n == 0 then
        return ls.vm.createType('never')
    end
    return remaining:result()
end

--- 求两个注解类型的差集，保留无法确认应移除的成员。
---@async
---@param left VM.Value?
---@param right VM.Value?
---@return VM.Value?
function ls.vm.subtractTypes(left, right)
    return subtractTypes(left, right)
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

---@async
---@param vm VM
---@param uri Uri
---@param name string
---@return boolean
local function isIndexAlias(vm, uri, name)
    local cache = vm.indexAliases?[name]
    if cache and cache[uri] ~= nil then return cache[uri] end
    local declarations, isClass, pending = vm:getTypeDeclarations(uri, name, true)
    if pending then return false end
    local direct = false
    if not isClass and #declarations == 1 then
        local alias = declarations[1]
        local source = assert(vm.files[alias.uri])
        local _, body = generic.genericAliasBody(source, alias.node)
        local key, value = ls.vm.indexTableNodes(source, body)
        if key and value and source.data[source.first[body]] == 'index'
        and source.kind[key] == 'cat-name' and source.kind[value] == 'cat-name' then
            local params = generic.genericAliasDeclarations(vm, uri, name, 2, declarations)?[1]
            if params and not params.constraints and not params.defaults then
                local k, v = params.parameters[1], params.parameters[2]
                direct = k ~= v and source.data[key] == k and source.data[value] == v
            end
        end
    end
    if not cache then
        cache = {}
        vm.indexAliases = vm.indexAliases or {}
        vm.indexAliases[name] = cache
    end
    cache[uri] = direct
    return direct
end

--- 取得单索引表的键和值节点，有声明上下文时也匹配基础类型的索引别名。
---@async
---@param ast LuaParser.Ast
---@param nodeId? integer
---@param vm? VM
---@param uri? Uri
---@return integer? key
---@return integer? value
function ls.vm.indexTableNodes(ast, nodeId, vm, uri)
    if ast.kind[nodeId] == 'cat-generic' then
        local name = ast.first[nodeId]
        local key = ast.next[name]
        local value = ast.next[key]
        if vm and uri and key and value and not ast.next[value] and ast.kind[name] == 'cat-name'
        and ls.vm.isBasicType(ast.data[name]) and isIndexAlias(vm, uri, ast.data[name]) then
            return key, value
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

---@async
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

--- 按类型索引规则查询字段，缺失的键返回空值。
---@async
---@param vm VM
---@param uri Uri
---@param base? VM.Value
---@param key? VM.Value
---@return VM.Value?
---@return boolean
function ls.vm.annotationIndex(vm, uri, base, key)
    local keys = optionalIndexKeys(key)
    if keys then
        local values = ls.vm.createUnion()
        for _, member in keys:each() do
            local value, complete = ls.vm.annotationIndex(vm, uri, base, member)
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
            if map.indexer and optionalIndexKeys(map.indexer[1]) then
                return map.indexer[2], true
            end
            local results
            for _, field in ipairs(map.indexers or {}) do
                if optionalIndexKeys(field.key) then
                    results = results or ls.vm.createUnion()
                    results:add(field.value)
                end
            end
            if results then return results:result(), true end
        end
    end
    local value, complete, status = ls.vm.evaluateTypeField(vm, base, key, uri)
    if status == 'missing' then return nil, true end
    return value, complete
end

---@param vm VM
---@param uri Uri
---@param aliases VM.TypeDeclaration[]
---@param callUri? Uri
---@return Uri?
local function aliasContextUri(vm, uri, aliases, callUri)
    if callUri then return callUri end
    for _, declaration in ipairs(aliases) do
        local ast = assert(vm.files[declaration.uri])
        if type(ast.data[declaration.node]) == 'string' then
            return uri
        end
    end
end

--- 在声明文件中解析注解类型，按需代入泛型绑定。
---@async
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
    if kind == 'environment-type' then
        return ls.vm.evaluateNamedType(vm, uri, ast.data[nodeId])
    end
    if kind == 'cat-implicit-unknown' then
        return ls.vm.typeValue('unknown'), true
    end
    if kind == 'cat-integer' or kind == 'cat-float' or kind == 'cat-string' or kind == 'cat-boolean' then
        local value = ast.data[nodeId]
        return value, value ~= nil
    end
    if kind == 'cat-enum-values' or kind == 'cat-enum-keys' then
        local tableNode = ast.data[nodeId]
        if type(tableNode) == 'number' then
            return vm:withEvaluation(ls.vm.evaluateEnumUnion, uri, tableNode, kind == 'cat-enum-keys', seen)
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
                    ls.vm.markRecursion(vm.evaluations[coroutine.running()])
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
        local keyNode, valueNode = ls.vm.indexTableNodes(ast, nodeId, vm, uri)
        if keyNode and valueNode then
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
        local declarations, isClass, pending = vm:getTypeDeclarations(uri, name, true)
        if pending then return nil, false end
        local missing = #declarations == 0
        if missing and (not ast.next[nameNode] or ls.vm.isBasicType(name) or bindings?[name] or generics?[name]) then
            return nil, false
        end
        if isClass or missing then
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
            if missing then
                local result = ls.vm.createType(name)
                result.arguments = arguments
                return result, true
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
            local input = ls.vm.asType(value)
            local nested = input?.aliases?[1]
            if nested and input?.type == name and type(vm.files[nested.uri]?.data[nested.node]) == 'string' then
                value, complete = ls.vm.expandAliases(input, seen)
                if not complete then return nil, false end
            end
            arguments[index] = value
        end
        local aliases = generic.selectAliases(vm, aliasDeclarations, arguments, seen, callUri)
        if not aliases then return nil, false end
        local result = ls.vm.createType(name)
        result.aliases = aliases
        result.arguments = arguments
        result.owner = vm
        result.generation = vm.valueGeneration
        result.callUri = aliasContextUri(vm, uri, aliases, callUri)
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
        if ls.vm.asType(key)?.aliases or ls.vm.asUnion(key) then
            key, keyComplete = ls.vm.expandAliases(key, seen)
            if not keyComplete then return nil, false end
        end
        return ls.vm.annotationIndex(vm, uri, base, key)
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
            fields[index] = { key = key, value = value, sources = { [uri] = { field.key } }, optional = field.optional or nil }
        end
        local result
        if #fields == 1 then
            result = ls.vm.createIndexTable(fields[1].key, fields[1].value, fields[1].sources)
            result.indexerOptional = fields[1].optional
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
    if kind == 'cat-maybe' then
        local value, complete = ls.vm.evaluateType(vm, uri, ast.first[nodeId], seen, bindings, callUri, generics)
        if not complete then return nil, false end
        return ls.vm.speculate(value), true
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
        if ast.data[nodeId] == 'return-branch' and ls.vm.expandSequence(slots[1], false, seen) then
            return slots[1], true
        end
        local result = ls.vm.createTuple(slots)
        result.declaredContainer = true
        return result, true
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
                    elseif suffix == 'cat-maybe' then
                        value = ls.vm.speculate(value)
                    elseif suffix == 'cat-optional' or suffix == '?~' then
                        local members = ls.vm.createUnion()
                        members:add(value)
                        members:add(suffix == '?~' and ls.vm.speculate(nil) or nil)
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
        elseif ast.data[nodeId] == '~' then
            right = ls.vm.speculate(nil)
        end
        if kind == 'cat-subtract' then
            return subtractTypes(left, right, seen), true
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
---@async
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
    local aliases = generic.selectAliases(vm, selected, { n = 0 }, seen, callUri)
    if not aliases then return nil, false end
    local alias = ls.vm.createType(name)
    alias.aliases = aliases
    alias.owner = vm
    alias.generation = vm.valueGeneration
    alias.callUri = aliasContextUri(vm, uri, aliases, callUri)
    return alias, true
end

---为每个 Custom 代码块创建独立的全局环境。
---@return { path: LuaLS.Path }
function ls.vm.createCustomEnvironment()
    ---@type LuaLS.Path
    local path = ls.util.deepCopy(ls.path)
    return { path = path }
end

---@async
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
    local inputs, wrap, context <close> = ls.vm.customTypeInputs {
        vm = vm, uri = declarationUri, callUri = callUri, seen = seen,
    }
    local args = {}
    for index, name in ipairs(parameters or {}) do
        local node = wrap(arguments?[index])
        args[index] = node
        args[name] = node
    end
    inputs.args = args
    local resolveModule = vm.resolveModule
    if callUri and resolveModule then
        ---@async
        inputs.moduleReturn = function (name)
            if ls.vm.isCustomNode(name) then
                name = ls.vm.unwrapCustomNode(name)
            end
            if type(name) ~= 'string' then return nil end
            local uri = resolveModule(name, callUri)
            if not uri then return nil end
            local value, complete = vm:getModuleReturn(uri, name)
            return complete and wrap(value) or nil
        end
    end
    local function fileTarget(path)
        if ls.vm.isCustomNode(path) then
            path = ls.vm.unwrapCustomNode(path)
        end
        if not callUri or type(path) ~= 'string' then return nil end
        local target = vm.metaScope?:findFilesByPath(path, true)?[1]
        if not target then return nil end
        vm:observeFile(callUri, target.uri)
        return target.uri
    end
    ---@async
    inputs.fileReturn = function (path)
        local uri = fileTarget(path)
        if not uri then return nil end
        local value, complete = vm:getModuleReturn(uri)
        return complete and wrap(value) or nil
    end
    ---@async
    inputs.fileReturns = function (path)
        local uri = fileTarget(path)
        local sequences = uri and vm:getFileReturns(uri)
        return sequences and wrap(sequences) or nil
    end
    ---@async
    inputs.type = function (name)
        if ls.vm.isCustomNode(name) then
            local complete
            name, complete = ls.vm.unwrapCustomNode(name)
            if not complete then return nil end
        end
        if type(name) ~= 'string' then return nil end
        if not ls.vm.isBasicType(name) and #vm:getTypeDeclarations(declarationUri, name) == 0 then
            return nil
        end
        local value, complete = ls.vm.evaluateNamedType(vm, declarationUri, name, callUri)
        return complete and wrap(value) or nil
    end
    local ok, result = require 'metaprogram.runtime'.alias(vm, declarationUri, target, 'value', body, callUri or declarationUri, inputs)
    if not ok or context.incompleteFields or not ls.vm.isCustomNode(result) then
        return nil, false
    end
    return ls.vm.commitCustomNode(result)
end

local blockedBody = {}
local staticKinds = {
    ['cat-table'] = true, ['cat-table-field'] = true, ['cat-entry-name'] = true,
    ['cat-union'] = true, ['cat-array'] = true, ['cat-optional'] = true,
    ['cat-paren'] = true, ['cat-boolean'] = true, ['cat-string'] = true, ['cat-integer'] = true, ['cat-float'] = true,
}

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@return boolean
local function staticBody(vm, uri, ast, node)
    local kind = ast.kind[node]
    if kind == 'cat-name' then
        local name = ast.data[node]
        if type(name) ~= 'string' then return false end
        if ls.vm.isBasicType(name) then return true end
        local declarations, class, pending = vm:getTypeDeclarations(uri, name)
        if pending then return false end
        if vm.declarations['factory-call:' .. name] then
            local visible = vm.visibleClasses?[uri]?[name]
            if not visible or class and declarations ~= visible then return false end
        end
        for _, declaration in ipairs(declarations) do
            local source = assert(vm.files[declaration.uri])
            if class then
                if source.kind[generic.declarationBody(source, declaration.node)] == 'cat-generics' then return false end
            elseif generic.genericAliasBody(source, declaration.node) then
                return false
            end
        end
        return true
    end
    if kind == 'cat-generic' then
        if not ls.vm.indexTableNodes(ast, node, vm, uri) then return false end
    elseif not staticKinds[kind] then
        return false
    end
    local child = ast.first[node]
    while child do
        if not staticBody(vm, uri, ast, child) then return false end
        child = ast.next[child]
    end
    return true
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param seen table<Uri, table<integer, true?>>
---@return VM.Value?
---@return boolean
local function evaluateAliasBody(vm, uri, ast, node, seen)
    local cached = vm.aliasBodies?[uri]?[node]
    if cached then
        if cached == blockedBody then return ls.vm.evaluateType(vm, uri, node, seen) end
        return cached, true
    end
    local generation = vm.generation
    local incomplete = vm.incompleteFactories
    local value, complete = ls.vm.evaluateType(vm, uri, node, seen)
    if not complete or not value or incomplete ~= vm.incompleteFactories then return value, complete end
    local reusable = staticBody(vm, uri, ast, node)
    if vm.generation == generation and incomplete == vm.incompleteFactories then
        vm.aliasBodies = vm.aliasBodies or {}
        local entries = vm.aliasBodies[uri] or {}
        entries[node] = reusable and value or blockedBody
        vm.aliasBodies[uri] = entries
    end
    return value, complete
end

---@param mode? 'display'|'navigation'|'sequence'
---@return VM.Value?
---@return boolean
local function unresolvedAlias(mode)
    if mode == 'display' then
        return ls.vm.typeValue('any'), true
    end
    return nil, false
end

---@async
---@param value? VM.Value
---@param seen? table<Uri, table<integer, true?>>
---@param mode? 'display'|'navigation'|'sequence'
---@param onSource? fun(ast: LuaParser.Ast, node: integer)
---@return VM.Value? value
---@return boolean complete
local function expandAliases(value, seen, mode, onSource)
    if type(value) ~= 'table' then return value, true end
    local union = ls.vm.asUnion(value)
    if union then
        local result
        for index = 1, union.n do
            local member = union[index]
            local expanded, complete = expandAliases(member, seen, mode, onSource)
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
    if ls.vm.isSpeculative(alias) then
        local base = ls.vm.speculativeBase(alias)
        local expanded, complete = expandAliases(base, seen, mode, onSource)
        if not complete then return nil, false end
        if expanded == base then return alias, true end
        return ls.vm.speculate(expanded), true
    end
    local declarations = assert(alias.aliases)
    local vm = assert(alias.owner)
    if alias.generation ~= vm.valueGeneration then
        return nil, false
    end
    if mode and mode ~= 'sequence' and not hasAliasAttribute(vm, declarations, 'transparent') then
        return value, true
    end
    seen = seen or {}
    local members
    for _, declaration in ipairs(declarations) do
        local targetUri, target = declaration.uri, declaration.node
        local targetAst = assert(vm.files[targetUri])
        local generics, aliasedType = generic.genericAliasBody(targetAst, target)
        local body = targetAst.data[target]
        if  type(body) == 'string'
        and not vm.enableCustomAliases
        and not vm.trustedCustomSnapshots[targetAst] then
            return unresolvedAlias(mode)
        end
        if type(body) ~= 'string' then
            if not aliasedType then
                return unresolvedAlias(mode)
            end
            local following = targetAst.next[aliasedType]
            if following and targetAst.kind[following] ~= 'cat-tail' then
                return unresolvedAlias(mode)
            end
            if mode == 'sequence' and #declarations == 1 then
                local head = aliasedType
                while targetAst.kind[head] == 'cat-paren' or targetAst.kind[head] == 'cat-described' do
                    head = targetAst.first[head]
                end
                if targetAst.kind[head] == 'cat-function' then return alias, true end
            end
        end
        local visited = seen[targetUri] or {}
        if visited[target] then
            if not mode then ls.vm.markRecursion(vm.evaluations[coroutine.running()]) end
            return unresolvedAlias(mode)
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
                return unresolvedAlias(mode)
            end
        end
        local value, complete
        if type(body) == 'string' then
            value, complete = evaluateCustomAlias(vm, targetUri, alias.callUri, body, arguments, parameters, seen, target)
        else
            if onSource and aliasedType then onSource(targetAst, aliasedType) end
            if not generics and not alias.callUri and not onSource and aliasedType then
                value, complete = evaluateAliasBody(vm, targetUri, targetAst, aliasedType, seen)
            else
                value, complete = ls.vm.evaluateType(vm, targetUri, aliasedType, seen, bindings, alias.callUri)
            end
        end
        if complete then
            value, complete = expandAliases(value, seen, mode, onSource)
        end
        visited[target] = nil
        if not complete then
            return unresolvedAlias(mode)
        end
        if not declarations[2] and not ls.vm.asUnion(value) then return value, true end
        members = members or ls.vm.createUnion()
        members:add(value)
    end
    return (members or ls.vm.createUnion()):result(), true
end

--- 查找普通别名直接引用的类型，保留下一层的声明身份。
---@async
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

--- 展开实参的期望类型，并在普通别名展开时提供候选注解的来源。
---@async
---@param value? VM.Value
---@param onSource fun(ast: LuaParser.Ast, node: integer)
---@return VM.Value? value
---@return boolean complete
function ls.vm.expandArgumentAliases(value, onSource)
    return expandAliases(value, nil, nil, onSource)
end

--- 仅为序列展开解析别名，遇到函数类型时无需进入其参数和返回值。
---@async
---@param value? VM.Value
---@param seen? table<Uri, table<integer, true?>>
---@return VM.Value? value
---@return boolean complete
function ls.vm.expandSequenceAliases(value, seen)
    return expandAliases(value, seen, 'sequence')
end

--- 展开当前查询需要的别名，保留完整的 nil 或 false。
---@async
---@param value? VM.Value
---@param seen? table<Uri, table<integer, true?>>
---@return VM.Value? value
---@return boolean complete
function ls.vm.expandAliases(value, seen)
    return expandAliases(value, seen)
end

---@async
---@param value? VM.Value
---@param mode 'display'|'navigation'
---@return VM.Value?
local function transparentValue(value, mode)
    if not ls.vm.asType(value)?.aliases and not ls.vm.asUnion(value) then
        return value
    end
    local expanded, complete = expandAliases(value, nil, mode)
    if complete then
        return expanded
    end
    return value
end

--- 展示时展开透明别名，无法确定的成员显示为 any。
---@async
---@param value? VM.Value
---@return VM.Value?
function ls.vm.displayValue(value)
    return transparentValue(value, 'display')
end

--- 跳转时沿透明别名查找类型，无法展开时保留原声明。
---@async
---@param value? VM.Value
---@return VM.Value?
function ls.vm.typeDefinitionValue(value)
    return transparentValue(value, 'navigation')
end

return generic
