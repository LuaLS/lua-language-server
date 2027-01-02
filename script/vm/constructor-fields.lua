local classField = require 'vm.class-field'
local classCall = require 'vm.generic-class-call'
local fieldKey = require 'vm.field-key'
local canInitialize = require 'vm.member-access'

--- 取得构造式可提示和导航的具名字段，混合索引表仍允许其他输入。
---@async
---@param vm VM
---@param expected? VM.Value
---@return VM.RecordField[]?
---@return boolean recordOnly
local function collect(vm, expected)
    local fields = ls.vm.getNamedRecordFields(vm, expected)
    if fields then return fields, true end
    local expanded, complete = ls.vm.expandAliases(expected)
    local abstract = complete and ls.vm.asType(expanded)
    if not abstract then return nil, false end
    local classes = abstract.classes
    if classes then
        ---@type VM.ClassCompletionPlan
        local plan = {}
        local names = classField.classFieldNames(vm, classes, abstract.arguments, nil, nil, nil, nil, plan)
        if not names or not plan.hasIndex then return nil, false end
        fields = {}
        for _, name in ipairs(names) do
            local member = classField.record(vm, classes, name, abstract.arguments, nil, 'declarations', true, abstract.prototype)
            if member then fields[#fields+1] = member end
        end
    elseif abstract.indexer or abstract.indexers then
        fields = {}
        for _, member in ipairs(abstract.fields or {}) do
            fields[#fields+1] = member
        end
        for _, member in ipairs(fieldKey.stringIndexes(abstract) or {}) do
            fields[#fields+1] = member
        end
    end
    return fields, false
end

--- 补全只展示当前位置能填写的字段，导航保留声明来源。
---@async
---@param vm VM
---@param expected? VM.Value
---@param uri? Uri
---@param node? integer
---@return VM.RecordField[]?
---@return boolean recordOnly
return function (vm, expected, uri, node)
    if type(expected) == 'table' and vm.tableSources[expected] then
        expected = classCall.argumentClass(vm, expected) or expected
    end
    local fields, recordOnly = collect(vm, expected)
    if not fields or not uri or not node then return fields, recordOnly end
    local visible
    for i, field in ipairs(fields) do
        local name = field.name
        if type(name) == 'string' and canInitialize(vm, uri, node, expected, name) then
            if visible then visible[#visible+1] = field end
        elseif not visible then
            visible = table.move(fields, 1, i - 1, 1, {})
        end
    end
    return visible or fields, recordOnly
end
