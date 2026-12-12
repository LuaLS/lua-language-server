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
    local ast, uri = param.ast, param.uri
    local vm = param.scope.vm
    local checkpoint = newCheckpoint(500)
    local beforeQuery = newCheckpoint(1)

    ---@async
    ---@param node integer
    ---@return VM.Value?
    local function evaluate(node)
        beforeQuery()
        local value = vm:evaluate(uri, node)
        return value
    end

    local functions = {}
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'function' then
            local start, finish = guide.getRange(ast, node)
            functions[#functions+1] = {
                node   = node,
                start  = start,
                finish = finish,
            }
        end
    end

    --- 返回包含指定位置的最内层函数。
    ---@async
    ---@param offset integer
    ---@return integer?
    local function enclosingFunction(offset)
        local selected, selectedWidth
        for _, info in ipairs(functions) do
            checkpoint()
            if info.start <= offset and offset < info.finish then
                local width = info.finish - info.start
                if not selectedWidth or width < selectedWidth then
                    selected, selectedWidth = info.node, width
                end
            end
        end
        return selected
    end

    ---@type table<integer, { call: integer, index: integer }>
    local argumentFunctions = {}
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'call' or kind == 'safe-call' then
            local callee = ast.first[node]
            local argument = callee and ast.next[callee]
            local index = 0
            while argument do
                checkpoint()
                if ast.kind[argument] == 'function' and not argumentFunctions[argument] then
                    argumentFunctions[argument] = {
                        call  = node,
                        index = index,
                    }
                end
                index = index + 1
                argument = ast.next[argument]
            end
        end
    end

    local asyncArguments = {}
    for functionNode, info in pairs(argumentFunctions) do
        local callee = ast.first[info.call]
        local index = info.index
        if ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method' then
            index = index + 1
        end
        local value = callee and evaluate(callee)
        if isAsyncParameter(value, index + 1) then
            asyncArguments[functionNode] = true
        end
    end

    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'call' or kind == 'safe-call' then
            local start = guide.getRange(ast, node)
            local functionNode = enclosingFunction(start)
            if functionNode then
                local asyncContext = asyncArguments[functionNode]
                                   or isAsyncValue(evaluate(functionNode))
                local callee = ast.first[node]
                if  not asyncContext
                and callee
                and isAsyncValue(evaluate(callee)) then
                    local calleeStart, calleeFinish = guide.getRange(ast, callee)
                    callback {
                        code    = 'await-in-sync',
                        level   = 0,
                        start   = calleeStart,
                        finish  = calleeFinish,
                        message = 'Async function can only be called in async function.',
                    }
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(awaitInSyncProvider)
