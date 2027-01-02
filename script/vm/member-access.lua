local classField = require 'vm.class-field'
local classCall = require 'vm.generic-class-call'

---@class VM
local VM = Class 'VM'

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param receiver integer
---@return VM.Value?
---@return boolean classTable
local function resolve(context, uri, receiver)
    local vm = context.vm
    local source, node = vm:getClassTypeDeclaration(uri, receiver)
    if not source then
        local binding = vm:getBindings(uri)?.definitions[receiver]
        local factory = binding and vm:getFactoryClass(uri, binding)
        if factory then
            source, node = factory.uri, factory.node
        end
    end
    if not source or not node then
        local value, complete = ls.vm.evaluateNode(context, uri, receiver)
        if not complete then return nil, false end
        source, node = classCall.owner(vm, value)
        if not source or not node then return ls.vm.expandAliases(value), false end
    end
    local name = assert(vm.files[source]).data[node]
    return ls.vm.createType(name, vm:getBoundClasses(uri, source, node)), true
end

---@async
---@param vm VM
---@param actual? VM.Type
---@param target VM.TypeDeclaration
---@param derived boolean
---@return boolean
local function belongs(vm, actual, target, derived)
    if not actual?.classes then
        return false
    end
    if derived then
        return vm:findAncestor(actual, target) ~= nil
    end
    for _, class in ipairs(actual.classes) do
        if class.uri == target.uri and class.node == target.node then
            return true
        end
    end
    return false
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param receiver integer
---@param key string
---@return boolean
---@param writing? boolean
---@param expected? VM.Value
local function visible(context, uri, receiver, key, writing, expected)
    local vm = context.vm
    local value, classTable = expected, false
    if not value then
        value, classTable = resolve(context, uri, receiver)
    end
    local members = ls.vm.asUnion(value) or { value, n = 1 }
    local hidden = false
    for i = 1, members.n do
        local actual = ls.vm.asType(members[i])
        if actual and actual.classes then
            local status, blocked = select(3, classField.evaluateClassField(vm, actual.classes, key, true, actual.arguments, {
                viewWrites = 'methods',
                writing = writing,
                prototype = actual.prototype,
                ---@async
                canAccess = function (owner, source, permission)
                    if source == uri and permission:find('package', 1, true) then
                        return true
                    end
                    if permission == 'package' then
                        return false
                    end
                    local derived = permission:find('protected', 1, true) ~= nil
                    if classTable and belongs(vm, actual, owner, derived) then
                        return true
                    end
                    local graph = assert(vm:getBindings(uri))
                    local scope = graph.fieldReadScopes[receiver] or graph.readOwners[receiver]
                    while scope do
                        local object = graph.methodOwners[scope]
                        if object then
                            local current = ls.vm.asType(resolve(context, uri, object))
                            return belongs(vm, current, owner, derived)
                        end
                        scope = graph.functionParents[scope]
                    end
                    return false
                end,
            }))
            if blocked then
                hidden = true
            elseif status == 'found' then
                return true
            end
        end
    end
    return not hidden
end

--- 根据接收者、方法归属和实际成员的声明来源检查读写与补全权限。
---@async
---@param uri Uri
---@param receiver integer
---@param key string
---@return boolean
---@param writing? boolean
function VM:canAccessMember(uri, receiver, key, writing)
    if not self.declarations['restricted:' .. key] then
        return true
    end
    return self:withEvaluation(visible, uri, receiver, key, writing)
end

--- 按构造式的预期类型和所在方法检查字段写入权限。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param expected? VM.Value
---@param key string
---@return boolean
return function (vm, uri, node, expected, key)
    if not vm.declarations['restricted:' .. key] then return true end
    local value, complete = ls.vm.expandAliases(expected)
    if not complete or not value then return false end
    return vm:withEvaluation(visible, uri, node, key, true, value)
end
