local valueCache = require 'vm.value-cache'
local guide = require 'parser.guide'
local fieldKeys = require 'vm.field-key'
local globalSource = require 'vm.global-source'
local environmentName = require 'vm.declarations'.environmentName

local M = {}

--- 查找读点绑定的稳定局部类及其初始化方式。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@return integer? class
---@return string? initializerKind
function M.stableLocalClass(ast, graph, node)
    if ast.kind[node] ~= 'read' then return nil end
    local binding = graph.definitions[node]
    local class = binding and graph.classTypes[binding]
    if not class or graph.localTypes?[ast.data[class]] then return nil end
    if  graph.localOwners[binding] ~= ast.root or graph.reassignedLocals[binding]
    or  graph.capturedWrites[binding] or graph.castTargets[binding] or graph.declaredTypes[binding] then
        return nil
    end
    return class, ast.kind[graph.declaredInitializers[binding]]
end

--- 判断单一的工厂返回类型是否为声明子类的相容父类。
---@async
---@param child? VM.Type
---@param result? VM.Type
---@return boolean
function M.isFactoryBase(child, result)
    if not child or not result?.classes or result.prototype or result.refinement
    or child.type == result.type or not ls.vm.classBase(child, result) then
        return false
    end
    return ls.vm.isSubtype(child, result) == true
end

--- 稳定的类绑定可在工厂返回兼容父类时保留显式子类。
---@async
---@param vm VM
---@param uri Uri
---@param class integer
---@param value? VM.Value
---@param complete boolean
---@return VM.Value? value
---@return boolean complete
function M.factoryValue(vm, uri, class, value, complete)
    local expanded, known = ls.vm.expandAliases(value)
    local actual = ls.vm.asType(expanded)
    if not complete or not known or actual?.type == 'any' or actual?.type == 'unknown' then
        return ls.vm.evaluateType(vm, uri, class)
    end
    if actual?.classes and actual.type ~= vm.files[uri].data[class] then
        local declared, ready = ls.vm.evaluateType(vm, uri, class)
        local child = ls.vm.asType(declared)
        if ready and M.isFactoryBase(child, actual) then
            return child, true
        end
    end
    return value, complete
end

---@class VM.Type
---@field globalClass? { uri: Uri, node: integer }

--- 解析唯一、无条件赋给共享全局名的工厂结果或静态字段实例。
---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param target integer
---@param sharedName? string
---@return VM.Type?
function M.globalInstance(vm, uri, graph, target, sharedName)
    local field = sharedName and graph.fieldWritesByNode[target] or nil
    local write = graph.globalWrites?[target] or field
    if not write or write.conditional or graph.declaredTypes[target] or graph.castTargets[target]
    or (write.returnIndex or 1) ~= 1 then return nil end
    local store = valueCache.current(vm)
    local cached = store.globalFactories?[write]
    if cached then return cached end
    local ast = assert(vm.files[uri])
    local initializer = write.initializer
    if type(initializer) ~= 'number' then return nil end
    local initial = sharedName and fieldKeys.defaultInitializer(ast, graph, target, initializer) or initializer
    local factory = ls.vm.isCall(ast.kind[initial])
    if not factory then
        local node = initial
        while ast.kind[node] == 'paren' do node = ast.first[node] end
        if ast.kind[node] ~= 'field' and ast.kind[node] ~= 'index' then return nil end
        if not ls.vm.fieldPathRoot(ast, node) then return nil end
    end
    local class = graph.classTypes[target]
    if class and graph.localTypes?[ast.data[class]] then return nil end
    local name = ls.vm.sharedGlobalName(graph, ast, target)
    local key = name or sharedName
    if not key or field and field.scope ~= ast.root then return nil end
    local direct = name ~= nil and initial == initializer
    if class and not direct then return nil end
    if not globalSource.isSoleInitializer(vm, uri, key, target, direct) then return nil end
    local value, complete = vm:evaluate(uri, initializer)
    local cacheable = complete
    if factory and class then
        value, complete = M.factoryValue(vm, uri, class, value, complete)
    end
    if not complete or value == nil then return nil end
    local expanded, known = ls.vm.expandAliases(value)
    if not known then return nil end
    local base = ls.vm.asType(expanded)
    if not base or not base.classes or base.prototype or base.refinement or base.fallback then return nil end
    if class and base.type == ast.data[class] then
        base = ls.util.tableMerge(ls.vm.createType(base.type), base)
        base.globalClass = { uri = uri, node = class }
    end
    if cacheable then
        store.globalFactories = store.globalFactories or {}
        store.globalFactories[write] = base
    end
    return base
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@return integer|string? binding
---@return integer? owner
local function pathBinding(ast, graph, node)
    if graph.implicitMethodReads[node] then return nil end
    local binding = graph.definitions[node]
    if binding then
        if graph.reassignedLocals[binding] or graph.capturedWrites[binding] or graph.castTargets[binding] then
            return nil
        end
        return binding, graph.localOwners[binding]
    end
    local name = ls.vm.sharedGlobalName(graph, ast, node)
    if name then return name, ast.root end
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding integer
---@return boolean
local function stableLocalTable(ast, graph, binding)
    return graph.localOwners[binding] == ast.root and not graph.declaredTypes[binding]
       and not graph.reassignedLocals[binding] and not graph.capturedWrites[binding]
       and not graph.castTargets[binding] and ast.kind[graph.declaredInitializers[binding]] == 'table'
end

--- 查询稳定局部表绑定的公开类。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding integer
---@return integer?
function M.localTableClass(ast, graph, binding)
    local class = graph.classTypes[binding]
    if class and not graph.localTypes?[ast.data[class]] and stableLocalTable(ast, graph, binding)
    and graph.tableClassBindings[graph.declaredInitializers[binding]] == binding then
        return class
    end
end

--- 取得顶层稳定局部表上未单独标注类型的静态写入路径。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param write VM.FieldWrite
---@return integer? binding
---@return VM.FlowKey[]? path
local function localTableOwner(ast, graph, write)
    local target = write.target
    if write.scope ~= ast.root or write.conditional or write.loop or write.effect
    or write.declaredType or graph.classTypes[target] or graph.castTargets[target] then return nil end
    if ast.kind[target] ~= 'field' and ast.kind[target] ~= 'index' then return nil end
    local root, path = ls.vm.fieldPathRoot(ast, target)
    if not root or not path then return nil end
    local binding = graph.definitions[root]
    if not binding or graph.implicitMethodReads[root] or not stableLocalTable(ast, graph, binding) then return nil end
    return binding, path
end

--- 识别直接赋给局部表字段的公开类表，返回原局部类的绑定。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param write VM.FieldWrite
---@return integer? binding
---@return integer? owner
---@return VM.FlowKey[]? path
function M.attachedClassBinding(ast, graph, write)
    local node = write.initializer
    if type(node) ~= 'number' or ast.kind[node] ~= 'read' then return nil end
    local binding = graph.definitions[node]
    if not binding or not M.localTableClass(ast, graph, binding) then return nil end
    local owner, path = localTableOwner(ast, graph, write)
    if owner then return binding, owner, path end
end

---@class VM.ClassFieldPath
---@field children? table<VM.FlowKey, VM.ClassFieldPath>
---@field writes? VM.FieldWrite[]
---@field dynamic? VM.FieldWrite[]
---@field source? Uri
---@field initial? integer

---@class VM.Graph
---@field classFieldPaths? table<integer|string, VM.ClassFieldPath>
---@field exportClassPaths? table<integer|string, VM.ClassFieldPath>
---@field localTableMembers? table<integer, VM.FieldWrite[]>

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param roots table<integer|string, VM.ClassFieldPath>
---@param node integer
---@param aliases? boolean
---@return VM.ClassFieldPath?
local function classPath(ast, graph, roots, node, aliases)
    local kind = ast.kind[node]
    if aliases and kind == 'paren' then
        local inner = ast.first[node]
        if inner then return classPath(ast, graph, roots, inner, true) end
    end
    if kind == 'read' then
        local binding = pathBinding(ast, graph, node)
        local branch = roots[binding]
        local localId = aliases and graph.definitions[node]
        if localId and not branch then
            if graph.reassignedLocals[localId] then graph:resolvePendingFlow(ast, node) end
            local read = graph.valueReads[node]
            if read == false then return nil end
            local source = graph.declaredInitializers[read?[1] or localId]
            if type(source) == 'number' and guide.getRange(ast, source) < guide.getRange(ast, node) then
                return classPath(ast, graph, roots, source, true)
            end
        end
        return branch
    end
    if kind ~= 'field' and kind ~= 'index' then return nil end
    local receiver = ast.first[node]
    if not receiver then return nil end
    return classPath(ast, graph, roots, receiver, aliases)?.children?[ls.vm.getFixedFieldKey(ast, receiver)]
end

---@param roots table<integer|string, VM.ClassFieldPath>
---@param binding integer|string
---@param path VM.FlowKey[]
---@return VM.ClassFieldPath
local function addClassPath(roots, binding, path)
    local branch = roots[binding] or {}
    roots[binding] = branch
    for _, key in ipairs(path) do
        local children = branch.children or {}
        branch.children = children
        children[key] = children[key] or {}
        branch = children[key]
    end
    return branch
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param roots table<integer|string, VM.ClassFieldPath>
---@param uri? Uri
---@param aliases? boolean
local function indexPathWrites(ast, graph, roots, uri, aliases)
    ---@param branch VM.ClassFieldPath
    ---@param write VM.FieldWrite
    local function addWrite(branch, write)
        local writes = branch.writes or {}
        branch.writes = writes
        writes[#writes+1] = write
        if uri and write.scope == ast.root and not write.conditional and not write.loop
        and not graph.globalWrites?[write.target]?.conditional then
            branch.source = uri
        end
    end
    local receivers = roots
    for target, write in pairs(graph.globalWrites or {}) do
        local name = ls.vm.sharedGlobalName(graph, ast, target) or uri and environmentName(ast, target)
        if aliases and name and not roots[name] and type(write.initializer) == 'number' then
            local origin = classPath(ast, graph, roots, write.initializer, true)
            if origin then
                if receivers == roots then receivers = ls.util.tableMerge({}, roots) end
                receivers[name] = origin
            end
        end
        local branch = name and roots[name]
        if branch then
            addWrite(branch, graph.fieldWritesByNode[target] or {
                target = target, scope = ast.root, finish = write.finish, initializer = write.initializer,
            })
        end
    end
    for _, write in ipairs(graph.fieldWrites) do
        local receiver = ast.first[write.target]
        local parent = receiver and classPath(ast, graph, receivers, receiver, aliases)
        if not parent or not parent.children then goto continue end
        local key = ls.vm.getFixedFieldKey(ast, receiver)
        local child = parent.children[key]
        if child then
            addWrite(child, write)
        elseif key == nil then
            local dynamic = parent.dynamic or {}
            parent.dynamic = dynamic
            dynamic[#dynamic+1] = write
        end
        ::continue::
    end
end

--- 精确类只允许显式契约和类表上的冒号方法贡献成员。
---@param ast LuaParser.Ast
---@param node integer
---@return boolean
function M.isExact(ast, node)
    local attributes = ast.first[node]
    local attribute = ast.kind[attributes] == 'cat-attributes' and ast.first[attributes]
    while attribute do
        if ast.data[attribute] == 'exact' then
            return true
        end
        attribute = ast.next[attribute]
    end
    return false
end

--- 取得类绑定直接初始化的表。
---@param graph VM.Graph
---@param binding integer
---@return integer?
function M.getInitializer(graph, binding)
    local node = graph.declaredInitializers[binding]
              or graph.globalWrites?[binding]?.initializer
              or graph.fieldWritesByNode[binding]?.initializer
    if type(node) == 'number' then
        return node
    end
end

---@param ast LuaParser.Ast
---@param node integer
---@return table<VM.FlowKey, integer>?
local function collectFields(ast, node)
    local fields
    local position = 0
    local field = ast.first[node]
    while field do
        local key
        if ast.kind[field] == 'table-name' then
            key = ast.data[field]
        elseif ast.kind[field] == 'table-index' then
            key = fieldKeys.literalOf(ast, ast.first[field])
        elseif ast.kind[field] == 'table-item' then
            position = position + 1
            key = position
        end
        if key ~= nil then
            fields = fields or {}
            fields[key] = field
        end
        field = ast.next[field]
    end
    return fields
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return table<integer, table<VM.FlowKey, integer>?>
local function fieldsByClass(ast, graph)
    local index = graph.classInitializerFields
    if index then return index end
    index = {}
    for binding, class in pairs(graph.classTypes) do
        local node = M.getInitializer(graph, binding)
        if node and ast.kind[node] == 'table' and not M.isExact(ast, class) then
            index[class] = collectFields(ast, node)
        end
    end
    graph.classInitializerFields = index
    return index
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param groups? table<integer, VM.FieldWrite[]>
---@return table<integer|string, VM.ClassFieldPath>
local function initialPaths(ast, graph, groups)
    local roots = {}
    if not next(graph.tableClassBindings) then return roots end
    local fields = fieldsByClass(ast, graph)
    for binding, class in pairs(graph.classTypes) do
        local entries = fields[class]
        if not entries or not stableLocalTable(ast, graph, binding) then goto continue end
        for key, field in pairs(entries) do
            local declared, node = ls.vm.tableFieldDeclaration(ast, field)
            if not declared and (ast.kind[node] == 'read' or groups and ast.kind[node] == 'table') then
                addClassPath(roots, binding, { key }).initial = field
                if groups then groups[field] = {} end
            end
        end
        ::continue::
    end
    return roots
end

--- 按类表上的静态键收集普通子表的后续写入，替换路径时停止归集。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return table<integer, VM.FieldWrite[]>
function M.localTableMembers(ast, graph)
    if graph.localTableMembers then return graph.localTableMembers end
    local groups = {}
    local roots = initialPaths(ast, graph, groups)
    local function invalidate(branch)
        if not branch?.initial then return end
        groups[branch.initial] = nil
        branch.initial = nil
    end
    for _, write in ipairs(graph.fieldWrites) do
        local base = ast.first[write.target]
        if base and ast.kind[base] == 'read' then
            local branch = next(roots) and classPath(ast, graph, roots, base, true)
            if branch?.initial then invalidate(branch) end
            local children = branch?.children
            if branch and children then
                local key = ls.vm.getFixedFieldKey(ast, base)
                if key == nil then
                    for _, child in pairs(children) do invalidate(child) end
                    branch.children = nil
                else
                    invalidate(children[key])
                    children[key] = nil
                end
            end
            local kind = ast.kind[write.initializer]
            if kind ~= 'read' and kind ~= 'table' then goto continue end
            local owner, path = localTableOwner(ast, graph, write)
            if owner and path and graph.classTypes[owner] then
                addClassPath(roots, owner, path).initial = write.target
                groups[write.target] = {}
            end
        elseif write.scope == ast.root and not write.effect and not write.castActions then
            local root, path = ls.vm.fieldPathRoot(ast, write.target)
            if not root or not path or #path < 2 then goto continue end
            local source = roots[graph.definitions[root]]?.children?[path[1]]?.initial
            if not source or write.finish <= (graph.fieldWritesByNode[source]?.finish or 0) then goto continue end
            local group = groups[source] or {}
            groups[source] = group
            group[#group+1] = write
        end
        ::continue::
    end
    graph.localTableMembers = groups
    return groups
end

---@param vm VM
---@param name string
---@return VM.ClassFieldPath
local function sharedPaths(vm, name)
    local cache = vm.sharedClassPaths or {}
    local cached = cache[name]
    if cached then return cached end
    ---@type table<integer|string, VM.ClassFieldPath>
    local roots = { [name] = {} }
    local sources = {}
    for uri, nodes in pairs(vm:getDeclarations('global:' .. name) or {}) do
        sources[uri] = true
        local graph = assert(vm:getBindings(uri))
        for _, target in ipairs(nodes) do
            local field = graph.globalFieldWritesByNode?[target]
            if graph.classTypes[target] and field and field.name == name then
                addClassPath(roots, name, field.path)
            end
        end
    end
    for _, prefix in ipairs { 'global-member:', 'dynamic-member:' } do
        for uri in pairs(vm:getDeclarations(prefix .. name) or {}) do
            sources[uri] = true
        end
    end
    for uri in pairs(sources) do
        indexPathWrites(assert(vm.files[uri]), assert(vm:getBindings(uri)), roots, uri)
    end
    cache[name] = roots[name]
    vm.sharedClassPaths = cache
    return roots[name]
end

--- 核实异文件写入的接收者与类绑定是同一条未被替换的共享路径。
---@param vm VM
---@param owner Uri
---@param field VM.GlobalFieldWrite
---@param source Uri
---@param member? VM.GlobalFieldWrite
---@return boolean
function M.isSharedMember(vm, owner, field, source, member)
    if not member or field.name ~= member.name or #member.path ~= #field.path + 1 then return false end
    for index, key in ipairs(field.path) do
        if member.path[index] ~= key then return false end
    end
    local branch = sharedPaths(vm, field.name)
    local positions = {}
    for depth = 0, #field.path do
        local write = branch.writes?[1]
        if write then
            local uri = branch.source
            if  not uri or branch.writes[2] or write.finish <= (positions[uri] or 0)
            or  uri == source and write.finish >= member.finish then
                return false
            end
            positions[uri] = write.finish
        end
        if depth == #field.path then
            return branch.source == owner and write?.target == field.target
        end
        local child = branch.children?[field.path[depth+1]]
        if not child or branch.dynamic then return false end
        branch = child
    end
    return false
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param aliases? boolean
---@return table<integer|string, VM.ClassFieldPath>
local function indexClassFieldPaths(ast, graph, aliases)
    local roots = aliases and {} or initialPaths(ast, graph)
    for target in pairs(graph.classTypes) do
        if ast.kind[target] ~= 'field' then goto continue end
        local root, path = ls.vm.fieldPathRoot(ast, target)
        if not root or not path then goto continue end
        local binding, owner = pathBinding(ast, graph, root)
        if not binding or not owner or owner ~= graph.fieldWritesByNode[target]?.scope then
            goto continue
        end
        addClassPath(roots, binding, path)
        ::continue::
    end
    if not aliases and next(graph.tableClassBindings) then
        for _, write in ipairs(graph.fieldWrites) do
            local _, owner, path = M.attachedClassBinding(ast, graph, write)
            if owner and path then addClassPath(roots, owner, path) end
        end
    end
    if not next(roots) then return roots end
    indexPathWrites(ast, graph, roots, nil, true)
    return roots
end

---@param writes? VM.FieldWrite[]
---@param offset number
---@param owner integer
---@param last? VM.FieldWrite|false
---@return VM.FieldWrite|false|nil
local function latestWrite(writes, offset, owner, last)
    if not writes or last == false then return last end
    for _, write in ipairs(writes) do
        if write.scope ~= owner then return false end
        if write.finish <= offset and (not last or write.finish >= last.finish) then
            last = write
        end
    end
    return last
end

---@param vm VM
---@param graph VM.Graph
---@param field VM.GlobalFieldWrite
---@return boolean
local function hasForeignWrite(vm, graph, field)
    local branch = sharedPaths(vm, field.name)
    for _, key in ipairs(field.path) do
        if branch.dynamic then return true end
        branch = branch.children?[key]
        if not branch then return true end
        for _, write in ipairs(branch.writes or {}) do
            if graph.fieldWritesByNode[write.target] ~= write then return true end
        end
    end
    return false
end

--- 筛选模块返回点仍由原地类声明直接初始化的具名子表。
---@param vm VM
---@param uri Uri
---@param point integer
---@param binding integer
---@return table<string, VM.FieldWrite>?
function M.exportedChildren(vm, uri, point, binding)
    local graph = assert(vm:getBindings(uri))
    if not graph.fieldWrites[1] then return nil end
    local ast = assert(vm.files[uri])
    local roots = graph.exportClassPaths
    if not roots then
        roots = indexClassFieldPaths(ast, graph, true)
        graph.exportClassPaths = roots
    end
    local branch = roots[binding] or classPath(ast, graph, roots, binding)
    if not branch?.children then return nil end
    local offset = guide.getRange(ast, point)
    local parent = latestWrite(branch.writes, offset, ast.root)
    if parent == false or parent and parent.target ~= binding then return nil end
    local prior = latestWrite(branch.dynamic, offset, ast.root)
    local children
    for key, child in pairs(branch.children) do
        if type(key) ~= 'string' then goto continue end
        local write = latestWrite(child.writes, offset, ast.root, prior)
        if  not write or write.conditional or write.loop or write.declaredType
        or  parent and write.finish <= parent.finish
        or  graph.tableClassBindings[write.initializer] ~= write.target
        or  classPath(ast, graph, roots, write.target) ~= child then goto continue end
        local shared = graph.globalFieldWritesByNode[write.target]
        if shared and hasForeignWrite(vm, graph, shared) then goto continue end
        children = children or {}
        children[key] = write
        ::continue::
    end
    return children
end

--- 取得同文件静态路径在读点仍有效的类绑定，父表或动态键覆盖后不沿用旧类。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@return integer?
function M.sameFileFieldBinding(ast, graph, node)
    local roots = graph.classFieldPaths
    if not roots then
        roots = indexClassFieldPaths(ast, graph)
        graph.classFieldPaths = roots
    end
    if not next(roots) then return nil end
    local root, path = ls.vm.fieldPathRoot(ast, node)
    if not root or not path then return nil end
    local binding, owner = pathBinding(ast, graph, root)
    local branch = roots[binding]
    if not branch or not owner then return nil end
    local offset = guide.getRange(ast, node)
    local limit = graph.readOwners[root] == owner and offset or math.huge
    local last = latestWrite(branch.writes, limit, owner)
    for _, key in ipairs(path) do
        last = latestWrite(branch.dynamic, limit, owner, last)
        branch = branch.children?[key]
        if not branch then return nil end
        last = latestWrite(branch.writes, limit, owner, last)
    end
    if last == nil and branch.initial then
        local _, child = ls.vm.tableFieldDeclaration(ast, branch.initial)
        local attached = child and graph.definitions[child]
        if attached and M.localTableClass(ast, graph, attached) then return attached end
    end
    if last and last.finish <= offset and not last.conditional and not last.loop
    and classPath(ast, graph, roots, last.target) == branch then
        if graph.classTypes[last.target] then return last.target end
        return (M.attachedClassBinding(ast, graph, last))
    end
end

--- 取得顶层无条件导出的原表类及其局部绑定。
---@param ast LuaParser.Ast?
---@param graph VM.Graph
---@param target integer
---@return integer? class
---@return integer? binding
function M.globalTableClass(ast, graph, target)
    local write = graph.globalWrites?[target]
    if not ast or not write or write.conditional then return nil end
    local node = write.initializer
    if type(node) ~= 'number' then return nil end
    if ast.kind[node] == 'table' then return graph.classTypes[target] end
    if ast.kind[node] ~= 'read' or graph.classTypes[target] or graph.declaredTypes[target] then
        return nil
    end
    local class, kind = M.stableLocalClass(ast, graph, node)
    if kind == 'table' then return class, graph.definitions[node] end
    return nil
end

--- 按类声明索引直接绑定的表初始化项，保留字段节点供按需求值。
---@param vm VM
---@param declaration VM.TypeDeclaration
---@return table<VM.FlowKey, integer>?
function M.fields(vm, declaration)
    local graph = assert(vm:getBindings(declaration.uri))
    return fieldsByClass(assert(vm.files[declaration.uri]), graph)[declaration.node]
end

---@class VM.Graph
---@field classMethodOwners? table<integer, VM.ClassMethodOwner>

---@class VM.ClassMethodOwner: VM.ClassFieldPath
---@field unstable? boolean
---@field duplicates? table<string, true>

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return table<integer, VM.ClassMethodOwner>
local function classMethodOwners(ast, graph)
    if graph.classMethodOwners then return graph.classMethodOwners end
    local roots = {}
    local owners = {}
    for node, binding in pairs(graph.tableClassBindings) do
        local class = graph.classTypes[binding]
        if not class or ast.kind[node] ~= 'table' then goto continue end
        ---@type VM.ClassMethodOwner
        local owner = { children = {} }
        owners[class] = owner
        local global = graph.globalWrites?[binding] and (ls.vm.sharedGlobalName(graph, ast, binding) or environmentName(ast, binding))
        roots[global or binding] = owner
        owner.unstable = graph.reassignedLocals[binding] or graph.capturedWrites[binding] or graph.castTargets[binding] ~= nil
        local fields = fieldsByClass(ast, graph)[class]
        local field = ast.first[node]
        while field do
            local key
            if ast.kind[field] == 'table-name' then
                key = ast.data[field]
            elseif ast.kind[field] == 'table-index' then
                local literal
                key, literal = fieldKeys.literalOf(ast, ast.first[field])
                if not literal then owner.unstable = true end
            end
            if type(key) == 'string' and fields and fields[key] ~= field then
                owner.duplicates = owner.duplicates or {}
                owner.duplicates[key] = true
            end
            field = ast.next[field]
        end
        ::continue::
    end
    if next(roots) then indexPathWrites(ast, graph, roots, nil, true) end
    graph.classMethodOwners = owners
    return owners
end

--- 检查类表是否存在动态覆盖、重复键或不稳定的接收者。
---@param vm VM
---@param declaration VM.TypeDeclaration
---@param key string
---@return boolean
function M.methodConflict(vm, declaration, key)
    local ast = assert(vm.files[declaration.uri])
    local graph = assert(vm:getBindings(declaration.uri))
    local owner = classMethodOwners(ast, graph)[declaration.node]
    if not owner then return false end
    return owner.unstable or owner.dynamic ~= nil or owner.duplicates?[key] or owner.writes?[2] ~= nil
end

--- 按构造器字段节点反查所属类，包括被同名键覆盖的初值。
---@param vm VM
---@param uri Uri
---@param key string
---@param node integer
---@return integer?
function M.fieldOwner(vm, uri, key, node)
    local ast = assert(vm.files[uri])
    local graph = assert(vm:getBindings(uri))
    for class, fields in pairs(fieldsByClass(ast, graph)) do
        if fields[key] == node then return class end
    end
    for container, binding in pairs(graph.tableClassBindings) do
        local field = ast.first[container]
        while field do
            if field == node then return graph.classTypes[binding] end
            field = ast.next[field]
        end
    end
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@param receiver integer
---@param key VM.FlowKey
---@return integer?
---@return boolean? conditional
---@return boolean? cleared
local function reachableWrite(ast, graph, node, receiver, key)
    local binding = graph.definitions[receiver]
    if binding and (graph.reassignedLocals[binding] or graph.capturedWrites[binding]) then return nil end
    local latest, uncertain
    local cleared, replaced = 0, 0
    for _, entry in ipairs(graph.fieldReadWrites[node] or {}) do
        local write = entry.write
        local target = write.target
        local object = ast.first[target]
        if  write.scope == graph.fieldReadScopes[node]
        and ast.kind[object] == 'read' and ast.data[object] == ast.data[receiver]
        and graph.definitions[object] == binding
        and (binding or graph.environments[object] == true)
        and ls.vm.getFixedFieldKey(ast, object) == key then
            if not latest or write.finish > latest.finish then
                latest, uncertain = write, entry.conditional
            end
            if ast.kind[write.initializer] == 'nil' then
                cleared = math.max(cleared, write.finish)
            elseif not entry.conditional then
                replaced = math.max(replaced, write.finish)
            end
        end
    end
    if latest then return latest.target, uncertain, cleared > replaced end
end

---@param graph VM.Graph
---@param nodes? integer[]
---@param offset integer
---@param finish? integer
---@return boolean
local function rebound(graph, nodes, offset, finish)
    local latest, _, multiple = globalSource.latestDirect(graph, nodes, offset)
    if not finish then return multiple end
    return latest ~= nil and latest.finish > finish
end

---@param vm VM
---@param uri Uri
---@param node integer
---@param key VM.FlowKey
---@return Uri?
---@return integer?
local function instanceWrite(vm, uri, node, key)
    local ast = assert(vm.files[uri])
    local receiver = ast.first[node]
    if not receiver or ast.kind[receiver] ~= 'read' then return nil end
    local current = assert(vm:getNodeGraph(uri, node))
    local name = ls.vm.sharedGlobalName(current, ast, receiver)
    if not name and not current.definitions[receiver] then return nil end
    local target, conditional = reachableWrite(ast, current, node, receiver, key)
    if conditional then return nil end
    if not name then return uri, target end

    local members = vm:getDeclarations('global:' .. name)
    if not members then return nil end
    local offset = guide.getRange(ast, node)
    local finish = target and current.fieldWritesByNode[target]?.finish
    if rebound(current, members[uri], offset, finish) then return nil end
    if target then return uri, target end

    local scope = current.fieldReadScopes[node]
    local owner
    for source, nodes in pairs(vm:getDeclarations(fieldKeys.writeIndex(key)) or {}) do
        if members[source] then
            local graph = assert(vm:getBindings(source))
            for _, candidate in ipairs(nodes) do
                local write = graph.globalFieldWritesByNode?[candidate]
                if  write and write.name == name and #write.path == 1 and write.path[1] == key
                and (source ~= uri or graph.fieldWritesByNode[candidate]?.scope ~= scope
                    and (write.finish <= offset or scope ~= ast.root and guide.getRange(ast, candidate) > offset)) then
                    if target then return nil end
                    if rebound(graph, members[source], source == uri and offset or math.maxinteger, write.finish) then
                        return nil
                    end
                    owner, target = source, candidate
                end
            end
        end
    end
    return owner, target
end

--- 将隐式实例写入的空值标为推测，当前方法内可达的写入保留原值。
---@async
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param write VM.FieldWrite
---@param value? VM.Value
---@param read? integer
---@return VM.Value? value
---@return boolean assumed
function M.inferredWrite(ast, graph, write, value, read)
    if not graph.implicitMethodReads[ast.first[write.target]]
    or not (ls.vm.asUnion(value) or ls.vm.asType(value)?.aliases) then
        return value, false
    end
    if read and graph.fieldReadScopes[read] == write.scope and graph.implicitMethodReads[ast.first[read]] then
        local source = graph.flowReads[read]?.fieldSource
        if source then
            if source == write.initializer then return value, false end
        else
            for _, entry in ipairs(graph.fieldReadWrites[read] or {}) do
                if entry.write == write then return value, false end
            end
        end
    end
    return ls.vm.speculateNilMember(value)
end

--- 确认原型或全局类表的顶层读点，返回当前声明、已生效的写入及读取位置。
---@param vm VM
---@param targets (VM.ClassFieldTarget|false)[]
---@param uri Uri
---@param node integer
---@param key VM.FlowKey
---@param globalClass? integer
---@return VM.ClassFieldTarget?
---@return integer?
---@return integer?
function M.prototypeRead(vm, targets, uri, node, key, globalClass)
    local graph = vm.graphs[uri]
    local ast = vm.files[uri]
    if  not graph or not ast or graph.fieldReadScopes[node] ~= ast.root
    or  graph.fieldWritesByNode[node] or not vm.fileDeclarations[uri]?[fieldKeys.writeIndex(key)] then
        return nil
    end
    if globalClass then
        for _, target in ipairs(targets) do
            local class = target and target.declaration
            if target and not target.parent and class and class.uri == uri and class.node == globalClass then
                return target, nil, guide.getRange(ast, node)
            end
        end
        return nil
    end
    local receiver = ast.first[node]
    if not receiver or ast.kind[receiver] ~= 'read' then return nil end
    local binding = graph.definitions[receiver]
    if not binding or graph.reassignedLocals[binding] or graph.capturedWrites[binding] then return nil end
    for _, target in ipairs(targets) do
        local class = target and target.declaration
        if  target and not target.parent and class and class.factory and class.uri == uri
        and (class.binding == binding or graph.classTypes[binding] == class.node) then
            local write, conditional = reachableWrite(ast, graph, node, receiver, key)
            if conditional then write = nil end
            local offset = guide.getRange(ast, node)
            return target, write, offset
        end
    end
end

--- 从已匹配的类字段写入中找出唯一且无条件的原型初值。
---@param vm VM
---@param declaration VM.TypeDeclaration
---@param writes VM.Declarations
---@return VM.FieldWrite?
function M.prototypeWrite(vm, declaration, writes)
    if not declaration.factory then return nil end
    local found
    for source, nodes in pairs(writes) do
        local graph = assert(vm:getBindings(source))
        local ast = assert(vm.files[source])
        for _, node in ipairs(nodes) do
            local receiver = ast.first[node]
            if not graph.implicitMethodReads[receiver] then
                local write = graph.fieldWritesByNode[node]
                local binding = graph.definitions[receiver]
                if  found or source ~= declaration.uri or not binding
                or  graph.reassignedLocals[binding] or graph.capturedWrites[binding]
                or  not write or write.scope ~= ast.root or write.conditional or write.loop
                or  ast.kind[write.initializer] == 'nil' then
                    return nil
                end
                found = write
            end
        end
    end
    return found
end

--- 只有能排除空值的原型写入才能保证实例读取非空。
---@async
---@param value? VM.Value
---@return boolean
function M.hasDefault(value)
    if value == nil then return false end
    local kind = ls.vm.asType(value)?.type
    return kind ~= 'unknown' and kind ~= 'never' and select(2, ls.vm.filterNil(value, true)) == false
end

---@async
---@param value? VM.Value
---@param default VM.Value
---@return VM.Value?
local function withDefault(value, default)
    if value == nil then return default end
    local present, matches = ls.vm.filterNil(value, false)
    if matches == false then return default end
    if not matches or rawequal(present, value) then return value end
    local members = ls.vm.createUnion()
    members:add(present)
    members:add(default)
    return members:result()
end

--- 按当前实例的可达写入读取字段，清空后恢复确定存在的原型初值。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param key VM.FlowKey
---@param value? VM.Value
---@param default? VM.Value
---@return VM.Value?
function M.applyClear(vm, uri, node, key, value, default)
    local graph = vm.graphs[uri]
    if not graph then return value end
    local ast = assert(vm.files[uri])
    local source = graph.flowReads[node]?.fieldSource
    if default ~= nil and M.hasDefault(default) then
        if source then
            local current, complete = vm:evaluate(uri, source)
            if complete then return withDefault(current, default) end
        end
        local receiver = ast.first[node]
        if receiver and ast.kind[receiver] == 'read' and graph.fieldReadWrites[node] then
            local target, conditional = reachableWrite(ast, graph, node, receiver, key)
            if target and not conditional then
                local current, complete = vm:evaluateFieldWrite(uri, target)
                if complete then return withDefault(current, default) end
            end
        end
        return withDefault(value, default)
    end
    if source then
        if ast.kind[source] == 'nil' then return nil end
        return value
    end
    local receiver = ast.first[node]
    if not receiver or ast.kind[receiver] ~= 'read' or not graph.fieldReadWrites[node] then return value end
    local _, conditional, cleared = reachableWrite(ast, graph, node, receiver, key)
    if not cleared then return value end
    if not conditional then return nil end
    local members = ls.vm.createUnion()
    members:add(value)
    members:add(nil)
    return members:result()
end

--- 仅由隐式接收者写入空值的字段，优先读取具体实例的赋值。
---@async
---@param vm VM
---@param writes VM.Declarations
---@param key VM.FlowKey
---@param uri? Uri
---@param node? integer
---@return VM.Value?
function M.readPlaceholder(vm, writes, key, uri, node)
    for source, nodes in pairs(writes) do
        local ast = assert(vm.files[source])
        local graph = assert(vm:getBindings(source))
        for _, target in ipairs(nodes) do
            local write = graph.fieldWritesByNode[target]
            if not write or ast.kind[write.initializer] ~= 'nil' or not graph.implicitMethodReads[ast.first[target]] then
                return nil
            end
            if uri == source and node and graph.implicitMethodReads[ast.first[node]]
            and graph.fieldReadScopes[node] == write.scope and write.finish <= guide.getRange(ast, node) then
                return nil
            end
        end
    end
    if uri and node then
        local source, target = instanceWrite(vm, uri, node, key)
        if source and target then
            local declared = vm:getBindings(source)?.fieldWritesByNode[target]?.declaredType
            local value, complete
            if declared then
                value, complete = ls.vm.evaluateType(vm, source, declared)
            else
                value, complete = vm:evaluateFieldWrite(source, target)
            end
            if complete then return value end
        end
    end
    return ls.vm.typeValue('any')
end

return M
