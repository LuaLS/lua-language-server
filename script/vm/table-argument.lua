local selectBranch = require 'vm.constructor-branch'
local guide = require 'parser.guide'
local constructorFields = require 'vm.constructor-fields'
---@type VM.SignatureOverloadAPI
local signatureOverload = require 'vm.signature-overload'

---@class VM
local M = Class 'VM'

---@param ast LuaParser.Ast
---@param node? integer
---@return integer?
local function unwrap(ast, node)
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    return node
end

--- 定位表构造式所在的实参，方法接收者占首位。
---@param ast LuaParser.Ast
---@param callNode integer
---@param tableNode integer
---@return integer?
function ls.vm.constructorArgumentIndex(ast, callNode, tableNode)
    local callee = ast.first[callNode]
    if not callee then return nil end
    tableNode = unwrap(ast, tableNode)
    local method = ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method'
    if method and unwrap(ast, ast.first[callee]) == tableNode then return 1 end
    local index = method and 2 or 1
    local argument = ast.next[callee]
    while argument do
        if unwrap(ast, argument) == tableNode then return index end
        index = index + 1
        argument = ast.next[argument]
    end
    return nil
end

---@param ast LuaParser.Ast
---@param nodeId integer
---@return integer? callNode
---@return integer? argumentIndex
---@return integer? tableNode
local function findTableArgument(ast, nodeId)
    local tableNode = ast.kind[nodeId] == 'table' and nodeId
    if not tableNode then
        for candidate in guide.eachKind(ast, 'table') do
            local child = ast.first[candidate]
            while child do
                if child == nodeId then
                    tableNode = candidate
                    break
                end
                child = ast.next[child]
            end
            if tableNode then break end
        end
    end
    if not tableNode then return end
    for callNode in guide.eachKind(ast, 'call', 'safe-call') do
        local index = ls.vm.constructorArgumentIndex(ast, callNode, tableNode)
        if index then return callNode, index, tableNode end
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
        expanded = selectBranch(vm, ast, tableNode, expanded)
        local union = ls.vm.asUnion(expanded)
        if union then
            for _, member in union:each() do
                collect(member)
            end
        else
            local fields, only = constructorFields(vm, expanded, uri, tableNode)
            if not only then recordOnly = false end
            if not fields then return end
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
        if not ast then return end
        local key = nodeId
        if ast.kind[nodeId] == 'table-index' then
            key = ast.first[nodeId]
            if ast.kind[key] ~= 'string' then return end
        elseif ast.kind[nodeId] ~= 'table-name' then
            return
        end
        local callNode, argumentIndex, tableNode = findTableArgument(ast, nodeId)
        if not callNode or not argumentIndex or not tableNode then
            return
        end
        local values, complete = signatureOverload.evaluateCallParameterValues(context, uri, ast, callNode, argumentIndex)
        if not complete or not values then
            return
        end
        local name = ast.data[key]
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
            expanded = selectBranch(self, ast, tableNode, expanded)
            local union = ls.vm.asUnion(expanded)
            if union then
                for index = 1, union.n do
                    collect(union[index])
                end
                return
            end
            local fields = constructorFields(self, expanded)
            if not fields then
                return
            end
            for _, field in ipairs(fields) do
                if field.name == name then
                    definitions = ls.vm.mergeFieldSources(definitions, ls.vm.fieldSources(field))
                end
            end
        end
        for index = 1, values.n do
            collect(values[index])
        end
        return definitions
    end)
end
