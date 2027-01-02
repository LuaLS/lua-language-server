local guide = require 'parser.guide'
---@type VM.AnnotationHelpers
local annotation = require 'vm.annotation'
local fieldKey = require 'vm.field-key'
local fieldReceiver = require 'vm.field-receiver'
local fieldType = require 'vm.field-type'
local rawField = require 'vm.raw-field'
local instanceField = require 'vm.instance-field'
local namespaceField = require 'vm.namespace-field'
local integerCounter = require 'vm.integer-counter'
local classField = require 'vm.class-field'
local globalAlias = require 'vm.global-alias'
local moduleHint = require 'vm.speculative-module'
local receiverHint = require 'vm.speculative-receiver'
local metaMember = require 'vm.meta-member'
local classInitializer = require 'vm.class-initializer'
local readsExportedTable = require 'vm.table-escape'
local matchesDynamicField = fieldKey.matchesDynamicField
local isDynamicFieldKey = fieldKey.isDynamicFieldKey
local evaluateFieldKey = fieldKey.evaluate
local classFieldNames = classField.classFieldNames
local evaluateClassField = classField.evaluateClassField
local relevantFieldWrites = rawField.writes
local evaluateRawField = rawField.evaluate
local evaluateAbstractField = fieldType.evaluateAbstractField
local evaluateValueField = fieldType.evaluateValueField
local capturedTableRead = instanceField.capturedTableRead
local exposedElement = instanceField.exposedElement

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
    local graph = assert(vm:getNodeGraph(uri, node))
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

---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param class VM.TypeDeclaration
---@param key string
---@return integer?
local function forwardClassMember(context, uri, ast, node, class, key)
    local graph = assert(context.vm:getNodeGraph(uri, node))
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
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param union VM.Union
---@param key? VM.Value
---@return boolean
local function guardedElement(vm, uri, ast, node, union, key)
    local graph = vm.graphs[uri]
    if not graph then return false end
    local read = graph.flowReads[node]
    if not read or not read.firstElement and not read.arrayBound then return false end
    if key ~= 1 and not fieldKey.arrayIndex(key) then return false end
    if read.mutations and ls.vm.argumentMutated(vm, uri, read.mutations) then return false end
    local bound = read.arrayBound
    if bound and not bound.numericLoop then
        local sources = graph.valueReads[bound.node]
        if not sources or graph.assumedReads?[bound.node]
        or not integerCounter(ast, graph, bound.binding, sources, bound.nextIndex and 0 or 1) then return false end
    end
    for _, member in union:each() do
        if ls.vm.asType(member)?.array then return true end
    end
    return false
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param member? VM.Value
---@return boolean
local function emptyArrayBranch(context, uri, ast, node, member)
    if type(member) ~= 'table' or next(member) then return false end
    local vm = context.vm
    local source = vm.tableSources[member]
    if not source or source.partialFields or next(source.fields) then return false end
    if source.returns then
        if source.returns[1] then return false end
    elseif source.uri ~= uri or ast.kind[source.node] ~= 'table' or ast.first[source.node] then
        return false
    end
    if vm.graphs[uri]?.fieldReadWrites[node]?[1] then
        local writes, complete = relevantFieldWrites(context, uri, ast, node, member)
        if not complete or not writes or writes[1] then return false end
    end
    return true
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
        if status == 'unknown' and not queryStatus and complete and value ~= nil then
            return ls.vm.speculate(value), true, 'unknown'
        end
        if status ~= 'found' then return nil, false, 'unknown' end
        if complete and not queryStatus then value = ls.vm.speculate(value) end
        return value, complete, status
    end
    local union = ls.vm.asUnion(base)
    if union then
        local members = ls.vm.createUnion()
        local status
        local guarded = not queryStatus and guardedElement(context.vm, uri, ast, nodeId, union, key)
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
                if guarded and complete and value == nil and emptyArrayBranch(context, uri, ast, nodeId, member) then
                    goto continue
                end
                if memberStatus == 'missing' then
                    value = nil
                elseif not complete then
                    return nil, false, 'unknown'
                end
                members:add(value)
            end
            ::continue::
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
        if status == 'missing' and abstract.inferredFields == true and type(key) == 'string' then
            local graph = context.vm:getNodeGraph(uri, nodeId)
            if graph?.implicitMethodReads[ast.first[nodeId]] and graph?.fieldReadWrites[nodeId] then
                return evaluateRawField(context, uri, ast, nodeId, base, key, queryStatus, { captured = true })
            end
        end
        if  status == 'missing' and abstract.fields and #abstract.fields == 0
        and not abstract.classes and not abstract.indexer and not abstract.indexers and not abstract.tuple
        and isDynamicFieldKey(key) then
            local captured, inferred = capturedTableRead(context, uri, ast, nodeId, key)
            if captured then
                return inferred, inferred ~= nil, 'unknown'
            end
        end
        if not queryStatus and complete then
            local graph = context.vm:getNodeGraph(uri, nodeId)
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
        and context.vm:getBindings(uri)?.implicitMethodReads[ast.first[nodeId]] then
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
        local classes = classField.basicTypeClasses(context.vm, uri, base)
        if classes then
            local declared, resolved, declaredStatus = evaluateClassField(context.vm, classes, key, queryStatus)
            if declaredStatus ~= 'missing' then
                return declared, resolved, declaredStatus
            end
        end
        if context.vm:getBindings(uri)?.implicitMethodReads[ast.first[nodeId]] then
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
---@param nodeId integer
---@param queryStatus? boolean
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
---@return boolean? conditionOnly
local function evaluateVisibleField(context, uri, ast, nodeId, queryStatus)
    local selected = globalAlias.metaMethod(context.vm, uri, ast, nodeId)
    if selected then
        if queryStatus then return nil, false, 'found' end
        local value, complete = metaMember.evaluate(context, selected)
        return value, complete, 'found'
    end
    local receiver = ast.first[nodeId]
    local recursion = context.recursionCount
    local base, complete, projectedKey, projected = fieldReceiver.resolve(context, uri, ast, nodeId, 'read')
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
        local classes = projectedKey and fieldReceiver.globalClasses(context, uri, ast, receiver)
        if classes then
            local value, resolved, status = evaluateClassField(context.vm, classes, projectedKey, queryStatus, nil, { source = 'declarations' })
            if status == 'found' then
                return value, resolved, status
            end
        end
        return nil, false, 'unknown'
    end
    local key, keyComplete = evaluateFieldKey(context, uri, ast, receiver)
    if not keyComplete then
        if not queryStatus and not context.diagnostic and not guarded and recursion == context.recursionCount then
            local hint = receiverHint.indexedElement(context, uri, ast, nodeId, base)
            if hint and recursion == context.recursionCount then return hint, true, 'unknown' end
        end
        return instanceField.offsetElement(context, uri, ast, nodeId, base, queryStatus)
    end
    local classes
    if not projected then classes = fieldReceiver.globalClasses(context, uri, ast, receiver) end
    local binding, stable, origin = fieldReceiver.localClass(context, uri, ast, receiver, base)
    local value, resolved, status, conditionOnly
    local fixed = fieldKey.fixed(key)
    local declarations = classes or fixed and binding and context.vm:getBoundClasses(uri, uri, binding.node)
    if declarations then
        value, resolved, status = evaluateClassField(context.vm, declarations, key, queryStatus, nil, { source = 'declarations' }, uri, nodeId)
        if not classes and origin and resolved and not queryStatus and status == 'found' and type(base) == 'table' then
            local graph = assert(context.vm:getNodeGraph(uri, nodeId))
            -- 绑定所在函数内按契约读取。闭包只叠加自身的可达写入和条件。
            if graph.localOwners[origin] == (graph.fieldReadScopes[nodeId] or ast.root) then
                conditionOnly = true
            else
                value, resolved = evaluateRawField(context, uri, ast, nodeId, base, key, false, {
                    captured = true,
                    declared = value,
                })
            end
        end
    end
    if status ~= 'found' then
        if  not queryStatus and receiver and type(projectedKey) == 'string' and ls.vm.asType(base)?.classes
        and context.vm.fileDeclarations[uri]?['field-write:' .. projectedKey]
        and context.vm:hasEnvironmentMemberValue(uri, receiver, nodeId, projectedKey, true)
        and not context.vm:hasEnvironmentMemberValue(uri, receiver, nodeId, projectedKey) then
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
    if  type(key) == 'string' and receiver
    and (status == 'missing' or status == 'found' and declarations and ls.vm.hasEnvironmentKey(context.vm, key))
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
    and context.vm:getBindings(uri)?.implicitMethodReads[receiver] then
        local writes = relevantFieldWrites(context, uri, ast, nodeId, base)
        if writes then
            for _, write in ipairs(writes) do
                if write.key == key then
                    return value, resolved, status, conditionOnly
                end
            end
            local graph = assert(context.vm:getNodeGraph(uri, nodeId))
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
    if not queryStatus and resolved and type(key) == 'table' then
        value = fieldKey.project(key, value, status)
    elseif not context.diagnostic and not queryStatus and not resolved and status == 'unknown' and receiver and type(key) == 'string' then
        local hint = receiverHint.nullableField(context, uri, ast, receiver, base, key)
        if hint then return hint, true, status end
    end
    if status == 'unknown' and not resolved and ls.vm.asType(base)?.type == 'any' then
        local vm = context.vm
        local graph = vm:getNodeGraph(uri, nodeId)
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
    if not context.diagnostic and resolved and not queryStatus and status == 'found' and type(key) == 'string'
    and ls.vm.asType(value)?.type == 'any' and not ls.vm.isSpeculative(value) then
        value = moduleHint.global(context.vm, uri, ast, nodeId, base, key) or value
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
    return value, resolved, status, conditionOnly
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
---@return boolean? conditionOnly
function ls.vm.evaluateField(context, uri, ast, nodeId, queryStatus)
    local value, complete, status, conditionOnly = evaluateVisibleField(context, uri, ast, nodeId, queryStatus)
    if value == nil and status ~= 'found' and (ast.kind[nodeId] == 'field' or ast.kind[nodeId] == 'method') then
        local later, initializer = context.vm:getLaterGlobalField(uri, nodeId)
        if initializer then
            if queryStatus then return nil, false, 'found' end
            value, complete = ls.vm.evaluateNode(context, uri, initializer)
            return value, complete, 'found'
        end
        if later and status == 'missing' then status = 'unknown' end
    end
    return value, complete, status, conditionOnly
end

---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@return boolean
local function readsOwnFallback(vm, uri, ast, node)
    local key = ls.vm.getFixedFieldKey(ast, ast.first[node])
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
        local binding = fieldReceiver.localClass(context, uri, ast, receiver, base)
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
    local graph = assert(self:getNodeGraph(uri, target))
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
    local field = fieldKey.sharedReceiverKey(self, uri, ast, receiver)
    local value, complete = self:withEvaluation(ls.vm.evaluateNode, uri, receiver, nil, field)
    if not complete or ls.vm.isSpeculative(value) then
        return 'unknown'
    end
    local expanded, resolved = ls.vm.expandAliases(value)
    local abstract = resolved and ls.vm.asType(expanded)
    if not abstract then
        if resolved and ls.vm.asUnion(expanded) and fieldType.tupleKeyMissing(self, uri, expanded, key) then
            return 'missing'
        end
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
            local _, _, match = fieldType.evaluateRecordField(refined, key, true)
            status = match
        end
        if status == 'missing' then
            return self:getDeclaredClassFieldStatus(expanded, key)
        end
        return status
    end
    if (abstract.fields or abstract.declaredContainer and abstract.tuple) and not abstract.inferredFields then
        if self.tableSources[abstract.original or abstract]?.uri == uri
        and ls.vm.callResultOrigin(ast, graph, receiver) then
            return 'unknown'
        end
        local _, _, status = evaluateAbstractField(self, abstract, key, true, uri)
        return status
    end
    return 'unknown'
end

--- 查询已知键的命中状态；未支持或证据不足时返回 unknown。
---@async
---@param uri Uri
---@param nodeId integer
---@return VM.FieldStatus
function M:getFieldStatus(uri, nodeId)
    return self:withEvaluation(getFieldStatus, uri, nodeId)
end

--- 查询重绑环境中裸名的声明状态，不以 nil 值代替声明来源。
---@async
---@param uri Uri
---@param nodeId integer
---@return VM.FieldStatus
function M:getEnvironmentNameDeclarationStatus(uri, nodeId)
    return self:withEvaluation(function (context) ---@async
        local ast = assert(self.files[uri])
        local graph = assert(self:getNodeGraph(uri, nodeId))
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
