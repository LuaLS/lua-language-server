local M = {}

---@alias VM.MetaFunction { source: Uri, node: integer, target: integer }

---@async
---@param vm VM
---@param left Uri
---@param right Uri
---@param name string
---@return boolean
local function sameTypeName(vm, left, right, name)
    if left == right then return true end
    if vm.graphs[left]?.localTypes?[name] or vm.graphs[right]?.localTypes?[name] then return false end
    if vm.resolveTypeRoot?(left) == vm.resolveTypeRoot?(right) then return true end
    local a, _, pendingA = vm:getTypeDeclarations(left, name)
    local b, _, pendingB = vm:getTypeDeclarations(right, name)
    if pendingA or pendingB or #a ~= #b then return false end
    for index, entry in ipairs(a) do
        if entry.uri ~= b[index].uri or entry.node ~= b[index].node then return false end
    end
    return true
end

---@async
---@param vm VM
---@param left Uri
---@param right Uri
---@param x integer
---@param y integer
---@return boolean
local function sameNode(vm, left, right, x, y)
    local a, b = assert(vm.files[left]), assert(vm.files[right])
    while a.kind[x] == 'cat-described' or a.kind[x] == 'cat-paren' do x = a.first[x] end
    while b.kind[y] == 'cat-described' or b.kind[y] == 'cat-paren' do y = b.first[y] end
    if a.kind[x] ~= b.kind[y] or a.data[x] ~= b.data[y] then return false end
    if a.kind[x] == 'cat-param' and a.variadicElements?[x] ~= b.variadicElements?[y] then return false end
    if a.kind[x] == 'cat-name' and not sameTypeName(vm, left, right, a.data[x]) then return false end
    local u, v = a.first[x], b.first[y]
    while u and v do
        if not sameNode(vm, left, right, u, v) then return false end
        u, v = a.next[u], b.next[v]
    end
    return u == v
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fn integer
---@return table<string|integer, integer>?
local function mainSignature(ast, graph, fn)
    local annotation = graph.signatures[fn]
    local group = ast.annotationGroups[annotation]
    if not group then return nil end
    local nodes = { ast.first[fn] }
    local overloaded = false
    while annotation and ast.annotationGroups[annotation] == group do
        local kind = ast.kind[annotation]
        if not ast.trailingAnnotations[annotation] then
            if kind == 'cat-overload' then
                overloaded = true
            elseif kind == 'cat-param' then
                local entry = ast.first[annotation]
                local name = ast.data[ast.first[entry]]
                if not name or nodes[name] then return nil end
                nodes[name] = entry
            elseif kind ~= 'cat-diagnostic' and kind ~= 'cat-tag' and kind ~= 'cat-narrow' then
                nodes[#nodes+1] = annotation
            end
        end
        annotation = ast.next[annotation]
    end
    if overloaded then return nodes end
end

---@async
---@param vm VM
---@param left VM.MetaFunction
---@param right Uri
---@param fn integer
---@return boolean
local function sameNarrowing(vm, left, right, fn)
    local x = vm.graphs[left.source]?.narrowSignatures[left.node]
    local y = vm.graphs[right]?.narrowSignatures[fn]
    if not x or not y then return x == y end
    for index, a in pairs(x) do
        local b = y[index]
        if not b or a.truthy ~= b.truthy then return false end
        local types, others = a.types or {}, b.types or {}
        if #types ~= #others then return false end
        for i, node in ipairs(types) do
            local other = others[i]
            if not other or not sameNode(vm, left.source, right, node, other) then return false end
        end
    end
    for index in pairs(y) do
        if not x[index] then return false end
    end
    return true
end

---@async
---@param vm VM
---@param first VM.MetaFunction
---@param source Uri
---@param fn integer
---@return boolean
local function sameMain(vm, first, source, fn)
    local left = first.source
    local a, b = assert(vm.graphs[left]), assert(vm.graphs[source])
    if (a.methodSignatures[first.node] ~= nil) ~= (b.methodSignatures[fn] ~= nil) then return false end
    local x = mainSignature(assert(vm.files[left]), a, first.node)
    local y = mainSignature(assert(vm.files[source]), b, fn)
    if not x or not y then return false end
    for key, node in pairs(x) do
        if not y[key] or not sameNode(vm, left, source, node, y[key]) then return false end
        y[key] = nil
    end
    return not next(y) and sameNarrowing(vm, first, source, fn)
end

---@async
---@param vm VM
---@param group VM.MetaFunction[]
---@param source Uri
---@param target integer
---@return boolean
local function add(vm, group, source, target)
    local graph = vm:getBindings(source)
    local groups = graph?.metaOverloads
    if not graph or not groups then return false end
    local ast = assert(vm.files[source])
    local field = graph.fieldWritesByNode[target]
    local write = graph.globalWrites[target] or field
    if  not write or write.conditional or graph.declaredTypes[target]
    or  field and (field.declaredType or field.scope ~= ast.root or field.loop
    or  field.methodVisibility and field.methodVisibility ~= 'public') then
        return false
    end
    local fn = write.initializer
    if type(fn) ~= 'number' or ast.kind[fn] ~= 'function' then return false end
    local item = { source = source, node = fn, target = target }
    local first = group[1] or item
    if group[1] and not sameMain(vm, first, source, fn) then return false end
    for _, other in ipairs(groups[fn] or {}) do
        if other ~= fn and not sameMain(vm, first, source, other) then return false end
    end
    group[#group+1] = item
    return true
end

--- 对同一静态字段的所有外部写入检查元数据重载条件。
---@async
---@param vm VM
---@param first VM.SharedMember
---@param others VM.SharedMember[]
---@return VM.MetaFunction[]?
function M.fields(vm, first, others)
    local group = {}
    if not add(vm, group, first.source, first.entry.target) then return nil end
    for _, other in ipairs(others) do
        if other.entry.name ~= first.entry.name or not add(vm, group, other.source, other.entry.target) then
            return nil
        end
    end
    return group
end

--- 判断重复的父路径是否只是同组声明各自创建的空命名空间。
---@param vm VM
---@param first VM.SharedMember
---@param others VM.SharedMember[]
---@param group VM.MetaFunction[]
---@return boolean
function M.emptyParents(vm, first, others, group)
    local sources = {}
    for _, item in ipairs(group) do sources[item.source] = true end
    for i = 0, #others do
        local item = i == 0 and first or others[i]
        local ast, graph = assert(vm.files[item.source]), assert(vm.graphs[item.source])
        local entry = item.entry
        local field = graph.fieldWritesByNode[entry.target]
        if  not sources[item.source] or entry.name ~= first.entry.name
        or  ast.kind[entry.initializer] ~= 'table' or ast.first[entry.initializer]
        or  not field or field.conditional or field.scope ~= ast.root
        or  field.declaredType or graph.classTypes[entry.target] then
            return false
        end
    end
    return true
end

--- 按固定来源顺序收集同名的共享全局函数。
---@async
---@param vm VM
---@param writes table<Uri, integer>
---@return VM.MetaFunction[]?
function M.globals(vm, writes)
    local group = {}
    for source, target in pairs(writes) do
        if not add(vm, group, source, target) then return nil end
    end
    table.sort(group, function (a, b) return a.source < b.source end)
    return group
end

--- 在原文件中求值每组重载，只保留一次共同主签名。
---@async
---@param context VM.Evaluation
---@param group VM.MetaFunction[]
---@return VM.OverloadSet?
---@return boolean
function M.evaluate(context, group)
    local signatures = {}
    local main
    for _, item in ipairs(group) do
        local ast = assert(context.vm.files[item.source])
        local value, complete = ls.vm.evaluateNode(context, item.source, item.node)
        if not complete or not ls.vm.isOverloadSet(value) then return nil, false end
        for _, signature in ipairs(value.signatures) do
            if signature.uri == item.source and ast.kind[signature.node] == 'function' then
                main = main or signature
            else
                signatures[#signatures+1] = signature
            end
        end
    end
    if main then table.insert(signatures, 1, main) end
    return ls.vm.createOverloadSet(signatures), true
end

return M
