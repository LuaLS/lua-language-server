local guide = require 'parser.guide'
---@type VM.AnnotationHelpers
local annotation = require 'vm.annotation'
---@type VM.SignatureOverloadAPI
local signatureOverload = require 'vm.signature-overload'

---@alias VM.FieldStatus 'found'|'missing'|'unknown'

--- 把基础表值已有的字段并入写入树；无法确定字段时报告不完整。
---@param tree table
---@param value? VM.Value
---@return boolean
local function seedFieldTree(tree, value)
    if value == nil then
        return true
    end
    if type(value) == 'table' and getmetatable(value) == nil then
        for key, fieldValue in pairs(value) do
            if type(key) ~= 'string' and type(key) ~= 'number' then
                return false
            end
            tree[key] = { value = fieldValue, leaf = true }
        end
        return true
    end
    local abstract = ls.vm.asType(value)
    if not abstract or abstract.type ~= 'table' or abstract.array or abstract.tuple then
        return false
    end
    if abstract.fields then
        for _, field in ipairs(abstract.fields) do
            tree[field.name] = { value = field.value, leaf = true }
        end
    end
    if abstract.indexers then
        for _, field in ipairs(abstract.indexers) do
            local key = field.key
            if type(key) == 'string' or type(key) == 'number' then
                tree[key] = { value = field.value, leaf = true }
            else
                return false
            end
        end
    elseif abstract.indexer then
        local key = abstract.indexer[1]
        if type(key) == 'string' or type(key) == 'number' then
            tree[key] = { value = abstract.indexer[2], leaf = true }
        else
            return false
        end
    end
    return true
end

--- 沿写入路径取下层节点；遇到基础表值的叶节点时展开为子节点。
---@param node table
---@param key string|number|boolean
---@return table?
local function descendFieldTree(node, key)
    local child = node[key]
    if not child then
        child = {}
        node[key] = child
        return child
    end
    if not child.leaf then
        return child
    end
    local value = child.value
    if type(value) ~= 'table' or getmetatable(value) ~= nil then
        return nil
    end
    local expanded = {}
    for innerKey, innerValue in pairs(value) do
        if type(innerKey) ~= 'string' and type(innerKey) ~= 'number' then
            return nil
        end
        expanded[innerKey] = { value = innerValue, leaf = true }
    end
    node[key] = expanded
    return expanded
end

---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@param name string
---@param writes? table<Uri, integer?> 各文件在该读取点可见的共享环境写入
---@param offset? integer
---@return VM.Value? value
---@return boolean complete
local function evaluateGlobalFieldTable(context, uri, nodeId, name, writes, offset)
    local vm = context.vm
    local ast = assert(vm.files[uri])
    offset = offset or guide.getRange(ast, nodeId)
    local declarations = vm:getDeclarations('global:' .. name) or {}
    local sources = {}
    for source in pairs(writes or { [uri] = true }) do
        sources[#sources+1] = source
    end
    table.sort(sources)
    local tree = {}
    local found = false
    for _, source in ipairs(sources) do
        local graph = vm:getGraph(source)
        local base, baseNode
        for _, node in ipairs(declarations[source] or {}) do
            local write = graph?.globalWrites?[node]
            if  write
            and not graph?.globalFieldWritesByNode?[node]
            and (source ~= uri or write.finish <= offset)
            and (not base or base.finish <= write.finish)
            then
                base, baseNode = write, node
            end
        end
        if base then
            local value
            local complete = true
            local declared = graph?.declaredTypes[baseNode]
            if declared then
                value, complete = ls.vm.evaluateType(vm, source, declared)
            elseif base.initializer == false then
                complete = false
            elseif type(base.initializer) == 'number' then
                local initializer = base.initializer
                ---@cast initializer integer
                value, complete = ls.vm.evaluateNode(context, source, initializer, base.returnIndex)
            end
            if not complete then
                return nil, false
            end
            if not seedFieldTree(tree, value) then
                return nil, false
            end
            if next(tree) then
                found = true
            end
        end
        local entries = graph?.globalFieldWrites
        for _, entry in ipairs(entries or {}) do
            if  entry.name == name
            and (source ~= uri or entry.finish <= offset)
            and (not base or base.finish < entry.finish)
            then
                local value
                local complete = true
                if entry.initializer == true then
                    value = nil
                elseif type(entry.initializer) == 'number' then
                    local initializer = entry.initializer
                    ---@cast initializer integer
                    value, complete = ls.vm.evaluateNode(context, source, initializer, entry.returnIndex)
                    if not complete then
                        return nil, false
                    end
                end
                local node = tree
                for index = 1, #entry.path - 1 do
                    local child = descendFieldTree(node, entry.path[index])
                    if not child then
                        return nil, false
                    end
                    node = child
                end
                node[entry.path[#entry.path]] = { value = value, leaf = true }
                found = true
            end
        end
    end
    if not found then
        return nil, true
    end
    local build
    ---@param child table
    ---@return VM.Value
    local function childValue(child)
        if child.leaf then
            return child.value
        end
        return build(child)
    end
    ---@param node table
    ---@return VM.Value
    function build(node)
        local names, indexes = {}, {}
        for key in pairs(node) do
            if type(key) == 'string' then
                names[#names+1] = key
            else
                indexes[#indexes+1] = key
            end
        end
        table.sort(names, ls.util.stringLess)
        table.sort(indexes)
        local fields = {}
        local indexers = {}
        for _, key in ipairs(indexes) do
            indexers[#indexers+1] = {
                key = key,
                value = childValue(node[key]),
            }
        end
        for _, key in ipairs(names) do
            fields[#fields+1] = {
                name = key,
                value = childValue(node[key]),
            }
        end
        if #indexers > 0 then
            local result = ls.vm.createMultiIndexTable(indexers)
            if #fields > 0 then
                result.fields = fields
            end
            return result
        end
        return ls.vm.createRecord(fields)
    end
    return build(tree), true
end

--- 读取共享环境中在该位置可见的字段值。
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@param name string
---@param offset? integer
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateEnvironmentField(context, uri, nodeId, name, offset)
    local vm = context.vm
    local writes = vm:getSharedEnvironmentWrites(uri, nodeId, name, offset)
    if not writes then
        return evaluateGlobalFieldTable(context, uri, nodeId, name, nil, offset)
    end
    local hasFieldWrite = false
    local ast = assert(vm.files[uri])
    offset = offset or guide.getRange(ast, nodeId)
    for source, target in pairs(writes) do
        local sourceGraph = vm:getGraph(source)
        local fieldWrite = sourceGraph?.globalFieldWritesByNode?[target]
        if fieldWrite and fieldWrite.name == name then
            hasFieldWrite = true
        else
            local baseWrite = sourceGraph?.globalWrites?[target]
                or sourceGraph?.fieldWritesByNode?[target]
            local baseFinish = baseWrite?.finish
            for _, entry in ipairs(sourceGraph?.globalFieldWrites or {}) do
                if  entry.name == name
                and (source ~= uri or entry.finish <= offset)
                and (not baseFinish or baseFinish < entry.finish) then
                    hasFieldWrite = true
                    break
                end
            end
        end
    end
    if hasFieldWrite then
        return evaluateGlobalFieldTable(context, uri, nodeId, name, writes, offset)
    end
    local targetUri, target = uri, writes[uri]
    if not target then
        local source, node = next(writes)
        if not source then
            return nil, true
        end
        if next(writes, source) then
            return nil, false
        end
        targetUri, target = source, node
    end
    local graph = vm:getGraph(targetUri)
    local declared = graph?.declaredTypes?[target]
    if declared then
        return ls.vm.evaluateType(vm, targetUri, declared)
    end
    local write = graph?.globalWrites?[target] or graph?.fieldWritesByNode[target]
    if not write or write.initializer == false then
        return nil, false
    end
    if write.initializer == true then
        return nil, true
    end
    return ls.vm.evaluateNode(context, targetUri, write.initializer, write.returnIndex)
end

---@param context VM.Evaluation
---@param uri Uri
---@param target integer
---@return boolean
local function mayUseSharedEnvironment(context, uri, target)
    local environment, complete = ls.vm.evaluateReadEnvironment(context, uri, target)
    if not complete then
        return false
    end
    if environment == context.vm.environment then
        return true
    end
    local members = ls.vm.asUnion(environment)
    if members then
        for _, member in members:each() do
            if member == context.vm.environment then
                return true
            end
        end
    end
    return false
end

--- 应用共享环境裸名读点可达的类型转换。
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param value? VM.Value
---@return VM.Value? value
---@return boolean complete
function ls.vm.applyEnvironmentCasts(context, uri, ast, nodeId, value)
    local graph = context.vm:getGraph(uri)
    local receiver = ast.first[nodeId]
    local name = ast.kind[nodeId] == 'read' and ast.data[nodeId]
              or receiver and ast.data[ast.next[receiver]]
    local casts = ls.vm.createUnion()
    local matched, coverage = {}, nil
    for _, entry in ipairs(graph?.fieldReadWrites[nodeId] or {}) do
        local write = entry.write
        local target = write.target
        local targetReceiver = ast.kind[target] == 'field' and ast.first[target]
        local targetName = targetReceiver and ast.data[ast.next[targetReceiver]] or ast.data[target]
        local shared = ast.kind[target] == 'read' and mayUseSharedEnvironment(context, uri, target)
        if targetReceiver then
            local receiverValue, complete = ls.vm.evaluateNode(context, uri, targetReceiver)
            shared = complete and receiverValue == context.vm.environment
        end
        if write.castActions and targetName == name and shared then
            local skip = false
            local conditionalWrite = false
            for _, other in ipairs(graph?.fieldReadWrites[nodeId] or {}) do
                local otherTarget = other.write.target
                local otherReceiver = ast.kind[otherTarget] == 'field' and ast.first[otherTarget]
                local otherName = otherReceiver and ast.data[ast.next[otherReceiver]] or ast.data[otherTarget]
                local otherShared = ast.kind[otherTarget] == 'read'
                                and mayUseSharedEnvironment(context, uri, otherTarget)
                if otherReceiver then
                    local otherValue, complete = ls.vm.evaluateNode(context, uri, otherReceiver)
                    otherShared = complete and otherValue == context.vm.environment
                end
                if other.write ~= write and not other.write.castActions
                and otherName == name and otherShared
                and other.write.finish > write.finish then
                    if other.conditional then
                        conditionalWrite = true
                    else
                        skip = true
                    end
                end
            end
            if skip then
                goto continue
            end
            local old, complete = ls.vm.evaluateNode(context, uri, write.target)
            if not complete then
                return nil, false
            end
            local cast
            cast, complete = ls.vm.applyCastSequence(context.vm, uri, ast, old, write.castActions)
            if not complete then
                return nil, false
            end
            if entry.conditional then
                casts:add(cast)
                matched[write] = true
                coverage = entry.coverage
            elseif conditionalWrite then
                local members = ls.vm.createUnion()
                members:add(value)
                members:add(cast)
                value = members:result()
            else
                value = cast
            end
        end
        ::continue::
    end
    if casts.n > 0 then
        local allCovered = coverage ~= nil
        for write in pairs(coverage or {}) do
            if not matched[write] then
                allCovered = false
                break
            end
        end
        if not allCovered then
            casts:add(value)
        end
        value = casts:result()
    end
    return value, true
end

---@param key VM.Value
---@param fieldKey? VM.Value
---@return boolean?
local function matchesDynamicField(key, fieldKey)
    local forward = ls.vm.canCast(key, fieldKey)
    local backward = ls.vm.canCast(fieldKey, key)
    if forward or backward then
        return true
    end
    if forward == nil or backward == nil then
        return nil
    end
    return false
end

---@param key? VM.Value
---@return boolean
local function isDynamicFieldKey(key)
    local keyType = ls.vm.asType(key)?.type
    return keyType == 'integer' or keyType == 'number' or keyType == 'float'
        or keyType == 'string' or keyType == 'boolean' or keyType == 'any' or keyType == 'unknown'
        or keyType == 'table' or keyType == 'function' or keyType == 'thread' or keyType == 'userdata'
end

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

---@param abstract VM.Type
---@param key? VM.Value
---@param queryStatus? boolean
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
local function evaluateIndexTableField(abstract, key, queryStatus)
    local union = ls.vm.asUnion(key)
    if union then
        return evaluateFieldKeyUnion(union, queryStatus, function (member)
            return evaluateIndexTableField(abstract, member, queryStatus)
        end)
    end
    if isDynamicFieldKey(key) then
        assert(key ~= nil)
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
    local value, complete, found = ls.vm.findIndexField(abstract, key)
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
        if index and index >= 1 and index <= slots.n then
            return slots[index], not queryStatus, 'found'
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

---@param array VM.ValuePack
---@param key? VM.Value
---@param queryStatus? boolean
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
local function evaluateArrayField(array, key, queryStatus)
    local union = ls.vm.asUnion(key)
    if union then
        return evaluateFieldKeyUnion(union, queryStatus, function (member)
            return evaluateArrayField(array, member, queryStatus)
        end)
    end
    if type(key) == 'number' then
        if key >= 1 and math.tointeger(key) then
            return array[1], not queryStatus, 'found'
        end
        return nil, not queryStatus, 'missing'
    end
    if isDynamicFieldKey(key) then
        assert(key ~= nil)
        local matched = matchesDynamicField(key, ls.vm.typeValue('integer'))
        if matched == true then
            return array[1], not queryStatus, 'found'
        end
        if matched == false then
            return nil, not queryStatus, 'missing'
        end
    end
    if key == nil or type(key) == 'string' or type(key) == 'boolean' then
        return nil, not queryStatus, 'missing'
    end
    return nil, false, 'unknown'
end

---@param fields VM.RecordField[]
---@param key? VM.Value
---@param queryStatus? boolean
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
local function evaluateRecordField(fields, key, queryStatus)
    local union = ls.vm.asUnion(key)
    if union then
        return evaluateFieldKeyUnion(union, queryStatus, function (member)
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
    if type(key) ~= 'string' then
        return nil, true, 'missing'
    end
    for _, field in ipairs(fields) do
        if field.name == key then
            if queryStatus then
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
        return evaluateFieldKeyUnion(union, queryStatus, function (member)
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

---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param base table
---@return { key: VM.Value, write: VM.FieldWrite, initializer: integer|false, returnIndex?: integer, finish: integer, loop?: integer, conditional?: true, unknownBase?: true, rank?: integer, coveredBy?: table<VM.FieldWrite, true> }[]? writes
---@return boolean complete
local function relevantFieldWrites(context, uri, ast, nodeId, base)
    local graph = assert(context.vm:getGraph(uri))
    local offset = guide.getRange(ast, nodeId)
    local readScope = graph.fieldReadScopes[nodeId] or ast.root
    local scopes = {}
    local scope = readScope
    while scope do
        scopes[scope] = true
        scope = graph.fieldScopeParents[scope]
    end
    local writes = {}
    ---@param write VM.FieldWrite
    ---@param conditional? boolean
    ---@param rank? integer 离读点的流点距离，越小表示执行越晚
    ---@param coveredBy? table<VM.FieldWrite, true> 该读点路径上必然覆盖这次写入的确定写入
    ---@param rebindings? table<integer, true>
    ---@return boolean complete
    local function add(write, conditional, rank, coveredBy, rebindings)
        local environmentWrite = ast.kind[write.target] == 'read'
        local receiver = environmentWrite and graph.environments[write.target] or ast.first[write.target]
        local writtenBase, baseComplete
        if environmentWrite then
            writtenBase, baseComplete = ls.vm.evaluateReadEnvironment(context, uri, write.target)
        elseif type(receiver) == 'number' then
            writtenBase, baseComplete = ls.vm.evaluateNode(context, uri, receiver)
        else
            return false
        end
        if writtenBase == context.vm.environment then
            return true
        end
        local abstract = ls.vm.asType(writtenBase)
        local unknownBase = not baseComplete
            or abstract and (abstract.type == 'any' or abstract.type == 'unknown'
                or abstract.type == 'table' or abstract.classes ~= nil)
        local members = ls.vm.asUnion(writtenBase)
        local matches = rawequal(writtenBase, base)
        if members then
            local memberMatch = false
            for _, member in members:each() do
                if rawequal(member, base) then
                    memberMatch = true
                elseif ls.vm.asType(member) or ls.vm.asUnion(member) then
                    unknownBase = true
                end
            end
            matches = memberMatch
            local readReceiver = ast.first[nodeId]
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
        if unknownBase or matches then
            local writtenKey, complete
            if environmentWrite then
                writtenKey, complete = ast.data[write.target], true
            else
                writtenKey, complete = evaluateFieldKey(context, uri, ast, assert(ast.first[write.target]))
            end
            if not complete or writtenKey == nil then
                return false
            end
            writes[#writes+1] = {
                key = writtenKey,
                write = write,
                initializer = write.initializer,
                returnIndex = write.returnIndex,
                finish = write.finish,
                loop = write.loop,
                conditional = conditional or nil,
                unknownBase = unknownBase or nil,
                rank = rank,
                coveredBy = coveredBy,
            }
        end
        return true
    end
    local reachable = graph.fieldReadWrites[nodeId]
    if reachable then
        for _, entry in ipairs(reachable) do
            if not add(entry.write, entry.conditional, entry.rank, entry.coveredBy, entry.rebindings) then
                return nil, false
            end
        end
    end
    ---@type VM.FieldWrite[]
    local fieldWrites = graph.fieldWrites or {}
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
                    return nil, false
                end
            end
        end
    end
    return writes, true
end

---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param base table
---@return Uri? origin
---@return integer[]? returns
local function returnedTablePoints(context, uri, ast, nodeId, base)
    local source = context.vm.tableSources[base]
    local returns = source?.returns
    if not source or not returns then
        return nil
    end
    if source.uri == uri then
        local graph = assert(context.vm:getGraph(uri))
        local origin = graph.fieldReadScopes[returns[1]]
        local scope = graph.fieldReadScopes[nodeId] or ast.root
        while scope do
            if scope == origin then
                return nil
            end
            scope = graph.fieldScopeParents[scope]
        end
    end
    return source.uri, returns
end

---@param vm VM
---@param uri Uri
---@param write VM.FieldWrite
---@return VM.Value? value
---@return boolean complete
local function evaluateOpaqueFieldWrite(vm, uri, write)
    if write.declaredType then
        return ls.vm.evaluateType(vm, uri, write.declaredType)
    end
    local any = ls.vm.typeValue('any')
    return ls.vm.createIndexTable(any, any), true
end

---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param base table
---@param key? VM.Value
---@param queryStatus? boolean
---@param definitions? VM.Declarations
---@param includeNilWrites? boolean
---@param atReturn? boolean
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
local function evaluateRawField(context, uri, ast, nodeId, base, key, queryStatus, definitions, includeNilWrites, atReturn)
    local union = ls.vm.asUnion(key)
    if union then
        return evaluateFieldKeyUnion(union, queryStatus, function (member)
            return evaluateRawField(context, uri, ast, nodeId, base, member, queryStatus, nil, includeNilWrites, atReturn)
        end)
    end
    local dynamic = isDynamicFieldKey(key)
    local writes, writesComplete = relevantFieldWrites(context, uri, ast, nodeId, base)
    if not writesComplete or not writes then
        return nil, false, 'unknown'
    end
    ---@param left? VM.Value
    ---@param right? VM.Value
    ---@return boolean?
    local function canMatch(left, right)
        if rawequal(left, right) then
            return true
        end
        if isDynamicFieldKey(left) or isDynamicFieldKey(right)
        or ls.vm.asUnion(left) or ls.vm.asUnion(right) then
            if left == nil then
                return false
            end
            return matchesDynamicField(left, right)
        end
        return false
    end
    --- 判断一次写入是否比当前写入执行得更晚；同一流点内按源码位置取舍。
    ---@param candidate table
    ---@param current table
    ---@return boolean
    local function laterWrite(candidate, current)
        if candidate.rank and current.rank and candidate.rank ~= current.rank then
            return candidate.rank < current.rank
        end
        return (candidate.finish or 0) > (current.finish or 0)
    end
    ---@param candidate? VM.Value
    ---@return VM.Value? value
    ---@return boolean complete
    ---@return boolean uncertain
    ---@return boolean written
    local function readCandidate(candidate)
        local matching = {}
        local cover
        for _, write in ipairs(writes) do
            local matched
            if atReturn then
                matched = not write.write.castActions and rawequal(candidate, write.key)
            else
                matched = canMatch(candidate, write.key)
            end
            if matched == nil then
                return nil, false, true, false
            end
            if matched then
                if write.unknownBase or write.initializer == false then
                    return nil, false, true, false
                end
                if  not write.conditional
                and not isDynamicFieldKey(write.key)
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
        end
        local values = ls.vm.createUnion()
        local uncertain = false
        local written = false
        local nodes = definitions and {}
        for _, write in ipairs(matching) do
            local overwritten
            if cover and not write.loop then
                if write.coveredBy then
                    overwritten = write.coveredBy[cover.write] == true
                elseif not write.rank then
                    overwritten = cover.finish > write.finish
                end
            end
            if not overwritten then
                local value
                if write.write.castActions then
                    local current, complete = ls.vm.evaluateNode(context, uri, write.write.target)
                    if not complete then
                        return nil, false, true, false
                    end
                    value, complete = ls.vm.applyCastSequence(context.vm, uri, ast, current, write.write.castActions)
                    if not complete then
                        return nil, false, true, false
                    end
                elseif write.write.opaqueTable then
                    local complete
                    value, complete = evaluateOpaqueFieldWrite(context.vm, uri, write.write)
                    if not complete then
                        return nil, false, true, false
                    end
                elseif type(write.initializer) == 'number' then
                    local complete
                    value, complete = ls.vm.evaluateNode(context, uri, write.initializer, write.returnIndex)
                    if not complete then
                        if not atReturn then
                            return nil, false, true, false
                        end
                        value = ls.vm.createType('unknown')
                    end
                end
                values:add(value)
                if nodes then
                    local receiver = ast.first[write.write.target]
                    nodes[#nodes+1] = ast.next[receiver]
                end
                uncertain = true
            end
        end
        if not cover then
            local value = rawget(base, candidate)
            values:add(value)
            written = value ~= nil
            if queryStatus and not atReturn and not written and not uncertain and type(candidate) == 'string' then
                local origin, returns = returnedTablePoints(context, uri, ast, nodeId, base)
                if origin and returns then
                    local originAst = assert(context.vm.files[origin])
                    for _, node in ipairs(returns) do
                        local locations = definitions and {}
                        local returned, complete = evaluateRawField(
                            context, origin, originAst, node, base, candidate, true, locations, nil, true
                        )
                        if complete and returned ~= nil then
                            uncertain = true
                            if not definitions or not locations then
                                break
                            end
                            local merged = assert(ls.vm.mergeFieldSources(definitions, locations))
                            for originUri, originNodes in pairs(merged) do
                                definitions[originUri] = originNodes
                            end
                        end
                    end
                end
            end
            if definitions and nodes then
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
        else
            local value
            if cover.write.castActions then
                local current, complete = ls.vm.evaluateNode(context, uri, cover.write.target)
                if not complete then
                    return nil, false, true, false
                end
                value, complete = ls.vm.applyCastSequence(context.vm, uri, ast, current, cover.write.castActions)
                if not complete then
                    return nil, false, true, false
                end
            elseif cover.write.opaqueTable then
                local complete
                value, complete = evaluateOpaqueFieldWrite(context.vm, uri, cover.write)
                if not complete then
                    return nil, false, true, false
                end
            elseif type(cover.initializer) == 'number' then
                local complete
                value, complete = ls.vm.evaluateNode(context, uri, cover.initializer, cover.returnIndex)
                if not complete then
                    if not atReturn then
                        return nil, false, true, false
                    end
                    value = ls.vm.createType('unknown')
                end
            end
            values:add(value)
            written = value ~= nil
            if nodes then
                local receiver = ast.first[cover.write.target]
                nodes[#nodes+1] = ast.next[receiver]
            end
        end
        if definitions and nodes and #nodes > 0 then
            local previous = definitions[uri]
            definitions[uri] = previous and assert(ls.vm.mergeFieldSources({ [uri] = previous }, { [uri] = nodes }))[uri]
                             or nodes
        end
        return values:result(), true, uncertain, written
    end
    if not dynamic then
        local value, complete, uncertain, written = readCandidate(key)
        local status = queryStatus and complete and not uncertain
            and (includeNilWrites and written and 'found' or rawFieldStatus(value))
            or 'unknown'
        return value, complete, status
    end
    local candidates, seen = {}, {}
    for candidate in pairs(base) do
        candidates[#candidates+1] = candidate
        seen[candidate] = true
    end
    for _, write in ipairs(writes) do
        if not isDynamicFieldKey(write.key) and not ls.vm.asUnion(write.key) and not seen[write.key] then
            candidates[#candidates+1] = write.key
            seen[write.key] = true
        end
    end
    local keyOrder = { number = 1, string = 2, boolean = 3 }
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
        return ls.vm.viewValue(left) < ls.vm.viewValue(right)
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
    for _, write in ipairs(writes) do
        if isDynamicFieldKey(write.key) or ls.vm.asUnion(write.key) then
            local matched = canMatch(key, write.key)
            if matched == nil or matched and (write.initializer == false or write.unknownBase) then
                return nil, false, 'unknown'
            end
            if matched then
                local value
                if write.write.castActions then
                    local current, complete = ls.vm.evaluateNode(context, uri, write.write.target)
                    if not complete then
                        return nil, false, 'unknown'
                    end
                    value, complete = ls.vm.applyCastSequence(context.vm, uri, ast, current, write.write.castActions)
                    if not complete then
                        return nil, false, 'unknown'
                    end
                elseif type(write.initializer) == 'number' then
                    local complete
                    value, complete = ls.vm.evaluateNode(context, uri, write.initializer, write.returnIndex)
                    if not complete then
                        return nil, false, 'unknown'
                    end
                end
                values:add(value)
            end
        end
    end
    if values.n == 0 then
        return nil, true, 'unknown'
    end
    return values:result(), true, 'unknown'
end

--- 将当前读点的普通表值及可确定字段写入抽象为记录或固定元组。
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param value? VM.Value
---@param nodes? table<table, integer>
---@param seen? table<table, VM.Type>
---@param readPoint? integer
---@param includeNilWrites? boolean
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateTableValue(context, uri, ast, value, nodes, seen, readPoint, includeNilWrites)
    local union = ls.vm.asUnion(value)
    if union then
        local members = ls.vm.createUnion()
        for _, member in union:each() do
            local abstract, complete = ls.vm.evaluateTableValue(
                context, uri, ast, member, nodes, seen, readPoint, includeNilWrites
            )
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
    local nodeId = nodes?[value] or readPoint
    local abstract = ls.vm.createType('table')
    seen[value] = abstract

    local keys = {}
    for key in pairs(value) do
        if type(key) == 'string'
        or type(key) == 'number' and key >= 1 and math.tointeger(key) then
            keys[key] = true
        else
            return nil, false
        end
    end
    if nodeId then
        local writes, complete = relevantFieldWrites(context, uri, ast, nodeId, value)
        if not complete or not writes then
            return nil, false
        end
        for _, write in ipairs(writes) do
            if write.unknownBase or write.conditional then
                return nil, false
            end
            local unionKey = ls.vm.asUnion(write.key)
            if unionKey or isDynamicFieldKey(write.key) then
                return nil, false
            end
            if type(write.key) == 'string'
            or type(write.key) == 'number' and write.key >= 1 and math.tointeger(write.key) then
                keys[write.key] = true
            else
                return nil, false
            end
        end
    end

    local fieldKeys = {}
    local numericKeys = {}
    for key in pairs(keys) do
        if type(key) == 'string' then
            fieldKeys[#fieldKeys+1] = key
        else
            numericKeys[#numericKeys+1] = key
        end
    end
    table.sort(fieldKeys, ls.util.stringLess)
    table.sort(numericKeys)
    if numericKeys[#numericKeys] and numericKeys[#numericKeys] > #numericKeys then
        return nil, false
    end
    local function readValue(key, definitions)
        if not nodeId then
            return rawget(value, key), true, rawget(value, key) ~= nil
        end
        local fieldValue, complete = evaluateRawField(context, uri, ast, nodeId, value, key, nil, definitions)
        if not complete then
            return nil, false, false
        end
        local _, _, status = evaluateRawField(
            context, uri, ast, nodeId, value, key, true, nil, includeNilWrites
        )
        if status == 'unknown' then
            return nil, false, false
        end
        return fieldValue, true, status == 'found'
    end
    local fields = {}
    for _, key in ipairs(fieldKeys) do
        local definitions = {}
        local member, complete, found = readValue(key, definitions)
        if not complete then
            return nil, false
        end
        if found then
            if not nodeId then
                local source = context.vm.tableSources[value]
                local target = source?.fields[key]
                if source and target then
                    definitions[source.uri] = { target }
                end
            end
            member, complete = ls.vm.evaluateTableValue(
                context, uri, ast, member, nodes, seen, nodeId, includeNilWrites
            )
            if not complete then
                return nil, false
            end
            fields[#fields+1] = {
                name = key,
                value = member,
                sources = next(definitions) and definitions or nil,
            }
        end
    end
    if #numericKeys > 0 then
        local tuple = { n = #numericKeys }
        local hasNumericValue = false
        for index = 1, tuple.n do
            local member, complete, found = readValue(index)
            if not complete then
                return nil, false
            end
            if found then
                hasNumericValue = true
                member, complete = ls.vm.evaluateTableValue(
                    context, uri, ast, member, nodes, seen, readPoint, includeNilWrites
                )
                if not complete then
                    return nil, false
                end
            end
            tuple[index] = member
        end
        if hasNumericValue then
            abstract.tuple = tuple
        end
    end
    abstract.fields = fields
    return abstract, true
end

---@param ast LuaParser.Ast
---@param classNode integer
---@param hidePrivate? boolean
---@param nonPublicEntries? table<integer, true>
---@return integer[]
local function fieldEntries(ast, classNode, hidePrivate, nonPublicEntries)
    local entries = {}
    if ast.kind[classNode] == 'cat-table' then
        local entry = ast.first[classNode]
        while entry do
            entries[#entries+1] = entry
            entry = ast.next[entry]
        end
        return entries
    end
    local annotation = ast.next[classNode]
    while annotation and ast.kind[annotation] ~= 'class' do
        if ast.kind[annotation] == 'cat-field' then
            local entry = ast.first[annotation]
            if ast.kind[entry] == 'cat-visibility' then
                local visibility = ast.data[entry]
                if hidePrivate and visibility == 'private' then
                    entry = nil
                else
                    entry = ast.next[entry]
                end
                if nonPublicEntries and entry and (visibility == 'private' or visibility == 'protected') then
                    nonPublicEntries[entry] = true
                end
            end
            if entry then
                entries[#entries+1] = entry
            end
        end
        annotation = ast.next[annotation]
    end
    return entries
end

---@param ast LuaParser.Ast
---@param classNode integer
---@param key string
---@param hidePrivate? boolean
---@param trackNonPublic? boolean
---@return integer|false|nil
---@return boolean? optional
---@return integer? nameNode
---@return integer[]? overloads
---@return true? nonPublic
local function declaredField(ast, classNode, key, hidePrivate, trackNonPublic)
    local nonPublicEntries = trackNonPublic and {} or nil
    local field, optional, nameNode, overloads, nonPublic
    for _, entry in ipairs(fieldEntries(ast, classNode, hidePrivate, nonPublicEntries)) do
        local name = ast.first[entry]
        if ast.kind[name] == 'cat-entry-name' and ast.data[name] == key then
            local value = ast.next[name] or false
            if field == nil then
                field, optional, nameNode = value, ast.data[entry] == 'optional', name
                nonPublic = nonPublicEntries?[entry]
            end
            if ast.kind[field] == 'cat-function' and ast.kind[value] == 'cat-function' then
                overloads = overloads or {}
                overloads[#overloads+1] = value
            end
        end
    end
    return field, optional, nameNode, overloads, nonPublic
end

---@alias VM.ClassFieldTarget { declaration: VM.TypeDeclaration, bindings?: table<string, VM.ValuePack?>, arguments?: VM.ValuePack, parent?: VM.ClassFieldTarget, shape?: VM.Type }

---@param vm VM
---@param target VM.ClassFieldTarget
---@param key VM.Value
---@return integer|false|nil field
---@return boolean complete
---@return boolean? optional
---@return boolean? exact 精确匹配为 true，宽匹配无法确定时为 false
---@return VM.IndexField[]? fields
---@return table<integer, boolean>? optionalFields
---@return VM.IndexField? selected
local function declaredIndex(vm, target, key)
    local declaration = target.declaration
    local ast = assert(vm.files[declaration.uri])
    ---@type VM.IndexField[]
    local fields = {}
    local optionalFields = {}
    for _, entry in ipairs(fieldEntries(ast, declaration.node)) do
        local mode = ast.data[entry]
        if mode == 'index' or mode == 'index-optional' then
            local keyNode = ast.first[entry]
            if not keyNode then
                return nil, false
            end
            local indexKey, complete = ls.vm.evaluateType(vm, declaration.uri, keyNode, nil, target.bindings)
            if not complete then
                return nil, false
            end
            local valueNode = ast.next[keyNode]
            fields[#fields+1] = {
                key = indexKey,
                value = valueNode or false,
                sources = { [declaration.uri] = { keyNode } },
            }
            if valueNode then
                optionalFields[valueNode] = mode == 'index-optional'
            end
        end
    end
    local field, complete, found, exact, selected = ls.vm.findIndexField(ls.vm.createMultiIndexTable(fields), key)
    if not complete then
        return nil, false, nil, exact, fields, optionalFields
    end
    if found then
        assert(type(field) == 'number' or field == false)
        return field, true, field and optionalFields[field], exact, fields, optionalFields, selected
    end
    return nil, true, nil, nil, fields, optionalFields
end

---@param vm VM
---@param target VM.ClassFieldTarget
---@param key VM.Value
---@param queryStatus? boolean
---@return VM.Value? value
---@return boolean complete
---@return boolean found
---@return VM.ValuePack keys
local function declaredDynamicFields(vm, target, key, queryStatus)
    local declaration = target.declaration
    local ast = assert(vm.files[declaration.uri])
    local members = ls.vm.createUnion()
    local found = false
    local keys = { n = 0 }
    ---@param fieldKey? VM.Value
    ---@param value? VM.Value
    ---@param optional? boolean
    ---@param node? integer|false
    ---@return boolean
    local function add(fieldKey, value, optional, node)
        local matched = matchesDynamicField(key, fieldKey)
        if matched then
            found = true
            keys.n = keys.n + 1
            keys[keys.n] = fieldKey
            if not queryStatus then
                if node ~= nil then
                    local complete
                    value, complete = ls.vm.evaluateType(vm, declaration.uri, node, nil, target.bindings)
                    if not complete then
                        return false
                    end
                end
                members:add(value)
                if optional then
                    members:add(nil)
                end
            end
        elseif matched == nil then
            return false
        end
        return true
    end
    local shape = target.shape
    if shape then
        for _, field in ipairs(shape.fields or {}) do
            if not add(field.name, field.value, field.optional) then
                return nil, false, false, keys
            end
        end
        local indexer = shape.indexer
        if indexer and not add(indexer[1], indexer[2]) then
            return nil, false, false, keys
        end
        for _, field in ipairs(shape.indexers or {}) do
            if not add(field.key, field.value) then
                return nil, false, false, keys
            end
        end
    else
        for _, entry in ipairs(fieldEntries(ast, declaration.node)) do
            local keyNode = ast.first[entry]
            if not keyNode then
                return nil, false, false, keys
            end
            local mode = ast.data[entry]
            local fieldKey, complete
            if ast.kind[keyNode] == 'cat-entry-name' then
                fieldKey, complete = ast.data[keyNode], true
            else
                fieldKey, complete = ls.vm.evaluateType(vm, declaration.uri, keyNode, nil, target.bindings)
            end
            if not complete
            or not add(fieldKey, nil, mode == 'optional' or mode == 'index-optional', ast.next[keyNode] or false) then
                return nil, false, false, keys
            end
        end
    end
    return members:result(), true, found, keys
end

---@param vm VM
---@param uri? Uri
---@param value? VM.Value
---@return VM.TypeDeclaration[]?
local function basicTypeClasses(vm, uri, value)
    local abstract = ls.vm.asType(value)
    if abstract then
        if abstract.classes or abstract.aliases or abstract.fields or abstract.indexer
        or abstract.indexers or abstract.array or abstract.tuple then
            return nil
        end
    end
    local name = ls.vm.valueType(value)
    if not ls.vm.isBasicType(name) then
        return nil
    end
    local declarations, isClass = annotation.typeDeclarations(vm, uri, name)
    if isClass then
        return declarations
    end
end

--- 列出类声明链上的具名记录字段，按声明顺序去重。
---@alias VM.ClassViewWrites 'methods' | 'global-and-methods' | 'all'

---@param vm VM
---@param source Uri
---@param node integer
---@param mode VM.ClassViewWrites
---@return ('public'|'private'|'protected')?
local function classViewWriteVisibility(vm, source, node, mode)
    local graph = assert(vm:getGraph(source))
    local visibility = graph.fieldWritesByNode[node]?.methodVisibility
    if visibility then
        return visibility
    end
    if mode == 'all' then
        return 'public'
    end
    if mode == 'global-and-methods' then
        local ast = assert(vm.files[source])
        local receiver = ast.first[node]
        if receiver and ast.kind[receiver] == 'read'
        and not graph.definitions[receiver] and graph.environments[receiver] == true then
            return 'public'
        end
    end
end

---@param vm VM
---@param classes VM.TypeDeclaration[]
---@param arguments? VM.ValuePack
---@param recordsOnly? boolean
---@param aliasVisits? table<Uri, table<integer, true?>>
---@param includeWrites? VM.ClassViewWrites
---@param hideInheritedPrivate? boolean
---@return string[]?
local function classFieldNames(vm, classes, arguments, recordsOnly, aliasVisits, includeWrites, hideInheritedPrivate)
    local names, seen, visited, active = {}, {}, {}, {}
    ---@param declarations VM.TypeDeclaration[]
    ---@param args? VM.ValuePack
    ---@param inherited? boolean
    ---@return boolean
    local function enqueue(declarations, args, inherited)
        for _, declaration in ipairs(declarations) do
            local visitKey = '{}:{}' % { declaration.uri, declaration.node }
            if recordsOnly and active[visitKey] then
                return false
            end
            if recordsOnly or not visited[visitKey] then
                visited[visitKey] = true
                active[visitKey] = true
                local ast = assert(vm.files[declaration.uri])
                local bindings
                if recordsOnly and args and ast.kind[declaration.node] == 'class' then
                    local parameters = annotation.genericParameters(vm, declaration)
                    if not parameters or #parameters ~= args.n then
                        return false
                    end
                    bindings = {}
                    for index, parameter in ipairs(parameters) do
                        bindings[parameter] = { args[index], n = 1 }
                    end
                end
                for _, entry in ipairs(fieldEntries(ast, declaration.node, hideInheritedPrivate and inherited)) do
                    local mode = ast.data[entry]
                    local keyNode = ast.first[entry]
                    if mode == 'index' or mode == 'index-optional' then
                        if recordsOnly then
                            if not keyNode then
                                return false
                            end
                            local name, complete = ls.vm.evaluateType(vm, declaration.uri, keyNode, nil, bindings)
                            if not complete or type(name) ~= 'string' then
                                return false
                            end
                            if not seen[name] then
                                seen[name] = true
                                names[#names+1] = name
                            end
                        end
                    elseif keyNode and ast.kind[keyNode] == 'cat-entry-name' then
                        local name = ast.data[keyNode]
                        if name and not seen[name] then
                            seen[name] = true
                            names[#names+1] = name
                        end
                    elseif recordsOnly then
                        return false
                    end
                end
                if includeWrites and not recordsOnly and ast.kind[declaration.node] == 'class' then
                    local writeNames = {}
                    local prefix = 'field-write:'
                    for key in pairs(vm.declarations) do
                        if key:sub(1, #prefix) == prefix then
                            local name = key:sub(#prefix + 1)
                            if not seen[name] then
                                local writes = vm:getClassFieldWrites(declaration, name)
                                local viewWrite = false
                                for source, targets in pairs(writes or {}) do
                                    for _, target in ipairs(targets) do
                                        if classViewWriteVisibility(vm, source, target, includeWrites) then
                                            viewWrite = true
                                            break
                                        end
                                    end
                                    if viewWrite then
                                        break
                                    end
                                end
                                if viewWrite then
                                    writeNames[#writeNames+1] = name
                                end
                            end
                        end
                    end
                    table.sort(writeNames)
                    for _, name in ipairs(writeNames) do
                        seen[name] = true
                        names[#names+1] = name
                    end
                end
                if ast.kind[declaration.node] ~= 'cat-table' then
                    local base = annotation.declarationBody(ast, declaration.node)
                    while base do
                        local kind = ast.kind[base]
                        if kind == 'cat-name' or kind == 'cat-generic' then
                            local value, complete = ls.vm.evaluateType(vm, declaration.uri, base, aliasVisits, bindings)
                            if complete then
                                value, complete = ls.vm.expandAliases(value, aliasVisits)
                            end
                            local abstract = complete and ls.vm.asType(value)
                            if recordsOnly and abstract and (abstract.indexer or abstract.indexers or abstract.array or abstract.tuple) then
                                return false
                            end
                            local baseClasses = abstract?.classes or basicTypeClasses(vm, declaration.uri, value)
                            local baseFields = abstract?.fields
                            if baseClasses then
                                if not enqueue(baseClasses, abstract?.arguments, true) then
                                    return false
                                end
                            elseif baseFields then
                                for _, field in ipairs(baseFields) do
                                    if field.name and not seen[field.name] then
                                        seen[field.name] = true
                                        names[#names+1] = field.name
                                    end
                                end
                            else
                                return false
                            end
                        elseif kind == 'cat-table' then
                            if recordsOnly then
                                if not enqueue({ { uri = declaration.uri, node = base, filename = declaration.filename } }) then
                                    return false
                                end
                            else
                                for _, field in ipairs(ls.vm.recordFieldNodes(ast, base) or {}) do
                                    if field.name and not seen[field.name] then
                                        seen[field.name] = true
                                        names[#names+1] = field.name
                                    end
                                end
                            end
                        elseif kind ~= 'cat-tail' and kind ~= 'cat-generics' then
                            return false
                        end
                        base = ast.next[base]
                    end
                end
                active[visitKey] = nil
            end
        end
        return true
    end
    if not enqueue(classes, arguments) then
        return nil
    end
    return names
end

---@param vm VM
---@param classes VM.TypeDeclaration[]
---@param key? VM.Value
---@param queryStatus? boolean
---@param arguments? VM.ValuePack
---@param onDefinitions? fun(locations: VM.Declarations)
---@param aliasVisits? table<Uri, table<integer, true?>>
---@param onOptional? fun(optional: boolean)
---@param declaredOnly? boolean
---@param writesOnly? boolean
---@param hideInheritedPrivate? boolean
---@param hideNonPublic? boolean
---@param viewWrites? VM.ClassViewWrites
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
---@return true? hidden
local function evaluateClassField(vm, classes, key, queryStatus, arguments, onDefinitions, aliasVisits, onOptional, declaredOnly, writesOnly, hideInheritedPrivate, hideNonPublic, viewWrites)
    local union = ls.vm.asUnion(key)
    if union then
        local members = ls.vm.createUnion()
        local status
        for _, member in union:each() do
            local value, complete, memberStatus = evaluateClassField(
                vm, classes, member, queryStatus, arguments, nil, nil, nil, declaredOnly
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
    local dynamicKey = isDynamicFieldKey(key)
    if not dynamicKey and type(key) ~= 'string' and type(key) ~= 'number' and type(key) ~= 'boolean' then
        return nil, false, 'unknown'
    end
    ---@type (VM.ClassFieldTarget|false)[]
    local queue = {}
    ---@type (VM.ClassFieldTarget|false)[]
    local pendingIndexes = {}
    local visited = {}
    local unresolvedBase = false
    ---@param declarations VM.TypeDeclaration[]
    ---@param args? VM.ValuePack
    ---@param parent? VM.ClassFieldTarget
    local function enqueue(declarations, args, parent)
        for _, declaration in ipairs(declarations) do
            local ancestor = parent
            while ancestor do
                if ancestor.declaration.uri == declaration.uri
                and ancestor.declaration.node == declaration.node then
                    goto continue
                end
                ancestor = ancestor.parent
            end
            local ast = assert(vm.files[declaration.uri])
            local bindings
            if ast.kind[declaration.node] == 'cat-table' then
                bindings = parent?.bindings
            elseif args then
                local parameters = annotation.genericParameters(vm, declaration)
                if not parameters or #parameters ~= args.n then
                    queue[#queue+1] = false
                    goto continue
                end
                bindings = {}
                for index, parameter in ipairs(parameters) do
                    bindings[parameter] = { args[index], n = 1 }
                end
            end
            local nodes = visited[declaration.uri] or {}
            visited[declaration.uri] = nodes
            local instances = nodes[declaration.node] or {}
            nodes[declaration.node] = instances
            local instance = ls.vm.createType('class', { declaration })
            instance.arguments = args
            for _, other in ipairs(instances) do
                if ls.vm.sameTypeMember(instance, other) then
                    goto continue
                end
            end
            instances[#instances+1] = instance
            queue[#queue+1] = { declaration = declaration, arguments = args, bindings = bindings, parent = parent }
            ::continue::
        end
    end
    enqueue(classes, arguments)
    for _, target in ipairs(queue) do
        if not target then
            unresolvedBase = true
            pendingIndexes[#pendingIndexes+1] = false
        else
            local declaration = target.declaration
            local source = declaration.uri
            local ast = assert(vm.files[source])
            local field, optional, nameNode, overloads, nonPublic
            local shapeField
            pendingIndexes[#pendingIndexes+1] = target
            if type(key) == 'string' then
                if target.shape then
                    for _, candidate in ipairs(target.shape.fields or {}) do
                        if candidate.name == key then
                            shapeField = candidate
                            break
                        end
                    end
                else
                    field, optional, nameNode, overloads, nonPublic = declaredField(
                        ast, declaration.node, key, hideInheritedPrivate and target.parent ~= nil, hideNonPublic
                    )
                end
            end
            if not writesOnly and (field ~= nil or shapeField) then
                if unresolvedBase and (not queryStatus or onDefinitions) then
                    return nil, false, 'unknown'
                end
                if nonPublic then
                    return nil, false, 'found', true
                end
                if onDefinitions then
                    if nameNode then
                        onDefinitions { [source] = { nameNode } }
                    elseif shapeField?.sources then
                        onDefinitions(shapeField.sources)
                    end
                end
                if queryStatus then
                    return nil, false, 'found'
                end
                local value, complete
                if shapeField then
                    value, complete = shapeField.value, true
                    optional = shapeField.optional
                elseif overloads and #overloads > 1 then
                    local signatures = {}
                    for _, node in ipairs(overloads) do
                        local signature, resolved = ls.vm.evaluateType(vm, source, node, aliasVisits, target.bindings)
                        if not resolved or not ls.vm.isSignature(signature) then
                            return nil, false, 'found'
                        end
                        signatures[#signatures+1] = signature
                    end
                    value, complete = ls.vm.createOverloadSet(signatures), true
                else
                    value, complete = ls.vm.evaluateType(vm, source, field, aliasVisits, target.bindings)
                end
                if onOptional then
                    onOptional(optional == true)
                elseif complete and optional then
                    local members = ls.vm.createUnion()
                    members:add(value)
                    members:add(nil)
                    value = members:result()
                end
                return value, complete, 'found'
            end
            local base = not target.shape and ast.kind[declaration.node] == 'class'
                and annotation.declarationBody(ast, declaration.node)
            while base do
                local kind = ast.kind[base]
                if kind == 'cat-name' or kind == 'cat-generic' then
                    local value, complete = ls.vm.evaluateType(vm, source, base, aliasVisits, target.bindings)
                    if complete then
                        value, complete = ls.vm.expandAliases(value, aliasVisits)
                    end
                    if not complete then
                        queue[#queue+1] = false
                    else
                        local abstract = ls.vm.asType(value)
                        local bases = abstract?.classes or basicTypeClasses(vm, source, value)
                        if bases then
                            enqueue(bases, abstract?.arguments, target)
                        elseif abstract and (abstract.fields or abstract.indexer or abstract.indexers) then
                            queue[#queue+1] = {
                                declaration = { uri = source, node = base, filename = declaration.filename },
                                shape = abstract,
                                parent = target,
                            }
                        else
                            queue[#queue+1] = false
                        end
                    end
                elseif kind == 'cat-table' then
                    enqueue({ { uri = source, node = base, filename = declaration.filename } }, target.arguments, target)
                elseif kind ~= 'cat-tail' and kind ~= 'cat-generics' then
                    queue[#queue+1] = false
                end
                base = ast.next[base]
            end
        end
    end
    local function findWrites()
        if unresolvedBase or type(key) ~= 'string' then
            return nil, false, 'unknown'
        end
        for _, target in ipairs(pendingIndexes) do
            local declaration = target and target.declaration
            if target and declaration and vm.files[declaration.uri]?.kind[declaration.node] == 'class' then
                local writes = vm:getClassFieldWrites(declaration, key)
                if writes and viewWrites then
                    local visible = {}
                    local hidden = false
                    for source, nodes in pairs(writes) do
                        for _, node in ipairs(nodes) do
                            local visibility = classViewWriteVisibility(vm, source, node, viewWrites)
                            if visibility then
                                if hideNonPublic and visibility ~= 'public' then
                                    hidden = true
                                elseif not (hideInheritedPrivate and target.parent and visibility == 'private') then
                                    visible[source] = visible[source] or {}
                                    visible[source][#visible[source]+1] = node
                                end
                            end
                        end
                    end
                    if not next(visible) and hidden then
                        return nil, false, 'found', true
                    end
                    writes = next(visible) and visible or nil
                end
                if writes then
                    if onDefinitions then
                        local locations = {}
                        for source, nodes in pairs(writes) do
                            local ast = assert(vm.files[source])
                            local names = {}
                            for index, node in ipairs(nodes) do
                                names[index] = ast.next[ast.first[node]]
                            end
                            locations[source] = names
                        end
                        onDefinitions(locations)
                    end
                    if queryStatus then
                        return nil, false, 'found'
                    end
                    local inferred = ls.vm.createUnion()
                    for source, nodes in pairs(writes) do
                        for _, node in ipairs(nodes) do
                            local declared = vm:getGraph(source)?.fieldWritesByNode[node]?.declaredType
                            local value, resolved
                            if declared then
                                value, resolved = ls.vm.evaluateType(vm, source, declared, nil, target.bindings)
                            else
                                value, resolved = vm:evaluateFieldWrite(source, node, target.bindings)
                            end
                            if not resolved then
                                return nil, false, 'found'
                            end
                            inferred:add(value)
                        end
                    end
                    return inferred:result(), true, 'found'
                end
            end
        end
        return nil, false, 'missing'
    end
    if writesOnly then
        return findWrites()
    end
    local dynamicValues = ls.vm.createUnion()
    local dynamicKeys = { n = 0 }
    local dynamicFound = false
    ---@type VM.IndexField[]
    local indexFields = {}
    ---@type table<VM.IndexField, { target: VM.ClassFieldTarget, rank: integer, optional?: boolean }>
    local indexOwners = {}
    for rank, target in ipairs(pendingIndexes) do
        if not target then
            return nil, false, 'unknown'
        end
        local declaration = target.declaration
        if dynamicKey then
            assert(key ~= nil)
            local value, complete, found, keys = declaredDynamicFields(vm, target, key, queryStatus)
            if not complete then
                return nil, false, 'unknown'
            end
            if found then
                for index = 1, keys.n do
                    for other = 1, dynamicKeys.n do
                        local forward = ls.vm.canCast(keys[index], dynamicKeys[other])
                        local backward = ls.vm.canCast(dynamicKeys[other], keys[index])
                        if forward ~= false or backward ~= false then
                            return nil, false, 'unknown'
                        end
                    end
                end
                for index = 1, keys.n do
                    dynamicKeys.n = dynamicKeys.n + 1
                    dynamicKeys[dynamicKeys.n] = keys[index]
                end
                if not queryStatus then
                    dynamicValues:add(value)
                end
                dynamicFound = true
            end
        else
            assert(key ~= nil)
            local field, complete, optional, exact, fields, optionalFields, selected
            local found
            if target.shape then
                fields = target.shape.indexers or {}
                if target.shape.indexer then
                    fields = { {
                        key = target.shape.indexer[1],
                        value = target.shape.indexer[2],
                        sources = target.shape.indexerSources,
                    } }
                end
                field, complete, found, exact, selected = ls.vm.findIndexField(ls.vm.createMultiIndexTable(fields), key)
                optionalFields = {}
            else
                field, complete, optional, exact, fields, optionalFields, selected = declaredIndex(vm, target, key)
                found = field ~= nil
            end
            if not complete and exact ~= false then
                return nil, false, 'unknown'
            end
            if found and exact then
                local sources = selected?.sources
                if onDefinitions and sources then
                    onDefinitions(sources)
                end
                if queryStatus then
                    return nil, false, 'found'
                end
                local value, resolved
                if target.shape then
                    value, resolved = field, true
                else
                    assert(type(field) == 'number' or field == false)
                    value, resolved = ls.vm.evaluateType(vm, declaration.uri, field, nil, target.bindings)
                end
                if resolved and optional then
                    local members = ls.vm.createUnion()
                    members:add(value)
                    members:add(nil)
                    value = members:result()
                end
                return value, resolved, 'found'
            end
            assert(fields and optionalFields)
            for _, indexField in ipairs(fields) do
                local valueNode = indexField.value
                if not target.shape then
                    assert(type(valueNode) == 'number' or valueNode == false)
                end
                indexFields[#indexFields+1] = indexField
                indexOwners[indexField] = {
                    target = target,
                    rank = rank,
                    optional = type(valueNode) == 'number' and optionalFields[valueNode] or nil,
                }
            end
        end
    end
    if dynamicFound then
        return dynamicValues:result(), not queryStatus, 'found'
    end
    if not dynamicKey then
        assert(key ~= nil)
        local field, complete, found, _, selected = ls.vm.findIndexField(
            ls.vm.createMultiIndexTable(indexFields),
            key,
            function (left, right)
                return indexOwners[left].rank < indexOwners[right].rank
            end
        )
        if not complete then
            return nil, false, 'unknown'
        end
        if not found then
            if not declaredOnly and not unresolvedBase and type(key) == 'string' then
                return findWrites()
            end
            return nil, false, unresolvedBase and 'unknown' or 'missing'
        end

        local sources = selected?.sources
        if onDefinitions and sources then
            onDefinitions(sources)
        end
        if queryStatus then
            return nil, false, 'found'
        end
        assert(selected)
        local owner = indexOwners[selected]
        local value, resolved
        if owner.target.shape then
            value, resolved = field, true
        else
            assert(type(field) == 'number' or field == false)
            value, resolved = ls.vm.evaluateType(vm, owner.target.declaration.uri, field, nil, owner.target.bindings)
        end
        if resolved and owner.optional then
            local members = ls.vm.createUnion()
            members:add(value)
            members:add(nil)
            value = members:result()
        end
        return value, resolved, 'found'
    end
    return nil, false, unresolvedBase and 'unknown' or 'missing'
end

---@param context VM.Evaluation
---@param classes VM.TypeDeclaration[]
---@param arguments? VM.ValuePack
---@param includeWrites? VM.ClassViewWrites
---@param classBinding? 'local'|'global'
---@param hideNonPublic? boolean
---@return { name: string, view: string }[]?
local function getClassFieldViews(context, classes, arguments, includeWrites, classBinding, hideNonPublic)
    local vm = context.vm
    local inheritedView = classBinding == 'global'
    if classBinding == 'local' then
        for _, declaration in ipairs(classes) do
            local ast = assert(vm.files[declaration.uri])
            local base = annotation.declarationBody(ast, declaration.node)
            while base do
                local kind = ast.kind[base]
                if kind == 'cat-name' or kind == 'cat-generic' then
                    inheritedView = true
                    break
                end
                base = ast.next[base]
            end
            if inheritedView then
                break
            end
        end
    end
    local names = classFieldNames(vm, classes, arguments, nil, nil, includeWrites, inheritedView)
    if not names then
        return nil
    end
    local views = {}
    for _, name in ipairs(names) do
        local privateField = false
        for _, target in ipairs(inheritedView and {} or classes) do
            local ast = vm.files[target.uri]
            if ast then
                local group = ast.annotationGroups[target.node]
                local annotation = ast.next[target.node]
                while group and annotation and ast.annotationGroups[annotation] == group do
                    if ast.kind[annotation] == 'cat-field' then
                        local entry = ast.first[annotation]
                        if ast.kind[entry] == 'cat-visibility'
                        and ast.data[entry] == 'private' then
                            local keyEntry = ast.next[entry]
                            local key = keyEntry and ast.first[keyEntry]
                            if ast.kind[key] == 'cat-entry-name'
                            and ast.data[key] == name then
                                privateField = true
                                break
                            end
                        end
                    end
                    annotation = ast.next[annotation]
                end
            end
            if privateField then
                break
            end
        end
        if privateField then
            goto NEXT_CLASS_FIELD_VIEW
        end
        local value, complete, status, hidden = evaluateClassField(
            vm, classes, name, false, arguments, nil, nil, nil, nil, nil, inheritedView, hideNonPublic, includeWrites
        )
        if hidden or includeWrites and status == 'missing' then
            goto NEXT_CLASS_FIELD_VIEW
        end
        if not complete then
            return nil
        end
        local expanded, expandedComplete = ls.vm.expandAliases(value)
        if not expandedComplete then
            return nil
        end
        views[#views+1] = { name = name, view = ls.vm.viewValue(expanded) }
        ::NEXT_CLASS_FIELD_VIEW::
    end
    return views
end

---@param abstract VM.Type
---@param key? VM.Value
---@param queryStatus? boolean
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
local function evaluateIndexRecordField(abstract, key, queryStatus)
    local recordValue, recordComplete, recordStatus = evaluateRecordField(abstract.fields, key, queryStatus)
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

---@param vm VM
---@param abstract VM.Type
---@param key? VM.Value
---@param queryStatus? boolean
---@param uri? Uri
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
local function evaluateAbstractField(vm, abstract, key, queryStatus, uri)
    if abstract.tuple and abstract.fields then
        return evaluateTupleRecordField(abstract.tuple, abstract.fields, key, queryStatus)
    end
    if abstract.array then
        return evaluateArrayField(abstract.array, key, queryStatus)
    end
    if abstract.indexer or abstract.indexers then
        if abstract.fields then
            return evaluateIndexRecordField(abstract, key, queryStatus)
        end
        return evaluateIndexTableField(abstract, key, queryStatus)
    end
    if abstract.tuple then
        return evaluateTupleField(abstract.tuple, key, queryStatus)
    end
    if abstract.fields then
        return evaluateRecordField(abstract.fields, key, queryStatus)
    end
    local classes = abstract.classes or basicTypeClasses(vm, uri, abstract)
    if classes then
        return evaluateClassField(vm, classes, key, queryStatus, abstract.arguments)
    end
    return nil, false, 'unknown'
end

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

--- 查询字段写入目标的声明类型。
---@param vm VM
---@param uri Uri
---@param nodeId integer
---@return VM.Value? value
---@return boolean complete
function ls.vm.getFieldExpectedValue(vm, uri, nodeId)
    return vm:withEvaluation(function (context)
        local ast = assert(vm.files[uri])
        local receiver = assert(ast.first[nodeId])
        local base, complete = ls.vm.evaluateNode(context, uri, receiver)
        if not complete then
            return nil, false
        end
        local key
        key, complete = evaluateFieldKey(context, uri, ast, receiver)
        if not complete then
            return nil, false
        end
        return ls.vm.evaluateTypeField(vm, base, key, uri)
    end)
end

--- 查询类型值中的静态字段类型。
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
---@param nodeId integer
---@param base? VM.Value
---@param key? VM.Value
---@param queryStatus? boolean
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
local function evaluateFieldMember(context, uri, ast, nodeId, base, key, queryStatus)
    if type(base) ~= 'table' then
        return evaluateValueField(context.vm, uri, base, key, queryStatus)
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
        local value, complete, status = evaluateAbstractField(context.vm, abstract, key, queryStatus, uri)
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
    local value, complete, status = evaluateRawField(context, uri, ast, nodeId, base, key, queryStatus)
    local rawStatus = status
    if not queryStatus and complete and value == nil then
        local _, _, checkedStatus = evaluateRawField(context, uri, ast, nodeId, base, key, true)
        rawStatus = checkedStatus
    end
    if rawStatus == 'missing' then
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
    end
    return value, complete, status
end

--- 查询重绑环境的裸字段读点。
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
    local source, node = vm:getClassTypeDeclaration(uri, receiver)
    if not source or not node then
        return nil
    end
    local graph = vm:getGraph(source)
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
    return {
        { uri = source, node = node, filename = source:match('[^/\\]+$') or source },
    }
end

---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver? integer
---@param base? VM.Value
---@return VM.TypeDeclaration[]?
---@return boolean? stable
local function localReceiverClasses(context, uri, ast, receiver, base)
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
                return { { uri = uri, node = class, filename = uri:match('[^/\\]+$') or uri } },
                       not graph.reassignedLocals[binding]
            end
        end
    end
    if not source or source.uri ~= uri then
        return nil
    end
    for origin, classNode in pairs(graph.classTypes) do
        if origin ~= binding and graph.localOwners[origin]
        and graph.declaredInitializers[origin] == source.node then
            return { { uri = uri, node = classNode, filename = uri:match('[^/\\]+$') or uri } }, false
        end
    end
end

--- 对字段读取节点求值；仅查询命中状态时，值和完成标记不用于判断结果。
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param queryStatus? boolean
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
function ls.vm.evaluateField(context, uri, ast, nodeId, queryStatus)
    local receiver = ast.first[nodeId]
    local base, complete = ls.vm.evaluateNode(context, uri, receiver)
    local kind = ast.kind[nodeId]
    local safe = kind == 'safe-field' or kind == 'safe-method' or ls.vm.hasSafeChain(ast, receiver)
    local hasNil = false
    if complete then
        if safe then
            local hasValue
            base, hasValue, hasNil, complete = ls.vm.splitNil(base)
            if complete and not hasValue then
                return nil, true, 'unknown'
            end
        else
            base, complete = ls.vm.expandAliases(base)
        end
    end
    if not complete then
        return nil, false, 'unknown'
    end
    local key, keyComplete = evaluateFieldKey(context, uri, ast, receiver)
    if not keyComplete then
        return nil, false, 'unknown'
    end
    local classes = globalReceiverClasses(context, uri, ast, receiver)
    local value, resolved, status
    if classes then
        value, resolved, status = evaluateClassField(context.vm, classes, key, queryStatus, nil, nil, nil, nil, true)
    end
    if status ~= 'found' then
        if  not queryStatus
        and key == nil
        and ls.vm.asType(base)?.array
        and isMissingDefaultGlobalKey(context, uri, ast, ast.next[receiver]) then
            key = ls.vm.typeValue('integer')
        end
        value, resolved, status = evaluateFieldMember(context, uri, ast, nodeId, base, key, queryStatus)
    end
    if status == 'missing' then
        local localClasses, stable = localReceiverClasses(context, uri, ast, receiver, base)
        if localClasses then
            local member, memberComplete, memberStatus = evaluateClassField(
                context.vm, localClasses, key, queryStatus, nil, nil, nil, nil, not (queryStatus and stable)
            )
            if memberStatus == 'found' then
                value, resolved, status = member, memberComplete, memberStatus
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
    if resolved and hasNil and not queryStatus then
        local members = ls.vm.createUnion()
        members:add(value)
        members:add(nil)
        value = members:result()
    end
    return value, resolved, status
end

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
    local _, _, status = ls.vm.evaluateField(context, uri, ast, nodeId, true)
    return status
end

---@class VM
local M = Class 'VM'

--- 查询类字段是否有显式声明，不包括类绑定写入。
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
    local _, _, status = evaluateClassField(self, classes, key, true, abstract.arguments, nil, nil, nil, true)
    return status
end

--- 按类继承顺序查询嵌套路径上的类绑定写入。
---@param value? VM.Value
---@param path (string|number|boolean)[]
---@return VM.Declarations?
function M:getClassNestedFieldDefinitions(value, path)
    local expanded, complete = ls.vm.expandAliases(value)
    local abstract = complete and ls.vm.asType(expanded)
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
        local base = annotation.declarationBody(ast, class.node)
        local bindings
        if ast.kind[base] == 'cat-generics' then
            local parameters = annotation.genericParameters(self, class)
            if not parameters or not target.arguments or #parameters ~= target.arguments.n then
                return nil
            end
            bindings = {}
            for index, parameter in ipairs(parameters) do
                bindings[parameter] = { target.arguments[index], n = 1 }
            end
            base = ast.next[base]
        end
        while base do
            local kind = ast.kind[base]
            if kind == 'cat-name' or kind == 'cat-generic' then
                local parent, parentComplete = ls.vm.evaluateType(self, class.uri, base, nil, bindings)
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
            base = ast.next[base]
        end
        ::continue::
    end
end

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
        if ast and graph then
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
---@param uri Uri
---@param className string
---@param fieldName string
---@return VM.Declarations?
function M:getClassFieldDefinitions(uri, className, fieldName)
    local graph = self:getGraph(uri)
    if not graph then
        return nil
    end
    ---@type VM.TypeDeclaration[]
    local classes = {}
    ---@type table<string, true>
    local seen = {}
    ---@param source Uri
    ---@param nodes integer[]
    local function collect(source, nodes)
        local ast = self.files[source]
        if not ast then
            return
        end
        local filename = source:match('[^/\\]+$') or source
        for _, node in ipairs(nodes) do
            if ast.kind[node] == 'class' then
                local key = '{}:{}' % { source, node }
                if not seen[key] then
                    seen[key] = true
                    classes[#classes+1] = {
                        uri = source,
                        node = node,
                        filename = filename,
                    }
                end
            end
        end
    end
    collect(uri, graph.localTypes[className] or {})
    for source, nodes in pairs(self:getClassDeclarations(className) or {}) do
        collect(source, nodes)
    end
    if #classes == 0 then
        return nil
    end
    table.sort(classes, function (left, right)
        if left.filename ~= right.filename then
            return left.filename < right.filename
        end
        if left.uri ~= right.uri then
            return left.uri < right.uri
        end
        return left.node < right.node
    end)
    return self:withEvaluation(function (context)
        local definitions
        evaluateClassField(self, classes, fieldName, true, nil, function (locations)
            definitions = ls.vm.mergeFieldSources(definitions, locations)
        end)
        if not definitions then
            definitions = classInitializerFieldDefinitions(context, classes, fieldName)
        end
        return definitions
    end)
end

--- 查询固定键的普通表或记录字段来源；无法确认时交回静态定义查询。
---@param uri Uri
---@param nodeId integer
---@return VM.Declarations?
function M:getFieldDefinitions(uri, nodeId)
    return self:withEvaluation(function (context)
        local ast = assert(self.files[uri])
        local receiver = ast.first[nodeId]
        local base, complete = ls.vm.evaluateNode(context, uri, receiver)
        if not complete then
            return nil
        end
        local key, keyComplete = evaluateFieldKey(context, uri, ast, receiver)
        if not keyComplete then
            return nil
        end
        local classes = globalReceiverClasses(context, uri, ast, receiver)
        if classes then
            local classDefinitions
            evaluateClassField(self, classes, key, true, nil, function (locations)
                classDefinitions = ls.vm.mergeFieldSources(classDefinitions, locations)
            end, nil, nil, true)
            if classDefinitions then
                return classDefinitions
            end
        end
        local kind = type(key)
        if type(base) == 'table' and self.tableSources[base]?.uri == uri
        and (kind == 'string' or kind == 'number' or kind == 'boolean') then
            local definitions = {}
            local _, resolved, status = evaluateRawField(context, uri, ast, nodeId, base, key, true, definitions)
            if not resolved then
                return nil
            end
            if next(definitions) then
                return definitions
            end
            if status == 'missing' then
                local localClasses, stable = localReceiverClasses(context, uri, ast, receiver, base)
                if localClasses then
                    local classDefinitions
                    evaluateClassField(self, localClasses, key, true, nil, function (locations)
                        classDefinitions = ls.vm.mergeFieldSources(classDefinitions, locations)
                    end, nil, nil, not stable)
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
            if classes then
                evaluateClassField(self, classes, key, true, abstract?.arguments, function (locations)
                    definitions = ls.vm.mergeFieldSources(definitions, locations)
                end)
            end
            if abstract and key ~= nil and (abstract.indexer or abstract.indexers) then
                local _, complete, found, _, selected = ls.vm.findIndexField(abstract, key)
                local sources = selected?.sources
                if complete and found and sources then
                    definitions = ls.vm.mergeFieldSources(definitions, sources)
                end
            end
            for _, field in ipairs(abstract?.fields or {}) do
                if kind == 'string' and field.name == key then
                    definitions = ls.vm.mergeFieldSources(definitions, field.sources)
                    break
                end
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

--- 分别查询具名类字段的注解声明与原型方法，不改变字段求值的优先级。
---@param uri Uri
---@param nodeId integer
---@return VM.Declarations? declarations
---@return VM.Declarations? implementations
function M:getClassFieldNavigation(uri, nodeId)
    return self:withEvaluation(function (context)
        local ast = assert(self.files[uri])
        local receiver = ast.first[nodeId]
        local key, keyComplete = evaluateFieldKey(context, uri, ast, receiver)
        if not keyComplete or type(key) ~= 'string' then
            return nil, nil
        end
        local base, complete = ls.vm.evaluateNode(context, uri, receiver)
        if not complete then
            return nil, nil
        end
        local expanded, expandedComplete = ls.vm.expandAliases(base)
        if not expandedComplete then
            return nil, nil
        end
        local declarations, implementations
        local members = ls.vm.asUnion(expanded) or { expanded, n = 1 }
        for index = 1, members.n do
            local abstract = ls.vm.asType(members[index])
            local classes = abstract?.classes
            if classes then
                local arguments = abstract?.arguments
                evaluateClassField(self, classes, key, true, arguments, function (locations)
                    declarations = ls.vm.mergeFieldSources(declarations, locations)
                end, nil, nil, true)
                evaluateClassField(self, classes, key, true, arguments, function (locations)
                    implementations = ls.vm.mergeFieldSources(implementations, locations)
                end, nil, nil, nil, true, nil, nil, 'methods')
            end
        end
        return declarations, implementations
    end)
end

--- 查询已知键的命中状态；未支持或证据不足时返回 unknown。
---@param uri Uri
---@param nodeId integer
---@return VM.FieldStatus
function M:getFieldStatus(uri, nodeId)
    return self:withEvaluation(getFieldStatus, uri, nodeId)
end

--- 列出类型可解析的补全字段及类绑定写入。
---@param vm VM
---@param value? VM.Value
---@param uri? Uri
---@return table<string, true>
function ls.vm.getTypeFieldCompletionNames(vm, value, uri)
    local names = {}
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then
        return names
    end
    local abstract = ls.vm.asType(expanded)
    for _, field in ipairs(abstract?.fields or {}) do
        names[field.name] = true
    end
    local classes = abstract?.classes or basicTypeClasses(vm, uri, expanded)
    if classes then
        for _, name in ipairs(classFieldNames(vm, classes, abstract?.arguments) or {}) do
            names[name] = true
        end
        for key in pairs(vm.declarations) do
            local prefix = 'field-write:'
            if key:sub(1, #prefix) == prefix then
                local name = key:sub(#prefix + 1)
                local _, resolved, status = evaluateClassField(vm, classes, name, false, abstract?.arguments)
                if resolved and status == 'found' then
                    names[name] = true
                end
            end
        end
    end
    return names
end

--- 查询重绑环境中裸名的声明状态，不以 nil 值代替声明来源。
---@param uri Uri
---@param nodeId integer
---@return VM.FieldStatus
function M:getEnvironmentNameDeclarationStatus(uri, nodeId)
    return self:withEvaluation(function (context)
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
---@param vm VM
---@param value? VM.Value
---@param aliasVisits? table<Uri, table<integer, true?>>
---@return VM.RecordField[]?
function ls.vm.getNamedRecordFields(vm, value, aliasVisits)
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
    local names = classFieldNames(vm, classes, abstract.arguments, true, aliasVisits)
    if not names then
        return nil
    end
    local fields = {}
    for index, name in ipairs(names) do
        local sources, optional
        local member, resolved = evaluateClassField(vm, classes, name, false, abstract.arguments, function (locations)
            sources = locations
        end, aliasVisits, function (isOptional)
            optional = isOptional or nil
        end)
        if not resolved then
            return nil
        end
        local _, memberComplete = ls.vm.expandAliases(member, aliasVisits)
        if not memberComplete then
            return nil
        end
        fields[index] = { name = name, value = member, optional = optional, sources = sources }
    end
    return fields
end

---@param ast LuaParser.Ast
---@param nodeId integer
---@return integer? callNode
---@return integer? argumentIndex
local function findTableArgument(ast, nodeId)
    local tableNode
    for candidate, kind in ipairs(ast.kind) do
        if kind == 'table' then
            local child = ast.first[candidate]
            while child do
                if child == nodeId then
                    tableNode = candidate
                    break
                end
                child = ast.next[child]
            end
            if tableNode then
                break
            end
        end
    end
    if ast.kind[nodeId] == 'table' then
        tableNode = nodeId
    end
    if not tableNode then
        return
    end
    local function unwrap(node)
        while node and ast.kind[node] == 'paren' do
            node = ast.first[node]
        end
        return node
    end
    for callNode, kind in ipairs(ast.kind) do
        if ls.vm.isCall(kind) then
            local callee = ast.first[callNode]
            if callee then
                local method = ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method'
                if method and unwrap(ast.first[callee]) == tableNode then
                    return callNode, 1
                end
                local argumentIndex = method and 2 or 1
                local argument = ast.next[callee]
                while argument do
                    if unwrap(argument) == tableNode then
                        return callNode, argumentIndex
                    end
                    argumentIndex = argumentIndex + 1
                    argument = ast.next[argument]
                end
            end
        end
    end
end

---@param context VM.Evaluation
---@param uri Uri
---@param tableNode integer
---@param offset integer
---@return table<string, true>
---@return table<string, boolean> optional
---@return boolean recordOnly
local function getTableArgumentCompletionNames(context, uri, tableNode, offset)
    local vm = context.vm
    local ast = assert(vm.files[uri])
    local names = {}
    local optional = {}
    local call, index = findTableArgument(ast, tableNode)
    if not call or not index then
        return names, optional, false
    end
    local values, complete = signatureOverload.evaluateCallParameterValues(context, uri, ast, call, index, index)
    if not complete or not values then
        return names, optional, false
    end
    local recordOnly = values.n > 0
    local function collect(value)
        local expanded, resolved = ls.vm.expandAliases(value)
        if not resolved then
            recordOnly = false
            return
        end
        local union = ls.vm.asUnion(expanded)
        if union then
            for _, member in union:each() do
                collect(member)
            end
        else
            local fields = ls.vm.getNamedRecordFields(vm, expanded)
            if not fields then
                recordOnly = false
                return
            end
            for _, field in ipairs(fields) do
                names[field.name] = true
                optional[field.name] = field.optional == true and optional[field.name] ~= false
            end
        end
    end
    for position = 1, values.n do
        collect(values[position])
    end
    local field = ast.first[tableNode]
    while field do
        local start, finish = guide.getRange(ast, field)
        if start <= offset and offset <= finish then
            field = ast.next[field]
            goto continueField
        end
        if ast.kind[field] == 'table-name' then
            names[ast.data[field]] = nil
        elseif ast.kind[field] == 'table-index' then
            local key = ast.first[field]
            if ast.kind[key] == 'string' then
                names[ast.data[key]] = nil
            end
        end
        field = ast.next[field]
        ::continueField::
    end
    return names, optional, recordOnly
end

--- 查询调用实参表的具名字段候选。
---@param uri Uri
---@param tableNode integer
---@param offset integer
---@return table<string, true>
function M:getTableArgumentCompletionNames(uri, tableNode, offset)
    local names = self:withEvaluation(getTableArgumentCompletionNames, uri, tableNode, offset)
    return names
end

--- 查询调用实参表的字段候选及可选标记。
---@param uri Uri
---@param tableNode integer
---@param offset integer
---@return table<string, true> names
---@return table<string, boolean> optional
---@return boolean recordOnly
function M:getTableArgumentCompletionFields(uri, tableNode, offset)
    return self:withEvaluation(getTableArgumentCompletionNames, uri, tableNode, offset)
end

--- 查询作为调用实参的表构造键所对应的字段定义。
---@param uri Uri
---@param nodeId integer
---@return VM.Declarations?
function M:getTableArgumentFieldDefinitions(uri, nodeId)
    return self:withEvaluation(function (context)
        local ast = self.files[uri]
        if not ast or ast.kind[nodeId] ~= 'table-name' then
            return
        end
        local callNode, argumentIndex = findTableArgument(ast, nodeId)
        if not callNode or not argumentIndex then
            return
        end
        local values, complete = signatureOverload.evaluateCallParameterValues(context, uri, ast, callNode, argumentIndex)
        if not complete or not values then
            return
        end
        local name = ast.data[nodeId]
        if not name then
            return
        end
        local definitions
        local seen = {}
        ---@param value? VM.Value
        local function collect(value)
            if value == nil then
                return
            end
            local expanded, aliasesComplete = ls.vm.expandAliases(value)
            if not aliasesComplete or type(expanded) ~= 'table' or seen[expanded] then
                return
            end
            seen[expanded] = true
            local union = ls.vm.asUnion(expanded)
            if union then
                for index = 1, union.n do
                    collect(union[index])
                end
                return
            end
            local fields = ls.vm.getNamedRecordFields(self, expanded)
            if not fields then
                return
            end
            for _, field in ipairs(fields) do
                if field.name == name then
                    definitions = ls.vm.mergeFieldSources(definitions, field.sources)
                end
            end
        end
        for index = 1, values.n do
            collect(values[index])
        end
        return definitions
    end)
end

--- 查询类实例的具名字段与展示，供悬浮使用；无法完整枚举时返回 nil。
---@param classes VM.TypeDeclaration[]
---@param arguments? VM.ValuePack
---@param includeWrites? VM.ClassViewWrites
---@param classBinding? 'local'|'global'
---@param hideNonPublic? boolean
---@return { name: string, view: string }[]?
function M:getClassFieldViews(classes, arguments, includeWrites, classBinding, hideNonPublic)
    return self:withEvaluation(getClassFieldViews, classes, arguments, includeWrites, classBinding, hideNonPublic)
end

---@param ast LuaParser.Ast
---@param tableNode integer
---@param path string[]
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

---@param context VM.Evaluation
---@param uri Uri
---@param receiverId integer
---@return table<string, true> names
---@return table<string, VM.RecordField[]> records
local function getFieldCompletionNames(context, uri, receiverId)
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

    local graph = vm:getGraph(uri)
    local declaration = graph?.definitions?[receiverId]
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

    local value, complete = ls.vm.evaluateNode(context, uri, receiverId)
    local classUri, classNode = vm:getClassTypeDeclaration(uri, receiverId)
    local classValue
    if classUri and classNode then
        local classAst = vm.files[classUri]
        local className = classAst?.data[classNode]
        if type(className) == 'string' then
            local classComplete
            classValue, classComplete = ls.vm.evaluateNamedType(vm, classUri, className)
            if classComplete then
                for _, field in ipairs(ls.vm.getNamedRecordFields(vm, classValue) or {}) do
                    addRecord(field)
                end
            else
                classValue = nil
            end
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
                if type(member) == 'table' and getmetatable(member) == nil then
                    for key, fieldValue in pairs(member) do
                        if type(key) == 'string' then
                            if not records[key] and ls.vm.isFunctionSignature(fieldValue) then
                                addRecord { name = key, value = fieldValue }
                            else
                                names[key] = true
                            end
                        end
                    end
                    local origin, returns = returnedTablePoints(context, uri, ast, receiverId, member)
                    local originAst = origin and vm.files[origin]
                    if origin and originAst and returns then
                        for _, returnNode in ipairs(returns) do
                            local writes = relevantFieldWrites(context, origin, originAst, returnNode, member)
                            for _, write in ipairs(writes or {}) do
                                local key = write.key
                                if type(key) ~= 'string' or write.unknownBase or records[key] then
                                    goto NEXT_RETURNED_WRITE
                                end
                                if type(write.initializer) == 'number' then
                                    local writeValue, writeComplete = ls.vm.evaluateNode(
                                        context, origin, write.initializer, write.returnIndex
                                    )
                                    if writeComplete and ls.vm.isFunctionSignature(writeValue) then
                                        addRecord { name = key, value = writeValue, sources = { [origin] = { write.write.target } } }
                                        goto NEXT_RETURNED_WRITE
                                    end
                                end
                                names[key] = true
                                ::NEXT_RETURNED_WRITE::
                            end
                        end
                    end
                end
                local abstract = ls.vm.asType(member)
                local classes = abstract?.classes or basicTypeClasses(vm, uri, member)
                if classes then
                    for name in pairs(ls.vm.getTypeFieldCompletionNames(vm, member, uri)) do
                        local sources, optional
                        local fieldValue, resolved = evaluateClassField(
                            vm, classes, name, false, abstract?.arguments,
                            function (locations)
                                sources = locations
                            end, nil, function (isOptional)
                                optional = isOptional or nil
                            end
                        )
                        if resolved then
                            addRecord { name = name, value = fieldValue, optional = optional, sources = sources }
                        else
                            names[name] = true
                        end
                    end
                end
                local fields = abstract?.fields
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
        for name in pairs(ls.vm.getTypeFieldCompletionNames(vm, classValue, uri)) do
            local fields = records[name]
            local conflicting
            local hasSignature
            for _, field in ipairs(fields or {}) do
                conflicting = conflicting or ls.vm.canCast(ls.vm.typeValue('function'), field.value) == false
                hasSignature = hasSignature or ls.vm.isFunctionSignature(field.value)
            end
            if not fields or conflicting and not hasSignature
            and not vm:isFieldCompletionFunction(uri, receiverId, name) then
                local sources, optional
                local fieldValue, resolved = evaluateClassField(
                    vm, classes, name, false, abstract?.arguments,
                    function (locations)
                        sources = locations
                    end, nil, function (isOptional)
                        optional = isOptional or nil
                    end, nil, fields ~= nil
                )
                if resolved and (not fields or ls.vm.isFunctionSignature(fieldValue)) then
                    addRecord { name = name, value = fieldValue, optional = optional, sources = sources }
                else
                    names[name] = true
                end
            end
        end
    end

    local receiverRoot, receiverPath = ls.vm.fieldPathRoot(ast, receiverId)
    local receiverName = receiverRoot and ast.data[receiverRoot]
    local receiverDeclaration = graph?.definitions?[receiverRoot]
    local receiverEnvironment = graph?.environments?[receiverRoot]
    if receiverRoot and receiverName and not receiverDeclaration and receiverEnvironment == nil then
        local offset = guide.getRange(ast, receiverRoot)
        receiverDeclaration = vm:getVisibleLocals(uri, offset)[receiverName]
        if not receiverDeclaration then
            receiverEnvironment = true
        end
    end
    local isNestedTable = ast.kind[receiverId] ~= 'read'
        and complete and type(value) == 'table' and getmetatable(value) == nil
    for _, write in ipairs(graph?.fieldWrites or {}) do
        local target = write.target
        local targetReceiver = ast.first[target]
        if not targetReceiver or (ast.kind[target] ~= 'field' and ast.kind[target] ~= 'method') then
            goto NEXT_FIELD_WRITE
        end
        local sameReceiver = targetReceiver == receiverId
        if not sameReceiver and isNestedTable then
            local targetValue, targetComplete = ls.vm.evaluateNode(context, uri, targetReceiver)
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
                    local writeValue, writeComplete = ls.vm.evaluateNode(context, uri, initializer)
                    if writeComplete and ls.vm.isFunctionSignature(writeValue) then
                        addRecord { name = name, value = writeValue, sources = { [uri] = { target } } }
                    else
                        names[name] = true
                    end
                else
                    names[name] = true
                end
            end
        end
        ::NEXT_FIELD_WRITE::
    end
    return names, records
end

--- 查询接收者已知字段名及具名字段信息，供补全使用。
---@param uri Uri
---@param receiverId integer
---@return table<string, true> names
---@return table<string, VM.RecordField[]> records
function M:getFieldCompletionNames(uri, receiverId)
    return self:withEvaluation(getFieldCompletionNames, uri, receiverId)
end

--- 查询接收者静态数字索引候选。
---@param uri Uri
---@param receiverId integer
---@return table<number, true>
function M:getNumericFieldCompletionKeys(uri, receiverId)
    return self:withEvaluation(function (context)
        local keys = {}
        local value, complete = ls.vm.evaluateNode(context, uri, receiverId)
        if not complete then
            return keys
        end
        local visited = {}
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
                local ast = assert(self.files[class.uri])
                local bindings
                local arguments = abstract?.arguments
                if arguments then
                    local parameters = annotation.genericParameters(self, class)
                    if parameters and #parameters == arguments.n then
                        bindings = {}
                        for index, name in ipairs(parameters) do
                            bindings[name] = { arguments[index], n = 1 }
                        end
                    end
                end
                for _, entry in ipairs(fieldEntries(ast, class.node)) do
                    if ast.data[entry] == 'index' or ast.data[entry] == 'index-optional' then
                        local key, keyComplete = ls.vm.evaluateType(self, class.uri, ast.first[entry], nil, bindings)
                        if keyComplete then
                            collectKey(key)
                        end
                    end
                end
                local base = annotation.declarationBody(ast, class.node)
                while base do
                    local kind = ast.kind[base]
                    if kind == 'cat-name' or kind == 'cat-generic' or kind == 'cat-table' then
                        local parent, parentComplete = ls.vm.evaluateType(self, class.uri, base, nil, bindings)
                        if parentComplete then
                            collect(parent)
                        end
                    end
                    base = ast.next[base]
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
        end
        collect(value)
        return keys
    end)
end

--- 查询补全字段是否为函数；未判定时返回 nil。
---@param uri Uri
---@param receiverId integer
---@param name string
---@return boolean?
function M:isFieldCompletionFunction(uri, receiverId, name)
    return self:withEvaluation(function (context)
        local ast = self.files[uri]
        local graph = self:getGraph(uri)
        if not ast or not graph then
            return nil
        end
        local receiverRoot, receiverPath = ls.vm.fieldPathRoot(ast, receiverId)
        for _, write in ipairs(graph.fieldWrites or {}) do
            local target = write.target
            if target and (ast.kind[target] == 'field' or ast.kind[target] == 'method') then
                local targetReceiver = ast.first[target]
                if targetReceiver then
                    local targetRoot, targetPath = ls.vm.fieldPathRoot(ast, targetReceiver)
                    if targetRoot and targetPath
                    and ast.data[targetRoot] == ast.data[receiverRoot]
                    and ls.vm.fieldPathsEqual(receiverPath or {}, targetPath) then
                        local nameNode = ast.next[targetReceiver]
                        if nameNode and ast.data[nameNode] == name
                        and type(write.initializer) == 'number' then
                            local initializer = write.initializer
                            ---@cast initializer integer
                            local value, complete = ls.vm.evaluateNode(context, uri, initializer)
                            if complete then
                                return ls.vm.isFunctionSignature(value) or nil
                            end
                        end
                    end
                end
            end
        end
        return nil
    end)
end
