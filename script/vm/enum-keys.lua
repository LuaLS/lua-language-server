--- 按构造声明顺序返回枚举键，供类型求值与候选说明共用。
---@param value table
---@param source VM.TableSource
---@return table?
return function (value, source)
    local keys = {}
    for key in pairs(value) do
        local kind = type(key)
        if kind ~= 'string' and kind ~= 'number' and kind ~= 'boolean' then
            return nil
        end
        keys[#keys+1] = key
    end
    table.sort(keys, function (left, right)
        local leftField, rightField = source.fields[left], source.fields[right]
        if leftField ~= rightField then
            return leftField < rightField
        end
        return left < right
    end)
    return keys
end
