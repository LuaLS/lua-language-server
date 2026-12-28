local ARRAY_ELEMENT_LIMIT = 512

local guide = require 'parser.guide'
---@type VM.AnnotationHelpers
local annotation = require 'vm.annotation'
local fieldKey = require 'vm.field-key'
local returnedTable = require 'vm.returned-table'
local selectWrites = require 'vm.field-write-index'
local namespaceField = require 'vm.namespace-field'
local appendFlow = require 'vm.flow-append'
local matchesDynamicField = fieldKey.matchesDynamicField
local isDynamicFieldKey = fieldKey.isDynamicFieldKey
local classField = require 'vm.class-field'
local classTable = require 'vm.class-table'
local classCall = require 'vm.generic-class-call'
local classExport = require 'vm.class-export'
local globalAlias = require 'vm.global-alias'
local metaMember = require 'vm.meta-member'
local classInitializer = require 'vm.class-initializer'
local readsExportedTable = require 'vm.table-escape'
local fieldEntries = classField.fieldEntries
local basicTypeClasses = classField.basicTypeClasses
local classFieldNames = classField.classFieldNames
local evaluateClassField = classField.evaluateClassField
local getClassFieldValues = classField.getClassFieldValues

---@alias VM.FieldStatus 'found'|'missing'|'unknown'

---@async evaluate
---@param union VM.Union
---@param queryStatus? boolean
---@param evaluate fun(key?: VM.Value): VM.Value?, boolean, VM.FieldStatus
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
local function evaluateFieldKeyUnion(union, queryStatus, evaluate)
    local values = ls.vm.createUnion()
    local status
    for _, member in union:each() do
        local value, complete, memberStatus = evaluate(member)
        if queryStatus then
            if memberStatus == 'unknown' or status and status ~= memberStatus then
                return nil, false, 'unknown'
            end
            status = memberStatus
        elseif not complete then
            return nil, false, 'unknown'
        else
            values:add(value)
        end
    end
    if queryStatus then
        return nil, false, status or 'unknown'
    end
    return values:result(), true, 'unknown'
end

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
            local value = field.value
            if field.optional then
                local members = ls.vm.createUnion()
                members:add(value)
                members:add(nil)
                value = members:result()
            end
            return value, true, 'found'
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
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver? integer
---@return VM.Value? key
---@return boolean complete
local function evaluateFieldKey(context, uri, ast, receiver)
    local keyNode = ast.next[receiver]
    if ast.kind[keyNode] == 'field-name' then
        return ast.data[keyNode], true
    end
    local key, complete = ls.vm.evaluateNode(context, uri, keyNode)
    if not complete then
        return nil, false
    end
    return ls.vm.expandAliases(key)
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node? integer
---@return boolean
local function isMissingDefaultGlobalKey(context, uri, ast, node)
    if not node or ast.kind[node] ~= 'read' then
        return false
    end
    local vm = context.vm
    local graph = assert(vm:getGraph(uri))
    if  graph.definitions[node]
    or  graph.environments[node] ~= true
    or  graph.environmentBindings[node] then
        return false
    end
    local sources = graph.implicitEnvironmentReads[node]
    if sources == false or sources and (#sources ~= 1 or sources[1] ~= 0) then
        return false
    end
    return not vm:hasSharedEnvironmentDeclaration(uri, ast.data[node])
end

---@async
---@param value? VM.Value
---@return VM.FieldStatus
local function rawFieldStatus(value)
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then
        return 'unknown'
    end
    value = expanded
    if value == nil then
        return 'missing'
    end
    local abstract = ls.vm.asType(value)
    local members = ls.vm.asUnion(value)
    if members then
        for _, member in members:each() do
            if rawFieldStatus(member) ~= 'found' then
                return 'unknown'
            end
        end
    elseif abstract?.type == 'any' or abstract?.type == 'never' then
        return 'unknown'
    end
    return 'found'
end

---@param value? VM.Value
---@param base table
---@return boolean
local function mayReferToTable(value, base)
    if rawequal(value, base) or ls.vm.asType(value) then
        return true
    end
    local union = ls.vm.asUnion(value)
    if union then
        for _, member in union:each() do
            if mayReferToTable(member, base) then
                return true
            end
        end
    end
    return false
end

--- 判断一次写入是否比当前写入执行得更晚；同一流点内按源码位置取舍。
---@param candidate VM.ReachableFieldWrite
---@param current VM.ReachableFieldWrite
---@return boolean
local function laterWrite(candidate, current)
    if candidate.rank and current.rank and candidate.rank ~= current.rank then
        return candidate.rank < current.rank
    end
    return (candidate.finish or 0) > (current.finish or 0)
end

---@param key? VM.Value
---@return boolean
local function dynamicRawKey(key)
    return type(key) == 'table' and (isDynamicFieldKey(key) or ls.vm.asType(key)?.classes ~= nil or ls.vm.isFunctionSignature(key))
end

---@param graph VM.Graph
---@param ast LuaParser.Ast
---@param read integer
---@param writes VM.ReachableFieldWrite[]
---@return VM.ReachableFieldWrite?
local function stableKeyWrite(graph, ast, read, writes)
    local receiver = ast.first[read]
    local key = ast.next[receiver]
    if ast.kind[key] ~= 'read' or ast.kind[receiver] ~= 'read' then return nil end
    local binding = graph.definitions[key]
    local owner = graph.definitions[receiver]
    if not binding or not owner or graph.reassignedLocals[binding] or graph.capturedWrites[binding]
    or graph.reassignedLocals[owner] or graph.capturedWrites[owner] then
        return nil
    end
    local scope = graph.fieldReadScopes[read] or ast.root
    local cover
    for _, entry in ipairs(writes) do
        local write = entry.write
        if not entry.conditional and not entry.unknownBase and entry.initializer ~= false and write.scope == scope
        and not write.effect and not write.castActions then
            local target = ast.first[write.target]
            local index = ast.next[target]
            if graph.definitions[index] == binding and graph.definitions[target] == owner
            and (not cover or laterWrite(entry, cover)) then
                cover = entry
            end
        end
    end
    return cover
end

---@type async fun(context: VM.Evaluation, uri: Uri, ast: LuaParser.Ast, write: VM.FieldWrite, receiver: integer): VM.Value?, boolean
local callReceiver

---@alias VM.ReachableFieldWrite { key: VM.Value, write: VM.FieldWrite, initializer: integer|boolean, effectValue?: VM.Value, returnIndex?: integer, finish: integer, loop?: integer, conditional?: true, unknownBase?: true, rank?: integer, coveredBy?: table<VM.FieldWrite, true>, branch?: true, proof?: VM.BranchProof }

---@param context VM.Evaluation
---@param uri Uri
---@param base table
---@return VM.Evaluation
local function fieldReadContext(context, uri, base)
    local source = context.vm.tableSources[base]
    if not source or not source.fieldLiterals or source.uri ~= uri then return context end
    if context.fieldQuery?.values[uri]?[source.node] == base then return context end
    local prior = { __index = source.fieldLiterals }
    local query = { uri = uri, values = { [uri] = setmetatable({}, prior) }, literals = setmetatable({}, prior) }
    return setmetatable({ fieldQuery = query }, { __index = context })
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param base table
---@param readKey? VM.Value
---@param currentFunctionOnly? boolean
---@param requireCertain? boolean
---@param sequence? boolean
---@param callOrigin? integer
---@param preview? 'table'|'aliases' 预览可跳过未解析的写入，补全别名只查以名字为接收者的写入
---@return VM.ReachableFieldWrite[]? writes
---@return boolean complete
local function relevantFieldWrites(context, uri, ast, nodeId, base, readKey, currentFunctionOnly, requireCertain, sequence, callOrigin, preview)
    local graph = assert(context.vm:getGraph(uri))
    local offset = guide.getRange(ast, nodeId)
    local readScope = graph.fieldReadScopes[nodeId] or graph.localOwners[nodeId] or ast.root
    local receiverContext = fieldReadContext(context, uri, base)
    local scopes = {}
    local scope = readScope
    while scope do
        scopes[scope] = true
        scope = graph.fieldScopeParents[scope]
    end
    local writes = {}
    ---@async
    ---@param write VM.FieldWrite
    ---@param conditional? boolean
    ---@param rank? integer 离读点的流点距离，越小表示执行越晚
    ---@param coveredBy? table<VM.FieldWrite, true> 该读点路径上必然覆盖这次写入的确定写入
    ---@param rebindings? table<integer, true>
    ---@param branch? VM.BranchCoverage
    ---@return boolean complete
    local function add(write, conditional, rank, coveredBy, rebindings, branch)
        if branch == 'overwritten' and conditional or type(branch) == 'table' and branch.keys?[readKey] then return true end
        if currentFunctionOnly and write.scope ~= readScope then
            return true
        end
        local environmentWrite = ast.kind[write.target] == 'read' or ast.kind[write.target] == 'name'
        local receiver = write.receiver or environmentWrite and graph.environments[write.target] or ast.first[write.target]
        if preview == 'aliases' and (environmentWrite or ast.kind[receiver] ~= 'read') then
            return true
        end
        if type(readKey) == 'string' and not write.effect and not environmentWrite then
            local fixed = ls.vm.getFixedFieldKey(ast, receiver)
            if fixed ~= readKey and (fixed ~= nil or appendFlow.isAppendIndex(ast, receiver)) then
                return true
            end
        end
        local writtenBase, baseComplete
        if callOrigin and callOrigin == ls.vm.callResultOrigin(ast, graph, receiver) then
            writtenBase, baseComplete = base, true
        elseif environmentWrite then
            writtenBase, baseComplete = ls.vm.evaluateReadEnvironment(context, uri, write.target)
        elseif write.receiverSite and receiver then
            writtenBase, baseComplete = callReceiver(receiverContext, uri, ast, write, receiver)
        elseif type(receiver) == 'number' then
            writtenBase, baseComplete = ls.vm.evaluateNode(receiverContext, uri, receiver)
        else
            return false
        end
        if writtenBase == context.vm.environment then
            return true
        end
        local abstract = ls.vm.asType(writtenBase)
        if abstract and ls.vm.declaredTableLiteral(context, uri, ast, receiver, abstract, base) then
            writtenBase = base
            abstract = nil
        end
        if abstract?.prototype and not rawequal(writtenBase, base) and context.vm.tableSources[base] then
            return true
        end
        if write.methodVisibility and abstract?.classes then
            local owner = graph.definitions[receiver]
            if owner and graph.classTypes[owner] and not graph.declaredInitializers[owner] and not graph.reassignedLocals[owner] then
                return true
            end
        end
        local unknownBase = not baseComplete
            or abstract and (abstract.type == 'any' or abstract.type == 'unknown'
                or abstract.type == 'table' or abstract.classes ~= nil)
        local members = ls.vm.asUnion(writtenBase)
        local matches = rawequal(writtenBase, base)
        if members then
            local memberMatch = false
            for _, member in members:each() do
                if rawequal(member, base)
                or ls.vm.asType(member)?.fieldInitializer and ls.vm.declaredTableLiteral(context, uri, ast, receiver, member, base) then
                    memberMatch = true
                    break
                end
            end
            matches = memberMatch
            local readReceiver = sequence and nodeId or ast.first[nodeId]
            local readBinding = readReceiver and ast.kind[readReceiver] == 'read' and graph.definitions[readReceiver]
            local writeBinding = receiver and ast.kind[receiver] == 'read' and graph.definitions[receiver]
            local readSources = readReceiver and graph.valueReads[readReceiver]
            local writeSources = receiver and graph.valueReads[receiver]
            local sameRead = readBinding and readBinding == writeBinding and readSources and writeSources
                          and #readSources == #writeSources
            if sameRead and readSources and writeSources then
                for index, source in ipairs(readSources) do
                    if source ~= writeSources[index] then
                        sameRead = false
                        break
                    end
                end
            end
            if not conditional and not environmentWrite and memberMatch and members.n > 1 then
                if rebindings then
                    for source in pairs(rebindings) do
                        local value, complete = ls.vm.evaluateLocalSource(context, uri, graph, source)
                        if not complete or mayReferToTable(value, base) then
                            conditional = true
                            break
                        end
                    end
                else
                    conditional = not sameRead
                end
            end
        end
        if sequence then
            local binding = graph.definitions[nodeId]
            local direct = binding and graph.definitions[receiver] == binding and not graph.reassignedLocals[binding]
            if not direct and not rawequal(writtenBase, base) then return true end
            matches, unknownBase = true, false
        elseif not matches and unknownBase and graph.environmentBindings[nodeId] then
            local binding = environmentWrite and graph.environmentBindings[write.target] or graph.definitions[receiver]
            matches = binding == graph.environmentBindings[nodeId]
        end
        if matches then
            if requireCertain and (unknownBase or conditional) then return false end
            local function emit(key, value, optional)
                writes[#writes+1] = {
                    key = key,
                    write = write,
                    initializer = write.initializer,
                    effectValue = value,
                    returnIndex = write.returnIndex,
                    finish = write.finish,
                    loop = write.loop,
                    conditional = conditional or optional or nil,
                    unknownBase = unknownBase or nil,
                    rank = rank,
                    coveredBy = coveredBy,
                    branch = branch == 'last' or nil,
                    proof = type(branch) == 'table' and branch.proof and not unknownBase
                        and rawequal(writtenBase, base) and context.vm.tableSources[base] and branch.proof or nil,
                }
            end
            if write.effect then
                return ls.vm.expandSignatureWrite(context, uri, ast, write, emit)
            elseif environmentWrite then
                emit(ast.data[write.target])
            else
                local key, complete = evaluateFieldKey(context, uri, ast, assert(ast.first[write.target]))
                if not complete or key == nil then return false end
                emit(key)
            end
        end
        return true
    end
    local complete = true
    local reachable = graph.fieldReadWrites[nodeId]
    local values = not sequence and not callOrigin and not receiverContext.fieldQuery and context.vm.values[uri] or nil
    if reachable then
        for _, entry in ipairs(selectWrites(ast, reachable, readKey, values, base)) do
            if not add(entry.write, entry.conditional, entry.rank, entry.coveredBy, entry.rebindings, entry.branch) then
                if not preview then return nil, false end
                complete = false
            end
        end
        if currentFunctionOnly or not graph.fieldScopeParents[readScope] then return writes, complete end
    end
    local fieldWrites = selectWrites(ast, graph.fieldWrites, readKey, values, base)
    local callWrites = graph.rootFieldCallWrites or {}
    for index = #fieldWrites + #callWrites, 1, -1 do
        local write = index > #fieldWrites and callWrites[index - #fieldWrites] or fieldWrites[index]
        if  scopes[write.scope]
        and (not reachable or write.scope ~= readScope) then
            local inLoop = false
            if write.loop then
                local start, finish = guide.getRange(ast, write.loop)
                inLoop = offset >= start and offset < finish
            end
            local inInitializer = false
            local initializer = write.initializer
            if type(initializer) == 'number' and ast.kind[initializer] == 'function' then
                local start, finish = guide.getRange(ast, initializer)
                inInitializer = offset >= start and offset < finish
            end
            if  write.finish <= offset
            or  inLoop
            or  inInitializer
            or  graph.deferredRootFieldWrites?[nodeId] == write
            or  graph.fieldScopeHasJumps[write.scope]
            then
                local conditional = write.conditional or inLoop or graph.fieldScopeHasJumps[write.scope]
                if not add(write, conditional) then
                    if not preview then return nil, false end
                    complete = false
                end
            end
        end
    end
    return writes, complete
end

---@param vm VM
---@param base table
---@return Uri? origin
---@return integer[]? returns
---@return table? literal
local function previousReturn(vm, base)
    local source = vm.tableSources[base]
    return source?.instance?.uri, source?.returns, source?.returnedBase
end

---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param base table
---@return Uri? origin
---@return integer[]? returns
---@return table? literal
local function returnedTablePoints(context, uri, ast, nodeId, base)
    local source = context.vm.tableSources[base]
    local returns = source?.returns
    local instance = source?.instance
    if not instance or not returns then return nil end
    if instance.uri == uri and returns[1] then
        local graph = assert(context.vm:getGraph(uri))
        local origin = instance.owner
        local scope = graph.fieldReadScopes[nodeId] or graph.localOwners[nodeId] or ast.root
        while scope do
            if scope == origin then
                return nil
            end
            scope = graph.fieldScopeParents[scope]
        end
    end
    return instance.uri, returns, source?.returnedBase
end

---@async
---@param vm VM
---@param uri Uri
---@param write VM.FieldWrite
---@return VM.Value? value
---@return boolean complete
local function evaluateFieldWriteType(vm, uri, write)
    if write.declaredType then
        if vm.graphs[uri]?.metaOverloads?[write.initializer] then
            return vm:evaluateFieldWrite(uri, write.target)
        end
        return ls.vm.evaluateDeclaredFieldType(vm, uri, write.declaredType, write.initializer)
    end
    local any = ls.vm.typeValue('any')
    return ls.vm.createIndexTable(any, any), true
end

---@param graph VM.Graph
---@param scope integer
---@param ancestor integer
---@return boolean
local function insideScope(graph, scope, ancestor)
    local parent = graph.fieldScopeParents[scope]
    while parent do
        if parent == ancestor then return true end
        parent = graph.fieldScopeParents[parent]
    end
    return false
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param base table
---@param key string
---@return boolean
---@return boolean? later
local function hasOtherFieldWriter(context, uri, ast, node, base, key)
    local targets = context.vm.fileDeclarations[uri]?['field-write:' .. key]
    if not targets then return false end
    local graph = assert(context.vm:getGraph(uri))
    local scope = graph.fieldReadScopes[node]
    if not scope or scope == ast.root then return false end
    local other = false
    for _, target in ipairs(targets) do
        local write = graph.fieldWritesByNode[target]
        local receiver = ast.first[target]
        if  write and write.scope ~= scope and ast.kind[receiver] == 'read'
        and type(write.initializer) == 'number' and ast.kind[write.initializer] ~= 'nil'
        and not insideScope(graph, write.scope, scope) then
            local outer = insideScope(graph, scope, write.scope)
            if not outer or ls.vm.isGuardedFieldRead(graph, node) and guide.getRange(ast, target) > guide.getRange(ast, node) then
                local owner, known = ls.vm.evaluateNode(context, uri, receiver)
                if known and rawequal(owner, base) then
                    if outer then return true, true end
                    other = true
                end
            end
        end
    end
    return other
end

---@param ast LuaParser.Ast
---@param node integer
---@param write VM.FieldWrite
---@return boolean
local function isPreviousIterationClear(ast, node, write)
    if not write.loop or type(write.initializer) ~= 'number' or ast.kind[write.initializer] ~= 'nil' then
        return false
    end
    local offset = guide.getRange(ast, node)
    return write.finish > offset and guide.getRange(ast, write.loop) <= offset
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding integer
---@param scope integer
---@param key integer
---@param outer VM.FieldWrite
---@return boolean
local function reachesCapturedKey(ast, graph, binding, scope, key, outer)
    local param = graph.parameters[key]
    if  not param or param.functionNode ~= scope or graph.castTargets[key]
    or graph.reassignedLocals[key] or graph.capturedWrites[key] then
        return false
    end
    local argument, site = ls.vm.uniqueCallArgument(ast, graph, scope, param.index)
    if  not argument or not site or ast.kind[argument] ~= 'read'
    or graph.readOwners[site] ~= outer.scope or outer.finish > guide.getRange(ast, site) then
        return false
    end
    local source = graph.definitions[argument]
    if  not source or graph.definitions[ast.next[ast.first[outer.target]]] ~= source
    or graph.reassignedLocals[source] or graph.capturedWrites[source] or graph.castTargets[source] then
        return false
    end
    local found = false
    for _, candidate in ipairs(graph.fieldReadWrites[site] or {}) do
        local write = candidate.write
        if write == outer then
            found = true
        else
            local receiver = write.receiver or ast.first[write.target]
            local other = graph.definitions[receiver]
            local init = other and graph.declaredInitializers[other]
            if type(init) == 'number' and graph.definitions[init] == binding then
                return false
            end
        end
    end
    return found
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param key? VM.Value
---@return boolean
---@return VM.Value?
local function capturedTableRead(context, uri, ast, node, key)
    local receiver = ast.first[node]
    if not receiver or ast.kind[receiver] ~= 'read' or key == nil then return false end
    local graph = assert(context.vm:getGraph(uri))
    local binding = graph.definitions[receiver]
    local scope = graph.fieldReadScopes[node]
    if  not binding or not scope or scope == ast.root or graph.localOwners[binding] == scope
    or graph.declaredTypes[binding] or graph.classTypes[binding]
    or graph.implicitMethodReads[receiver] or graph.reassignedLocals[binding] or graph.capturedWrites[binding] then
        return false
    end
    local keyBinding = graph.definitions[ast.next[receiver]]
    if keyBinding and not graph.reassignedLocals[keyBinding] and not graph.capturedWrites[keyBinding] then
        for _, entry in ipairs(graph.fieldReadWrites[node] or {}) do
            local write = entry.write
            local owner = ast.first[write.target]
            if  graph.definitions[owner] == binding and graph.definitions[ast.next[owner]] == keyBinding
            and type(write.initializer) == 'number' and ast.kind[write.initializer] == 'nil'
            and not isPreviousIterationClear(ast, node, write) then
                return false
            end
        end
    end
    local outer, ambiguous
    for _, write in ipairs(graph.fieldWrites or {}) do
        local owner = ast.first[write.target]
        if  write.scope ~= scope and ast.kind[owner] == 'read' and graph.definitions[owner] == binding
        and not graph.implicitMethodReads[owner] then
            if write.scope == graph.localOwners[binding] then
                ambiguous = outer ~= nil
                outer = write
            elseif type(write.initializer) == 'number' and ast.kind[write.initializer] ~= 'nil'
            and not insideScope(graph, scope, write.scope) and not insideScope(graph, write.scope, scope) then
                local index, resolved = evaluateFieldKey(context, uri, ast, owner)
                if not resolved or matchesDynamicField(key, index) ~= false then
                    return true
                end
            end
        end
    end
    if  not outer or ambiguous or not keyBinding or not appendFlow.capturedEmptyTable(ast, graph, receiver)
    or outer.effect or outer.castActions or outer.declaredType or outer.finish <= guide.getRange(ast, node) then
        return false
    end
    local initializer = outer.initializer
    if  type(initializer) ~= 'number' or ast.kind[initializer] == 'nil'
    or not reachesCapturedKey(ast, graph, binding, scope, keyBinding, outer) then
        return false
    end
    local value, complete = ls.vm.evaluateNode(context, uri, initializer, outer.returnIndex)
    if not complete or value == nil then return false end
    local values = ls.vm.createUnion()
    values:add(value)
    values:add(ls.vm.speculate(nil))
    return true, values:result()
end

---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@param base table
---@return boolean
local function mayPersistBetweenCalls(vm, uri, ast, graph, node, base)
    local scope = graph.fieldReadScopes[node]
    if not scope or scope == ast.root then return false end
    local source = vm.tableSources[base]
    if not source then return false end
    if source.uri == uri then
        local start, finish = guide.getRange(ast, scope)
        local origin = guide.getRange(ast, source.node)
        if origin >= start and origin < finish then return false end
    end
    local receiver = ast.first[node]
    local root = ast.first[receiver]
    local name = ls.vm.getFixedFieldKey(ast, root)
    for _, entry in ipairs(graph.fieldReadWrites[receiver] or {}) do
        local write = entry.write
        if not entry.conditional and write.scope == scope and ast.kind[write.initializer] == 'table' then
            local target = ast.first[write.target]
            if graph.implicitMethodReads[target] and graph.definitions[target] == graph.definitions[root]
            and ls.vm.getFixedFieldKey(ast, target) == name then
                return false
            end
        end
    end
    return true
end

---@async
---@param left? VM.Value
---@param right? VM.Value
---@return boolean?
local function canMatch(left, right)
    if rawequal(left, right) then
        return true
    end
    if dynamicRawKey(left) or dynamicRawKey(right)
    or ls.vm.asUnion(left) or ls.vm.asUnion(right) then
        if left == nil then
            return false
        end
        return matchesDynamicField(left, right)
    end
    return false
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param base table
---@param key? VM.Value
---@param matching? VM.ReachableFieldWrite[]
---@return boolean unknown
local function collectInstanceWrites(context, uri, ast, node, base, key, matching)
    local receiver = ast.first[node]
    if ast.kind[receiver] ~= 'field' then return false end
    local graph = assert(context.vm:getGraph(uri))
    local root = ast.first[receiver]
    local name = ast.data[ast.next[root]]
    local binding = graph.implicitMethodReads[root] and graph.definitions[root]
    local scope = graph.fieldReadScopes[node]
    local offset = binding and ls.vm.getFixedFieldKey(ast, root) ~= nil and guide.getRange(ast, node)
    if matching then
        if  not offset or graph.reassignedLocals[binding]
        or not mayPersistBetweenCalls(context.vm, uri, ast, graph, node, base) then
            return false
        end
    end
    local persistent
    for _, write in ipairs(graph.fieldWrites or {}) do
        local owner = ast.first[write.target]
        local initializer = write.initializer
        if  (write.scope ~= scope or not matching and offset and write.finish > offset)
        and ast.kind[owner] == 'field' and ast.data[ast.next[ast.first[owner]]] == name
        and type(initializer) == 'number' and ast.kind[initializer] ~= 'nil'
        and (not matching or ls.vm.getFixedFieldKey(ast, owner) == nil) then
            local target = ast.first[owner]
            local sameBinding = binding and not graph.reassignedLocals[binding]
                            and graph.implicitMethodReads[target] and graph.definitions[target] == binding
            local other, known
            if matching or write.scope == scope then
                sameBinding = sameBinding and ls.vm.getFixedFieldKey(ast, target) == name
            end
            if write.scope == scope then
                if sameBinding and persistent == nil then
                    persistent = mayPersistBetweenCalls(context.vm, uri, ast, graph, node, base)
                end
                sameBinding = sameBinding and persistent
            elseif not sameBinding then
                other, known = ls.vm.evaluateNode(context, uri, owner)
            end
            if sameBinding or known and rawequal(base, other) then
                local index, resolved = evaluateFieldKey(context, uri, ast, owner)
                if not resolved then return true end
                local matched = canMatch(key, index)
                if matched == nil then return true end
                if matched then
                    if not matching or index == nil then return true end
                    matching[#matching+1] = {
                        key = index,
                        write = write,
                        initializer = initializer,
                        returnIndex = write.returnIndex,
                        finish = write.finish,
                        conditional = true,
                    }
                end
            end
        end
    end
    return false
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param node integer
---@param base table
---@param key? VM.Value
---@param queryStatus? boolean
---@return VM.Value?
local function exposedElement(context, uri, node, base, key, queryStatus)
    local vm = context.vm
    local origin, published = classTable.origin(vm, uri, node, base)
    if not origin or not published then return nil end
    local any = ls.vm.typeValue('any')
    if queryStatus then return any end
    local ast = assert(vm.files[origin])
    local graph = assert(vm:getBindings(origin))
    local writes = classTable.entries(ast, graph, published)
    if not writes then return any end
    local values = ls.vm.createUnion()
    for _, write in ipairs(writes) do
        if origin == uri and graph.fieldReadScopes[node] == write.scope then goto continue end
        local initializer = write.initializer
        if type(initializer) ~= 'number' or ast.kind[initializer] == 'nil' then goto continue end
        local index, resolved = evaluateFieldKey(context, origin, ast, ast.first[write.target])
        if resolved and canMatch(key, index) == false then goto continue end
        local value, complete
        if write.declaredType then
            value, complete = evaluateFieldWriteType(vm, origin, write)
        else
            value, complete = vm:evaluateFieldWrite(origin, write.target)
            if complete then
                value = classTable.external(vm, origin, ast, graph, write, value, origin == uri and node or nil)
            end
        end
        if not complete then return any end
        values:add(value)
        ::continue::
    end
    if values.n == 0 then return any end
    values:add(ls.vm.speculate(nil))
    return values:result()
end

---@alias VM.RawFieldOptions {
---    writes?: VM.ReachableFieldWrite[],
---    definitions?: VM.Declarations,
---    includeNilWrites?: boolean,
---    atReturn?: boolean,
---    reuseInitial?: boolean,
---    initial?: { value?: VM.Value, uncertain: boolean, covered: boolean },
---    captured?: boolean,
---    declared?: VM.Value,
---    initializers?: table<any, integer>,
---    moduleExport?: VM.ModuleExport,
---}

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param base table
---@param key? VM.Value
---@param queryStatus? boolean
---@param options? VM.RawFieldOptions
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
---@return boolean? covered
local function evaluateRawField(context, uri, ast, nodeId, base, key, queryStatus, options)
    local definitions = options?.definitions
    local includeNilWrites = options?.includeNilWrites
    local atReturn = options?.atReturn
    local union = ls.vm.asUnion(key)
    if union then
        return evaluateFieldKeyUnion(union, queryStatus, function (member) ---@async
            if member == nil and not options and not queryStatus and classTable.origin(context.vm, uri, nodeId, base) then
                return ls.vm.speculate(nil), true, 'unknown'
            end
            local nested = options and { includeNilWrites = includeNilWrites, atReturn = atReturn }
            return evaluateRawField(context, uri, ast, nodeId, base, member, queryStatus, nested)
        end)
    end
    local dynamic = dynamicRawKey(key)
    local inferElement = not queryStatus and not options and (not dynamic or ls.vm.asType(key)?.type == 'integer')
    local writes = options?.writes or relevantFieldWrites(context, uri, ast, nodeId, base, key, options?.captured or atReturn)
    if not writes then
        return nil, false, 'unknown'
    end
    ---@async
    ---@param candidate? VM.Value
    ---@return VM.Value? value
    ---@return boolean returned
    ---@return boolean? uncertain
    ---@return boolean? covered
    local function initialValue(candidate)
        if options?.captured then return options.declared, false end
        local template = context.vm.tableSources[base]
        if dynamic or not template?.returns then
            local value = rawget(base, candidate)
            if dynamic or not template or template.uri == uri or template.returns
            or type(value) == 'table' and not getmetatable(value) then return value, false end
            local shared = classTable.shared(context.vm, uri, base)
            if not shared then return value, false end
            local function remember(locations)
                if not definitions or not locations then return end
                for source, nodes in pairs(locations) do definitions[source] = nodes end
            end
            if shared.classes and value == nil then
                local member, ready, status = evaluateClassField(context.vm, shared.classes, candidate, false, nil, {
                    onDefinitions = definitions and remember or nil,
                }, uri, nodeId)
                if status == 'found' then return member, true, not ready end
            else
                local field = template.sharedFields?[candidate]
                if field then
                    remember(field.sources)
                    if field.optional then
                        local members = ls.vm.createUnion()
                        members:add(field.value)
                        members:add(nil)
                        return members:result(), true, true
                    end
                    return field.value, true
                end
            end
            return value, false
        end
        if not template.returns[1] then
            return returnedTable.member(context, template, rawget(base, candidate)), false
        end
        local initial = options?.initial
        if initial then return initial.value, true, initial.uncertain, initial.covered end
        local origin, returns, literal = returnedTablePoints(context, uri, ast, nodeId, base)
        if not origin or not returns or not literal then return rawget(base, candidate), false end
        local source = assert(context.vm.files[origin])
        local values = ls.vm.createUnion()
        local uncertain, covered = false, true
        local inner = { definitions = definitions, atReturn = true, reuseInitial = #returns > 1 }
        for _, point in ipairs(returns) do
            local value, ready, status, written = evaluateRawField(context, origin, source, point, literal, candidate,
                true, inner)
            if not ready then return ls.vm.typeValue('any'), true, true end
            values:add(returnedTable.member(context, template, value))
            if status == 'unknown' and value ~= nil then uncertain = true end
            if not written then covered = false end
        end
        local result = values:result()
        if options?.reuseInitial then
            options.initial = { value = result, uncertain = uncertain, covered = covered }
        end
        return result, true, uncertain, covered
    end
    ---@async
    ---@param candidate? VM.Value
    ---@param stable? VM.ReachableFieldWrite
    ---@return VM.Value? value
    ---@return boolean complete
    ---@return boolean uncertain
    ---@return boolean written
    ---@return boolean? covered
    local function readCandidate(candidate, stable)
        local matching = {}
        local branches, dynamicWrite = false, false
        local proof
        local cover = stable
        for _, write in ipairs(writes) do
            if write == stable or atReturn and write.write.castActions then goto continue end
            local matched = canMatch(candidate, write.key)
            if matched == nil then
                return nil, false, true, false
            end
            if matched then
                if write.unknownBase or write.initializer == false then
                    return nil, false, true, false
                end
                if write.proof and rawequal(candidate, write.key) then
                    proof = write.proof
                end
                if  not stable and not write.conditional
                and not dynamicRawKey(write.key)
                and not ls.vm.asUnion(write.key)
                and rawequal(candidate, write.key)
                then
                    if not cover or laterWrite(write, cover) then
                        cover = write
                    end
                else
                    matching[#matching+1] = write
                end
            end
            ::continue::
        end
        local instanceElement = false
        if  not dynamic and not options and not cover and #matching == 0
        and ast.kind[ast.first[nodeId]] == 'field' and next(base) == nil
        and not context.vm.tableSources[base]?.fields[candidate] then
            if collectInstanceWrites(context, uri, ast, nodeId, base, candidate, matching) then
                return ls.vm.typeValue('any'), true, true, false
            end
            instanceElement = #matching > 0
        end
        local values = ls.vm.createUnion()
        local uncertain = false
        local written = false
        local nodes = definitions and {}
        local confirmed = proof and ls.vm.confirmBranchWrites(proof, matching, candidate)
        for _, write in ipairs(matching) do
            if confirmed?[write.write] == false then goto nextWrite end
            local overwritten
            if cover and not write.loop then
                if stable and not write.conditional and write.write.scope == stable.write.scope then
                    overwritten = laterWrite(stable, write)
                elseif write.coveredBy then
                    overwritten = write.coveredBy[cover.write] == true
                elseif not write.rank then
                    overwritten = cover.finish > write.finish
                end
            end
            if not overwritten then
                if atReturn and not rawequal(candidate, write.key) then
                    dynamicWrite = true
                    goto nextWrite
                end
                local value
                local initializer = write.initializer
                local effect = write.write.effect
                local actions = write.write.castActions
                if effect and initializer == true then
                    value = write.effectValue
                elseif actions then
                    local current, complete = ls.vm.evaluateNode(context, uri, write.write.target)
                    if not complete then
                        return nil, false, true, false
                    end
                    value, complete = ls.vm.applyCastSequence(context.vm, uri, ast, current, actions)
                    if not complete then
                        return nil, false, true, false
                    end
                elseif write.write.declaredType or write.write.opaqueTable then
                    local complete
                    value, complete = evaluateFieldWriteType(context.vm, uri, write.write)
                    if not complete then
                        return nil, false, true, false
                    end
                elseif type(initializer) == 'number' then
                    local complete
                    value, complete = ls.vm.evaluateNode(context, uri, initializer, write.returnIndex)
                    if not complete and instanceElement and ast.kind[initializer] == 'table' then
                        local partial = ls.vm.appendedTable(context, uri, ast, initializer)
                        if partial and next(partial) ~= nil then
                            value, complete = partial, true
                        end
                    end
                    if not complete then
                        if instanceElement then return ls.vm.typeValue('any'), true, true, false end
                        if not atReturn then
                            return nil, false, true, false
                        end
                        value = ls.vm.createType('unknown')
                    end
                end
                values:add(value)
                if nodes then
                    local receiver = ast.first[write.write.target]
                    nodes[#nodes+1] = write.write.keyNode or ast.next[receiver]
                end
                if (write.branch or confirmed?[write.write]) and rawequal(write.key, candidate) then
                    branches = true
                else
                    uncertain = true
                end
            end
            ::nextWrite::
        end
        local covered = cover ~= nil or branches
        if not covered then
            local value, returned, partial, replaced = initialValue(candidate)
            if partial then uncertain = true end
            if replaced then covered = true end
            if  value == nil and uncertain and inferElement
            and (instanceElement or type(candidate) == 'number' and candidate >= 1 and math.tointeger(candidate))
            and not context.vm.tableSources[base]?.fields[candidate] then
                values:add(ls.vm.speculate(nil))
            else
                values:add(value)
            end
            written = value ~= nil
            if queryStatus and not returned and not written and context.vm.tableSources[base]?.fields[candidate] then
                uncertain = true
            end
            if queryStatus and not atReturn and not covered and not written and not uncertain and type(candidate) == 'string' then
                local later
                uncertain, later = hasOtherFieldWriter(context, uri, ast, nodeId, base, candidate)
                if later then return ls.vm.typeValue('unknown'), true, true, false end
            end
            if definitions and nodes and not returned then
                local source = context.vm.tableSources[base]
                local target = source?.fields[candidate]
                if source and target then
                    if source.uri == uri then
                        nodes[#nodes+1] = target
                    else
                        definitions[source.uri] = { target }
                    end
                end
            end
        elseif cover and not branches then
            local value
            local complete = true
            local initializer = cover.initializer
            local effect = cover.write.effect
            local actions = cover.write.castActions
            if effect and initializer == true then
                value = cover.effectValue
            elseif actions then
                local current, complete = ls.vm.evaluateNode(context, uri, cover.write.target)
                if not complete then
                    return nil, false, true, false
                end
                value, complete = ls.vm.applyCastSequence(context.vm, uri, ast, current, actions)
                if not complete then
                    return nil, false, true, false
                end
            elseif cover.write.declaredType or cover.write.opaqueTable then
                value, complete = evaluateFieldWriteType(context.vm, uri, cover.write)
            elseif type(initializer) == 'number' then
                if options?.initializers and not uncertain then
                    options.initializers[candidate] = initializer
                end
                value, complete = ls.vm.evaluateNode(context, uri, initializer, cover.returnIndex)
                if not complete and atReturn then
                    value, complete = ls.vm.createType('unknown'), true
                end
            end
            if not complete then
                if not options?.moduleExport then return nil, false, true, false end
                options.moduleExport.partial = true
                value = ls.vm.typeValue('any')
            end
            values:add(value)
            written = value ~= nil
            if nodes then
                local receiver = ast.first[cover.write.target]
                nodes[#nodes+1] = cover.write.keyNode or ast.next[receiver]
            end
        end
        if definitions and nodes and #nodes > 0 then
            local previous = definitions[uri]
            definitions[uri] = previous and assert(ls.vm.mergeFieldSources({ [uri] = previous }, { [uri] = nodes }))[uri]
                             or nodes
        end
        local result = values:result()
        if dynamicWrite and result ~= nil then return ls.vm.typeValue('any'), true, true, written, covered end
        return result, true, uncertain, written, covered
    end
    if not dynamic then
        local value, complete, uncertain, written, covered = readCandidate(key)
        local status = queryStatus and complete and not uncertain
            and (includeNilWrites and written and 'found' or rawFieldStatus(value))
            or 'unknown'
        return value, complete, status, covered
    end
    if not atReturn and #writes > 0 then
        local cover = stableKeyWrite(assert(context.vm:getGraph(uri)), ast, nodeId, writes)
        if cover then
            local value, complete, uncertain = readCandidate(key, cover)
            local status = queryStatus and complete and not uncertain and rawFieldStatus(value) or 'unknown'
            return value, complete, status
        end
    end
    local keyOrder = { number = 1, string = 2, boolean = 3 }
    local candidates, sortLabels = {}, {}
    local elements = 0
    ---@async
    local function collect(candidate)
        local kind = type(candidate)
        if kind == 'number' then
            elements = elements + 1
            if elements > ARRAY_ELEMENT_LIMIT and canMatch(key, candidate) ~= false then
                return false
            end
        end
        candidates[#candidates+1] = candidate
        sortLabels[candidate] = keyOrder[kind] and '' or ls.vm.viewBoundValue(candidate)
        return true
    end
    for candidate in pairs(base) do
        if not collect(candidate) then return nil, false, 'unknown' end
    end
    for _, write in ipairs(writes) do
        if not dynamicRawKey(write.key) and not ls.vm.asUnion(write.key)
        and not sortLabels[write.key] and not collect(write.key) then
            return nil, false, 'unknown'
        end
    end
    table.sort(candidates, function (left, right)
        local leftKind, rightKind = type(left), type(right)
        if leftKind ~= rightKind then
            return (keyOrder[leftKind] or 4) < (keyOrder[rightKind] or 4)
        end
        if leftKind == 'number' or leftKind == 'string' then
            return left < right
        end
        if leftKind == 'boolean' then
            return left == false and right == true
        end
        return sortLabels[left] < sortLabels[right]
    end)
    local values = ls.vm.createUnion()
    for _, candidate in ipairs(candidates) do
        local matched = canMatch(key, candidate)
        if matched == nil then
            return nil, false, 'unknown'
        end
        if matched then
            local value, complete = readCandidate(candidate)
            if not complete then
                return nil, false, 'unknown'
            end
            values:add(value)
        end
    end
    local mayBeEmpty = inferElement and values.n == 0
    for _, write in ipairs(writes) do
        if dynamicRawKey(write.key) or ls.vm.asUnion(write.key) then
            local matched = canMatch(key, write.key)
            if matched == nil or matched and (write.initializer == false or write.unknownBase) then
                return nil, false, 'unknown'
            end
            if matched then
                local value
                local initializer = write.initializer
                local actions = write.write.castActions
                if actions then
                    local current, complete = ls.vm.evaluateNode(context, uri, write.write.target)
                    if not complete then
                        return nil, false, 'unknown'
                    end
                    value, complete = ls.vm.applyCastSequence(context.vm, uri, ast, current, actions)
                    if not complete then
                        return nil, false, 'unknown'
                    end
                elseif write.write.declaredType then
                    local complete
                    value, complete = evaluateFieldWriteType(context.vm, uri, write.write)
                    if not complete then
                        return nil, false, 'unknown'
                    end
                elseif type(initializer) == 'number' then
                    local complete
                    value, complete = ls.vm.evaluateNode(context, uri, initializer, write.returnIndex)
                    if not complete then
                        return nil, false, 'unknown'
                    end
                end
                values:add(value)
                if mayBeEmpty and (not write.conditional or ls.vm.asType(write.key)?.type ~= 'integer') then
                    mayBeEmpty = false
                end
            end
        end
    end
    if values.n == 0 then
        local origin, returns, literal = returnedTablePoints(context, uri, ast, nodeId, base)
        while origin and returns and literal do
            local originAst = assert(context.vm.files[origin])
            for _, point in ipairs(returns) do
                local candidates = relevantFieldWrites(context, origin, originAst, point, literal, nil, true)
                if not candidates then return nil, false, 'unknown' end
                for _, write in ipairs(candidates) do
                    if  canMatch(key, write.key) ~= false
                    and (type(write.initializer) ~= 'number' or originAst.kind[write.initializer] ~= 'nil') then
                        return nil, false, 'unknown'
                    end
                end
            end
            origin, returns, literal = previousReturn(context.vm, literal)
        end
        local empty = not next(base)
        if empty then
            local receiver = ast.first[nodeId]
            local kind = ls.vm.asType(key)?.type
            if (kind == 'integer' or kind == 'number' or kind == 'float')
            and ls.vm.mayWriteArrayArgument(context, uri, ast, receiver) then
                return ls.vm.typeValue('any'), true, 'unknown'
            end
            local captured, inferred = capturedTableRead(context, uri, ast, nodeId, key)
            if captured then
                return inferred, inferred ~= nil, 'unknown'
            end
        end
        local element
        if not options then
            element = exposedElement(context, uri, nodeId, base, key, queryStatus)
        end
        if empty and (element == nil or ls.vm.asType(element)?.type == 'any')
        and collectInstanceWrites(context, uri, ast, nodeId, base, key) then
            return nil, false, 'unknown'
        end
        return element, true, 'unknown'
    elseif values.n == 1 and values[1] == nil and next(base) == nil then
        for _, entry in ipairs(writes) do
            if canMatch(key, entry.key) and not isPreviousIterationClear(ast, nodeId, entry.write) then
                return nil, true, 'unknown'
            end
        end
        local captured, inferred = capturedTableRead(context, uri, ast, nodeId, key)
        if captured then
            return inferred, inferred ~= nil, 'unknown'
        end
    elseif mayBeEmpty then
        values:add(ls.vm.speculate(nil))
    end
    return values:result(), true, 'unknown'
end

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
    local graph = assert(context.vm:getGraph(uri))
    local count = graph.fieldWrites and #graph.fieldWrites or 0
    if graph.rootFieldCallWrites then count = count + #graph.rootFieldCallWrites end
    if count == 0 and not graph.fieldReadWrites[node] then return nil, true end
    if count > 128 then return nil, false end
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

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param write VM.FieldWrite
---@param receiver integer
---@return VM.Value?
---@return boolean
callReceiver = function (context, uri, ast, write, receiver)
    local site = assert(write.receiverSite)
    local receivers = rawget(context, 'callReceivers')
    if not receivers then
        receivers = {}
        context.callReceivers = receivers
    end
    local cached = receivers[write]
    if cached then return cached.value, true end
    local active = context.active[uri] or {}
    if active[site] then return nil, false end
    local keys = {}
    while ast.kind[receiver] == 'field' or ast.kind[receiver] == 'paren' do
        local node = ast.first[receiver]
        if ast.kind[receiver] == 'field' then
            local key = ls.vm.getFixedFieldKey(ast, node)
            if key == nil then return nil, false end
            keys[#keys+1] = key
        end
        receiver = node
    end
    context.active[uri] = active
    active[site] = true
    local base, complete = ls.vm.evaluateNode(context, uri, receiver)
    for i = #keys, 1, -1 do
        if not complete then break end
        if type(base) ~= 'table' or not context.vm.tableSources[base] then
            base = nil
            break
        end
        base, complete = evaluateRawField(context, uri, ast, site, base, keys[i], true, { atReturn = true })
    end
    active[site] = nil
    if complete then receivers[write] = { value = base } end
    return base, complete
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
    if ast.kind[node] ~= 'read' then return pack end
    local graph = context.vm:getGraph(uri)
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
    while origin and returns and literal do
        local source = assert(context.vm.files[origin])
        for _, point in ipairs(returns) do
            local writes, complete = relevantFieldWrites(context, origin, source, point, literal, nil, true)
            if not complete or not writes then return false end
            for _, write in ipairs(writes) do
                if write.unknownBase or write.key == nil or write.key ~= write.key or type(write.key) == 'table' then
                    return false
                end
                groups[write.key] = groups[write.key] or {}
            end
        end
        origin, returns, literal = previousReturn(context.vm, literal)
    end
    return true
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param node integer
---@param base table
---@param fixedOnly boolean
---@return table?
---@return table<any, integer>?
local function constructionAtRead(context, uri, node, base, fixedOnly)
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
---@return table?
function ls.vm.indexedFieldsAtRead(context, uri, node, base)
    local fields = constructionAtRead(context, uri, node, base, true)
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
    local previous, points, literal = previousReturn(context.vm, base)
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
    local union = ls.vm.asUnion(value)
    if union then
        local members = ls.vm.createUnion()
        for _, member in union:each() do
            local abstract, complete = evaluateTableValue(
                context, uri, ast, member, nodes, seen, readPoint, includeNilWrites, nil, moduleExport, nil, indexed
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
    if nodeId then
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
    local classes = abstract.classes or basicTypeClasses(vm, uri, abstract)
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
        return evaluateAbstractField(vm, abstract, key, queryStatus, uri)
    end
    local classes = basicTypeClasses(vm, uri, base)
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

local sharedReceiverKey = fieldKey.sharedReceiverKey

--- 查询字段写入目标的声明类型。
---@async
---@param vm VM
---@param uri Uri
---@param nodeId integer
---@return VM.Value? value
---@return boolean complete
---@return 'readonly'|'field'|'set'|'element'|nil direction
function ls.vm.getFieldExpectedValue(vm, uri, nodeId)
    return vm:withEvaluation(function (context) ---@async
        local ast = assert(vm.files[uri])
        local receiver = assert(ast.first[nodeId])
        local field = sharedReceiverKey(vm, uri, ast, receiver)
        local base, complete = ls.vm.evaluateFieldReceiver(context, uri, receiver, field)
        if not complete then
            return nil, false
        end
        local key
        key, complete = evaluateFieldKey(context, uri, ast, receiver)
        if not complete then
            return nil, false
        end
        local abstract = ls.vm.asType(ls.vm.expandAliases(base))
        local source, class = vm:getClassTypeDeclaration(uri, receiver)
        if source and class then
            abstract = ls.vm.asType(ls.vm.evaluateType(vm, source, class))
        end
        if abstract?.classes then
            local blocked, directional, element
            local value, known, status = evaluateClassField(vm, abstract.classes, key, false, abstract.arguments, {
                source = 'declarations',
                writing = true,
                onDirection = function (direction)
                    if direction == 'element' then
                        element = true
                        return
                    end
                    directional = true
                    if direction == 'readonly' then
                        blocked = true
                    end
                end,
            })
            if blocked or directional and status == 'missing' then
                return nil, false, 'readonly'
            end
            local refined = abstract.refinement?.fields
            if not directional and refined then
                local expected, ready, match = evaluateRecordField(refined, key)
                if match == 'found' then return expected, ready, 'field' end
            end
            if status == 'found' then
                return value, known, directional and 'set' or element and 'element' or 'field'
            end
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
            if direction then return expected, true, direction end
        end
        local expected, known = ls.vm.evaluateTypeField(vm, base, key, uri)
        return expected, known
    end)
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

---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param class VM.TypeDeclaration
---@param key string
---@return integer?
local function forwardClassMember(context, uri, ast, node, class, key)
    local graph = assert(context.vm:getGraph(uri))
    local scope = graph.fieldReadScopes[node]
    if not scope or scope == ast.root or graph.fieldScopeHasJumps[ast.root] then return nil end
    local member
    for _, target in ipairs(context.vm.fileDeclarations[uri]?['field-write:' .. key] or {}) do
        local write = graph.fieldWritesByNode[target]
        local receiver = ast.first[target]
        if write and ast.kind[receiver] == 'read' and graph.classTypes[graph.definitions[receiver]] == class.node then
            local init = write.initializer
            if member or write.scope ~= ast.root or write.conditional or write.loop
            or type(init) ~= 'number' or (ast.kind[init] ~= 'function' and ast.kind[init] ~= 'table')
            or guide.getRange(ast, target) <= guide.getRange(ast, node) then
                return nil
            end
            member = init
        end
    end
    return member
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param base? VM.Value
---@param key? VM.Value
---@param queryStatus? boolean
---@param localClass? VM.TypeDeclaration
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
local function evaluateFieldMember(context, uri, ast, nodeId, base, key, queryStatus, localClass)
    if type(base) ~= 'table' then
        return evaluateValueField(context.vm, uri, base, key, queryStatus)
    end
    if ls.vm.isSpeculative(base) then
        local value, complete, status = evaluateFieldMember(context, uri, ast, nodeId,
            ls.vm.speculativeBase(base), key, queryStatus, localClass)
        if status ~= 'found' then return nil, false, 'unknown' end
        if complete and not queryStatus then value = ls.vm.speculate(value) end
        return value, complete, status
    end
    local union = ls.vm.asUnion(base)
    if union then
        local members = ls.vm.createUnion()
        local status
        for _, member in union:each() do
            local value, complete, memberStatus = evaluateFieldMember(
                context, uri, ast, nodeId, member, key, queryStatus
            )
            if queryStatus then
                if memberStatus == 'unknown' or status and status ~= memberStatus then
                    return nil, false, 'unknown'
                end
                status = memberStatus
            else
                if memberStatus == 'missing' then
                    value = nil
                elseif not complete then
                    return nil, false, 'unknown'
                end
                members:add(value)
            end
        end
        if queryStatus then
            return nil, false, status or 'unknown'
        end
        return members:result(), true, 'unknown'
    end
    local abstract = ls.vm.asType(base)
    if abstract then
        local literal = ls.vm.declaredTableLiteral(context, uri, ast, ast.first[nodeId], abstract)
        if literal then
            local value, complete, status, covered = evaluateRawField(context, uri, ast, nodeId, literal, key, queryStatus)
            if covered or value ~= nil or status == 'found' then return value, complete, status end
        end
        local value, complete, status = evaluateAbstractField(context.vm, abstract, key, queryStatus, uri, nodeId)
        if  status == 'missing' and abstract.fields and #abstract.fields == 0
        and not abstract.classes and not abstract.indexer and not abstract.indexers and not abstract.tuple
        and isDynamicFieldKey(key) then
            local captured, inferred = capturedTableRead(context, uri, ast, nodeId, key)
            if captured then
                return inferred, inferred ~= nil, 'unknown'
            end
        end
        if not queryStatus and complete then
            local graph = context.vm:getGraph(uri)
            local castValues = ls.vm.createUnion()
            local castCoverage
            local matchedCasts = {}
            local readReceiver = ast.first[nodeId]
            local readRoot, readPath
            if readReceiver then
                readRoot, readPath = ls.vm.fieldPathRoot(ast, readReceiver)
            end
            for _, entry in ipairs(graph?.fieldReadWrites[nodeId] or {}) do
                local write = entry.write
                if write.castActions and readRoot and readPath then
                    local writeReceiver = ast.first[write.target]
                    local writeRoot, writePath
                    if writeReceiver then
                        writeRoot, writePath = ls.vm.fieldPathRoot(ast, writeReceiver)
                    end
                    local readBinding = graph?.definitions[readRoot]
                    local writeBinding = writeRoot and graph?.definitions[writeRoot]
                    local readSources = graph?.valueReads[readRoot]
                    local writeSources = writeRoot and graph?.valueReads[writeRoot]
                    local readRootValue, readRootComplete = ls.vm.evaluateNode(context, uri, readRoot)
                    local writeRootValue, writeRootComplete
                    if writeRoot then
                        writeRootValue, writeRootComplete = ls.vm.evaluateNode(context, uri, writeRoot)
                    end
                    local aliasRoot = readBinding and graph?.declaredInitializers[readBinding]
                    local aliasSources = aliasRoot and graph?.valueReads[aliasRoot]
                    local aliasMatches = aliasRoot and not graph?.reassignedLocals[readBinding]
                        and graph?.definitions[aliasRoot] == writeBinding
                    if aliasMatches and aliasSources and writeSources then
                        aliasMatches = #aliasSources == #writeSources
                        for index, source in ipairs(aliasSources) do
                            if source ~= writeSources[index] then
                                aliasMatches = false
                                break
                            end
                        end
                    elseif aliasMatches and aliasSources ~= writeSources then
                        aliasMatches = false
                    end
                    local sameSource = readBinding and readBinding == writeBinding
                                    or aliasMatches
                                    or writeRoot and not readBinding and not writeBinding
                                       and ast.data[readRoot] == ast.data[writeRoot]
                                       and graph?.environments[readRoot] == true
                                       and graph?.environments[writeRoot] == true
                                    or readRootComplete and writeRootComplete and rawequal(readRootValue, writeRootValue)
                    if readBinding == writeBinding and sameSource and readSources and writeSources then
                        sameSource = #readSources == #writeSources
                        for index, source in ipairs(readSources) do
                            if source ~= writeSources[index] then
                                sameSource = false
                                break
                            end
                        end
                    elseif readBinding == writeBinding and readSources ~= writeSources then
                        sameSource = false
                    end
                    local writeKey, keyComplete = evaluateFieldKey(context, uri, ast, writeReceiver)
                    local interrupted = false
                    for _, other in ipairs(graph?.fieldReadWrites[nodeId] or {}) do
                        if other.write ~= write and other.write.finish > write.finish
                        and (not other.write.castActions or not other.conditional) then
                            local otherRoot, otherPath = ls.vm.fieldPathRoot(ast, other.write.target)
                            if otherRoot and graph?.definitions[otherRoot] == readBinding and otherPath
                            and #otherPath <= #readPath + 1 then
                                local matches = true
                                for index, part in ipairs(otherPath) do
                                    local expected = index <= #readPath and readPath[index] or key
                                    if expected ~= part then
                                        matches = false
                                        break
                                    end
                                end
                                interrupted = interrupted or matches
                            end
                        end
                    end
                    local matches = keyComplete and (writeKey == key
                        or writeKey ~= nil and isDynamicFieldKey(writeKey) and matchesDynamicField(writeKey, key))
                    if sameSource and matches and not interrupted and writePath
                    and ls.vm.fieldPathsEqual(readPath, writePath) then
                        local current, currentComplete = ls.vm.evaluateNode(context, uri, write.target)
                        if not currentComplete then
                            return nil, false, 'unknown'
                        end
                        local cast
                        cast, complete = ls.vm.applyCastSequence(context.vm, uri, ast, current, write.castActions)
                        if not complete then
                            return nil, false, 'unknown'
                        end
                        if entry.conditional or isDynamicFieldKey(writeKey) then
                            castValues:add(cast)
                            if not isDynamicFieldKey(writeKey) then
                                matchedCasts[write] = true
                                castCoverage = entry.coverage
                            end
                        else
                            value = cast
                        end
                    end
                end
            end
            if castValues.n > 0 then
                local allCovered = castCoverage ~= nil
                for write in pairs(castCoverage or {}) do
                    if not matchedCasts[write] then
                        allCovered = false
                        break
                    end
                end
                if not allCovered then
                    castValues:add(value)
                end
                value = castValues:result()
            end
        end
        return value, complete, status
    end
    if base == context.vm.environment and type(key) == 'string' then
        if queryStatus then
            return nil, false, 'unknown'
        end
        local value, complete = ls.vm.evaluateEnvironmentField(context, uri, nodeId, key)
        if not complete then
            return nil, false, 'unknown'
        end
        value, complete = ls.vm.applyEnvironmentCasts(context, uri, ast, nodeId, value)
        return value, complete, 'unknown'
    end
    if ls.vm.isFunctionSignature(base) then
        return evaluateValueField(context.vm, uri, base, key, queryStatus)
    end
    local value, complete, status, covered = evaluateRawField(context, uri, ast, nodeId, base, key, queryStatus)
    local rawStatus = status
    if not queryStatus and complete and value == nil then
        local checked, _, checkedStatus = evaluateRawField(context, uri, ast, nodeId, base, key, true)
        value = checked
        rawStatus = checkedStatus
        if  checkedStatus == 'unknown' and checked == nil and localClass and type(key) == 'string'
        and context.vm:getGraph(uri)?.implicitMethodReads[ast.first[nodeId]] then
            local member, resolved, memberStatus = evaluateClassField(context.vm, { localClass }, key, false, nil, {
                source = 'writes',
            }, uri, nodeId)
            if memberStatus == 'found' then return member, resolved, memberStatus end
        end
    end
    if rawStatus == 'missing' then
        if localClass and type(key) == 'string' then
            local member = forwardClassMember(context, uri, ast, nodeId, localClass, key)
            if member then
                local result, resolved = ls.vm.evaluateNode(context, uri, member)
                return result, resolved, 'found'
            end
        end
        if localClass and type(key) == 'string' and annotation.declarationBody(ast, localClass.node) then
            local method, resolved, methodStatus = evaluateClassField(context.vm, { localClass }, key, false, nil, {
                source = 'writes',
                viewWrites = 'inherited-methods',
            })
            if methodStatus == 'found' then
                return method, resolved, methodStatus
            end
        end
        local classes = basicTypeClasses(context.vm, uri, base)
        if classes then
            local declared, resolved, declaredStatus = evaluateClassField(context.vm, classes, key, queryStatus)
            if declaredStatus ~= 'missing' then
                return declared, resolved, declaredStatus
            end
        end
        if context.vm:getGraph(uri)?.implicitMethodReads[ast.first[nodeId]] then
            return value, complete, rawStatus
        end
        if not covered then
            local element = exposedElement(context, uri, nodeId, base, key, queryStatus)
            if element ~= nil then return element, true, 'unknown' end
        end
        if not covered and type(key) == 'string'
        and (readsExportedTable(context.vm, uri, ast, nodeId, base, key)
            or ls.vm.mayWriteTableArgument(context, uri, ast, ast.first[nodeId])) then
            return ls.vm.typeValue('any'), true, 'unknown'
        end
        if not covered and type(key) == 'number'
        and ls.vm.mayWriteArrayArgument(context, uri, ast, ast.first[nodeId]) then
            return ls.vm.typeValue('any'), true, 'unknown'
        end
    end
    return value, complete, status
end

--- 查询重绑环境的裸字段读点。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param base VM.Value
---@param queryStatus? boolean
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
function ls.vm.evaluateEnvironmentMember(context, uri, ast, nodeId, base, queryStatus)
    return evaluateFieldMember(context, uri, ast, nodeId, base, ast.data[nodeId], queryStatus)
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver? integer
---@return VM.TypeDeclaration[]?
local function globalReceiverClasses(context, uri, ast, receiver)
    if not receiver then
        return nil
    end
    local vm = context.vm
    local kind = ast.kind[receiver]
    if kind == 'read' then
        local graph = vm:getGraph(uri)
        if graph?.definitions?[receiver] or graph?.environments?[receiver] ~= true then
            return nil
        end
    elseif kind == 'field' or kind == 'index' then
        local environment = ast.first[receiver]
        if not environment then
            return nil
        end
        local value, complete = ls.vm.evaluateNode(context, uri, environment)
        if not complete or value ~= vm.environment then
            return nil
        end
    else
        return nil
    end
    local source, node, origin = vm:getClassTypeDeclaration(uri, receiver)
    if not source or not node then
        return nil
    end
    local graph = vm:getGraph(source)
    if origin and graph?.localOwners[origin] then
        return vm:getBoundClasses(uri, source, node)
    end
    local certain
    for binding, classNode in pairs(graph?.classTypes or {}) do
        local write = graph?.globalWrites?[binding]
        if classNode == node and write then
            if write.conditional then
                return nil
            end
            certain = true
        end
    end
    if not certain then
        return nil
    end
    return vm:getBoundClasses(uri, source, node)
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver? integer
---@param base? VM.Value
---@return VM.TypeDeclaration?
---@return boolean? stable
---@return integer? origin
local function localReceiverClass(context, uri, ast, receiver, base)
    if not receiver or type(base) ~= 'table' then
        return nil
    end
    local graph = context.vm:getGraph(uri)
    if not graph then
        return nil
    end
    local binding = ast.kind[receiver] == 'read' and graph.definitions[receiver]
    local source = context.vm.tableSources[base]
    if binding then
        local class = graph.classTypes[binding]
        local initializer = graph.declaredInitializers[binding]
        if class and (ast.kind[initializer] == 'table' or source?.uri == uri) then
            local original, complete = ls.vm.evaluateLocalSource(context, uri, graph, binding)
            if complete and rawequal(base, original) then
                return { uri = uri, node = class, filename = uri:match('[^/\\]+$') or uri },
                       not graph.reassignedLocals[binding], binding
            end
        end
    end
    if not source or source.uri ~= uri then
        return nil
    end
    local origin = graph.tableClassBindings[source.node]
    if origin and (origin ~= binding or source.partialFields) then
        local classNode = graph.classTypes[origin]
        return { uri = uri, node = classNode, filename = uri:match('[^/\\]+$') or uri }, false, origin
    end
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
    local exported, cacheable = ls.vm.exportDeclaredTable(context, uri, ast, result, value)
    if exported then
        if cacheable and not next(context.active[uri] or {}) then
            context.vm.observedModules[uri] = exported
        end
        return exported, true
    end
    local binding, _, origin = localReceiverClass(context, uri, ast, result, value)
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
                context.vm.observedModules[uri] = class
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
        context.vm.observedModules[uri] = ls.vm.asType(fields)
    end
    return fields, complete
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param queryStatus? boolean
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
---@return boolean? skipNarrowing
local function evaluateVisibleField(context, uri, ast, nodeId, queryStatus)
    local selected = globalAlias.metaMethod(context.vm, uri, ast, nodeId)
    if selected then
        if queryStatus then return nil, false, 'found' end
        local value, complete = metaMember.evaluate(context, selected)
        return value, complete, 'found'
    end
    local receiver = ast.first[nodeId]
    local fieldKey = sharedReceiverKey(context.vm, uri, ast, receiver)
    local base, complete = ls.vm.evaluateFieldReceiver(context, uri, receiver, fieldKey)
    local kind = ast.kind[nodeId]
    local guarded = kind == 'safe-field' or kind == 'safe-method'
    local hasSkipped, skipped
    if complete then
        if guarded or ls.vm.hasSafeChain(ast, receiver) then
            local hasValue
            base, hasValue, hasSkipped, complete, skipped = ls.vm.splitChain(context.vm, uri, receiver, base, guarded, context.fieldQuery)
            if complete and not hasValue then
                if ast.optionalChainFalsy and not queryStatus then
                    ls.vm.recordOptionalStep(context, uri, nodeId, nil, false, skipped)
                end
                return skipped, true, 'unknown'
            end
        else
            base, complete = ls.vm.expandAliases(base)
            base = ls.vm.accessValue(base)
        end
    end
    if not complete then
        local classes = fieldKey and globalReceiverClasses(context, uri, ast, receiver)
        if classes then
            local value, resolved, status = evaluateClassField(context.vm, classes, fieldKey, queryStatus, nil, { source = 'declarations' })
            if status == 'found' then
                return value, resolved, status
            end
        end
        return nil, false, 'unknown'
    end
    local key, keyComplete = evaluateFieldKey(context, uri, ast, receiver)
    if not keyComplete then
        return nil, false, 'unknown'
    end
    local classes = globalReceiverClasses(context, uri, ast, receiver)
    local binding, stable, origin = localReceiverClass(context, uri, ast, receiver, base)
    local value, resolved, status, skipNarrowing
    local fixed = type(key) == 'string' or type(key) == 'number' or type(key) == 'boolean'
    local declarations = classes or fixed and binding and context.vm:getBoundClasses(uri, uri, binding.node)
    if declarations then
        value, resolved, status = evaluateClassField(context.vm, declarations, key, queryStatus, nil, { source = 'declarations' }, uri, nodeId)
        if not classes and origin and resolved and not queryStatus and status == 'found' and type(base) == 'table' then
            local graph = assert(context.vm:getGraph(uri))
            -- 绑定所在函数内按契约读取。闭包只叠加自身的可达写入和条件。
            if graph.localOwners[origin] == (graph.fieldReadScopes[nodeId] or ast.root) then
                skipNarrowing = true
            else
                value, resolved = evaluateRawField(context, uri, ast, nodeId, base, key, false, {
                    captured = true,
                    declared = value,
                })
            end
        end
    end
    if status ~= 'found' then
        if  not queryStatus and receiver and type(fieldKey) == 'string' and ls.vm.asType(base)?.classes
        and context.vm.fileDeclarations[uri]?['field-write:' .. fieldKey]
        and context.vm:hasEnvironmentMemberValue(uri, receiver, nodeId, fieldKey, true)
        and not context.vm:hasEnvironmentMemberValue(uri, receiver, nodeId, fieldKey) then
            return nil, false, 'unknown'
        end
        if  not queryStatus
        and key == nil
        and ls.vm.asType(base)?.array
        and isMissingDefaultGlobalKey(context, uri, ast, ast.next[receiver]) then
            key = ls.vm.typeValue('integer')
        end
        local member = not declarations and globalAlias.classField(context, uri, ast, nodeId, base, key)
        if member then
            value, resolved, status = member.value, true, 'found'
        else
            local localClass = not queryStatus and stable and binding or nil
            value, resolved, status = evaluateFieldMember(context, uri, ast, nodeId, base, key, queryStatus, localClass)
        end
    end
    if  status == 'missing' and type(key) == 'string' and receiver
    and context.vm:hasEnvironmentMemberValue(uri, receiver, nodeId, key, queryStatus) then
        if queryStatus then return nil, false, 'found' end
        value, resolved = ls.vm.evaluateEnvironmentField(context, uri, nodeId, key)
        if resolved then
            value, resolved = ls.vm.applyEnvironmentCasts(context, uri, ast, nodeId, value)
        end
        status = 'found'
    end
    if status == 'missing' and classes and type(key) == 'string' then
        local member, memberComplete, memberStatus = evaluateClassField(context.vm, classes, key, queryStatus, nil, {
            source = 'writes',
            viewWrites = 'inherited-methods',
        })
        if memberStatus == 'found' then
            value, resolved, status = member, memberComplete, memberStatus
        end
    end
    if status == 'missing' and binding and (queryStatus and stable or not declarations) then
        local member, memberComplete, memberStatus = evaluateClassField(context.vm, { binding }, key, queryStatus, nil, {
            source = not (queryStatus and stable) and 'declarations' or nil,
        })
        if memberStatus == 'found' then
            value, resolved, status = member, memberComplete, memberStatus
        end
    end
    if  (status == 'missing' or status == 'unknown' and resolved and value == nil)
    and not binding and not classes and type(key) == 'string'
    and type(base) == 'table' and context.vm.tableSources[base]
    and context.vm:getGraph(uri)?.implicitMethodReads[receiver] then
        local writes = relevantFieldWrites(context, uri, ast, nodeId, base)
        if writes then
            for _, write in ipairs(writes) do
                if write.key == key then
                    return value, resolved, status, skipNarrowing
                end
            end
            local graph = assert(context.vm:getGraph(uri))
            local owner = graph.definitions[receiver]
            if graph.indexReceivers[owner] and not graph.reassignedLocals[owner]
            and not graph.capturedWrites[owner] and not graph.declaredTypes[owner] then
                return ls.vm.typeValue('any'), true, 'unknown'
            end
            local index, known = evaluateRawField(context, uri, ast, nodeId, base, '__index', false, { writes = writes })
            if known and rawequal(index, base) then
                return ls.vm.typeValue('any'), true, 'unknown'
            end
        end
    end
    if status == 'unknown' and not resolved and ls.vm.asType(base)?.type == 'any' then
        local vm = context.vm
        local graph = vm:getGraph(uri)
        local binding = graph?.definitions[receiver]
        local class = binding and graph?.classTypes[binding]
        local name = class and ast.data[class]
        if type(name) == 'string' then
            local classValue = ls.vm.evaluateNamedType(vm, uri, name)
            local abstract = ls.vm.asType(classValue)
            if abstract and abstract.classes then
                local member, memberComplete, memberStatus = evaluateAbstractField(vm, abstract, key, queryStatus, uri)
                if memberStatus == 'found' then
                    value, resolved, status = member, memberComplete, memberStatus
                end
            end
        end
    end
    if resolved and not queryStatus and status == 'found' and ls.vm.asType(base)?.array then
        local changes = context.vm.graphs[uri]?.flowReads[nodeId]?.mutations
        if changes and ls.vm.argumentMutated(context.vm, uri, changes) then
            local members = ls.vm.createUnion()
            members:add(value)
            members:add(ls.vm.speculate(nil))
            value = members:result()
        end
    end
    if resolved and hasSkipped and not queryStatus then
        if ast.optionalChainFalsy then
            ls.vm.recordOptionalStep(context, uri, nodeId, value, true, skipped)
        end
        local members = ls.vm.createUnion()
        members:add(value)
        members:add(skipped)
        value = members:result()
    end
    return value, resolved, status, skipNarrowing
end

--- 对字段读取节点求值；仅查询命中状态时，值和完成标记不用于判断结果。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param queryStatus? boolean
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
---@return boolean? skipNarrowing
function ls.vm.evaluateField(context, uri, ast, nodeId, queryStatus)
    local value, complete, status, skip = evaluateVisibleField(context, uri, ast, nodeId, queryStatus)
    if value == nil and status ~= 'found' and (ast.kind[nodeId] == 'field' or ast.kind[nodeId] == 'method') then
        local later, initializer = context.vm:getLaterGlobalField(uri, nodeId)
        if initializer then
            if queryStatus then return nil, false, 'found' end
            value, complete = ls.vm.evaluateNode(context, uri, initializer)
            return value, complete, 'found'
        end
        if later and status == 'missing' then status = 'unknown' end
    end
    return value, complete, status, skip
end

---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@return boolean
local function readsOwnFallback(vm, uri, ast, node)
    local key = ast.data[ast.next[ast.first[node]]]
    local candidates = vm.fileDeclarations[uri]?['field-write:' .. tostring(key)]
    if not candidates then return false end
    local graph = assert(vm:getBindings(uri))
    for _, target in ipairs(candidates) do
        local init = graph.fieldWritesByNode[target]?.initializer
        if  type(init) == 'number' and ast.kind[init] == 'binary' and ast.data[init] == 'or'
        and ast.first[init] == node and fieldKey.samePath(ast, graph, node, target) then
            return true
        end
    end
    return false
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@return VM.FieldStatus
local function getFieldStatus(context, uri, nodeId)
    local ast = context.vm.files[uri]
    if not ast then
        return 'unknown'
    end
    local kind = ast.kind[nodeId]
    if kind ~= 'field' and kind ~= 'method' then
        return 'unknown'
    end
    if namespaceField(context.vm, uri, nodeId) == 'found' then return 'found' end
    local _, _, status = ls.vm.evaluateField(context, uri, ast, nodeId, true)
    if status == 'missing' and readsOwnFallback(context.vm, uri, ast, nodeId) then
        return 'unknown'
    end
    return status
end

---@class VM
local M = Class 'VM'

--- 只在原表及其局部别名的用途可追踪时断言缺失。传参、外存、方法调用等均可能补写字段。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param origin integer
---@param result integer
---@return boolean
local function hasUntrackedUse(ast, graph, origin, result)
    local allowed = { [result] = true }
    local aliases = { [origin] = true }
    for node, kind in ipairs(ast.kind) do
        if kind == 'field' or kind == 'safe-field' then
            local write = graph.fieldWritesByNode[node]
            if not write or write.scope == ast.root then
                allowed[ast.first[node]] = true
            end
        elseif kind == 'name' and graph.localOwners[node] == ast.root then
            local source = graph.declaredInitializers[node]
            if type(source) == 'number' and aliases[graph.definitions[source]] then
                aliases[node] = true
                allowed[source] = true
            end
        end
    end
    for read, binding in pairs(graph.definitions) do
        if aliases[binding] and ast.kind[read] == 'read' and not allowed[read] then
            return true
        end
    end
    return false
end

--- 读取类型受类声明保护，导出检查则只接受可证明的实际缺失。
---@async
---@param uri Uri
---@param result integer
---@return string[]?
function M:getMissingExportFields(uri, result)
    local graph = self:getGraph(uri)
    local ast = self.files[uri]
    if not ast or not graph or not next(graph.tableClassBindings) then
        return nil
    end
    local field = ast.kind[result] == 'field'
    local receiver = field and ast.first[result] or result
    if ast.kind[receiver] ~= 'read' then
        return nil
    end
    return self:withEvaluation(function (context) ---@async
        local base, complete = ls.vm.evaluateNode(context, uri, receiver)
        if not complete or type(base) ~= 'table' then
            return nil
        end
        local origin = graph.tableClassBindings[self.tableSources[base]?.node]
        if not origin or graph.localOwners[origin] ~= ast.root then
            return nil
        end
        local binding = localReceiverClass(context, uri, ast, receiver, base)
        local classes = binding and self:getBoundClasses(uri, uri, binding.node)
        if not classes then
            return nil
        end
        -- 索引签名只约束值类型，不要求每个可能的键都存在。
        local key = field and ls.vm.getFixedFieldKey(ast, receiver)
        local missing = {}
        for _, name in ipairs(classFieldNames(self, classes) or {}) do
            local declared = (not field or key == name)
                         and classField.record(self, classes, name, nil, nil, 'declarations')
            if declared and not declared.accessor and not declared.optional then
                local value, hasValue, hasNil, resolved = ls.vm.splitNil(declared.value)
                if resolved and hasValue and not hasNil and ls.vm.asType(value)?.type ~= 'unknown' then
                    local actual, known, status = evaluateRawField(context, uri, ast, result, base, name, true)
                    if known and actual == nil and status == 'missing' then
                        missing[#missing+1] = name
                    end
                end
            end
        end
        if #missing > 0 and not hasUntrackedUse(ast, graph, origin, result) then
            table.sort(missing, ls.util.stringLess)
            return missing
        end
        return nil
    end)
end

--- 查询类字段是否有显式声明，不包括类绑定写入。
---@async
---@param value? VM.Value
---@param key VM.Value
---@return VM.FieldStatus
function M:getDeclaredClassFieldStatus(value, key)
    local expanded, complete = ls.vm.expandAliases(value)
    local abstract = complete and ls.vm.asType(expanded)
    if not abstract then
        return 'unknown'
    end
    local classes = abstract.classes
    if not classes then
        return 'unknown'
    end
    local _, _, status = evaluateClassField(self, classes, key, true, abstract.arguments, { source = 'declarations' })
    return status
end

---@async
---@param vm VM
---@param graph VM.Graph
---@param uri Uri
---@param receiver integer
---@return Uri?
---@return integer?
local function writeReceiverClass(vm, graph, uri, receiver)
    local source, class = vm:getClassTypeDeclaration(uri, receiver)
    local binding = graph.definitions[receiver]
    if not class and binding and graph.implicitMethodReads[receiver] then
        source, class = vm:getClassTypeDeclaration(uri, binding)
    end
    return source, class
end

--- 返回依赖跨方法非空假定的实例字段名称节点。
---@async
---@param uri Uri
---@param write VM.FieldWrite
---@return integer?
function M:getAssumedFieldName(uri, write)
    local ast = assert(self.files[uri])
    local graph = assert(self:getBindings(uri))
    local receiver = ast.first[write.target]
    if not receiver or not graph.implicitMethodReads[receiver] or write.declaredType or graph.classTypes[write.target]
    or ast.kind[write.initializer] == 'nil' then return nil end
    local key = ls.vm.getFixedFieldKey(ast, receiver)
    if type(key) ~= 'string' then return nil end
    local source, class = writeReceiverClass(self, graph, uri, receiver)
    if not source or not class or classInitializer.isExact(assert(self.files[source]), class) then return nil end
    local value, complete = self:evaluateFieldWrite(uri, write.target)
    if not complete then return nil end
    local _, assumed = classInitializer.inferredWrite(ast, graph, write, value)
    if not assumed then return nil end
    local classes = self:getBoundClasses(uri, source, class)
    local _, _, status = evaluateClassField(self, classes, key, false, nil, { source = 'initialization' })
    if status == 'missing' then return ast.next[receiver] end
end

--- 按接收者契约检查写入，不将实例自身的历史写入当作声明。
---@async
---@param uri Uri
---@param target integer
---@param key string|number|boolean
---@return VM.FieldStatus
function M:getFieldWriteStatus(uri, target, key)
    local ast = assert(self.files[uri])
    local graph = assert(self:getGraph(uri))
    local receiver = ast.first[target]
    if not receiver then
        return 'unknown'
    end
    local binding = graph.definitions[receiver]
    local source, class = writeReceiverClass(self, graph, uri, receiver)
    if source and class then
        if not classInitializer.isExact(assert(self.files[source]), class)
        or ast.kind[target] == 'method' and not graph.implicitMethodReads[receiver] then
            return 'found'
        end
        local value = ls.vm.evaluateType(self, source, class)
        return self:getDeclaredClassFieldStatus(value, key)
    end
    if namespaceField(self, uri, target) then return 'unknown' end
    local field = sharedReceiverKey(self, uri, ast, receiver)
    local value, complete = self:withEvaluation(ls.vm.evaluateNode, uri, receiver, nil, field)
    if not complete then
        return 'unknown'
    end
    local expanded, resolved = ls.vm.expandAliases(value)
    local abstract = resolved and ls.vm.asType(expanded)
    if not abstract then
        return 'unknown'
    end
    if abstract.classes then
        for _, declaration in ipairs(abstract.classes) do
            if declaration.uri == uri and binding and declaration.binding == binding then
                return 'found'
            end
        end
        local _, _, status = evaluateClassField(self, abstract.classes, key, true, abstract.arguments, { writing = true })
        local refined = abstract.refinement?.fields
        if status == 'missing' and refined then
            local _, _, match = evaluateRecordField(refined, key, true)
            return match
        end
        return status
    end
    if abstract.fields and not abstract.inferredFields then
        if self.tableSources[abstract.original or abstract]?.uri == uri
        and ls.vm.callResultOrigin(ast, graph, receiver) then
            return 'unknown'
        end
        local _, _, status = evaluateAbstractField(self, abstract, key, true, uri)
        return status
    end
    return 'unknown'
end

--- 按类继承顺序查询嵌套路径上的类绑定写入。
---@async
---@param value? VM.Value
---@param path (string|number|boolean)[]
---@return VM.Declarations?
function M:getClassNestedFieldDefinitions(value, path)
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then return nil end
    local abstract = ls.vm.asType(expanded)
    local queue = {}
    for _, class in ipairs(abstract?.classes or {}) do
        queue[#queue+1] = { declaration = class, arguments = abstract?.arguments }
    end
    local visited = {}
    local cursor = 1
    while cursor <= #queue do
        local target = queue[cursor]
        cursor = cursor + 1
        local class = target.declaration
        local key = '{}:{}' % { class.uri, class.node }
        if visited[key] then
            goto continue
        end
        visited[key] = true
        local ast = assert(self.files[class.uri])
        local graph = assert(self:getGraph(class.uri))
        local locations = {}
        for _, write in ipairs(graph.fieldWrites or {}) do
            local root, writePath = ls.vm.fieldPathRoot(ast, write.target)
            local binding = root and graph.definitions[root]
            if binding and graph.classTypes[binding] == class.node
            and writePath and ls.vm.fieldPathsEqual(path, writePath) then
                local receiver = ast.first[write.target]
                locations[#locations+1] = ast.next[receiver]
            end
        end
        if #locations > 0 then
            return { [class.uri] = locations }
        end
        local baseAst, base, source = annotation.classBody(self, class)
        local bindings
        if baseAst.kind[base] == 'cat-generics' then
            bindings = annotation.classBindings(self, class, target.arguments)
            if not bindings then
                return nil
            end
            base = baseAst.next[base]
        end
        while base do
            local kind = baseAst.kind[base]
            if kind == 'cat-name' or kind == 'cat-generic' then
                local parent, parentComplete = ls.vm.evaluateClassBase(self, class, source, base, nil, bindings)
                if parentComplete then
                    parent, parentComplete = ls.vm.expandAliases(parent)
                end
                if not parentComplete then
                    return nil
                end
                local parentType = ls.vm.asType(parent)
                for _, declaration in ipairs(parentType?.classes or {}) do
                    queue[#queue+1] = { declaration = declaration, arguments = parentType?.arguments }
                end
            end
            base = baseAst.next[base]
        end
        ::continue::
    end
end

---@async
---@param context VM.Evaluation
---@param classes VM.TypeDeclaration[]
---@param fieldName string
---@return VM.Declarations?
local function classInitializerFieldDefinitions(context, classes, fieldName)
    local vm = context.vm
    local definitions
    local seen = {}
    for _, class in ipairs(classes) do
        local ast = vm.files[class.uri]
        local graph = vm:getGraph(class.uri)
        if ast and graph and not classInitializer.isExact(ast, class.node) then
            local bindings = {}
            for binding, classNode in pairs(graph.classTypes or {}) do
                if classNode == class.node then
                    bindings[#bindings+1] = binding
                end
            end
            table.sort(bindings)
            for _, binding in ipairs(bindings) do
                local initializer = graph.declaredInitializers[binding]
                    or graph.globalWrites?[binding]?.initializer
                if type(initializer) == 'number' and ast.kind[initializer] == 'table' then
                    local value, complete = ls.vm.evaluateNode(context, class.uri, initializer)
                    if complete and type(value) == 'table' then
                        local source = vm.tableSources[value]
                        local fieldNode = source?.uri == class.uri and source.fields[fieldName]
                        if fieldNode then
                            local key = '{}:{}' % { class.uri, fieldNode }
                            if not seen[key] then
                                seen[key] = true
                                definitions = definitions or {}
                                definitions[class.uri] = definitions[class.uri] or {}
                                definitions[class.uri][#definitions[class.uri]+1] = fieldNode
                            end
                        end
                    end
                end
            end
        end
    end
    return definitions
end

---查询指定类及其继承链的具名字段定义来源。
---@async
---@param uri Uri
---@param className string
---@param fieldName string
---@return VM.Declarations?
function M:getClassFieldDefinitions(uri, className, fieldName)
    local classes, isClass = self:getTypeDeclarations(uri, className)
    if not isClass then
        return nil
    end
    return self:withEvaluation(function (context) ---@async
        local definitions
        evaluateClassField(self, classes, fieldName, true, nil, {
            onDefinitions = function (locations)
                definitions = ls.vm.mergeFieldSources(definitions, locations)
            end,
        })
        if not definitions then
            definitions = classInitializerFieldDefinitions(context, classes, fieldName)
        end
        return definitions
    end)
end

--- 对同名全局变量的多个直接赋值，只有各处声明一致才有共同的展示类型。
---@async
---@param vm VM
---@param uri Uri
---@param nodeId integer
---@return VM.Value?
---@return boolean
local function commonGlobalType(vm, uri, nodeId)
    local graph = assert(vm:getGraph(uri))
    local ast = assert(vm.files[uri])
    if not ls.vm.sharedGlobalName(graph, ast, nodeId) then
        return nil, false
    end
    local common
    for source, targets in pairs(vm:getDefinitions(uri, nodeId) or {}) do
        local sourceGraph = assert(vm:getGraph(source))
        for _, target in ipairs(targets) do
            local value, resolved = vm:evaluateDeclaration(source, target)
            if not sourceGraph.declaredTypes[target] then
                -- 模块表可能还有后续字段写入。只沿各入口共同导出的类提供导航。
                value = ls.vm.typeDefinitionValue(value)
                if not ls.vm.asType(value)?.classes then
                    return nil, false
                end
            end
            if not resolved or not ls.vm.asType(value) or common and not ls.vm.sameTypeMember(common, value) then
                return nil, false
            end
            common = value
        end
    end
    return common, common ~= nil
end

--- 表构造内的具名字段在声明处和使用处共享同一注解。
---@async
---@param uri Uri
---@param field integer
---@return VM.Value?
---@return boolean
function M:evaluateTableFieldForNavigation(uri, field)
    return ls.vm.evaluateTableField(self, uri, field)
end

--- 类预览允许逐个展示初始化项，无法求值的成员不影响同表其他字段。
---@async
---@param uri Uri
---@param binding integer
---@return table?
function M:getGlobalClassInitializer(uri, binding)
    local graph = assert(self:getGraph(uri))
    local ast = assert(self.files[uri])
    local write = graph.globalWrites?[binding] or graph.globalFieldWritesByNode?[binding]
    local initializer = write?.initializer or graph.declaredInitializers[binding]
    if type(initializer) ~= 'number' or ast.kind[initializer] ~= 'table' then
        return nil
    end
    local fields = {}
    local field = ast.first[initializer]
    while field do
        if ast.kind[field] == 'table-name' then
            local value, complete = self:evaluateTableFieldForNavigation(uri, field)
            if not complete then
                value = ls.vm.typeValue('any')
            end
            fields[ast.data[field]] = value
        end
        field = ast.next[field]
    end
    return fields
end

--- 为键求值未完成的局部索引读取提供声明预览，不发布为语义结果。
---@async
---@param uri Uri
---@param declaration integer
---@return VM.Value?
function M:getIndexReadPreview(uri, declaration)
    local ast = self.files[uri]
    local graph = self:getGraph(uri)
    if not ast or not graph or graph.reassignedLocals[declaration] or graph.capturedWrites[declaration]
    or graph.declaredTypes[declaration] then return nil end
    local node = graph.declaredInitializers[declaration]
    if ast.kind[node] ~= 'field' or ast.kind[ast.next[ast.first[node]]] == 'field-name' then return nil end
    local value, complete = self:evaluate(uri, ast.first[node])
    if not complete then return nil end
    local abstract = ls.vm.asType((ls.vm.expandAliases(value)))
    if not abstract or abstract.fields or abstract.indexers then return nil end
    local indexer = abstract.indexer
    if not indexer then return nil end
    local members = ls.vm.createUnion()
    members:add(indexer[2])
    members:add(nil)
    return members:result()
end

---@async
---@param vm VM
---@param uri Uri
---@param receiver? integer
---@param base? VM.Value
---@param complete? boolean
---@return VM.TypeDeclaration[]?
local function unresolvedLocalClasses(vm, uri, receiver, base, complete)
    if complete and ls.vm.asType(base)?.type ~= 'any' then return nil end
    local ast = vm.files[uri]
    if not ast or not receiver or ast.kind[receiver] ~= 'read' then return nil end
    local graph = vm:getBindings(uri)
    if not graph then return nil end
    local binding = graph.definitions[receiver]
    if not binding then return nil end
    local class = graph.classTypes[binding]
    if not class or graph.reassignedLocals[binding] or graph.capturedWrites[binding]
    or graph.castTargets[binding] or ast.kind[graph.declaredInitializers[binding]] ~= 'call' then
        return nil
    end
    return vm:getBoundClasses(uri, uri, class)
end

--- 导航允许从唯一的静态写入取得展示值。共享表的其他文件仍可能补写成员，
--- 因而不能把该初始化值当作完整的读点值存入流分析缓存。
---@async
---@param uri Uri
---@param nodeId integer
---@param forHover? boolean
---@return VM.Value?
---@return boolean
---@return boolean? candidate
function M:evaluateForNavigation(uri, nodeId, forHover)
    local ast = assert(self.files[uri])
    local value, complete = self:evaluate(uri, nodeId)
    if ast.kind[nodeId] == 'read' then
        if complete then
            return value, true
        end
        return commonGlobalType(self, uri, nodeId)
    end
    local source, target, field, initializer = self:getGlobalFieldSource(uri, nodeId)
    if source and field and self.files[source].tableFieldAnnotations[field] then
        return self:evaluateTableFieldForNavigation(source, field)
    end
    if complete then
        return value, true
    end
    if forHover then
        local receiver = ast.first[nodeId]
        local graph = ast.kind[receiver] == 'read' and self:getBindings(uri)
        local declaration = graph and graph.definitions[receiver]
        if graph and receiver and declaration and ast.kind[nodeId] == 'field' then
            local classes = graph.classTypes[declaration]
                and unresolvedLocalClasses(self, uri, receiver, self:evaluate(uri, receiver))
            if classes then
                local key = ast.data[ast.next[receiver]]
                local member, ready = evaluateClassField(self, classes, key, false, nil, { source = 'declarations' }, uri, nodeId)
                if ready then return member, true end
            end
            local preview = self:getIndexReadPreview(uri, declaration)
            if preview then
                local base = ls.vm.splitNil(preview)
                local member, ready = ls.vm.evaluateTypeField(self, base, ast.data[ast.next[receiver]], uri)
                if ready then return member, true, true end
            end
        end
        local candidate = self:getCandidateSignature(uri, nodeId)
        if candidate then
            return candidate, true, true
        end
    end
    if source and target then
        if field and initializer then
            value, complete = self:evaluate(source, initializer)
        else
            value, complete = self:evaluateFieldWrite(source, target)
        end
        if forHover and ls.vm.isFunctionSignature(value) then
            return nil, false
        end
        return value, complete
    end
    local root, path = ls.vm.fieldPathRoot(ast, nodeId)
    if root and path and #path > 0 and self:getGraph(uri)?.environments[root] == true then
        if ast.first[nodeId] == root and self:getClassTypeDeclaration(uri, root) then
            return nil, false
        end
        local base, resolved = self:evaluateForNavigation(uri, assert(ast.first[nodeId]))
        if resolved then
            local member, known, status = ls.vm.evaluateTypeField(self, base, path[#path], uri)
            if status == 'found' then
                return member, known
            end
        end
    end
    return nil, false
end

--- 查询固定键的普通表或记录字段来源；无法确认时交回静态定义查询。
---@async
---@param uri Uri
---@param nodeId integer
---@param navigation? boolean 交互式查询可沿共享表的静态来源继续查找
---@return VM.Declarations?
function M:getFieldDefinitions(uri, nodeId, navigation)
    return self:withEvaluation(function (context) ---@async
        local ast = assert(self.files[uri])
        local receiver = ast.first[nodeId]
        local environment = ast.environment and ast.kind[nodeId] == 'read'
                          and self:getGraph(uri)?.environmentBindings[nodeId] == ast.environment
        local selected = not environment and globalAlias.metaMethod(self, uri, ast, nodeId)
        if selected then return selected.sources end
        local base, complete
        if environment then
            base, complete = ls.vm.evaluateReadEnvironment(context, uri, nodeId)
        elseif navigation and receiver then
            base, complete = self:evaluateForNavigation(uri, receiver)
        else
            base, complete = ls.vm.evaluateNode(context, uri, receiver)
        end
        if not complete and receiver then base, complete = ls.vm.partialTable(context, uri, ast, receiver) end
        if complete then base = ls.vm.declaredTableLiteral(context, uri, ast, receiver, base) or base end
        local declared = navigation and unresolvedLocalClasses(self, uri, receiver, base, complete)
        if not complete and not declared then
            return nil
        end
        local key, keyComplete
        if environment then
            key, keyComplete = ast.data[nodeId], true
        else
            key, keyComplete = evaluateFieldKey(context, uri, ast, receiver)
        end
        if not keyComplete then
            return nil
        end
        local classes = declared or globalReceiverClasses(context, uri, ast, receiver)
        if classes then
            local classDefinitions
            evaluateClassField(self, classes, key, true, nil, {
                source = 'declarations',
                onDefinitions = function (locations)
                    classDefinitions = ls.vm.mergeFieldSources(classDefinitions, locations)
                end,
            })
            if classDefinitions or not complete then
                return classDefinitions
            end
        end
        local member = not environment and globalAlias.classField(context, uri, ast, nodeId, base, key)
        if member then return ls.vm.fieldSources(member) end
        local kind = type(key)
        local source = self.tableSources[base]
        if source and type(base) == 'table' and (kind == 'string' or kind == 'number' or kind == 'boolean')
        and (source.uri == uri or source.returns or not getmetatable(base)
            and (source.fields[key] or classTable.shared(self, uri, base))) then
            local definitions = {}
            local _, resolved, status = evaluateRawField(context, uri, ast, nodeId, base, key, true, { definitions = definitions })
            if not resolved then
                return nil
            end
            if next(definitions) then
                return definitions
            end
            if status == 'missing' then
                local binding, stable = localReceiverClass(context, uri, ast, receiver, base)
                if binding then
                    local classDefinitions
                    local function remember(locations)
                        classDefinitions = ls.vm.mergeFieldSources(classDefinitions, locations)
                    end
                    local declarations = self:getBoundClasses(uri, uri, binding.node)
                    evaluateClassField(self, declarations, key, true, nil, {
                        source = 'declarations',
                        onDefinitions = remember,
                    })
                    if stable and not classDefinitions then
                        evaluateClassField(self, { binding }, key, true, nil, {
                            source = 'writes',
                            onDefinitions = remember,
                        })
                    end
                    if classDefinitions then
                        return classDefinitions
                    end
                end
            end
        end
        if kind ~= 'string' and kind ~= 'number' and kind ~= 'boolean' then
            return nil
        end
        local expanded, expandedComplete = ls.vm.expandAliases(base)
        if not expandedComplete then
            return nil
        end
        local members = ls.vm.asUnion(expanded) or { expanded, n = 1 }
        local definitions
        for index = 1, members.n do
            local abstract = ls.vm.asType(members[index])
            local classes = abstract?.classes or basicTypeClasses(self, uri, members[index])
            if classes and not abstract?.exportClassFields?[key] and not abstract?.indexedMethods?[key] then
                evaluateClassField(self, classes, key, true, abstract?.arguments, {
                    writing = self:getGraph(uri)?.fieldWritesByNode[nodeId] ~= nil,
                    prototype = abstract?.prototype,
                    onDefinitions = function (locations)
                        definitions = ls.vm.mergeFieldSources(definitions, locations)
                    end,
                }, uri, nodeId)
            end
            if abstract and key ~= nil then
                definitions = ls.vm.mergeFieldSources(definitions, ls.vm.recordFieldSources(abstract, key))
            end
        end
        if not definitions and type(key) == 'string' then
            for index = 1, members.n do
                local classes = ls.vm.asType(members[index])?.classes
                if classes then
                    definitions = ls.vm.mergeFieldSources(
                        definitions,
                        classInitializerFieldDefinitions(context, classes, key)
                    )
                end
            end
        end
        return definitions
    end)
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param receiver integer
---@param base? VM.Value
---@param key string|number
---@return VM.TypeDeclaration[]?
local function inheritedReceiverClasses(context, uri, ast, node, receiver, base, key)
    local vm = context.vm
    if type(base) ~= 'table' or ast.kind[receiver] ~= 'read' or vm.tableSources[base]?.uri ~= uri then return nil end
    local binding, _, origin = localReceiverClass(context, uri, ast, receiver, base)
    if not binding or not origin then return nil end
    local graph = assert(vm:getGraph(uri))
    local write = graph.fieldWritesByNode[node]
    if write and ast.kind[write.initializer] == 'function' then return nil end
    local alias = graph.definitions[receiver]
    if not alias or graph.reassignedLocals[alias] or graph.reassignedLocals[origin]
    or graph.castTargets[alias] or graph.castTargets[origin] then return nil end
    local _, resolved, status = evaluateRawField(context, uri, ast, node, base, key, true)
    if resolved and status == 'missing' then
        return vm:getBoundClasses(uri, uri, binding.node)
    end
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver integer
---@return string|number|nil
local function classNavigationKey(context, uri, ast, receiver)
    local literal = fieldKey.literalOf(ast, ast.next[receiver])
    if type(literal) == 'number' then return literal end
    local key, complete = evaluateFieldKey(context, uri, ast, receiver)
    if complete and type(key) == 'string' then return key end
end

--- 分别查询类字段的注解声明与原型方法，不改变字段求值的优先级。
---@async
---@param uri Uri
---@param nodeId integer
---@return VM.Declarations? declarations
---@return VM.Declarations? implementations
function M:getClassFieldNavigation(uri, nodeId)
    return self:withEvaluation(function (context) ---@async
        local ast = assert(self.files[uri])
        local receiver = ast.first[nodeId]
        if not receiver then return nil, nil end
        local selected = globalAlias.metaMethod(self, uri, ast, nodeId)
        if selected then return nil, selected.sources end
        local key = classNavigationKey(context, uri, ast, receiver)
        if not key then return nil, nil end
        local base, complete = ls.vm.evaluateNode(context, uri, receiver)
        if not complete then
            return nil, nil
        end
        local expanded, expandedComplete = ls.vm.expandAliases(base)
        if not expandedComplete then
            return nil, nil
        end
        local declarations, implementations
        local inherited = inheritedReceiverClasses(context, uri, ast, nodeId, receiver, base, key)
        local members = ls.vm.asUnion(expanded) or { expanded, n = 1 }
        for index = 1, members.n do
            local abstract = ls.vm.asType(members[index])
            local classes = abstract?.classes or inherited
            local exported = type(key) == 'string' and abstract?.exportClassFields?[key]
            if exported then
                declarations = ls.vm.mergeFieldSources(declarations, exported)
            elseif type(key) == 'string' and abstract and abstract.indexedMethods?[key] then
                implementations = ls.vm.mergeFieldSources(implementations, ls.vm.recordFieldSources(abstract, key))
            elseif classes then
                local arguments = abstract?.arguments
                evaluateClassField(self, classes, key, true, arguments, {
                    prototype = abstract?.prototype,
                    writing = self:getGraph(uri)?.fieldWritesByNode[nodeId] ~= nil,
                    source = 'declarations',
                    onDefinitions = function (locations)
                        declarations = ls.vm.mergeFieldSources(declarations, locations)
                    end,
                })
                if type(key) == 'string' then
                    local methods = classField.methodSources(
                        self, classes, key, arguments, abstract?.prototype, uri, nodeId, inherited ~= nil
                    )
                    implementations = ls.vm.mergeFieldSources(implementations, methods)
                end
            end
        end
        local shared = not declarations and ls.vm.asType(expanded)
        if type(key) == 'string' and shared and shared.classes then
            local extras = globalAlias.sharedMethods(self, uri, ast, receiver, key, shared.type)
            implementations = ls.vm.mergeFieldSources(implementations, extras)
        end
        return declarations, implementations
    end)
end

--- 查询已知键的命中状态；未支持或证据不足时返回 unknown。
---@async
---@param uri Uri
---@param nodeId integer
---@return VM.FieldStatus
function M:getFieldStatus(uri, nodeId)
    return self:withEvaluation(getFieldStatus, uri, nodeId)
end

--- 列出类型可解析的补全字段及类绑定写入。
---@async
---@param vm VM
---@param value? VM.Value
---@param uri? Uri
---@param records? table<string, VM.RecordField>
---@param receiver? integer
---@param preview? { name?: string }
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
    local classes = abstract?.classes or basicTypeClasses(vm, uri, expanded)
    if classes then
        for _, name in ipairs(classFieldNames(vm, classes, abstract?.arguments) or {}) do
            if (not receiver or vm:canAccessMember(uri, receiver, name))
            and (not abstract?.prototype or select(3, evaluateClassField(vm, classes, name, true, abstract.arguments, {
                prototype = true,
            })) == 'found') then
                names[name] = true
            end
        end
        -- 只为当前类及其基类实际贡献的写入求值，跳过工作区中的无关字段。
        local nameFilter = preview?.name
        local index = not nameFilter and #classes > 1 and not abstract?.prototype
                  and vm:indexClassCompletionWrites(classes) or nil
        ---@type VM.ClassCompletionPlan
        local plan = { writes = index, preview = preview ~= nil, name = nameFilter }
        local allNames, writeOwners = classFieldNames(vm, classes, abstract?.arguments, nil, nil, 'all', nil, plan)
        for _, name in ipairs(allNames or {}) do
            if (not nameFilter or name == nameFilter) and not names[name]
            and (not receiver or vm:canAccessMember(uri, receiver, name)) then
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

--- 查询重绑环境中裸名的声明状态，不以 nil 值代替声明来源。
---@async
---@param uri Uri
---@param nodeId integer
---@return VM.FieldStatus
function M:getEnvironmentNameDeclarationStatus(uri, nodeId)
    return self:withEvaluation(function (context) ---@async
        local ast = assert(self.files[uri])
        local graph = assert(self:getGraph(uri))
        local name = ast.data[nodeId]
        local binding = graph.environmentBindings[nodeId]
        local implicit
        if not binding then
            implicit = graph.implicitEnvironmentReads[nodeId]
        end
        local sources
        if binding then
            sources = graph.valueReads[nodeId]
        else
            sources = implicit
        end
        if sources == false then
            return 'unknown'
        end
        local annotation = binding and (graph.declaredTypes[binding] or graph.classTypes[binding])
        if not binding and implicit and #implicit == 1 and implicit[1] ~= 0 then
            annotation = graph.declaredTypes[implicit[1]] or graph.classTypes[implicit[1]]
        end
        if annotation and (not sources or #sources == 1 and (not binding or sources[1] == binding)) then
            local value, complete = ls.vm.evaluateType(self, uri, annotation)
            if not complete then
                return 'unknown'
            end
            local _, _, status = ls.vm.evaluateTypeField(self, value, name, uri)
            if status ~= 'missing' then
                return status
            end
        end
        local environments = {}
        if sources then
            for _, source in ipairs(sources) do
                if source ~= 0 then
                    local initializer = graph.declaredInitializers[source]
                    if type(initializer) ~= 'number' or graph.declaredReturnSlots[source] then
                        return 'unknown'
                    end
                    environments[#environments+1] = initializer
                end
            end
        else
            local environment = graph.environments[nodeId]
            if type(environment) ~= 'number' then
                return 'unknown'
            end
            environments[1] = environment
        end
        local found, missing = false, false
        for _, source in ipairs(implicit or {}) do
            if source == 0 then
                return 'unknown'
            end
        end
        for _, environment in ipairs(environments) do
            local base, complete = ls.vm.evaluateNode(context, uri, environment)
            if not complete or type(base) ~= 'table' or ls.vm.asUnion(base) then
                return 'unknown'
            end
            local abstract = ls.vm.asType(base)
            if abstract then
                local _, _, status = ls.vm.evaluateTypeField(self, base, name, uri)
                if status == 'unknown' then
                    return 'unknown'
                end
                found = found or status == 'found'
                missing = missing or status == 'missing'
            elseif getmetatable(base) == nil and base ~= self.environment then
                local declared = self.tableSources[base]?.fields[name] ~= nil
                local writes, resolved = relevantFieldWrites(context, uri, ast, nodeId, base)
                if not resolved or not writes then
                    return 'unknown'
                end
                for _, write in ipairs(writes) do
                    if not write.write.castActions then
                        ---@type boolean?
                        local match = rawequal(write.key, name)
                        if not match and (isDynamicFieldKey(write.key) or ls.vm.asUnion(write.key)) then
                            match = matchesDynamicField(write.key, name)
                            if match == nil then
                                return 'unknown'
                            end
                        end
                        if match then
                            if write.unknownBase then
                                return 'unknown'
                            end
                            declared = true
                        end
                    end
                end
                found = found or declared
                missing = missing or not declared
            else
                return 'unknown'
            end
        end
        if found and not missing then
            return 'found'
        end
        if missing and not found then
            return 'missing'
        end
        return 'unknown'
    end)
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
        while field do
            if ast.kind[field] == 'table-name' and ast.data[field] == key then
                target = ast.first[field]
                break
            end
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
        if ast.kind[field] == 'table-name' then
            local name = ast.data[field]
            if type(name) == 'string' then
                names[name] = true
            end
        end
        field = ast.next[field]
    end
end

--- 只对没有本地写入和环境重绑的外部全局类表跳过读点流分析。
--- 声明和扩展字段仍通过共享环境查询，保留跨文件的写入顺序和签名。
---@param vm VM
---@param uri Uri
---@param receiverId integer
---@return string?
local function externalClassReceiver(vm, uri, receiverId)
    local ast = vm.files[uri]
    if not ast or ast.kind[receiverId] ~= 'read' then
        return nil
    end
    local graph = assert(vm:getBindings(uri))
    local name = ls.vm.sharedGlobalName(graph, ast, receiverId)
    if not name or graph.flowReady or graph.environmentBindings[receiverId]
    or next(graph.implicitEnvironmentWrites) then
        return nil
    end
    local declarations = vm:getDeclarations('global:' .. name)
    if not declarations then
        return nil
    end
    local source, targets = next(declarations)
    if not source or source == uri or next(declarations, source) or not targets or #targets ~= 1 then
        return nil
    end
    local binding = assert(vm:getBindings(source))
    local target = targets[1]
    if not classInitializer.globalTableClass(vm.files[source], binding, target) then
        return nil
    end
    for _, entry in ipairs(graph.fieldWrites or {}) do
        local node = entry.target
        local receiver = ast.first[node]
        if receiver and ast.data[ast.next[receiver]] == name then
            return nil
        end
        -- 动态下标也可能写入当前接收者，只检查根名，不要求整条路径静态可解。
        while ast.kind[node] == 'field' or ast.kind[node] == 'index' or ast.kind[node] == 'method'
        or ast.kind[node] == 'paren' do
            node = ast.first[node]
        end
        if ast.kind[node] == 'read' and ast.data[node] == name then
            return nil
        end
    end
    return name
end

--- 新输入的裸名还没有读点，只能使用不依赖读点位置的绑定。
---@param uri Uri
---@param offset integer
---@param name string
---@return integer?
function M:getStableCompletionReceiver(uri, offset, name)
    local locals = self:getVisibleLocals(uri, offset)
    local declaration = locals[name]
    if declaration then
        local graph = self:getBindings(uri)
        if graph and graph.classTypes[declaration] and not graph.reassignedLocals[declaration]
        and not graph.capturedWrites[declaration] and not graph.castTargets[declaration] then
            return declaration
        end
        return nil
    end
    if locals._ENV then
        return nil
    end
    -- 只有外部唯一类表且文件内没有相关写入时，所有共享环境引用才等价。
    -- 此时 evaluateCompletionReceiver 直接查全局字段，不使用其他读点的流事实。
    local references = self:getDeclarations('name-use:' .. name)
    for _, node in ipairs(references?[uri] or {}) do
        if externalClassReceiver(self, uri, node) == name then
            return node
        end
    end
    return nil
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param receiverId integer
---@return VM.Value?
---@return boolean
local function evaluateCompletionReceiver(context, uri, receiverId)
    if context.vm.files[uri]?.kind[receiverId] == 'name' then
        return ls.vm.evaluateDeclaration(context, uri, receiverId)
    end
    local name = externalClassReceiver(context.vm, uri, receiverId)
    if name then
        return ls.vm.evaluateEnvironmentField(context, uri, receiverId, name)
    end
    return ls.vm.evaluateFieldReceiver(context, uri, receiverId)
end

---@async
---@param vm VM
---@param uri Uri
---@param receiverId integer
---@return VM.Value?
local function completionClass(vm, uri, receiverId)
    local source, node = vm:getClassTypeDeclaration(uri, receiverId)
    local name = source and node and vm.files[source]?.data[node]
    if source and node and type(name) == 'string' then
        local value, complete = ls.vm.evaluateNamedType(vm, source, name)
        local instance = ls.vm.asType(value)
        if complete and instance?.classes and source ~= uri then
            instance.classes = vm:getBoundClasses(uri, source, node)
        end
        if complete then
            return value
        end
    end
    return nil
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
    local origin, returns, literal = returnedTablePoints(context, uri, ast, receiver, base)
    if not origin then return false end
    local keys = {}
    for key in pairs(base) do keys[key] = true end
    ---@param writes? VM.ReachableFieldWrite[]
    local function collect(writes)
        for _, write in ipairs(writes or {}) do
            if not write.unknownBase and (type(write.key) == 'string' or type(write.key) == 'number') then
                keys[write.key] = true
            end
        end
    end
    while origin and returns and literal do
        local source = assert(context.vm.files[origin])
        for _, point in ipairs(returns) do
            collect(relevantFieldWrites(context, origin, source, point, literal, nil, true))
        end
        origin, returns, literal = previousReturn(context.vm, literal)
    end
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
---@param context VM.Evaluation
---@param uri Uri
---@param receiverId integer
---@param numericKeys? table<number, true> # 点号补全同时收集数字键，共用接收者和类声明。
---@param preview? { name?: string }
---@return table<string, true> names
---@return table<string, VM.RecordField[]> records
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
    local value, complete = evaluateCompletionReceiver(context, uri, receiverId)
    -- 共享表的其他字段可能无法求值。仅为补全沿导航路径查找当前字段的唯一静态来源。
    if not complete then
        if ast.kind[receiverId] == 'field' then
            value, complete = vm:evaluateForNavigation(uri, receiverId)
        elseif ast.kind[receiverId] == 'read' then
            value, complete = commonGlobalType(vm, uri, receiverId)
        end
    end
    if complete then value = ls.vm.declaredTableLiteral(context, uri, ast, receiverId, value) or value end
    local classNames, classFields
    local returnedReceiver = complete and type(value) == 'table'
                         and returnedTablePoints(context, uri, ast, receiverId, value) ~= nil
    if not returnedReceiver then collectSyntaxFields(vm, uri, ast, graph, receiverId, names) end
    local classValue = completionClass(vm, uri, receiverId)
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
                local classes = abstract?.classes or basicTypeClasses(vm, uri, member)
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
    local nestedContext = isNestedTable and fieldReadContext(context, uri, rawTable) or context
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
---@return table<string, true> names
---@return table<string, VM.RecordField[]> records
function M:getFieldCompletionList(uri, receiverId, numericKeys, name)
    return self:withEvaluation(getFieldCompletionNames, uri, receiverId, numericKeys, { name = name })
end

--- 查询接收者静态数字索引候选。
---@async
---@param uri Uri
---@param receiverId integer
---@return table<number, true>
function M:getNumericFieldCompletionKeys(uri, receiverId)
    return self:withEvaluation(function (context) ---@async
        local keys = {}
        local value, complete = evaluateCompletionReceiver(context, uri, receiverId)
        collectNumericKeys(self, keys, complete and value, completionClass(self, uri, receiverId))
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
