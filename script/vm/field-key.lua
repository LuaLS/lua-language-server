---@async
---@param key VM.Value
---@param fieldKey? VM.Value
---@return boolean?
local function matchesDynamicField(key, fieldKey)
    local forward = ls.vm.canCast(key, fieldKey)
    local backward = ls.vm.canCast(fieldKey, key)
    if forward or backward then
        return true
    end
    if forward == nil or backward == nil then
        return nil
    end
    return false
end

---@param key? VM.Value
---@return boolean
local function isDynamicFieldKey(key)
    local keyType = ls.vm.asType(key)?.type
    return keyType == 'integer' or keyType == 'number' or keyType == 'float'
        or keyType == 'string' or keyType == 'boolean' or keyType == 'any' or keyType == 'unknown'
        or keyType == 'table' or keyType == 'function' or keyType == 'thread' or keyType == 'userdata'
        or keyType == 'lightuserdata' or keyType == 'cdata' or keyType == 'truly'
end

return {
    matchesDynamicField = matchesDynamicField,
    isDynamicFieldKey   = isDynamicFieldKey,
}
