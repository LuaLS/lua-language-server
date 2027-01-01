---@class VM.Type
---@field original? VM.Type
---@field fallback? VM.Type
---@field metatable? VM.Type|VM.Union|false
---@field classOrigin? VM.Type
---@field returnsIndexKey? true

---@async
---@param vm VM
---@param uri? Uri
---@param base? VM.Value
---@param key? VM.Value
---@return VM.Value?
---@return boolean
---@return VM.FieldStatus
local function lookup(vm, uri, base, key)
    local value, known, status = ls.vm.evaluateTypeField(vm, base, key, uri)
    if status == 'missing' then
        return nil, true, status
    end
    return value, known, status
end

--- 对只在原表字段为空时查询后备成员的类型求值。
---@async
---@param vm VM
---@param uri? Uri
---@param base VM.Type
---@param key? VM.Value
---@return VM.Value?
---@return boolean
---@return VM.FieldStatus
function ls.vm.readFallback(vm, uri, base, key)
    local original, complete, status = lookup(vm, uri, base.original, key)
    if not complete or status == 'unknown' then
        return nil, false, 'unknown'
    end
    local value, present, nullable, known = ls.vm.splitNil(original)
    if not known then return nil, false, 'unknown' end
    if present and not nullable then
        return value, true, 'found'
    end
    local fallback, ready, state = lookup(vm, uri, base.fallback, key)
    if not ready then return nil, false, 'unknown' end
    if base.fallback?.returnsIndexKey and key ~= nil and state == 'found' then fallback = key end
    if not present then return fallback, ready, state end
    local members = ls.vm.createUnion()
    members:add(value)
    members:add(fallback)
    return members:result(), true, 'found'
end

local entryValue = require 'vm.signature-compatibility'.entryValue

---@async
---@param vm VM
---@param signature VM.Signature
---@return VM.Type
local function indexFunction(vm, signature)
    local uri, fn = signature.uri, signature.node
    if uri and fn and signature.canInferReturns and not signature.returnsInferred then
        local ast = vm.files[uri]
        local graph = vm:getNodeGraph(uri, fn)
        if ast and graph then vm:withEvaluation(ls.vm.inferFunctionReturns, uri, ast, graph, fn, signature) end
    end
    local slot = ls.vm.hasImplicitReceiver(vm, signature) and 1 or 2
    local key, first = signature.parameters[slot], signature.returns[1]
    local index = ls.vm.createIndexTable(entryValue(key), entryValue(first))
    if key?.generic and first?.generic and key.type == first.type
    and signature.generics[key.type] == true and not key.variadic and not first.spread and not first.variadic
    and (slot == 1 or signature.parameters[1]?.type ~= key.type) then
        index.returnsIndexKey = true
    end
    return index
end

--- 创建保留两层来源的后备类型，具名原型在结果中提供实例身份。
---@async
---@param vm VM
---@param uri Uri
---@param original? VM.Value
---@param fallback? VM.Value
---@param metatable? VM.Type|VM.Union|false
---@return VM.Type?
function ls.vm.createFallback(vm, uri, original, fallback, metatable)
    local raw, base = ls.vm.asType(original), ls.vm.asType(fallback)
    if not raw then return nil end
    if metatable ~= nil then
        raw = raw.original or raw
        if ls.vm.isSignature(fallback) then base = indexFunction(vm, fallback) end
        if base and (base.type == 'any' or base.type == 'unknown') then
            local any = ls.vm.typeValue('any')
            base = ls.vm.createIndexTable(any, any)
        end
        if not base or not base.classes and base.type ~= 'table' then
            local result = ls.util.tableMerge(ls.vm.createType(raw.type), raw)
            result.original = raw
            result.metatable = metatable
            local source = vm.tableSources[raw]
            if source then vm.tableSources[result] = source end
            return result
        end
    elseif not base then
        return raw
    end
    local class = base.classOrigin or base.classes and base
    local result = ls.vm.createType(class and class.type or 'table', class and class.classes or nil)
    if class then
        result.owner, result.generation = vm, vm.valueGeneration
        result.arguments = class.arguments
        base = ls.vm.createType(class.type, class.classes)
        base.owner, base.generation = vm, vm.valueGeneration
        base.arguments = class.arguments
        base.exportRecord = class.exportRecord
    end
    result.original, result.fallback = raw, base
    result.metatable = metatable
    local fields, names = {}, {}
    ---@async
    local function collect(typeValue)
        for _, field in ipairs(typeValue.fields or ls.vm.getNamedRecordFields(vm, typeValue) or {}) do
            local prior = names[field.name]
            if prior then
                local _, _, nullable = ls.vm.splitNil(prior.value)
                if nullable or prior.optional then
                    prior.value = ls.vm.readFallback(vm, uri, result, field.name)
                    prior.optional = field.optional
                    prior.sources = ls.vm.mergeFieldSources(ls.vm.fieldSources(prior), ls.vm.fieldSources(field))
                end
            else
                local copy = ls.util.tableMerge({}, field)
                names[field.name] = copy
                fields[#fields+1] = copy
            end
        end
    end
    collect(raw)
    collect(base)
    if fields[1] or not base.indexer or metatable == nil then result.fields = fields end
    return result
end
