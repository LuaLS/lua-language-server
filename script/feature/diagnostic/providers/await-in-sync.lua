local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

--- 判断值是否为标记了 `async` 的函数签名。
---@param value? VM.Value
---@return boolean
local function isAsyncValue(value)
    if ls.vm.isSignature(value) then
        ---@cast value VM.Signature
        return value.async == true
    end
    if ls.vm.isOverloadSet(value) then
        ---@cast value VM.OverloadSet
        for _, signature in ipairs(value.signatures) do
            if signature.async then
                return true
            end
        end
    end
    return false
end

--- 判断签名中第 `index` 个形参是否为 `async` 函数类型。
---@param value? VM.Value
---@param index integer
---@return boolean
local function isAsyncParameter(value, index)
    if ls.vm.isSignature(value) then
        ---@cast value VM.Signature
        local entry = value.parameters[index]
        if entry then
            return isAsyncValue(entry.value)
        end
        if value.variadic then
            return isAsyncValue(value.variadicValue)
        end
        return false
    end
    if ls.vm.isOverloadSet(value) then
        ---@cast value VM.OverloadSet
        for _, signature in ipairs(value.signatures) do
            if isAsyncParameter(signature, index) then
                return true
            end
        end
    end
    return false
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function awaitInSyncProvider(param, callback)
    local ast = param.ast
    local checkpoint = newCheckpoint(500)

    -- 沿树传递所属函数，避免每个调用重新扫描全部函数范围。
    local owners = {}
    local asyncArguments = {}
    ---@async
    ---@param node integer
    ---@param owner? integer
    local function visit(node, owner)
        checkpoint()
        local kind = ast.kind[node]
        if kind == 'function' then
            owner = node
        elseif ls.vm.isCall(kind) then
            owners[node] = owner
            local callee = ast.first[node]
            local argument = callee and ast.next[callee]
            local index = (ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method') and 2 or 1
            while argument do
                if callee and ast.kind[argument] == 'function'
                and isAsyncParameter(param.getCallable(callee), index) then
                    asyncArguments[argument] = true
                end
                index = index + 1
                argument = ast.next[argument]
            end
        end
        local child = ast.first[node]
        while child do
            visit(child, owner)
            child = ast.next[child]
        end
    end
    visit(ast.root)

    for node in ipairs(ast.kind) do
        checkpoint()
        local owner = owners[node]
        if owner and not asyncArguments[owner] and not isAsyncValue(param.getCallable(owner)) then
            local callee = ast.first[node]
            if callee and isAsyncValue(param.getCallable(callee)) then
                local start, finish = guide.getRange(ast, callee)
                callback {
                    code    = 'await-in-sync',
                    level   = 0,
                    start   = start,
                    finish  = finish,
                    message = 'Async function can only be called in async function.',
                }
            end
        end
    end
end

ls.feature.provider.diagnostic(awaitInSyncProvider)
