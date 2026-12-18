---@class LinkedTable<T>
---@field package _left  table
---@field package _right table
local M = {}
M.__index = M

---@private
M._size = 0

local HEAD = {'<HEAD>'}
local TAIL = {'<TAIL>'}

---@param node T?
---@return boolean
function M:has(node)
    return self._left[node] ~= nil
end

---@param node T?
---@return boolean
function M:isValidNode(node)
    if node == nil
    or node == HEAD
    or node == TAIL then
        return false
    end
    return true
end

---@private
---@generic T
---@param self LinkedTable<T>
---@param node T
---@param afterWho T|table
---@return boolean
function M._pushAfter(self, node, afterWho)
    if not self:isValidNode(node) then
        return false
    end
    if self:has(node) then
        return false
    end
    local right = self._right[afterWho]
    if not right then
        return false
    end
    self._right[afterWho] = node
    self._right[node]     = right
    self._left[right]     = node
    self._left[node]      = afterWho

    self._size = self._size + 1
    return true
end

---@param node T
---@param afterWho T
---@return boolean
function M:pushAfter(node, afterWho)
    return self:_pushAfter(node, afterWho)
end

---@private
---@generic T
---@param self LinkedTable<T>
---@param node T
---@param beforeWho T|table
---@return boolean
function M._pushBefore(self, node, beforeWho)
    if node == nil then
        return false
    end
    local left = self._left[beforeWho]
    if not left then
        return false
    end
    return self:_pushAfter(node, left)
end

---@param node T
---@param beforeWho T
---@return boolean
function M:pushBefore(node, beforeWho)
    return self:_pushBefore(node, beforeWho)
end

---@param node T?
---@return boolean
function M:pop(node)
    if not self:isValidNode(node) then
        return false
    end
    ---@cast node -?
    local left = self._left[node]
    if not left then
        return false
    end
    local right = self._right[node]
    self._right[left] = right
    self._left[right] = left

    self._right[node] = nil
    self._left[node]  = nil

    self._size = self._size - 1
    return true
end

---@param node T
---@return boolean
function M:pushHead(node)
    return self:_pushAfter(node, HEAD)
end

---@param node T
---@return boolean
function M:pushTail(node)
    return self:_pushBefore(node, TAIL)
end

---@param node? T
---@return T?
function M:getAfter(node)
    if node == nil then
        node = HEAD
    end
    local right = self._right[node]
    if right == TAIL then
        return nil
    end
    return right
end

---@return T?
function M:getHead()
    return self:getAfter()
end

---@param node? T
---@return T?
function M:getBefore(node)
    if node == nil then
        node = TAIL
    end
    local left = self._left[node]
    if left == HEAD then
        return nil
    end
    return left
end

---@return T?
function M:getTail()
    return self:getBefore()
end

---@return boolean
function M:popHead()
    return self:pop(self:getHead())
end

---@return boolean
function M:popTail()
    return self:pop(self:getTail())
end

---@param old T
---@param new T
---@return boolean
function M:replace(old, new)
    if not self:isValidNode(old)
    or not self:isValidNode(new)
    or self:has(new) then
        return false
    end
    local left = self._left[old]
    if not left then
        return false
    end
    local right = self._right[old]
    self._right[left] = new
    self._right[new]  = right
    self._left[right] = new
    self._left[new]   = left

    self._right[old]  = nil
    self._left[old]   = nil
    return true
end

---@return integer
function M:getSize()
    return self._size
end

---@param lt LinkedTable<any>
---@param current any
---@return any
local function pairsLeftNode(lt, current)
    local node = lt._left[current or TAIL]
    if node == HEAD then
        return nil
    end
    return node
end

---@param lt LinkedTable<any>
---@param current any
---@return any
local function pairsRightNode(lt, current)
    local node = lt._right[current or HEAD]
    if node == TAIL then
        return nil
    end
    return node
end

--遍历链表，速度较快，但不支持改变当前节点
---@param self LinkedTable<T>
---@param start? T
---@param revert? boolean
---@return fun(lt: LinkedTable<T>, current?: T): T?
---@return LinkedTable<T>
---@return T?
function M:pairsFast(start, revert)
    if revert then
        if start ~= nil then
            start = self._right[start]
        end
        return pairsLeftNode, self, start
    else
        if start ~= nil then
            start = self._left[start]
        end
        return pairsRightNode, self, start
    end
end

--遍历链表，遍历到当前节点时已经确定下一个节点，
--因此改变当前节点（如删除当前节点）
--不会影响下一个要遍历的节点
---@param start? T
---@param revert? boolean
---@return fun():T?
function M:pairs(start, revert)
    if revert then
        if start == nil then
            start = self._left[TAIL]
        end
        local next = start
        return function ()
            local current = next
            if current == HEAD then
                return nil
            end
            next = self._left[current]
            return current
        end
    else
        if start == nil then
            start = self._right[HEAD]
        end
        local next = start
        return function ()
            local current = next
            if current == TAIL then
                return nil
            end
            next = self._right[current]
            return current
        end
    end
end

--遍历节点，遍历开始前会先复制一份链表，
--因此遍历过程中改变链表不会影响遍历结果，
--但速度较慢
---@param start? T
---@param revert? boolean
---@return fun():T?
function M:pairsSafe(start, revert)
    local nodes = {}
    for node in self:pairsFast(start, revert) do
        nodes[#nodes+1] = node
    end
    local i = 0
    return function ()
        i = i + 1
        return nodes[i]
    end
end

---@param start? T
---@param revert? boolean
---@return string
function M:dump(start, revert)
    local t = {}
    for node in self:pairsFast(start, revert) do
        t[#t+1] = tostring(node)
    end
    return table.concat(t, ' ')
end

function M:reset()
    self._left  = { [TAIL] = HEAD }
    self._right = { [HEAD] = TAIL }

    self._size = 0
end

---@param start? T
---@param revert? boolean
---@return T[]
function M:toArray(start, revert)
    local nodes = {}
    for node in self:pairsFast(start, revert) do
        nodes[#nodes+1] = node
    end
    return nodes
end

---@class LinkedTable.API
local API = {}

---@return LinkedTable<any>
function API.create()
    local lt = setmetatable({}, M)
    ---@cast lt LinkedTable<any>
    lt:reset()
    return lt
end

return API
