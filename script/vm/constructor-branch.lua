local classField = require 'vm.class-field'
local fieldKey = require 'vm.field-key'

---@param ast LuaParser.Ast
---@param node integer
---@return table<string, VM.FlowKey>?
local function literalFields(ast, node)
    local field = ast.first[node]
    local found, seen = {}, {}
    while field do
        if ast.kind[field] ~= 'table-item' then
            local key, value = ls.vm.constructorField(ast, field, 0)
            if key == nil or seen[key] then return nil end
            seen[key] = true
            if type(key) == 'string' and value and not ast.tableFieldAnnotations[field] then
                found[key] = fieldKey.literalOf(ast, value)
            end
        end
        field = ast.next[field]
    end
    if next(found) then return found end
end

---@async
---@param vm VM
---@param member VM.Type
---@param name string
---@param actual VM.FlowKey
---@return boolean?
local function matches(vm, member, name, actual)
    local field
    if member.classes then
        field = classField.record(vm, member.classes, name, member.arguments, nil, 'declarations', false, member.prototype, true)
    else
        for _, item in ipairs(member.fields or {}) do
            if item.name == name then
                field = item
                break
            end
        end
    end
    if not field or field.accessor or field.readonly then return nil end
    local expected, ready = ls.vm.expandAliases(field.value)
    if not ready then return nil end
    if type(expected) ~= 'table' then return expected == actual end
    local union = ls.vm.asUnion(expected)
    if not union then return nil end
    local matched = false
    for _, value in union:each() do
        if type(value) == 'table' then return nil end
        if value == actual then matched = true end
    end
    return matched
end

--- 按构造式中已写明的字面量键值筛选唯一可确定的联合成员。
---@async
---@param vm VM
---@param ast LuaParser.Ast
---@param node integer
---@param value? VM.Value
---@return VM.Value?
return function (vm, ast, node, value)
    local union = ls.vm.asUnion(value)
    if not union or ls.vm.isSpeculative(value) then return value end
    local literals = literalFields(ast, node)
    if not literals then return value end
    local members = {}
    for _, branch in union:each() do
        if branch ~= nil then
            local expanded, ready = ls.vm.expandAliases(branch)
            local member = ready and ls.vm.asType(expanded)
            if not member or ls.vm.isSpeculative(member) then return value end
            members[#members+1] = member
        end
    end
    if #members < 2 then return value end
    local excluded = {}
    for name, actual in pairs(literals) do
        local rejected = {}
        for index, member in ipairs(members) do
            local match = matches(vm, member, name, actual)
            if match == nil then goto continue end
            if not match then rejected[#rejected+1] = index end
        end
        for _, index in ipairs(rejected) do excluded[index] = true end
        ::continue::
    end
    local selected
    for index, member in ipairs(members) do
        if not excluded[index] then
            if selected then return value end
            selected = member
        end
    end
    return selected or value
end
