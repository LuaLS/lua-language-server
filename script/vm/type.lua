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
