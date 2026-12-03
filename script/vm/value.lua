local basicTypes = {
    ['any'] = true, ['unknown'] = true, ['truly'] = true, ['falsy'] = true, ['never'] = true,
    ['nil'] = true, ['boolean'] = true, ['string'] = true,
    ['integer'] = true, ['float'] = true, ['number'] = true, ['imaginary'] = true,
    ['table'] = true, ['function'] = true, ['thread'] = true, ['userdata'] = true,
}

local anyValue = ls.vm.createType('any')

--- 构造名称对应的基础值。
---@param name string
---@return VM.Value?
function ls.vm.typeValue(name)
    if name == 'any' then
        return anyValue
    end
    if name == 'falsy' then
        return ls.vm.falsyValue()
    end
    if name ~= 'nil' then
        return ls.vm.createType(name)
    end
end

--- 取得用于类型运算与签名绑定的名称。
---@param value? VM.Value
---@return string
function ls.vm.valueType(value)
    local kind = type(value)
    if kind == 'table' then
        if ls.vm.isFunctionSignature(value) then
            return 'function'
        end
        local union = ls.vm.asUnion(value)
        if union then
            return ls.vm.viewValue(union)
        end
        return ls.vm.asType(value)?.type or 'table'
    end
    return kind == 'number' and math.type(value) or kind
end

local viewValue

--- 展示联合或结构化表值，递归时传递当前路径上的已展示表。
---@param value table
---@param seen table<table, true>
---@return string
local function viewTableValue(value, seen)
    if ls.vm.isFunctionSignature(value) then
        return 'function'
    end
    local union = ls.vm.asUnion(value)
    if union then
        local names = {}
        for index, member in union:each() do
            local abstract = ls.vm.asType(member)
            local structured = abstract?.array or abstract?.tuple or abstract?.indexer
                            or abstract?.indexers or abstract?.fields or abstract?.arguments
                            or abstract?.type == 'imaginary'
            names[index] = structured and viewValue(member, seen)
                        or type(member) == 'table' and ls.vm.valueType(member)
                        or viewValue(member, seen)
        end
        return table.concat(names, ' | ')
    end
    local abstract = ls.vm.asType(value)
    if abstract and abstract.type == 'imaginary' then
        local imag = abstract.imag
        if imag == nil then
            return 'imaginary'
        end
        ---@cast imag number
        local text = viewValue(imag, seen)
        if imag >= 0 then
            return '0+' .. text .. 'i'
        end
        return '0' .. text .. 'i'
    end
    local arguments = abstract?.arguments
    if arguments then
        local entries = {}
        for index = 1, arguments.n do
            entries[index] = viewValue(arguments[index], seen)
        end
        return '{}<{}>' % { assert(abstract).type, table.concat(entries, ', ') }
    end
    local array = abstract?.array
    if array then
        local element = viewValue(array[1], seen)
        if ls.vm.asUnion(array[1]) then
            return '({})[]' % { element }
        end
        return '{}[]' % { element }
    end
    local indexer = abstract?.indexer
    local indexers = abstract?.indexers
    local fields = abstract?.fields
    if (indexer or indexers) and fields then
        local entries = {}
        if indexer then
            entries[#entries+1] = '[{}]: {}' % { viewValue(indexer[1], seen), viewValue(indexer[2], seen) }
        end
        for _, field in ipairs(indexers or {}) do
            entries[#entries+1] = '[{}]: {}' % { viewValue(field.key, seen), viewValue(field.value, seen) }
        end
        for _, field in ipairs(fields) do
            entries[#entries+1] = '{}{}: {}' % {
                field.name,
                field.optional and '?' or '',
                viewValue(field.value, seen),
            }
        end
        return '{ ' .. table.concat(entries, ', ') .. ' }'
    end
    if indexer then
        return '{ [{}]: {} }' % { viewValue(indexer[1], seen), viewValue(indexer[2], seen) }
    end
    if indexers then
        local entries = {}
        for index, field in ipairs(indexers) do
            entries[index] = '[{}]: {}' % { viewValue(field.key, seen), viewValue(field.value, seen) }
        end
        return '{ ' .. table.concat(entries, ', ') .. ' }'
    end
    local tuple = abstract?.tuple
    if fields then
        local entries = {}
        for index, field in ipairs(fields) do
            entries[index] = '{}{}: {}' % {
                field.name,
                field.optional and '?' or '',
                viewValue(field.value, seen),
            }
        end
        local record = #entries > 0 and '{ ' .. table.concat(entries, ', ') .. ' }' or '{}'
        if tuple then
            local slots = {}
            for index = 1, tuple.n do
                slots[index] = viewValue(tuple[index], seen)
            end
            return '[{}] & {}' % { table.concat(slots, ', '), record }
        end
        return record
    end
    if tuple then
        local slots = {}
        for index = 1, tuple.n do
            slots[index] = viewValue(tuple[index], seen)
        end
        return '[{}]' % { table.concat(slots, ', ') }
    end
    return abstract?.type or 'table'
end

--- 展示快照值，保留联合成员的顺序；自引用位置展示为类型名。
---@param value? VM.Value
---@param seen? table<table, true>
---@return string
function viewValue(value, seen)
    if type(value) == 'table' then
        if seen?[value] then
            return ls.vm.asType(value)?.type or 'table'
        end
        seen = seen or {}
        seen[value] = true
        local text = viewTableValue(value, seen)
        seen[value] = nil
        return text
    end
    if type(value) == 'string' then
        return '{%q}' % { value }
    end
    if type(value) == 'number' and math.type(value) == 'float' then
        local text = ('{%.10f}' % { value }):gsub('0+$', '')
        if text:sub(-1) == '.' then
            return text .. '0'
        end
        return text
    end
    return tostring(value)
end

--- 展示快照值，保留联合成员的顺序。
---@param value? VM.Value
---@return string
function ls.vm.viewValue(value)
    return viewValue(value, nil)
end

--- 判断名称是否为 VM 内置注解类型。
---@param name string
---@return boolean
function ls.vm.isBasicType(name)
    return basicTypes[name] == true
end
