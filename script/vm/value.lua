local basicTypes = {
    ['any'] = true, ['unknown'] = true, ['truly'] = true, ['falsy'] = true, ['never'] = true,
    ['nil'] = true, ['boolean'] = true, ['string'] = true,
    ['integer'] = true, ['float'] = true, ['number'] = true, ['table'] = true,
    ['function'] = true, ['thread'] = true, ['userdata'] = true,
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

--- 展示快照值，保留联合成员的顺序。
---@param value? VM.Value
---@return string
function ls.vm.viewValue(value)
    local union = ls.vm.asUnion(value)
    if union then
        local names = {}
        for index, member in union:each() do
            local abstract = ls.vm.asType(member)
            local structured = abstract?.array or abstract?.tuple or abstract?.indexer
                            or abstract?.indexers or abstract?.fields or abstract?.arguments
            names[index] = structured and ls.vm.viewValue(member)
                        or type(member) == 'table' and ls.vm.valueType(member)
                        or ls.vm.viewValue(member)
        end
        return table.concat(names, ' | ')
    end
    if type(value) == 'table' then
        local abstract = ls.vm.asType(value)
        local arguments = abstract?.arguments
        if arguments then
            local entries = {}
            for index = 1, arguments.n do
                entries[index] = ls.vm.viewValue(arguments[index])
            end
            return '{}<{}>' % { assert(abstract).type, table.concat(entries, ', ') }
        end
        local array = abstract?.array
        if array then
            local element = ls.vm.viewValue(array[1])
            if ls.vm.asUnion(array[1]) then
                return '({})[]' % { element }
            end
            return '{}[]' % { element }
        end
        local indexer = abstract?.indexer
        if indexer then
            return '{ [{}]: {} }' % { ls.vm.viewValue(indexer[1]), ls.vm.viewValue(indexer[2]) }
        end
        local indexers = abstract?.indexers
        if indexers then
            local entries = {}
            for index, field in ipairs(indexers) do
                entries[index] = '[{}]: {}' % { ls.vm.viewValue(field.key), ls.vm.viewValue(field.value) }
            end
            return '{ ' .. table.concat(entries, ', ') .. ' }'
        end
        local fields = abstract?.fields
        local tuple = abstract?.tuple
        if fields then
            local entries = {}
            for index, field in ipairs(fields) do
                entries[index] = '{}{}: {}' % {
                    field.name,
                    field.optional and '?' or '',
                    ls.vm.viewValue(field.value),
                }
            end
            local record = #entries > 0 and '{ ' .. table.concat(entries, ', ') .. ' }' or '{}'
            if tuple then
                local slots = {}
                for index = 1, tuple.n do
                    slots[index] = ls.vm.viewValue(tuple[index])
                end
                return '[{}] & {}' % { table.concat(slots, ', '), record }
            end
            return record
        end
        if tuple then
            local slots = {}
            for index = 1, tuple.n do
                slots[index] = ls.vm.viewValue(tuple[index])
            end
            return '[{}]' % { table.concat(slots, ', ') }
        end
        return abstract?.type or 'table'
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

--- 判断名称是否为 VM 内置注解类型。
---@param name string
---@return boolean
function ls.vm.isBasicType(name)
    return basicTypes[name] == true
end
