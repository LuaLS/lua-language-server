---@type VM.AnnotationHelpers
local annotation = require 'vm.annotation'
local fieldKey = require 'vm.field-key'
local fieldReceiver = require 'vm.field-receiver'
local classField = require 'vm.class-field'
local classTable = require 'vm.class-table'
local globalAlias = require 'vm.global-alias'
local classInitializer = require 'vm.class-initializer'
local evaluateClassField = classField.evaluateClassField
local evaluateRawField = require 'vm.raw-field'.evaluate
local evaluateFieldKey = fieldKey.evaluate

---@class VM
local M = Class 'VM'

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
        local graph = assert(self:getBindings(class.uri))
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
        local graph = vm:getBindings(class.uri)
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
    local graph = assert(self:getBindings(uri))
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
    local graph = self:getNodeGraph(uri, declaration)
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
        return fieldReceiver.commonGlobalType(self, uri, nodeId)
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
                and fieldReceiver.unresolvedLocalClasses(self, uri, receiver, self:evaluate(uri, receiver))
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
    if root and path and #path > 0 and self:getBindings(uri)?.environments[root] == true then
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
                          and self:getBindings(uri)?.environmentBindings[nodeId] == ast.environment
        local selected = not environment and globalAlias.metaMethod(self, uri, ast, nodeId)
        if selected then return selected.sources end
        local mode = environment and 'environment' or navigation and 'navigation' or 'definition'
        local base, complete = fieldReceiver.resolve(context, uri, ast, nodeId, mode)
        local declared = navigation and fieldReceiver.unresolvedLocalClasses(self, uri, receiver, base, complete)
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
        local classes = declared or fieldReceiver.globalClasses(context, uri, ast, receiver)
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
        local member = not environment and globalAlias.classField(context, uri, ast, nodeId, base, key, true)
        if member then return ls.vm.fieldSources(member) end
        if not fieldKey.fixed(key) then return nil end
        local literal = ls.vm.speculativeBase(ls.vm.accessValue(base))
        if literal ~= base and type(literal) == 'table' and self.tableSources[literal] then
            base = literal
        end
        local source = self.tableSources[base]
        if source and type(base) == 'table'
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
                local binding, stable = fieldReceiver.localClass(context, uri, ast, receiver, base)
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
        local expanded, expandedComplete = ls.vm.expandAliases(base)
        if not expandedComplete then
            return nil
        end
        local members = ls.vm.asUnion(expanded) or { expanded, n = 1 }
        local definitions
        for index = 1, members.n do
            local abstract = ls.vm.asType(members[index])
            local classes = fieldReceiver.classes(self, uri, members[index])
            if classes and not abstract?.exportClassFields?[key] and not abstract?.indexedMethods?[key] then
                evaluateClassField(self, classes, key, true, abstract?.arguments, {
                    writing = self:getBindings(uri)?.fieldWritesByNode[nodeId] ~= nil,
                    prototype = abstract?.prototype,
                    onDefinitions = function (locations)
                        definitions = ls.vm.mergeFieldSources(definitions, locations)
                    end,
                }, uri, nodeId)
            end
            if abstract and key ~= nil then
                local record = abstract
                if navigation and abstract.fallback and abstract.original and self:getBindings(uri)?.fieldWritesByNode[nodeId] then
                    record = abstract.original
                end
                definitions = ls.vm.mergeFieldSources(definitions, ls.vm.recordFieldSources(record, key))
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
    local binding, _, origin = fieldReceiver.localClass(context, uri, ast, receiver, base)
    if not binding or not origin then return nil end
    local graph = assert(vm:getNodeGraph(uri, node))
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
        if not complete and ast.kind[receiver] == 'read' then
            base, complete = fieldReceiver.commonGlobalType(self, uri, receiver)
        end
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
                    writing = self:getBindings(uri)?.fieldWritesByNode[nodeId] ~= nil,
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
            elseif abstract and type(key) == 'string' then
                for source, targets in pairs(ls.vm.recordFieldSources(abstract, key) or {}) do
                    for _, target in ipairs(targets) do
                        if self.files[source]?.kind[target] == 'cat-entry-name' then
                            declarations = ls.vm.mergeFieldSources(declarations, { [source] = { target } })
                        end
                    end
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
