local guide = require 'parser.guide'
---@type VM.SignatureOverloadAPI
local signatureOverload = require 'vm.signature-overload'

---@class VM
local M = Class 'VM'

---@param ast LuaParser.Ast
---@param nodeId integer
---@return integer? callNode
---@return integer? argumentIndex
local function findTableArgument(ast, nodeId)
    local tableNode
    for candidate, kind in ipairs(ast.kind) do
        if kind == 'table' then
            local child = ast.first[candidate]
            while child do
                if child == nodeId then
                    tableNode = candidate
                    break
                end
                child = ast.next[child]
            end
            if tableNode then
                break
            end
        end
    end
    if ast.kind[nodeId] == 'table' then
        tableNode = nodeId
    end
    if not tableNode then
        return
    end
    local function unwrap(node)
        while node and ast.kind[node] == 'paren' do
            node = ast.first[node]
        end
        return node
    end
    for callNode, kind in ipairs(ast.kind) do
        if ls.vm.isCall(kind) then
            local callee = ast.first[callNode]
            if callee then
                local method = ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method'
                if method and unwrap(ast.first[callee]) == tableNode then
                    return callNode, 1
                end
                local argumentIndex = method and 2 or 1
                local argument = ast.next[callee]
                while argument do
                    if unwrap(argument) == tableNode then
                        return callNode, argumentIndex
                    end
                    argumentIndex = argumentIndex + 1
                    argument = ast.next[argument]
                end
            end
        end
    end
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param tableNode integer
---@param offset integer
---@return table<string, true>
---@return table<string, boolean> optional
---@return boolean recordOnly
local function getTableArgumentCompletionNames(context, uri, tableNode, offset)
    local vm = context.vm
    local ast = assert(vm.files[uri])
    local names = {}
    local optional = {}
    local call, index = findTableArgument(ast, tableNode)
    if not call or not index then
        return names, optional, false
    end
    local values, complete = signatureOverload.evaluateCallParameterValues(context, uri, ast, call, index, index)
    if not complete or not values then
        return names, optional, false
    end
    local recordOnly = values.n > 0
    ---@async
    local function collect(value)
        local expanded, resolved = ls.vm.expandAliases(value)
        if not resolved then
            recordOnly = false
            return
        end
        local union = ls.vm.asUnion(expanded)
        if union then
            for _, member in union:each() do
                collect(member)
            end
        else
            local fields = ls.vm.getNamedRecordFields(vm, expanded)
            if not fields then
                recordOnly = false
                return
            end
            for _, field in ipairs(fields) do
                names[field.name] = true
                optional[field.name] = field.optional == true and optional[field.name] ~= false
            end
        end
    end
    for position = 1, values.n do
        collect(values[position])
    end
    local field = ast.first[tableNode]
    while field do
        local start, finish = guide.getRange(ast, field)
        if start <= offset and offset <= finish then
            field = ast.next[field]
            goto continueField
        end
        if ast.kind[field] == 'table-name' then
            names[ast.data[field]] = nil
        elseif ast.kind[field] == 'table-index' then
            local key = ast.first[field]
            if ast.kind[key] == 'string' then
                names[ast.data[key]] = nil
            end
        end
        field = ast.next[field]
        ::continueField::
    end
    return names, optional, recordOnly
end

--- 查询调用实参表的具名字段候选。
---@async
---@param uri Uri
---@param tableNode integer
---@param offset integer
---@return table<string, true>
function M:getTableArgumentCompletionNames(uri, tableNode, offset)
    local names = self:withEvaluation(getTableArgumentCompletionNames, uri, tableNode, offset)
    return names
end

--- 查询调用实参表的字段候选及可选标记。
---@async
---@param uri Uri
---@param tableNode integer
---@param offset integer
---@return table<string, true> names
---@return table<string, boolean> optional
---@return boolean recordOnly
function M:getTableArgumentCompletionFields(uri, tableNode, offset)
    return self:withEvaluation(getTableArgumentCompletionNames, uri, tableNode, offset)
end

--- 查询作为调用实参的表构造键所对应的字段定义。
---@async
---@param uri Uri
---@param nodeId integer
---@return VM.Declarations?
function M:getTableArgumentFieldDefinitions(uri, nodeId)
    return self:withEvaluation(function (context) ---@async
        local ast = self.files[uri]
        if not ast or ast.kind[nodeId] ~= 'table-name' then
            return
        end
        local callNode, argumentIndex = findTableArgument(ast, nodeId)
        if not callNode or not argumentIndex then
            return
        end
        local values, complete = signatureOverload.evaluateCallParameterValues(context, uri, ast, callNode, argumentIndex)
        if not complete or not values then
            return
        end
        local name = ast.data[nodeId]
        if not name then
            return
        end
        local definitions
        local seen = {}
        ---@async
        ---@param value? VM.Value
        local function collect(value)
            if value == nil then
                return
            end
            local expanded, aliasesComplete = ls.vm.expandAliases(value)
            if not aliasesComplete or type(expanded) ~= 'table' or seen[expanded] then
                return
            end
            seen[expanded] = true
            local union = ls.vm.asUnion(expanded)
            if union then
                for index = 1, union.n do
                    collect(union[index])
                end
                return
            end
            local fields = ls.vm.getNamedRecordFields(self, expanded)
            if not fields then
                return
            end
            for _, field in ipairs(fields) do
                if field.name == name then
                    definitions = ls.vm.mergeFieldSources(definitions, field.sources)
                end
            end
        end
        for index = 1, values.n do
            collect(values[index])
        end
        return definitions
    end)
end
