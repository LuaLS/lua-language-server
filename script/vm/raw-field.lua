local ARRAY_ELEMENT_LIMIT = 512

local guide = require 'parser.guide'
local fieldKey = require 'vm.field-key'
local returnedTable = require 'vm.returned-table'
local selectWrites = require 'vm.field-write-index'
local selectIteration = require 'vm.iteration-write-index'
local appendFlow = require 'vm.flow-append'
local classTable = require 'vm.class-table'
local fieldReceiver = require 'vm.field-receiver'
local instanceField = require 'vm.instance-field'
local evaluateClassField = require 'vm.class-field'.evaluateClassField
local evaluateFieldKeyUnion = fieldKey.evaluateUnion
local evaluateFieldKey = fieldKey.evaluate
local canMatch = fieldKey.canMatch
local dynamicRawKey = fieldKey.dynamicRawKey
local returnedTablePoints = fieldReceiver.returnedTablePoints
local evaluateFieldWriteType = instanceField.evaluateFieldWriteType
local exposedElement = instanceField.exposedElement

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

--- 复用当前原表的字面量身份，隔离其他读点的查询。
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

---@param key? VM.Value
---@return boolean
local function numericReadKey(key)
    if type(key) == 'number' then return true end
    if type(key) ~= 'table' then return false end
    local abstract = ls.vm.asType(key)
    if not abstract or abstract.classes or abstract.aliases or abstract.truthyOrigin or ls.vm.isSpeculative(key) then
        return false
    end
    return abstract.type == 'integer' or abstract.type == 'number' or abstract.type == 'float'
end

local function wrapsLiteral(vm, value, base)
    return ls.vm.isSpeculative(value) and rawequal(ls.vm.speculativeBase(value), base)
       and not getmetatable(base) and vm.tableSources[base] ~= nil
end

--- 按原表身份、作用域和读点筛选可达写入。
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
    local graph = assert(context.vm:getNodeGraph(uri, nodeId))
    local offset = guide.getRange(ast, nodeId)
    local readScope = graph.fieldReadScopes[nodeId] or graph.localOwners[nodeId] or ast.root
    local receiverContext = fieldReadContext(context, uri, base)
    local numeric = numericReadKey(readKey)
    local named = type(readKey) == 'string'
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
        local source = write.receiver or environmentWrite and graph.environments[write.target] or ast.first[write.target]
        local receiver = type(source) == 'number' and source or nil
        if preview == 'aliases' and (environmentWrite or ast.kind[receiver] ~= 'read') then
            return true
        end
        if receiver and (named or numeric) and not write.effect and not environmentWrite then
            local fixed = ls.vm.getFixedFieldKey(ast, receiver)
            if named then
                if fixed ~= readKey and (fixed ~= nil or appendFlow.isAppendIndex(ast, receiver)) then
                    return true
                end
            elseif type(fixed) == 'string' then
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
        if abstract and (ls.vm.declaredTableLiteral(context, uri, ast, receiver, abstract, base)
        or wrapsLiteral(context.vm, abstract, base)) then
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
                or members.speculative and wrapsLiteral(context.vm, member, base)
                or ls.vm.asType(member)?.fieldInitializer and ls.vm.declaredTableLiteral(context, uri, ast, receiver, member, base) then
                    memberMatch = true
                    break
                end
            end
            matches = memberMatch
            local readReceiver = sequence and nodeId or ast.first[nodeId]
            if members.speculative and ast.kind[nodeId] == 'read' then readReceiver = nodeId end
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
            if members.speculative and readBinding and readBinding == writeBinding
            and not graph.reassignedLocals[readBinding] and not graph.capturedWrites[readBinding] then
                sameRead = true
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
        elseif matches and baseComplete and abstract?.inferredFields == true and graph.implicitMethodReads[receiver]
        and graph.implicitMethodReads[receiver] == graph.implicitMethodReads[ast.first[nodeId]] then
            local binding = graph.definitions[receiver]
            if binding and not graph.reassignedLocals[binding] and not graph.capturedWrites[binding] then
                unknownBase = false
            end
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
    local fieldWrites, callWrites = graph.fieldWrites, graph.rootFieldCallWrites
    if requireCertain then
        local source = context.vm.tableSources[base]
        if not source then return nil, false end
        fieldWrites, reachable, callWrites = selectIteration(ast, graph, nodeId, readScope, source, uri)
        if not fieldWrites then return nil, false end
    end
    local values = not sequence and not callOrigin and not receiverContext.fieldQuery and context.cache.values[uri] or nil
    if reachable then
        for _, entry in ipairs(selectWrites(ast, reachable, readKey, values, base, numeric)) do
            if not add(entry.write, entry.conditional, entry.rank, entry.coveredBy, entry.rebindings, entry.branch) then
                if not preview then return nil, false end
                complete = false
            end
        end
        if currentFunctionOnly or not graph.fieldScopeParents[readScope] then return writes, complete end
    end
    fieldWrites = selectWrites(ast, fieldWrites, readKey, values, base, numeric)
    callWrites = callWrites or {}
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

--- 沿返回链按顺序访问每个返回点可见的写入，回调返回 false 时停止。
---@async
---@param context VM.Evaluation
---@param origin? Uri
---@param returns? integer[]
---@param literal? table
---@param visit async fun(writes: VM.ReachableFieldWrite[]?, complete: boolean, ast: LuaParser.Ast): boolean
---@return boolean
local function visitReturnedWrites(context, origin, returns, literal, visit)
    while origin and returns and literal do
        local ast = assert(context.vm.files[origin])
        for _, point in ipairs(returns) do
            local writes, complete = relevantFieldWrites(context, origin, ast, point, literal, nil, true)
            if not visit(writes, complete, ast) then return false end
        end
        origin, returns, literal = fieldReceiver.previousReturn(context.vm, literal)
    end
    return true
end

---@async
---@param candidates? VM.ReachableFieldWrite[]
---@param key? VM.Value
---@param ast LuaParser.Ast
---@return boolean
local function excludesKey(candidates, key, ast)
    if not candidates then return false end
    for _, write in ipairs(candidates) do
        if  canMatch(key, write.key) ~= false
        and (type(write.initializer) ~= 'number' or ast.kind[write.initializer] ~= 'nil') then
            return false
        end
    end
    return true
end

---@alias VM.RawFieldOptions {
---    writes?: VM.ReachableFieldWrite[],
---    definitions?: VM.Declarations,
---    includeNilWrites?: boolean,
---    arrayElement?: boolean,
---    atReturn?: boolean,
---    reuseInitial?: boolean,
---    initial?: { value?: VM.Value, uncertain: boolean, covered: boolean },
---    captured?: boolean,
---    declared?: VM.Value,
---    initializers?: table<any, integer>,
---    moduleExport?: VM.ModuleExport,
---}

--- 按读点合并原表字段、返回点及后续写入，可同时收集定义位置。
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
            local value, complete, status, covered = evaluateRawField(context, uri, ast, nodeId, base, member, queryStatus, nested)
            if value == nil and complete and not covered and not queryStatus and not options
            and not dynamicRawKey(member) then
                local source = context.vm.tableSources[base]
                if source?.exposedField and source.uri ~= uri then
                    local element = exposedElement(context, uri, nodeId, base, member)
                    if context.diagnostic or ls.vm.asType(element)?.type ~= 'any' then value = element end
                end
            end
            return value, complete, status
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
            local shared, fields = classTable.shared(context.vm, uri, base)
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
                local field = fields?[candidate]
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
            if instanceField.collectInstanceWrites(context, uri, ast, nodeId, base, candidate, matching) then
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
            elseif value ~= nil or not options?.arrayElement or returned or values.n == 0 then
                values:add(value)
            end
            written = value ~= nil
            if queryStatus and not returned and not written and context.vm.tableSources[base]?.fields[candidate] then
                uncertain = true
            end
            if queryStatus and not atReturn and not covered and not written and not uncertain and type(candidate) == 'string' then
                local later
                uncertain, later = instanceField.hasOtherFieldWriter(context, uri, ast, nodeId, base, candidate)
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
        local cover = stableKeyWrite(assert(context.vm:getNodeGraph(uri, nodeId)), ast, nodeId, writes)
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
        if origin and not visitReturnedWrites(context, origin, returns, literal, function (candidates, _, source) ---@async
            return excludesKey(candidates, key, source)
        end) then
            return nil, false, 'unknown'
        end
        local empty = not next(base)
        if empty then
            local receiver = ast.first[nodeId]
            local kind = ls.vm.asType(key)?.type
            if (kind == 'integer' or kind == 'number' or kind == 'float')
            and ls.vm.mayWriteArrayArgument(context, uri, ast, receiver) then
                return ls.vm.typeValue('any'), true, 'unknown'
            end
            local captured, inferred = instanceField.capturedTableRead(context, uri, ast, nodeId, key)
            if captured then
                return inferred, inferred ~= nil, 'unknown'
            end
        end
        local element
        if not options then
            element = exposedElement(context, uri, nodeId, base, key, queryStatus)
        end
        if empty and (element == nil or ls.vm.asType(element)?.type == 'any')
        and instanceField.collectInstanceWrites(context, uri, ast, nodeId, base, key) then
            return nil, false, 'unknown'
        end
        return element, true, 'unknown'
    elseif values.n == 1 and values[1] == nil and next(base) == nil then
        for _, entry in ipairs(writes) do
            if canMatch(key, entry.key) and not instanceField.isPreviousIterationClear(ast, nodeId, entry.write) then
                return nil, true, 'unknown'
            end
        end
        local captured, inferred = instanceField.capturedTableRead(context, uri, ast, nodeId, key)
        if captured then
            return inferred, inferred ~= nil, 'unknown'
        end
    elseif mayBeEmpty then
        values:add(ls.vm.speculate(nil))
    end
    return values:result(), true, 'unknown'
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

return {
    evaluate            = evaluateRawField,
    writes              = relevantFieldWrites,
    fieldReadContext    = fieldReadContext,
    visitReturnedWrites = visitReturnedWrites,
}
