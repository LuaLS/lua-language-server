local basicTypes = {
    ['any'] = true, ['unknown'] = true, ['truly'] = true, ['falsy'] = true, ['never'] = true,
    ['nil'] = true, ['boolean'] = true, ['string'] = true,
    ['integer'] = true, ['float'] = true, ['number'] = true, ['imaginary'] = true,
    ['table'] = true, ['function'] = true, ['thread'] = true, ['userdata'] = true, ['lightuserdata'] = true,
    ['cdata'] = true,
}

--- 复制内核类型名和布尔字面量，供当前作用域合并可见声明。
---@return table<string, true>
function ls.vm.basicTypeNames()
    return ls.util.tableMerge({ ['true'] = true, ['false'] = true }, basicTypes)
end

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
            return ls.vm.viewBoundValue(union)
        end
        return ls.vm.asType(value)?.type or 'table'
    end
    return kind == 'number' and math.type(value) or kind
end

local viewValue

---@param entries string[]
---@param multiline? boolean
---@return string
local function viewFields(entries, multiline)
    if multiline then
        local indented = {}
        for index, entry in ipairs(entries) do
            indented[index] = entry:gsub('\n', '\n    ')
        end
        if #entries > 1 then
            return '{\n    ' .. table.concat(indented, ',\n    ') .. ',\n}'
        end
        return '{ ' .. table.concat(indented, ', ') .. ' }'
    end
    return '{ ' .. table.concat(entries, ', ') .. ' }'
end

--- 展示联合或结构化表值，递归时传递当前路径上的已展示表。
---@async expand
---@param value table
---@param seen table<table|string, true>
---@param expand? fun(value: VM.Value): VM.Value?
---@param singleQuoted? boolean
---@param multiline? boolean
---@return string
local function viewTableValue(value, seen, expand, singleQuoted, multiline)
    if ls.vm.isFunctionSignature(value) then
        return 'function'
    end
    local union = ls.vm.asUnion(value)
    if union then
        local names, shown = {}, {}
        for _, member in union:each() do
            local abstract = ls.vm.asType(member)
            local structured = ls.vm.isSpeculative(member) or abstract?.array or abstract?.tuple or abstract?.indexer
                            or abstract?.indexers or abstract?.fields or abstract?.arguments or abstract?.aliases
                            or abstract?.type == 'imaginary'
            local name = structured and viewValue(member, seen, expand, singleQuoted, multiline)
                      or type(member) == 'table' and ls.vm.valueType(member)
                      or viewValue(member, seen, expand, singleQuoted, multiline)
            -- 不同的表对象或透明别名可以有相同的展示文本，内部类型名仍保留各成员。
            if not expand or not shown[name] then
                shown[name] = true
                names[#names+1] = name
            end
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
        local text = viewValue(imag, seen, expand, singleQuoted, multiline)
        if imag >= 0 then
            return '0+' .. text .. 'i'
        end
        return '0' .. text .. 'i'
    end
    local arguments = abstract?.arguments
    if arguments and arguments.n > 0 then
        local entries = {}
        for index = 1, arguments.n do
            entries[index] = viewValue(arguments[index], seen, expand, singleQuoted, multiline)
        end
        return '{}<{}>' % { assert(abstract).type, table.concat(entries, ', ') }
    end
    if abstract?.fallback and abstract.classes then
        return abstract.type
    end
    local array = abstract?.array
    if array then
        return '{}[]' % { viewValue(array[1], seen, expand, singleQuoted, multiline, true) }
    end
    local indexer = abstract?.indexer
    local indexers = abstract?.indexers
    local fields = abstract?.fields
    if (indexer or indexers) and fields then
        local entries = {}
        if indexer then
            entries[#entries+1] = '[{}]: {}' % {
                viewValue(indexer[1], seen, expand, singleQuoted, multiline),
                viewValue(indexer[2], seen, expand, singleQuoted, multiline),
            }
        end
        for _, field in ipairs(indexers or {}) do
            entries[#entries+1] = '[{}]: {}' % {
                viewValue(field.key, seen, expand, singleQuoted, multiline),
                viewValue(field.value, seen, expand, singleQuoted, multiline),
            }
        end
        for _, field in ipairs(fields) do
            entries[#entries+1] = '{}{}: {}' % {
                ls.vm.viewFieldName(field.name, singleQuoted),
                field.optional and '?' or '',
                viewValue(field.value, seen, expand, singleQuoted, multiline),
            }
        end
        return viewFields(entries, multiline)
    end
    if indexer then
        return '{ [{}]: {} }' % {
            viewValue(indexer[1], seen, expand, singleQuoted, multiline),
            viewValue(indexer[2], seen, expand, singleQuoted, multiline),
        }
    end
    if indexers then
        local entries = {}
        for index, field in ipairs(indexers) do
            entries[index] = '[{}]: {}' % {
                viewValue(field.key, seen, expand, singleQuoted, multiline),
                viewValue(field.value, seen, expand, singleQuoted, multiline),
            }
        end
        return viewFields(entries, multiline)
    end
    local tuple = abstract?.tuple
    if fields and (not tuple or #fields > 0) then
        local entries = {}
        if multiline and tuple then
            for index = 1, tuple.n do
                entries[#entries+1] = '[{}]: {}' % {
                    index,
                    viewValue(tuple[index], seen, expand, singleQuoted, multiline),
                }
            end
        end
        for _, field in ipairs(fields) do
            entries[#entries+1] = '{}{}: {}' % {
                ls.vm.viewFieldName(field.name, singleQuoted),
                field.optional and '?' or '',
                viewValue(field.value, seen, expand, singleQuoted, multiline),
            }
        end
        local record = #entries > 0 and viewFields(entries, multiline) or '{}'
        if tuple and not multiline then
            local slots = {}
            for index = 1, tuple.n do
                slots[index] = viewValue(tuple[index], seen, expand, singleQuoted, multiline)
            end
            return '[{}] & {}' % { table.concat(slots, ', '), record }
        end
        return record
    end
    if tuple then
        if multiline then
            local entries = {}
            for index = 1, tuple.n do
                entries[index] = '[{}]: {}' % {
                    index,
                    viewValue(tuple[index], seen, expand, singleQuoted, multiline),
                }
            end
            return #entries > 0 and viewFields(entries, multiline) or '{}'
        end
        local slots = {}
        for index = 1, tuple.n do
            slots[index] = viewValue(tuple[index], seen, expand, singleQuoted, multiline)
        end
        return '[{}]' % { table.concat(slots, ', ') }
    end
    return abstract?.type or 'table'
end

--- 将字符串显示为有效 UTF-8 的 Lua 字面量。
---@param value string
---@param singleQuoted? boolean
---@return string
local function viewString(value, singleQuoted)
    local quoted = ls.util.escapeInvalidUtf8('{%q}' % { value })
    if not singleQuoted then return quoted end
    local output = { "'" }
    local index = 2
    while index < #quoted do
        local character = quoted:sub(index, index)
        if character == '\\' then
            local nextCharacter = quoted:sub(index + 1, index + 1)
            if nextCharacter == '"' then
                output[#output+1] = '"'
            else
                output[#output+1] = '\\' .. nextCharacter
            end
            index = index + 2
        elseif character == "'" then
            output[#output+1] = "\\'"
            index = index + 1
        else
            output[#output+1] = character
            index = index + 1
        end
    end
    output[#output+1] = "'"
    return table.concat(output)
end

--- 将含非法 UTF-8 字节的字段名显示为可还原的字符串下标。
---@param name string
---@param singleQuoted? boolean
---@return string
function ls.vm.viewFieldName(name, singleQuoted)
    if utf8.len(name) then return name end
    return '[' .. viewString(name, singleQuoted) .. ']'
end

--- 展示快照值，保留联合成员的顺序；自引用位置展示为类型名。
---@async expand
---@param value? VM.Value
---@param seen? table<table|string, true>
---@param expand? fun(value: VM.Value): VM.Value?
---@param singleQuoted? boolean
---@param multiline? boolean
---@param arrayElement? boolean
---@return string
function viewValue(value, seen, expand, singleQuoted, multiline, arrayElement)
    if type(value) == 'table' then
        if ls.vm.isSpeculative(value) then
            return viewValue(ls.vm.speculativeBase(value), seen, expand, singleQuoted, multiline, true) .. '~'
        end
        if seen?[value] then
            local abstract = ls.vm.asType(value)
            if multiline and abstract?.type == 'table' then
                return '{ ... }'
            end
            return abstract?.type or 'table'
        end
        seen = seen or {}
        local alias = ls.vm.asType(value)
        if expand and alias and alias.aliases and not seen[alias.type] then
            local expanded = expand(value)
            if not rawequal(value, expanded) then
                -- 递归记录每次展开都会生成新对象，沿当前展示路径保留别名边界。
                seen[alias.type] = true
                local text = viewValue(expanded, seen, expand, singleQuoted, multiline, arrayElement)
                seen[alias.type] = nil
                return text
            end
        end
        seen[value] = true
        local text = viewTableValue(value, seen, expand, singleQuoted, multiline)
        seen[value] = nil
        if arrayElement and ls.vm.asUnion(value) then
            return '(' .. text .. ')'
        end
        return text
    end
    if type(value) == 'string' then
        return viewString(value, singleQuoted)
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

--- 类型运算和内部排序使用绑定名，不触发展示用的别名求值。
---@param value? VM.Value
---@return string
function ls.vm.viewBoundValue(value)
    return viewValue(value)
end

--- 展示快照值，保留联合成员的顺序。
---@async
---@param value? VM.Value
---@param singleQuoted? boolean
---@param multiline? boolean
---@return string
function ls.vm.viewValue(value, singleQuoted, multiline)
    return viewValue(value, nil, ls.vm.displayValue, singleQuoted, multiline)
end

--- 判断名称是否为 VM 内置注解类型。
---@param name string
---@return boolean
function ls.vm.isBasicType(name)
    return basicTypes[name] == true
end
