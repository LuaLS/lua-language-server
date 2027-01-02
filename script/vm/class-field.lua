local valueCache = require 'vm.value-cache'
local guide = require 'parser.guide'
local memberNames = require 'vm.member-names'
---@type VM.AnnotationHelpers
local annotation = require 'vm.annotation'
local fieldKey = require 'vm.field-key'
local initializer = require 'vm.class-initializer'
local classTable = require 'vm.class-table'
local narrow = require 'vm.field-narrow'
local fieldOverload = require 'vm.class-overload'
local classOrder = require 'vm.class-order'
local matchesDynamicField = fieldKey.matchesDynamicField
local isDynamicFieldKey = fieldKey.isDynamicFieldKey

---@param ast LuaParser.Ast
---@param classNode integer
---@param hidePrivate? boolean
---@param nonPublicEntries? table<integer, LuaParser.Visibility>
---@param directions? table<integer, string>
---@param permissions? VM.MemberPermissions
---@return integer[]
local function collectFieldEntries(ast, classNode, hidePrivate, nonPublicEntries, directions, permissions)
    local entries = {}
    if ast.kind[classNode] == 'string' then
        return entries
    end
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
        if ast.kind[classNode] == 'cat-declareclass'
        and ast.annotationGroups[annotation] ~= ast.annotationGroups[classNode] then
            break
        end
        if ast.kind[annotation] == 'cat-field' then
            local entry, visibility = memberNames.field(ast, annotation)
            visibility = visibility or permissions?[entry]
            if entry and not (hidePrivate and (visibility == 'private' or visibility == 'private,package')) then
                if nonPublicEntries and visibility and visibility ~= 'public' then
                    nonPublicEntries[entry] = visibility
                end
                if directions then
                    local direction = ast.data[annotation]
                    if not direction and ast.first[annotation] ~= entry then
                        local child = ast.first[ast.first[annotation]]
                        while child do
                            if ast.data[child] == 'narrow' then
                                direction = 'narrow'
                                break
                            end
                            child = ast.next[child]
                        end
                    end
                    directions[entry] = direction
                end
                entries[#entries+1] = entry
            end
        end
        annotation = ast.next[annotation]
    end
    return entries
end

--- 只复用快照内的声明位置。泛型绑定和字段值仍按查询上下文计算。
---@alias VM.FieldIndex { all: integer[], named: table<string, integer[]>, directions: table<integer, string>, nonPublic: table<integer, LuaParser.Visibility>, hasIndex: boolean }
---@type table<LuaParser.Ast | VM.MemberPermissions, table<integer, VM.FieldIndex>>
local entriesBySnapshot = setmetatable({}, { __mode = 'k' })

---@param ast LuaParser.Ast
---@param classNode integer
---@param hidePrivate? boolean
---@param permissions? VM.MemberPermissions
---@return VM.FieldIndex
local function fieldIndex(ast, classNode, hidePrivate, permissions)
    local cacheKey = permissions or ast
    local classes = entriesBySnapshot[cacheKey]
    if not classes then
        classes = {}
        entriesBySnapshot[cacheKey] = classes
    end
    -- 节点号为正，负号区分继承时隐藏私有字段的视图。
    local id = hidePrivate and -classNode or classNode
    local index = classes[id]
    if not index then
        local nonPublic = {}
        local directions = {}
        local all = collectFieldEntries(ast, classNode, hidePrivate, nonPublic, directions, permissions)
        local named = {}
        local hasIndex = false
        for _, entry in ipairs(all) do
            if ast.data[entry] == 'index' or ast.data[entry] == 'index-optional' then
                hasIndex = true
            end
            local name = ast.first[entry]
            if ast.kind[name] == 'cat-entry-name' and ast.data[name] then
                local key = ast.data[name]
                local list = named[key] or {}
                list[#list+1] = entry
                named[key] = list
            end
        end
        index = { directions = directions, all = all, named = named, nonPublic = nonPublic, hasIndex = hasIndex }
        classes[id] = index
    end
    return index
end

local function fieldEntries(ast, classNode, hidePrivate, permissions)
    return fieldIndex(ast, classNode, hidePrivate, permissions).all
end

---@param direction string
---@param options? VM.ClassFieldOptions
---@return boolean
local function acceptsDirection(direction, options)
    if options?.prototype then return direction == 'readonly' end
    if options?.writing then return direction ~= 'get' end
    return direction ~= 'set'
end

---@param ast LuaParser.Ast
---@param classNode integer
---@param key string
---@param hidePrivate? boolean
---@param trackNonPublic? boolean
---@param options? VM.ClassFieldOptions
---@param permissions? VM.MemberPermissions
---@param overloadNames? integer[]
---@return integer|false|nil
---@return boolean? optional
---@return integer? nameNode
---@return integer[]? overloads
---@return LuaParser.Visibility? nonPublic
---@return boolean? accessor
---@return string? mode
local function declaredField(ast, classNode, key, hidePrivate, trackNonPublic, options, permissions, overloadNames)
    local index = fieldIndex(ast, classNode, hidePrivate, permissions)
    local entries = index.named[key]
    if not entries then
        return nil
    end
    local field, optional, nameNode, overloads, nonPublic, accessor, mode
    for _, entry in ipairs(entries) do
        local name = ast.first[entry]
        local value = ast.next[name] or false
        local direction = index.directions[entry]
        if direction and direction ~= 'narrow' then
            options?.onDirection?(direction)
            if not acceptsDirection(direction, options) then
                goto continue
            end
        end
        if field == nil then
            field, optional, nameNode = value, ast.data[entry] == 'optional', name
            nonPublic = trackNonPublic and index.nonPublic[entry] or nil
            accessor = direction == 'get' or direction == 'set'
            mode = direction
        end
        if ast.kind[field] == 'cat-function' and ast.kind[value] == 'cat-function' then
            overloads = overloads or {}
            overloads[#overloads+1] = value
            if overloadNames then overloadNames[#overloadNames+1] = name end
        end
        ::continue::
    end
    return field, optional, nameNode, overloads, nonPublic, accessor, mode
end

---@async
---@param vm VM
---@param target VM.ClassFieldTarget
---@param key string
---@return boolean
local function hidesInheritedMethod(vm, target, key)
    local declaration = target.declaration
    local ast = assert(vm.files[declaration.uri])
    if ast.kind[declaration.node] ~= 'class' then return false end
    local field, _, _, _, _, accessor = declaredField(ast, declaration.node, key)
    if field == nil then return false end
    if not field or accessor then return true end
    if ast.kind[field] == 'cat-function' then return false end
    local value, complete = ls.vm.evaluateType(vm, declaration.uri, field, nil, target.bindings)
    if not complete then return true end
    local expanded, ready = ls.vm.expandAliases(value)
    if not ready then return true end
    local present, found = ls.vm.filterNil(expanded, false)
    return not found or not ls.vm.isFunctionSignature(present)
end

---@alias VM.ClassFieldTarget { declaration: VM.TypeDeclaration, injectedOwner?: VM.TypeDeclaration, bindings?: table<string, VM.ValuePack?>, arguments?: VM.ValuePack, parent?: VM.ClassFieldTarget, shape?: VM.Type, group?: integer, baseType?: VM.Type }

---@param value? VM.Value
---@return integer|false
local function indexNode(value)
    if value == false then return false end
    assert(math.type(value) == 'integer')
    return value
end

---@async
---@param vm VM
---@param target VM.ClassFieldTarget
---@param key VM.Value
---@param options? VM.ClassFieldOptions
---@return integer|false|nil field
---@return boolean complete
---@return boolean? optional
---@return boolean? exact 精确匹配为 true，宽匹配无法确定时为 false
---@return VM.IndexField[]? fields
---@return table<integer, boolean>? optionalFields
---@return VM.IndexField? selected
---@return LuaParser.Visibility? visibility
local function declaredIndex(vm, target, key, options)
    local declaration = target.declaration
    local ast = assert(vm.files[declaration.uri])
    ---@type VM.IndexField[]
    local fields = {}
    local optionalFields = {}
    local visibility
    local index = fieldIndex(ast, declaration.node, nil, vm.memberPermissions[declaration.uri])
    for _, entry in ipairs(index.all) do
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
            local direction = index.directions[entry]
            if direction == 'narrow' then direction = nil end
            if direction and not acceptsDirection(direction, options) then
                if options?.onDirection and ls.vm.canCast(key, indexKey) then
                    options.onDirection(direction)
                end
                goto continue
            end
            if ast.kind[keyNode] == 'cat-string' and ast.data[keyNode] == key then
                visibility = index.nonPublic[entry]
            end
            local valueNode = ast.next[keyNode]
            fields[#fields+1] = {
                key = indexKey, direction = direction,
                value = valueNode or false,
                sources = { [declaration.uri] = { keyNode } },
            }
            if valueNode then
                optionalFields[valueNode] = mode == 'index-optional'
            end
        end
        ::continue::
    end
    local field, complete, found, exact, selected = ls.vm.findIndexField(ls.vm.createMultiIndexTable(fields), key)
    if not complete then
        return nil, false, nil, exact, fields, optionalFields
    end
    if found then
        local node = indexNode(field)
        return node, true, node and optionalFields[node], exact, fields, optionalFields, selected, visibility
    end
    return nil, true, nil, nil, fields, optionalFields
end

---@async
---@param vm VM
---@param target VM.ClassFieldTarget
---@param key VM.Value
---@param queryStatus? boolean
---@param options? VM.ClassFieldOptions
---@param inherited? table<VM.ClassFieldTarget, VM.IndexField[]>
---@return VM.Value? value
---@return boolean complete
---@return boolean found
---@return VM.ValuePack keys
local function declaredDynamicFields(vm, target, key, queryStatus, options, inherited)
    local declaration = target.declaration
    local ast = assert(vm.files[declaration.uri])
    local members = ls.vm.createUnion()
    local found = false
    local keys = { n = 0 }
    ---@async
    ---@param fieldKey? VM.Value
    ---@param value? VM.Value
    ---@param optional? boolean
    ---@param node? integer|false
    ---@param direction? string
    ---@return boolean
    local function add(fieldKey, value, optional, node, direction)
        local matched = matchesDynamicField(key, fieldKey)
        if matched then
            local remember = inherited and isDynamicFieldKey(fieldKey)
            if inherited and remember then
                local parent = target.parent
                while parent do
                    local indexes = inherited[parent]
                    if indexes then
                        for _, index in ipairs(indexes) do
                            if (direction or index.direction) and ls.vm.sameTypeMember(fieldKey, index.key) then
                                return true
                            end
                        end
                    end
                    parent = parent.parent
                end
            end
            if direction and direction ~= 'narrow' then
                if options?.onDirection and ls.vm.isSubtype(key, fieldKey) then
                    options.onDirection(direction)
                end
                if not acceptsDirection(direction, options) then return true end
            end
            if inherited and remember then
                local indexes = inherited[target] or {}
                indexes[#indexes+1] = { key = fieldKey, direction = direction }
                inherited[target] = indexes
            end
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
        local index = fieldIndex(ast, declaration.node, nil, vm.memberPermissions[declaration.uri])
        for _, entry in ipairs(index.all) do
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
            local optional = mode == 'optional' or mode == 'index-optional'
            if not complete or not add(fieldKey, nil, optional, ast.next[keyNode] or false, index.directions[entry]) then
                return nil, false, false, keys
            end
        end
    end
    return members:result(), true, found, keys
end

---@async
---@param vm VM
---@param uri? Uri
---@param value? VM.Value
---@param inherited? boolean
---@return VM.TypeDeclaration[]?
local function basicTypeClasses(vm, uri, value, inherited)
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
    local declarations, isClass = vm:getTypeDeclarations(uri, name)
    if isClass then
        return declarations
    end
    if inherited then return {} end
end

---@async
---@param vm VM
---@param declaration VM.TypeDeclaration
---@param value? VM.Value
---@return VM.TypeDeclaration[]?
local function inheritedClasses(vm, declaration, value)
    local abstract = ls.vm.asType(value)
    local bases = abstract?.classes or basicTypeClasses(vm, declaration.uri, value, true)
    if bases?[1] and declaration.viewUri and not abstract?.arguments then
        return vm:getBoundClasses(declaration.viewUri, bases[1].uri, bases[1].node)
    end
    return bases
end

---@param vm VM
---@param classes VM.TypeDeclaration[]
---@param key? VM.Value
---@return VM.TypeDeclaration[]
local function withFactoryFields(vm, classes, key)
    local expanded
    for _, class in ipairs(classes) do
        local factory = class.factory
        if factory then
            local index = fieldIndex(assert(vm.files[factory.uri]), factory.node)
            if index.hasIndex or type(key) ~= 'string' or index.named[key] then
                expanded = expanded or table.move(classes, 1, #classes, 1, {})
                expanded[#expanded+1] = factory
            end
        end
    end
    return expanded or classes
end

--- 列出类声明链上的具名记录字段，按声明顺序去重。
---@alias VM.ClassViewWrites 'methods' | 'inherited-methods' | 'global-and-methods' | 'all'

---@param vm VM
---@param source Uri
---@param node integer
---@param mode VM.ClassViewWrites
---@return LuaParser.Visibility?
local function classViewWriteVisibility(vm, source, node, mode)
    local graph = assert(vm:getBindings(source))
    local visibility = vm.memberPermissions[source]?[node] or graph.fieldWritesByNode[node]?.methodVisibility
    if visibility then
        return visibility
    end
    if mode == 'all' then
        return 'public'
    end
    if mode == 'global-and-methods' and graph.globalFieldWritesByNode?[node] then
        return 'public'
    end
end

---@async
---@param vm VM
---@param classes VM.TypeDeclaration[]
---@param arguments? VM.ValuePack
---@param recordsOnly? boolean
---@param aliasVisits? table<Uri, table<integer, true?>>
---@param includeWrites? VM.ClassViewWrites
---@param hideInheritedPrivate? boolean
---@param plan? VM.ClassCompletionPlan
---@return string[]?
---@return table<string, VM.TypeDeclaration>? writeOwners 简单合并类中首个贡献写入的声明
---@return number[]? numericKeys 固定数字键仅供结构比较使用
local function classFieldNames(vm, classes, arguments, recordsOnly, aliasVisits, includeWrites, hideInheritedPrivate, plan)
    local names, seen, visited, active = {}, {}, {}, {}
    local numericKeys
    -- 无继承、索引签名和泛型实参时，写入的枚举顺序与字段查询顺序一致。
    local writeOwners = includeWrites == 'all' and not arguments and #classes > 1 and {} or nil
    ---@async
    ---@param declarations VM.TypeDeclaration[]
    ---@param args? VM.ValuePack
    ---@param inherited? boolean
    ---@return boolean
    local function enqueue(declarations, args, inherited)
        local hidePrivate = hideInheritedPrivate and inherited
        for _, declaration in ipairs(withFactoryFields(vm, declarations)) do
            local args = declaration.instanceArguments or args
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
                    bindings = annotation.classBindings(vm, declaration, args)
                    if not bindings then
                        return false
                    end
                end
                for _, entry in ipairs(fieldEntries(ast, declaration.node, hidePrivate, vm.memberPermissions[declaration.uri])) do
                    local mode = ast.data[entry]
                    local keyNode = ast.first[entry]
                    if mode == 'index' or mode == 'index-optional' then
                        writeOwners = nil
                        if plan then plan.hasIndex = true end
                        if plan and ast.kind[keyNode] == 'cat-string' then
                            local name = ast.data[keyNode]
                            if name and not seen[name] then
                                seen[name] = true
                                names[#names+1] = name
                            end
                        elseif recordsOnly then
                            if not keyNode then
                                return false
                            end
                            local name, complete = ls.vm.evaluateType(vm, declaration.uri, keyNode, nil, bindings)
                            if not complete or type(name) ~= 'string' and type(name) ~= 'number' then
                                return false
                            end
                            if not seen[name] then
                                seen[name] = true
                                if type(name) == 'number' then
                                    numericKeys = numericKeys or {}
                                    numericKeys[#numericKeys+1] = name
                                else
                                    names[#names+1] = name
                                end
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
                if includeWrites and not recordsOnly and (declaration.binding or ast.kind[declaration.node] == 'class') then
                    local writeNames = {}
                    local prefix = 'field-write:'
                    local matches = plan?.writes?[declaration]
                    local index = plan?.name and { [prefix .. plan.name] = true }
                               or matches or vm:getLocalClassDeclarations(declaration)
                    if not index and (includeWrites == 'all' or not declaration.binding) then
                        matches = vm:getClassCompletionWrites(declaration, seen, includeWrites == 'global-and-methods', plan?.prefix)
                    end
                    index = index or matches or vm.declarations
                    local head = plan?.prefix and prefix .. plan.prefix or prefix
                    for key in pairs(index) do
                        if key:sub(1, #head) == head then
                            local name = key:sub(#prefix + 1)
                            if not seen[name] then
                                local writes = matches?[key]
                                            or vm:getClassFieldWrites(declaration, name, includeWrites == 'global-and-methods')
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
                                    if writeOwners then
                                        writeOwners[name] = declaration
                                    end
                                    seen[name] = true
                                    writeNames[#writeNames+1] = name
                                end
                            end
                        end
                    end
                    if includeWrites == 'all' then
                        for name in pairs(initializer.fields(vm, declaration) or {}) do
                            if type(name) == 'string' and not seen[name] then
                                seen[name] = true
                                writeNames[#writeNames+1] = name
                            end
                        end
                    end
                    table.sort(writeNames)
                    for _, name in ipairs(writeNames) do
                        names[#names+1] = name
                    end
                end
                if ast.kind[declaration.node] ~= 'cat-table' then
                    local baseAst, base, source = annotation.classBody(vm, declaration)
                    if base then
                        writeOwners = nil
                    end
                    while base do
                        local kind = baseAst.kind[base]
                        if kind == 'cat-name' or kind == 'cat-generic' then
                            local value, complete = ls.vm.evaluateClassBase(vm, declaration, source, base, aliasVisits, bindings)
                            if complete then
                                value, complete = ls.vm.expandAliases(value, aliasVisits)
                            end
                            if not complete then
                                if plan then goto nextBase end
                                return false
                            end
                            local abstract = ls.vm.asType(value)
                            if recordsOnly and abstract and (abstract.indexer or abstract.indexers or abstract.array or abstract.tuple) then
                                return false
                            end
                            local baseClasses = inheritedClasses(vm, declaration, value)
                            local baseFields = abstract?.fields
                            if baseClasses then
                                if not enqueue(baseClasses, abstract?.arguments, true) then
                                    return false
                                end
                            elseif abstract?.array then
                                if plan then plan.hasIndex = true end
                            elseif baseFields then
                                for _, field in ipairs(baseFields) do
                                    if field.name and not seen[field.name] then
                                        seen[field.name] = true
                                        names[#names+1] = field.name
                                    end
                                end
                            elseif not plan then
                                return false
                            end
                            if plan and abstract and (abstract.indexer or abstract.indexers) then
                                plan.hasIndex = true
                                for _, field in ipairs(fieldKey.stringIndexes(abstract) or {}) do
                                    if not seen[field.name] then
                                        seen[field.name] = true
                                        names[#names+1] = field.name
                                    end
                                end
                            end
                        elseif kind == 'cat-array' then
                            if recordsOnly then return false end
                            if plan then plan.hasIndex = true end
                        elseif kind == 'cat-table' then
                            if recordsOnly or plan then
                                if not enqueue({ { uri = source, node = base, filename = declaration.filename } }) then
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
                        ::nextBase::
                        base = baseAst.next[base]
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
    return names, writeOwners, numericKeys
end

---@async
---@param vm VM
---@param writes VM.Declarations
---@param readUri? Uri
---@param readNode? integer
---@return boolean
local function directMethods(vm, writes, readUri, readNode)
    for source, nodes in pairs(writes) do
        local graph = vm:getBindings(source)
        for _, node in ipairs(nodes) do
            local write = graph?.fieldWritesByNode[node]
            if not write?.methodVisibility or write.conditional or write.loop or write.scope ~= vm.files[source]?.root then
                return false
            end
            if source == readUri and readNode and graph?.fieldReadScopes[readNode] == write.scope
            and write.finish > guide.getRange(assert(vm.files[source]), readNode) then
                return false
            end
        end
    end
    return true
end

---@async
---@param vm VM
---@param writes VM.Declarations
---@return boolean
local function plainMethod(vm, writes)
    local source, nodes = next(writes)
    if not source or not nodes or nodes[2] or next(writes, source) then return false end
    local graph = assert(vm:getBindings(source))
    local target = nodes[1]
    local node = graph.fieldWritesByNode[target]?.initializer
    if type(node) ~= 'number' then return false end
    local site = graph.callbackContexts[node]
    if site and (site.source ~= 'field' or site.node ~= target or site.path) then return false end
    return not graph.classTypes[target]
       and not graph.declaredTypes[target]
       and not graph.signatures[node]
       and not graph.metaOverloads?[node]
       and directMethods(vm, writes)
end

---@class VM.ClassCompletionPlan
---@field hasIndex? boolean
---@field writes? VM.ClassWriteIndex
---@field direct? table<string, VM.Declarations|false> # 首组声明独占的字段写入，多个声明贡献时为 false
---@field name? string
---@field prefix? string
---@field preview? boolean
---@field targets? (VM.ClassFieldTarget|false)[]
---@field declared? table<string, true>

---@param vm VM
---@param plan VM.ClassCompletionPlan
---@param targets (VM.ClassFieldTarget|false)[]
---@param key string
local function cacheWriteTargets(vm, plan, targets, key)
    local declared = {}
    for _, target in ipairs(targets) do
        if not target or target.injectedOwner then return end
        local declaration = target.declaration
        local ast = vm.files[declaration.uri]
        if not ast then return end
        local index = fieldIndex(ast, declaration.node)
        for name in pairs(index.named) do declared[name] = true end
        local factory = declaration.factory
        if factory then
            local factoryAst = vm.files[factory.uri]
            if not factoryAst then return end
            local extra = fieldIndex(factoryAst, factory.node)
            if extra.hasIndex or extra.named[key] then return end
            for name in pairs(extra.named) do declared[name] = true end
        end
    end
    plan.targets = targets
    plan.declared = declared
    if not plan.preview or not plan.writes then return end
    ---@type table<string, VM.Declarations|false>
    local direct = {}
    for _, target in ipairs(targets) do
        if not target or target.group ~= 1 then break end
        local byKey = plan.writes[target.declaration]
        if not byKey or target.bindings then return end
        for key, writes in pairs(byKey) do
            direct[key] = direct[key] == nil and writes or false
        end
    end
    plan.direct = direct
end

---@alias VM.ClassFieldSource 'declarations'|'writes'|'annotations'|'initialization'
---@alias VM.ClassFieldView {
---    name: string,
---    value?: VM.Value,
---    view?: string,
---    owner?: VM.TypeDeclaration,
---    source?: Uri,
---    node?: integer,
---    writeNode?: integer,
---}
---@alias VM.ClassFieldOptions {
---    documentation?: VM.ClassFieldView,
---    requireCoverage?: boolean,
---    onBroadIndex?: fun(),
---    completion?: VM.ClassCompletionPlan,
---    previewMethods?: boolean,
---    writing?: boolean,
---    prototype?: boolean,
---    globalClass?: integer,
---    onDirection?: fun(direction: string),
---    onRequired?: fun(),
---    source?: VM.ClassFieldSource,
---    onDefinitions?: fun(locations: VM.Declarations),
---    aliasVisits?: table<Uri, table<integer, true?>>,
---    onOptional?: fun(optional: boolean),
---    hideInheritedPrivate?: boolean,
---    hideNonPublic?: boolean,
---    canAccess?: fun(owner: VM.TypeDeclaration, source: Uri, visibility: LuaParser.Visibility): boolean,
---    viewWrites?: VM.ClassViewWrites,
---    onMethodConflict?: fun(),
---}

---@async
---@param vm VM
---@param classes VM.TypeDeclaration[]
---@param key? VM.Value
---@param queryStatus? boolean
---@param arguments? VM.ValuePack
---@param options? VM.ClassFieldOptions
---@param readUri? Uri
---@param readNode? integer
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
---@return true? hidden
local function evaluateClassField(vm, classes, key, queryStatus, arguments, options, readUri, readNode)
    local declaredOnly = options?.source == 'declarations'
    local writesOnly = options?.source == 'writes'
    local onDefinitions = options?.onDefinitions
    local navigate = queryStatus and declaredOnly and onDefinitions and not options?.writing
    local aliasVisits = options?.aliasVisits
    local onOptional = options?.onOptional
    local hideInheritedPrivate = options?.hideInheritedPrivate
    local hideNonPublic = options?.hideNonPublic
    local canAccess = options?.canAccess
    local viewWrites = options?.viewWrites
    local union = ls.vm.asUnion(key)
    if union then
        local members = ls.vm.createUnion()
        local status
        for _, member in union:each() do
            local value, complete, memberStatus = evaluateClassField(
                vm, classes, member, queryStatus, arguments, options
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
    ---@type VM.ValuePack|false?
    local array
    ---@param declarations VM.TypeDeclaration[]
    ---@param args? VM.ValuePack
    ---@param parent? VM.ClassFieldTarget
    ---@param baseType? VM.Type
    local function enqueue(declarations, args, parent, baseType)
        local group = #queue + 1
        for _, declaration in ipairs(withFactoryFields(vm, declarations, key)) do
            local args = declaration.instanceArguments or args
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
            if declaration.factoryGeneric then
                local owner = declarations[1]
                local name = assert(vm.files[owner.uri]).data[owner.node]
                local instance = ls.vm.createType(name, declarations)
                instance.owner = vm
                instance.generation = vm.valueGeneration
                instance.arguments = args
                bindings = { [declaration.factoryGeneric] = { instance, n = 1 } }
            elseif ast.kind[declaration.node] == 'cat-table' then
                bindings = parent?.bindings
            elseif args then
                bindings = annotation.classBindings(vm, declaration, args)
                if not bindings then
                    queue[#queue+1] = false
                    goto continue
                end
            end
            local nodes = visited[declaration.uri] or {}
            visited[declaration.uri] = nodes
            local instances = nodes[declaration.node] or {}
            nodes[declaration.node] = instances
            if not args then
                if instances.plain then goto continue end
                instances.plain = true
            else
                local instance = ls.vm.createType('class', { declaration })
                instance.arguments = args
                for _, other in ipairs(instances) do
                    if ls.vm.sameTypeMember(instance, other) then goto continue end
                end
                instances[#instances+1] = instance
            end
            local injectedOwner
            if ast.kind[declaration.node] == 'cat-declareclass' then
                for _, class in ipairs(declarations) do
                    if class.factory == declaration then
                        injectedOwner = class
                        break
                    end
                end
            end
            queue[#queue+1] = {
                declaration = declaration, arguments = args, bindings = bindings,
                parent = parent, injectedOwner = injectedOwner, group = group,
            }
            ::continue::
        end
        local first = queue[group]
        if first and baseType?.classes then first.baseType = baseType end
    end
    local completion = options?.completion
    local cached = not completion?.declared?[key] and completion?.targets or nil
    if cached then
        pendingIndexes = cached
    else
        enqueue(classes, arguments)
    end
    ---@type VM.FieldOverloads?
    local methods
    for index, item in ipairs(queue) do
        local target = item
        if target and target.baseType and index < #queue then
            target = classOrder.nextGroup(queue, index, target)
        end
        if not target then
            unresolvedBase = true
            pendingIndexes[#pendingIndexes+1] = false
        else
            if methods and (methods.groups[target.group] == false or methods.groups[target.parent?.group] == false) then
                goto continue
            end
            local declaration = target.declaration
            local source = declaration.uri
            local ast = assert(vm.files[source])
            local field, optional, nameNode, overloads, nonPublic, accessor, mode
            local overloadNames = navigate and {} or nil
            local baseAst, base, baseSource = ast, nil, source
            if not target.shape and (declaration.defaultBase or ast.kind[declaration.node] == 'class') then
                baseAst, base, baseSource = annotation.classBody(vm, declaration)
            end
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
                    field, optional, nameNode, overloads, nonPublic, accessor, mode = declaredField(
                        ast, declaration.node, key, hideInheritedPrivate and target.parent ~= nil,
                        methods ~= nil or hideNonPublic or canAccess ~= nil,
                        not methods and options or nil, vm.memberPermissions[source], overloadNames
                    )
                end
            end
            if not writesOnly and (field ~= nil or shapeField) then
                if methods then
                    if not target.group then goto bases end
                    local priority = methods.groups[target.group]
                    if priority and (priority ~= (declaration.priority or 0) or nonPublic or accessor) then
                        goto bases
                    end
                    if nonPublic or accessor then
                        methods.groups[target.group] = false
                        goto continue
                    end
                elseif unresolvedBase and (not queryStatus or onDefinitions) then
                    return nil, false, 'unknown'
                end
                if nonPublic and (not canAccess or not canAccess(target.injectedOwner or declaration, source, nonPublic)) then
                    return nil, false, 'found', true
                end
                local locations
                if onDefinitions and (not methods or navigate) then
                    if nameNode then
                        local names = overloadNames and #overloadNames > 0 and overloadNames or { nameNode }
                        locations = { [source] = names }
                    else
                        locations = ls.vm.fieldSources(shapeField)
                    end
                    if locations and not methods then onDefinitions(locations) end
                end
                if queryStatus and (not navigate or not methods and not base and #queue == 1) then
                    return nil, false, 'found'
                end
                local value, complete
                if shapeField then
                    value, complete = shapeField.value, true
                    optional = shapeField.optional
                elseif overloads then
                    value, complete = fieldOverload.evaluate(vm, classes, arguments, target, overloads, aliasVisits)
                else
                    value, complete = ls.vm.evaluateType(vm, source, field, aliasVisits, target.bindings)
                end
                local doc = options?.documentation
                if doc and nameNode and not methods then
                    doc.owner = target.injectedOwner or declaration
                    if not overloads or #overloads == 1 then
                        doc.source, doc.node = source, nameNode
                    end
                end
                if not options?.writing and not accessor and (methods or base or #queue > 1) then
                    if complete and not methods and target.parent and not onOptional and type(key) == 'string'
                    and (optional or ls.vm.asUnion(value)) then
                        local present, matches = ls.vm.filterNil(value, false)
                        if matches and ls.vm.isFunctionSignature(present) and fieldOverload.implemented(vm, target, key) then
                            value, optional = present, false
                        end
                    end
                    local collected = complete and fieldOverload.collect(methods, target, value, optional, aliasVisits)
                    if collected then
                        if doc and methods then
                            doc.owner, doc.source, doc.node = nil, nil, nil
                        end
                        if methods and locations then onDefinitions?(locations) end
                        methods = collected
                        goto bases
                    end
                    if methods then
                        local group = assert(target.group)
                        if methods.groups[group] then goto bases end
                        methods.groups[group] = false
                        goto continue
                    end
                end
                if not optional then options?.onRequired?() end
                if onOptional then
                    onOptional(optional == true)
                elseif complete and optional then
                    local members = ls.vm.createUnion()
                    members:add(value)
                    members:add(nil)
                    value = members:result()
                end
                if  complete and nameNode and readUri and readNode and type(key) == 'string' and not options?.writing
                and (not mode or mode == 'narrow') and not options?.prototype then
                    value = narrow.read(vm, readUri, readNode, key, value, mode == 'narrow')
                end
                return value, complete, 'found'
            end
            ::bases::
            while base do
                local kind = baseAst.kind[base]
                if kind == 'cat-name' or kind == 'cat-generic' or kind == 'cat-array' then
                    local value, complete = ls.vm.evaluateClassBase(vm, declaration, baseSource, base, aliasVisits, target.bindings)
                    if complete then
                        value, complete = ls.vm.expandAliases(value, aliasVisits)
                    end
                    if not complete then
                        queue[#queue+1] = false
                    else
                        local abstract = ls.vm.asType(value)
                        local bases = inheritedClasses(vm, declaration, value)
                        if bases then
                            enqueue(bases, abstract?.arguments, target, abstract)
                        elseif abstract?.array then
                            if array == nil then
                                array = abstract.array
                            elseif array and not ls.vm.sameTypeMember(array[1], abstract.array[1]) then
                                array = false
                            end
                        elseif abstract and (abstract.fields or abstract.indexer or abstract.indexers) then
                            queue[#queue+1] = {
                                declaration = { uri = baseSource, node = base, filename = declaration.filename },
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
                base = baseAst.next[base]
            end
        end
        ::continue::
    end
    if methods then
        local result = methods.merged and ls.vm.createOverloadSet(methods.signatures) or methods.first
        if onOptional then
            onOptional(methods.optional == true)
        elseif methods.optional then
            local members = ls.vm.createUnion()
            members:add(result)
            members:add(nil)
            return members:result(), true, 'found'
        end
        return result, true, 'found'
    end
    ---@async
    ---@param beforeIndex? boolean 在宽泛索引前只查明确的方法定义
    ---@return VM.Value? value
    ---@return boolean complete
    ---@return VM.FieldStatus status
    ---@return true? hidden
    local function findWrites(beforeIndex)
        if dynamicKey then return nil, false, writesOnly and 'unknown' or 'missing' end
        ---@cast key VM.FlowKey
        local candidates = pendingIndexes
        if unresolvedBase then
            if declaredOnly or type(key) ~= 'string' or options?.source == 'annotations'
            or options?.source == 'initialization' then
                return nil, false, 'unknown'
            end
            candidates = {}
            for _, target in ipairs(pendingIndexes) do
                if target and not target.parent then candidates[#candidates+1] = target end
            end
        elseif not beforeIndex and not writesOnly then
            local value, complete, status = classTable.lookup(vm, pendingIndexes, key, queryStatus, onDefinitions, true)
            if status == 'found' then return value, complete, status end
        end
        if declaredOnly and not beforeIndex then return nil, false, 'missing' end
        local selected, selectedWrites
        local annotated = false
        local owner, prior, offset
        if (options?.prototype or options?.globalClass) and not options?.writing and readUri and readNode then
            owner, prior, offset = initializer.prototypeRead(vm, candidates, readUri, readNode, key, options?.globalClass)
        end
        local targets = owner and prior and { owner } or candidates
        local indexed = type(key) == 'string' and completion?.writes or nil
        local writeKey = indexed and fieldKey.writeIndex(key)
        local navigating = queryStatus and onDefinitions and (viewWrites == 'methods' or viewWrites == 'inherited-methods')
        local initializers = (not viewWrites or viewWrites == 'all')
                         and options?.source ~= 'annotations' and options?.source ~= 'initialization'
        local inherited = initializers and not unresolvedBase and #targets > 1
        local occupied
        for _, target in ipairs(targets) do
            if target and (selected and target.group ~= selected.group or occupied and target.group ~= occupied) then break end
            local literal
            if target and navigating and type(key) == 'string' then
                local owner = target.declaration
                local field = initializer.fields(vm, owner)?[key]
                if field and fieldKey.functionKey(vm.files[owner.uri], field) then literal = field end
                local hides = hidesInheritedMethod(vm, target, key)
                if hides or field then occupied = target.group end
                if hides or field and not literal then options?.onMethodConflict?() end
            elseif inherited and target and not occupied and initializer.fields(vm, target.declaration)?[key] then
                occupied = target.group
            end
            local declaration = target and (viewWrites ~= 'inherited-methods' or target.parent) and target.declaration
            if target and declaration and (declaration.binding or vm.files[declaration.uri]?.kind[declaration.node] == 'class') then
                local byKey = indexed?[declaration]
                local writes
                if byKey then
                    writes = byKey[writeKey]
                else
                    writes = vm:getClassFieldWrites(declaration, key, viewWrites == 'global-and-methods', options?.prototype)
                end
                if writes and target == owner and offset then
                    local uri = declaration.uri
                    local ast = assert(vm.files[uri])
                    local graph = assert(vm:getBindings(uri))
                    local visible = {}
                    for _, node in ipairs(writes[uri] or {}) do
                        local write = graph.fieldWritesByNode[node]
                        if node == prior or not prior and (write.scope ~= ast.root or write.finish <= offset) then
                            visible[#visible+1] = node
                        end
                    end
                    writes = #visible > 0 and { [uri] = visible } or nil
                end
                if (unresolvedBase or beforeIndex) and writes
                and not directMethods(vm, writes, declaredOnly and readUri or nil, readNode) then
                    return nil, false, 'unknown'
                end
                if navigating and writes then occupied = target.group end
                if writes and viewWrites then
                    local visible = {}
                    local hidden = false
                    for source, nodes in pairs(writes) do
                        for _, node in ipairs(nodes) do
                            local visibility = classViewWriteVisibility(vm, source, node, viewWrites)
                            if not visibility and navigating then
                                local ast = assert(vm.files[source])
                                local write = vm:getBindings(source)?.fieldWritesByNode[node]
                                if write and write.scope == ast.root and not write.conditional and not write.loop
                                and ast.kind[write.initializer] == 'function' then
                                    visibility = 'public'
                                else
                                    options?.onMethodConflict?()
                                end
                            end
                            if visibility then
                                if visibility ~= 'public' and (hideNonPublic or canAccess and not canAccess(declaration, source, visibility)) then
                                    hidden = true
                                elseif not (hideInheritedPrivate and target.parent and (visibility == 'private' or visibility == 'private,package')) then
                                    visible[source] = visible[source] or {}
                                    visible[source][#visible[source]+1] = node
                                end
                            end
                        end
                    end
                    if not next(visible) and hidden and not selected then
                        return nil, false, 'found', true
                    end
                    writes = next(visible) and visible or nil
                end
                if literal then
                    writes = ls.vm.mergeFieldSources(writes, { [declaration.uri] = { literal } })
                end
                if writes and navigating then
                    if options?.onMethodConflict and type(key) == 'string' and initializer.methodConflict(vm, declaration, key) then
                        options.onMethodConflict()
                    end
                    if not selected then
                        selected, selectedWrites = target, writes
                    else
                        local first = selected.declaration
                        if (first.priority or 0) == (declaration.priority or 0)
                        and vm.files[first.uri].data[first.node] == vm.files[declaration.uri].data[declaration.node] then
                            selectedWrites = ls.vm.mergeFieldSources(selectedWrites, writes)
                        end
                    end
                elseif writes then
                    if queryStatus then
                        selected, selectedWrites = target, writes
                        break
                    end
                    for source, nodes in pairs(writes) do
                        local graph = vm:getBindings(source)
                        for _, node in ipairs(nodes) do
                            if graph?.fieldWritesByNode[node]?.declaredType then
                                annotated = true
                                break
                            end
                        end
                        if annotated then break end
                    end
                    if annotated or not selected and options?.source ~= 'annotations' then
                        selected, selectedWrites = target, writes
                    end
                    if annotated then break end
                end
            end
        end
        if selected and selectedWrites then
            if declaredOnly then return nil, false, 'missing' end
            local doc = options?.documentation
            if doc then
                doc.owner = selected.injectedOwner or selected.declaration
                local source, nodes = next(selectedWrites)
                if source and #nodes == 1 and not next(selectedWrites, source) then
                    doc.source, doc.node = source, fieldKey.writeName(vm.files[source], nodes[1])
                    doc.writeNode = nodes[1]
                end
            end
            if onDefinitions then
                local locations = {}
                for source, nodes in pairs(selectedWrites) do
                    local ast = assert(vm.files[source])
                    local names = {}
                    for index, node in ipairs(nodes) do
                        names[index] = fieldKey.writeName(ast, node)
                    end
                    locations[source] = names
                end
                onDefinitions(locations)
            end
            if queryStatus then
                return nil, false, 'found'
            end
            if options?.previewMethods and not annotated and not selected.bindings and plainMethod(vm, selectedWrites) then
                return ls.vm.typeValue('function'), true, 'found'
            end
            if completion?.preview and not annotated and not selected.bindings then
                local signature = ls.vm.completionSignature(vm, selectedWrites)
                if signature then return signature, true, 'found' end
            end
            local defaultWrite, default
            local initialization = options?.source == 'initialization'
            if not annotated and (initialization or readUri and readNode and not options?.writing and not options?.prototype) then
                defaultWrite = initializer.prototypeWrite(vm, selected.declaration, selectedWrites)
                if initialization then
                    if defaultWrite then
                        local value, known = vm:evaluateFieldWrite(selected.declaration.uri, defaultWrite.target, selected.bindings)
                        if known and initializer.hasDefault(value) then return value, true, 'found' end
                    end
                    return nil, false, 'missing'
                end
            end
            local inferred = ls.vm.createUnion()
            for source, nodes in pairs(selectedWrites) do
                local graph = assert(vm:getBindings(source))
                local ast = assert(vm.files[source])
                local seenGroups
                for _, node in ipairs(nodes) do
                    local write = graph.fieldWritesByNode[node]
                    local declared = write?.declaredType
                    local class = graph.classTypes[node]
                    local value, resolved
                    if annotated and not declared then goto continue end
                    if not annotated and write and ast.kind[write.initializer] == 'nil' then goto continue end
                    local group = graph.metaOverloads?[write?.initializer]
                    if group then
                        if seenGroups?[group] then goto continue end
                        seenGroups = seenGroups or {}
                        seenGroups[group] = true
                    end
                    if class then
                        value, resolved = ls.vm.evaluateNamedType(vm, source, ast.data[class])
                    elseif declared and not group then
                        value, resolved = ls.vm.evaluateType(vm, source, declared, nil, selected.bindings)
                    else
                        value, resolved = vm:evaluateFieldWrite(source, node, selected.bindings)
                        if resolved and write then
                            local read = source == readUri and readNode or nil
                            value = initializer.inferredWrite(ast, graph, write, value, read)
                            value, resolved = classTable.external(vm, source, ast, graph, write, value, read)
                        end
                    end
                    if not resolved then
                        return nil, false, 'found'
                    end
                    if defaultWrite and write == defaultWrite then default = value end
                    inferred:add(value)
                    ::continue::
                end
            end
            if inferred.n == 0 and not annotated then
                return initializer.readPlaceholder(vm, selectedWrites, key, readUri, readNode), true, 'found'
            end
            if inferred.n > 0 then
                local value = inferred:result()
                if not annotated and readUri and readNode and not options?.writing then
                    if not options?.prototype and value and ls.vm.asType(value)?.type == 'any'
                    and not valueCache.diagnostic(vm) then
                        value = ls.vm.speculateFieldSource(vm, selectedWrites, readUri, readNode, value)
                    end
                    value = initializer.applyClear(vm, readUri, readNode, key, value, default)
                end
                return value, true, 'found'
            end
        end
        if unresolvedBase or beforeIndex then return nil, false, 'unknown' end
        if initializers then
            return classTable.lookup(vm, pendingIndexes, key, queryStatus, onDefinitions, false, readUri, readNode)
        end
        return nil, false, 'missing'
    end
    if writesOnly or cached then
        return findWrites()
    end
    if not dynamicKey and not unresolvedBase then
        local hasIndex = array ~= nil and type(key) == 'number'
        for _, target in ipairs(pendingIndexes) do
            if not target then return findWrites() end
            local declaration = target.declaration
            if target.shape or fieldIndex(assert(vm.files[declaration.uri]), declaration.node).hasIndex then
                hasIndex = true
                break
            end
        end
        if not hasIndex then
            if completion and not completion.targets and #pendingIndexes > 1 and type(key) == 'string' then
                cacheWriteTargets(vm, completion, pendingIndexes, key)
            end
            return findWrites()
        end
    end
    local inherited = dynamicKey and #pendingIndexes > 1 and {} or nil
    local dynamicValues = ls.vm.createUnion()
    local dynamicKeys = { n = 0 }
    local dynamicFound = false
    local covered = not options?.requireCoverage
    ---@type VM.IndexField[]
    local indexFields = {}
    ---@type table<VM.IndexField, { target: VM.ClassFieldTarget, rank: integer, optional?: boolean }>
    local indexOwners = {}
    for rank, target in ipairs(pendingIndexes) do
        if not target then
            return findWrites()
        end
        local declaration = target.declaration
        if dynamicKey then
            assert(key ~= nil)
            local value, complete, found, keys = declaredDynamicFields(vm, target, key, queryStatus, options, inherited)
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
                    if not covered and ls.vm.isSubtype(key, keys[index]) then covered = true end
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
                        optional = target.shape.indexerOptional,
                    } }
                end
                field, complete, found, exact, selected = ls.vm.findIndexField(ls.vm.createMultiIndexTable(fields), key)
                optional = selected?.optional
                optionalFields = {}
            else
                local permission
                field, complete, optional, exact, fields, optionalFields, selected, permission = declaredIndex(vm, target, key, options)
                if permission and (hideNonPublic
                or canAccess and not canAccess(target.injectedOwner or declaration, declaration.uri, permission)) then
                    return nil, false, 'found', true
                end
                found = field ~= nil
            end
            if not complete and exact ~= false then
                return nil, false, 'unknown'
            end
            if found and exact then
                if selected?.direction then options?.onDirection?(selected.direction) end
                local sources = onDefinitions and ls.vm.fieldSources(selected)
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
                    value, resolved = ls.vm.evaluateType(vm, declaration.uri, indexNode(field), nil, target.bindings)
                end
                if onOptional then
                    onOptional(optional == true)
                elseif resolved and optional then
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
    if dynamicKey and array ~= nil and fieldKey.arrayIndex(key) then
        local integer = ls.vm.typeValue('integer')
        local indexed = false
        for i = 1, dynamicKeys.n do
            if ls.vm.isSubtype(integer, dynamicKeys[i]) then
                indexed = true
                break
            end
        end
        if not indexed then
            if not array then return nil, false, 'unknown' end
            if options?.writing then
                if dynamicFound or not fieldKey.arrayIndex(key, true) then return nil, false, 'unknown' end
                options.onDirection?('element')
            end
            dynamicFound, covered = true, true
            if not queryStatus then dynamicValues:add(array[1]) end
        end
    end
    if dynamicFound and covered then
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
        if not found and array ~= nil and type(key) == 'number' then
            local value, ready, status = findWrites()
            if status ~= 'missing' then return value, ready, status end
            if not fieldKey.arrayIndex(key) then
                if options?.writing then return nil, false, 'unknown' end
                return nil, not queryStatus, 'missing'
            end
            if not array then return nil, false, 'unknown' end
            if options?.writing then options.onDirection?('element') end
            return array[1], not queryStatus, 'found'
        end
        if not found then return findWrites() end
        if type(key) == 'string' and not options?.writing
        and options?.source ~= 'annotations' and options?.source ~= 'initialization' then
            local value, resolved, status, hidden = findWrites(true)
            if status ~= 'unknown' then return value, resolved, status, hidden end
        end

        if not unresolvedBase then options?.onBroadIndex?() end
        if selected?.direction then options?.onDirection?(selected.direction) end
        local sources = onDefinitions and ls.vm.fieldSources(selected)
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
            value, resolved = ls.vm.evaluateType(vm, owner.target.declaration.uri, indexNode(field), nil, owner.target.bindings)
        end
        if onOptional then
            onOptional(owner.optional == true)
        elseif resolved and owner.optional then
            local members = ls.vm.createUnion()
            members:add(value)
            members:add(nil)
            value = members:result()
        end
        return value, resolved, 'found'
    end
    return nil, false, unresolvedBase and 'unknown' or 'missing'
end

---@param instance? VM.Type
---@return table<string, VM.RecordField>?
local function instanceOverrides(instance)
    if not instance then return nil end
    local fields = instance.refinement?.fields or instance.original?.fields
    if not fields or #fields == 0 then return nil end
    local own = {}
    for _, field in ipairs(fields) do
        if type(field.name) == 'string' then own[field.name] = field end
    end
    for _, field in ipairs(instance.fields or {}) do
        if own[field.name] then own[field.name] = field end
    end
    return own
end

---@param vm VM
---@param classes VM.TypeDeclaration[]
---@return table<string, true>
local function privateFieldNames(vm, classes)
    local names = {}
    for _, target in ipairs(withFactoryFields(vm, classes)) do
        local ast = vm.files[target.uri]
        if ast then
            local group = ast.annotationGroups[target.node]
            local annotation = ast.next[target.node]
            while group and annotation and ast.annotationGroups[annotation] == group do
                if ast.kind[annotation] == 'cat-field' then
                    local entry, permission = memberNames.field(ast, annotation)
                    permission = permission or vm.memberPermissions[target.uri]?[entry]
                    if permission == 'private' or permission == 'private,package' then
                        local key = entry and ast.first[entry]
                        if ast.kind[key] == 'cat-entry-name' and ast.data[key] then
                            names[ast.data[key]] = true
                        end
                    end
                end
                annotation = ast.next[annotation]
            end
        end
    end
    return names
end

---@async
---@param context VM.Evaluation
---@param classes VM.TypeDeclaration[]
---@param arguments? VM.ValuePack
---@param includeWrites? VM.ClassViewWrites
---@param classBinding? 'local'|'global'
---@param hideNonPublic? boolean
---@param instance? VM.Type
---@param viewer? { uri: Uri, hidden: table<string, true> }
---@param preview? { limit: integer, summary?: boolean }
---@param document? boolean
---@return VM.ClassFieldView[]?
local function getClassFieldValues(context, classes, arguments, includeWrites, classBinding, hideNonPublic, instance, viewer, preview, document)
    local vm = context.vm
    local inheritedView = classBinding == 'global'
    if classBinding == 'local' then
        for _, declaration in ipairs(classes) do
            local ast, base = annotation.classBody(vm, declaration)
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
    local limit = preview?.limit
    if limit and #names > limit then table.sort(names, ls.util.stringLess) end
    local views = {}
    local own = instanceOverrides(instance)
    local private = not inheritedView and privateFieldNames(vm, classes) or nil
    ---@type VM.ClassFieldOptions
    local options = {
        hideInheritedPrivate = inheritedView,
        hideNonPublic = hideNonPublic,
        viewWrites = includeWrites,
        completion = {},
        previewMethods = preview?.summary,
    }
    if viewer then
        local uri = viewer.uri
        options.canAccess = function (_, source, permission)
            return source == uri or permission ~= 'package'
        end
    end
    for _, name in ipairs(names) do
        local override
        if own then
            override, own[name] = own[name], nil
        end
        if private?[name] then
            goto NEXT_CLASS_FIELD_VIEW
        end
        local statusOnly = limit ~= nil and #views >= limit
        if document then options.documentation = { name = name } end
        local value, complete, status, hidden = evaluateClassField(vm, classes, name, statusOnly, arguments, options)
        if hidden or includeWrites and status == 'missing' then
            if hidden and viewer then viewer.hidden[name] = true end
            goto NEXT_CLASS_FIELD_VIEW
        end
        if override then
            value, complete = override.value, true
        end
        -- 已定位到的实例成员即使暂时无法求值，也不应丢掉其余可见成员。
        if not complete and includeWrites ~= 'global-and-methods'
        and not (includeWrites == 'all' and status == 'found') then
            return nil
        end
        local view = options.documentation or { name = name }
        view.value, view.view = value, not complete and 'any' or nil
        views[#views+1] = view
        ::NEXT_CLASS_FIELD_VIEW::
    end
    if own then
        for name, field in pairs(own) do
            views[#views+1] = { name = name, value = field.value }
        end
    end
    return views
end

--- 导出公开字段的值及本次查找选中的声明来源。
---@async
---@param vm VM
---@param classes VM.TypeDeclaration[]
---@return VM.ClassFieldView[]?
local function documentFields(vm, classes)
    return vm:withEvaluation(getClassFieldValues, classes, nil, 'global-and-methods', nil, true, nil, nil, nil, true)
end

--- 按悬浮上限读取实例字段，截断后的成员只查询可见性以保留计数。
---@async
---@param vm VM
---@param instance VM.Type
---@param limit integer
---@param summary? boolean # 首屏仅展示方法类型
---@return { name: string, value?: VM.Value, view?: string }[]?
local function previewInstance(vm, instance, limit, summary)
    if not instance.classes then return nil end
    local preview = { limit = limit, summary = summary }
    return vm:withEvaluation(getClassFieldValues, instance.classes, instance.arguments, 'all', nil, true, instance, nil, preview)
end

--- 记录字段的可选性单独保留，避免把可选标记直接并入字段值。
---@async
---@param vm VM
---@param classes VM.TypeDeclaration[]
---@param name string|number
---@param arguments? VM.ValuePack
---@param aliasVisits? table<Uri, table<integer, true?>>
---@param source? VM.ClassFieldSource
---@return VM.RecordField?
---@return VM.FieldStatus
---@param both? boolean
---@param prototype? boolean
---@param publicOnly? boolean
---@param completion? VM.ClassCompletionPlan
local function record(vm, classes, name, arguments, aliasVisits, source, both, prototype, publicOnly, completion)
    if completion?.direct and not completion.declared?[name] then
        local writes = completion.direct['field-write:' .. name]
        local signature = writes and ls.vm.completionSignature(vm, writes)
        if signature then
            local uri = assert(signature.uri)
            local ast = assert(vm.files[uri])
            local target = assert(signature.completionWrite)
            ---@type VM.Declarations
            local sources = { [uri] = { assert(ast.next[ast.first[target]]) } }
            return { name = name, value = signature, sources = sources }, 'found'
        end
    end
    local sources, optional, accessor, readonly
    local value, resolved, status, hidden = evaluateClassField(vm, classes, name, false, arguments, {
        completion = completion,
        prototype = prototype,
        hideNonPublic = publicOnly,
        viewWrites = publicOnly and 'all' or nil,
        onDirection = function (direction)
            if direction == 'readonly' then
                readonly = true
            else
                accessor = true
            end
        end,
        source = source,
        aliasVisits = aliasVisits,
        onDefinitions = function (locations)
            sources = locations
        end,
        onOptional = function (isOptional)
            optional = isOptional or nil
        end,
    })
    local field = { name = name, value = value, optional = optional, sources = sources }
    if accessor and both then
        local blocked
        local write, complete, writeStatus = evaluateClassField(vm, classes, name, false, arguments, {
            writing = true,
            source = 'declarations',
            hideNonPublic = publicOnly,
            aliasVisits = aliasVisits,
            onDirection = function (direction)
                if direction == 'readonly' then
                    blocked = true
                end
            end,
        })
        if complete and writeStatus == 'found' and not blocked then
            field.write = write
            if status == 'missing' or hidden then
                field.writeOnly = true
                field.value = write
                resolved = true
            end
        else
            field.readonly = true
        end
    end
    if not resolved then
        return nil, hidden and 'missing' or status
    end
    field.accessor = accessor
    field.readonly = field.readonly or readonly
    return field, status
end

---@async
---@param source VM.Type
---@param name string|number
---@param publicOnly boolean
---@return VM.RecordField?
---@return boolean complete
local function comparisonField(source, name, publicOnly)
    local owner = source.owner
    if not owner or owner.valueGeneration ~= source.generation or not source.classes then
        return nil, false
    end
    if source.refinement then
        for _, field in ipairs(source.refinement.fields or {}) do
            if field.name == name then return field, true end
        end
    end
    local field, status = record(owner, source.classes, name, source.arguments, nil, nil, true, nil, publicOnly)
    return field, field ~= nil or status == 'missing'
end

--- 为结构比较按名读取公开成员，包括由赋值推断的字段和方法。
---@async
---@param source VM.Type
---@param name string|number
---@return VM.RecordField?
---@return boolean complete
function ls.vm.getPublicRecordField(source, name)
    return comparisonField(source, name, true)
end

--- 为继承比较读取父类要求的同名实例字段，保留访问方向与非公开契约。
---@async
---@param source VM.Type
---@param name string|number
---@return VM.RecordField?
---@return boolean complete
function ls.vm.getInheritedRecordField(source, name)
    return comparisonField(source, name, false)
end

--- 读取覆盖全部整数键的类索引，包括同一声明中更具体的数字下标。
---@async
---@param class VM.Type
---@return VM.Value?
---@return boolean found
---@return VM.FieldStatus status
function ls.vm.classArrayElement(class)
    local vm = class.owner
    if not vm or vm.valueGeneration ~= class.generation or not class.classes then return nil, false, 'unknown' end
    local value, ready, status = evaluateClassField(vm, class.classes, ls.vm.typeValue('integer'), false, class.arguments, {
        source = 'declarations',
        requireCoverage = true,
    })
    return value, ready and status == 'found', status
end

--- 按类字段导航的可见性和继承顺序收集方法实现的名称位置。
---@async
---@param vm VM
---@param classes VM.TypeDeclaration[]
---@param key string
---@param arguments? VM.ValuePack
---@param prototype? boolean
---@param uri Uri
---@param node integer
---@param inherited? boolean
---@param verify? boolean
---@return VM.Declarations?
---@return boolean? ambiguous
local function methodSources(vm, classes, key, arguments, prototype, uri, node, inherited, verify)
    local methods, ambiguous
    evaluateClassField(vm, classes, key, true, arguments, {
        prototype = prototype,
        writing = vm:getBindings(uri)?.fieldWritesByNode[node] ~= nil,
        source = 'writes',
        viewWrites = inherited and 'inherited-methods' or 'methods',
        onMethodConflict = verify and function () ambiguous = true end or nil,
        onDefinitions = function (locations)
            methods = ls.vm.mergeFieldSources(methods, locations)
        end,
    }, uri, node)
    return methods, ambiguous
end

return {
    record             = record,
    methodSources      = methodSources,
    fieldEntries       = fieldEntries,
    fieldIndex         = fieldIndex,
    basicTypeClasses   = basicTypeClasses,
    classFieldNames    = classFieldNames,
    evaluateClassField = evaluateClassField,
    getClassFieldValues = getClassFieldValues,
    documentFields = documentFields,
    previewInstance = previewInstance,
}
