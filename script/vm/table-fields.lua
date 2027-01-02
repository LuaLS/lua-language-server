local fieldKey = require 'vm.field-key'
local fieldReceiver = require 'vm.field-receiver'
local rawField = require 'vm.raw-field'
local classTable = require 'vm.class-table'
local classCall = require 'vm.generic-class-call'
local classExport = require 'vm.class-export'
local classInitializer = require 'vm.class-initializer'
local dynamicRawKey = fieldKey.dynamicRawKey
local isDynamicFieldKey = fieldKey.isDynamicFieldKey
local canMatch = fieldKey.canMatch
local relevantFieldWrites = rawField.writes
local evaluateRawField = rawField.evaluate
local returnedTablePoints = fieldReceiver.returnedTablePoints

--- 收集迭代开始前的确定写入，保留已删除的键。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param base table
---@return table<any, VM.Value[]>? changes
---@return boolean complete
function ls.vm.iterationWrites(context, uri, ast, node, base)
    local graph = assert(context.vm:getNodeGraph(uri, node))
    local count = graph.fieldWrites and #graph.fieldWrites or 0
    if graph.rootFieldCallWrites then count = count + #graph.rootFieldCallWrites end
    if count == 0 and not graph.fieldReadWrites[node] then return nil, true end
    local writes = relevantFieldWrites(context, uri, ast, node, base, nil, nil, true)
    if not writes or #writes > 32 then return nil, false end
    if #writes == 0 then return nil, true end
    local changes = {}
    for _, write in ipairs(writes) do
        local key = write.key
        if type(key) == 'table' or key ~= key then return nil, false end
        if not changes[key] then
            local value, ready = evaluateRawField(context, uri, ast, node, base, key, false, { writes = writes })
            if not ready then return nil, false end
            changes[key] = { value }
        end
    end
    return changes, true
end

--- 解包前按实际表读点应用数值键的可达写入，不修改共享类型。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node? integer
---@param pack VM.ValuePack
---@return VM.ValuePack?
function ls.vm.sequenceAtRead(context, uri, ast, node, pack)
    if not node or ast.kind[node] ~= 'read' then return pack end
    local graph = context.vm:getNodeGraph(uri, node)
    if not graph or not graph.fieldReadWrites[node] and #graph.fieldWrites == 0 then return pack end
    local base, complete = ls.vm.evaluateNode(context, uri, node)
    if not complete or type(base) ~= 'table' then return nil end
    local writes = relevantFieldWrites(context, uri, ast, node, base, nil, nil, nil, true)
    if not writes then return nil end
    local keys = {}
    for _, write in ipairs(writes) do
        if type(write.key) == 'number' then
            keys[write.key] = true
        elseif isDynamicFieldKey(write.key) or ls.vm.asUnion(write.key) or write.key == 'n' then
            return nil
        end
    end
    if not next(keys) then return pack end
    local updated = {}
    for i, branch in ipairs(pack.alternatives or { pack }) do
        local copy = table.move(branch, 1, branch.n, 1, { n = branch.n, variadic = branch.variadic })
        for key in pairs(keys) do
            if key >= 1 and key <= branch.n then
                local value, ready = evaluateRawField(context, uri, ast, node, branch, key, false, { writes = writes })
                if not ready then return nil end
                copy[key] = value
            end
        end
        updated[i] = copy
    end
    if #updated == 1 then return updated[1] end
    return ls.vm.mergeReturnPacks(updated)
end

---@param writes VM.ReachableFieldWrite[]
---@return table<any, VM.ReachableFieldWrite[]>
---@return boolean
local function groupFixedWrites(writes)
    local complete = true
    ---@type table<any, VM.ReachableFieldWrite[]>
    local groups = {}
    for _, write in ipairs(writes) do
        local key = write.key
        if not write.unknownBase then
            if type(key) == 'string' or type(key) == 'number' and key == key or type(key) == 'boolean' then
                local group = groups[key] or {}
                groups[key] = group
                group[#group+1] = write
            else
                complete = false
            end
        end
    end
    return groups, complete
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param base table
---@param groups table<any, VM.ReachableFieldWrite[]>
---@return boolean
local function collectReturnedKeys(context, uri, ast, node, base, groups)
    local origin, returns, literal = returnedTablePoints(context, uri, ast, node, base)
    for key in pairs(base) do
        if type(key) == 'table' then return false end
        groups[key] = groups[key] or {}
    end
    if not origin then return true end
    return rawField.visitReturnedWrites(context, origin, returns, literal, function (writes, complete)
        if not complete or not writes then return false end
        for _, write in ipairs(writes) do
            if write.unknownBase or write.key == nil or write.key ~= write.key or type(write.key) == 'table' then
                return false
            end
            groups[write.key] = groups[write.key] or {}
        end
        return true
    end)
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param node integer
---@param base table
---@param fixedOnly boolean
---@param elementsOnly? boolean
---@return table?
---@return table<any, integer>?
local function constructionAtRead(context, uri, node, base, fixedOnly, elementsOnly)
    local ast = assert(context.vm.files[uri])
    local writes = relevantFieldWrites(context, uri, ast, node, base, nil, true, nil, not fixedOnly)
    if not writes then return nil end
    local returned = fixedOnly and context.vm.tableSources[base]?.returns
    if #writes == 0 and not returned then return base end
    local groups, fixed = groupFixedWrites(writes)
    if fixedOnly and not fixed then return nil end
    if returned and not collectReturnedKeys(context, uri, ast, node, base, groups) then return nil end
    local fields, written = {}, {}
    for key, value in pairs(base) do fields[key] = value end
    for key, group in pairs(groups) do
        written[key] = node
        local value, ready = evaluateRawField(context, uri, ast, node, base, key, false, {
            writes = group,
            initializers = written,
            arrayElement = elementsOnly and type(key) == 'number' or nil,
        })
        if ready then
            fields[key] = value
        else
            fields[key] = ls.vm.typeValue('unknown')
        end
    end
    return fields, written
end

--- 按首次赋值读点合并局部表的固定键写入，保留错误值的位置。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param node integer
---@param base table
---@return table?
---@return table<any, integer>?
function ls.vm.constructionAtRead(context, uri, node, base)
    return constructionAtRead(context, uri, node, base, false)
end

--- 仅在所有可达写入的键都确定时提供表在当前读点的候选字段。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param node integer
---@param base table
---@param elementsOnly? boolean
---@return table?
function ls.vm.indexedFieldsAtRead(context, uri, node, base, elementsOnly)
    local fields = constructionAtRead(context, uri, node, base, true, elementsOnly)
    return fields
end

---@async
---@param context VM.Evaluation
---@param origin Uri
---@param returns integer[]
---@param base table
---@param fields table
---@return boolean complete
local function previewReturnedFields(context, origin, returns, base, fields)
    local source = assert(context.vm.files[origin])
    local complete = true
    local previous, points, literal = fieldReceiver.previousReturn(context.vm, base)
    if previous and points and literal then
        complete = previewReturnedFields(context, previous, points, literal, fields)
    end
    ---@type table<any, { values: VM.Union, count: integer }>?
    local merged = #returns > 1 and {} or nil
    for _, point in ipairs(returns) do
        local writes, resolved = relevantFieldWrites(context, origin, source, point, base, nil, true, nil, nil, nil, 'table')
        local groups, fixed = groupFixedWrites(writes or {})
        complete = complete and resolved and fixed
        for key, group in pairs(groups) do
            local value, ready = evaluateRawField(context, origin, source, point, base, key, false, { writes = group })
            if not ready then value = ls.vm.typeValue('any') end
            if merged then
                local entry = merged[key] or { values = ls.vm.createUnion(), count = 0 }
                entry.values:add(value)
                entry.count = entry.count + 1
                merged[key] = entry
            else
                fields[key] = value
            end
        end
    end
    if merged then
        for key, entry in pairs(merged) do
            if entry.count < #returns then entry.values:add(fields[key]) end
            fields[key] = entry.values:result()
        end
    end
    return complete
end

--- 按固定键分组可见写入，供表预览和别名补全使用。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param base table
---@param preview 'table'|'aliases'
---@param partial? boolean
---@return table<any, VM.ReachableFieldWrite[]>
---@return boolean complete
local function previewFixedWrites(context, uri, ast, node, base, preview, partial)
    local writes, complete = relevantFieldWrites(context, uri, ast, node, base, nil, nil, nil, partial, nil, preview)
    local groups, fixed = groupFixedWrites(writes or {})
    return groups, complete and fixed
end

--- 收集普通表在读点可预览的字段，不将部分结果作为求值或类型检查的依据。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param node integer
---@param base table
---@param partial? boolean 预览表来自尚未完成求值的构造式
---@return table? fields 没有可列举的字段且存在不确定写入时返回 nil
---@return table<any, true>? optional
function ls.vm.tablePreviewFields(context, uri, node, base, partial)
    local ast = assert(context.vm.files[uri])
    local groups, complete = previewFixedWrites(context, uri, ast, node, base, 'table', partial)
    local fields, optional = {}, nil
    for key, value in pairs(base) do
        if not dynamicRawKey(key) and not ls.vm.asUnion(key) then
            fields[key] = value
        else
            complete = false
        end
    end
    local updated = groups
    if not partial then
        local origin, returns, literal = returnedTablePoints(context, uri, ast, node, base)
        if origin and returns and literal then
            complete = previewReturnedFields(context, origin, returns, literal, fields) and complete
            updated = fields
        end
    end
    for key, group in pairs(groups) do
        local value, ready = evaluateRawField(context, uri, ast, node, fields, key, false, { writes = group })
        if not ready then value = ls.vm.typeValue('any') end
        fields[key] = value
    end
    for key in pairs(updated) do
        local value = fields[key]
        if ls.vm.asUnion(value) then
            local present, hasValue, hasNil = ls.vm.splitNil(value)
            if hasValue and hasNil then
                optional = optional or {}
                optional[key] = true
                fields[key] = present
            end
        end
    end
    if (partial or not complete) and next(fields) == nil then return nil end
    return fields, optional
end

---@async
---@param requested table<VM.FlowKey, true>
---@param key VM.Value
---@return boolean
local function disjointIndex(requested, key)
    if type(key) ~= 'table' then return true end
    for selected in pairs(requested) do
        if canMatch(key, selected) ~= false then return false end
    end
    return true
end

---@alias VM.ModuleExport { partial?: boolean, initialized?: table<integer|table, VM.Type> }

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param value? VM.Value
---@param nodes? table<table, integer>
---@param seen? table<table, VM.Type>
---@param readPoint? integer
---@param includeNilWrites? boolean
---@param callOrigin? integer 已确认指向当前原表的局部调用结果
---@param moduleExport? VM.ModuleExport
---@param requested? table<VM.FlowKey, true>
---@param indexed? boolean
---@return VM.Value? value
---@return boolean complete
local function evaluateTableValue(context, uri, ast, value, nodes, seen, readPoint, includeNilWrites, callOrigin, moduleExport, requested, indexed)
    if indexed and ls.vm.isSpeculative(value) then
        local literal = ls.vm.speculativeBase(value)
        if type(literal) == 'table' and not getmetatable(literal) and context.vm.tableSources[literal] then
            if context.vm.tableSources[literal].partialFields then return value, true end
            local record, ready = evaluateTableValue(context, uri, ast, literal, nodes, seen,
                nodes?[value] or readPoint, includeNilWrites, nil, nil, nil, true)
            if not ready then return nil, false end
            return ls.vm.speculate(record), true
        end
    end
    local union = ls.vm.asUnion(value)
    if union then
        local members = ls.vm.createUnion()
        for _, member in union:each() do
            local point = indexed and union.speculative and ls.vm.isSpeculative(member) and nodes?[value] or readPoint
            local abstract, complete = evaluateTableValue(
                context, uri, ast, member, nodes, seen, point, includeNilWrites, nil, moduleExport, nil, indexed
            )
            if not complete then
                return nil, false
            end
            members:add(abstract)
        end
        return members:result(), true
    end
    local origin = moduleExport and ls.vm.asType(value)?.fieldInitializer
    if moduleExport and origin and (origin.uri == uri or origin.literal) then
        local key = origin.literal or origin.node
        local exported = moduleExport.initialized?[key]
        if exported then return exported, true end
        exported = ls.vm.createType('table')
        moduleExport.initialized = moduleExport.initialized or {}
        moduleExport.initialized[key] = exported
        local literal = ls.vm.declaredTableLiteral(context, uri, ast, readPoint, value)
        if literal then
            local record, ready = evaluateTableValue(
                context, uri, ast, literal, nodes, seen, readPoint, includeNilWrites, nil, moduleExport, nil, indexed
            )
            if ready then exported.exportRecord = ls.vm.asType(record) end
        end
        if not exported.exportRecord then moduleExport.partial = true end
        return exported, true
    end
    if type(value) ~= 'table' or getmetatable(value) ~= nil
    or ls.vm.asType(value) or ls.vm.isFunctionSignature(value) then
        return value, true
    end
    local nestedExport = moduleExport and seen ~= nil
    seen = seen or {}
    if seen[value] then
        return seen[value], true
    end
    local nodeId = nodes?[value] or readPoint
    local source = context.vm.tableSources[value]
    if indexed and source?.partialFields then return nil, false end
    if moduleExport and source?.partialFields then moduleExport.partial = true end
    local abstract = ls.vm.createType('table')
    if not requested then seen[value] = abstract end

    -- 这里仅接受确定的静态键。所有字段共享同一读点，按键分组后无需反复遍历控制流。
    ---@type table<VM.FlowKey, VM.ReachableFieldWrite[]>
    local writesByKey = {}
    local keys = {}
    for key in pairs(value) do
        if not requested or requested[key] then
            keys[key] = true
        elseif not disjointIndex(requested, key) then
            return nil, false
        end
    end
    local fresh = source?.uri == uri and source?.node == nodeId and not source?.instance
              and ast.kind[nodeId] == 'table'
    if nodeId and not fresh then
        local writes, complete = relevantFieldWrites(context, uri, ast, nodeId, value, nil, nil, nil, nil, callOrigin)
        if not complete or not writes then
            return nil, false
        end
        for _, write in ipairs(writes) do
            if write.unknownBase then return nil, false end
            if requested and not requested[write.key] then
                if not disjointIndex(requested, write.key) then return nil, false end
                goto continue
            end
            if write.conditional and not write.write.effect and not moduleExport then
                return nil, false
            end
            local key = write.key
            if type(key) ~= 'string' and type(key) ~= 'number' and type(key) ~= 'boolean' or key ~= key then
                if nestedExport then
                    moduleExport.partial = true
                    local unknown = ls.vm.createType('any')
                    seen[value] = unknown
                    return unknown, true
                end
                return nil, false
            end
            keys[key] = true
            local group = writesByKey[key] or {}
            group[#group+1] = write
            writesByKey[key] = group
            ::continue::
        end
    end

    local graph = source and source.uri == uri and context.vm:getBindings(uri) or nil
    local binding = source and graph?.tableClassBindings[source.node]
    local keepIndexes = moduleExport ~= nil or requested ~= nil or indexed == true
    local fieldKeys, last = fieldKey.tableKeys(keys, source, keepIndexes, moduleExport ~= nil and binding ~= nil)
    if not fieldKeys then return nil, false end
    ---@async
    local function readValue(key, definitions)
        if not nodeId or not keys[key] then
            return rawget(value, key), true, rawget(value, key) ~= nil
        end
        local fieldValue, complete, status = evaluateRawField(context, uri, ast, nodeId, value, key, true, {
            definitions = definitions,
            includeNilWrites = includeNilWrites,
            writes = writesByKey[key] or {},
            moduleExport = moduleExport,
        })
        if complete and status == 'unknown' then
            for _, entry in ipairs(writesByKey[key] or {}) do
                if entry.conditional and (entry.write.effect or moduleExport) then
                    return fieldValue, true, fieldValue ~= nil
                end
            end
        end
        if not complete or status == 'unknown' then
            if moduleExport then
                moduleExport.partial = true
                return ls.vm.typeValue('any'), true, true
            end
            return nil, false, false
        end
        return fieldValue, true, status == 'found'
    end
    local fields, indexers = {}, nil
    for _, key in ipairs(fieldKeys) do
        local definitions = {}
        local member, complete, found = readValue(key, definitions)
        if not complete then
            return nil, false
        end
        if found or type(key) ~= 'string' and next(definitions) then
            if not nodeId then
                local target = source?.fields[key]
                if source and target then
                    definitions[source.uri] = { target }
                end
            end
            member, complete = evaluateTableValue(
                context, uri, ast, member, nodes, seen, nodeId, includeNilWrites, nil, moduleExport, nil, indexed
            )
            if not complete then
                return nil, false
            end
            local sources = next(definitions) and definitions or nil
            if type(key) == 'string' then
                fields[#fields+1] = { name = key, value = member, sources = sources }
            else
                indexers = indexers or {}
                indexers[#indexers+1] = { key = key, value = member, sources = sources }
            end
        end
    end
    if indexed and indexers and source and graph and ls.vm.hasCapturedTableWrites(ast, graph, source.node) then
        return nil, false
    end
    abstract.indexers = indexers
    if last > 0 then
        local tuple = { n = last }
        local hasNumericValue = false
        local tupleWrites
        for index = 1, tuple.n do
            local definitions = moduleExport and writesByKey[index] and {}
            local member, complete, found = readValue(index, definitions)
            if definitions and next(definitions) then
                tupleWrites = tupleWrites or {}
                tupleWrites[index] = definitions
            end
            if not complete then
                return nil, false
            end
            if found then
                hasNumericValue = true
                member, complete = evaluateTableValue(
                    context, uri, ast, member, nodes, seen, moduleExport and nodeId or readPoint, includeNilWrites, nil, moduleExport, nil, indexed
                )
                if not complete then
                    return nil, false
                end
            end
            tuple[index] = member
        end
        if hasNumericValue or tupleWrites then
            abstract.tuple = tuple
            if moduleExport then
                abstract.tupleOrigins = { source = source, writes = tupleWrites }
            end
        end
    end
    abstract.fields = fields
    if source and source.uri == uri and not requested then
        context.vm.tableSources[abstract] = source
        local classNode = binding and graph?.classTypes[binding]
        if classNode and ast.data[classNode] then
            abstract.classOrigin = ls.vm.asType(ls.vm.evaluateNamedType(context.vm, uri, ast.data[classNode]))
            if moduleExport then
                for _, field in ipairs(fields) do
                    local child = ls.vm.asType(field.value)
                    if child and child.fields and not child.classOrigin and not child.classes
                    and context.vm.tableSources[child]?.uri == uri then
                        child.inferredFields = 'open'
                    end
                end
            end
        end
        if binding and graph and (graph.fieldWritesByNode[binding]
        or nestedExport and classInitializer.localTableClass(ast, graph, binding)) then
            local class, complete = classCall.tableType(context.vm, uri, graph.classTypes[binding])
            local named = complete and ls.vm.asType(class)
            if named and named.classes then
                named = ls.util.tableMerge(ls.vm.createType(named.type), named)
                classTable.attachExportRecord(context.vm, named, abstract)
                seen[value] = named
                return named, true
            end
        end
    end
    return abstract, true
end

--- 为依赖实参结构的类型表达式保留静态索引，包括嵌套的稀疏键。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param value? VM.Value
---@param nodes? table<table, integer>
---@param seen? table<table, VM.Type>
---@param readPoint? integer
---@return VM.Value?
---@return boolean
function ls.vm.evaluateIndexedArgument(context, uri, ast, value, nodes, seen, readPoint)
    return evaluateTableValue(context, uri, ast, value, nodes, seen, readPoint, nil, nil, nil, nil, true)
end

--- 普通表无法整体展开时，按本次类型索引需要的键读取实参，不复用局部记录。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param value table
---@param node integer
---@param keys table<VM.FlowKey, true>
---@return VM.Value?
---@return boolean
function ls.vm.evaluateArgumentIndexes(context, uri, ast, value, node, keys)
    local source = context.vm.tableSources[value]
    if not source or source.uri ~= uri or source.partialFields or source.returns then return nil, false end
    local graph = context.vm:getBindings(uri)
    if not graph or graph.tableClassBindings[source.node] or ls.vm.hasCapturedTableWrites(ast, graph, source.node) then
        return nil, false
    end
    return evaluateTableValue(context, uri, ast, value, nil, nil, node, nil, nil, nil, keys)
end

--- 将当前读点的普通表值及可确定字段写入抽象为记录或固定元组。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param value? VM.Value
---@param nodes? table<table, integer>
---@param seen? table<table, VM.Type>
---@param readPoint? integer
---@param includeNilWrites? boolean
---@param callOrigin? integer 已确认指向当前原表的局部调用结果
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateTableValue(context, uri, ast, value, nodes, seen, readPoint, includeNilWrites, callOrigin)
    return evaluateTableValue(context, uri, ast, value, nodes, seen, readPoint, includeNilWrites, callOrigin)
end

--- 导出已知表构造式的静态成员及来源，部分求值的记录不能缓存。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param literal table
---@param point? integer
---@return VM.Type? record
---@return boolean cacheable
function ls.vm.exportTableRecord(context, uri, ast, literal, point)
    ---@type VM.ModuleExport
    local export = {}
    local fields, complete = evaluateTableValue(context, uri, ast, literal, nil, nil, point, nil, nil, export)
    if not complete then return nil, false end
    return ls.vm.asType(fields), not export.partial
end

--- 给宽泛表的返回值附上返回点已知的成员，不改变原声明的写入契约。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param result integer
---@param value? VM.Value
---@param inferredReturn? boolean
---@return VM.Type?
---@return boolean? cacheable
function ls.vm.exportDeclaredTable(context, uri, ast, result, value, inferredReturn)
    local literal = ls.vm.declaredTableLiteral(context, uri, ast, result, value)
    if not literal then return nil end
    while ast.kind[result] == 'paren' do result = ast.first[result] end
    local record, cacheable = ls.vm.exportTableRecord(context, uri, ast, literal, result)
    if not record then return nil end
    local exported = ls.vm.createType('table')
    exported.exportRecord = record
    local source = inferredReturn and context.vm.tableSources[literal]
    if source and not source.partialFields then
        exported.fieldInitializer = { uri = source.uri, node = source.node, literal = literal }
    end
    return exported, cacheable
end

--- 只在模块边界公开原表的类身份，局部别名和写入仍共享具体表。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param value? VM.Value
---@param result integer
---@return VM.Value?
---@return boolean
function ls.vm.evaluateModuleValue(context, uri, ast, value, result)
    local store = context.cache
    local exported, cacheable = ls.vm.exportDeclaredTable(context, uri, ast, result, value)
    if exported then
        if cacheable and not next(context.active[uri] or {}) then
            store.observedModules[uri] = exported
        end
        return exported, true
    end
    local binding, _, origin = fieldReceiver.localClass(context, uri, ast, result, value)
    ---@type VM.ModuleExport
    local moduleExport = {}
    local fields, complete = evaluateTableValue(context, uri, ast, value, nil, nil, result, nil, nil, moduleExport)
    if not complete and type(value) == 'table' and context.vm.tableSources[value]?.partialFields then return nil, false end
    if complete then fields = classTable.exportMembers(context, uri, ast, fields, result) end
    if binding then
        local name = ast.data[binding.node]
        if type(name) == 'string' then
            local classes = context.vm:getBoundClasses(uri, uri, binding.node)
            local class = ls.vm.createType(name, classes)
            class.owner = context.vm
            class.generation = context.vm.valueGeneration
            -- 类声明覆盖同名初始化项，其他成员保留具体值和跳转来源。
            local record = ls.vm.asType(fields)
            classTable.attachExportRecord(context.vm, class, record)
            if origin and record then
                class = classExport.apply(context.vm, uri, result, origin, class, record)
            end
            -- 部分字段尚在求值时仍可展示类名，但不能固化缺少成员的导出记录。
            if complete and not moduleExport.partial and not next(context.active[uri] or {}) then
                store.observedModules[uri] = class
            end
            return class, true
        end
    end
    local record = complete and ls.vm.asType(fields)
    if record and record.fields and ast.kind[result] == 'read' then
        local graph = assert(context.vm:getBindings(uri))
        if next(graph.tableClassBindings) then
            local name = ls.vm.sharedGlobalName(graph, ast, result)
            local source = graph.definitions[result] or name and context.vm:getSoleGlobalWrite(uri, name)
            if source then fields = classExport.apply(context.vm, uri, result, source, record, record) end
        end
    end
    if record and record.fields and type(value) == 'table' and not getmetatable(value)
    and context.vm.tableSources[value]?.uri == uri and not moduleExport.partial
    and not context.recursionCount and not next(context.active[uri] or {}) then
        store.observedModules[uri] = ls.vm.asType(fields)
    end
    return fields, complete
end

return {
    previewFixedWrites = previewFixedWrites,
}
