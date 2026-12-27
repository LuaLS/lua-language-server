local fieldKey = require 'vm.field-key'
local classExport = require 'vm.class-export'
local metaFunction = require 'vm.meta-function'

local M = {}

---@class VM.MetaMethod
---@field sources VM.Declarations
---@field functions? VM.MetaFunction[]

---@class VM.MetaNamespace
---@field children? table<string, VM.MetaNamespace>
---@field builtin? VM.MetaMethod
---@field project? VM.MetaMethod
---@field entries? VM.SharedMember[]
---@field literals? VM.MetaFunction[]
---@field initializers? table<Uri, table<integer, VM.MetaMethod>>
---@field explicit? boolean
---@field blocked? boolean
---@field container? boolean

---@class VM
---@field metaNamespaces? table<string, VM.MetaNamespace|false>

---@param vm VM
---@param source Uri
---@return boolean
local function builtin(vm, source)
    return vm.resolveTypeRoot?(source)?.kind == 'builtin'
end

---@param branch VM.MetaNamespace
---@param key string
---@return VM.MetaNamespace
local function childOf(branch, key)
    local child = branch.children?[key]
    if child then return child end
    ---@type VM.MetaNamespace
    local created = {}
    local children = branch.children or {}
    branch.children = children
    children[key] = created
    return created
end

---@param vm VM
---@param sources VM.Declarations
---@param source Uri
---@param target integer
local function addSource(vm, sources, source, target)
    local nodes = sources[source] or {}
    sources[source] = nodes
    nodes[#nodes+1] = fieldKey.writeName(assert(vm.files[source]), target)
end

---@async
---@param vm VM
---@param entries? VM.SharedMember[]
---@param literals? VM.MetaFunction[]
---@return VM.MetaMethod
local function method(vm, entries, literals)
    local sources, others = {}, {}
    local first = entries?[1]
    for i, item in ipairs(entries or {}) do
        addSource(vm, sources, item.source, item.entry.target)
        if i > 1 then others[#others+1] = item end
    end
    local functions
    if literals then
        for _, item in ipairs(literals) do
            addSource(vm, sources, item.source, item.target)
        end
        if not first and not literals[2] then functions = literals end
    elseif first then
        functions = metaFunction.fields(vm, first, others)
    end
    return { sources = sources, functions = functions }
end

---@async
---@param vm VM
---@param root VM.MetaNamespace
---@param branch VM.MetaNamespace
---@return boolean
local function selectMethods(vm, root, branch)
    if branch.blocked then return false end
    local found = false
    if branch.explicit and not branch.container then
        local selected = method(vm, branch.entries, branch.literals)
        if selected.functions or branch.entries?[2] or branch.literals then
            branch.project = selected
            found = true
            for _, item in ipairs(branch.literals or {}) do
                root.initializers = root.initializers or {}
                local nodes = root.initializers[item.source] or {}
                root.initializers[item.source] = nodes
                nodes[item.target] = selected
            end
        end
    end
    branch.entries, branch.literals = nil, nil
    local children = branch.children
    if not children then return found end
    for key, child in pairs(children) do
        if selectMethods(vm, root, child) then
            found = true
        else
            children[key] = nil
        end
    end
    return found
end

---@async
---@param vm VM
---@param branch VM.MetaNamespace
---@param source Uri
---@param standard boolean
---@param target integer
---@param node integer
---@param entry? VM.GlobalFieldWrite
local function collectFunction(vm, branch, source, standard, target, node, entry)
    if standard then
        if branch.builtin then branch.blocked = true end
        local sources = {}
        addSource(vm, sources, source, target)
        branch.builtin = { sources = sources, functions = { { source = source, target = target, node = node } } }
    else
        if vm.fileDeclarations[source]?['meta:file'] then branch.explicit = true end
        if entry then
            local entries = branch.entries or {}
            branch.entries = entries
            entries[#entries+1] = { source = source, entry = entry }
        else
            local literals = branch.literals or {}
            branch.literals = literals
            literals[#literals+1] = { source = source, target = target, node = node }
        end
    end
end

---@async
---@param vm VM
---@param branch VM.MetaNamespace
---@param source Uri
---@param standard boolean
---@param node integer
local function collectTable(vm, branch, source, standard, node)
    branch.container = true
    local ast = assert(vm.files[source])
    local field = ast.first[node]
    while field do
        local key, value
        if ast.kind[field] == 'table-name' then
            key, value = ast.data[field], ast.first[field]
        elseif ast.kind[field] == 'table-index' then
            local index = ast.first[field]
            local fixed
            key, fixed = fieldKey.literalOf(ast, index)
            if not fixed then branch.blocked = true return end
            value = ast.next[index]
        end
        if type(key) == 'string' and value then
            local child = childOf(branch, key)
            if ast.kind[value] == 'function' then
                collectFunction(vm, child, source, standard, field, value)
            elseif ast.kind[value] == 'table' then
                collectTable(vm, child, source, standard, value)
            else
                child.blocked = true
            end
        end
        field = ast.next[field]
    end
end

---@async
---@param vm VM
---@param root VM.MetaNamespace
---@param name string
---@param source Uri
---@param nodes? integer[]
---@param standard boolean
---@return boolean
local function collect(vm, root, name, source, nodes, standard)
    local graph = assert(vm:getBindings(source))
    local ast = assert(vm.files[source])
    local finish
    for _, target in ipairs(nodes or {}) do
        local write = graph.globalWrites?[target]
        if write then
            local declared = graph.declaredTypes[target]
            if declared and (ast.kind[declared] ~= 'cat-name' or ast.data[declared] ~= 'table') then return false end
            local value = write.initializer
            if finish or write.conditional or type(value) ~= 'number' or graph.castTargets[target] then return false end
            local initializer = fieldKey.defaultInitializer(ast, graph, target, value)
            if ast.kind[initializer] ~= 'table' then return false end
            collectTable(vm, root, source, standard, initializer)
            finish = write.finish
        end
    end
    if graph.environmentCastNames[name] then return false end
    for _, entry in ipairs(graph.globalFieldWrites or {}) do
        if entry.name ~= name or finish and entry.finish <= finish then goto continue end
        local branch = root
        for _, key in ipairs(entry.path) do
            if type(key) ~= 'string' then goto continue end
            branch = childOf(branch, key)
        end
        local write = graph.fieldWritesByNode[entry.target]
        local value = entry.initializer
        if not write or write.scope ~= ast.root or write.conditional or write.loop or type(value) ~= 'number'
        or graph.castTargets[entry.target] or write.methodVisibility and write.methodVisibility ~= 'public' then
            branch.blocked = true
        elseif ast.kind[value] == 'function' then
            collectFunction(vm, branch, source, standard, entry.target, value, entry)
        else
            local initializer = fieldKey.defaultInitializer(ast, graph, entry.target, value)
            if ast.kind[initializer] == 'table' then
                collectTable(vm, branch, source, standard, initializer)
            else
                branch.blocked = true
            end
        end
        ::continue::
    end
    return true
end

---@async
---@param vm VM
---@param name string
---@return VM.MetaNamespace?
local function build(vm, name)
    local globals = vm:getDeclarations('global:' .. name)
    if not globals or vm:getDeclarations('dynamic-member:' .. name) then return nil end
    local standard
    for source in pairs(globals) do
        if builtin(vm, source) then standard = true break end
    end
    if not standard then return nil end
    local sources = {}
    for source in pairs(globals) do sources[#sources+1] = source end
    for source in pairs(vm:getDeclarations('global-member:' .. name) or {}) do
        if not globals[source] then sources[#sources+1] = source end
    end
    table.sort(sources)
    local explicit
    for _, source in ipairs(sources) do
        if not builtin(vm, source) and vm.fileDeclarations[source]?['meta:file'] then explicit = source break end
    end
    if not explicit then return nil end
    ---@type VM.MetaNamespace
    local root = {}
    for _, source in ipairs(sources) do
        if not collect(vm, root, name, source, globals[source], builtin(vm, source)) then return nil end
    end
    for source, nodes in pairs(globals) do
        if not builtin(vm, source) then goto continue end
        local graph = assert(vm:getBindings(source))
        for _, target in ipairs(nodes) do
            local class = graph.classTypes[target]
            if class and graph.globalWrites[target] then
                local classes = vm:getBoundClasses(explicit, source, class)
                local contract = ls.vm.createType(vm.files[source].data[class], classes)
                for key, child in pairs(root.children or {}) do
                    if child.explicit then
                        local broad, status = classExport.declaration(vm, contract, key)
                        if not broad and status == 'found' then child.blocked = true end
                    end
                end
            end
        end
        ::continue::
    end
    if selectMethods(vm, root, root) then return root end
end

--- 按当前工作区的来源缓存同路径内置方法和显式元数据声明。
---@async
---@param vm VM
---@param name string
---@return VM.MetaNamespace?
function M.root(vm, name)
    if not vm.resolveTypeRoot then return nil end
    local cache = vm.metaNamespaces or {}
    vm.metaNamespaces = cache
    if cache[name] == nil then
        cache[name] = false
        cache[name] = build(vm, name) or false
    end
    return cache[name] or nil
end

--- 从元数据构造器中的键反查参与同一全局路径的函数。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@return VM.MetaMethod?
function M.initializer(vm, uri, node)
    if not vm.resolveTypeRoot or not vm.fileDeclarations[uri]?['meta:file'] then return nil end
    local graph = assert(vm:getBindings(uri))
    local ast = assert(vm.files[uri])
    if not fieldKey.functionKey(ast, node) then return nil end
    for target in pairs(graph.globalWrites or {}) do
        local name = ls.vm.sharedGlobalName(graph, ast, target)
        local selected = name and M.root(vm, name)?.initializers?[uri]?[node]
        if selected then return selected end
    end
    for _, entry in ipairs(graph.globalFieldWrites or {}) do
        if ast.kind[entry.initializer] ~= 'table' then goto continue end
        local selected = M.root(vm, entry.name)?.initializers?[uri]?[node]
        if selected then return selected end
        ::continue::
    end
end

--- 在内置库内部沿用库声明，用户文件只看相应的项目候选。
---@param vm VM
---@param uri Uri
---@param branch VM.MetaNamespace
---@return VM.MetaMethod?
function M.select(vm, uri, branch)
    if builtin(vm, uri) then return branch.builtin end
    return branch.project
end

--- 按明确的全局名和静态路径定位元数据方法。
---@async
---@param vm VM
---@param uri Uri
---@param name string
---@param path VM.FlowKey[]
---@return VM.MetaMethod?
function M.path(vm, uri, name, path)
    local branch = M.root(vm, name)
    for _, key in ipairs(path) do
        branch = branch?.children?[key]
        if not branch then return nil end
    end
    if branch then return M.select(vm, uri, branch) end
end

--- 判断外部全局表方法是否应与内置类的实际实现分开。
---@async
---@param vm VM
---@param owner Uri
---@param entry VM.GlobalFieldWrite
---@return boolean
function M.separate(vm, owner, entry)
    if not builtin(vm, owner) then return false end
    return M.path(vm, owner, entry.name, entry.path)?.sources?[owner] ~= nil
end

--- 求值已选中的唯一函数或主签名相同的显式重载组。
---@async
---@param context VM.Evaluation
---@param selected VM.MetaMethod
---@return VM.Value?
---@return boolean
function M.evaluate(context, selected)
    local group = selected.functions
    if not group then return nil, false end
    if group[2] then return metaFunction.evaluate(context, group) end
    return ls.vm.evaluateNode(context, group[1].source, group[1].node)
end

return M
