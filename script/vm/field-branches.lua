local fieldType = require 'vm.field-type'
local M = {}

---@class VM.FieldBranch
---@field value VM.Type
---@field label? string
---@field keys? table<string, true>

---@async
---@param vm VM
---@param value? VM.Value
---@return VM.Union?
local function alternatives(vm, value)
    for _ = 1, 8 do
        local union = ls.vm.asUnion(value)
        if union then return union end
        local alias = ls.vm.asType(value)
        if not alias or not alias.aliases or alias.aliases[2] or not alias.aliases[1] then return nil end
        value = ls.vm.aliasBase(vm, alias.aliases[1], alias)
    end
end

---@param member VM.Type
---@param key string
---@return string?
local function tag(member, key)
    for _, field in ipairs(member.fields or {}) do
        if field.name == key and not field.optional then
            local value = field.value
            if type(value) == 'string' or type(value) == 'number' or type(value) == 'boolean' then
                return ls.vm.viewBoundValue(value)
            end
        end
    end
end

---@param branches VM.FieldBranch[]
local function nameRecords(branches)
    for _, field in ipairs(branches[1].value.fields or {}) do
        local key = field.name
        if type(key) ~= 'string' or not key:match('^[%a_][%w_]*$') then goto continue end
        if not tag(branches[1].value, key) then goto continue end
        local seen, labels = {}, {}
        for i, branch in ipairs(branches) do
            local literal = tag(branch.value, key)
            if not literal or seen[literal] then goto continue end
            seen[literal] = true
            labels[i] = key .. ' = ' .. literal
        end
        for i, branch in ipairs(branches) do
            branch.label = branch.label or labels[i]
        end
        break
        ::continue::
    end
end

---@async
---@param vm VM
---@param value? VM.Value
---@return VM.FieldBranch[]?
local function collect(vm, value)
    local union = alternatives(vm, value)
    if not union or union.n > 32 or union.speculative then return nil end
    ---@type VM.FieldBranch[]
    local branches = {}
    local anonymous = false
    for _, member in union:each() do
        if ls.vm.isNilMember(member) then goto continue end
        local origin = ls.vm.asType(member)
        if not origin or ls.vm.isSpeculative(member) then return nil end
        local expanded, complete = ls.vm.expandAliases(member)
        local object = ls.vm.asType(expanded)
        if not complete or not object or not (object.classes or object.fields or object.indexer or object.indexers) then
            return nil
        end
        local label
        if origin.aliases or origin.classes then
            label = ls.vm.viewBoundValue(origin)
        else
            anonymous = true
        end
        local keys
        if object.fields and not object.indexers and not object.indexer and not object.inferredFields
        and not object.refinement and not object.exportRecord and not object.fallback then
            keys = {}
            for _, field in ipairs(object.fields) do
                if type(field.name) == 'string' then keys[field.name] = true end
            end
        end
        branches[#branches+1] = { value = object, label = label, keys = keys }
        ::continue::
    end
    if #branches < 2 then return nil end
    if anonymous then nameRecords(branches) end
    local seen = {}
    for _, branch in ipairs(branches) do
        local label = branch.label
        if not label or seen[label] or #label > 100 or label:find('[\r\n]') then
            for _, item in ipairs(branches) do item.label = nil end
            break
        end
        seen[label] = true
    end
    return branches
end

--- 仅在每个分支的字段状态都确定时列出部分分支独有的键。
---@async
---@param vm VM
---@param uri Uri
---@param value? VM.Value
---@param names table<string, true>
---@return table<string, string[]>?
function M.owners(vm, uri, value, names)
    local branches = collect(vm, value)
    if not branches then return nil end
    local result
    for name in pairs(names) do
        local count, found = 0, nil
        for _, branch in ipairs(branches) do
            local exists
            if branch.keys then
                exists = branch.keys[name]
            else
                local _, _, status = fieldType.evaluateAbstractField(vm, branch.value, name, true, uri)
                if status == 'unknown' then goto continue end
                exists = status == 'found'
            end
            if exists then
                count = count + 1
                found = found or {}
                if branch.label then found[#found+1] = branch.label end
            end
        end
        if found and count < #branches then
            result = result or {}
            result[name] = found
        end
        ::continue::
    end
    return result
end

return M
