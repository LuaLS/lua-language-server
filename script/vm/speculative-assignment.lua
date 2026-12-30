local classField = require 'vm.class-field'
local M = {}

---@class VM.Graph
---@field parameterAssignments? table<integer, table<integer, integer[]>>

--- 记录方法中未标注形参直接写入接收者固定字段的位置。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param write VM.FieldWrite
---@param receiver integer
---@param read integer
function M.index(ast, graph, write, receiver, read)
    local declaration = graph.definitions[read]
    local slot = graph.parameters[declaration]
    if not slot or slot.index == 0 or slot.typeNode or slot.functionNode ~= graph.readOwners[read]
    or graph.reassignedLocals[declaration] or graph.capturedWrites[declaration] or graph.castTargets[declaration]
    or write.conditional or write.loop or write.effect or write.declaredType or write.castActions
    or graph.classTypes[write.target] or (write.returnIndex or 1) ~= 1
    or graph.fieldScopeHasJumps[write.scope] then return end
    local owner = graph.definitions[receiver]
    local key = ls.vm.getFixedFieldKey(ast, receiver)
    if not owner or not graph.classTypes[owner] or graph.reassignedLocals[owner] or graph.castTargets[owner]
    or type(key) ~= 'string' then return end
    local sites = graph.parameterAssignments or {}
    local parameters = sites[slot.functionNode] or {}
    local fields = parameters[slot.index] or {}
    fields[#fields+1] = receiver
    parameters[slot.index] = fields
    sites[slot.functionNode] = parameters
    graph.parameterAssignments = sites
end

---@async
---@param vm VM
---@param uri Uri
---@param classes VM.TypeDeclaration[]
---@param key string
---@return VM.Type|false|nil
local function requiredField(vm, uri, classes, key)
    local direct, directional = false, false
    local value, ready, status = classField.evaluateClassField(vm, classes, key, false, nil, {
        source = 'declarations',
        writing = true,
        hideNonPublic = true,
        onDirection = function ()
            directional = true
        end,
        onDefinitions = function (locations)
            local source, nodes = next(locations)
            if not source or not nodes or #nodes ~= 1 or next(locations, source) then return end
            local sourceAst = assert(vm.files[source])
            local node = nodes[1]
            direct = sourceAst.kind[node] == 'cat-entry-name' and sourceAst.data[node] == key
                 and sourceAst.kind[sourceAst.next[node]] == 'cat-name'
        end,
    })
    if directional then return false end
    if status == 'missing' then return nil end
    if not direct or not ready or ls.vm.isSpeculative(value) then return false end
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete or ls.vm.isSpeculative(expanded) then return false end
    local candidate = ls.vm.asType(expanded)
    if not candidate or not candidate.classes or candidate.arguments or ls.vm.isBasicType(candidate.type)
    or not ls.vm.sameTypeDeclarations(candidate.classes, vm:getTypeDeclarations(uri, candidate.type)) then return false end
    return candidate
end

--- 按形参赋值目标的明确类声明推测形参，忽略没有声明的其他字段。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fields integer[]
---@return VM.Type?
function M.infer(vm, uri, ast, graph, fields)
    local candidate
    for _, receiver in ipairs(fields) do
        local owner = graph.definitions[receiver]
        local class = graph.classTypes[owner]
        local key = ls.vm.getFixedFieldKey(ast, receiver)
        if not class or type(key) ~= 'string' then return nil end
        local classes = vm:getBoundClasses(uri, uri, class)
        local target = requiredField(vm, uri, classes, key)
        if target == false then return nil end
        if target then
            if candidate then return nil end
            candidate = target
        end
    end
    return candidate
end

return M
