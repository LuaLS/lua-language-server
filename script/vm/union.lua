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
    for _, member in self:each() do
        if ls.vm.sameTypeMember(member, value) then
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
