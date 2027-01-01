local valueCache = require 'vm.value-cache'
local guide = require 'parser.guide'
local fieldKeys = require 'vm.field-key'
local classInitializer = require 'vm.class-initializer'
local classTable = require 'vm.class-table'
local classExport = require 'vm.class-export'
local classCall = require 'vm.generic-class-call'
local globalPreference = require 'vm.global-preference'
local globalAlias = require 'vm.global-alias'
local globalSource = require 'vm.global-source'
local metaFunction = require 'vm.meta-function'
local sharedSignature = require 'vm.shared-signature'
local sharedLiteral = require 'vm.shared-literal'

--- 把基础表值已有的字段并入写入树；无法确定字段时报告不完整。
---@param vm VM
---@param tree table
---@param value? VM.Value
---@return boolean
local function seedFieldTree(vm, tree, value)
    if value == nil then
        return true
    end
    if type(value) == 'table' and getmetatable(value) == nil then
        local source = vm.tableSources[value]
        for key, fieldValue in pairs(value) do
            if type(key) ~= 'string' and type(key) ~= 'number' and type(key) ~= 'boolean' then
                return false
            end
            tree[key] = { value = fieldValue, leaf = true, sourceUri = source?.uri, sourceNode = source?.fields[key] }
        end
        return true
    end
    local abstract = ls.vm.asType(value)
    if not abstract or abstract.type ~= 'table' or abstract.array or abstract.tuple then
        return false
    end
    if abstract.fields then
        for _, field in ipairs(abstract.fields) do
            tree[field.name] = { value = field.value, leaf = true, origin = field }
        end
    end
    if abstract.indexers then
        for _, field in ipairs(abstract.indexers) do
            local key = field.key
            if type(key) == 'string' or type(key) == 'number' or type(key) == 'boolean' then
                tree[key] = { value = field.value, leaf = true, origin = field }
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
local originKey = {}
local classKey = {}
local ambiguous = {}

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param declared integer
---@param target integer
---@param initializer? integer|boolean
---@return VM.Value?
---@return boolean
local function declaredValue(context, uri, declared, target, initializer)
    local vm = context.vm
    if type(initializer) ~= 'number' then return ls.vm.evaluateType(vm, uri, declared) end
    local ast = assert(vm.files[uri])
    local initial = fieldKeys.defaultInitializer(ast, assert(vm:getBindings(uri)), target, initializer)
    local value, complete = ls.vm.evaluateDeclaredFieldType(vm, uri, declared, initial)
    local exported = ls.vm.asType(value)
    if not exported or not exported.fieldInitializer then return value, complete end
    local literal, ready = ls.vm.evaluateNode(context, uri, initializer)
    exported.fieldInitializer = nil
    if ready and type(literal) == 'table' then
        if not getmetatable(literal) then
            exported.exportRecord = ls.vm.exportTableRecord(context, uri, ast, literal)
        elseif initial ~= initializer then
            local previous = ls.vm.asType(literal)
            if previous?.type == 'table' then
                exported.exportRecord = previous?.exportRecord or previous?.inferredFields and previous or nil
            end
        end
    end
    exported.exportRecord = exported.exportRecord or ls.vm.createRecord({})
    return exported, true
end

---@param value VM.Type
---@return boolean
local function declaredTable(value)
    return value.type == 'table' and not value.inferredFields
       and (value.declaredContainer == true or value.typeSources ~= nil
        or value.exportRecord ~= nil and ls.vm.isBroadTable(value))
end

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
            child = { value = value, leaf = true, sources = ls.vm.recordFieldSources(node[baseKey], key) }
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
        if not abstract.classes and not declaredTable(abstract) then
            if  not rawequal(base, value) or abstract.type ~= 'table'
            or  abstract.array or abstract.tuple and not abstract.tupleOrigins or abstract.indexer
            or  not abstract.fields and not abstract.indexers then
                return nil
            end
        end
        expanded[baseKey] = abstract
    elseif not seedFieldTree(vm, expanded, value) then
        return nil
    else
        expanded[classKey] = classTable.globalSource(vm, uri, value)
    end
    expanded[originKey] = child.origin or child
    node[key] = expanded
    return expanded
end

---@param base VM.Type
---@param node table
---@param fields VM.RecordField[]
---@param indexers VM.IndexField[]
---@param declaredRoot boolean
---@return VM.Type
local function withBaseWrites(base, node, fields, indexers, declaredRoot)
    local copy = ls.util.tableMerge(ls.vm.createType(base.type), base)
    local record = copy
    local extra = base.exportRecord
    if declaredRoot or base.classes or base.tupleOrigins or declaredTable(base) then
        if not base.classes then extra = extra or base end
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
        record.tupleOrigins = extra.tupleOrigins
    end
    record.indexers = #indexers > 0 and indexers or nil
    return copy
end

local ownerKey = {}

---@param plan VM.SharedFieldPlan
---@param owners table
---@param collisions table<VM.SharedMember, VM.SharedMember[]>
---@param uri Uri
---@param entries VM.GlobalFieldWrite[]
---@param source Uri
---@param name string
---@param first integer
---@param last integer
---@param fieldKey? string
local function collectFieldWrites(plan, owners, collisions, uri, entries, source, name, first, last, fieldKey)
    local levels = plan.levels
    local covered = {}
    for i = #entries, 1, -1 do
        local entry = entries[i]
        if entry.finish <= first or entry.finish > last or not globalAlias.matches(entry, name, last) then
            goto continue
        end
        local path = entry.path
        if fieldKey and path[1] ~= fieldKey then
            levels[1] = levels[1] or {}
            goto continue
        end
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
                local others = collisions[previous] or {}
                others[#others+1] = { source = source, entry = entry }
                collisions[previous] = others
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
    local declared = graph.fieldWritesByNode[entry.target]?.declaredType
    if declared and not graph.metaOverloads?[node] then
        return declaredValue(context, source, declared, entry.target, node)
    end
    local class = graph.classTypes[entry.target]
    if source ~= uri and class then
        local initial = fieldKeys.defaultInitializer(ast, graph, entry.target, node)
        if ast.kind[initial] == 'table' or ls.vm.isCall(ast.kind[initial]) then
            return classCall.tableType(context.vm, source, class)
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
    local previous = context.fieldProjection
    local projection = owner and fieldKeys.defaultRead(source, ast, graph, entry, node)
    local restore <close> = projection and ls.gc.node(function ()
        context.fieldProjection = previous
    end)
    if projection then context.fieldProjection = projection end
    local value, complete = ls.vm.evaluateNode(context, source, node, entry.returnIndex)
    if  complete and source ~= uri and owner and not class and ast.kind[node] == 'binary'
    and not owner[baseKey] and not owner[entry.path[#entry.path]]
    and ls.vm.asType(value)?.inferredFields == true and not declared then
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

---@alias VM.SharedMember { source: Uri, entry: VM.GlobalFieldWrite, literal?: VM.FlowKey, ambiguous?: true, alternatives?: VM.SharedMember[], extensions?: VM.MetaFunction[], sources?: VM.Declarations }
---@class VM.SharedFieldPlan
---@field name string
---@field bases { source: Uri, target: integer, write: VM.GlobalWrite|VM.FieldWrite, declared?: integer, class?: integer }[]
---@field preferred? VM.GlobalPreference
---@field preferredCount? integer
---@field levels VM.SharedMember[][]
---@field members? table<string|number|boolean, VM.SharedMember[]>
---@field branches? table<VM.FlowKey, VM.SharedChildren|false>
---@field conflicts table<string|number|boolean, VM.SharedMember[]>
---@field nestedConflict? true
---@field emptyBases? boolean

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

---@param vm VM
---@param member VM.SharedMember
---@param others VM.SharedMember[]
---@return VM.Declarations
local function memberSources(vm, member, others)
    local sources = {}
    for i = 0, #others do
        local item = i == 0 and member or others[i]
        local ast = assert(vm.files[item.source])
        sources[item.source] = { ast.next[ast.first[item.entry.target]] }
    end
    return sources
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
---@param first VM.SharedMember
---@param others VM.SharedMember[]
---@return boolean
local function hasRuntimeWrite(vm, first, others)
    if not vm.fileDeclarations[first.source]?['meta:file'] then return true end
    for _, item in ipairs(others) do
        if not vm.fileDeclarations[item.source]?['meta:file'] then return true end
    end
    return false
end

---@param value VM.Value
---@return boolean
local function functionSignatures(value)
    if ls.vm.isFunctionSignature(value) then return true end
    local group = ls.vm.asUnion(value)
    if not group or group.n == 0 then return false end
    for _, member in group:each() do
        if not ls.vm.isFunctionSignature(member) then return false end
    end
    return true
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param first VM.SharedMember
---@param others VM.SharedMember[]
---@param allowIdentity boolean
---@return VM.Value?
local function sharedAlternatives(context, uri, first, others, allowIdentity)
    local values = first.alternatives and ls.vm.createUnion()
    local common
    for i = 0, #others do
        local item = i == 0 and first or others[i]
        local value, complete = sharedMemberValue(context, uri, item.source, item.entry)
        if not complete then return nil end
        local expanded, ready = ls.vm.expandAliases(value)
        if not ready or type(expanded) ~= 'table' then return nil end
        if allowIdentity and i == 0 then
            common = expanded
        elseif not rawequal(common, expanded) then
            common = nil
        end
        if values then
            if functionSignatures(expanded) then
                values:add(expanded)
            else
                values = nil
            end
        end
        if not common and not values then return nil end
    end
    if common or not values then return common end
    return sharedSignature(context.vm, values) or values:result()
end

---@async
---@param vm VM
---@param name string
---@param plan VM.SharedFieldPlan
---@param owners table
---@param collisions table<VM.SharedMember, VM.SharedMember[]>
---@param external boolean
local function resolveCollisions(vm, name, plan, owners, collisions, external)
    for first, others in pairs(collisions) do
        local extensions = metaFunction.fields(vm, first, others)
        if extensions then
            first.extensions = extensions
            collisions[first] = nil
            local owner = owners
            for index = 1, #first.entry.path - 1 do
                owner = owner[first.entry.path[index]]
                local parent = owner[ownerKey]
                local writes = collisions[parent]
                if writes and metaFunction.emptyParents(vm, parent, writes, extensions) then
                    collisions[parent] = nil
                end
            end
        end
    end
    local blocked
    for first, others in pairs(collisions) do
        local path = first.entry.path
        if #path == 1 and blocked ~= false then
            local literal = sharedLiteral.match(vm, name, first, others)
            if literal ~= nil then
                if not blocked then blocked = sharedLiteral.dynamicKeys(vm, name) or false end
                if blocked and not blocked[path[1]] then
                    if external and not plan.preferred and #plan.bases > 1 and plan.emptyBases == nil then
                        plan.emptyBases = sharedLiteral.emptyBases(vm, plan)
                    end
                    first.literal = literal
                    first.sources = memberSources(vm, first, others)
                    goto continue
                end
            end
        end
        local preferred = #path == 1 and external and preferredExport(vm, first, others)
        if preferred then
            first.sources = memberSources(vm, first, others)
            first.source, first.entry = preferred.source, preferred.entry
        elseif hasRuntimeWrite(vm, first, others) then
            first.alternatives = others
            first.sources = memberSources(vm, first, others)
        elseif #path > 1 then
            first.ambiguous = true
            plan.nestedConflict = true
        else
            plan.conflicts[path[1]] = others
        end
        ::continue::
    end
end

---@async
---@param vm VM
---@param uri Uri
---@param name string
---@param writes? table<Uri, integer>
---@param offset integer
---@param fieldKey? string
---@return VM.SharedFieldPlan
---@return boolean? partial
local function planFieldWrites(vm, uri, name, writes, offset, fieldKey)
    local store = valueCache.current(vm)
    local aliases = vm:getDeclarations('alias-member:' .. name)
    local external = writes ~= nil and not writes[uri] and not aliases?[uri]
    if external then
        local cached = store.externalFieldPlans[name]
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
    local plan = { name = name, bases = {}, levels = {}, conflicts = {} }
    if #sources ~= 1 or sources[1] ~= uri then fieldKey = nil end
    local owners, collisions = {}, {}
    local direct = true
    for _, source in ipairs(sources) do
        local graph = vm:getBindings(source)
        if not graph then
            if writes?[source] then direct = false end
            goto continue
        end
        local limit = source == uri and offset or nil
        local base, baseNode, bare = globalSource.rootAt(vm, source, graph, name, declarations[source], writes?[source], limit)
        if not bare then direct = false end
        if base and baseNode then
            plan.bases[#plan.bases+1] = {
                source = source,
                target = baseNode,
                write = base,
                declared = graph.declaredTypes[baseNode] or graph.fieldWritesByNode[baseNode]?.declaredType,
                class = classInitializer.globalTableClass(vm.files[source], graph, baseNode),
            }
        end
        if graph.globalFieldWrites then
            collectFieldWrites(plan, owners, collisions, uri, graph.globalFieldWrites, source, name, base?.finish or -1, limit or math.maxinteger, fieldKey)
        end
        ::continue::
    end
    if direct and #plan.bases > 1 then
        local preferred = globalPreference.get(vm, uri, name)
        if preferred then
            local bases, count = plan.bases, 0
            for i, item in ipairs(bases) do
                if preferred.initializers?[item.source] then
                    item.class = assert(vm:getBindings(item.source)).classTypes[item.target]
                end
                if item.source == preferred.source or preferred.class and item.class then
                    count = count + 1
                    bases[i], bases[count] = bases[count], item
                end
            end
            plan.preferred, plan.preferredCount = preferred, count
        end
    end
    local base = plan.bases[1]
    if aliases and direct and base and not plan.bases[2] and not base.write.conditional
    and vm.files[base.source].kind[base.write.initializer] == 'table'
    and vm:getSoleGlobalWrite(base.source, name) == base.target
    and not vm:getDeclarations('dynamic-member:' .. name) then
        for source, nodes in pairs(aliases) do
            if source ~= base.source and not writes?[source] then
                local entries = globalAlias.localMembers(vm, source, name, nodes)
                collectFieldWrites(plan, owners, collisions, uri, entries, source, name, -1,
                    source == uri and offset or math.maxinteger, fieldKey)
            end
        end
    end
    if next(collisions) then resolveCollisions(vm, name, plan, owners, collisions, external) end
    if external then
        store.externalFieldPlans[name] = { sources = writes, count = #sources, plan = plan }
    end
    return plan, fieldKey ~= nil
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

---@param vm VM
---@param source Uri
---@param target integer
---@return boolean
local function stableExportWrite(vm, source, target)
    local write = vm:getBindings(source)?.fieldWritesByNode[target]
    return write ~= nil and not write.conditional and not write.loop and write.scope == vm.files[source].root
end

---@async
---@param vm VM
---@param class VM.Type
---@param source Uri
---@param entry VM.GlobalFieldWrite
---@return boolean keep
---@return boolean? method
local function keepDeclaration(vm, class, source, entry)
    local key = entry.path[1]
    local broad, status = classExport.declaration(vm, class, key)
    if status ~= 'found' then return false end
    if not broad or type(key) ~= 'string' then return true end
    local graph = assert(vm:getBindings(source))
    for _, target in ipairs(vm:getDeclarations(fieldKeys.writeIndex(key))?[source] or {}) do
        local write = graph.globalFieldWritesByNode[target]
        if write and #write.path == 1 and write.finish <= entry.finish
        and globalAlias.matches(write, entry.name, entry.finish)
        and (not graph.fieldWritesByNode[target]?.methodVisibility or not stableExportWrite(vm, source, target)) then
            return true
        end
    end
    return false, true
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param plan VM.SharedFieldPlan
---@param fieldKey? string
---@param partialExport? boolean
---@param projection? VM.FieldProjection
---@return VM.Value? value
---@return boolean complete
local function evaluateGlobalFieldTable(context, uri, plan, fieldKey, partialExport, projection)
    if not fieldKey and plan.bases[1]?.class and plan.bases[1].source ~= uri then
        local common
        for _, item in ipairs(plan.bases) do
            if not item.class then
                common = nil
                break
            end
            local value, complete = classCall.tableType(context.vm, item.source, item.class)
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
    local optional, nilMember
    for index, item in ipairs(plan.bases) do
        if plan.emptyBases then break end
        local source, base, declared = item.source, item.write, item.declared
        if partialExport and not stableExportWrite(vm, source, item.target) then return nil, false end
        local previous = plan.preferredCount and fieldKey and tree[fieldKey]
        if plan.preferredCount and index > plan.preferredCount then
            if index == plan.preferredCount + 1 and previous then break end
            if declared then goto continue end
        end
        local value
        local complete = true
        if declared then
            value, complete = declaredValue(context, source, declared, item.target, #plan.bases == 1 and base.initializer or nil)
            if complete and #plan.bases == 1 then
                local baseValue, _, hasNil, known, empty = ls.vm.splitOptional(value)
                if not known then return nil, false end
                local abstract = ls.vm.asType(baseValue)
                if abstract?.classes then return value, true end
                if abstract?.type == 'table' and not abstract?.fallback then
                    optional, nilMember = hasNil, empty
                    tree[baseKey] = abstract
                    found = true
                    goto continue
                end
            end
        elseif base.initializer == false then
            complete = false
        elseif type(base.initializer) == 'number' then
            local initializer = plan.preferred?.initializers?[source] or base.initializer
            local sourceAst = assert(vm.files[source])
            if plan.preferred?.class and ls.vm.isCall(sourceAst.kind[initializer]) then
                goto continue
            end
            if fieldKey and sourceAst.kind[initializer] == 'table' then
                value, complete = ls.vm.evaluateTable(context, source, sourceAst, initializer, fieldKey)
            else
                local instance = #plan.bases == 1 and sourceAst.kind[initializer] ~= 'table'
                             and classInitializer.globalInstance(vm, source, assert(vm:getBindings(source)), item.target, plan.name)
                if instance then
                    tree[baseKey] = instance
                    found = true
                    goto continue
                end
                value, complete = ls.vm.evaluateNode(context, source, initializer, base.returnIndex)
                if  complete and #plan.bases == 1 and not base.conditional
                and sourceAst.kind[initializer] == 'read' and classCall.owner(vm, value) then
                    tree[classKey] = vm.tableSources[value]
                end
            end
        end
        if not complete then
            return nil, false
        end
        local abstract = ls.vm.asType(value)
        if #plan.bases == 1 and abstract?.exportRecord and ls.vm.isBroadTable(abstract) then
            tree[baseKey] = abstract
            found = true
            goto continue
        end
        if not seedFieldTree(vm, tree, value) then
            return nil, false
        end
        if item.class and source == uri and #plan.bases == 1 then
            tree[classKey] = vm.tableSources[value]
        end
        if abstract and (abstract.fields or declared and declaredTable(abstract)) then
            inferred = false
        end
        if next(tree) ~= nil then
            found = true
        end
        if previous and not rawequal(previous.value, tree[fieldKey].value) then
            return nil, false
        end
        ::continue::
    end
    local baseClass = tree[baseKey]
    local recursion = context.recursionCount
    local indexedMethods
    local levels = fieldLevels(plan, fieldKey)
    if projection and projection.request then
        local branch = not partialExport and fieldKeys.memberBranch(plan, levels[1], uri, projection.path)
        if branch then
            projection.receivers = { [projection.request] = true }
            levels = { branch }
        end
        projection = nil
    end
    for _, level in ipairs(levels) do
        for _, pending in ipairs(level) do
            local source, entry = pending.source, pending.entry
            if partialExport and not stableExportWrite(vm, source, entry.target) then return nil, false end
            local node = tree
            for index = 1, #entry.path - 1 do
                local key = entry.path[index]
                if projection and index <= #projection.path and key ~= projection.path[index] then goto continue end
                if node[key] == ambiguous then goto continue end
                local child = descendFieldTree(vm, uri, node, key)
                if not child then
                    return nil, false
                end
                node = child
            end
            local key = entry.path[#entry.path]
            if projection and #entry.path <= #projection.path and key ~= projection.path[#entry.path] then
                goto continue
            end
            if #entry.path == 1 and baseClass then
                local keep, method = keepDeclaration(vm, baseClass, source, entry)
                if keep then goto continue end
                if method and not pending.ambiguous then
                    indexedMethods = indexedMethods or {}
                    indexedMethods[key] = true
                end
            end
            if pending.ambiguous then
                node[key] = ambiguous
                goto continue
            end
            local value, complete, sources, sourceNode
            local alternatives = pending.alternatives or #entry.path == 1 and conflicts
            if pending.literal ~= nil then
                local previous = node[key]
                if previous and not pending.sources?[previous.sourceUri] then return nil, false end
                value, complete, sources = pending.literal, true, pending.sources
            elseif alternatives then
                value = sharedAlternatives(context, uri, pending, alternatives, fieldKey ~= nil and #entry.path == 1)
                if not value then
                    if not fieldKey or #entry.path == 1 then return nil, false end
                    node[key] = ambiguous
                    goto continue
                end
                complete, sources = true, pending.sources or memberSources(vm, pending, alternatives)
            elseif pending.extensions then
                value, complete = metaFunction.evaluate(context, pending.extensions)
                sources = {}
                for _, item in ipairs(pending.extensions) do
                    local ast = assert(vm.files[item.source])
                    sources[item.source] = { ast.next[ast.first[item.target]] }
                end
            else
                value, complete = sharedMemberValue(context, uri, source, entry, not conflicts and node or nil)
                if pending.sources then
                    sources = pending.sources
                else
                    local ast = assert(vm.files[source])
                    sourceNode = ast.next[ast.first[entry.target]]
                end
            end
            if not complete then
                if not partialExport and not (baseClass?.classes and #entry.path == 1 and recursion == context.recursionCount)
                and (not fieldKey or #entry.path == 1 or source == uri) then
                    return nil, false
                end
                value = ls.vm.typeValue('any')
            end
            if sources then
                node[key] = { value = value, leaf = true, sources = sources }
            else
                node[key] = { value = value, leaf = true, sourceUri = source, sourceNode = sourceNode }
            end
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
    ---@param field VM.RecordField|VM.IndexField
    ---@param child table
    local function bindSource(field, child)
        if child == ambiguous then
            field.ambiguous = true
            return
        end
        local origin = child.leaf == true and (child.origin or child) or child[originKey]
        if not origin then return end
        if origin.sources then
            field.sources = origin.sources
        elseif origin.sourceNode then
            field.sourceUri, field.sourceNode = origin.sourceUri, origin.sourceNode
        end
    end
    ---@param node table
    ---@return VM.Type
    function build(node)
        local names, indexes = {}, {}
        for key in pairs(node) do
            if type(key) == 'string' then
                names[#names+1] = key
            elseif type(key) == 'number' then
                indexes[#indexes+1] = key
            end
        end
        local slot = #names // 64 % 16
        local order = vm.fieldOrders?[slot]
        if order and #order >= #names and #order <= #names * 2 then
            local subset = {}
            for _, key in ipairs(order) do
                if node[key] ~= nil then subset[#subset+1] = key end
            end
            order = #subset == #names and subset or nil
        else
            order = nil
        end
        if order then
            names = order
        else
            table.sort(names, ls.util.stringLess)
            if #names > 16 then
                vm.fieldOrders = vm.fieldOrders or {}
                vm.fieldOrders[slot] = names
            end
        end
        table.sort(indexes)
        if node[false] then indexes[#indexes+1] = false end
        if node[true] then indexes[#indexes+1] = true end
        local fields = {}
        local indexers = {}
        for _, key in ipairs(indexes) do
            local child = node[key]
            local field = { key = key, value = childValue(child) }
            bindSource(field, child)
            indexers[#indexers+1] = field
        end
        for _, key in ipairs(names) do
            local child = node[key]
            local field = { name = key, value = childValue(child) }
            bindSource(field, child)
            fields[#fields+1] = field
        end
        if node[baseKey] then
            return withBaseWrites(node[baseKey], node, fields, indexers, node == tree)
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
        if node[classKey] then vm.tableSources[result] = node[classKey] end
        return result
    end
    local result = build(tree)
    if indexedMethods then result.indexedMethods = indexedMethods end
    if optional then
        local values = ls.vm.createUnion()
        values:add(result)
        values:add(nilMember)
        return values:result(), true
    end
    return result, true
end

---@async
---@param vm VM
---@param uri Uri
---@param value? VM.Value
---@return VM.Type?
local function publicInstance(vm, uri, value)
    local expanded, ready = ls.vm.expandAliases(value)
    local instance = ready and ls.vm.asType(expanded)
    if not instance or not instance.classes or not instance.classes[1] or instance.classIntersection
    or instance.prototype or instance.fallback or ls.vm.isSpeculative(value) or ls.vm.isSpeculative(expanded) then
        return nil
    end
    local name = instance.type
    local classes, isClass, pending = vm:getTypeDeclarations(uri, name)
    if pending or not isClass or not ls.vm.sameTypeDeclarations(instance.classes, classes) then return nil end
    for _, declaration in ipairs(classes) do
        if vm.fileDeclarations[declaration.uri]?['local-type:' .. name] then return nil end
    end
    local result = ls.vm.createType(name, classes)
    result.owner, result.generation = instance.owner, instance.generation
    result.arguments = instance.arguments
    return result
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
    local write = globalSource.valueWrite(graph, target)
    local declared = graph?.declaredTypes?[target] or graph?.fieldWritesByNode[target]?.declaredType
    if declared and not graph?.metaOverloads?[write?.initializer] then
        return declaredValue(context, targetUri, declared, target, write?.initializer)
    end
    local class = external and graph and classInitializer.globalTableClass(vm.files[targetUri], graph, target)
    if class then
        local value, complete = classCall.tableType(vm, targetUri, class)
        return value, complete, true
    end
    if not write or write.initializer == false then
        return nil, false
    end
    if write.initializer == true then
        return nil, true
    end
    local initializer = write.initializer
    if graph and graph.classTypes[target] then
        local instance = classInitializer.globalInstance(vm, targetUri, graph, target)
        if instance?.globalClass then return instance, true end
    end
    local value, complete = ls.vm.evaluateNode(context, targetUri, initializer, write.returnIndex)
    if fieldKey and not complete then
        local ast = assert(vm.files[targetUri])
        if ast.kind[initializer] == 'table' then
            return ls.vm.evaluateTable(context, targetUri, ast, initializer, fieldKey)
        end
    end
    return value, complete
end

---@async
---@param context VM.Evaluation
---@param preferred VM.GlobalPreference
---@param fieldKey? string
---@return VM.Value?
---@return boolean
local function evaluatePreferred(context, preferred, fieldKey)
    if preferred.class then
        local graph = assert(context.vm:getBindings(preferred.source))
        return classCall.tableType(context.vm, preferred.source, graph.classTypes[preferred.target])
    end
    return evaluateGlobalWrite(context, preferred.source, preferred.target, fieldKey, true)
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
---@field cache? VM.SharedFieldCache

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
---@return boolean
local function externalDataTable(vm, uri, name)
    local definitions = vm:getDeclarations('global:' .. name)
    if not definitions or definitions[uri] then return false end
    local source, nodes = next(definitions)
    if not source or not nodes[2] or next(definitions, source)
    or vm:getDeclarations('dynamic-member:' .. name) then return false end
    local target = vm:getSoleGlobalWrite(source, name)
    if not target then return false end
    local graph = assert(vm:getBindings(source))
    local write = graph.globalWrites[target]
    return not write.conditional and vm.files[source].kind[write.initializer] == 'table'
       and not graph.environmentCastNames[name] and not next(graph.implicitEnvironmentWrites)
end

---@async
---@param vm VM
---@param uri Uri
---@param name string
---@param offset integer
---@return VM.SharedFieldPlanEntry?
---@return VM.SharedFieldCache?
local function sharedFieldCache(vm, uri, name, offset)
    if vm:getDeclarations('alias-member:' .. name)?[uri] then return nil end
    local members = vm:getDeclarations('global-member:' .. name)
    if not members and not externalDataTable(vm, uri, name) then return nil end
    local effects = vm:getDeclarations('write-key:' .. name) and vm:getDeclarations('writes:declaration')
    if effects and (vm.checkingWrites?[name] or ls.vm.signatureGlobals(vm, name, uri)) then return nil end
    local fields = vm:getDeclarations('field-write:' .. name)
    if fields and not independentFields(vm, fields) then
        for source, nodes in pairs(fields) do
            for _, target in ipairs(nodes) do
                if vm:getSharedEnvironmentDirectWrite(source, target) then return nil end
            end
        end
    end
    local declarations = vm:getDeclarations('global:' .. name)?[uri]
    local source, finish = nil, 0
    if declarations or members?[uri] then
        local graph = assert(vm:getBindings(uri))
        if next(graph.implicitEnvironmentWrites) then return nil end
        source = uri
        local base = globalSource.latestDirect(graph, declarations, offset)
        finish = base?.finish or 0
        for _, entry in ipairs(graph.globalFieldWrites or {}) do
            if entry.finish <= offset and entry.finish > finish and globalAlias.matches(entry, name, offset) then
                finish = entry.finish
            end
        end
    end
    local store = valueCache.current(vm)
    local cache = store.sharedFieldValues[name]
    if cache and cache.entry.uri == source and cache.entry.finish == finish then
        return cache.entry, cache
    end
    local recent = store.recentFieldPlans or {}
    store.recentFieldPlans = recent
    ---@type VM.SharedFieldPlanEntry?
    local entry
    for i, previous in ipairs(recent) do
        if previous.name == name and previous.uri == source and previous.finish == finish then
            if i == 1 and (fields or effects) then return previous, nil end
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
    if fields or effects then return entry, nil end
    cache = entry.cache
    if not cache then
        ---@type VM.SharedFieldCache
        local fresh = { entry = entry, fields = {} }
        entry.cache = fresh
        cache = fresh
    end
    store.sharedFieldValues[name] = cache
    return entry, cache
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

---@param cache VM.SharedFieldCache
---@param fieldKey? string
---@return VM.Value?
local function cachedField(cache, fieldKey)
    local value = cache.whole
    if fieldKey and (not value or ls.vm.asType(value)?.classes) then
        return cache.fields[fieldKey]
    end
    return value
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
    local partialExport = context.fieldQuery?.uri == uri and context.fieldQuery?.globalRoot == nodeId
    local entry, cache = sharedFieldCache(vm, uri, name, offset)
    local projection = context.fieldProjection
    if projection and projection.uri == uri and projection.root == nodeId and projection.path[1] == fieldKey then
        if projection.receivers then cache = nil end
    else
        projection = nil
    end
    local query = context.fieldQuery
    local recursion = context.recursionCount
    if cache then
        local cached = cachedField(cache, fieldKey)
        if cached then return cached, true end
        if query then
            if query.globalRoot then
                cache = nil
            else
                local current = cache.entry
                query.shared = query.shared or {}
                cache = query.shared[name]
                if not cache or cache.entry ~= current then
                    ---@type VM.SharedFieldCache
                    local fresh = { entry = current, fields = {} }
                    query.shared[name] = fresh
                    cache = fresh
                else
                    cached = cachedField(cache, fieldKey)
                    if cached then return cached, true end
                end
            end
        end
    end
    ---@async
    local function readTable(writes)
        local plan = entry?.plan
        if not plan then
            local partial
            local key
            if not entry then key = fieldKey end
            plan, partial = planFieldWrites(vm, uri, name, writes, offset, key)
            if entry and not partial then entry.plan = plan end
        end
        local preferred = plan.preferred
        local value, complete
        if preferred and not fieldKey then
            value, complete = evaluatePreferred(context, preferred)
        else
            value, complete = evaluateGlobalFieldTable(context, uri, plan, fieldKey, partialExport, projection)
        end
        if cache and complete and value ~= nil and not projection?.receivers and (not query or recursion == context.recursionCount) then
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
            return evaluateGlobalFieldTable(context, uri, plan, fieldKey, partialExport, projection)
        end
        local field = ls.vm.environmentDeclaration(vm, uri, name)
        if field then return field.value, true end
        if writes and vm:hasSharedEnvironmentDeclaration(uri, name) then
            return nil, true
        end
        return ls.vm.typeValue('any'), true
    end
    local aliases = vm:getDeclarations('alias-member:' .. name)
    local direct = true
    for source, target in pairs(writes) do
        local sourceGraph = vm:getBindings(source)
        if globalSource.isMember(sourceGraph, target, name) then
            return readTable(writes)
        else
            local baseWrite = sourceGraph?.globalWrites?[target]
            if not baseWrite then
                direct = false
                baseWrite = sourceGraph?.fieldWritesByNode?[target]
            end
            if aliases and baseWrite and not baseWrite.conditional
            and vm.files[source].kind[baseWrite.initializer] == 'table'
            and vm:getSoleGlobalWrite(source, name) == target then
                return readTable(writes)
            end
            local baseFinish = baseWrite?.finish
            for _, entry in ipairs(sourceGraph?.globalFieldWrites or {}) do
                if  globalAlias.matches(entry, name, source == uri and offset or nil)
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
        return evaluatePreferred(context, preferred, fieldKey)
    end
    if direct and next(writes, next(writes)) then
        local extensions = metaFunction.globals(vm, writes)
        if extensions then return metaFunction.evaluate(context, extensions) end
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
            local common = publicInstance(vm, uri, value)
            if not common or not ls.vm.sameTypeMember(common, publicInstance(vm, uri, candidate)) then
                return nil, false
            end
            candidate, isClass = common, nil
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
    local writes = context.vm:getNodeGraph(uri, nodeId)?.fieldReadWrites[nodeId]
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
