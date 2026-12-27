---@class VM.Type
---@field original? VM.Type
---@field fallback? VM.Type
---@field classOrigin? VM.Type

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
    if not present then return fallback, ready, state end
    local members = ls.vm.createUnion()
    members:add(value)
    members:add(fallback)
    return members:result(), true, 'found'
end

--- 创建保留两层来源的后备类型，具名原型在结果中提供实例身份。
---@async
---@param vm VM
---@param uri Uri
---@param original? VM.Value
---@param fallback? VM.Value
---@return VM.Type?
function ls.vm.createFallback(vm, uri, original, fallback)
    local raw, base = ls.vm.asType(original), ls.vm.asType(fallback)
    if not raw or not base then return raw end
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
    result.fields = fields
    return result
end
