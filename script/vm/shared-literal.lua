local fieldKeys = require 'vm.field-key'

local M = {}

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param target integer
---@return VM.FlowKey?
local function literal(ast, graph, target)
    local write = graph.fieldWritesByNode[target]
    if not write or write.declaredType or write.conditional or write.loop or write.scope ~= ast.root
    or type(write.initializer) ~= 'number' then return nil end
    return (fieldKeys.literalOf(ast, write.initializer))
end

--- 比较同一路径的字面量写入，区分整数与浮点数。
---@param vm VM
---@param name string
---@param first VM.SharedMember
---@param others VM.SharedMember[]
---@return VM.FlowKey?
function M.match(vm, name, first, others)
    local common
    for i = 0, #others do
        local item = i == 0 and first or others[i]
        if item.entry.name ~= name then return nil end
        local value = literal(assert(vm.files[item.source]), assert(vm:getBindings(item.source)), item.entry.target)
        if value == nil then return nil end
        if i > 0 and (common ~= value
        or type(value) == 'number' and math.type(common) ~= math.type(value)) then
            return nil
        end
        common = value
    end
    return common
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param name string
---@return table<integer, VM.FlowKey>
local function reverseKeys(ast, graph, name)
    local keys = {}
    local statement = ast.first[ast.root]
    while statement do
        local following = ast.next[statement]
        if ast.kind[statement] == 'assign' and ast.data[statement] == 1
        and ast.kind[following] == 'assign' and ast.data[following] == 1 then
            local target = ast.first[statement]
            local field = graph.globalFieldWritesByNode[target]
            local nextTarget = ast.first[following]
            if field and field.name == name and #field.path == 1 and ast.kind[nextTarget] == 'field' then
                local receiver = ast.first[nextTarget]
                local key = ast.next[receiver]
                if ls.vm.sharedGlobalName(graph, ast, receiver) == name
                and ast.kind[key] == 'field' and fieldKeys.samePath(ast, graph, target, key) then
                    keys[nextTarget] = literal(ast, graph, target)
                end
            end
        end
        statement = following
    end
    return keys
end

--- 收集可能覆盖共享表具名常量的动态写入，无法排除任意键时返回空值。
---@param vm VM
---@param name string
---@return table<VM.FlowKey, true>?
function M.dynamicKeys(vm, name)
    local blocked = {}
    for uri in pairs(vm:getDeclarations('dynamic-member:' .. name) or {}) do
        local graph = assert(vm:getBindings(uri))
        local ast = assert(vm.files[uri])
        local keys
        for _, write in ipairs(graph.fieldWrites) do
            local target = write.target
            if ast.kind[target] ~= 'field' or graph.globalFieldWritesByNode[target] then goto continue end
            local receiver = ast.first[target]
            if not receiver or ls.vm.sharedGlobalName(graph, ast, receiver) ~= name then goto continue end
            keys = keys or reverseKeys(ast, graph, name)
            local key = keys[target]
            if key == nil then return nil end
            blocked[key] = true
            ::continue::
        end
    end
    return blocked
end

--- 判断多个文件是否均以空表或同名空表默认值初始化无注解的共享表。
---@param vm VM
---@param plan VM.SharedFieldPlan
---@return boolean
function M.emptyBases(vm, plan)
    for _, base in ipairs(plan.bases) do
        local graph = assert(vm:getBindings(base.source))
        local initial = base.write.initializer
        if base.declared or base.write.conditional or graph.classTypes[base.target]
        or graph.castTargets[base.target] or type(initial) ~= 'number' then return false end
        local ast = assert(vm.files[base.source])
        local node = fieldKeys.defaultInitializer(ast, graph, base.target, initial)
        while ast.kind[node] == 'paren' do node = ast.first[node] end
        if ast.kind[node] ~= 'table' or ast.first[node] then return false end
    end
    return true
end

return M
