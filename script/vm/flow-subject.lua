local literalOf = require 'vm.field-key'.literalOf
local indexFlow = require 'vm.flow-index'
local sourceFlow = require 'vm.flow-sources'
local indexGuard = require 'vm.index-guard'

--- 读取字段接收者之后的固定字面量键。
---@param ast LuaParser.Ast
---@param receiver? integer
---@return VM.FlowKey?
function ls.vm.getFixedFieldKey(ast, receiver)
    local key = ast.next[receiver]
    local kind = ast.kind[key]
    if kind == 'field-name' or kind == 'string' or kind == 'integer' or kind == 'float' or kind == 'boolean' then
        return ast.data[key]
    end
    if key and (kind == 'unary' or kind == 'paren') then
        return (literalOf(ast, key))
    end
end

local fieldKey = ls.vm.getFixedFieldKey

--- 解析可跟踪的局部绑定或字段，按需登记字段身份。
---@param build VM.FlowBuild
---@param node? integer
---@param create? boolean
---@param executedChain? boolean
---@return VM.FlowValueSubject?
local function subjectOf(build, node, create, executedChain)
    local ast = build.ast
    local graph = build.graph
    local fields = build.fields
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    local kind = ast.kind[node]
    if kind == 'read' then
        return graph.definitions[node]
    end
    if kind ~= 'field' and kind ~= 'method' and not (executedChain and kind == 'safe-field') then
        return nil
    end
    local receiver = ast.first[node]
    if ast.kind[receiver] ~= 'read' then return nil end
    local root = graph.definitions[receiver]
    local global = not root and sourceFlow.globalName(ast, graph, receiver) or nil
    local owner = root or global
    local key = fieldKey(ast, receiver)
    if not owner or key == nil then return nil end
    local known = fields[owner]
    local field = known?[key]
    if not field and create then
        known = known or {}
        field = { root = root or 0, global = global, key = key }
        if root and graph.capturedWrites[root] then field.captured = true end
        known[key] = field
        fields[owner] = known
    end
    return field
end

--- 查找条件为真时能得到保护的对象。
---@param build VM.FlowBuild
---@param node? integer
---@param executedChain? boolean
---@return VM.FlowValueSubject?
local function guardSubject(build, node, executedChain)
    local subject = subjectOf(build, node, true, executedChain)
    if subject then return subject end
    local ast = build.ast
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    if ast.kind[node] == 'field' then
        local index = indexFlow.subject(build, node, true)
        if index then return index end
    end
    local name = sourceFlow.globalName(ast, build.graph, node)
    if not name then return nil end
    local globals = build.fields[0] or {}
    build.fields[0] = globals
    globals[name] = globals[name] or { root = 0, key = name }
    return globals[name]
end

--- 确定与字面量比较时可以收窄的对象。
---@param build VM.FlowBuild
---@param node? integer
---@param literal? VM.FlowKey
---@return VM.FlowValueSubject?
local function comparisonSubjectOf(build, node, literal)
    if literal == nil then return guardSubject(build, node) end
    local subject = subjectOf(build, node, true)
    if subject then return subject end
    local ast = build.ast
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    if not node or ast.kind[node] ~= 'call' or ls.vm.hasSafeChain(ast, node) then
        return nil
    end
    local argument, selector = indexGuard.arguments(ast, node)
    if not argument or selector and (type(literal) ~= 'boolean' or ast.kind[selector] ~= 'string' or ast.next[selector]) then
        return nil
    end
    while ast.kind[argument] == 'paren' do argument = ast.first[argument] end
    local receiver
    if ast.kind[argument] == 'binary' and ast.data[argument] == 'and' then
        local left = ast.first[argument]
        receiver = subjectOf(build, left)
        if type(receiver) ~= 'number' then return nil end
        argument = ast.next[left]
    end
    local root = subjectOf(build, argument, true)
    if type(root) == 'number' and not receiver then
        return { root = root, key = node, call = node }
    end
    if type(root) ~= 'table' or receiver and receiver ~= root.root
    or build.graph.capturedWrites[root.root] then
        return nil
    end
    root.hasFieldTests = true
    return { root = root.root, global = root.global, key = root.key, fieldCall = node, shortCircuit = receiver and true or nil }
end

--- 复用同一对象和字面量对应的比较条件。
---@param comparisons VM.FlowComparisons
---@param subject VM.FlowValueSubject
---@param value VM.FlowKey
---@param order integer
---@return VM.FlowComparison
local function comparisonOf(comparisons, subject, value, order)
    local known = comparisons[subject] or {}
    comparisons[subject] = known
    for _, comparison in ipairs(known) do
        if comparison.value == value then
            comparison.order = math.min(comparison.order, order)
            return comparison
        end
    end
    local root
    if type(subject) == 'table' then
        root = subject.root
    else
        root = subject
    end
    local comparison = { root = root, subject = subject, value = value, order = order }
    known[#known+1] = comparison
    return comparison
end

--- 判断是否为普通调用或可选调用。
---@param kind? string
---@return boolean
local function isCall(kind)
    return kind == 'call' or kind == 'safe-call'
end

return {
    subjectOf = subjectOf,
    guardSubject = guardSubject,
    comparisonSubjectOf = comparisonSubjectOf,
    comparisonOf = comparisonOf,
    isCall = isCall,
}
