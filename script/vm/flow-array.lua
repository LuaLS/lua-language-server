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

--- 数值循环从正整数递增到同一局部数组的长度时，循环体排除空表来源。
---@param build VM.FlowBuild
---@param binding? integer
---@param first? integer
---@return VM.FlowKeyedSubject?
function M.numericLoop(build, binding, first)
    local ast, graph = build.ast, build.graph
    if not binding or not first or ast.kind[first] ~= 'integer' or (ast.data[first] or 0) < 1
    or ast.numberSuffixes[first] or graph.reassignedLocals[binding] or graph.capturedWrites[binding]
    or graph.castTargets[binding] then return nil end
    local limit = ast.next[first]
    if ast.kind[limit] ~= 'unary' or ast.data[limit] ~= '#' then return nil end
    local step = ast.next[limit]
    if ast.kind[step] ~= 'block' and (ast.kind[step] ~= 'integer' or (ast.data[step] or 0) < 1
    or ast.numberSuffixes[step]) then return nil end
    local operand = ast.first[limit]
    if not operand or ast.kind[operand] ~= 'read' then return nil end
    local root = graph.definitions[operand]
    if not root or graph.reassignedLocals[root] or graph.capturedWrites[root]
    or graph.castTargets[root] or graph.localOwners[root] ~= graph.localOwners[binding] then return nil end
    local target = subjectOf(build, operand)
    if not target then return nil end
    return {
        root = root, key = target.key, arrayKeys = target.arrayKeys,
        arrayBound = { node = first, binding = binding, nextIndex = false, numericLoop = true },
    }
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
    if ast.kind[right] == 'read' and (operator == '>' or operator == '>=') then
        local binding = build.graph.definitions[right]
        local operand = ast.first[left]
        if not binding or not operand or not build.graph.reassignedLocals[binding]
        or build.graph.parameters[binding] or build.graph.capturedWrites[binding]
        or build.graph.castTargets[binding] then return nil end
        local target = subjectOf(build, operand)
        if not target then return nil end
        return {
            root = target.root,
            key = target.key,
            arrayKeys = target.arrayKeys,
            arrayBound = { node = right, binding = binding, nextIndex = operator == '>' },
        }, true
    end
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

--- 仅对独立且稳定的长度比较保存从声明点开始的条件证据。
---@param build VM.FlowBuild
---@param flag integer
---@param initial integer
---@param truthy integer
---@param falsy integer
function M.link(build, flag, initial, truthy, falsy)
    local ast, graph = build.ast, build.graph
    if build.arrayFlags?[flag] or graph.reassignedLocals[flag]
    or ast.next[flag] ~= initial or ast.next[initial] then return end
    local node = unwrap(ast, initial)
    local negated = false
    while ast.kind[node] == 'unary' and (ast.data[node] == 'not' or ast.data[node] == '!') do
        local operand = ast.first[node]
        if not operand then return end
        negated = not negated
        node = unwrap(ast, operand)
    end
    if ast.kind[node] ~= 'binary' then return end
    local left = ast.first[node]
    if not left then return end
    local right = ast.next[left]
    if not right then return end
    local subject, positive = M.test(build, ast.data[node], left, right)
    if not subject or subject.arrayBound or graph.reassignedLocals[subject.root]
    or graph.capturedWrites[subject.root] or graph.castTargets[subject.root] then return end
    build.arrayFlags = build.arrayFlags or {}
    build.arrayFlags[flag] = {
        root = subject.root,
        key = subject.key,
        arrayKeys = subject.arrayKeys,
        arrayFlag = flag,
        arrayExclude = positive ~= negated and falsy or truthy,
    }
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
        if event.kind == 'write'
        and (event.declaration == subject.root or event.declaration == subject.arrayBound?.binding) then return true end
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

local function active(point, subject, order)
    if type(subject) ~= 'table' or not subject.arrayKeys then return false end
    if subject.arrayFlag then
        local fact = point.facts?[subject.arrayFlag]
        if not fact or fact & assert(subject.arrayExclude) ~= 0 then return false end
    end
    return not M.invalidated(point, subject, order)
end

local function preferredProof(previous, subject)
    local flag = subject.arrayFlag
    if flag and (type(previous) ~= 'number' or previous < flag) then return flag end
    return previous or true
end

---@param build VM.FlowBuild
---@param index integer
---@param bound VM.ArrayBound
---@return boolean
local function matchesIndex(build, index, bound)
    local ast = build.ast
    index = unwrap(ast, index)
    if bound.nextIndex then
        if ast.kind[index] ~= 'binary' or ast.data[index] ~= '+' then return false end
        local left = ast.first[index]
        local right = left and ast.next[left]
        if not left or not right then return false end
        local step = unwrap(ast, right)
        if ast.kind[step] ~= 'integer' or ast.data[step] ~= 1 or ast.numberSuffixes[step] then return false end
        index = unwrap(ast, left)
    end
    return ast.kind[index] == 'read' and build.graph.definitions[index] == bound.binding
end

--- 按数组路径保留固定首项或循环当前下标的长度证明。
---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param order integer
---@param node integer
---@return true|integer|nil
---@return VM.ArrayBound?
function M.element(build, point, order, node)
    local ast = build.ast
    local receiver = ast.first[node]
    if not receiver then return nil end
    local key = ls.vm.getFixedFieldKey(ast, receiver)
    if key ~= nil and key ~= 1 then return nil end
    local proof
    for subject in pairs(point.facts or {}) do
        if active(point, subject, order) and samePath(build, receiver, subject)
        and not build.graph.reassignedLocals[subject.root] and not build.graph.capturedWrites[subject.root] then
            local bound = subject.arrayBound
            if bound then
                local index = ast.next[receiver]
                if index and matchesIndex(build, index, bound) then return nil, bound end
            elseif key == 1 then
                proof = preferredProof(proof, subject)
            end
        end
    end
    return proof
end

local function recordCall(build, point, order, call)
    local ast = build.ast
    local callee = ast.first[call]
    for subject in pairs(point.facts or {}) do
        if not active(point, subject, order) or subject.arrayBound then goto continue end
        local index = (ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method') and 2 or 1
        local argument = ast.next[callee]
        while argument do
            if samePath(build, argument, subject) then
                local reads = build.graph.flowReads
                local source = unwrap(ast, argument)
                local read = reads[source] or {}
                read.nonEmpty = preferredProof(read.nonEmpty, subject)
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
