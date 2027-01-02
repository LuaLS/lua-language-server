local constructor = require 'vm.constructor-check'
local fieldOverload = require 'vm.class-overload'

---@alias VM.TypeDeclaration { uri: Uri, node: integer, filename: string, originalName?: string, priority?: integer, viewUri?: Uri, binding?: integer, factory?: VM.TypeDeclaration, defaultBase?: integer, factoryGeneric?: string, factoryArguments?: table<string, string>, classBindings?: table<string, VM.ValuePack>, instanceArguments?: VM.ValuePack }
---@alias VM.RecordField { name: string|number, value: VM.Value?, ambiguous?: true, optional?: true, sources?: VM.Declarations, sourceUri?: Uri, sourceNode?: integer, accessor?: boolean, readonly?: boolean, writeOnly?: boolean, write?: VM.Value }
---@alias VM.IndexField { key: VM.Value?, value: VM.Value?, direction?: string, ambiguous?: true, optional?: true, sources?: VM.Declarations, sourceUri?: Uri, sourceNode?: integer }

---@class VM.Type
---@field type string
---@field array? VM.ValuePack
---@field appended? VM.ValuePack # 合并前各追加点的元素，区分单次写入的联合与多次不同写入
---@field declaredContainer? true # 注解明确声明了数组、元组或字典的类型
---@field tuple? VM.ValuePack
---@field tupleOrigins? { source?: VM.TableSource, writes?: table<integer, VM.Declarations> }
---@field indexer? VM.ValuePack
---@field indexerSources? VM.Declarations
---@field indexerOptional? true
---@field indexers? VM.IndexField[]
---@field literalIndex? { fields: VM.IndexField[], byKey?: table<VM.FlowKey, VM.IndexField> }
---@field fields? VM.RecordField[]
---@field inferredFields? true|'append'|'open' # 按写入汇总的成员，不构成封闭的写入契约
---@field refinement? VM.Type # 类与记录求交后附加的具名字段
---@field fieldInitializer? { uri: Uri, node: integer, literal?: table } # 宽泛表的直接构造式或调用实例
---@field exportRecord? VM.Type # 模块导出原表的额外成员，不参与类身份比较
---@field exportClassFields? table<string, VM.Declarations> # 模块导出的静态类子表定义
---@field indexedMethods? table<string, true> # 优先于宽泛索引的全局实例方法，位置沿用附加记录
---@field typeSources? VM.Declarations
---@field completionCode? string
---@field classes? VM.TypeDeclaration[]
---@field classIntersection? VM.Type[] # 各个交集成员的类实例，区别于同一类的多处声明
---@field arguments? VM.ValuePack
---@field aliases? VM.TypeDeclaration[]
---@field callSignatures? VM.OverloadSet # 类与函数签名的交集，仅附着于该实例类型
---@field owner? VM
---@field generation? integer # 创建此类型的 VM.valueGeneration
---@field callUri? Uri
---@field real? number
---@field imag? number
---@field truthyOrigin? 'any' | 'unknown'
local M = Class 'VM.Type'

--- 初始化抽象类型及其可选的类声明。
---@param name string
---@param classes? VM.TypeDeclaration[]
function M:__init(name, classes)
    self.type    = name
    self.classes = classes
end

--- 创建快照抽象类型。
---@param name string
---@param classes? VM.TypeDeclaration[]
---@return VM.Type
function ls.vm.createType(name, classes)
    return New 'VM.Type' (classes?[1]?.originalName or name, classes)
end

--- 创建按整数下标读取的注解数组。
---@param element? VM.Value
---@return VM.Type
function ls.vm.createArray(element)
    local array = ls.vm.createType('table')
    array.array = { element, n = 1 }
    return array
end

--- 创建保留声明键和值的单索引表类型。
---@param key? VM.Value
---@param value? VM.Value
---@param sources? VM.Declarations
---@return VM.Type
function ls.vm.createIndexTable(key, value, sources)
    local result = ls.vm.createType('table')
    result.indexer = { key, value, n = 2 }
    result.indexerSources = sources
    return result
end

--- 创建保留多条索引声明的表类型。
---@param fields VM.IndexField[]
---@return VM.Type
function ls.vm.createMultiIndexTable(fields)
    local result = ls.vm.createType('table')
    result.indexers = fields
    return result
end

--- 比较两个类型的宽窄；没有明确优先关系时返回 nil。
---@async
---@param left? VM.Value
---@param right? VM.Value
---@return boolean?
function ls.vm.isMoreSpecific(left, right)
    local leftComplete, rightComplete
    left, leftComplete = ls.vm.expandAliases(left)
    right, rightComplete = ls.vm.expandAliases(right)
    if not leftComplete or not rightComplete then
        return nil
    end
    if ls.vm.sameTypeMember(left, right) then
        return nil
    end
    local leftKind = ls.vm.valueType(left)
    local rightKind = ls.vm.valueType(right)
    if leftKind == 'any' then
        return false
    end
    if rightKind == 'any' then
        return true
    end
    local forward = ls.vm.isSubtype(left, right)
    local backward = ls.vm.isSubtype(right, left)
    if forward == true and backward == false then
        return true
    end
    if forward == false and backward == true then
        return false
    end
    return nil
end

---@param fields VM.IndexField[]
---@return table<VM.FlowKey, VM.IndexField>?
local function indexLiteralKeys(fields)
    local byKey = {}
    for _, field in ipairs(fields) do
        local key = field.key
        if type(key) ~= 'number' and type(key) ~= 'string' and type(key) ~= 'boolean'
        or key ~= key or byKey[key] then
            return nil
        end
        byKey[key] = field
    end
    return byKey
end

--- 按具体键查找索引声明，精确匹配优先于类型匹配。
---@async
---@param abstract VM.Type
---@param key? VM.Value
---@param prefer? fun(left: VM.IndexField, right: VM.IndexField): boolean 宽窄不明确时的优先关系
---@return VM.Value? value
---@return boolean complete
---@return boolean found
---@return boolean? exact 精确匹配为 true，宽匹配无法确定时为 false
---@return VM.IndexField? field 选中的声明
function ls.vm.findIndexField(abstract, key, prefer)
    local fields = abstract.indexers
    if abstract.indexer then
        fields = { {
            key = abstract.indexer[1], value = abstract.indexer[2],
            sources = abstract.indexerSources, optional = abstract.indexerOptional,
        } }
    end
    if not fields then
        return nil, true, false
    end
    if #fields >= 16 and (type(key) == 'number' or type(key) == 'string' or type(key) == 'boolean') then
        local index = abstract.literalIndex
        if not index or index.fields ~= fields then
            index = { fields = fields, byKey = indexLiteralKeys(fields) }
            abstract.literalIndex = index
        end
        local field = index.byKey?[key]
        if field then return field.value, true, true, true, field end
    end
    local keys = {}
    local exact
    for index, field in ipairs(fields) do
        local fieldKey, complete = ls.vm.expandAliases(field.key)
        if not complete then
            return nil, false, false
        end
        keys[index] = { fieldKey }
        if not ls.vm.asType(fieldKey) and not ls.vm.asUnion(fieldKey)
        and ls.vm.sameTypeMember(key, fieldKey) then
            if exact then
                return nil, false, false, true
            end
            exact = field
        end
    end
    if exact then
        return exact.value, true, true, true, exact
    end
    local matches = {}
    for index, field in ipairs(fields) do
        local compatible = ls.vm.canCast(key, keys[index][1])
        if compatible == nil then
            return nil, false, false, false
        end
        if compatible then
            matches[#matches+1] = { field = field, key = keys[index][1] }
        end
    end
    if #matches == 1 then
        return matches[1].field.value, true, true, nil, matches[1].field
    end
    for _, candidate in ipairs(matches) do
        local best = true
        for _, other in ipairs(matches) do
            if other ~= candidate then
                local narrower = ls.vm.isMoreSpecific(candidate.key, other.key)
                if narrower ~= true
                and (narrower ~= nil or not prefer or not prefer(candidate.field, other.field)) then
                    best = false
                    break
                end
            end
        end
        if best then
            return candidate.field.value, true, true, nil, candidate.field
        end
    end
    if #matches > 0 then
        return nil, false, false, false
    end
    return nil, true, false
end

--- 创建保留字段声明顺序的具名记录类型。
---@param fields VM.RecordField[]
---@return VM.Type
function ls.vm.createRecord(fields)
    local result = ls.vm.createType('table')
    result.fields = fields
    return result
end

--- 需要读取定义时再将单个字段的文件和节点展开为位置列表。
---@param field? VM.RecordField|VM.IndexField
---@return VM.Declarations?
function ls.vm.fieldSources(field)
    if not field or field.sources then return field?.sources end
    if field.sourceUri and field.sourceNode then
        return { [field.sourceUri] = { field.sourceNode } }
    end
    return nil
end

--- 取导出元组中单个位置的最终写入或构造来源。
---@param record VM.Type
---@param index number
---@return VM.Declarations?
local function tupleFieldSources(record, index)
    local origins = record.tupleOrigins
    if not origins then return nil end
    local writes = origins.writes?[index]
    if writes then return writes end
    local initial = origins.source
    local target = initial?.fields[index]
    if initial and target then return { [initial.uri] = { target } } end
    return nil
end

--- 合并定义位置，不修改输入。
---@param left? VM.Declarations
---@param right? VM.Declarations
---@return VM.Declarations?
function ls.vm.mergeFieldSources(left, right)
    if not left or left == right then
        return right
    end
    if not right then
        return left
    end
    local result = {}
    for uri, nodes in pairs(left) do
        result[uri] = nodes
    end
    for uri, nodes in pairs(right) do
        local previous = result[uri]
        if not previous then
            result[uri] = nodes
        else
            local combined, seen = {}, {}
            for _, list in ipairs { previous, nodes } do
                for _, node in ipairs(list) do
                    if not seen[node] then
                        seen[node] = true
                        combined[#combined+1] = node
                    end
                end
            end
            result[uri] = combined
        end
    end
    return result
end

---@alias VM.TypePairs { [VM.Type]: table<VM.Type, true>, fieldCallbacks?: table<VM.Signature, table<VM.Signature, true>> }

---@param left? VM.Value
---@param right? VM.Value
---@param seen? VM.TypePairs
---@return boolean
local function sameSlot(left, right, seen)
    if left == right then return true end
    local leftUnion, rightUnion = ls.vm.asUnion(left), ls.vm.asUnion(right)
    if not leftUnion and not rightUnion then
        return ls.vm.sameTypeMember(left, right, seen)
    end
    if not leftUnion or not rightUnion or leftUnion.n ~= rightUnion.n then
        return false
    end
    for index, member in leftUnion:each() do
        if ls.vm.sameTypeMember(member, rightUnion[index], seen) then goto continue end
        if rightUnion.literals and (type(member) == 'string' or type(member) == 'number') then
            local slot = rightUnion.literals[member]
            if slot and rightUnion[slot] == member then goto continue end
        end
        local found = false
        for _, other in rightUnion:each() do
            if ls.vm.sameTypeMember(member, other, seen) then
                found = true
                break
            end
        end
        if not found then return false end
        ::continue::
    end
    return true
end

---@param left VM.SignatureEntry[]
---@param right VM.SignatureEntry[]
---@param seen VM.TypePairs
---@return boolean
local function sameFieldEntries(left, right, seen)
    if #left ~= #right then return false end
    for index, a in ipairs(left) do
        local b = right[index]
        if  a.name ~= b.name or a.type ~= b.type or a.generic ~= b.generic
        or  a.optional ~= b.optional or not a.variadic ~= not b.variadic or a.spread ~= b.spread
        or  a.readonly ~= b.readonly or a.mutable ~= b.mutable or a.deferred ~= b.deferred
        or  a.expression or b.expression or a.pack or b.pack or a.typeNameExpression or b.typeNameExpression
        or  not sameSlot(a.value, b.value, seen) or not sameSlot(a.inputValue, b.inputValue, seen) then
            return false
        end
    end
    return true
end

---@param left VM.Signature
---@param right VM.Signature
---@param seen VM.TypePairs
---@return boolean
local function sameFieldCallback(left, right, seen)
    local callbacks = assert(seen.fieldCallbacks)
    if callbacks[left]?[right] then return true end
    if  left.async ~= right.async or left.receiver or right.receiver or left.variadic or right.variadic
    or  left.genericDefaults or right.genericDefaults or left.asyncParameters or right.asyncParameters
    or  left.parameterAlternatives or right.parameterAlternatives or left.returnAlternatives or right.returnAlternatives then
        return false
    end
    for name, constraint in pairs(left.generics) do
        if  constraint ~= true or right.generics[name] ~= true
        or  left.genericPacks?[name] ~= right.genericPacks?[name] then
            return false
        end
    end
    for name in pairs(right.generics) do
        if not left.generics[name] then return false end
    end
    local rights = callbacks[left] or {}
    callbacks[left] = rights
    rights[right] = true
    local same = sameFieldEntries(left.parameters, right.parameters, seen)
             and sameFieldEntries(left.returns, right.returns, seen)
    rights[right] = nil
    return same
end

--- 合并候选的构造式错误，路径或类型有歧义时返回 false。
---@param first VM.FieldMismatch|false|nil
---@param other VM.FieldMismatch
---@return VM.FieldMismatch|false
function ls.vm.mergeFieldMismatch(first, other)
    if first == nil or first == other then return other end
    if not first then return false end
    local a, b = first, other
    local seen
    while a ~= b do
        if not a or not b or a.node ~= b.node or a.key ~= b.key or a.forbiddenKey ~= b.forbiddenKey
        or a.undeclaredKey ~= b.undeclaredKey or a.tupleAppend ~= b.tupleAppend then
            return false
        end
        if a.expected ~= b.expected or a.actual ~= b.actual then
            seen = seen or { fieldCallbacks = {} }
            if not sameSlot(a.expected, b.expected, seen) or not sameSlot(a.actual, b.actual, seen) then
                return false
            end
        end
        a, b = a.cause, b.cause
    end
    return first
end

--- 比较回调提供的固定形参类型，忽略形参名和返回值。
---@param left VM.Signature
---@param right VM.Signature
---@return boolean
function ls.vm.sameCallbackInputs(left, right)
    if left == right then return true end
    if #left.parameters ~= #right.parameters then return false end
    for index, a in ipairs(left.parameters) do
        local b = right.parameters[index]
        if  a.generic or b.generic or a.expression or b.expression or a.spread or b.spread
        or  a.optional ~= b.optional or not a.variadic ~= not b.variadic
        or  a.value == nil and b.value == nil and a.type ~= b.type
        or  not sameSlot(a.value, b.value) or not sameSlot(a.inputValue, b.inputValue) then
            return false
        end
    end
    return true
end

---@param left? VM.Value
---@param right? VM.Value
---@param seen table<table, table<table, VM.Value>>
---@return VM.Value?
local function mergeEqualFieldSources(left, right, seen)
    if left == right then
        return left
    end
    local a, b = ls.vm.asType(left), ls.vm.asType(right)
    if not a or not b then
        local x, y = ls.vm.asUnion(left), ls.vm.asUnion(right)
        if not x or not y then
            return left
        end
        local members = ls.vm.createUnion()
        for index, member in x:each() do
            for _, other in y:each() do
                if ls.vm.sameTypeMember(member, other) then
                    members[index] = mergeEqualFieldSources(member, other, seen)
                    break
                end
            end
        end
        members.n = x.n
        return members
    end
    local leftFields, rightFields = a.fields, b.fields
    local leftTuple, rightTuple = a.tuple, b.tuple
    local leftIndex, rightIndex = a.indexer, b.indexer
    local leftIndexes, rightIndexes = a.indexers, b.indexers
    if not (leftFields and rightFields or leftTuple and rightTuple
        or leftIndex and rightIndex or leftIndexes and rightIndexes
        or a.typeSources or b.typeSources) then
        return left
    end
    seen[a] = seen[a] or {}
    if seen[a][b] then
        return seen[a][b]
    end
    local result = ls.vm.createType(a.type)
    for key, value in pairs(a) do
        result[key] = value
    end
    seen[a][b] = result
    result.typeSources = ls.vm.mergeFieldSources(a.typeSources, b.typeSources)
    if leftIndex and rightIndex then
        result.indexer = {
            mergeEqualFieldSources(leftIndex[1], rightIndex[1], seen),
            mergeEqualFieldSources(leftIndex[2], rightIndex[2], seen),
            n = 2,
        }
        result.indexerSources = ls.vm.mergeFieldSources(a.indexerSources, b.indexerSources)
        result.indexerOptional = a.indexerOptional and b.indexerOptional
    end
    if leftIndexes and rightIndexes then
        local indexes = {}
        local used = {}
        for index, field in ipairs(leftIndexes) do
            indexes[index] = field
            for otherIndex, other in ipairs(rightIndexes) do
                if not used[otherIndex]
                and sameSlot(field.key, other.key, {})
                and sameSlot(field.value, other.value, {}) then
                    used[otherIndex] = true
                    indexes[index] = {
                        key = mergeEqualFieldSources(field.key, other.key, seen),
                        value = mergeEqualFieldSources(field.value, other.value, seen),
                        optional = field.optional and other.optional,
                        sources = ls.vm.mergeFieldSources(ls.vm.fieldSources(field), ls.vm.fieldSources(other)),
                    }
                    break
                end
            end
        end
        result.indexers = indexes
    end
    if leftFields and rightFields then
        local fields = {}
        for index, field in ipairs(leftFields) do
            fields[index] = field
            for _, other in ipairs(rightFields) do
                if field.name == other.name then
                    fields[index] = {
                        name = field.name,
                        optional = field.optional,
                        value = mergeEqualFieldSources(field.value, other.value, seen),
                        sources = ls.vm.mergeFieldSources(ls.vm.fieldSources(field), ls.vm.fieldSources(other)),
                    }
                    break
                end
            end
        end
        result.fields = fields
    end
    if leftTuple and rightTuple then
        local tuple = { n = leftTuple.n }
        local sources = a.tupleOrigins ~= b.tupleOrigins and {} or nil
        for index = 1, tuple.n do
            tuple[index] = mergeEqualFieldSources(leftTuple[index], rightTuple[index], seen)
            if sources then
                sources[index] = ls.vm.mergeFieldSources(tupleFieldSources(a, index), tupleFieldSources(b, index))
            end
        end
        result.tuple = tuple
        if sources then result.tupleOrigins = { writes = sources } end
    end
    return result
end

--- 取记录中静态键的定义位置，后续索引写入优先于初始元组。
---@async
---@param abstract VM.Type
---@param key VM.Value
---@return VM.Declarations?
function ls.vm.recordFieldSources(abstract, key)
    local exported = abstract.exportRecord
    local indexed = exported?.indexers and exported or abstract
    local definitions
    if indexed.indexer or indexed.indexers then
        local _, complete, found, _, selected = ls.vm.findIndexField(indexed, key)
        if complete and found then definitions = ls.vm.fieldSources(selected) end
        if type(key) ~= 'string' and (found or not complete) then return definitions end
    end
    if type(key) == 'number' then return tupleFieldSources(exported or abstract, key) end
    if type(key) == 'string' then
        for _, field in ipairs(abstract.refinement?.fields or exported?.fields or abstract.fields or {}) do
            if field.name == key then
                return ls.vm.mergeFieldSources(definitions, ls.vm.fieldSources(field))
            end
        end
    end
    return definitions
end

--- 合并已判为同型的值所携带的字段来源。
---@param left? VM.Value
---@param right? VM.Value
---@return VM.Value?
function ls.vm.mergeEqualFieldSources(left, right)
    return mergeEqualFieldSources(left, right, {})
end

--- 创建保留槽位数量的固定元组类型。
---@param slots VM.ValuePack
---@return VM.Type
function ls.vm.createTuple(slots)
    local tuple = ls.vm.createType('table')
    tuple.tuple = slots
    return tuple
end

--- 识别有明确长度契约的元组，排除普通列表推断出的槽位。
---@async
---@param value? VM.Value
---@return VM.Type?
function ls.vm.declaredTuple(value)
    if ls.vm.isSpeculative(value) then return nil end
    local expanded, complete = ls.vm.expandAliases(value)
    local record = complete and ls.vm.asType(expanded)
    if record and record.declaredContainer and record.tuple and not record.tuple.variadic then return record end
    return nil
end

--- 仅当元组每个位置都确定非空时，追加才一定超出声明范围。
---@async
---@param value? VM.Value
---@return integer?
function ls.vm.tupleAppendIndex(value)
    local slots = ls.vm.declaredTuple(value)?.tuple
    if not slots then return nil end
    for index = 1, slots.n do
        local _, _, nullable, complete = ls.vm.splitNil(slots[index])
        if not complete or nullable then return nil end
    end
    return slots.n + 1
end

--- 取得抽象类型对象；普通 Lua 值返回 nil。
---@param value? VM.Value
---@return VM.Type?
function ls.vm.asType(value)
    if getmetatable(value) == M then
        ---@cast value VM.Type
        return value
    end
end

---@param leftType VM.Type
---@param rightType VM.Type
---@param seen VM.TypePairs
---@return boolean
local function sameAbstractType(leftType, rightType, seen)
    if ls.vm.isSpeculative(leftType) or ls.vm.isSpeculative(rightType) then
        return ls.vm.isSpeculative(leftType) and ls.vm.isSpeculative(rightType)
           and ls.vm.sameTypeMember(ls.vm.speculativeBase(leftType), ls.vm.speculativeBase(rightType), seen)
    end
    if leftType.truthyOrigin ~= rightType.truthyOrigin then
        return false
    end
    if leftType.type == 'imaginary' then
        return leftType.real == rightType.real and leftType.imag == rightType.imag
    end
    if leftType.metatable ~= rightType.metatable then return false end
    if leftType.fallback or rightType.fallback then
        if not leftType.fallback or not rightType.fallback then return false end
        return sameSlot(leftType.original, rightType.original, seen)
           and sameSlot(leftType.fallback, rightType.fallback, seen)
    end
    if leftType.refinement ~= rightType.refinement
    and not sameSlot(leftType.refinement, rightType.refinement, seen) then
        return false
    end
    if leftType.callSignatures ~= rightType.callSignatures then
        return false
    end
    local leftSlots, rightSlots = leftType.array or leftType.tuple, rightType.array or rightType.tuple
    if leftType.indexer or rightType.indexer then
        local a, b = leftType.indexer, rightType.indexer
        if not a or not b or not sameSlot(a[1], b[1], seen) or not sameSlot(a[2], b[2], seen) then
            return false
        end
    elseif leftType.indexers or rightType.indexers then
        local leftFields, rightFields = leftType.indexers, rightType.indexers
        if not leftFields or not rightFields or #leftFields ~= #rightFields then
            return false
        end
        local used = {}
        for _, field in ipairs(leftFields) do
            local matched
            for index, other in ipairs(rightFields) do
                if not used[index]
                and sameSlot(field.key, other.key, seen)
                and sameSlot(field.value, other.value, seen) then
                    used[index] = true
                    matched = true
                    break
                end
            end
            if not matched then
                return false
            end
        end
    end
    if (leftType.indexer or leftType.indexers)
    and not (leftType.fields or rightType.fields or leftSlots or rightSlots) then
        return true
    end
    if leftType.fields or rightType.fields then
        if (leftType.inferredFields == 'open') ~= (rightType.inferredFields == 'open') then return false end
        local leftFields, rightFields = leftType.fields, rightType.fields
        if not leftFields or not rightFields or #leftFields ~= #rightFields then
            return false
        end
        for _, field in ipairs(leftFields) do
            local matched
            for _, other in ipairs(rightFields) do
                if field.name == other.name then
                    matched = other
                    break
                end
            end
            if not matched
            or field.optional ~= matched.optional
            or not sameSlot(field.value, matched.value, seen) then
                return false
            end
        end
        if not leftSlots and not rightSlots then
            return true
        end
    end
    if leftSlots or rightSlots then
        if not leftSlots or not rightSlots or leftSlots.n ~= rightSlots.n
        or leftSlots.variadic ~= rightSlots.variadic and (leftSlots.parameters or rightSlots.parameters)
        or (leftType.array ~= nil) ~= (rightType.array ~= nil) then
            return false
        end
        for index = 1, leftSlots.n do
            if not sameSlot(leftSlots[index], rightSlots[index], seen) then
                return false
            end
        end
        return true
    end
    local a, b = leftType.classIntersection, rightType.classIntersection
    if a or b then
        if not a or not b or #a ~= #b then return false end
        for i, member in ipairs(a) do
            if not ls.vm.sameTypeMember(member, b[i], seen) then return false end
        end
    end
    local leftClasses, rightClasses = leftType.classes or leftType.aliases, rightType.classes or rightType.aliases
    local leftArguments, rightArguments = leftType.arguments, rightType.arguments
    if leftArguments or rightArguments then
        if not leftArguments or not rightArguments or leftArguments.n ~= rightArguments.n then
            return false
        end
        for index = 1, leftArguments.n do
            if not sameSlot(leftArguments[index], rightArguments[index], seen) then
                return false
            end
        end
    end
    if leftType.owner ~= rightType.owner or leftType.generation ~= rightType.generation
    or leftType.callUri ~= rightType.callUri then
        return false
    end
    if not leftClasses or not rightClasses then
        return leftClasses == rightClasses
    end
    if #leftClasses ~= #rightClasses then
        return false
    end
    for index, declaration in ipairs(leftClasses) do
        local other = rightClasses[index]
        if declaration.uri ~= other.uri or declaration.node ~= other.node then
            return false
        end
    end
    return true
end

--- 判断两个非联合成员是否同型，不比较字段来源。
---@param left? VM.Value
---@param right? VM.Value
---@param seen? VM.TypePairs
---@return boolean
function ls.vm.sameTypeMember(left, right, seen)
    if left == right then
        return true
    end
    local leftType, rightType = ls.vm.asType(left), ls.vm.asType(right)
    if not leftType or not rightType or leftType.type ~= rightType.type then
        if seen?.fieldCallbacks and ls.vm.isSignature(left) and ls.vm.isSignature(right) then
            return sameFieldCallback(left, right, seen)
        end
        return false
    end
    seen = seen or {}
    local rights = seen[leftType]
    if not rights then
        rights = {}
        seen[leftType] = rights
    elseif rights[rightType] then
        return true
    end
    rights[rightType] = true
    local same = sameAbstractType(leftType, rightType, seen)
    rights[rightType] = nil
    return same
end

local basicTypes = {
    ['any'] = true, ['unknown'] = true, ['never'] = true, ['nil'] = true,
    ['integer'] = true, ['float'] = true, ['number'] = true, ['imaginary'] = true,
    ['boolean'] = true, ['string'] = true,
    ['table'] = true, ['function'] = true, ['thread'] = true, ['userdata'] = true, ['lightuserdata'] = true,
    ['cdata'] = true,
}
local integerType = ls.vm.createType 'integer'

---@param value? VM.Value
---@param abstract? VM.Type
---@return string?
local function basicKind(value, abstract)
    if abstract then
        if not abstract.classes and basicTypes[abstract.type] then
            return abstract.type
        end
        if not abstract.classes and not abstract.aliases
        and not abstract.array and not abstract.tuple
        and not abstract.indexer and not abstract.indexers
        and not abstract.fields then
            return abstract.type
        end
        return nil
    end
    if ls.vm.isFunctionSignature(value) then
        return 'function'
    end
    local kind = type(value)
    if kind == 'number' then
        return math.type(value)
    end
    if kind == 'table' then
        return 'table'
    end
    if basicTypes[kind] then
        return kind
    end
end

---@async
---@param value? VM.Value
---@param abstract? VM.Type
---@param asSource? boolean
---@return VM.RecordField[]?
local function recordFields(value, abstract, asSource)
    if abstract then
        if abstract.aliases or abstract.indexer or abstract.indexers then
            return nil
        end
        if abstract.classes then
            local owner = abstract.owner
            if not owner or abstract.generation ~= owner.valueGeneration then
                return nil
            end
            return ls.vm.getNamedRecordFields(owner, ls.vm.instanceView(abstract), nil, true)
        end
        if abstract.type ~= 'table' then
            return nil
        end
        if abstract.array or abstract.tuple then
            if not asSource then
                return nil
            end
            return abstract.fields or {}
        end
        return abstract.fields
    end
    if type(value) ~= 'table' or getmetatable(value) ~= nil then
        return nil
    end
    local fields = {}
    for key, member in pairs(value) do
        local kind = type(key)
        if kind == 'string' then
            fields[#fields+1] = { name = key, value = member }
        elseif kind ~= 'number' and kind ~= 'boolean' then
            return nil
        end
    end
    return fields
end

--- 查询普通表明确声明的任意键 never 兜底。
---@async
---@param abstract? VM.Type
---@return boolean
function ls.vm.hasNeverFallback(abstract)
    ---@async
    local function matches(key, value)
        return ls.vm.asType(ls.vm.expandAliases(key))?.type == 'any'
           and ls.vm.asType(ls.vm.expandAliases(value))?.type == 'never'
    end
    if abstract?.indexer then
        return matches(abstract.indexer[1], abstract.indexer[2])
    end
    if abstract?.indexers then
        for _, field in ipairs(abstract.indexers) do
            if matches(field.key, field.value) then return true end
        end
    end
    return false
end

local canCast, compareTypes
local CAST_CLASS_TOKENS = {}

---@param parent table<any, any>
---@param key any
---@return table<any, any>
local function childMap(parent, key)
    local child = parent[key]
    if not child then
        child = {}
        parent[key] = child
    end
    return child
end

---@param value? VM.Value
---@param seen table<any, any>
---@return any
local function comparisonKey(value, seen)
    local abstract = ls.vm.asType(value)
    local classes = abstract?.classes
    if not classes or #classes == 0 or abstract?.fallback or abstract?.exportRecord or abstract?.refinement then
        return value
    end
    local tokens = childMap(seen, CAST_CLASS_TOKENS)
    local ownerTokens = childMap(tokens, abstract?.owner or false)
    local token = childMap(ownerTokens, abstract?.generation or false)
    -- 递归展开会创建新的类型对象。合并类由有序的全部声明共同标识。
    token = childMap(token, #classes)
    for _, declaration in ipairs(classes) do
        token = childMap(childMap(token, declaration.uri), declaration.node)
    end
    if abstract?.arguments then
        local variants = childMap(token, 'variants')
        for _, entry in ipairs(variants) do
            if ls.vm.sameTypeMember(entry.value, abstract) then
                return entry
            end
        end
        local variant = { value = abstract }
        variants[#variants+1] = variant
        return variant
    end
    return token
end

--- 同一次结构比较可能沿多个字段反复展开同一个类。
--- 只在本轮递归标记中复用完整字段，泛型实例仍独立求值。
---@async
---@param value? VM.Value
---@param abstract? VM.Type
---@param seen table<any, any>
---@param asSource? boolean
---@param required? VM.RecordField[]
---@param inherited? boolean
---@return VM.RecordField[]?
local function comparisonFields(value, abstract, seen, asSource, required, inherited)
    local classes = abstract?.classes
    if required and classes and abstract then
        local fields = {}
        local cache
        local query = inherited and ls.vm.getInheritedRecordField or ls.vm.getPublicRecordField
        if #classes > 0 and not abstract.fallback and not abstract.exportRecord and not abstract.refinement then
            cache = childMap(comparisonKey(value, seen), query)
        end
        for _, target in ipairs(required) do
            local field = cache?[target.name]
            if field == nil then
                local member, complete = query(abstract, target.name)
                if not complete then return nil end
                field = member or false
                if cache then cache[target.name] = field end
            end
            if field then fields[#fields+1] = field end
        end
        return fields
    end
    if not classes or #classes == 0 or abstract?.fallback or abstract?.exportRecord or abstract?.refinement then
        return recordFields(value, abstract, asSource)
    end
    local token = comparisonKey(value, seen)
    local direction = asSource and 'sourceFields' or 'targetFields'
    if not token[direction] then
        token[direction] = recordFields(value, abstract, asSource)
    end
    return token[direction]
end

---@async
---@param source? VM.Value
---@param target? VM.Value
---@param key number
---@return VM.RecordField?
---@return boolean complete
local function numericSourceField(source, target, key)
    local abstract = ls.vm.asType(source)
    local value
    if not abstract then
        if type(source) == 'table' then value = rawget(source, key) end
    elseif not abstract.classes or abstract.fallback then
        local owner = ls.vm.asType(target)?.owner
        if not owner then return nil, false end
        local complete, status
        value, complete, status = ls.vm.evaluateTypeField(owner, abstract, key)
        if not complete and status ~= 'missing' then return nil, false end
    end
    if value == nil then return nil, true end
    return { name = key, value = value }, true
end

---@async
---@param source? VM.Value
---@param sourceFields VM.RecordField[]
---@param target? VM.Value
---@param targetFields VM.RecordField[]
---@param strict boolean
---@param partialClass boolean
---@param emptyClassValue boolean
---@param seen table<any, any>
---@param depth integer
---@param returnSlot? boolean
---@param receiver? VM.Type
---@return boolean?
---@return VM.FieldMismatch?
local function compareRecordFields(source, sourceFields, target, targetFields, strict, partialClass, emptyClassValue, seen, depth, returnSlot, receiver)
    local sourceKey = comparisonKey(source, seen)
    local targetKey = comparisonKey(target, seen)
    local targets = seen[sourceKey]
    if targets and targets[targetKey] then
        return true
    end
    if not targets then
        targets = {}
        seen[sourceKey] = targets
    end
    targets[targetKey] = true
    local function finish(result, mismatch)
        targets[targetKey] = nil
        if not next(targets) then
            seen[sourceKey] = nil
        end
        if mismatch then return result, mismatch end
        return result
    end

    local fieldsByName = {}
    for _, field in ipairs(sourceFields) do
        fieldsByName[field.name] = field
    end
    local missing, overlaps, complete = false, 0, true
    for _, targetField in ipairs(targetFields) do
        local key = targetField.name
        local sourceField = fieldsByName[key]
        if not sourceField and type(key) == 'number' then
            local known
            sourceField, known = numericSourceField(source, target, key)
            if not known then return finish(nil) end
            if returnSlot and not sourceField and not targetField.optional then
                return finish(false)
            end
        end
        if not sourceField then
            if not targetField.optional and not (partialClass and targetField.accessor) then
                missing = true
            end
        else
            overlaps = overlaps + 1
            if sourceField.optional and not targetField.optional then
                return finish(false)
            end
            local expected = targetField.value
            if receiver and ls.vm.isFunctionSignature(expected) then
                expected = fieldOverload.forReceiver(expected, receiver)
            elseif receiver and expected and sourceField.value and ls.vm.asType(expected)?.indexer then
                expected = fieldOverload.forFactoryIndex(expected, sourceField.value)
            end
            if targetField.optional then
                local values = ls.vm.createUnion()
                values:add(expected)
                values:add(nil)
                expected = values:result()
            end
            if sourceField.writeOnly and not targetField.writeOnly then
                return finish(false)
            end
            local compatible = targetField.writeOnly
            local mismatch
            if not compatible then
                compatible, mismatch = constructor.field(
                    compareTypes, source, targetField.name, sourceField.value, expected, strict, seen, depth + 1
                )
            end
            if not partialClass and not targetField.readonly then
                if sourceField.readonly then
                    return finish(false)
                end
                if sourceField.accessor or targetField.accessor then
                    local accepts = compareTypes(targetField.write or targetField.value,
                        sourceField.write or sourceField.value, strict, seen, depth + 1)
                    if accepts == false then
                        return finish(false)
                    end
                    if accepts == nil then
                        complete = false
                    end
                end
            end
            if compatible == false then
                return finish(false, mismatch)
            end
            if compatible ~= true then
                complete = false
            end
        end
    end
    if missing and not (partialClass and (overlaps > 0 or emptyClassValue)) then
        return finish(false)
    end
    if complete then
        return finish(true)
    end
    return finish(nil)
end

---@param source? VM.Value
---@param targetFields VM.RecordField[]
---@return boolean
local function missesRequiredFieldDueToDynamicStringKey(source, targetFields)
    if type(source) ~= 'table' or getmetatable(source) ~= nil then
        return false
    end
    local fields = {}
    local hasDynamicStringKey = false
    for key in pairs(source) do
        if type(key) == 'string' then
            fields[key] = true
        elseif type(key) == 'table' and basicKind(key, ls.vm.asType(key)) == 'string' then
            hasDynamicStringKey = true
        end
    end
    if not hasDynamicStringKey then
        return false
    end
    for _, field in ipairs(targetFields) do
        if not field.optional and not fields[field.name] then
            return true
        end
    end
    return false
end

---@async
---@param sourceType? VM.Type
---@param targetFields VM.RecordField[]
---@return boolean
local function missesRequiredFieldDueToIndexKeyDomain(sourceType, targetFields)
    local indexers = sourceType?.indexer
        and { { key = sourceType?.indexer?[1] } }
        or sourceType?.indexers
    if not indexers then
        return false
    end
    for _, targetField in ipairs(targetFields) do
        if not targetField.optional then
            local hasNamedField = false
            for _, sourceField in ipairs(sourceType?.fields or {}) do
                if sourceField.name == targetField.name then
                    hasNamedField = true
                    break
                end
            end
            if not hasNamedField then
                local canProvideField = false
                for _, indexer in ipairs(indexers) do
                    if not indexer.key then
                        return false
                    end
                    if basicKind(indexer.key, ls.vm.asType(indexer.key)) == 'string' then
                        return true
                    end
                    if canCast(targetField.name, indexer.key, false) ~= false then
                        canProvideField = true
                        break
                    end
                end
                if not canProvideField then
                    return true
                end
            end
        end
    end
    return false
end

---@async
---@param source? VM.Value
---@param sourceType? VM.Type
---@param index integer
---@return VM.Value? value
---@return boolean complete
local function tupleSourceSlot(source, sourceType, index)
    local tuple = sourceType?.tuple
    if tuple then
        return tuple[index], true
    end
    local array = sourceType?.array
    if array then
        return array[1], true
    end
    local indexer, indexers = sourceType?.indexer, sourceType?.indexers
    if indexer or indexers then
        local value, complete, found = ls.vm.findIndexField(assert(sourceType), index)
        if not complete then
            return nil, false
        end
        return found and value or nil, true
    end
    if sourceType then
        if sourceType.classes then
            local owner = sourceType.owner
            if not owner or owner.valueGeneration ~= sourceType.generation then return nil, false end
            local value, complete, status = ls.vm.evaluateTypeField(owner, sourceType, index)
            return value, complete or status == 'missing'
        end
        if recordFields(source, sourceType, true) then
            return nil, true
        end
        return nil, false
    end
    if type(source) == 'table' and getmetatable(source) == nil then
        return rawget(source, index), true
    end
    return nil, false
end

local CAST_DEPTH_LIMIT = 64
local BRANCH_STEP_LIMIT = 4096

--- 判断源基础类型能否转到目标类型；尚未支持或规则未定时返回 nil。
---@async
---@param source? VM.Value
---@param target? VM.Value
---@param strict boolean
---@param seen? table<any, any>
---@param depth? integer
---@param returnSlot? boolean
---@return boolean?
---@return VM.FieldMismatch?
canCast = function (source, target, strict, seen, depth, returnSlot)
    depth = depth or 0
    if depth >= CAST_DEPTH_LIMIT then
        return true
    end
    seen = seen or {}
    if depth == 0 then
        seen.branchSteps = nil
        returnSlot = seen.returnSlot
    end
    if ls.vm.isSpeculative(source) then
        if not strict then return true end
        if not ls.vm.isNilMember(source) then return nil end
        source = nil
    end
    target = ls.vm.speculativeBase(target)
    local sourceType = ls.vm.asType(source)
    local targetType = ls.vm.asType(target)
    local sourceMembers = ls.vm.asUnion(source)
    local targetMembers = ls.vm.asUnion(target)
    if sourceMembers then
        for index = 1, sourceMembers.n do
            local member = sourceMembers[index]
            if basicKind(member, ls.vm.asType(member)) == 'any' then
                return true
            end
        end
        local complete = true
        local weak = not strict and seen.weakUnion
        local checked = false
        for index = 1, sourceMembers.n do
            local item = sourceMembers[index]
            if not strict and sourceMembers.speculative and ls.vm.isSpeculative(item) then
                goto continue
            end
            checked = true
            if not strict and seen.weakNil and basicKind(item, ls.vm.asType(item)) == 'nil' then
                goto continue
            end
            seen.branchSteps = (seen.branchSteps or 0) + 1
            if seen.branchSteps > BRANCH_STEP_LIMIT then return nil end
            local compatible = canCast(item, target, strict, seen, depth + 1, returnSlot)
            if weak and compatible then return true end
            if not weak and compatible == false then return false end
            if compatible == nil then complete = false end
            ::continue::
        end
        if complete then return not checked or not weak end
        return nil
    end
    if targetMembers then
        local complete = true
        local failure
        for index = 1, targetMembers.n do
            seen.branchSteps = (seen.branchSteps or 0) + 1
            if seen.branchSteps > BRANCH_STEP_LIMIT then return nil end
            local compatible, mismatch = canCast(source, targetMembers[index], strict, seen, depth + 1, returnSlot)
            if compatible then
                return true
            end
            if compatible == nil then
                complete = false
            elseif mismatch then
                failure = ls.vm.mergeFieldMismatch(failure, mismatch)
            end
        end
        if not complete then return nil end
        if failure then return false, failure end
        return false
    end

    if targetType?.type == 'truly' and not targetType?.classes and not targetType?.aliases then
        if source == nil or source == false or sourceType?.type == 'nil' then
            return false
        end
        if sourceType?.type == 'boolean' or sourceType?.type == 'unknown'
        or sourceType?.type == 'falsy' then
            return false
        end
        if not sourceType or basicTypes[sourceType.type] or sourceType.type == 'truly'
        or sourceType.classes or sourceType.array or sourceType.tuple
        or sourceType.indexer or sourceType.indexers or sourceType.fields then
            return true
        end
        return nil
    end

    local truthyOrigin = sourceType?.truthyOrigin
    if truthyOrigin and not strict then
        if target == nil or target == false or targetType?.type == 'nil'
        or targetType?.type == 'falsy' or targetType?.type == 'never' then
            return false
        end
        source = ls.vm.typeValue(truthyOrigin)
        sourceType = ls.vm.asType(source)
    end

    local sourceArray, targetArray = sourceType?.array, targetType?.array
    local sourceTuple = sourceType?.tuple
    local sourceIndexer, sourceIndexers = sourceType?.indexer, sourceType?.indexers
    local targetIndexer = targetType?.indexer
    local targetTuple = targetType?.tuple
    local targetClasses = targetType?.classes
    if targetType?.callSignatures then
        local kind = basicKind(source, sourceType)
        if kind ~= 'any' and kind ~= 'never' and kind ~= 'unknown' then
            local callable = sourceType?.callSignatures
            if not callable then
                return false
            end
            local compatible = ls.vm.signatureCanCast(callable, targetType.callSignatures, strict, seen, depth)
            if compatible ~= true then
                return compatible
            end
        end
    elseif sourceType?.callSignatures and ls.vm.isFunctionSignature(target) then
        return ls.vm.signatureCanCast(sourceType.callSignatures, target, strict, seen, depth)
    end
    if (targetIndexer or targetType?.indexers) and targetType and ls.vm.hasNeverFallback(targetType) then
        local named = targetType.fields or {}
        local sourceFields = sourceType?.fields or comparisonFields(source, sourceType, seen, true)
        local fits, mismatch = constructor.closedEntries(
            compareTypes, source, sourceFields, targetType, strict, seen, depth + 1
        )
        if not fits then return false, mismatch end
        if sourceFields then
            return compareRecordFields(source, sourceFields, target, named, strict, false, false, seen, depth)
        end
        local from = basicKind(source, sourceType)
        if from and from ~= 'table' and from ~= 'any' and from ~= 'unknown' and from ~= 'never' then
            return false
        end
        return nil
    end
    if (targetIndexer or targetType?.indexers) and type(source) == 'table'
    and getmetatable(source) == nil then
        if not targetType then
            return nil
        end
        local fits, mismatch = constructor.entries(compareTypes, source, targetType, strict, seen, depth + 1)
        local required = targetType.fields
        if fits == false or not required then return fits, mismatch end
        local fields = comparisonFields(source, nil, seen, true)
        if not fields then return nil end
        local named, fieldMismatch = compareRecordFields(
            source, fields, target, required, strict, false, false, seen, depth
        )
        if named == false or fits == true then return named, fieldMismatch end
        return nil
    end
    if sourceArray and targetArray then
        local items = sourceType?.appended
        if not items or strict then
            return compareTypes(sourceArray[1], targetArray[1], strict, seen, depth + 1)
        end
        local building, weak = seen.appended, seen.weakUnion
        seen.appended = true
        local result, mismatch = compareTypes(sourceArray[1], targetArray[1], false, seen, depth + 1)
        if result == false and returnSlot and not weak then
            seen.weakUnion = true
            result = nil
            for i = 1, items.n do
                if compareTypes(items[i], targetArray[1], false, seen, depth + 1) == false then
                    result = false
                    break
                end
            end
            if result == nil then mismatch = nil end
        end
        seen.appended, seen.weakUnion = building, weak
        return result, mismatch
    end
    if (sourceArray or sourceTuple) and targetIndexer then
        local keyCompatible = canCast(integerType, targetIndexer[1], strict)
        if keyCompatible == false then
            return false
        end
        local values = sourceArray or sourceTuple
        if not values then
            return nil
        end
        local complete = keyCompatible == true
        for index = 1, values.n do
            local valueCompatible = compareTypes(values[index], targetIndexer[2], strict, seen, depth + 1)
            if valueCompatible == false then
                return false
            end
            if valueCompatible ~= true then
                complete = false
            end
        end
        if complete then
            return true
        end
        return nil
    end
    if targetTuple then
        local from = basicKind(source, sourceType)
        if from == 'any' or from == 'unknown' or from == 'never' then
            return true
        end
        if sourceType and sourceType.type ~= 'table' and not sourceType.classes then
            return false
        end
        if not sourceType and (type(source) ~= 'table' or getmetatable(source) ~= nil) then
            return false
        end
        local complete = true
        if targetType and targetType.declaredContainer and not targetTuple.variadic then
            local fits, mismatch = constructor.tupleKeys(source, sourceType, targetType, seen)
            if not fits then return false, mismatch end
            local names = targetType.fields
            if names then
                local fields = comparisonFields(source, sourceType, seen, true)
                if fields then
                    local ok, detail = compareRecordFields(
                        source, fields, target, names, strict, false, false, seen, depth, returnSlot
                    )
                    if ok == false then return false, detail end
                    if not ok then complete = false end
                else
                    complete = false
                end
            end
        end
        for index = 1, targetTuple.n do
            local value, known = tupleSourceSlot(source, sourceType, index)
            if not known then
                complete = false
            else
                local compatible, mismatch = constructor.field(
                    compareTypes, source, index, value, targetTuple[index], strict, seen, depth + 1
                )
                if compatible == false then
                    return false, mismatch
                end
                if compatible ~= true then
                    complete = false
                end
            end
        end
        if complete then
            return true
        end
        return nil
    end
    if targetType and targetClasses then
        local from = basicKind(source, sourceType)
        if from == 'any' or from == 'unknown' or from == 'never' then
            return true
        end
        if targetType.refinement and sourceType?.classes then
            local fits, mismatch = compareTypes(source, targetType.refinement, strict, seen, depth + 1)
            if fits ~= true then return fits, mismatch end
        end
        if sourceType?.classIntersection and not targetType.classIntersection then
            for _, member in ipairs(sourceType.classIntersection) do
                if ls.vm.sameTypeMember(member, targetType) then return true end
            end
        end
        if targetType.classIntersection and sourceType?.classes then
            local complete = true
            for _, member in ipairs(targetType.classIntersection) do
                local fits, mismatch = compareTypes(source, member, strict, seen, depth + 1)
                if fits == false then return false, mismatch end
                if fits == nil then complete = false end
            end
            if complete then return true end
            return nil
        end
        if from and from ~= 'table' then
            return from == 'userdata' and not strict and ls.vm.primitiveBase(targetType) == 'userdata'
        end
        local tableClass = ls.vm.primitiveBase(targetType) == 'table'
        if  tableClass and not strict and from == 'table' and sourceType
        and not sourceType.fields and not sourceArray and not sourceTuple
        and not sourceIndexer and not sourceIndexers and not sourceType.fallback then
            return true
        end
        local constructing = seen.constructing?[source] == true
                          or not strict and seen.appended and sourceType?.inferredFields == 'append'
        local shape = ls.vm.classAttribute(targetType, 'shape')
        if sourceArray and not shape then
            local element, found, status = ls.vm.classArrayElement(targetType)
            if status == 'missing' then return false end
            if found and compareTypes(sourceArray[1], element, strict, seen, depth + 1) == false then
                return false
            end
        end
        local base = not shape and sourceType?.classes and ls.vm.classBase(sourceType, targetType)
        local constructingShape = constructing and sourceType?.classes and not base and not shape
            and tableClass and ls.vm.classAttribute(sourceType, 'shape')
        if constructingShape then
            shape = true
        elseif (returnSlot or seen.structuralClasses) and not strict and not constructing
        and not shape and not base and tableClass then
            shape = from == 'table'
                 or sourceType?.classes and ls.vm.classAttribute(sourceType, 'shape')
        end
        if not shape then
            if sourceType?.classes then
                if not base then
                    return false
                end
                local a, b = base.arguments, targetType.arguments
                if a and b then
                    if a.n ~= b.n then
                        return false
                    end
                    for i = 1, a.n do
                        if compareTypes(a[i], b[i], true, seen, depth + 1) == false
                        and compareTypes(b[i], a[i], true, seen, depth + 1) == false then
                            return false
                        end
                    end
                end
                if ls.vm.sameTypeMember(sourceType, targetType) or not tableClass then
                    return true
                end
            elseif not constructing or not tableClass then
                return false
            end
        end
        local extra
        if constructing and not strict and type(source) == 'table' then
            extra = constructor.classEntries(compareTypes, source, targetType, seen, depth + 1)
        end
        local targetFields = comparisonFields(target, targetType, seen)
        if not targetFields then
            if extra then return false, extra end
            return nil
        end
        local required = (shape or base) and targetFields or nil
        local sourceFields = comparisonFields(source, sourceType, seen, true, required, not not base)
        if not sourceFields then
            if base then return nil end
            if from ~= 'table' then return false end
            if not strict and shape and seen.structuralClasses ~= nil then
                if missesRequiredFieldDueToDynamicStringKey(source, targetFields)
                or missesRequiredFieldDueToIndexKeyDomain(sourceType, targetFields) then
                    return false
                end
            end
            return nil
        end
        local sourceClasses = sourceType?.classes
        local partialClass = constructing == true and (not sourceClasses or constructingShape == true) and not sourceArray
                             and not sourceTuple and not sourceIndexer and not sourceIndexers
        local emptyClassValue = false
        if sourceType then
            emptyClassValue = sourceType.type == 'table'
                and sourceType.fields ~= nil
                and #sourceType.fields == 0
                and not sourceType.array
                and not sourceType.tuple
                and not sourceType.indexer
                and not sourceType.indexers
        elseif type(source) == 'table' and getmetatable(source) == nil then
            emptyClassValue = next(source) == nil
        end
        local fits, mismatch = compareRecordFields(
            source, sourceFields, target, targetFields, strict, partialClass, emptyClassValue, seen, depth, returnSlot,
            base and sourceType or nil
        )
        if fits ~= false and extra then return false, extra end
        return fits, mismatch
    end
    if sourceIndexer and targetIndexer then
        local sourceKey, sourceReady = ls.vm.expandAliases(sourceIndexer[1])
        local targetKey, targetReady = ls.vm.expandAliases(targetIndexer[1])
        if sourceReady and targetReady and sameSlot(sourceKey, targetKey) then
            local compatible, mismatch = compareTypes(sourceIndexer[2], targetIndexer[2], strict, seen, depth + 1)
            if compatible == false or not targetType?.fields then
                return compatible, mismatch
            end
            if not sourceType?.fields then return nil end
            local fields, fieldMismatch = compareRecordFields(
                source, sourceType.fields, target, targetType.fields, strict, false, false, seen, depth
            )
            if fields == false or compatible == true then return fields, fieldMismatch end
            return nil
        end
    end
    if targetType?.fields then
        if (targetIndexer or targetType.indexers) and ls.vm.sameTypeMember(source, target) then
            return true
        end
        local targetFields = recordFields(target, targetType)
        if not targetFields then
            return nil
        end
        local sourceFields = comparisonFields(source, sourceType, seen, true, targetFields)
        if not sourceFields then
            local from = basicKind(source, sourceType)
            if from == 'any' or from == 'unknown' or from == 'never' then
                return true
            end
            if from and from ~= 'table' then
                return false
            end
            if missesRequiredFieldDueToDynamicStringKey(source, targetFields)
            or missesRequiredFieldDueToIndexKeyDomain(sourceType, targetFields) then
                return false
            end
            return nil
        end
        return compareRecordFields(source, sourceFields, target, targetFields, strict, false, false, seen, depth)
    end
    local from, to = basicKind(source, sourceType), basicKind(target, targetType)
    if targetType and targetArray then
        if from == 'any' or from == 'never' then
            return true
        end
        if from and basicTypes[from] and from ~= 'table' and from ~= 'unknown' then
            return false
        end
        local values, count
        if sourceType?.classes then
            local element, found, status = ls.vm.classArrayElement(sourceType)
            if status == 'missing' then return false end
            if not found then return nil end
            return compareTypes(element, targetArray[1], strict, seen, depth + 1)
        elseif sourceTuple then
            values, count = sourceTuple, sourceTuple.n
        elseif sourceIndexer or sourceIndexers then
            values, count = {}, 0
            local fields = sourceIndexers
            if not fields then
                local indexer = assert(sourceIndexer)
                fields = {
                    { key = indexer[1], value = indexer[2] },
                }
            end
            for _, field in ipairs(fields) do
                if not field.key then
                    return nil
                end
                if type(field.key) == 'number' and (field.key < 1 or not math.tointeger(field.key)) then
                    goto continue
                end
                local keyCanBeInteger = ls.vm.canCast(integerType, field.key)
                local integerCanBeKey = ls.vm.canCast(field.key, integerType)
                if keyCanBeInteger == nil or integerCanBeKey == nil then
                    return nil
                end
                if keyCanBeInteger or integerCanBeKey then
                    count = count + 1
                    values[count] = field.value
                end
                ::continue::
            end
            if count == 0 then return false end
        elseif sourceType then
            if sourceType.inferredFields == 'open' then return nil end
            if sourceType.fields then return #sourceType.fields == 0 end
            return nil
        elseif type(source) == 'table' and getmetatable(source) == nil then
            return constructor.entries(compareTypes, source, targetType, strict, seen, depth + 1)
        end
        if values then
            local complete = true
            for index = 1, count do
                local compatible = compareTypes(values[index], targetArray[1], strict, seen, depth + 1)
                if compatible == false then
                    return false
                end
                if compatible ~= true then
                    complete = false
                end
            end
            if complete then
                return true
            end
            return nil
        end
        return nil
    end
    if not from and sourceType?.classes then
        from = ls.vm.primitiveBase(sourceType)
        if from == 'userdata' and targetIndexer and ls.vm.asType(targetIndexer[1])?.type == 'integer' then
            local item, found = ls.vm.classArrayElement(sourceType)
            if not found then return false end
            return compareTypes(item, targetIndexer[2], strict, seen, depth + 1)
        end
        if from == 'table' then
            if seen.matchGeneric and ls.vm.isFunctionSignature(target) then return false end
            if not basicTypes[to] or not strict and to == 'function' then return nil end
            return to == 'table' or to == 'any' or to == 'unknown'
        end
    end
    if not from or not to then
        return nil
    end
    if from == 'never' then
        return true
    end
    if to == 'never' then
        return false
    end
    if from == 'any' or to == 'any' then
        return true
    end
    if from == 'unknown' or to == 'unknown' then
        return from ~= 'nil' and to ~= 'nil'
    end
    if from == 'function' and to == 'function' then
        if ls.vm.isFunctionSignature(source) and ls.vm.isFunctionSignature(target) then
            return ls.vm.signatureCanCast(source, target, strict, seen, depth)
        end
        return true
    end
    if not targetType then
        return not sourceType and source == target
    end
    if to == 'integer' and type(source) == 'number' then
        return math.tointeger(source) ~= nil
    end
    if not strict and to == 'integer' and (from == 'number' or from == 'float') then
        return not seen.strictInteger
    end
    if not strict and to == 'imaginary' and (from == 'integer' or from == 'float' or from == 'number') then
        return true
    end
    if to == 'cdata' and from == 'imaginary' then
        return true
    end
    return from == to or (to == 'number' and (from == 'integer' or from == 'float'))
end

---@async
---@param source? VM.Value
---@param target? VM.Value
---@param strict boolean
---@param seen? table<any, any>
---@param depth? integer
---@return boolean?
---@return VM.FieldMismatch?
compareTypes = function (source, target, strict, seen, depth)
    if depth and depth >= CAST_DEPTH_LIMIT then
        return true
    end
    local from, sourceComplete = ls.vm.expandAliases(source)
    local to, targetComplete = ls.vm.expandAliases(target)
    if not sourceComplete or not targetComplete then
        return nil
    end
    if not depth and seen?.overloadCasts and ls.vm.asType(from)?.classes and ls.vm.asType(to)?.classes then
        local results = childMap(childMap(seen.overloadCasts, strict), comparisonKey(from, seen))
        local key = comparisonKey(to, seen)
        local cached = results[key]
        if cached and ls.vm.sameTypeMember(from, cached.source) and ls.vm.sameTypeMember(to, cached.target) then
            return cached.compatible, cached.mismatch
        end
        local compatible, mismatch = canCast(from, to, strict, seen)
        if compatible ~= nil then
            results[key] = { source = from, target = to, compatible = compatible, mismatch = mismatch }
        end
        return compatible, mismatch
    end
    if not depth or depth == 0 or rawequal(from, source) and rawequal(to, target) then
        return canCast(from, to, strict, seen, depth)
    end
    seen = seen or {}
    seen.branchSteps = (seen.branchSteps or 0) + 1
    if seen.branchSteps > BRANCH_STEP_LIMIT then return nil end
    ---@type { source?: VM.Value, target?: VM.Value, strict: boolean }[]
    local active = seen.aliasPairs
    if not active then
        active = {}
        seen.aliasPairs = active
    end
    for _, pair in ipairs(active) do
        if pair.strict == strict and sameSlot(source, pair.source) and sameSlot(target, pair.target) then
            return true
        end
    end
    active[#active+1] = { source = source, target = target, strict = strict }
    local result, mismatch = canCast(from, to, strict, seen, depth)
    active[#active] = nil
    return result, mismatch
end

--- 判断源类型能否转到目标类型，必要时展开别名。
---@async
---@param source? VM.Value
---@param target? VM.Value
---@param seen? table<any, any>
---@param depth? integer
---@return boolean?
function ls.vm.canCast(source, target, seen, depth)
    return compareTypes(source, target, false, seen, depth)
end

--- 按类型包含关系判断源类型，必要时展开别名。
---@async
---@param source? VM.Value
---@param target? VM.Value
---@param seen? table<any, any>
---@param depth? integer
---@return boolean?
function ls.vm.isSubtype(source, target, seen, depth)
    return compareTypes(source, target, true, seen, depth)
end

--- 按表达式区分表构造式与已有值的类型检查。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param value? VM.Value
---@param target? VM.Value
---@param comparisons? table<any, any>
---@return boolean?
---@return VM.FieldMismatch?
function ls.vm.canAssign(vm, uri, node, value, target, comparisons)
    local ast = vm.files[uri]
    if not ast then
        return nil
    end
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    if type(value) == 'table' and not ls.vm.isFunctionSignature(value) and not ls.vm.isSpeculative(value) then
        local expected = ls.vm.asType(target)?.aliases and ls.vm.expandAliases(target) or target
        if ls.vm.asType(expected)?.type == 'function' or ls.vm.isFunctionSignature(expected) then
            local callable = ls.vm.resolveCallSite(vm, uri, node, value)
            if callable then return compareTypes(callable, expected, false, comparisons) end
        end
    end
    local base, kept = constructor.literalSource(vm, uri, ast, node, value)
    if base and constructor.acceptsLiteral(target, base) then
        if kept == nil then return true end
        value = kept
    end
    local literal, written, fallback
    if ast.kind[node] == 'table' and type(value) == 'table' then
        literal = value
    elseif ast.kind[node] == 'binary' and type(value) == 'table' then
        fallback = constructor.fallbackTable(vm, uri, ast, node, value)
        if fallback then literal = value end
    elseif comparisons and type(value) == 'table'
    and (ast.kind[node] == 'read' or ast.kind[node] == 'field' or ls.vm.isCall(ast.kind[node])) then
        local fields, writes, constructing = constructor.localTable(vm, uri, node, value, target, comparisons)
        if constructing then
            literal, written = fields, writes
        elseif fields then
            value = fields
        end
    end
    if literal then
        return compareTypes(literal, target, false, {
            constructing = { [fallback or literal] = true },
            localTable = written and literal,
            initialTable = written and value,
            written = written,
            sources = vm.tableSources,
            ast = ast,
            vm = vm,
            uri = uri,
            returnSlot = comparisons?.returnSlot,
            strictInteger = comparisons?.strictInteger,
            structuralClasses = comparisons?.structuralClasses,
            weakUnion = comparisons?.weakUnion,
            weakNil = comparisons?.weakNil,
        })
    end
    local boundClass, origin = constructor.assignmentClass(vm, uri, node, value)
    if ast.kind[node] == 'read' and ls.vm.asType(target)?.classes and type(value) == 'table' then
        if ls.vm.sharedGlobalName(assert(vm:getBindings(uri)), ast, node) then
            local source, class = vm:getClassTypeDeclaration(uri, node)
            if source and class then
                value = ls.vm.evaluateNamedType(vm, source, vm.files[source].data[class]) or value
            end
        end
    end
    if  origin and ast.kind[node] == 'read' and origin.uri == uri
    and vm.fileDeclarations[uri]?['meta:file'] and not ast.first[origin.node]
    and not vm.graphs[uri]?.implicitMethodReads[node]
    and constructor.acceptsPlainTable(target) then
        return true
    end
    return compareTypes(boundClass or value, target, false, comparisons)
end
