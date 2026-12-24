local M = {}

local reverse = { ['>'] = '<', ['>='] = '<=', ['<'] = '>', ['<='] = '>=' }

---@param ast LuaParser.Ast
---@param node integer
---@return integer
local function unwrap(ast, node)
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    return node
end

---@param build VM.FlowBuild
---@param node integer
---@param subject VM.FlowKeyedSubject
---@return boolean
local function samePath(build, node, subject)
    local ast, graph = build.ast, build.graph
    node = unwrap(ast, node)
    local keys = assert(subject.arrayKeys)
    for index, key in ipairs(keys) do
        if ast.kind[node] == 'read' then
            return index == #keys and subject.root == 0 and graph.environments[node] == true and ast.data[node] == key
        end
        if ast.kind[node] ~= 'field' then return false end
        local receiver = assert(ast.first[node])
        if ls.vm.getFixedFieldKey(ast, receiver) ~= key then return false end
        node = unwrap(ast, receiver)
    end
    return ast.kind[node] == 'read' and graph.definitions[node] == subject.root
end

---@param build VM.FlowBuild
---@param node integer
---@return VM.FlowKeyedSubject?
local function subjectOf(build, node)
    local ast, graph = build.ast, build.graph
    for _, subject in ipairs(build.arrays or {}) do
        if samePath(build, node, subject) then return subject end
    end
    local keys = {}
    local current = unwrap(ast, node)
    while ast.kind[current] == 'field' do
        local receiver = assert(ast.first[current])
        local key = ls.vm.getFixedFieldKey(ast, receiver)
        if key == nil then return nil end
        keys[#keys+1] = key
        current = unwrap(ast, receiver)
    end
    if ast.kind[current] ~= 'read' then return nil end
    local root = graph.definitions[current]
    if not root then
        if graph.environments[current] ~= true then return nil end
        root = 0
        keys[#keys+1] = ast.data[current]
    end
    local subject = { root = root, key = node, arrayKeys = keys }
    build.arrays = build.arrays or {}
    build.arrays[#build.arrays+1] = subject
    return subject
end

--- 只记录长度比较中能排除零的分支。
---@param build VM.FlowBuild
---@param operator string
---@param left integer
---@param right integer
---@return VM.FlowKeyedSubject?
---@return boolean? whenTrue
function M.test(build, operator, left, right)
    local ast = build.ast
    left, right = unwrap(ast, left), unwrap(ast, right)
    if ast.kind[right] == 'unary' then
        left, right = right, left
        operator = reverse[operator] or operator
    end
    if ast.kind[left] ~= 'unary' or ast.data[left] ~= '#' then return nil end
    if ast.kind[right] ~= 'integer' and ast.kind[right] ~= 'float' then return nil end
    local value = ast.data[right]
    local positive
    if operator == '>' and value >= 0 or operator == '>=' and value > 0
    or operator == '==' and value > 0 or (operator == '~=' or operator == '!=') and value == 0 then
        positive = true
    elseif operator == '<=' and value >= 0 or operator == '<' and value > 0
        or operator == '==' and value == 0 or (operator == '~=' or operator == '!=') and value > 0 then
        positive = false
    else
        return nil
    end
    local operand = ast.first[left]
    if not operand then return nil end
    return subjectOf(build, operand), positive
end

--- 重绑、路径覆盖和可能经别名进行的下标写入使长度证明失效，形参属性在求值时确认。
---@param point VM.FlowPoint
---@param subject VM.FlowKeyedSubject
---@param limit? integer
---@return boolean
function M.invalidated(point, subject, limit)
    if not point.firstWrite and not point.firstFieldWrite then return false end
    local events = assert(point.events)
    for index = 1, limit and limit - 1 or #events do
        local event = events[index]
        if event.kind == 'write' and event.declaration == subject.root then return true end
        if event.kind == 'clear-fields' then return true end
        if event.kind == 'field-write' then
            if event.key == nil or type(event.key) == 'number' then return true end
            for _, key in ipairs(assert(subject.arrayKeys)) do
                if key == event.key then return true end
            end
        end
    end
    return false
end

local function recordCall(build, point, order, call)
    local ast = build.ast
    local callee = ast.first[call]
    for subject in pairs(point.facts or {}) do
        if type(subject) ~= 'table' or not subject.arrayKeys then goto continue end
        if M.invalidated(point, subject, order) then goto continue end
        local index = (ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method') and 2 or 1
        local argument = ast.next[callee]
        while argument do
            if samePath(build, argument, subject) then
                local reads = build.graph.flowReads
                local source = unwrap(ast, argument)
                local read = reads[source] or {}
                read.nonEmpty = true
                reads[source] = read
                local target = reads[callee] or {}
                target.nonEmptyArguments = target.nonEmptyArguments or {}
                target.nonEmptyArguments[index] = source
                reads[callee] = target
            end
            argument, index = ast.next[argument], index + 1
        end
        ::continue::
    end
end

--- 为长度判断后的所有直接实参记录非空证据。
---@param build VM.FlowBuild
---@param point VM.FlowPoint
function M.recordArguments(build, point)
    local events = assert(point.events)
    for order = assert(point.firstCall), #events do
        local event = events[order]
        if event.kind == 'call' and event.node then
            recordCall(build, point, order, event.node)
        end
    end
end

return M
