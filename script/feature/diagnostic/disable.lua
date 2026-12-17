local guide = require 'parser.guide'
local define = require 'feature.diagnostic.define'

---@class Feature.Diagnostic.Disable
local M = {}

---@class Feature.Diagnostic.DisableRange
---@field mode 'disable' | 'enable'
---@field names table<string, true>?
---@field row integer
---@field offset integer

--- 从快照注解构造生效范围。
---@param ast LuaParser.Ast
---@param positionConverter PositionConverter
---@return Feature.Diagnostic.DisableRange[]
function M.buildRanges(ast, positionConverter)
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
                        names[define.canonicalName(ast.data[child])] = true
                    end
                    child = ast.next[child]
                end
                local start = guide.getRange(ast, node)
                local row = positionConverter:offsetToPosition(start)
                local function add(action, at)
                    ranges[#ranges+1] = { mode = action, names = names, row = at, offset = start }
                end
                if mode == 'disable-next-line' then
                    add('disable', row + 1)
                    add('enable', row + 2)
                elseif mode == 'disable-line' then
                    add('disable', row)
                    add('enable', row + 1)
                elseif mode == 'disable' then
                    add('disable', row + 1)
                elseif mode == 'enable' then
                    add('enable', row + 1)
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
---@param first? integer
---@return boolean
function M.isDisabled(ranges, row, name, isSyntax, first)
    if #ranges == 0 then
        return false
    end
    local count = 0
    for _, range in ipairs(ranges) do
        if range.row > row then
            break
        end
        if (not first or range.offset >= first)
        and (range.names and define.matchesAny(range.names, name) or not range.names and not isSyntax) then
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
