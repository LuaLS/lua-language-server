local M = {}

---@async
---@param ancestor VM.Type
---@param derived VM.Type
---@return boolean
local function isAncestorOf(ancestor, derived)
    if derived.type == ancestor.type then return false end
    local base = ls.vm.classBase(derived, ancestor)
    if not base then return false end
    if (base.arguments or ancestor.arguments) and not ls.vm.sameTypeMember(base, ancestor) then
        return false
    end
    return not ls.vm.classBase(ancestor, derived)
end

---@async
---@param queue (VM.ClassFieldTarget|false)[]
---@param index integer
---@param ancestor VM.Type
---@return boolean
local function blocked(queue, index, ancestor)
    for i = index + 1, #queue do
        local other = queue[i]
        if other and other.baseType and isAncestorOf(ancestor, other.baseType) then
            return true
        end
    end
    return false
end

--- 将首个不被派生类遮挡的父类声明组提到队首，保留其余声明的顺序。
---@async
---@param queue (VM.ClassFieldTarget|false)[]
---@param index integer
---@param first VM.ClassFieldTarget
---@return VM.ClassFieldTarget|false
function M.nextGroup(queue, index, first)
    if not first.baseType or not blocked(queue, index, first.baseType) then return first end
    local start = index
    while start <= #queue do
        local target = queue[start]
        local last = start
        if target and target.group then
            while queue[last+1] and queue[last+1].group == target.group do
                last = last + 1
            end
        end
        if start > index and (not target or not target.baseType or not blocked(queue, start, target.baseType)) then
            local count = last - start + 1
            local group = count > 1 and table.move(queue, start, last, 1, {})
            table.move(queue, index, start - 1, index + count)
            if group then
                table.move(group, 1, count, index, queue)
            else
                queue[index] = target
            end
            return target
        end
        start = last + 1
    end
    return first
end

return M
