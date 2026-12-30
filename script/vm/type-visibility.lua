---@alias VM.TypeRoot { priority: integer, kind?: string, uri?: Uri, typeSources?: table<Uri, true> }
---@alias VM.TypeLibrary { uri: Uri, imports?: string[] }

---@class VM
---@field visibleClasses? table<Uri, table<string, VM.TypeDeclaration[]>>
---@field incompleteFactories? integer
---@field typeLibraries? table<string, VM.TypeLibrary>
local VM = Class 'VM'
local defaultRoot = { priority = 0 }

---@param vm VM
---@param uri? Uri
---@return VM.TypeRoot
local function rootOf(vm, uri)
    return uri and vm.resolveTypeRoot and vm.resolveTypeRoot(uri) or defaultRoot
end

---@param view VM.TypeRoot
---@param source VM.TypeRoot
---@return boolean
local function visible(view, source)
    return source.priority <= view.priority
       and (not view.typeSources or source.kind == 'builtin' or view.typeSources[source.uri] == true)
end

---@param left VM.TypeDeclaration
---@param right VM.TypeDeclaration
---@return boolean
local function comesBefore(left, right)
    if left.priority ~= right.priority then
        return (left.priority or 0) > (right.priority or 0)
    end
    if left.filename ~= right.filename then
        return left.filename < right.filename
    end
    if left.uri ~= right.uri then
        return left.uri < right.uri
    end
    return left.node < right.node
end

---@param result VM.TypeDeclaration[]
---@param source Uri
---@param nodes integer[]
---@param priority integer
---@param view? Uri
local function collect(result, source, nodes, priority, view)
    local filename = source:match('[^/\\]+$') or source
    for _, node in ipairs(nodes) do
        result[#result+1] = {
            uri = source, node = node, filename = filename, priority = priority,
            viewUri = view,
        }
    end
end

---@async
---@param vm VM
---@param classes VM.TypeDeclaration[]
---@param name string
---@param source Uri
---@param bindings integer[]
---@param priority integer
---@param localOnly? boolean
---@return true? pending
---@return true? unstable
local function addFactoryClasses(vm, classes, name, source, bindings, priority, localOnly)
    local pending, unstable
    for _, binding in ipairs(bindings) do
        local candidate, retry, unresolved = vm:queryFactoryClass(source, binding, name)
        pending = pending or retry
        unstable = unstable or unresolved
        if candidate then
            if vm.files[source]?.kind[candidate.node] == 'string' then
                local private = vm.fileDeclarations[source]?['local-type:' .. name]
                if localOnly or not private then
                    classes[#classes+1] = {
                        uri = source, node = candidate.node, filename = candidate.filename,
                        priority = priority, binding = candidate.binding, factory = candidate.factory,
                        defaultBase = candidate.defaultBase,
                    }
                end
            else
                for _, class in ipairs(classes) do
                    if class.uri == source and class.node == candidate.node then
                        class.factory = candidate.factory
                        class.defaultBase = candidate.defaultBase
                        break
                    end
                end
            end
        end
    end
    if pending or unstable then
        vm.incompleteFactories = (vm.incompleteFactories or 0) + 1
    end
    return pending, unstable
end

---@param vm VM
---@param classes VM.TypeDeclaration[]
local function applyFactoryBase(vm, classes)
    local owner, base
    for _, class in ipairs(classes) do
        local factory = class.factory
        if factory and not class.defaultBase then
            local ast = assert(vm.files[factory.uri])
            local node = ast.next[ast.first[factory.node]]
            if ast.kind[node] == 'cat-name' or ast.kind[node] == 'cat-generic' then
                owner, base = class, node
                break
            end
        end
    end
    if not owner then return end
    local generic = require 'vm.generic'
    for _, class in ipairs(classes) do
        if class.defaultBase then return end
        local ast = assert(vm.files[class.uri])
        local node = generic.declarationBody(ast, class.node)
        if ast.kind[node] == 'cat-generics' then node = ast.next[node] end
        if node and ast.kind[node] ~= 'cat-tail' then return end
    end
    owner.defaultBase = base
end

---@async
---@param vm VM
---@param name string
---@param view? Uri
---@return VM.TypeDeclaration[]
---@return true? pending
local function globalClasses(vm, name, view)
    local cached = view and vm.visibleClasses?[view]?[name]
    if cached then return cached end
    local generation = vm.generation
    local pending, unstable
    local root = rootOf(vm, view)
    local limit = root.priority
    local classes = {}
    for source, nodes in pairs(vm:getClassDeclarations(name) or {}) do
        local owner = rootOf(vm, source)
        local priority = owner.priority
        if visible(root, owner) then
            collect(classes, source, nodes, priority, priority < limit and view or nil)
        end
    end
    local factories = vm.declarations['factory:declaration'] and vm.declarations['factory-call:' .. name]
    if factories then
        for source, bindings in pairs(factories) do
            local owner = rootOf(vm, source)
            local priority = owner.priority
            if visible(root, owner) then
                local retry, unresolved = addFactoryClasses(vm, classes, name, source, bindings, priority)
                pending = pending or retry
                unstable = unstable or unresolved
            end
        end
    end
    table.sort(classes, comesBefore)
    if factories then applyFactoryBase(vm, classes) end
    if view and not pending and not unstable and generation == vm.generation then
        vm.visibleClasses = vm.visibleClasses or {}
        local byName = vm.visibleClasses[view] or {}
        byName[name] = classes
        vm.visibleClasses[view] = byName
    end
    return classes, pending
end

--- 核对两个按可见性排序的类型声明集合是否绑定到相同的节点。
---@param left VM.TypeDeclaration[]
---@param right VM.TypeDeclaration[]
---@return boolean
function ls.vm.sameTypeDeclarations(left, right)
    if left == right then return true end
    if #left ~= #right then return false end
    for i, declaration in ipairs(left) do
        if right[i].uri ~= declaration.uri or right[i].node ~= declaration.node then return false end
    end
    return true
end

--- 按已绑定的类节点查成员，读取处的同名别名或局部类不能改变原绑定。
---@async
---@param uri Uri
---@param source Uri
---@param node integer
---@return VM.TypeDeclaration[]
function VM:getBoundClasses(uri, source, node)
    local name = assert(self.files[source]).data[node]
    for _, id in ipairs(self.fileDeclarations[source]?['class:' .. name] or {}) do
        if id == node then
            local view = visible(rootOf(self, uri), rootOf(self, source)) and uri or source
            return (globalClasses(self, name, view))
        end
    end
    local declarations = self:getTypeDeclarations(source, name)
    return declarations
end

--- 按引用文件选择类型声明。局部声明独占名称，全局类保留可见扩展，别名只联合命中层。
---@async
---@param uri? Uri
---@param name string
---@param applied? boolean # 基础类型带实参时查找工具别名，裸引用只查扩展类
---@return VM.TypeDeclaration[] declarations
---@return boolean isClass
---@return true? pending
function VM:getTypeDeclarations(uri, name, applied)
    self:observeTypeName(uri, name)
    local basic = applied ~= nil and ls.vm.isBasicType(name)
    local locals = uri and self.fileDeclarations[uri]?['local-type:' .. name]
    if uri and locals then
        local classes, aliases = {}, {}
        local ast = assert(self.files[uri])
        for _, node in ipairs(locals) do
            local target = ast.kind[node] == 'class' and classes or aliases
            collect(target, uri, { node }, rootOf(self, uri).priority)
        end
        local pending
        local bindings = self.fileDeclarations[uri]?['factory-call:' .. name]
        if #classes > 0 and bindings then
            pending = addFactoryClasses(self, classes, name, uri, bindings, rootOf(self, uri).priority, true)
            applyFactoryBase(self, classes)
        end
        if not basic or not applied then
            return #classes > 0 and classes or aliases, #classes > 0, pending
        end
        if #aliases > 0 then return aliases, false, pending end
    end

    if uri and self.fileDeclarations[uri]?['type-import'] and not basic then
        local imported, isClass = self:findImportedType(uri, name)
        if imported then return imported, isClass == true end
    end
    local root = rootOf(self, uri)
    local classes, pending = globalClasses(self, name, uri)
    if basic and not applied then return classes, #classes > 0, pending end
    local classPriority = not basic and classes[1]?.priority
    local aliases = {}
    local selected
    for source, nodes in pairs(self:getAliasDeclarations(name) or {}) do
        local owner = rootOf(self, source)
        local priority = owner.priority
        if not visible(root, owner) or classPriority and priority <= classPriority then
            goto continue
        end
        if selected and selected ~= owner then
            if selected == root or selected.priority > priority then
                goto continue
            end
            if owner == root or priority > selected.priority then
                aliases = {}
            end
        end
        selected = owner
        collect(aliases, source, nodes, priority)
        ::continue::
    end
    if #aliases > 0 then
        table.sort(aliases, comesBefore)
        return aliases, false, pending
    end
    return classes, #classes > 0, pending
end

--- 收集当前位置可见的类和别名名称。
---@async
---@param uri Uri
---@return table<string, true>
function VM:getTypeCompletionNames(uri)
    local names = ls.vm.basicTypeNames()
    local root = rootOf(self, uri)
    local hasFactories = self.declarations['factory:declaration']
    for key, sources in pairs(self.declarations) do
        local name = key:match('^class:(.*)$') or key:match('^alias:(.*)$')
        local candidate = not name and hasFactories and key:match('^factory%-call:(.*)$')
        if candidate then
            name = candidate
        end
        if name and not names[name] then
            for source, nodes in pairs(sources) do
                if  visible(root, rootOf(self, source))
                and not (candidate and self.fileDeclarations[source]?['local-type:' .. name]) then
                    if not candidate then
                        names[name] = true
                        break
                    end
                    for _, binding in ipairs(nodes) do
                        local class = self:getFactoryClass(source, binding, name)
                        if class and self.files[source]?.kind[class.node] == 'string' then
                            names[name] = true
                            break
                        end
                    end
                end
            end
        end
    end
    if self.fileDeclarations[uri]?['type-import'] then self:addImportNames(uri, names) end
    for name in pairs(self:getBindings(uri)?.localTypes or {}) do
        names[name] = true
    end
    return names
end

--- 在实际类及其继承链中查找声明，保留泛型父类的实参。
---@async
---@param actual VM.Type
---@param target VM.TypeDeclaration
---@param visited? table<Uri, table<integer, boolean>>
---@return VM.Type?
function VM:findAncestor(actual, target, visited)
    local classes = actual.classes
    if not classes then
        return nil
    end
    for _, declaration in ipairs(classes) do
        if declaration.uri == target.uri and declaration.node == target.node then
            return actual
        end
    end
    visited = visited or {}
    local generic = require 'vm.generic'
    for _, declaration in ipairs(classes) do
        local seen = visited[declaration.uri] or {}
        if not seen[declaration.node] then
            seen[declaration.node] = true
            visited[declaration.uri] = seen
            local ast, node, source = generic.classBody(self, declaration)
            local bindings = generic.classBindings(self, declaration, actual.arguments)
            while node do
                if ast.kind[node] == 'cat-name' or ast.kind[node] == 'cat-generic' then
                    local base, complete = ls.vm.evaluateClassBase(self, declaration, source, node, nil, bindings)
                    if complete then
                        local parent = ls.vm.asType(ls.vm.expandAliases(base))
                        if parent then
                            local found = self:findAncestor(parent, target, visited)
                            if found then
                                return found
                            end
                        end
                    end
                end
                node = ast.next[node]
            end
        end
    end
end
