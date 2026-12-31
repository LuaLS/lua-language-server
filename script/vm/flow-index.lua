local M = {}

---@param build VM.FlowBuild
---@param node? integer
---@return integer?
local function stableLocal(build, node)
    local ast = build.ast
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    if ast.kind[node] ~= 'read' then return nil end
    local graph = build.graph
    local binding = graph.definitions[node]
    if not binding or graph.capturedWrites[binding]
    or graph.castTargets[binding] then return nil end
    return binding
end

--- 按表和下标的局部绑定、一级固定字段区分重复读取。
---@param build VM.FlowBuild
---@param node? integer
---@param create? boolean
---@return VM.FlowKeyedSubject?
function M.subject(build, node, create)
    local ast = build.ast
    if ast.kind[node] ~= 'field' then return nil end
    local receiver = ast.first[node]
    local selector = ast.next[receiver]
    local root, key, parent, keyField
    if ast.kind[receiver] == 'field' then
        local base = ast.first[receiver]
        root = stableLocal(build, base)
        parent = ls.vm.getFixedFieldKey(ast, base)
        key = ls.vm.getFixedFieldKey(ast, receiver)
        if parent == nil or key == nil then return nil end
    else
        root = stableLocal(build, receiver)
        if ast.kind[selector] == 'field' then
            local base = ast.first[selector]
            key = stableLocal(build, base)
            keyField = ls.vm.getFixedFieldKey(ast, base)
            if keyField == nil then return nil end
        else
            key = stableLocal(build, selector)
        end
        if not key then return nil end
    end
    if not root then return nil end
    local known = build.indexGuards?[root]
    if known then
        for _, subject in ipairs(known) do
            if subject.key == key and subject.indexParent == parent and subject.indexField == keyField then
                return subject
            end
        end
    end
    if not create then return nil end
    local guards = build.indexGuards or {}
    known = known or {}
    local subject = { root = root, key = key, dynamicIndex = true, indexParent = parent, indexField = keyField }
    known[#known+1] = subject
    guards[root] = known
    build.indexGuards = guards
    return subject
end

--- 在判空和读取之间检查重新绑定、调用与写入。
---@param point VM.FlowPoint
---@param subject VM.FlowKeyedSubject
---@param limit? integer
---@return boolean
function M.invalidated(point, subject, limit)
    if point.firstCall and (not limit or point.firstCall < limit)
    or point.firstFieldWrite and (not limit or point.firstFieldWrite < limit) then return true end
    local first = point.firstWrite
    if not first or limit and first >= limit then return false end
    local events = assert(point.events)
    for i = first, limit and limit - 1 or #events do
        local event = events[i]
        if event.kind == 'write' and (event.declaration == subject.root
        or subject.indexParent == nil and event.declaration == subject.key) then return true end
    end
    return false
end

return M
