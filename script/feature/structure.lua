local guide = require 'parser.guide'

---@class Feature.Structure
local M = {}
ls.feature.structure = M

local maxDepth = 80

--- 从新快照构造编辑器的语法树视图，范围使用文档字节偏移。
---@param ast LuaParser.Ast
---@param text string
---@return table
function M.tree(ast, text)
    local function visit(node, depth)
        local start, finish = guide.getRange(ast, node)
        local item = {
            name = ast.kind[node],
            attr = { range = { start = start, ['end'] = finish } },
        }
        local child = ast.first[node]
        if child and depth < maxDepth then
            local children = {}
            while child do
                children[#children+1] = visit(child, depth + 1)
                child = ast.next[child]
            end
            item.children = children
        elseif finish > start then
            item.name = item.name .. ' ' .. text:sub(start + 1, finish):sub(1, 100)
        end
        return item
    end
    return visit(ast.root, 0)
end

---@param text string
---@param first integer
---@param last integer
---@return integer?
local function delimiterWidth(text, first, last)
    local quote = text:sub(first + 1, first + 1)
    if quote == '[' then
        local equals = text:match('^%[(=*)%[', first + 1)
        if equals and text:sub(last - #equals - 1, last) == ']' .. equals .. ']' then
            return #equals + 2
        end
        return nil
    end
    if text:sub(last, last) ~= quote then return nil end
    local i = last - 1
    while i > first and text:byte(i) == 92 do
        i = i - 1
    end
    return (last - i) % 2 == 1 and 1 or nil
end

---@param left Range
---@param right Range
---@return boolean
local function smaller(left, right)
    local a = left[2] - left[1]
    local b = right[2] - right[1]
    if a == b then return left[1] > right[1] end
    return a < b
end

---按光标顺序生成从内到外的连续选区，每个不同位置只收集一次。
---@param ast LuaParser.Ast
---@param text string
---@param offsets integer[]
---@return Range[][]
function M.selectionRanges(ast, text, offsets)
    ---@type table<integer, Range[]>
    local groups = {}
    local sorted = {}
    for _, offset in ipairs(offsets) do
        if not groups[offset] then
            groups[offset] = {}
            sorted[#sorted+1] = offset
        end
    end
    if #sorted == 0 then return {} end
    table.sort(sorted)
    ---@param first integer
    ---@param last integer
    local function add(first, last)
        if last <= first or first > sorted[#sorted] or last < sorted[1] then return end
        local lo, hi = 1, #sorted
        while lo < hi do
            local mid = (lo + hi) // 2
            if sorted[mid] < first then
                lo = mid + 1
            else
                hi = mid
            end
        end
        for i = lo, #sorted do
            local offset = sorted[i]
            if offset > last then break end
            local ranges = groups[offset]
            ranges[#ranges+1] = { first, last }
        end
    end
    for node, kind in ipairs(ast.kind) do
        if kind ~= 'block' and kind ~= 'return' then
            local first, last = guide.getRange(ast, node)
            add(first, last)
            if kind == 'string' and first <= sorted[#sorted] and last >= sorted[1] then
                local width = delimiterWidth(text, first, last)
                if width then add(first + width, last - width) end
            end
        end
    end
    for offset, ranges in pairs(groups) do
        table.sort(ranges, smaller)
        local chain = {}
        for _, range in ipairs(ranges) do
            local inner = chain[#chain]
            if not inner or range[1] <= inner[1] and range[2] >= inner[2]
            and (range[1] < inner[1] or range[2] > inner[2]) then
                chain[#chain+1] = range
            end
        end
        if #chain == 0 then
            chain[1] = { offset, offset }
        elseif #chain > maxDepth then
            local half = maxDepth // 2
            table.move(chain, #chain - half + 1, #chain, half + 1)
            for i = #chain, maxDepth + 1, -1 do
                chain[i] = nil
            end
        end
        groups[offset] = chain
    end
    local result = {}
    for i, offset in ipairs(offsets) do
        result[i] = groups[offset]
    end
    return result
end
