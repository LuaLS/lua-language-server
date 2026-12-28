local guide = require 'parser.guide'
local classField = require 'vm.class-field'
local namespaceField = require 'vm.namespace-field'
local sharedReceiverKey = require 'vm.field-key'.sharedReceiverKey

local primitive = {
    boolean = true,
    number = true,
    integer = true,
    float = true,
    thread = true,
    ['function'] = true,
}

---@async
---@param vm VM
---@param uri Uri
---@param value? VM.Value
---@return string?
local function invalidMember(vm, uri, value)
    if value == nil or ls.vm.isSpeculative(value) then return nil end
    local name = ls.vm.valueType(value)
    if not primitive[name] then return nil end
    local abstract = ls.vm.asType(value)
    if abstract?.classes or abstract?.fields or abstract?.indexer or abstract?.indexers
    or classField.basicTypeClasses(vm, uri, value) then return nil end
    if type(value) == 'boolean' then return tostring(value) end
    return name
end

---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param receiver integer
---@param tableStarts table<string, integer|false>
---@return string?
local function invalidReceiver(vm, uri, node, receiver, tableStarts)
    local ast = assert(vm.files[uri])
    local key = sharedReceiverKey(vm, uri, ast, receiver)
    if key and namespaceField(vm, uri, node, tableStarts) then return nil end
    local value, complete = vm:withEvaluation(ls.vm.evaluateNode, uri, receiver, nil, key)
    if not complete then return nil end
    if ast.optionalChainFalsy and ls.vm.hasSafeChain(ast, node) then
        local guarded = ast.kind[node] == 'safe-field' or ast.kind[node] == 'safe-method'
        local hasValue, ignored
        value, hasValue, ignored, complete = ls.vm.splitChain(vm, uri, receiver, value, guarded)
        if not complete or not hasValue then return nil end
    else
        value, complete = ls.vm.expandAliases(value)
        if not complete then return nil end
    end
    local union = ls.vm.asUnion(value)
    if not union then return invalidMember(vm, uri, value) end
    for _, member in union:each() do
        local name = invalidMember(vm, uri, member)
        if name then return name end
    end
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function provide(param, callback)
    local ast = param.ast
    local checkpoint = ls.await.step(16)
    local tableStarts = {}
    for _, node in ipairs(param.nodes.accesses) do
        if ast.kind[node] == 'call' then goto continue end
        local receiver = ast.first[node]
        if not receiver or not ast.next[receiver] then goto continue end
        if ast.kind[receiver] == 'unpack-source' and not ast.first[receiver] then goto continue end
        checkpoint()
        local name = invalidReceiver(param.scope.vm, param.uri, node, receiver, tableStarts)
        if name then
            local start, finish = guide.getRange(ast, receiver)
            callback {
                code = 'type-not-indexable',
                level = 0,
                start = start,
                finish = finish,
                message = ~'Cannot index a value of type `{}`.' % { name },
            }
        end
        ::continue::
    end
end

ls.feature.provider.diagnostic(provide, 'type-not-indexable')
