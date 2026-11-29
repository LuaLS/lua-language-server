---@alias VM.TypeDeclaration { uri: Uri, node: integer, filename: string }

---@class VM.Type
---@field type string
---@field members? VM.ValuePack
---@field classes? VM.TypeDeclaration[]
local M = Class 'VM.Type'

--- 初始化抽象类型及其可选的联合成员或类声明。
---@param name string
---@param members? VM.ValuePack
---@param classes? VM.TypeDeclaration[]
function M:__init(name, members, classes)
    self.type    = name
    self.members = members
    self.classes = classes
end

--- 创建快照抽象类型。
---@param name string
---@param members? VM.ValuePack
---@param classes? VM.TypeDeclaration[]
---@return VM.Type
function ls.vm.createType(name, members, classes)
    return New 'VM.Type' (name, members, classes)
end

--- 取得抽象类型对象；普通 Lua 值返回 nil。
---@param value? VM.Value
---@return VM.Type?
function ls.vm.asType(value)
    if getmetatable(value) == M then
        ---@cast value VM.Type
        return value
    end
end

local basicTypes = {
    ['any'] = true, ['unknown'] = true, ['never'] = true, ['nil'] = true,
    ['integer'] = true, ['float'] = true, ['number'] = true,
    ['boolean'] = true, ['string'] = true,
    ['table'] = true, ['function'] = true, ['thread'] = true, ['userdata'] = true,
}

---@param value? VM.Value
---@param abstract? VM.Type
---@return string?
local function basicKind(value, abstract)
    if abstract then
        if not abstract.classes and basicTypes[abstract.type] then
            return abstract.type
        end
        return nil
    end
    local kind = type(value)
    if kind == 'number' then
        return math.type(value)
    end
    if kind ~= 'table' and basicTypes[kind] then
        return kind
    end
end

--- 判断源基础类型能否转到目标类型；尚未支持或规则未定时返回 nil。
---@param source? VM.Value
---@param target? VM.Value
---@return boolean?
function ls.vm.canCast(source, target)
    local sourceType = ls.vm.asType(source)
    local targetType = ls.vm.asType(target)
    local sourceMembers = sourceType?.members
    local targetMembers = targetType?.members
    if sourceMembers then
        local complete = true
        for index = 1, sourceMembers.n do
            local member = sourceMembers[index]
            local compatible = ls.vm.canCast(member, target)
            if compatible == false and ls.vm.asType(member)?.type ~= 'unknown' then
                return false
            end
            if compatible ~= true then
                complete = false
            end
        end
        if complete then
            return true
        end
        return nil
    end
    if targetMembers then
        local complete = true
        for index = 1, targetMembers.n do
            local compatible = ls.vm.canCast(source, targetMembers[index])
            if compatible then
                return true
            end
            if compatible == nil then
                complete = false
            end
        end
        if complete then
            return false
        end
        return nil
    end

    local from, to = basicKind(source, sourceType), basicKind(target, targetType)
    if not from or not to then
        return nil
    end
    if from == 'never' then
        return true
    end
    if to == 'never' then
        return false
    end
    if from == 'any' or to == 'any' then
        return true
    end
    if from == 'unknown' or to == 'unknown' then
        return from ~= 'nil' and to ~= 'nil'
    end
    if not targetType then
        return not sourceType and source == target
    end
    if to == 'integer' and type(source) == 'number' then
        return math.tointeger(source) ~= nil
    end
    return from == to or (to == 'number' and (from == 'integer' or from == 'float'))
end
