---@class VM.Union
---@field n integer
---@field [integer] VM.Value?
local M = Class 'VM.Union'

--- 初始化空联合。
function M:__init()
    self.n = 0
end

--- 创建用于收集成员的联合。
---@return VM.Union
function ls.vm.createUnion()
    return New 'VM.Union' ()
end

--- 取得联合对象；其他值返回 nil。
---@param value? VM.Value
---@return VM.Union?
function ls.vm.asUnion(value)
    if getmetatable(value) == M then
        ---@cast value VM.Union
        return value
    end
end

---@param union VM.Union
---@param index integer
---@return integer? index
---@return VM.Value? value
local function nextMember(union, index)
    index = index + 1
    if index <= union.n then
        return index, union[index]
    end
end

--- 按顺序迭代成员，以索引区分 nil 成员和结束。
---@return fun(union: VM.Union, index: integer): integer?, VM.Value?
---@return VM.Union
---@return integer
function M:each()
    return nextMember, self, 0
end

--- 添加成员，展平联合并去重。
---@param value? VM.Value
function M:add(value)
    local union = ls.vm.asUnion(value)
    if union then
        if union ~= self then
            for _, member in union:each() do
                self:add(member)
            end
        end
        return
    end
    for index, member in self:each() do
        if ls.vm.sameTypeMember(member, value) then
            self[index] = ls.vm.mergeEqualFieldSources(member, value)
            return
        end
    end
    self.n = self.n + 1
    self[self.n] = value
end

--- 构造假值联合。
---@return VM.Union
function ls.vm.falsyValue()
    local union = ls.vm.createUnion()
    union:add(false)
    union:add(nil)
    return union
end

--- 取构造结果；单成员联合直接返回成员。
---@return VM.Value?
function M:result()
    if self.n == 1 then
        return self[1]
    end
    return self
end

--- 分离可能的 nil 与非 nil 成员。
---@param value? VM.Value
---@return VM.Value? nonNil
---@return boolean hasValue
---@return boolean hasNil
---@return boolean complete
function ls.vm.splitNil(value)
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then
        return nil, false, false, false
    end
    local union = ls.vm.asUnion(expanded) or { expanded, n = 1 }
    local result = ls.vm.createUnion()
    local hasNil = false
    for index = 1, union.n do
        local member = union[index]
        if member == nil then
            hasNil = true
        else
            if ls.vm.asType(member)?.type == 'any' then
                hasNil = true
            end
            result:add(member)
        end
    end
    return result:result(), result.n > 0, hasNil, true
end

---@class Custom.Node
local CustomNode = {
    __metatable = 'Custom.Node',
}

local incomplete = {}
local nilValue = {}

---@type table<Custom.Node, VM.Value?>
local customValues = setmetatable({}, { __mode = 'k' })

--- 将 VM 值包装为扩展回调可操作的节点。
---@param value VM.Value?
---@return Custom.Node
function ls.vm.wrapCustomNode(value)
    local node = setmetatable({}, CustomNode)
    if value == nil then
        value = nilValue
    end
    customValues[node] = value
    return node
end

--- 判断值是否为扩展节点。
---@param value any
---@return boolean
function ls.vm.isCustomNode(value)
    return customValues[value] ~= nil
end

--- 将扩展节点还原为 VM 值，并区分未完成和显式 nil。
---@param node Custom.Node
---@return VM.Value? value
---@return boolean complete
function ls.vm.unwrapCustomNode(node)
    local value = customValues[node]
    assert(value ~= nil)
    if value == incomplete then
        return nil, false
    end
    if value == nilValue then
        return nil, true
    end
    return value, true
end

--- 合并两个扩展节点，保留 VM 的联合语义。
---@param other Custom.Node
---@return Custom.Node
function CustomNode:__bor(other)
    local left, leftComplete = ls.vm.unwrapCustomNode(self)
    local right, rightComplete = ls.vm.unwrapCustomNode(other)
    if not leftComplete or not rightComplete then
        return ls.vm.wrapCustomNode(incomplete)
    end
    local members = ls.vm.createUnion()
    members:add(left)
    members:add(right)
    return ls.vm.wrapCustomNode(members:result())
end

--- 按 VM 注解规则求交集。
---@param other Custom.Node
---@return Custom.Node
function CustomNode:__band(other)
    local left, leftComplete = ls.vm.unwrapCustomNode(self)
    local right, rightComplete = ls.vm.unwrapCustomNode(other)
    if not leftComplete or not rightComplete then
        return ls.vm.wrapCustomNode(incomplete)
    end
    local value, complete = ls.vm.intersectTypes(left, right)
    if not complete then
        return ls.vm.wrapCustomNode(incomplete)
    end
    return ls.vm.wrapCustomNode(value)
end

--- 按 VM 注解规则求差集。
---@param other Custom.Node
---@return Custom.Node
function CustomNode:__sub(other)
    local left, leftComplete = ls.vm.unwrapCustomNode(self)
    local right, rightComplete = ls.vm.unwrapCustomNode(other)
    if not leftComplete or not rightComplete then
        return ls.vm.wrapCustomNode(incomplete)
    end
    return ls.vm.wrapCustomNode(ls.vm.subtractTypes(left, right))
end
