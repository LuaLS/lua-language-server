local guide = require 'parser.guide'
local methodReferences = require 'vm.method-references'
local fieldKey = require 'vm.field-key'

local declarationKinds = {
    ['name']         = true,
    ['param']        = true,
    ['vararg-param'] = true,
}

local fieldKinds = {
    ['field']       = true,
    ['safe-field']  = true,
    ['method']      = true,
    ['safe-method'] = true,
}

--- 识别方括号内的固定数字下标，保留负号和括号的范围。
---@param ast LuaParser.Ast
---@param node integer
---@return integer?
local function numericKey(ast, node)
    local key = ast.next[ast.first[node]]
    if key and type(fieldKey.literalOf(ast, key)) == 'number' then return key end
end

--- 从光标覆盖的节点里选取最内层的字段名或其他可导航符号。
---@param param Feature.References.Param|Feature.Implementation.Param|Feature.Definition.Param
---@param kinds string[]
---@return integer?
local function symbolNode(param, kinds)
    local ast = param.snapshot
    for _, node in ipairs(param.sources) do
        local kind = ast.kind[node]
        local key
        if kind == 'table-index' then
            key = ast.first[node]
            if ast.kind[key] ~= 'string' then goto continue end
        elseif fieldKinds[kind] or kind == 'index' then
            if ast.kind[ast.first[node]] == 'unpack-source' then goto continue end
            key = ast.next[ast.first[node]]
            if ast.kind[key] ~= 'string' and ast.kind[key] ~= 'field-name' then goto continue end
        end
        if key then
            local start, finish = guide.getRange(ast, key)
            if start <= param.offset and param.offset <= finish then return node end
        end
        ::continue::
    end
    for _, kind in ipairs(kinds) do
        for _, node in ipairs(param.sources) do
            if ast.kind[node] == kind then return node end
        end
    end
end

--- 查找包含指定位置的最内层表构造。
---@param ast LuaParser.Ast
---@param offset integer
---@return integer?
local function enclosingTable(ast, offset)
    local found, foundSize
    for node, kind in ipairs(ast.kind) do
        if kind == 'table' then
            local start, finish = guide.getRange(ast, node)
            if start <= offset and offset <= finish then
                local size = finish - start
                if not foundSize or size < foundSize then
                    found, foundSize = node, size
                end
            end
        end
    end
    return found
end

--- 表的原始归属取自声明绑定，不能用随后赋值更新过的 initializers。
---@param ast LuaParser.Ast
---@param graph? VM.Graph
---@param offset integer
---@return integer?
---@return integer? literal
local function tableOwner(ast, graph, offset)
    if not graph then
        return nil
    end
    local node = enclosingTable(ast, offset)
    if not node then
        return nil
    end
    for declaration, initializer in pairs(graph.declaredInitializers) do
        if initializer == node then
            return declaration, node
        end
    end
    return nil, node
end

---@async
---@param param Feature.References.Param|Feature.Implementation.Param
---@param node integer
---@return VM.Type?
local function recordAt(param, node)
    local value, ready = param.vm:evaluate(param.uri, node)
    if not ready then return nil end
    local expanded, resolved = ls.vm.expandAliases(value)
    if resolved then return ls.vm.asType(expanded) end
end

--- 调用中的表构造只有在返回值保留同一原表时才属于结果绑定。
---@async
---@param param Feature.References.Param|Feature.Implementation.Param
---@param graph? VM.Graph
---@param offset integer
---@return integer?
local function fieldTableOwner(param, graph, offset)
    local ast = param.snapshot
    local owner, literal = tableOwner(ast, graph, offset)
    if owner or not literal or not graph then return owner end
    for binding, init in pairs(graph.declaredInitializers) do
        if type(init) == 'number' and ast.kind[init] == 'call' and ast.kind[binding] == 'name' then
            local first, last = guide.getRange(ast, init)
            if first <= offset and offset < last then
                local record = recordAt(param, init)
                local source = record?.original and param.vm.tableSources[record.original]
                if source and source.uri == param.uri and source.node == literal then return binding end
            end
        end
    end
end

---@param param Feature.References.Param|Feature.Implementation.Param
---@param nodeId integer
---@param action Feature.ProviderActions<Location>
---@return fun(start: integer, finish: integer)
---@return integer start
---@return integer finish
local function localLocations(param, nodeId, action)
    local start, finish = guide.getRange(param.snapshot, nodeId)
    ---@type Range
    local originRange = { start, finish }
    return function (targetStart, targetFinish)
        action.push {
            uri = param.uri,
            range = { targetStart, targetFinish },
            originRange = originRange,
        }
    end, start, finish
end

---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph?
---@param node integer
---@return integer?
local function localBinding(vm, uri, ast, graph, node)
    local declaration = graph?.definitions[node]
    if declaration or graph?.environments[node] ~= nil then return declaration end
    local start = guide.getRange(ast, node)
    return vm:getVisibleLocals(uri, start)[ast.data[node]]
end

--- 拼接静态接收者的字段路径。
---@param prefix (string|number|boolean)[]
---@param suffix (string|number|boolean)[]
---@return (string|number|boolean)[]
local function appendFieldPath(prefix, suffix)
    local combined = {}
    for _, key in ipairs(prefix) do
        combined[#combined+1] = key
    end
    for _, key in ipairs(suffix) do
        combined[#combined+1] = key
    end
    return combined
end

--- 沿读点可达的全部别名来源确认唯一的共享全局名和静态路径。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph?
---@param receiver integer
---@return string? name
---@return (string|number|boolean)[]? path
local function sharedGlobalFieldPath(vm, uri, ast, graph, receiver)
    if ast.kind[receiver] == 'unpack-source' then receiver = ast.data[receiver] end
    if not graph then
        return nil
    end
    local root, path = ls.vm.fieldPathRoot(ast, receiver)
    if type(root) ~= 'number' then
        return nil
    end

    ---@type { node?: integer, path?: (string|number|boolean)[], declaration?: integer, exit?: true }[]
    local pending = { { node = root, path = path or {} } }
    local seen = {}
    local resolvedName
    local resolvedPath
    while #pending > 0 do
        local task = pending[#pending]
        pending[#pending] = nil
        if task.exit then
            seen[assert(task.declaration)] = nil
        else
            local currentNode = assert(task.node)
            local currentPath = assert(task.path)
            local declaration = localBinding(vm, uri, ast, graph, currentNode)
            if not declaration then
                local name = ls.vm.sharedGlobalName(graph, ast, currentNode)
                if ast.data[currentNode] == '_ENV' and graph.environments[currentNode] == true
                and not graph.environmentBindings[currentNode] then
                    name = table.remove(currentPath, 1)
                end
                if type(name) ~= 'string' then
                    return nil
                end
                local isShared
                for source, nodes in pairs(vm:getDeclarations('global:' .. name) or {}) do
                    local sourceGraph = vm:getBindings(source)
                    for _, target in ipairs(nodes) do
                        if sourceGraph?.globalWrites?[target] then
                            isShared = true
                            break
                        end
                    end
                    if isShared then
                        break
                    end
                end
                if not isShared
                or resolvedName and resolvedName ~= name
                or resolvedPath and not ls.vm.fieldPathsEqual(resolvedPath, currentPath) then
                    return nil
                end
                resolvedName = name
                resolvedPath = currentPath
            else
                if seen[declaration] then
                    return nil
                end
                seen[declaration] = true
                pending[#pending+1] = { exit = true, declaration = declaration }
                local flow = graph.flowReady and graph or assert(vm:getNodeGraph(uri, currentNode))
                local sources = flow.valueReads[currentNode]
                local branches = {}
                if sources ~= nil then
                    if sources == false or #sources == 0 then
                        return nil
                    end
                    for _, source in ipairs(sources) do
                        local initializer = flow.declaredInitializers[source]
                        local nextRoot, nextPath
                        if type(initializer) == 'number' then
                            nextRoot, nextPath = ls.vm.fieldPathRoot(ast, initializer)
                        end
                        if type(nextRoot) ~= 'number' then
                            return nil
                        end
                        branches[#branches+1] = {
                            node = nextRoot,
                            path = appendFieldPath(nextPath or {}, currentPath),
                        }
                    end
                else
                    if flow.reassignedLocals[declaration] or flow.capturedWrites[declaration] then
                        return nil
                    end
                    local initializer = flow.initializers[declaration]
                                     or flow.declaredInitializers[declaration]
                    local nextRoot, nextPath
                    if type(initializer) == 'number' then
                        nextRoot, nextPath = ls.vm.fieldPathRoot(ast, initializer)
                    end
                    if type(nextRoot) ~= 'number' then
                        return nil
                    end
                    branches[#branches+1] = {
                        node = nextRoot,
                        path = appendFieldPath(nextPath or {}, currentPath),
                    }
                end
                for index = #branches, 1, -1 do
                    pending[#pending+1] = branches[index]
                end
            end
        end
    end

    return resolvedName, resolvedPath
end

--- 按读点的唯一写入解析局部接收者，保留其余的静态路径。
---@param param { vm: VM, uri: Uri, snapshot: LuaParser.Ast }
---@param graph VM.Graph?
---@param receiver integer
---@return integer? declaration
---@return (string|number|boolean)[]? path
---@return integer? root
local function fieldDeclaration(param, graph, receiver)
    local ast = param.snapshot
    if ast.kind[receiver] == 'unpack-source' then receiver = ast.data[receiver] end
    if not receiver then
        return nil, nil
    end
    local root, path = ls.vm.fieldPathRoot(ast, receiver)
    if type(root) ~= 'number' then
        return nil, nil
    end
    local declaration = localBinding(param.vm, param.uri, ast, graph, root)
    local currentPath = path or {}
    local seen = {}
    while declaration do
        if seen[declaration] then
            return nil, currentPath
        end
        seen[declaration] = true
        local sources = graph?.valueReads?[root]
        local source
        local initializer
        if sources ~= nil then
            if sources == false or #sources ~= 1 then
                return nil, currentPath
            end
            source = sources[1]
            initializer = graph?.declaredInitializers?[source]
        else
            if graph?.reassignedLocals?[declaration] or graph?.capturedWrites?[declaration] then
                return nil, currentPath
            end
            initializer = graph?.initializers?[declaration]
                       or graph?.declaredInitializers?[declaration]
        end
        if type(initializer) ~= 'number' then
            return source or declaration, currentPath
        end
        local nextRoot, nextPath = ls.vm.fieldPathRoot(ast, initializer)
        if type(nextRoot) ~= 'number' then
            return source or declaration, currentPath
        end
        currentPath = appendFieldPath(nextPath or {}, currentPath)
        root = nextRoot
        declaration = localBinding(param.vm, param.uri, ast, graph, root)
    end
    return nil, currentPath, root
end

--- 直接读取后备表的唯一具名构造键时，按该表的局部绑定归组。
---@async
---@param param Feature.References.Param|Feature.Implementation.Param
---@param graph VM.Graph?
---@param node integer
---@param key string
---@param owners? table<integer, integer|false>
---@return integer? declaration
---@return VM.FlowKey[]? path
---@return integer? root
local function fieldBinding(param, graph, node, key, owners)
    local ast = param.snapshot
    local receiver = ast.first[node]
    if not receiver then return nil end
    local owner, path, root = fieldDeclaration(param, graph, receiver)
    if not owner or not graph or path?[1] ~= nil or graph.fieldWritesByNode[node] then
        return owner, path, root
    end
    if not ls.vm.callResultOrigin(ast, graph, receiver) then return owner, path, root end
    local record = recordAt(param, receiver)
    if record and record.fallback and record.original and not record.classes
    and not ls.vm.recordFieldSources(record.original, key) then
        local sources = ls.vm.recordFieldSources(record, key)
        local nodes = sources?[param.uri]
        if nodes and #nodes == 1 and not next(sources, next(sources)) then
            local source = nodes[1]
            if ast.kind[source] == 'table-name' or ast.kind[source] == 'string' then
                local inherited = owners?[source]
                if inherited == nil then
                    inherited = tableOwner(ast, graph, guide.getRange(ast, source)) or false
                    if owners then owners[source] = inherited end
                end
                if inherited then return inherited end
            end
        end
    end
    return owner, path, root
end

--- 同一局部接收者另有未归入方法定义的写入时，保留词法范围。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param writes? integer[]
---@param methods? integer[]
---@return boolean
local function conflictingFieldWrite(vm, uri, node, writes, methods)
    if not writes then return false end
    local ast = assert(vm.files[uri])
    local receiver = ast.first[node]
    if not receiver then return false end
    local graph = vm:getGraph(uri)
    local context = { vm = vm, uri = uri, snapshot = ast }
    local binding, path = fieldDeclaration(context, graph, receiver)
    if not binding then return false end
    for _, target in ipairs(writes) do
        local other = ast.first[target]
        if not other then goto continue end
        if methods then
            for _, name in ipairs(methods) do
                if name == ast.next[other] then goto continue end
            end
        end
        local owner, keys = fieldDeclaration(context, graph, other)
        if binding == owner and ls.vm.fieldPathsEqual(path or {}, keys or {}) then return true end
        ::continue::
    end
    return false
end

--- 遍历同一文件中属于相同接收者和静态路径的具名字段。
---@async
---@param param Feature.References.Param|Feature.Implementation.Param
---@param graph VM.Graph?
---@param key string
---@param declaration? integer
---@param root? integer
---@param path? VM.FlowKey[]
---@param visit fun(node: integer, name: integer)
local function eachLocalField(param, graph, key, declaration, root, path, visit)
    if not graph or not declaration and not root then return end
    local ast = param.snapshot
    local owners = {}
    for node, kind in ipairs(ast.kind) do
        if fieldKinds[kind] or kind == 'index' then
            local receiver = ast.first[node]
            local name = receiver and ast.next[receiver]
            if not receiver or not name or ls.vm.getFixedFieldKey(ast, receiver) ~= key then goto continue end
            local other, keys, otherRoot = fieldBinding(param, graph, node, key, owners)
            if not ls.vm.fieldPathsEqual(keys or {}, path or {}) then goto continue end
            if declaration then
                if other ~= declaration then goto continue end
            elseif not otherRoot or not root or ast.data[otherRoot] ~= ast.data[root]
            or graph.environments[otherRoot] ~= graph.environments[root]
            or graph.environmentBindings[otherRoot] ~= graph.environmentBindings[root] then
                goto continue
            end
            visit(node, name)
        elseif declaration and path?[1] == nil and (kind == 'table-name' or kind == 'table-index') then
            local name = kind == 'table-name' and node or ast.first[node]
            if not name or ast.data[name] ~= key or kind == 'table-index' and ast.kind[name] ~= 'string' then
                goto continue
            end
            local owner = fieldTableOwner(param, graph, guide.getRange(ast, node))
            if owner == declaration then visit(node, name) end
        end
        ::continue::
    end
end

--- 补入求值确认的表构造器键，转到实现时同时报告函数初值。
---@async
---@param param Feature.References.Param|Feature.Implementation.Param
---@param node integer
---@param push fun(location: Location)
---@param withValue boolean
---@param methods? VM.Declarations
local function pushTableFields(param, node, push, withValue, methods)
    local definitions = methods or param.vm:getFieldDefinitions(param.uri, node, true)
    if not definitions then return end
    local start, finish = guide.getRange(param.snapshot, node)
    ---@type Range
    local origin = { start, finish }
    for uri, targets in pairs(definitions) do
        local ast = assert(param.vm.files[uri])
        for _, target in ipairs(targets) do
            local value
            local first, last = guide.getRange(ast, target)
            if ast.kind[target] == 'table-name' then
                last = first + #ast.data[target]
                value = ast.first[target]
            elseif ast.kind[target] == 'string' and ast.next[target] then
                value = ast.next[target]
            else
                goto continue
            end
            if not methods then push { uri = uri, range = { first, last }, originRange = origin } end
            if withValue and value and ast.kind[value] == 'function' then
                local left, right = guide.getRange(ast, value)
                push { uri = uri, range = { left, right }, originRange = origin }
            end
            ::continue::
        end
    end
end

return {
    symbolNode            = symbolNode,
    classFieldOwner       = methodReferences.classFieldOwner,
    eachLocalField        = eachLocalField,
    pushTableFields       = pushTableFields,
    appendFieldPath       = appendFieldPath,
    sharedGlobalFieldPath = sharedGlobalFieldPath,
    fieldDeclaration      = fieldDeclaration,
    fieldBinding          = fieldBinding,
    conflictingFieldWrite = conflictingFieldWrite,
    declarationKinds      = declarationKinds,
    fieldKinds            = fieldKinds,
    numericKey            = numericKey,
    tableOwner            = tableOwner,
    fieldTableOwner       = fieldTableOwner,
    localLocations        = localLocations,
}
