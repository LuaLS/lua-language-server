local guide = require 'parser.guide'
local globalSource = require 'vm.global-source'
local globalBinding = require 'vm.global-binding'
local fieldKey = require 'vm.field-key'
local appendFlow = require 'vm.flow-append'
local fieldReceiver = require 'vm.field-receiver'
local classField = require 'vm.class-field'
local evaluateFieldKeyUnion = fieldKey.evaluateUnion
local evaluateFieldKey = fieldKey.evaluate
local matchesDynamicField = fieldKey.matchesDynamicField
local isDynamicFieldKey = fieldKey.isDynamicFieldKey
local evaluateClassField = classField.evaluateClassField
local classFieldNames = classField.classFieldNames
local getClassFieldValues = classField.getClassFieldValues

---@class VM
local M = Class 'VM'

---@async
---@param abstract VM.Type
---@param key? VM.Value
---@param queryStatus? boolean
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
local function evaluateIndexTableField(abstract, key, queryStatus)
    local union = ls.vm.asUnion(key)
    if union then
        return evaluateFieldKeyUnion(union, queryStatus, function (member) ---@async
            return evaluateIndexTableField(abstract, member, queryStatus)
        end)
    end
    if key == nil then return nil, not queryStatus, 'missing' end
    if isDynamicFieldKey(key) or ls.vm.asType(key)?.classes then
        local fields = abstract.indexers or {}
        if abstract.indexer then
            fields = { { key = abstract.indexer[1], value = abstract.indexer[2] } }
        end
        local values = ls.vm.createUnion()
        local found = false
        for _, field in ipairs(fields) do
            local matched = matchesDynamicField(key, field.key)
            if matched == nil then
                return nil, false, 'unknown'
            end
            if matched then
                if field.ambiguous then return nil, false, 'found' end
                found = true
                values:add(field.value)
            end
        end
        if found then
            return values:result(), not queryStatus, 'found'
        end
        return nil, not queryStatus, 'missing'
    end
    if type(key) ~= 'string' and type(key) ~= 'number' and type(key) ~= 'boolean' then
        return nil, false, 'unknown'
    end
    assert(key ~= nil)
    local value, complete, found, _, field = ls.vm.findIndexField(abstract, key)
    if field?.ambiguous then return nil, false, 'found' end
    if not complete then
        return nil, false, 'unknown'
    end
    if not found then
        return nil, not queryStatus, 'missing'
    end
    return value, not queryStatus, 'found'
end

---@param slots VM.ValuePack
---@param key? VM.Value
---@param queryStatus? boolean
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
local function evaluateTupleField(slots, key, queryStatus)
    local union = ls.vm.asUnion(key)
    if union then
        return evaluateFieldKeyUnion(union, queryStatus, function (member)
            return evaluateTupleField(slots, member, queryStatus)
        end)
    end
    if type(key) == 'number' then
        local index = math.tointeger(key)
        if index and index >= 1 then
            if index <= slots.n then return slots[index], not queryStatus, 'found' end
            if slots.variadic and slots.parameters then return slots[slots.n], not queryStatus, 'found' end
        end
        return nil, not queryStatus, 'missing'
    end
    local keyType = ls.vm.asType(key)?.type
    if  keyType == 'integer'
    or  keyType == 'number'
    or  keyType == 'float'
    or  keyType == 'any'
    or  keyType == 'unknown'
    or  keyType == 'truly' then
        if slots.n == 0 then
            return nil, not queryStatus, 'missing'
        end
        local values = ls.vm.createUnion()
        for index = 1, slots.n do
            values:add(slots[index])
        end
        return values:result(), not queryStatus, 'found'
    end
    if key == nil or keyType == 'never' then
        return nil, false, 'unknown'
    end
    return nil, not queryStatus, 'missing'
end

---@async
---@param array VM.ValuePack
---@param key? VM.Value
---@param queryStatus? boolean
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
local function evaluateArrayField(array, key, queryStatus)
    local union = ls.vm.asUnion(key)
    if union then
        return evaluateFieldKeyUnion(union, queryStatus, function (member) ---@async
            return evaluateArrayField(array, member, queryStatus)
        end)
    end
    local matched = fieldKey.arrayIndex(key)
    if matched then return array[1], not queryStatus, 'found' end
    if matched == false then return nil, not queryStatus, 'missing' end
    return nil, false, 'unknown'
end

--- 取具名记录字段的读值，可选键缺省时包含空值。
---@param field VM.RecordField
---@return VM.Value?
function ls.vm.recordFieldValue(field)
    if not field.optional then
        return field.value
    end
    local values = ls.vm.createUnion()
    values:add(field.value)
    values:add(nil)
    return values:result()
end

--- 查询记录的精确字段与匹配的动态键。
---@async
---@param fields VM.RecordField[]
---@param key? VM.Value
---@param queryStatus? boolean
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
local function evaluateRecordField(fields, key, queryStatus)
    local union = ls.vm.asUnion(key)
    if union then
        return evaluateFieldKeyUnion(union, queryStatus, function (member) ---@async
            return evaluateRecordField(fields, member, queryStatus)
        end)
    end
    if isDynamicFieldKey(key) then
        assert(key ~= nil)
        local values = ls.vm.createUnion()
        local found = false
        for _, field in ipairs(fields) do
            local matched = matchesDynamicField(key, field.name)
            if matched == nil then
                return nil, false, 'unknown'
            end
            if matched then
                if field.ambiguous then return nil, false, 'found' end
                found = true
                if not queryStatus then
                    values:add(field.value)
                    if field.optional then
                        values:add(nil)
                    end
                end
            end
        end
        if found then
            return values:result(), not queryStatus, 'found'
        end
        return nil, not queryStatus, 'missing'
    end
    if type(key) ~= 'string' and type(key) ~= 'number' then
        return nil, true, 'missing'
    end
    for _, field in ipairs(fields) do
        if field.name == key then
            if queryStatus or field.ambiguous then
                return nil, false, 'found'
            end
            return ls.vm.recordFieldValue(field), true, 'found'
        end
    end
    return nil, true, 'missing'
end

---@async
---@param tuple VM.ValuePack
---@param fields VM.RecordField[]
---@param key? VM.Value
---@param queryStatus? boolean
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
local function evaluateTupleRecordField(tuple, fields, key, queryStatus)
    local union = ls.vm.asUnion(key)
    if union then
        return evaluateFieldKeyUnion(union, queryStatus, function (member) ---@async
            return evaluateTupleRecordField(tuple, fields, member, queryStatus)
        end)
    end
    local tupleValue, tupleComplete, tupleStatus = evaluateTupleField(tuple, key, queryStatus)
    local recordValue, recordComplete, recordStatus = evaluateRecordField(fields, key, queryStatus)
    if tupleStatus == 'unknown' or recordStatus == 'unknown'
    or not queryStatus and (not tupleComplete or not recordComplete) then
        return nil, false, 'unknown'
    end
    if tupleStatus == 'missing' and recordStatus == 'missing' then
        return nil, not queryStatus, 'missing'
    end
    if queryStatus then
        return nil, false, 'found'
    end
    local values = ls.vm.createUnion()
    if tupleStatus == 'found' then
        values:add(tupleValue)
    end
    if recordStatus == 'found' then
        values:add(recordValue)
    end
    return values:result(), true, 'found'
end

---@async
---@param abstract VM.Type
---@param fields VM.RecordField[]
---@param key? VM.Value
---@param queryStatus? boolean
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
local function evaluateIndexRecordField(abstract, fields, key, queryStatus)
    local recordValue, recordComplete, recordStatus = evaluateRecordField(fields, key, queryStatus)
    local indexValue, indexComplete, indexStatus = evaluateIndexTableField(abstract, key, queryStatus)
    if indexStatus == 'unknown' or recordStatus == 'unknown'
    or not queryStatus and (not indexComplete or not recordComplete) then
        return nil, false, 'unknown'
    end
    if indexStatus == 'missing' and recordStatus == 'missing' then
        return nil, not queryStatus, 'missing'
    end
    if queryStatus then
        return nil, false, 'found'
    end
    local values = ls.vm.createUnion()
    if indexStatus == 'found' then
        values:add(indexValue)
    end
    if recordStatus == 'found' then
        values:add(recordValue)
    end
    return values:result(), true, 'found'
end

--- 按类型的声明、索引和类扩展查找字段。
---@async
---@param vm VM
---@param abstract VM.Type
---@param key? VM.Value
---@param queryStatus? boolean
---@param uri? Uri
---@param node? integer
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
local function evaluateAbstractField(vm, abstract, key, queryStatus, uri, node)
    if abstract.fallback then
        return ls.vm.readFallback(vm, uri, abstract, key)
    end
    local record = abstract.refinement or abstract.exportRecord
    if record then
        local union = ls.vm.asUnion(key)
        if union then
            return evaluateFieldKeyUnion(union, queryStatus, function (member) ---@async
                return evaluateAbstractField(vm, abstract, member, queryStatus, uri)
            end)
        end
        if record.indexers and type(key) ~= 'string' then
            local value, complete, status = evaluateIndexTableField(record, key, queryStatus)
            if status == 'found' then
                return value, complete, status
            end
        end
        if type(key) == 'number' and record.tuple then
            return evaluateTupleField(record.tuple, key, queryStatus)
        end
        if type(key) == 'string' and record.fields then
            local value, complete, status = evaluateRecordField(record.fields, key, queryStatus)
            if status == 'found' then
                return value, complete, status
            end
        end
    end
    if abstract.tuple and abstract.fields then
        return evaluateTupleRecordField(abstract.tuple, abstract.fields, key, queryStatus)
    end
    if abstract.array then
        return evaluateArrayField(abstract.array, key, queryStatus)
    end
    if abstract.indexer or abstract.indexers then
        if abstract.fields then
            return evaluateIndexRecordField(abstract, abstract.fields, key, queryStatus)
        end
        return evaluateIndexTableField(abstract, key, queryStatus)
    end
    if abstract.tuple then
        return evaluateTupleField(abstract.tuple, key, queryStatus)
    end
    if abstract.fields then
        local value, complete, status = evaluateRecordField(abstract.fields, key, queryStatus)
        if status == 'missing' and abstract.inferredFields == 'open' then
            return ls.vm.typeValue('any'), true, 'unknown'
        end
        if status == 'missing' and abstract.inferredFields == 'append' then
            return nil, false, 'unknown'
        end
        return value, complete, status
    end
    local classes = fieldReceiver.classes(vm, uri, abstract)
    if classes then
        local options
        if abstract.prototype then
            options = { prototype = true }
        elseif node and abstract.globalClass and abstract.globalClass.uri == uri then
            options = { globalClass = abstract.globalClass.node }
        end
        return evaluateClassField(vm, classes, key, queryStatus, abstract.arguments, options, uri, node)
    end
    return nil, false, 'unknown'
end

--- 查询值的类型字段并保留推测标记。
---@async
---@param vm VM
---@param uri? Uri
---@param base? VM.Value
---@param key? VM.Value
---@param queryStatus? boolean
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
local function evaluateValueField(vm, uri, base, key, queryStatus)
    local abstract = ls.vm.asType(base)
    if abstract then
        local value, complete, status = evaluateAbstractField(vm, abstract, key, queryStatus, uri)
        if not queryStatus and complete and status == 'found' and ls.vm.isSpeculative(abstract) then
            return ls.vm.speculate(value), true, status
        end
        return value, complete, status
    end
    local classes = classField.basicTypeClasses(vm, uri, base)
    if classes then
        return evaluateClassField(vm, classes, key, queryStatus)
    end
    return nil, false, 'unknown'
end

---@async
---@param abstract VM.Type
---@param key? VM.Value
---@return VM.Value?
---@return 'element'|'field'|nil
local function declaredEntry(abstract, key)
    if key == nil then return nil, nil end
    local union = ls.vm.asUnion(key)
    if union then
        local expected, direction
        for index = 1, union.n do
            local value, mode = declaredEntry(abstract, union[index])
            if not mode or index > 1 and (direction ~= mode or not ls.vm.sameTypeMember(value, expected)) then
                return nil, nil
            end
            expected, direction = value, mode
        end
        return expected, direction
    end
    local kind = ls.vm.asType(key)?.type
    if kind == 'any' or kind == 'unknown' or kind == 'never' then
        return nil, nil
    end
    if abstract.tuple and abstract.declaredContainer and type(key) == 'number' then
        local value, known, status = evaluateTupleField(abstract.tuple, key, false)
        if known and status == 'found' then return value, 'field' end
    end
    local array = abstract.array
    if array then
        if not fieldKey.arrayIndex(key, true) then return nil, nil end
        return array[1], 'element'
    end
    if abstract.fields then
        if kind == 'string' then return nil, nil end
        local value, known, status = evaluateRecordField(abstract.fields, key, false)
        if known and status == 'found' then return value, 'field' end
    end
    if abstract.indexer or abstract.indexers then
        if kind and ls.vm.hasNeverFallback(abstract) then return nil, nil end
        local value, known, found = ls.vm.findIndexField(abstract, key)
        if known and found then return value, 'element' end
    end
    return nil, nil
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver integer
---@return Uri?
---@return integer?
local function writeClass(vm, uri, ast, receiver)
    local source, class = vm:getClassTypeDeclaration(uri, receiver)
    if class then return source, class end
    local graph = assert(vm:getBindings(uri))
    local node = receiver
    while ast.kind[node] == 'read' and graph.definitions[node] do
        local binding = graph.definitions[node]
        if graph.parameters[binding] or graph.reassignedLocals[binding] or graph.capturedWrites[binding]
        or graph.castTargets[binding] or graph.declaredTypes[binding] then return nil end
        if graph.classTypes[binding] then return uri, graph.classTypes[binding] end
        local init = graph.declaredInitializers[binding]
        if type(init) ~= 'number' then return nil end
        while ast.kind[init] == 'paren' do init = ast.first[init] end
        node = init
    end
    local name = ls.vm.sharedGlobalName(graph, ast, node)
    if not name and (ast.kind[node] == 'field' or ast.kind[node] == 'index') then
        local root = ast.first[node]
        local key = root and ls.vm.getFixedFieldKey(ast, root)
        if type(key) == 'string' and root and globalBinding.isSharedEnvironment(vm, uri, root) then
            name = key
        end
    end
    if not name or graph.environmentCastNames[name] then return nil end
    if node == receiver and not vm:getDeclarations('field-write:' .. name) then return nil end
    local origin, target = globalSource.soleRoot(vm, uri, name)
    if not origin or not target then return nil end
    local owner = assert(vm:getBindings(origin))
    local declared = owner.classTypes[target]
    local field = owner.fieldWritesByNode[target]
    if not declared or owner.declaredTypes[target] or field?.loop or field?.declaredType then return nil end
    local write = owner.globalWrites?[target] or field
    if not write or write.conditional or origin == uri and write.finish > guide.getRange(ast, node)
    or vm.files[origin].kind[write.initializer] ~= 'table' then return nil end
    return origin, declared
end

--- 查询写入约束，并区分明确声明的具名字段与可删除的索引条目。
---@async
---@param vm VM
---@param uri Uri
---@param nodeId integer
---@param declarationOnly? boolean
---@param onBroadIndex? fun()
---@return VM.Value? value
---@return boolean complete
---@return 'readonly'|'field'|'set'|'element'|nil direction
---@return boolean? named
local function fieldWriteTarget(vm, uri, nodeId, declarationOnly, onBroadIndex)
    return vm:withEvaluation(function (context) ---@async
        local ast = assert(vm.files[uri])
        local receiver = ast.first[nodeId]
        local base, complete
        if receiver then
            local field = fieldKey.sharedReceiverKey(vm, uri, ast, receiver)
            base, complete = ls.vm.evaluateFieldReceiver(context, uri, receiver, field)
        else
            local graph = assert(vm:getNodeGraph(uri, nodeId))
            local binding = graph.environmentBindings[nodeId]
            if binding and binding ~= ast.environment
            and (graph.declaredTypes[binding] or graph.parameters[binding]) then
                base, complete = ls.vm.evaluateDeclaration(context, uri, binding)
            else
                base, complete = ls.vm.evaluateReadEnvironment(context, uri, nodeId)
            end
        end
        if not complete or ls.vm.isSpeculative(base) then return nil, false end
        local key = ast.data[nodeId]
        local abstract = ls.vm.asType(ls.vm.expandAliases(base))
        if receiver then
            key, complete = evaluateFieldKey(context, uri, ast, receiver)
            if not complete then return nil, false end
            local source, class = writeClass(vm, uri, ast, receiver)
            if source and class then
                abstract = ls.vm.asType(ls.vm.evaluateType(vm, source, class))
            end
        end
        if abstract?.classes then
            local blocked, directional, getter, element, named
            local value, known, status = evaluateClassField(vm, abstract.classes, key, false, abstract.arguments, {
                source = 'declarations',
                writing = true,
                onBroadIndex = onBroadIndex,
                onRequired = function ()
                    named = type(key) == 'string'
                end,
                onDirection = function (direction)
                    if direction == 'element' then
                        element = true
                        return
                    end
                    if direction == 'get' then
                        getter = true
                        return
                    end
                    directional = true
                    if direction == 'readonly' then
                        blocked = true
                    end
                end,
            })
            if blocked or (getter or directional) and status == 'missing' then
                return nil, false, 'readonly'
            end
            local refined = abstract.refinement?.fields
            if not directional and refined then
                local expected, ready, match = evaluateRecordField(refined, key)
                if match == 'found' then return expected, ready, 'field', type(key) == 'string' end
            end
            if status == 'found' then
                return value, known, directional and 'set' or element and 'element' or 'field', named
            end
            if declarationOnly and status ~= 'missing' then return nil, false end
        end
        local literal = abstract and ls.vm.declaredTableLiteral(context, uri, ast, receiver, abstract)
        local origin = type(base) == 'table' and vm.tableSources[literal or abstract or base]
        local declared = origin and origin.fieldTypes?[key]
        if origin and declared then
            local expected, ready = ls.vm.evaluateType(vm, origin.uri, declared)
            return expected, ready, 'field'
        end
        if abstract and not abstract.classes and not abstract.inferredFields
        and (abstract.declaredContainer or abstract.typeSources or ls.vm.hasNeverFallback(abstract)) then
            local expected, direction = declaredEntry(abstract, key)
            if direction then
                local required = direction == 'field' and (type(key) == 'string' or abstract.tuple ~= nil)
                return expected, true, direction, required
            end
        end
        if declarationOnly then return nil, type(origin) == 'table' or abstract?.classes ~= nil end
        local expected, known = ls.vm.evaluateTypeField(vm, base, key, uri)
        return expected, known
    end)
end

--- 区分精确类构造式中的未知键和匹配宽泛索引的键。
---@async
---@param vm VM
---@param target VM.Type
---@param key VM.Value
---@return VM.Value? expected
---@return VM.FieldStatus status
function ls.vm.constructorClassIndex(vm, target, key)
    local classes = target.classes
    if not classes then return nil, 'unknown' end
    local indexed = false
    local value, complete, status = evaluateClassField(vm, classes, key, false, target.arguments, {
        source = 'declarations',
        writing = true,
        onBroadIndex = function () indexed = true end,
        onDirection = function (direction)
            if direction == 'element' then indexed = true end
        end,
    })
    if status == 'unknown' then return nil, vm:getDeclaredClassFieldStatus(target, key) end
    if complete and indexed then return value, status end
    return nil, status
end

--- 查询字段写入目标的声明类型。
---@async
---@param vm VM
---@param uri Uri
---@param nodeId integer
---@return VM.Value? value
---@return boolean complete
---@return 'readonly'|'field'|'set'|'element'|nil direction
function ls.vm.getFieldExpectedValue(vm, uri, nodeId)
    local value, known, direction = fieldWriteTarget(vm, uri, nodeId, false)
    return value, known, direction
end

--- 只查询回调赋值目标的声明，区分无声明的表和未完成求值的目标。
---@async
---@param vm VM
---@param uri Uri
---@param nodeId integer
---@return VM.Value? value
---@return boolean complete
---@return 'readonly'|'field'|'set'|'element'|nil direction
function ls.vm.callbackFieldDeclaration(vm, uri, nodeId)
    local value, known, direction = fieldWriteTarget(vm, uri, nodeId, true)
    return value, known, direction
end

--- 查询类型值中的静态字段类型。
---@async
---@param vm VM
---@param base? VM.Value
---@param key? VM.Value
---@param uri? Uri
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
function ls.vm.evaluateTypeField(vm, base, key, uri)
    local expanded, complete = ls.vm.expandAliases(base)
    if not complete then
        return nil, false, 'unknown'
    end
    expanded = ls.vm.accessValue(expanded)
    local union = ls.vm.asUnion(expanded)
    if union then
        local values = ls.vm.createUnion()
        local found = false
        for _, member in union:each() do
            local value, memberComplete, status = evaluateValueField(vm, uri, member, key)
            if status == 'missing' then
                values:add(nil)
            elseif not memberComplete then
                return nil, false, 'unknown'
            else
                values:add(value)
                found = true
            end
        end
        return values:result(), true, found and 'found' or 'missing'
    end
    return evaluateValueField(vm, uri, expanded, key)
end

--- 读取可完整枚举的具名记录或类字段，保留类型与定义来源。
---@async
---@param vm VM
---@param value? VM.Value
---@param aliasVisits? table<Uri, table<integer, true?>>
---@param includeNumbers? boolean
---@return VM.RecordField[]?
function ls.vm.getNamedRecordFields(vm, value, aliasVisits, includeNumbers)
    local expanded, complete = ls.vm.expandAliases(value, aliasVisits)
    local abstract = complete and ls.vm.asType(expanded)
    if not abstract or abstract.indexer or abstract.indexers or abstract.tuple or abstract.array then
        return nil
    end
    local classes = abstract.classes
    if not classes then
        for _, field in ipairs(abstract.fields or {}) do
            local _, resolved = ls.vm.expandAliases(field.value, aliasVisits)
            if not resolved then
                return nil
            end
        end
        return abstract.fields
    end
    local names, _, numericKeys = classFieldNames(vm, classes, abstract.arguments, true, aliasVisits)
    if not names or numericKeys and not includeNumbers then
        return nil
    end
    local fields = {}
    local refined = abstract.refinement?.fields
    local overrides
    if refined then
        overrides = {}
        for _, field in ipairs(refined) do
            overrides[field.name] = field
        end
    end
    for index = 1, #names + (numericKeys and #numericKeys or 0) do
        local name = names[index] or numericKeys?[index - #names]
        local field = overrides?[name] or classField.record(vm, classes, name, abstract.arguments, aliasVisits, nil, true, abstract.prototype)
        if overrides then overrides[name] = nil end
        if not field then
            return nil
        end
        local _, memberComplete = ls.vm.expandAliases(field.value, aliasVisits)
        if not memberComplete then
            return nil
        end
        fields[index] = field
    end
    if overrides and refined then
        for _, field in ipairs(refined) do
            if overrides[field.name] then fields[#fields+1] = field end
        end
    end
    return fields
end

--- 取得类字段的值，供调用方排序后按需展示。
---@async
---@param classes VM.TypeDeclaration[]
---@param arguments? VM.ValuePack
---@param includeWrites? VM.ClassViewWrites
---@param classBinding? 'local'|'global'
---@param hideNonPublic? boolean
---@return { name: string, value?: VM.Value, view?: string }[]?
function M:getClassFieldValues(classes, arguments, includeWrites, classBinding, hideNonPublic)
    return self:withEvaluation(getClassFieldValues, classes, arguments, includeWrites, classBinding, hideNonPublic)
end

--- 按悬浮所在文件取类成员，保留需从初始化表中排除的字段名。
---@async
---@param uri Uri
---@param classes VM.TypeDeclaration[]
---@param arguments? VM.ValuePack
---@param includeWrites? VM.ClassViewWrites
---@param classBinding? 'local'|'global'
---@return { name: string, value?: VM.Value, view?: string }[]
---@return table<string, true>
function M:getHoverClassFields(uri, classes, arguments, includeWrites, classBinding)
    local viewer = { uri = uri, hidden = {} }
    local fields = self:withEvaluation(getClassFieldValues, classes, arguments, includeWrites, classBinding, nil, nil, viewer)
    return fields or {}, viewer.hidden
end

--- 取得实例自身的具名字段与类提供的公开成员。
---@async
---@param instance VM.Type
---@return { name: string, value?: VM.Value, view?: string }[]?
function M:getInstanceFieldValues(instance)
    if not instance.classes then return nil end
    return self:withEvaluation(getClassFieldValues, instance.classes, instance.arguments, 'all', nil, true, instance)
end

--- 查询类实例的具名字段与展示，供悬浮使用；无法完整枚举时返回 nil。
---@async
---@param classes VM.TypeDeclaration[]
---@param arguments? VM.ValuePack
---@param includeWrites? VM.ClassViewWrites
---@param classBinding? 'local'|'global'
---@param hideNonPublic? boolean
---@return { name: string, view: string }[]?
function M:getClassFieldViews(classes, arguments, includeWrites, classBinding, hideNonPublic)
    local fields = self:getClassFieldValues(classes, arguments, includeWrites, classBinding, hideNonPublic)
    if not fields then return nil end
    for _, field in ipairs(fields) do
        field.view = field.view or ls.vm.viewValue(field.value)
        field.value = nil
    end
    ---@cast fields { name: string, view: string }[]
    return fields
end

--- 只在每个候选都是固定元组且都没有该键时判定缺失。
---@async
---@param vm VM
---@param uri Uri
---@param value? VM.Value
---@param key string|number|boolean
---@return boolean
local function tupleKeyMissing(vm, uri, value, key)
    local members = ls.vm.asUnion(value)
    if members then
        if members.n == 0 or members.speculative then return false end
        for _, member in members:each() do
            if not tupleKeyMissing(vm, uri, member, key) then return false end
        end
        return true
    end
    local tuple = ls.vm.declaredTuple(value)
    if not tuple then return false end
    local _, _, status = evaluateAbstractField(vm, tuple, key, true, uri)
    return status == 'missing'
end

--- 取得访问固定元组时确定越界的下标。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@return string|number|boolean?
local function missingTupleKey(vm, uri, node)
    local ast = assert(vm.files[uri])
    local receiver = ast.first[node]
    if not receiver then return nil end
    local value, ready = vm:withEvaluation(ls.vm.evaluateFieldReceiver, uri, receiver)
    if not ready or ls.vm.isSpeculative(value) then return nil end
    if ast.kind[node] == 'safe-field' or ast.kind[node] == 'safe-method' then
        local active, present, _, complete = ls.vm.splitChain(vm, uri, receiver, value, true)
        if not complete or not present then return nil end
        value = active
    end
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete or not ls.vm.asUnion(expanded) and not ls.vm.asType(expanded)?.tuple then return nil end
    if appendFlow.appendTarget(ast, receiver) and appendFlow.isAppendIndex(ast, receiver, vm:getNodeGraph(uri, node)) then
        return ls.vm.tupleAppendIndex(expanded)
    end
    local key, known = vm:withEvaluation(evaluateFieldKey, uri, ast, receiver)
    if not known or type(key) ~= 'number' and type(key) ~= 'string' and type(key) ~= 'boolean' then return nil end
    if tupleKeyMissing(vm, uri, expanded, key) then return key end
    return nil
end

return {
    tupleKeyMissing       = tupleKeyMissing,
    missingTupleKey       = missingTupleKey,
    fieldWriteTarget      = fieldWriteTarget,
    evaluateRecordField   = evaluateRecordField,
    evaluateAbstractField = evaluateAbstractField,
    evaluateValueField    = evaluateValueField,
}
