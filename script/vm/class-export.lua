local guide = require 'parser.guide'
local classField = require 'vm.class-field'
local classCall = require 'vm.generic-class-call'
local initializer = require 'vm.class-initializer'

local M = {}

--- 区分具名字段、精确键与宽泛索引对类成员的约束。
---@async
---@param vm VM
---@param class VM.Type
---@param key VM.FlowKey
---@return boolean broad
---@return VM.FieldStatus
function M.declaration(vm, class, key)
    if not class.classes then return false, 'missing' end
    local broad = false
    local _, _, status = classField.evaluateClassField(vm, class.classes, key, true, class.arguments, {
        source = 'declarations',
        onBroadIndex = function () broad = true end,
    })
    return broad, status
end

---@param field? VM.RecordField
---@param uri Uri
---@param node integer
---@return VM.Type?
local function originalMember(field, uri, node)
    local sources = ls.vm.fieldSources(field)
    local nodes = sources?[uri]
    if  field and sources and nodes and nodes[1] == node and not nodes[2]
    and next(sources) == uri and not next(sources, uri) then
        return ls.vm.asType(field.value)
    end
end

--- 仅在模块外给确定的类子表保留独立于宽泛索引的类型和定义。
---@async
---@param vm VM
---@param uri Uri
---@param point integer
---@param binding integer
---@param class VM.Type
---@param record? VM.Type
---@return VM.Type
function M.apply(vm, uri, point, binding, class, record)
    local children = initializer.exportedChildren(vm, uri, point, binding)
    if not children then return class end
    local graph = assert(vm:getBindings(uri))
    local ast = assert(vm.files[uri])
    local original
    local added = {}
    local locations = {}
    for key, write in pairs(children) do
        local broad, status = M.declaration(vm, class, key)
        if not broad and status ~= 'missing' then goto continue end
        local node = write.keyNode or ast.next[ast.first[write.target]]
        if not node then goto continue end
        local member
        if record then
            if not original then
                original = {}
                for _, field in ipairs(record.fields or {}) do original[field.name] = field end
            end
            member = originalMember(original[key], uri, node)
        else
            local value, ready = classCall.tableType(vm, uri, graph.classTypes[write.target])
            if ready then member = ls.vm.asType(value) end
        end
        if not member or not member.classes then goto continue end
        local nested = M.apply(vm, uri, point, write.target, member)
        if not broad and rawequal(nested, member) then goto continue end
        local sources = { [uri] = { node } }
        if broad then locations[key] = sources end
        added[key] = { name = key, value = nested, sources = sources }
        ::continue::
    end
    if not next(added) then return class end
    local result = ls.util.tableMerge(ls.vm.createType(class.type), class)
    local export = result
    if class.classes then
        export = ls.vm.createType('table')
        if class.exportRecord then ls.util.tableMerge(export, class.exportRecord) end
        result.exportRecord = export
        if next(locations) then result.exportClassFields = locations end
    end
    local fields = {}
    for _, field in ipairs(export.fields or {}) do
        fields[#fields+1] = added[field.name] or field
        added[field.name] = nil
    end
    for _, field in pairs(added) do fields[#fields+1] = field end
    export.fields = fields
    return result
end

--- 给直接导出的全局类保留返回点已知的普通子表写入。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param point integer
---@param name string
---@param binding integer
---@param class VM.Type
---@return VM.Type
function M.global(context, uri, point, name, binding, class)
    local vm = context.vm
    local graph = assert(vm:getBindings(uri))
    local ast = assert(vm.files[uri])
    local first = graph.globalWrites[binding].finish
    local last = guide.getRange(ast, point)
    local keys, blocked = {}, {}
    for _, entry in ipairs(graph.globalFieldWrites) do
        if entry.name ~= name or entry.finish <= first or entry.finish > last then goto continue end
        local key = entry.path[1]
        local write = graph.fieldWritesByNode[entry.target]
        if not write or write.conditional or write.loop or write.scope ~= ast.root then
            blocked[key] = true
        elseif #entry.path == 1 then
            keys[key] = nil
            if write.declaredType or graph.classTypes[entry.target] or ast.kind[entry.initializer] ~= 'table' then
                blocked[key] = true
            end
        else
            keys[key] = true
        end
        ::continue::
    end
    if next(keys) == nil or vm:getDeclarations('dynamic-member:' .. name) then return class end
    for source, nodes in pairs(vm:getDeclarations('global:' .. name) or {}) do
        if source == uri then goto continue end
        local other = assert(vm:getBindings(source))
        for _, node in ipairs(nodes) do
            local entry = other.globalFieldWritesByNode?[node]
            if entry and entry.name == name then blocked[entry.path[1]] = true end
        end
        ::continue::
    end
    local value, complete = ls.vm.evaluateEnvironmentField(context, uri, point, name, last)
    local record = complete and ls.vm.asType(value)
    if not record or not record.inferredFields then return class end
    local function include(key, child) ---@async
        return keys[key] and not blocked[key] and ls.vm.asType(child)?.inferredFields == true
           and vm:getDeclaredClassFieldStatus(class, key) == 'missing'
    end
    local fields, indexes = {}, {}
    for _, field in ipairs(record.fields or {}) do
        if include(field.name, field.value) then fields[#fields+1] = field end
    end
    for _, field in ipairs(record.indexers or {}) do
        if include(field.key, field.value) then indexes[#indexes+1] = field end
    end
    if not fields[1] and not indexes[1] then return class end
    local result = ls.util.tableMerge(ls.vm.createType(class.type), class)
    local export = ls.vm.createRecord(fields)
    if indexes[1] then export.indexers = indexes end
    result.exportRecord = export
    return result
end

return M
