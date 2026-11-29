---@alias VM.Snapshot.TypeDeclaration { uri: Uri, node: integer, filename: string }

---@class VM.Snapshot.Type
---@field type string
---@field members? VM.Snapshot.ValuePack
---@field classes? VM.Snapshot.TypeDeclaration[]
local M = Class 'VM.Snapshot.Type'

--- 初始化抽象类型及其可选的联合成员或类声明。
---@param name string
---@param members? VM.Snapshot.ValuePack
---@param classes? VM.Snapshot.TypeDeclaration[]
function M:__init(name, members, classes)
    self.type    = name
    self.members = members
    self.classes = classes
end

local API = {}

--- 创建快照抽象类型。
---@param name string
---@param members? VM.Snapshot.ValuePack
---@param classes? VM.Snapshot.TypeDeclaration[]
---@return VM.Snapshot.Type
function API.create(name, members, classes)
    return New 'VM.Snapshot.Type' (name, members, classes)
end

--- 取得抽象类型对象；普通 Lua 值返回 nil。
---@param value? VM.Snapshot.Value
---@return VM.Snapshot.Type?
function API.asType(value)
    if getmetatable(value) == M then
        ---@cast value VM.Snapshot.Type
        return value
    end
end

return API
