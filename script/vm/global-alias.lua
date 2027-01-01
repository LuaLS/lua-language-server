local guide = require 'parser.guide'
local declarations = require 'vm.declarations'
local preference = require 'vm.global-preference'
local metaMember = require 'vm.meta-member'

local M = {}

---@class VM.GlobalAlias
---@field replaced? integer

---@class VM.GlobalAliasGroup
---@field names table<string, VM.GlobalAlias>
---@field snapshot? table<string, VM.GlobalAlias>

--- 从顶层局部别名的静态写入中筛出仍然指向指定全局表的子表字段。
---@param vm VM
---@param uri Uri
---@param name string
---@param nodes integer[]
---@return VM.GlobalFieldWrite[]
function M.localMembers(vm, uri, name, nodes)
    local ast = assert(vm.files[uri])
    local graph = assert(vm:getBindings(uri))
    local entries = {}
    if graph.fieldScopeHasJumps[ast.root] or graph.environmentCastNames[name] then return entries end
    local replaced = {}
    for _, write in ipairs(graph.fieldWrites) do
        local receiver = ast.first[write.target]
        if ast.kind[receiver] == 'read' then
            local binding = graph.definitions[receiver]
            local origin = binding and graph.declaredInitializers[binding]
            if type(origin) == 'number' and ls.vm.sharedGlobalName(graph, ast, origin) == name then
                local key = ls.vm.getFixedFieldKey(ast, receiver)
                if key == nil then return entries end
                replaced[key] = true
            end
        end
    end
    for _, target in ipairs(nodes) do
        local write = graph.fieldWritesByNode[target]
        if not write or write.scope ~= ast.root or write.conditional or write.loop then goto continue end
        local root, path = declarations.environmentRoot(ast, target)
        local binding = root and graph.definitions[root]
        if not binding or not path or path[2] == nil or replaced[path[1]] or graph.reassignedLocals[binding]
        or graph.capturedWrites[binding] or graph.declaredTypes[binding] or graph.castTargets[binding] then goto continue end
        local class = graph.classTypes[binding]
        if class and (ast.data[class] ~= name or graph.localTypes?[name]) then goto continue end
        local source = graph.declaredInitializers[binding]
        if type(source) ~= 'number' or ls.vm.sharedGlobalName(graph, ast, source) ~= name then goto continue end
        entries[#entries+1] = {
            target = target, name = name, path = path, finish = write.finish,
            initializer = write.initializer, returnIndex = write.returnIndex,
        }
        ::continue::
    end
    return entries
end

--- 记录顶层固定字段写入时仍指向同一张原表的全局名字。
---@param ast LuaParser.Ast
---@param graph VM.Graph
function M.bind(ast, graph)
    if not graph.globalFieldWrites[1] or graph.fieldScopeHasJumps[ast.root] then return end
    local hasAlias = false
    for _, write in pairs(graph.globalWrites) do
        if ast.kind[write.initializer] == 'read' and not write.conditional then
            hasAlias = true
            break
        end
    end
    if not hasAlias then return end
    local targets = {}
    for target in pairs(graph.globalWrites) do
        targets[#targets+1] = target
    end
    table.sort(targets, function (a, b)
        return graph.globalWrites[a].finish < graph.globalWrites[b].finish
    end)
    ---@type table<string, VM.GlobalAliasGroup>
    local groups = {}
    ---@param index integer
    local function assign(index)
        local target = targets[index]
        local write = graph.globalWrites[target]
        local name = ls.vm.sharedGlobalName(graph, ast, target) or declarations.environmentName(ast, target)
        if not name then return end
        local current = groups[name]
        if current then
            current.names[name].replaced = write.finish
            current.names[name] = nil
            current.snapshot = nil
            groups[name] = nil
        end
        if write.conditional or graph.environmentCastNames[name]
        or graph.globalWrites[targets[index-1]]?.finish == write.finish
        or graph.globalWrites[targets[index+1]]?.finish == write.finish then return end
        local node = write.initializer
        ---@type VM.GlobalAliasGroup?
        local group
        if type(node) ~= 'number' then return end
        if ast.kind[node] == 'table' then
            group = { names = {} }
        elseif ast.kind[node] == 'read' then
            group = groups[ls.vm.sharedGlobalName(graph, ast, node)]
        end
        if group then
            group.names[name] = {}
            group.snapshot = nil
            groups[name] = group
        end
    end
    local index = 1
    for _, entry in ipairs(graph.globalFieldWrites) do
        local write = graph.fieldWritesByNode[entry.target]
        if not write or write.scope ~= ast.root or write.conditional or write.loop then goto continue end
        while targets[index] and graph.globalWrites[targets[index]].finish < entry.finish do
            assign(index)
            index = index + 1
        end
        local group = groups[entry.name]
        if group then
            if not group.snapshot then
                local names = {}
                for name, alias in pairs(group.names) do
                    names[name] = alias
                end
                group.snapshot = names
            end
            entry.aliases = group.snapshot
        end
        ::continue::
    end
    for remaining = index, #targets do
        ---@cast remaining integer
        assign(remaining)
    end
end

--- 判断全局字段写入是否属于读点处的原表，其他文件按初始化完成处理。
---@param entry VM.GlobalFieldWrite
---@param name string
---@param offset? integer
---@return boolean
function M.matches(entry, name, offset)
    if entry.name == name then return true end
    local alias = entry.aliases?[name]
    if not alias then return false end
    return not alias.replaced or (offset or math.maxinteger) < alias.replaced
end

---@class VM.Graph
---@field sharedSubtableWrites? table<string, table<string|false, integer>>

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@param writing? boolean
---@param nested? boolean
---@return integer?
---@return string?
---@return VM.FlowKey?
---@return string[]?
local function sharedSource(ast, graph, node, writing, nested)
    local key, path
    while node do
        local kind = ast.kind[node]
        if kind == 'paren' then
            node = ast.first[node]
        elseif (writing or nested) and (kind == 'field' or kind == 'index' or kind == 'method') then
            node = ast.first[node]
            if not node then return nil end
            key = ls.vm.getFixedFieldKey(ast, node)
            if nested then
                if type(key) ~= 'string' then return nil end
                path = path or {}
                path[#path+1] = key
            end
        elseif kind == 'read' then
            local binding = graph.definitions[node]
            if not binding then
                local name = ls.vm.sharedGlobalName(graph, ast, node)
                if path and ast.data[node] == '_ENV' and graph.environments[node] == true and not graph.environmentBindings[node] then
                    name = table.remove(path)
                    key = path[#path]
                end
                if name and not graph.environmentCastNames[name] then return node, name, key, path end
                return nil
            end
            if  graph.declaredTypes[binding] or graph.classTypes[binding] or graph.parameters[binding]
            or  graph.capturedWrites[binding] or graph.castTargets[binding] or graph.implicitMethodReads[node] then
                return nil
            end
            if graph.reassignedLocals[binding] then graph:resolvePendingFlow(ast, node) end
            local sources = graph.valueReads[node]
            if sources == false or sources?[2] or graph.reassignedLocals[binding] and not sources then return nil end
            local source = graph.declaredInitializers[sources?[1] or binding]
            if type(source) ~= 'number' or guide.getRange(ast, source) >= guide.getRange(ast, node) then return nil end
            node = source
        else
            return nil
        end
    end
end

--- 找到模块导出引用的共享根表，局部别名须来自未改写的静态路径。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param result integer
---@return integer?
function M.exportRoot(vm, uri, ast, result)
    local graph = assert(vm:getBindings(uri))
    local root = ls.vm.fieldPathRoot(ast, result)
    local original = root
    while root and graph.definitions[root] do
        local binding = graph.definitions[root]
        if graph.declaredTypes[binding] or graph.classTypes[binding] or graph.reassignedLocals[binding]
        or graph.capturedWrites[binding] or graph.castTargets[binding] or graph.parameters[binding] then return nil end
        local init = graph.declaredInitializers[binding]
        if type(init) ~= 'number' or guide.getRange(ast, init) >= guide.getRange(ast, root) then return nil end
        while ast.kind[init] == 'paren' do init = ast.first[init] end
        root = ls.vm.fieldPathRoot(ast, init)
    end
    local name = root and ls.vm.sharedGlobalName(graph, ast, root)
    if not name or graph.environmentCastNames[name] or vm:getDeclarations('dynamic-member:' .. name) then return nil end
    if root ~= original then
        local first = guide.getRange(ast, root)
        local last = guide.getRange(ast, result)
        for _, write in ipairs(graph.fieldWrites) do
            if write.finish > first and write.finish <= last then
                local _, owner = sharedSource(ast, graph, write.target, true)
                if owner == name then return nil end
            end
        end
    end
    return root
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param name string
---@param key string
---@param point? integer
---@return boolean
local function locallyWritten(ast, graph, name, key, point)
    if not graph.fieldWrites[1] then return false end
    local writes = graph.sharedSubtableWrites
    if not writes then
        writes = {}
        for _, write in ipairs(graph.fieldWrites) do
            local _, owner, first = sharedSource(ast, graph, write.target, true)
            if not owner then goto continue end
            if first == nil or type(first) == 'string' then
                local keys = writes[owner] or {}
                local field = first or false
                keys[field] = math.min(keys[field] or math.maxinteger, write.finish)
                writes[owner] = keys
            end
            ::continue::
        end
        graph.sharedSubtableWrites = writes
    end
    local keys = writes[name]
    if not keys then return false end
    local finish = math.min(keys[key] or math.maxinteger, keys[false] or math.maxinteger)
    return finish < math.maxinteger and (not point or finish <= guide.getRange(ast, point))
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver integer
---@return VM.MetaNamespace?
---@return string?
---@return string?
local function namespace(vm, uri, ast, receiver)
    if not vm.resolveTypeRoot then return nil end
    local graph = assert(vm:getBindings(uri))
    local _, name, first, path = sharedSource(ast, graph, receiver, false, true)
    if not name then return nil end
    local branch = metaMember.root(vm, name)
    if branch and path then
        for index = #path, 1, -1 do
            branch = branch.children?[path[index]]
            if not branch then return nil end
        end
    end
    return branch, name, type(first) == 'string' and first or nil
end

---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param name string
---@param receiver integer
---@param first string?
---@param branch VM.MetaNamespace
---@param key string
---@return VM.MetaMethod?
local function visibleMethod(vm, uri, ast, name, receiver, first, branch, key)
    local selected = metaMember.select(vm, uri, branch)
    if not selected then return nil end
    if not selected.sources[uri] then
        local graph = assert(vm:getBindings(uri))
        if locallyWritten(ast, graph, name, first or key, receiver) then return nil end
        for _, target in ipairs(vm.fileDeclarations[uri]?['global:' .. name] or {}) do
            local write = graph.globalWrites?[target]
            if write and write.finish <= guide.getRange(ast, receiver) then return nil end
        end
    end
    return selected
end

--- 从共享全局表或稳定别名选择当前静态路径实际使用的元数据方法。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@return VM.MetaMethod?
function M.metaMethod(vm, uri, ast, node)
    local receiver = ast.first[node]
    if not receiver or not vm.resolveTypeRoot then return nil end
    local key = ls.vm.getFixedFieldKey(ast, receiver)
    if type(key) ~= 'string' then return nil end
    local parent, name, first = namespace(vm, uri, ast, receiver)
    local branch = parent?.children?[key]
    if branch and name then return visibleMethod(vm, uri, ast, name, receiver, first, branch, key) end
end

--- 用同一组可见方法更新字段补全，保留无关的类字段。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver integer
---@param names table<string, true>
---@param records table<string, VM.RecordField[]>
---@param only? string
function M.completeMetaMethods(context, uri, ast, receiver, names, records, only)
    local vm = context.vm
    local parent, name, first = namespace(vm, uri, ast, receiver)
    if not name or not parent?.children then return end
    for key, branch in pairs(parent.children) do
        if only and key ~= only then goto continue end
        local selected = visibleMethod(vm, uri, ast, name, receiver, first, branch, key)
        if selected then
            names[key] = true
            local value, known = metaMember.evaluate(context, selected)
            records[key] = { { name = key, value = known and value or ls.vm.typeValue('any'), sources = selected.sources } }
        end
        ::continue::
    end
end

--- 收集共享类全局名下无注解表的直接方法位置，不扩展类实例的成员。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver integer
---@param key string
---@param class? string 已确定的读点类名，引用核对全部声明时省略
---@return VM.Declarations?
---@return VM.GlobalPreference?
function M.sharedMethods(vm, uri, ast, receiver, key, class)
    if ast.kind[receiver] ~= 'read' then return nil end
    local graph = assert(vm:getNodeGraph(uri, receiver))
    local _, name = sharedSource(ast, graph, receiver)
    if not name then return nil end
    local preferred = preference.get(vm, class and uri or nil, name)
    if not preferred or not preferred.tables or class and preferred.class ~= class then return nil end
    local candidates = vm:getDeclarations('field-write:' .. key)
    if not candidates or vm:getDeclarations('dynamic-member:' .. name) then return nil end
    local priority = vm.resolveTypeRoot?(preferred.source)?.priority or 0
    local locations
    for source, binding in pairs(preferred.tables) do
        if not candidates[source] or (vm.resolveTypeRoot?(source)?.priority or 0) ~= priority then goto continue end
        local target = assert(vm.files[source])
        local owner = assert(vm:getBindings(source))
        local first = assert(owner.globalWrites[binding]).finish
        local fields
        for _, node in ipairs(candidates[source]) do
            local entry = owner.globalFieldWritesByNode[node]
            if not entry or entry.name ~= name or #entry.path ~= 1 or entry.finish <= first then goto nextNode end
            local write = owner.fieldWritesByNode[node]
            if not write or write.conditional or write.loop or write.scope ~= target.root
            or target.kind[entry.initializer] ~= 'function' then goto continue end
            fields = fields or {}
            fields[#fields+1] = target.next[target.first[node]]
            ::nextNode::
        end
        if fields then
            locations = locations or {}
            locations[source] = fields
        end
        ::continue::
    end
    return locations, preferred
end

--- 沿稳定来源读取全局类表的子表、跨文件重写的签名及同值常量。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param base? VM.Value
---@param key? VM.Value
---@param navigation? boolean
---@return VM.RecordField?
function M.classField(context, uri, ast, node, base, key, navigation)
    if type(key) ~= 'string' or not ls.vm.asType(base)?.classes then return nil end
    local receiver = ast.first[node]
    if not receiver or ast.kind[receiver] ~= 'read' then return nil end
    local vm = context.vm
    local graph = assert(vm:getNodeGraph(uri, node))
    local direct = not graph.definitions[receiver]
    if graph.fieldWritesByNode[node] then return nil end
    if direct then
        if not navigation then return nil end
        local definitions = vm:getDeclarations('field-write:' .. key)
        if not definitions or not next(definitions, next(definitions)) then return nil end
    end
    local origin, name = sharedSource(ast, graph, receiver)
    if not origin or not name or locallyWritten(ast, graph, name, key) then return nil end
    local value, complete = ls.vm.evaluateFieldReceiver(context, uri, origin, key)
    if not complete then
        local plan = context.cache.externalFieldPlans[name]?.plan
        local first = plan?.members?[key]?[1]
        if first and first.alternatives and #first.entry.path == 1 and first.sources
        and plan?.preferred?.class == ls.vm.asType(base)?.type and not vm.fileDeclarations[uri]?['global:' .. name]
        and vm:getDeclaredClassFieldStatus(base, key) == 'missing' then
            return { name = key, value = ls.vm.typeValue('any'), sources = first.sources }
        end
        return nil
    end
    local record = ls.vm.asType(value)
    if not record or not record.inferredFields then return nil end
    for _, field in ipairs(record.fields or {}) do
        if field.name == key then
            if field.sources and next(field.sources, next(field.sources)) then
                if not direct and ls.vm.isSignature(field.value) then return field end
                if field.value ~= nil and type(field.value) ~= 'table'
                and vm:getDeclaredClassFieldStatus(base, key) == 'missing' then return field end
            end
            if direct then return nil end
            local child = ls.vm.asType(field.value)
            if child and (child.inferredFields or child.exportRecord and ls.vm.isBroadTable(child))
            and vm:getDeclaredClassFieldStatus(base, key) == 'missing' then
                return field
            end
            break
        end
    end
end

return M
