---@class VM.Union
---@field n integer
---@field literals? table<string|number, true>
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
---@return fun(union: VM.Union, index: integer): (integer?, VM.Value?)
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
        if self.n == 0 then
            table.move(union, 1, union.n, 1, self)
            self.n = union.n
        elseif union ~= self then
            for _, member in union:each() do
                self:add(member)
            end
        end
        return
    end
    local isNever = ls.vm.asType(value)?.type == 'never'
    if isNever and self.n > 0 then
        return
    end
    if not isNever and self.n == 1 and ls.vm.asType(self[1])?.type == 'never' then
        self[1] = value
        return
    end
    if self.n >= 16 and (type(value) == 'string' or type(value) == 'number' and value == value) then
        local literals = self.literals
        if not literals then
            literals = {}
            for index = 1, self.n do
                local member = self[index]
                if type(member) == 'string' or type(member) == 'number' and member == member then
                    literals[member] = true
                end
            end
            self.literals = literals
        end
        if literals[value] then return end
        literals[value] = true
    else
        for index, member in self:each() do
            if  ls.vm.sameTypeMember(member, value)
            and (member == value or ls.vm.asType(member)?.prototype == ls.vm.asType(value)?.prototype) then
                self[index] = ls.vm.mergeEqualFieldSources(member, value)
                return
            end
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
    local union = ls.vm.asUnion(expanded)
    if not union then
        if expanded == nil then
            return ls.vm.createUnion(), false, true, true
        end
        return expanded, true, ls.vm.asType(expanded)?.type == 'any', true
    end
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
            result.n = result.n + 1
            result[result.n] = member
        end
    end
    return result:result(), result.n > 0, hasNil, true
end
