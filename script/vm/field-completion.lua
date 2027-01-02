local guide = require 'parser.guide'
---@type VM.AnnotationHelpers
local annotation = require 'vm.annotation'
local fieldKey = require 'vm.field-key'
local branches = require 'vm.field-branches'
local fieldReceiver = require 'vm.field-receiver'
local rawField = require 'vm.raw-field'
local classField = require 'vm.class-field'
local classTable = require 'vm.class-table'
local globalAlias = require 'vm.global-alias'
local classInitializer = require 'vm.class-initializer'
local fieldEntries = classField.fieldEntries
local classFieldNames = classField.classFieldNames
local evaluateClassField = classField.evaluateClassField
local evaluateRawField = rawField.evaluate
local relevantFieldWrites = rawField.writes
local previewFixedWrites = require 'vm.table-fields'.previewFixedWrites

---@class VM
local M = Class 'VM'

--- 列出类型可解析的补全字段及类绑定写入。
---@async
---@param vm VM
---@param value? VM.Value
---@param uri? Uri
---@param records? table<string, VM.RecordField>
---@param receiver? integer
---@param preview? { name?: string, prefix?: string }
---@return table<string, true>
local function typeFieldCompletionNames(vm, value, uri, records, receiver, preview)
    local names = {}
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then
        return names
    end
    local abstract = ls.vm.asType(expanded)
    for _, field in ipairs(abstract?.exportRecord?.fields or abstract?.fields or {}) do
        names[field.name] = true
    end
    local record = abstract?.exportRecord or abstract
    if record and (record.indexer or record.indexers) then
        for _, field in ipairs(fieldKey.stringIndexes(record) or {}) do
            names[field.name] = true
            if records then records[field.name] = field end
        end
    end
    if abstract?.refinement then
        for _, field in ipairs(abstract.refinement.fields or {}) do
            names[field.name] = true
            if records then records[field.name] = field end
        end
    end
    local classes = fieldReceiver.classes(vm, uri, expanded)
    if classes then
        local prefix = preview?.prefix
        for _, name in ipairs(classFieldNames(vm, classes, abstract?.arguments) or {}) do
            if (not prefix or name:sub(1, #prefix) == prefix)
            and (not receiver or uri and vm:canAccessMember(uri, receiver, name))
            and (not abstract?.prototype or select(3, evaluateClassField(vm, classes, name, true, abstract.arguments, {
                prototype = true,
            })) == 'found') then
                names[name] = true
            end
        end
        -- 只为当前类及其基类实际贡献的写入求值，跳过工作区中的无关字段。
        local nameFilter = preview?.name
        local index = not nameFilter and #classes > 1 and not abstract?.prototype
                  and vm:indexClassCompletionWrites(classes, prefix) or nil
        ---@type VM.ClassCompletionPlan
        local plan = { writes = index, preview = preview ~= nil, name = nameFilter, prefix = prefix }
        local allNames, writeOwners = classFieldNames(vm, classes, abstract?.arguments, nil, nil, 'all', nil, plan)
        for _, name in ipairs(allNames or {}) do
            if (not nameFilter or name == nameFilter) and not names[name]
            and (not prefix or name:sub(1, #prefix) == prefix)
            and (not receiver or uri and vm:canAccessMember(uri, receiver, name)) then
                local owner = writeOwners?[name]
                local field, status = classField.record(
                    vm, owner and { owner } or classes, name, abstract?.arguments,
                    nil, nil, nil, abstract?.prototype, nil, plan
                )
                if field and status == 'found' then
                    names[name] = true
                    if records then
                        records[name] = field
                    end
                end
            end
        end
    end
    return names
end

--- 列出类型上可解析的字段及类绑定写入。
---@async
---@param vm VM
---@param value? VM.Value
---@param uri? Uri
---@param records? table<string, VM.RecordField>
---@return table<string, true>
function ls.vm.getTypeFieldCompletionNames(vm, value, uri, records)
    return typeFieldCompletionNames(vm, value, uri, records)
end

---@param ast LuaParser.Ast
---@param tableNode integer
---@param path (string|number|boolean)[]
---@param names table<string, true>
local function addTableLiteralNames(ast, tableNode, path, names)
    ---@type integer?
    local target = tableNode
    for _, key in ipairs(path) do
        if ast.kind[target] ~= 'table' then
            return
        end
        local field = ast.first[target]
        target = nil
        local sequence = 1
        while field do
            local name, value = ls.vm.constructorField(ast, field, sequence)
            if name == key then
                if target then return end
                target = value
            end
            if ast.kind[field] == 'table-item' then sequence = sequence + 1 end
            field = ast.next[field]
        end
        if not target then
            return
        end
    end
    if ast.kind[target] ~= 'table' then
        return
    end
    local field = ast.first[target]
    while field do
        local name = ls.vm.constructorField(ast, field, 1)
        if type(name) == 'string' then
            names[name] = true
        end
        field = ast.next[field]
    end
end

---@async
---@param vm VM
---@param keys table<number, true>
---@param value? VM.Value
---@param classValue? VM.Value
local function collectNumericKeys(vm, keys, value, classValue)
    local visited = {}
    ---@async
    local function collect(member)
        local expanded, resolved = ls.vm.expandAliases(member)
        if not resolved then
            return
        end
        local union = ls.vm.asUnion(expanded)
        if union then
            for _, item in union:each() do
                collect(item)
            end
            return
        end
        local function collectKey(key)
            local keyUnion = ls.vm.asUnion(key)
            if keyUnion then
                for _, item in keyUnion:each() do
                    collectKey(item)
                end
            elseif type(key) == 'number' then
                keys[key] = true
            end
        end
        local abstract = ls.vm.asType(expanded)
        for _, class in ipairs(abstract?.classes or {}) do
            local identity = '{}:{}' % { class.uri, class.node }
            if visited[identity] then
                goto nextClass
            end
            visited[identity] = true
            for key in pairs(classInitializer.fields(vm, class) or {}) do
                if type(key) == 'number' then keys[key] = true end
            end
            local ast = assert(vm.files[class.uri])
            local bindings = annotation.classBindings(vm, class, abstract?.arguments)
            for _, entry in ipairs(fieldEntries(ast, class.node)) do
                if ast.data[entry] == 'index' or ast.data[entry] == 'index-optional' then
                    local key, keyComplete = ls.vm.evaluateType(vm, class.uri, ast.first[entry], nil, bindings)
                    if keyComplete then
                        collectKey(key)
                    end
                end
            end
            local baseAst, base, source = annotation.classBody(vm, class)
            while base do
                local kind = baseAst.kind[base]
                if kind == 'cat-name' or kind == 'cat-generic' or kind == 'cat-table' then
                    local parent, parentComplete = ls.vm.evaluateClassBase(vm, class, source, base, nil, bindings)
                    if parentComplete then
                        collect(parent)
                    end
                end
                base = baseAst.next[base]
            end
            ::nextClass::
        end
        local indexer = abstract?.indexer
        if indexer then
            collectKey(indexer[1])
        end
        for _, field in ipairs(abstract?.indexers or {}) do
            collectKey(field.key)
        end
        for _, field in ipairs(abstract?.exportRecord?.indexers or {}) do
            collectKey(field.key)
        end
        local record = abstract?.exportRecord or abstract
        if record and record.tupleOrigins and record.tuple then
            for index = 1, record.tuple.n do
                if record.tuple[index] ~= nil then keys[index] = true end
            end
        end
    end
    if value ~= nil then
        collect(value)
    end
    if classValue then
        collect(classValue)
    end
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph? VM.Graph
---@param receiverId integer
---@param names table<string, true>
local function collectSyntaxFields(vm, uri, ast, graph, receiverId, names)
    local isDeclaration = ast.kind[receiverId] == 'name'
    local declaration = isDeclaration and receiverId or graph?.definitions?[receiverId]
    if not declaration then
        local receiver = ast.first[receiverId]
        if receiver then
            declaration = graph?.definitions?[receiver]
        end
    end
    if not declaration then
        local root = ls.vm.fieldPathRoot(ast, receiverId)
        if root then
            local start = guide.getRange(ast, root)
            declaration = vm:getVisibleLocals(uri, start)[ast.data[root]]
        end
    end
    local initializer = declaration and graph?.initializers?[declaration]
    if not initializer and declaration then
        for node, kind in ipairs(ast.kind) do
            if kind == 'local' then
                local name = ast.first[node]
                local namesEnd
                while name and ast.kind[name] == 'name' do
                    if name == declaration then
                        namesEnd = name
                        break
                    end
                    name = ast.next[name]
                end
                if namesEnd then
                    local value = ast.next[namesEnd]
                    if value and ast.kind[value] == 'table' then
                        initializer = value
                    end
                    break
                end
            end
        end
    end
    if initializer and ast.kind[initializer] == 'table' then
        local root, path = ls.vm.fieldPathRoot(ast, receiverId)
        addTableLiteralNames(ast, initializer, path or {}, names)
    end

    local receiverRoot, receiverPath = ls.vm.fieldPathRoot(ast, receiverId)
    if receiverRoot and receiverPath then
        for node, kind in ipairs(ast.kind) do
            if kind == 'assign' then
                local target = ast.first[node]
                for _ = 1, ast.data[node] do
                    if not target then
                        break
                    end
                    local targetRoot, targetPath = ls.vm.fieldPathRoot(ast, target)
                    if targetRoot and targetPath
                    and ast.data[targetRoot] == ast.data[receiverRoot]
                    and #targetPath == #receiverPath + 1 then
                        local prefix = true
                        for index = 1, #receiverPath do
                            if targetPath[index] ~= receiverPath[index] then
                                prefix = false
                                break
                            end
                        end
                        if prefix then
                            local receiverDeclaration = vm:getVisibleLocals(uri, guide.getRange(ast, receiverRoot))[ast.data[receiverRoot]]
                            local targetDeclaration = vm:getVisibleLocals(uri, guide.getRange(ast, targetRoot))[ast.data[targetRoot]]
                            if  receiverDeclaration and targetDeclaration == receiverDeclaration
                            or not receiverDeclaration and not targetDeclaration then
                                local name = targetPath[#targetPath]
                                if type(name) == 'string' then
                                    names[name] = true
                                end
                            end
                        end
                    end
                    target = ast.next[target]
                end
            end
        end
        for _, write in ipairs(graph?.fieldWrites or {}) do
            local target = write.target
            if target and (ast.kind[target] == 'field' or ast.kind[target] == 'method') then
                local targetRoot, targetPath = ls.vm.fieldPathRoot(ast, target)
                if targetRoot and targetPath and ast.data[targetRoot] == ast.data[receiverRoot] then
                    local receiverDeclaration = graph?.definitions?[receiverRoot]
                    if not receiverDeclaration then
                        receiverDeclaration = vm:getVisibleLocals(uri, guide.getRange(ast, receiverRoot))[ast.data[receiverRoot]]
                    end
                    local targetDeclaration = graph?.definitions?[targetRoot]
                    if not targetDeclaration then
                        targetDeclaration = vm:getVisibleLocals(uri, guide.getRange(ast, targetRoot))[ast.data[targetRoot]]
                    end
                    if  receiverDeclaration and targetDeclaration ~= receiverDeclaration
                    or not receiverDeclaration and targetDeclaration then
                        goto NEXT_COMPLETION_WRITE
                    end
                    local prefix = #targetPath == #receiverPath + 1
                    if prefix then
                        for index = 1, #receiverPath do
                            if targetPath[index] ~= receiverPath[index] then
                                prefix = false
                                break
                            end
                        end
                    end
                    if prefix then
                        local name = targetPath[#targetPath]
                        if type(name) == 'string' then
                            names[name] = true
                        end
                    end
                end
                if targetRoot and targetPath and ls.vm.fieldPathsEqual(receiverPath, targetPath) then
                    if ast.data[targetRoot] == ast.data[receiverRoot]
                    and type(write.initializer) == 'number'
                    and ast.kind[write.initializer] == 'table' then
                        local initializer = write.initializer
                        ---@cast initializer integer
                        addTableLiteralNames(ast, initializer, {}, names)
                    end
                end
            end
            ::NEXT_COMPLETION_WRITE::
        end
    end
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver integer
---@param base table
---@param names table<string, true>
---@param numericKeys? table<number, true>
---@param addRecord fun(field: VM.RecordField)
---@return boolean
local function collectReturnedMembers(context, uri, ast, receiver, base, names, numericKeys, addRecord)
    local origin, returns, literal = fieldReceiver.returnedTablePoints(context, uri, ast, receiver, base)
    if not origin then return false end
    local keys = {}
    for key in pairs(base) do keys[key] = true end
    ---@param writes? VM.ReachableFieldWrite[]
    ---@return boolean
    local function collect(writes)
        for _, write in ipairs(writes or {}) do
            if not write.unknownBase and (type(write.key) == 'string' or type(write.key) == 'number') then
                keys[write.key] = true
            end
        end
        return true
    end
    rawField.visitReturnedWrites(context, origin, returns, literal, collect)
    collect(relevantFieldWrites(context, uri, ast, receiver, base))
    for key in pairs(keys) do
        if type(key) == 'string' or numericKeys and type(key) == 'number' then
            local sources = {}
            local field, ready = evaluateRawField(context, uri, ast, receiver, base, key, true, { definitions = sources })
            if type(key) == 'number' then
                if numericKeys and (not ready or field ~= nil) then numericKeys[key] = true end
            elseif not ready then
                names[key] = true
            elseif field ~= nil then
                addRecord { name = key, value = field, sources = sources }
            end
        end
    end
    return true
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver integer
---@param names table<string, true>
local function collectSharedKeys(vm, uri, ast, receiver, names)
    local root, path = ls.vm.fieldPathRoot(ast, receiver)
    if not root or not path then return end
    local name = ls.vm.sharedGlobalName(assert(vm:getBindings(uri)), ast, root)
    if not name then return end
    if #path > 0 then
        local source, target, field, value = vm:getGlobalFieldSource(uri, receiver)
        if source and target then
            local initializer = field and value or vm:getBindings(source)?.fieldWritesByNode[target]?.initializer
            if type(initializer) == 'number' then
                addTableLiteralNames(assert(vm.files[source]), initializer, {}, names)
            end
            return
        end
    end
    local writes = vm:getSharedEnvironmentWrites(uri, receiver, name)
    if not writes then return end
    local owner, target = next(writes)
    if not owner or next(writes, owner) then return end
    local write = vm:getBindings(owner)?.globalWrites?[target]
    if write and (#path == 0 or not write.conditional) and type(write.initializer) == 'number' then
        addTableLiteralNames(assert(vm.files[owner]), write.initializer, path, names)
    end
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param receiverId integer
---@param numericKeys? table<number, true> # 点号补全同时收集数字键，共用接收者和类声明。
---@param preview? { name?: string, prefix?: string }
---@return table<string, true> names
---@return table<string, VM.RecordField[]> records
---@return table<string, string[]>? owners
local function getFieldCompletionNames(context, uri, receiverId, numericKeys, preview)
    local zone <close> = ls.tracy and ls.tracy.zone('completion.fields')
    local vm = context.vm
    local ast = vm.files[uri]
    local names = {}
    local records = {}
    ---@param field VM.RecordField
    local function addRecord(field)
        names[field.name] = true
        local fields = records[field.name]
        if not fields then
            fields = {}
            records[field.name] = fields
        end
        fields[#fields+1] = field
    end
    if not ast then
        return names, records
    end

    local graph = vm:getBindings(uri)
    local isDeclaration = ast.kind[receiverId] == 'name'
    local value, complete = fieldReceiver.resolve(context, uri, ast, receiverId, 'completion')
    local classNames, classFields
    local unionReceiver = false
    local returnedReceiver = complete and type(value) == 'table'
                         and fieldReceiver.returnedTablePoints(context, uri, ast, receiverId, value) ~= nil
    if not returnedReceiver then collectSyntaxFields(vm, uri, ast, graph, receiverId, names) end
    local classValue = fieldReceiver.completionClass(vm, uri, receiverId, complete and value)
    if numericKeys then
        collectNumericKeys(vm, numericKeys, complete and value, classValue)
    end
    if classValue then
        for _, field in ipairs(ls.vm.getNamedRecordFields(vm, classValue) or {}) do
            addRecord(field)
        end
    end
    if complete then
        local stack = { value }
        while #stack > 0 do
            local member = table.remove(stack)
            if not member then
                goto NEXT_FIELD_MEMBER
            end
            do
                local expanded, resolved = ls.vm.expandAliases(member)
                if resolved and not rawequal(expanded, member) then
                    stack[#stack+1] = expanded
                    goto NEXT_FIELD_MEMBER
                end
            end
            local union = ls.vm.asUnion(member)
            if union then
                unionReceiver = true
                for _, item in union:each() do
                    stack[#stack+1] = item
                end
            else
                if type(member) == 'table' and graph?.callWrites and graph.fieldReadWrites[receiverId] then
                    local writes = relevantFieldWrites(context, uri, ast, receiverId, member)
                    for _, candidate in ipairs(writes or {}) do
                        if candidate.write.effect and type(candidate.key) == 'string' and not candidate.unknownBase then
                            names[candidate.key] = true
                        end
                    end
                end
                if type(member) == 'table' and getmetatable(member) == nil and not ls.vm.isFunctionSignature(member) then
                    if not collectReturnedMembers(context, uri, ast, receiverId, member, names, numericKeys, addRecord) then
                        local shared = classTable.shared(vm, uri, member)
                        if shared then stack[#stack+1] = shared end
                        for key, fieldValue in pairs(member) do
                            if type(key) == 'string' then
                                if not records[key] and ls.vm.isFunctionSignature(fieldValue) then
                                    addRecord { name = key, value = fieldValue }
                                else
                                    names[key] = true
                                end
                            end
                        end
                    end
                end
                local abstract = ls.vm.asType(member)
                local classes = fieldReceiver.classes(vm, uri, member)
                if classes then
                    local inferred = {}
                    local memberNames = typeFieldCompletionNames(vm, member, uri, inferred, receiverId, preview)
                    if classValue and ls.vm.sameTypeMember(member, classValue) then
                        classNames, classFields = memberNames, inferred
                    end
                    for name in pairs(memberNames) do
                        local field = inferred[name] or classField.record(vm, classes, name, abstract?.arguments)
                        if field then
                            addRecord(field)
                        else
                            names[name] = true
                        end
                    end
                end
                local record = abstract?.exportRecord or abstract
                if not classes and record and (record.indexer or record.indexers) then
                    collectSharedKeys(vm, uri, ast, receiverId, names)
                    for _, field in ipairs(fieldKey.stringIndexes(record) or {}) do
                        addRecord(field)
                    end
                end
                local fields = abstract?.exportRecord?.fields or abstract?.fields
                if fields then
                    for _, field in ipairs(fields) do
                        if field then
                            addRecord(field)
                        end
                    end
                end
            end
            ::NEXT_FIELD_MEMBER::
        end
    end

    local abstract = ls.vm.asType(classValue)
    local classes = abstract?.classes
    if classes then
        -- 模块导出和显式声明可能是同一类型。保留写入冲突检查，复用已查到的字段。
        local inferred = classFields or {}
        for name in pairs(classNames or typeFieldCompletionNames(vm, classValue, uri, inferred, receiverId, preview)) do
            local fields = records[name]
            local conflicting
            local hasSignature
            for _, field in ipairs(fields or {}) do
                if ls.vm.isFunctionSignature(field.value) then
                    hasSignature = true
                    break
                end
                conflicting = conflicting or ls.vm.canCast(ls.vm.typeValue('function'), field.value) == false
            end
            if not fields or conflicting and not hasSignature
            and not vm:isFieldCompletionFunction(uri, receiverId, name) then
                local source = fields and 'writes' or nil
                local field = not source and inferred[name]
                           or classField.record(vm, classes, name, abstract?.arguments, nil, source)
                if field and (not fields or ls.vm.isFunctionSignature(field.value)) then
                    addRecord(field)
                else
                    names[name] = true
                end
            end
        end
    end

    local receiverRoot, receiverPath = ls.vm.fieldPathRoot(ast, receiverId)
    if isDeclaration then
        receiverRoot, receiverPath = receiverId, {}
    end
    local receiverName = receiverRoot and ast.data[receiverRoot]
    local receiverDeclaration = isDeclaration and receiverId or graph?.definitions?[receiverRoot]
    local receiverEnvironment = graph?.environments?[receiverRoot]
    if receiverRoot and receiverName and not receiverDeclaration and receiverEnvironment == nil then
        local offset = guide.getRange(ast, receiverRoot)
        receiverDeclaration = vm:getVisibleLocals(uri, offset)[receiverName]
        if not receiverDeclaration then
            receiverEnvironment = true
        end
    end
    local rawTable = complete and type(value) == 'table' and getmetatable(value) == nil and value or nil
    local isNestedTable = rawTable and not isDeclaration and ast.kind[receiverId] ~= 'read'
    local nestedContext = isNestedTable and rawField.fieldReadContext(context, uri, rawTable) or context
    local literal = rawTable and vm.tableSources[rawTable]
    if literal and not returnedReceiver and ast.kind[receiverId] == 'read'
    and graph?.definitions[receiverId] and graph?.fieldWrites[1] then
        local groups = previewFixedWrites(context, uri, ast, receiverId, rawTable, 'aliases')
        for name, group in pairs(groups) do
            if type(name) ~= 'string' or names[name] then goto continue end
            local sources = {}
            local field, ready = evaluateRawField(context, uri, ast, receiverId, rawTable, name, false, {
                writes = group, definitions = sources,
            })
            if not ready then
                names[name] = true
            elseif field ~= nil then
                addRecord { name = name, value = field, sources = sources }
            end
            ::continue::
        end
    end
    local offset = guide.getRange(ast, receiverId)
    local scope = graph?.fieldReadScopes[receiverId] or ast.root
    ---@type table<string, VM.RecordField|false>?
    local updates
    for _, write in ipairs(not returnedReceiver and graph?.fieldWrites or {}) do
        local target = write.target
        local targetReceiver = ast.first[target]
        if not targetReceiver or (ast.kind[target] ~= 'field' and ast.kind[target] ~= 'method') then
            goto NEXT_FIELD_WRITE
        end
        local sameReceiver = targetReceiver == receiverId
        if not sameReceiver and isNestedTable then
            local targetValue, targetComplete = ls.vm.evaluateNode(nestedContext, uri, targetReceiver)
            sameReceiver = targetComplete and rawequal(targetValue, value)
        elseif not sameReceiver and receiverRoot and receiverPath then
            local targetRoot, targetPath = ls.vm.fieldPathRoot(ast, targetReceiver)
            if targetRoot and targetPath and ls.vm.fieldPathsEqual(receiverPath, targetPath) then
                local targetDeclaration = graph?.definitions?[targetRoot]
                if receiverDeclaration then
                    sameReceiver = targetDeclaration == receiverDeclaration
                else
                    sameReceiver = receiverName ~= nil and ast.data[targetRoot] == receiverName
                        and not targetDeclaration and graph?.environments?[targetRoot] == receiverEnvironment
                end
            end
        end
        local nameNode = ast.next[targetReceiver]
        if sameReceiver and nameNode then
            local name = ast.data[nameNode]
            if type(name) == 'string' then
                if not records[name] and type(write.initializer) == 'number' then
                    local initializer = write.initializer
                    ---@cast initializer integer
                    local writeValue, writeComplete = ls.vm.evaluateNode(context, uri, initializer, write.returnIndex)
                    if writeComplete and ls.vm.isFunctionSignature(writeValue) then
                        addRecord { name = name, value = writeValue, sources = { [uri] = { target } } }
                    else
                        if rawTable and write.scope == scope and write.finish <= offset then
                            updates = updates or {}
                            updates[name] = writeComplete and not write.conditional and {
                                name = name, value = writeValue, sources = { [uri] = { target } },
                            } or false
                        end
                        names[name] = true
                    end
                else
                    names[name] = true
                end
            end
        end
        ::NEXT_FIELD_WRITE::
    end
    ls.vm.completeMetaNamespaces(vm, uri, ast, receiverId, names)
    globalAlias.completeMetaMethods(context, uri, ast, receiverId, names, records, preview?.name)
    for key in pairs(names) do
        if not vm:canAccessMember(uri, receiverId, key) then
            names[key], records[key] = nil, nil
        elseif rawTable and not records[key] then
            local field = updates?[key]
            if field == nil then
                local item = rawTable[key]
                if item ~= nil then
                    local source = vm.tableSources[item]
                    local binding = source?.uri == uri and graph?.tableClassBindings[source.node]
                    local class = binding and graph?.classTypes[binding]
                    if class then
                        local declared, ready = ls.vm.evaluateType(vm, uri, class)
                        if ready then item = declared end
                    end
                    field = { name = key, value = item }
                    if literal and literal.fields[key] then
                        field.sources = { [literal.uri] = { literal.fields[key] } }
                    end
                end
            end
            if field then addRecord(field) end
        end
    end
    ls.vm.completeEnvironmentDeclarations(vm, uri, names, receiverId, records)
    if preview and unionReceiver then
        return names, records, branches.owners(vm, uri, value, names)
    end
    return names, records
end

--- 查询接收者已知字段名及具名字段信息，供补全使用。
---@async
---@param uri Uri
---@param receiverId integer
---@param numericKeys? table<number, true> # 点号补全同时收集数字键，共用接收者和类声明。
---@return table<string, true> names
---@return table<string, VM.RecordField[]> records
function M:getFieldCompletionNames(uri, receiverId, numericKeys)
    return self:withEvaluation(getFieldCompletionNames, uri, receiverId, numericKeys)
end

--- 为补全列表收集字段，明确的函数实现仅取形参，详情按写入位置求值。
---@async
---@param uri Uri
---@param receiverId integer
---@param numericKeys? table<number, true>
---@param name? string # 刷新已选中的候选时只查询对应类字段的写入
---@param prefix? string # 枚举阶段跳过无关的类成员，其他来源仍由补全层过滤
---@return table<string, true> names
---@return table<string, VM.RecordField[]> records
---@return table<string, string[]>? owners
function M:getFieldCompletionList(uri, receiverId, numericKeys, name, prefix)
    return self:withEvaluation(getFieldCompletionNames, uri, receiverId, numericKeys, {
        name = name,
        prefix = prefix ~= '' and prefix or nil,
    })
end

--- 查询接收者静态数字索引候选。
---@async
---@param uri Uri
---@param receiverId integer
---@return table<number, true>
function M:getNumericFieldCompletionKeys(uri, receiverId)
    return self:withEvaluation(function (context) ---@async
        local keys = {}
        local value, complete = fieldReceiver.completionValue(context, uri, receiverId)
        collectNumericKeys(self, keys, complete and value, fieldReceiver.completionClass(self, uri, receiverId, complete and value))
        return keys
    end)
end

---@param vm VM
---@param uri Uri
---@param receiverId integer
---@return table<string, integer[]>
local function fieldInitializers(vm, uri, receiverId)
    local byName = {}
    local ast = vm.files[uri]
    local graph = vm:getBindings(uri)
    if not ast or not graph then
        return byName
    end
    local root, path = ls.vm.fieldPathRoot(ast, receiverId)
    if not root then return byName end
    for _, write in ipairs(graph.fieldWrites or {}) do
        local target = write.target
        if target and (ast.kind[target] == 'field' or ast.kind[target] == 'method')
        and type(write.initializer) == 'number' then
            local receiver = ast.first[target]
            local name = receiver and ast.data[ast.next[receiver]]
            if receiver and name then
                local other, fields = ls.vm.fieldPathRoot(ast, receiver)
                if other and fields and ast.data[other] == ast.data[root]
                and ls.vm.fieldPathsEqual(path or {}, fields) then
                    local list = byName[name] or {}
                    list[#list+1] = write.initializer
                    byName[name] = list
                end
            end
        end
    end
    return byName
end

--- 在本次补全内按需扫描一次写入，各字段仍按原顺序独立求值。
---@param uri Uri
---@param receiverId integer
---@return async fun(name: string): boolean?
function M:fieldCompletionPredicate(uri, receiverId)
    local byName
    return function (name) ---@async
        byName = byName or fieldInitializers(self, uri, receiverId)
        local list = byName[name]
        if not list then return nil end
        return self:withEvaluation(function (context) ---@async
            for _, initializer in ipairs(list) do
                local value, complete = ls.vm.evaluateNode(context, uri, initializer)
                if complete then
                    return ls.vm.isFunctionSignature(value) or nil
                end
            end
            return nil
        end)
    end
end

--- 查询补全字段是否为函数；未判定时返回 nil。
---@async
---@param uri Uri
---@param receiverId integer
---@param name string
---@return boolean?
function M:isFieldCompletionFunction(uri, receiverId, name)
    return self:fieldCompletionPredicate(uri, receiverId)(name)
end
