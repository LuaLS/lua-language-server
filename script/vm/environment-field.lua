local guide = require 'parser.guide'
local fieldKeys = require 'vm.field-key'
local classInitializer = require 'vm.class-initializer'
local globalPreference = require 'vm.global-preference'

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

local baseKey = {}
local ambiguous = {}

--- 沿写入路径取下层节点；遇到基础表值的叶节点时展开为子节点。
---@async
---@param vm VM
---@param uri Uri
---@param node table
---@param key string|number|boolean
---@return table?
local function descendFieldTree(vm, uri, node, key)
    local child = node[key]
    if not child and node[baseKey] then
        local value, known, status = ls.vm.evaluateTypeField(vm, node[baseKey], key, uri)
        if known and status == 'found' then
            child = { value = value, leaf = true }
        end
    end
    if not child then
        child = {}
        node[key] = child
        return child
    end
    if child.leaf ~= true then
        return child
    end
    local value = child.value
    if type(value) ~= 'table' then
        return nil
    end
    local expanded = {}
    if getmetatable(value) ~= nil then
        local base, known = ls.vm.expandAliases(value)
        if not known then return nil end
        local abstract = ls.vm.asType(base)
        if not abstract or abstract.fallback then return nil end
        if not abstract.classes then
            if  not rawequal(base, value) or abstract.type ~= 'table'
            or  abstract.array or abstract.tuple or abstract.indexer
            or  not abstract.fields and not abstract.indexers then
                return nil
            end
        end
        expanded[baseKey] = abstract
    elseif not seedFieldTree(expanded, value) then
        return nil
    end
    node[key] = expanded
    return expanded
end

---@param base VM.Type
---@param node table
---@param fields VM.RecordField[]
---@param indexers VM.IndexField[]
---@return VM.Type
local function withBaseWrites(base, node, fields, indexers)
    local copy = ls.util.tableMerge(ls.vm.createType(base.type), base)
    local record = copy
    local extra = base.exportRecord
    if base.classes then
        record = ls.vm.createRecord(fields)
        copy.exportRecord = record
    else
        extra = base
        record.fields = fields
    end
    if extra then
        for _, field in ipairs(extra.fields or {}) do
            if not node[field.name] then
                fields[#fields+1] = field
            end
        end
        for _, field in ipairs(extra.indexers or {}) do
            if not node[field.key] then
                indexers[#indexers+1] = field
            end
        end
        record.tuple = extra.tuple
    end
    record.indexers = #indexers > 0 and indexers or nil
    return copy
end

local ownerKey = {}

---@param plan VM.SharedFieldPlan
---@param owners table
---@param uri Uri
---@param entries VM.GlobalFieldWrite[]
---@param source Uri
---@param name string
---@param first integer
---@param last integer
local function collectFieldWrites(plan, owners, uri, entries, source, name, first, last)
    local levels = plan.levels
    local covered = {}
    for i = #entries, 1, -1 do
        local entry = entries[i]
        if entry.name ~= name or entry.finish <= first or entry.finish > last then
            goto continue
        end
        local path = entry.path
        local node = covered
        for index, key in ipairs(path) do
            if node[key] == true then
                goto continue
            end
            if index == #path then
                node[key] = true
            else
                node[key] = node[key] or {}
                node = node[key]
            end
        end
        local owner = owners
        for _, key in ipairs(path) do
            owner[key] = owner[key] or {}
            owner = owner[key]
        end
        local previous = owner[ownerKey]
        if previous then
            if previous.source ~= uri then
                if #path > 1 then
                    previous.ambiguous = true
                    plan.nestedConflict = true
                else
                    local key = path[1]
                    local others = plan.conflicts[key] or {}
                    others[#others+1] = { source = source, entry = entry }
                    plan.conflicts[key] = others
                end
            end
            goto continue
        end
        local member = { source = source, entry = entry }
        owner[ownerKey] = member
        while #levels < #path do
            levels[#levels+1] = {}
        end
        local level = levels[#path]
        level[#level+1] = member
        ::continue::
    end
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param source Uri
---@param entry VM.GlobalFieldWrite
---@param owner? table
---@return VM.Value?
---@return boolean
local function sharedMemberValue(context, uri, source, entry, owner)
    if type(entry.initializer) ~= 'number' then
        return nil, true
    end
    local node = entry.initializer
    local ast = assert(context.vm.files[source])
    local graph = assert(context.vm:getBindings(source))
    local class = graph.classTypes[entry.target]
    if source ~= uri and class then
        local initial = fieldKeys.defaultInitializer(ast, graph, entry.target, node)
        if ast.kind[initial] == 'table' or ls.vm.isCall(ast.kind[initial]) then
            return ls.vm.evaluateType(context.vm, source, class)
        end
    end
    if ast.kind[node] == 'read' then
        local binding = graph.definitions[node]
        local initializer = binding and graph.declaredInitializers[binding]
        if source ~= uri and ls.vm.isCall(ast.kind[initializer]) then
            local class = globalPreference.exportedClass(context.vm, source, entry)
            if class then return ls.vm.evaluateType(context.vm, source, class) end
        end
        if  type(initializer) == 'number' and ast.kind[initializer] == 'function'
        and not graph.declaredTypes[binding]
        and not graph.castTargets[binding]
        and not graph.reassignedLocals[binding]
        and not graph.capturedWrites[binding]
        and graph.localOwners[binding] == ast.root
        and graph.fieldWritesByNode[entry.target]?.scope == ast.root
        and not graph.fieldWritesByNode[entry.target]?.conditional then
            return ls.vm.evaluateNode(context, source, initializer)
        end
    end
    local value, complete = ls.vm.evaluateNode(context, source, node, entry.returnIndex)
    if  complete and source ~= uri and owner and not class and ast.kind[node] == 'binary'
    and not owner[baseKey] and not owner[entry.path[#entry.path]]
    and ls.vm.asType(value)?.inferredFields == true and not graph.fieldWritesByNode[entry.target]?.declaredType then
        local initial = fieldKeys.defaultInitializer(ast, graph, entry.target, node)
        local exported = globalPreference.exportedClass(context.vm, source, entry, initial)
        if exported then return ls.vm.evaluateType(context.vm, source, exported) end
    end
    if complete and source ~= uri and type(value) == 'table' and not getmetatable(value) then
        local binding = graph.definitions[node]
        local class = binding and graph.classTypes[binding]
        if class and not graph.reassignedLocals[binding] then
            return ls.vm.evaluateType(context.vm, source, class)
        end
    end
    return value, complete
end

---@alias VM.SharedMember { source: Uri, entry: VM.GlobalFieldWrite, ambiguous?: true }
---@class VM.SharedFieldPlan
---@field bases { source: Uri, write: VM.GlobalWrite|VM.FieldWrite, declared?: integer, class?: integer }[]
---@field preferred? VM.GlobalPreference
---@field preferredCount? integer
---@field levels VM.SharedMember[][]
---@field members? table<string|number|boolean, VM.SharedMember[]>
---@field conflicts table<string|number|boolean, VM.SharedMember[]>
---@field nestedConflict? true

---@alias VM.ExternalFieldPlan { sources: table<Uri, integer>, count: integer, plan: VM.SharedFieldPlan }

---@param vm VM
---@param first VM.SharedMember
---@param others VM.SharedMember[]
---@return VM.SharedMember?
local function preferredExport(vm, first, others)
    local selected
    for index = 0, #others do
        local item = index == 0 and first or others[index]
        local source, entry = item.source, item.entry
        if globalPreference.exportedClass(vm, source, entry) then
            if selected then return nil end
            selected = item
        else
            local ast = assert(vm.files[source])
            local graph = assert(vm:getBindings(source))
            local write = graph.fieldWritesByNode[entry.target]
            if  not write or write.conditional or write.scope ~= ast.root
            or  write.declaredType or graph.classTypes[entry.target]
            or  not ls.vm.isCall(ast.kind[entry.initializer]) then
                return nil
            end
        end
    end
    return selected
end

---@param cached VM.ExternalFieldPlan
---@param writes table<Uri, integer>
---@return boolean
local function sameSources(cached, writes)
    if cached.sources == writes then return true end
    local count = 0
    for source in pairs(writes) do
        if not cached.sources[source] then return false end
        count = count + 1
    end
    return count == cached.count
end

---@param vm VM
---@param uri Uri
---@param name string
---@param writes? table<Uri, integer>
---@param offset integer
---@return VM.SharedFieldPlan
local function planFieldWrites(vm, uri, name, writes, offset)
    if writes and not writes[uri] then
        local cached = vm.externalFieldPlans[name]
        if cached and sameSources(cached, writes) then
            return cached.plan
        end
    end
    local declarations = vm:getDeclarations('global:' .. name) or {}
    local sources = {}
    for source in pairs(writes or { [uri] = true }) do
        sources[#sources+1] = source
    end
    table.sort(sources, function (a, b)
        if a == uri or b == uri then
            return a == uri and b ~= uri
        end
        return a < b
    end)
    ---@type VM.SharedFieldPlan
    local plan = { bases = {}, levels = {}, conflicts = {} }
    local owners = {}
    local direct = true
    for _, source in ipairs(sources) do
        local graph = vm:getBindings(source)
        local target = writes?[source]
        local base, baseNode
        if target and not graph?.globalWrites?[target] and graph?.globalFieldWritesByNode?[target]?.name ~= name then
            direct = false
            base, baseNode = graph?.fieldWritesByNode[target], target
        end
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
        if base and graph and baseNode then
            plan.bases[#plan.bases+1] = {
                source = source,
                write = base,
                declared = graph.declaredTypes[baseNode] or graph.fieldWritesByNode[baseNode]?.declaredType,
                class = classInitializer.globalTableClass(vm.files[source], graph, baseNode),
            }
        end
        if graph?.globalFieldWrites then
            local last = source == uri and offset or math.maxinteger
            collectFieldWrites(plan, owners, uri, graph.globalFieldWrites, source, name, base?.finish or -1, last)
        end
    end
    if direct and #plan.bases > 1 then
        local preferred = globalPreference.get(vm, uri, name)
        if preferred then
            local bases, count = plan.bases, 0
            for i, item in ipairs(bases) do
                if item.source == preferred.source or preferred.class and item.class then
                    count = count + 1
                    bases[i], bases[count] = bases[count], item
                end
            end
            plan.preferred, plan.preferredCount = preferred, count
        end
    end
    if writes and not writes[uri] then
        if next(plan.conflicts) then
            for index, item in ipairs(plan.levels[1] or {}) do
                local key = item.entry.path[1]
                local others = plan.conflicts[key]
                if others then
                    local preferred = preferredExport(vm, item, others)
                    if preferred then
                        plan.levels[1][index] = preferred
                        plan.conflicts[key] = nil
                    end
                end
            end
        end
        vm.externalFieldPlans[name] = { sources = writes, count = #sources, plan = plan }
    end
    return plan
end

---@param plan VM.SharedFieldPlan
---@param fieldKey? string
---@return VM.SharedMember[][]
local function fieldLevels(plan, fieldKey)
    if not fieldKey or #plan.levels == 0 then return plan.levels end
    local members = plan.members
    if not members then
        members = {}
        for _, level in ipairs(plan.levels) do
            for _, item in ipairs(level) do
                local key = item.entry.path[1]
                local group = members[key] or {}
                group[#group+1] = item
                members[key] = group
            end
        end
        plan.members = members
    end
    return { members[fieldKey] }
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param plan VM.SharedFieldPlan
---@param fieldKey? string
---@return VM.Value? value
---@return boolean complete
local function evaluateGlobalFieldTable(context, uri, plan, fieldKey)
    if not fieldKey and plan.bases[1]?.class and plan.bases[1].source ~= uri then
        local common
        for _, item in ipairs(plan.bases) do
            if not item.class then
                common = nil
                break
            end
            local value, complete = ls.vm.evaluateType(context.vm, item.source, item.class)
            if not complete or common and not ls.vm.sameTypeMember(common, value) then
                common = nil
                break
            end
            common = value
        end
        if common then
            return common, true
        end
    end
    local conflicts = plan.conflicts[fieldKey]
    if not fieldKey and (plan.nestedConflict or next(plan.conflicts)) then
        return nil, false
    end
    local vm = context.vm
    local tree = {}
    local found = #plan.levels > 0
    local inferred = true
    for index, item in ipairs(plan.bases) do
        local source, base, declared = item.source, item.write, item.declared
        local previous = plan.preferredCount and fieldKey and tree[fieldKey]
        if plan.preferredCount and index > plan.preferredCount then
            if index == plan.preferredCount + 1 and previous then break end
            if declared or plan.preferred?.class and ls.vm.isCall(vm.files[source].kind[base.initializer]) then
                goto continue
            end
        end
        local value
        local complete = true
        if declared then
            value, complete = ls.vm.evaluateType(vm, source, declared)
            if complete and #plan.bases == 1 and ls.vm.asType(value)?.classes then
                return value, true
            end
        elseif base.initializer == false then
            complete = false
        elseif type(base.initializer) == 'number' then
            local initializer = base.initializer
            local sourceAst = assert(vm.files[source])
            if fieldKey and sourceAst.kind[initializer] == 'table' then
                value, complete = ls.vm.evaluateTable(context, source, sourceAst, initializer, fieldKey)
            else
                value, complete = ls.vm.evaluateNode(context, source, initializer, base.returnIndex)
            end
        end
        if not complete then
            return nil, false
        end
        if not seedFieldTree(tree, value) then
            return nil, false
        end
        if declared or ls.vm.asType(value)?.fields then
            inferred = false
        end
        if next(tree) then
            found = true
        end
        if previous and not rawequal(previous.value, tree[fieldKey].value) then
            return nil, false
        end
        ::continue::
    end
    for _, level in ipairs(fieldLevels(plan, fieldKey)) do
        for _, pending in ipairs(level) do
            local source, entry = pending.source, pending.entry
            local node = tree
            for index = 1, #entry.path - 1 do
                if node[entry.path[index]] == ambiguous then goto continue end
                local child = descendFieldTree(vm, uri, node, entry.path[index])
                if not child then
                    return nil, false
                end
                node = child
            end
            local key = entry.path[#entry.path]
            if pending.ambiguous then
                node[key] = ambiguous
                goto continue
            end
            local value, complete = sharedMemberValue(context, uri, source, entry, not conflicts and node or nil)
            if not complete then
                if not fieldKey or #entry.path == 1 or source == uri then
                    return nil, false
                end
                value = ls.vm.typeValue('any')
            end
            if conflicts and #entry.path == 1 then
                local first, resolved = ls.vm.expandAliases(value)
                if not resolved or type(first) ~= 'table' then return nil, false end
                for _, other in ipairs(conflicts) do
                    local candidate, known = sharedMemberValue(context, uri, other.source, other.entry)
                    if not known then return nil, false end
                    local expanded, ready = ls.vm.expandAliases(candidate)
                    if not ready or not rawequal(first, expanded) then return nil, false end
                end
                value = first
            end
            node[key] = { value = value, leaf = true }
            ::continue::
        end
    end
    if fieldKey and not tree[fieldKey] and #plan.bases == 1 then
        local base = plan.bases[1]
        if base.class and base.source ~= uri and vm.files[base.source].kind[base.write.initializer] == 'read' then
            return ls.vm.evaluateType(vm, base.source, base.class)
        end
    end
    if fieldKey and plan.preferred?.class and not tree[fieldKey] then
        local preferred = plan.preferred
        local class = vm:getBindings(preferred.source)?.classTypes[preferred.target]
        if class then return ls.vm.evaluateType(vm, preferred.source, class) end
    end
    if not found then
        return nil, true
    end
    local build
    ---@param child table
    ---@return VM.Value
    local function childValue(child)
        if child == ambiguous then
            return assert(ls.vm.typeValue('any'))
        end
        if child.leaf == true then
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
            elseif type(key) == 'number' then
                indexes[#indexes+1] = key
            end
        end
        table.sort(names, ls.util.stringLess)
        table.sort(indexes)
        if node[false] then indexes[#indexes+1] = false end
        if node[true] then indexes[#indexes+1] = true end
        local fields = {}
        local indexers = {}
        for _, key in ipairs(indexes) do
            local child = node[key]
            local field = { key = key, value = childValue(child) }
            if child == ambiguous then field.ambiguous = true end
            indexers[#indexers+1] = field
        end
        for _, key in ipairs(names) do
            local child = node[key]
            local field = { name = key, value = childValue(child) }
            if child == ambiguous then field.ambiguous = true end
            fields[#fields+1] = field
        end
        if node[baseKey] then
            return withBaseWrites(node[baseKey], node, fields, indexers)
        end
        local result
        if #indexers > 0 then
            result = ls.vm.createMultiIndexTable(indexers)
            if #fields > 0 then
                result.fields = fields
            end
        else
            result = ls.vm.createRecord(fields)
        end
        if node ~= tree or inferred then
            result.inferredFields = true
        end
        return result
    end
    return build(tree), true
end

---@async
---@param context VM.Evaluation
---@param targetUri Uri
---@param target integer
---@param fieldKey? string
---@param external? boolean
---@return VM.Value? value
---@return boolean complete
---@return boolean? classTable
local function evaluateGlobalWrite(context, targetUri, target, fieldKey, external)
    local vm = context.vm
    local graph = vm:getBindings(targetUri)
    local write = graph?.globalWrites?[target] or graph?.fieldWritesByNode[target] or graph?.confirmedGlobals?[target]
    local declared = graph?.declaredTypes?[target] or graph?.fieldWritesByNode[target]?.declaredType
    if declared and not graph?.metaOverloads?[write?.initializer] then
        return ls.vm.evaluateType(vm, targetUri, declared)
    end
    local class = external and graph and classInitializer.globalTableClass(vm.files[targetUri], graph, target)
    if class then
        local value, complete = ls.vm.evaluateType(vm, targetUri, class)
        return value, complete, true
    end
    if not write or write.initializer == false then
        return nil, false
    end
    if write.initializer == true then
        return nil, true
    end
    local initializer = write.initializer
    local value, complete = ls.vm.evaluateNode(context, targetUri, initializer, write.returnIndex)
    if fieldKey and not complete then
        local ast = assert(vm.files[targetUri])
        if ast.kind[initializer] == 'table' then
            return ls.vm.evaluateTable(context, targetUri, ast, initializer, fieldKey)
        end
    end
    return value, complete
end

---@param graph VM.Graph
---@param ast LuaParser.Ast
---@param node integer
---@param target integer
---@return integer?
local function previousGlobalWrite(graph, ast, node, target)
    local writes = graph.fieldReadWrites[node]
    if not writes or ast.kind[target] ~= 'read' then return nil end
    local name = ast.data[target]
    local conditional = false
    for i = #writes, 1, -1 do
        local entry = writes[i]
        local id = entry.write.target
        if id == target then
            if not entry.conditional then return nil end
            conditional = true
        elseif conditional and ast.kind[id] == 'read' and ast.data[id] == name and graph.globalWrites?[id] then
            return id
        end
    end
    return nil
end

---@class VM.SharedFieldPlanEntry
---@field name string
---@field uri? Uri
---@field finish integer
---@field plan? VM.SharedFieldPlan

---@class VM.SharedFieldCache
---@field entry VM.SharedFieldPlanEntry
---@field fields table<string, VM.Value>
---@field whole? VM.Value

---@param vm VM
---@param fields VM.Declarations
---@return boolean
local function independentFields(vm, fields)
    for source, nodes in pairs(fields) do
        local graph = assert(vm:getBindings(source))
        local ast = assert(vm.files[source])
        for _, node in ipairs(nodes) do
            local receiver = ast.first[node]
            local binding = receiver and graph.definitions[receiver]
            if not binding or graph.reassignedLocals[binding] or graph.capturedWrites[binding]
            or ast.kind[graph.declaredInitializers[binding]] ~= 'table' then
                return false
            end
        end
    end
    return true
end

---@param vm VM
---@param uri Uri
---@param name string
---@param offset integer
---@return VM.SharedFieldPlanEntry?
---@return VM.SharedFieldCache?
local function sharedFieldCache(vm, uri, name, offset)
    local members = vm:getDeclarations('global-member:' .. name)
    if not members or vm:getDeclarations('write-key:' .. name) and vm:getDeclarations('writes:declaration') then
        return nil
    end
    local fields = vm:getDeclarations('field-write:' .. name)
    if fields and not independentFields(vm, fields) then return nil end
    local declarations = vm:getDeclarations('global:' .. name)?[uri]
    local source, finish = nil, 0
    if declarations or members[uri] then
        local graph = assert(vm:getBindings(uri))
        if next(graph.implicitEnvironmentWrites) then return nil end
        source = uri
        for _, node in ipairs(declarations or {}) do
            local write = graph.globalWrites?[node]
            if write and write.finish <= offset and write.finish > finish then
                finish = write.finish
            end
        end
        for _, entry in ipairs(graph.globalFieldWrites or {}) do
            if entry.name == name and entry.finish <= offset and entry.finish > finish then
                finish = entry.finish
            end
        end
    end
    local cache = vm.sharedFieldValues[name]
    if cache and cache.entry.uri == source and cache.entry.finish == finish then
        return cache.entry, cache
    end
    local recent = vm.recentFieldPlans or {}
    vm.recentFieldPlans = recent
    ---@type VM.SharedFieldPlanEntry?
    local entry
    for i, previous in ipairs(recent) do
        if previous.name == name and previous.uri == source and previous.finish == finish then
            if i == 1 and fields then return previous, nil end
            entry = previous
            table.remove(recent, i)
            break
        end
    end
    if not entry then
        entry = { name = name, uri = source, finish = finish }
    end
    table.insert(recent, 1, entry)
    if #recent > 8 then table.remove(recent) end
    if fields then return entry, nil end
    ---@type VM.SharedFieldCache
    local fresh = { entry = entry, fields = {} }
    vm.sharedFieldValues[name] = fresh
    return entry, fresh
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param target integer
---@param fieldKey? string
---@return VM.Value?
---@return boolean
local function evaluateLaterGlobalWrite(context, uri, target, fieldKey)
    local vm = context.vm
    local graph = assert(vm:getBindings(uri))
    local ast = assert(vm.files[uri])
    local declared = graph.declaredTypes[target]
    if declared then return ls.vm.evaluateType(vm, uri, declared) end
    local initializer = graph.globalWrites[target].initializer
    local binding = ast.kind[initializer] == 'read' and graph.definitions[initializer]
    local class = graph.classTypes[target]
    if not class and binding and not graph.reassignedLocals[binding] and not graph.capturedWrites[binding] then
        class = graph.classTypes[binding] or graph.declaredTypes[binding]
    end
    if class then
        local value, complete = ls.vm.evaluateType(vm, uri, class)
        local abstract = complete and ls.vm.asType(value)
        if abstract and abstract.classes then return abstract, true end
    end
    return evaluateGlobalWrite(context, uri, target, fieldKey)
end

--- 读取共享环境中在该位置可见的字段值。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@param name string
---@param offset? integer
---@param fieldKey? string 仅展开该字段及其子路径
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateEnvironmentField(context, uri, nodeId, name, offset, fieldKey)
    local vm = context.vm
    if vm.resolveEnvironment then
        local value, complete = vm.resolveEnvironment(context, uri, nodeId, name)
        if complete ~= nil then return value, complete end
    end
    local ast = assert(vm.files[uri])
    offset = offset or guide.getRange(ast, nodeId)
    local later = vm:getLaterGlobalWrite(uri, nodeId, name, offset)
    if later then return evaluateLaterGlobalWrite(context, uri, later, fieldKey) end
    local entry, cache = sharedFieldCache(vm, uri, name, offset)
    if cache then
        local cached = cache.whole
        if fieldKey and (not cached or ls.vm.asType(cached)?.classes) then
            cached = cache.fields[fieldKey]
        end
        if cached then
            return cached, true
        end
    end
    ---@async
    local function readTable(writes)
        local plan = entry?.plan or planFieldWrites(vm, uri, name, writes, offset)
        if entry then
            entry.plan = plan
        end
        local preferred = plan.preferred
        local value, complete
        if preferred and not fieldKey then
            value, complete = evaluateGlobalWrite(context, preferred.source, preferred.target, nil, true)
        else
            value, complete = evaluateGlobalFieldTable(context, uri, plan, fieldKey)
        end
        if cache and complete and value ~= nil then
            if fieldKey then
                cache.fields[fieldKey] = value
            else
                cache.whole = value
            end
        end
        return value, complete
    end
    if entry?.plan then
        return readTable()
    end
    local writes = vm:getSharedEnvironmentWrites(uri, nodeId, name, offset)
    if not writes or not next(writes) then
        local plan = planFieldWrites(vm, uri, name, nil, offset)
        if plan.bases[1] or #plan.levels > 0 then
            return evaluateGlobalFieldTable(context, uri, plan, fieldKey)
        end
        if writes and vm:hasSharedEnvironmentDeclaration(uri, name) then
            return nil, true
        end
        return ls.vm.typeValue('any'), true
    end
    local direct = true
    for source, target in pairs(writes) do
        local sourceGraph = vm:getBindings(source)
        local fieldWrite = sourceGraph?.globalFieldWritesByNode?[target]
        if fieldWrite and fieldWrite.name == name then
            return readTable(writes)
        else
            local baseWrite = sourceGraph?.globalWrites?[target]
            if not baseWrite then
                direct = false
                baseWrite = sourceGraph?.fieldWritesByNode?[target]
            end
            local baseFinish = baseWrite?.finish
            for _, entry in ipairs(sourceGraph?.globalFieldWrites or {}) do
                if  entry.name == name
                and (source ~= uri or entry.finish <= offset)
                and (not baseFinish or baseFinish < entry.finish) then
                    return readTable(writes)
                end
            end
        end
    end
    local target = writes[uri]
    if target then
        local graph = vm.graphs[uri]
        if graph?.globalGuardNames[name] and graph.fieldWritesByNode[target]?.conditional then
            local previous = previousGlobalWrite(graph, ast, nodeId, target)
            if previous then
                local value, complete = evaluateGlobalWrite(context, uri, target, fieldKey)
                local other, resolved = evaluateGlobalWrite(context, uri, previous, fieldKey)
                if not complete or not resolved then return nil, false end
                local values = ls.vm.createUnion()
                values:add(other)
                values:add(value)
                return values:result(), true
            end
        end
        return evaluateGlobalWrite(context, uri, target, fieldKey)
    end
    local preferred = direct and globalPreference.get(vm, uri, name)
    if preferred and writes[preferred.source] == preferred.target then
        if fieldKey and preferred.class then
            return readTable(writes)
        end
        return evaluateGlobalWrite(context, preferred.source, preferred.target, fieldKey, true)
    end
    -- 文件之间没有执行顺序。多个来源必须恢复到同一个函数对象或同一类。
    local value, found, classTable
    for source, node in pairs(writes) do
        local candidate, complete, isClass = evaluateGlobalWrite(context, source, node, fieldKey, true)
        if not complete then
            return nil, false
        end
        if found and not (ls.vm.isFunctionSignature(candidate) and rawequal(value, candidate))
        and not (classTable and isClass and ls.vm.sameTypeMember(value, candidate)) then
            return nil, false
        end
        value, found, classTable = candidate, true, isClass
    end
    return value, true
end

---@async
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

--- 先匹配写入的名称，再求接收者，避免为无关字段展开整张全局表。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param target integer
---@param name string
---@return boolean
local function writesEnvironmentName(context, uri, ast, target, name)
    if ast.kind[target] == 'read' then
        return ast.data[target] == name and mayUseSharedEnvironment(context, uri, target)
    end
    local receiver = ast.kind[target] == 'field' and ast.first[target]
    if not receiver or ast.data[ast.next[receiver]] ~= name then
        return false
    end
    local value, complete = ls.vm.evaluateNode(context, uri, receiver)
    return complete and value == context.vm.environment
end

--- 应用共享环境裸名读点可达的类型转换。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param value? VM.Value
---@return VM.Value? value
---@return boolean complete
function ls.vm.applyEnvironmentCasts(context, uri, ast, nodeId, value)
    local receiver = ast.first[nodeId]
    local name = ast.kind[nodeId] == 'read' and ast.data[nodeId]
              or receiver and ast.data[ast.next[receiver]]
    if not context.vm:getBindings(uri)?.environmentCastNames[name] then
        return value, true
    end
    local writes = context.vm:getGraph(uri)?.fieldReadWrites[nodeId]
    if not writes then
        return value, true
    end
    local casts = ls.vm.createUnion()
    local matched, coverage = {}, nil
    for _, entry in ipairs(writes) do
        local write = entry.write
        if write.castActions and writesEnvironmentName(context, uri, ast, write.target, name) then
            local skip = false
            local conditionalWrite = false
            for _, other in ipairs(writes) do
                if not other.write.castActions and other.write.finish > write.finish
                and writesEnvironmentName(context, uri, ast, other.write.target, name) then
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
