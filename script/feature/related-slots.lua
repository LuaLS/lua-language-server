local branches = require 'vm.field-branches'
local M = {}

---@class Feature.RelatedSlots
---@field rows table<integer, string>[]
---@field variants VM.ValuePack[]
---@field names table<integer, string>
---@field positions integer[]
---@field current integer

--- 只显示与当前变量相关、且在不同分支有区别的位置。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@return Feature.RelatedSlots?
function M.query(vm, uri, node)
    local variants, names, current = ls.vm.previewRelatedSlots(vm, uri, node)
    if not variants or not names or not current then return nil end
    local rows = {}
    for i = 1, #variants do rows[i] = {} end
    local positions = {}
    ---@async
    local function column(slot)
        local distinct, count = {}, 0
        for i, pack in ipairs(variants) do
            local value = ls.vm.selectPackValue(pack, slot)
            if ls.vm.isSpeculative(value) then return false end
            local label = ls.vm.viewBoundValue(ls.vm.displayValue(value))
            if #label > 80 or label:find('[\r\n]') or label == 'any' or label == 'unknown' then return false end
            rows[i][slot] = label
            if not distinct[label] then
                distinct[label] = true
                count = count + 1
            end
        end
        return count > 1
    end
    if not column(current) then return nil end
    positions[1] = current
    for slot in pairs(names) do
        if slot ~= current and column(slot) then
            local byValue, reverse = {}, {}
            local unique, inverse = true, true
            for _, row in ipairs(rows) do
                local key, value = row[current], row[slot]
                if byValue[key] and byValue[key] ~= value then unique = false end
                if reverse[value] and reverse[value] ~= key then inverse = false end
                byValue[key], reverse[value] = value, key
            end
            if unique or inverse then positions[#positions+1] = slot end
        end
    end
    if #positions < 2 then return nil end
    table.sort(positions)
    return { rows = rows, variants = variants, names = names, positions = positions, current = current }
end

--- 展示同一组声明中各变量可能同时取得的类型。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@return string?
function M.describe(vm, uri, node)
    local group = M.query(vm, uri, node)
    if not group then return nil end
    local lines, seen = {}, {}
    for _, row in ipairs(group.rows) do
        local parts = {}
        for _, slot in ipairs(group.positions) do
            parts[#parts+1] = '{}: {}' % { group.names[slot], row[slot] }
        end
        local text = table.concat(parts, ', ')
        if not seen[text] then
            lines[#lines+1] = text
            seen[text] = true
        end
    end
    return ls.tools.markdown.create():append('lua', table.concat(lines, '\n')):string()
end

--- 为独有字段补充同组中能唯一选择该分支的字面量条件。
---@async
---@param vm VM
---@param uri Uri
---@param receiver integer
---@param owners? table<string, string[]>
---@return table<string, string>?
function M.fields(vm, uri, receiver, owners)
    if not owners then return nil end
    local group = M.query(vm, uri, receiver)
    local labels = {}
    if group then
        for _, slot in ipairs(group.positions) do
            if slot == group.current then goto continue end
            local choices, seen = {}, {}
            for i, row in ipairs(group.rows) do
                local value = ls.vm.selectPackValue(group.variants[i], slot)
                if type(value) == 'table' or seen[row[slot]] or choices[row[group.current]] then goto continue end
                seen[row[slot]] = true
                choices[row[group.current]] = '{} ({} = {})' % { row[group.current], group.names[slot], row[slot] }
            end
            labels = choices
            break
            ::continue::
        end
    end
    local result = {}
    for name, sources in pairs(owners) do
        local text = #sources == 1 and labels[sources[1]] or table.concat(sources, ' | ')
        result[name] = text == '' and ~'Only in some branches' or ~'Only in {}' % { text }
    end
    return result
end

--- 从字段读点的接收者查询与补全相同的分支说明。
---@async
---@param param Feature.Hover.Param
---@param field integer
---@param key string
---@return string?
function M.fieldNote(param, field, key)
    local receiver = param.snapshot.first[field]
    local graph = param.vm:getBindings(param.uri)
    if not receiver or graph?.fieldWritesByNode[field] then return nil end
    local base, ready = param.vm:evaluate(param.uri, receiver)
    if not ready then return nil end
    local owners = branches.owners(param.vm, param.uri, base, { [key] = true })
    return M.fields(param.vm, param.uri, receiver, owners)?[key]
end

return M
