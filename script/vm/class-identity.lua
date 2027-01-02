local generic = require 'vm.generic'

---@class VM.Type
---@field primitive? string
---@field prototype? boolean
---@field bases? VM.Type[]

--- 按实例查看类的成员，保留原型本身的可见性。
---@param class VM.Type
---@return VM.Type
function ls.vm.instanceView(class)
    if not class.prototype then return class end
    local instance = ls.vm.createType(class.type, class.classes)
    instance.owner, instance.generation = class.owner, class.generation
    instance.arguments = class.arguments
    instance.refinement = class.refinement
    instance.classIntersection = class.classIntersection
    return instance
end

--- 检查类声明是否带有指定属性。
---@param value? VM.Type
---@param name string
---@return boolean
function ls.vm.classAttribute(value, name)
    local vm = value?.owner
    if not vm or value?.generation ~= vm.valueGeneration then
        return false
    end
    for _, decl in ipairs(value?.classes or {}) do
        local ast = vm.files[decl.uri]
        local attr = ast.first[decl.node]
        if ast.kind[attr] == 'cat-attributes' then
            local node = ast.first[attr]
            while node do
                if ast.data[node] == name then
                    return true
                end
                node = ast.next[node]
            end
        end
    end
    return false
end

---@async
---@param value VM.Type
---@return VM.Type[]?
local function bases(value)
    local vm = value.owner
    if not vm or value.generation ~= vm.valueGeneration then
        return nil
    end
    if value.bases then
        return value.bases
    end
    local result = {}
    for _, decl in ipairs(value.classes or {}) do
        local ast, base, source = generic.classBody(vm, decl)
        while base do
            local kind = ast.kind[base]
            if kind == 'cat-name' or kind == 'cat-generic' then
                local args = generic.classBindings(vm, decl, value.arguments)
                local parent, complete = ls.vm.evaluateClassBase(vm, decl, source, base, nil, args)
                if complete then
                    parent, complete = ls.vm.expandAliases(parent)
                end
                if not complete then
                    return nil
                end
                result[#result+1] = ls.vm.asType(parent)
            end
            base = ast.next[base]
        end
    end
    value.bases = result
    return result
end

---@async
---@param source VM.Type
---@param target? VM.Type
---@param active table<Uri, table<integer, boolean>>
---@return VM.Type?
local function findBase(source, target, active)
    local classes = source.classes
    if not classes then
        if not target and ls.vm.isBasicType(source.type) then
            return source
        end
        return nil
    end
    if target and source.classIntersection and not target.classIntersection then
        local candidate
        for _, member in ipairs(source.classIntersection) do
            local base = findBase(member, target, active)
            if base then
                if not target.arguments or ls.vm.sameTypeMember(base, target) then return base end
                candidate = candidate or base
            end
        end
        return candidate
    end
    if target and source.type == target.type then
        for _, a in ipairs(classes) do
            for _, b in ipairs(target.classes or {}) do
                if a.uri == b.uri and a.node == b.node then
                    return source
                end
            end
        end
    end
    local first = classes[1]
    if not first or active[first.uri]?[first.node] then
        return nil
    end
    local nodes = active[first.uri] or {}
    active[first.uri] = nodes
    nodes[first.node] = true
    for _, base in ipairs(bases(source) or {}) do
        local match = findBase(base, target, active)
        if match then
            nodes[first.node] = nil
            return match
        end
    end
    nodes[first.node] = nil
    return nil
end

--- 查找来源在目标类上绑定的实际类型参数。
---@async
---@param source VM.Type
---@param target VM.Type
---@return VM.Type?
function ls.vm.classBase(source, target)
    return findBase(source, target, {})
end

--- 沿继承链查找类的基础类型，没有显式基础类型时按表处理。
---@async
---@param value? VM.Value
---@return string?
function ls.vm.primitiveBase(value)
    local class = ls.vm.asType(value)
    if not class or not class.classes then
        return nil
    end
    if class.primitive == nil then
        local base = findBase(class, nil, {})
        class.primitive = base?.type or 'table'
    end
    return class.primitive
end
