---@class PriorityQueue
---@field private scores table<any, number?>
local M = {}
M.__index = M

M.index = 0

---@type any[]?
M.orderedValues = nil

---@package
function M:init()
    self.scores = {}
    self.orders = {}
end

---@param value any
---@param score? number
function M:insert(value, score)
    self.index = self.index + 1
    self.scores[value] = score or 0
    self.orders[value] = self.index
    self.orderedValues = nil
end

function M:remove(value)
    self.scores[value] = nil
    self.orders[value] = nil
    self.orderedValues = nil
end

---@param self PriorityQueue
---@return any[]
function M.toArray(self)
    if not self.orderedValues then
        local scores = self.scores
        local values = {}
        self.orderedValues = values
        for value in pairs(scores) do
            values[#values+1] = value
        end
        table.sort(values, function (a, b)
            ---@type number?~, number?~
            local scoreA, scoreB = scores[a], scores[b]
            if scoreA == scoreB then
                return self.orders[a] < self.orders[b]
            else
                return scoreA > scoreB
            end
        end)
    end
    return self.orderedValues
end

---@return fun(): ...[any, number?~] | ...[nil, nil]
function M:pairs()
    local values = self:toArray()
    local index = 0
    return function ()
        index = index + 1
        local value = values[index]
        if value then
            return value, self.scores[value]
        end
        return nil, nil
    end
end

---@class PriorityQueue.API
local API = {}

---@return PriorityQueue
function API.create()
    return setmetatable({ scores = {}, orders = {} }, M)
end

return API
