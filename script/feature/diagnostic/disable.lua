local guide = require 'parser.guide'

---@class Feature.Diagnostic.Disable
local M = {}

---@class Feature.Diagnostic.DisableRange
---@field mode 'disable' | 'enable'
---@field names table<string, true>?
---@field row integer

---@param text string
---@param offset integer
---@return integer row 从零开始的行号
local function rowOf(text, offset)
    local _, count = text:sub(1, offset):gsub('\n', '')
    return count
end

--- 从快照注解构造生效范围。
---@param ast LuaParser.Ast
---@param text string
---@return Feature.Diagnostic.DisableRange[]
function M.buildRanges(ast, text)
    local ranges = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'cat-diagnostic' then
            local modeNode = ast.first[node]
            local mode = modeNode and ast.kind[modeNode] == 'cat-diagnostic-mode'
                and ast.data[modeNode] or nil
            if mode then
                local names
                local child = ast.next[modeNode]
                while child do
                    if ast.kind[child] == 'cat-diagnostic-name' then
                        names = names or {}
                        names[ast.data[child]] = true
                    end
                    child = ast.next[child]
                end
                local start = guide.getRange(ast, node)
                local row = rowOf(text, start)
                if mode == 'disable-next-line' then
                    ranges[#ranges+1] = { mode = 'disable', names = names, row = row + 1 }
                    ranges[#ranges+1] = { mode = 'enable',  names = names, row = row + 2 }
                elseif mode == 'disable-line' then
                    ranges[#ranges+1] = { mode = 'disable', names = names, row = row }
                    ranges[#ranges+1] = { mode = 'enable',  names = names, row = row + 1 }
                elseif mode == 'disable' then
                    ranges[#ranges+1] = { mode = 'disable', names = names, row = row + 1 }
                elseif mode == 'enable' then
                    ranges[#ranges+1] = { mode = 'enable',  names = names, row = row + 1 }
                end
            end
        end
    end
    table.sort(ranges, function (a, b)
        return a.row < b.row
    end)
    return ranges
end

---@param ranges Feature.Diagnostic.DisableRange[]
---@param row integer
---@param name string
---@param isSyntax boolean
---@return boolean
function M.isDisabled(ranges, row, name, isSyntax)
    if #ranges == 0 then
        return false
    end
    local count = 0
    for _, range in ipairs(ranges) do
        if range.row > row then
            break
        end
        if (range.names and range.names[name])
        or (not range.names and not isSyntax) then
            if range.mode == 'disable' then
                count = count + 1
            elseif range.mode == 'enable' then
                count = count - 1
            end
        end
    end
    return count > 0
end

return M
