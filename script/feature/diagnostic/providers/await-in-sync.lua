local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'
local define = require 'feature.diagnostic.define'
local async = require 'feature.async'
local info = require 'feature.diagnostic.signature-info'

--- 契约允许调用列出的当前形参，不允许任意其他让出点。
---@async
---@param param Feature.Diagnostic.Param
---@param owner integer
---@param callee integer
---@return boolean
local function permits(param, owner, callee)
    local value = param.getCallable(owner)
    if ls.vm.isAsyncCallback(value) then
        return true
    end
    local ast = param.ast
    while ast.kind[callee] == 'paren' do
        callee = ast.first[callee]
    end
    if ast.kind[callee] ~= 'read' then
        return false
    end
    local graph = param.scope.vm:getBindings(param.uri)
    local parameter = graph?.parameters[graph.definitions[callee]]
    if not parameter or parameter.functionNode ~= owner then
        return false
    end
    local allowed = false
    info.each(value, function (signature)
        if signature.asyncParameters?[ast.data[callee]] then
            allowed = true
        end
    end)
    return allowed
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function awaitInSyncProvider(param, callback)
    if define.getFileStatus(param.scope, param.uri, 'await-in-sync') == 'None'
    and define.getFileStatus(param.scope, param.uri, 'not-yieldable') == 'None' then
        return
    end
    local ast = param.ast
    local checkpoint = newCheckpoint(500)

    -- 沿树传递所属函数，避免每个调用重新扫描全部函数范围。
    local owners = {}
    local asyncArguments = {}
    ---@param argument integer
    ---@param allowed boolean
    local function checkArgument(argument, allowed)
        if allowed then
            while ast.kind[argument] == 'paren' do
                argument = ast.first[argument]
            end
            if ast.kind[argument] == 'function' then
                asyncArguments[argument] = true
            end
        else
            local start, finish = guide.getRange(ast, argument)
            callback {
                code = 'not-yieldable',
                level = 0,
                start = start,
                finish = finish,
                message = 'This parameter requires a synchronous callback.',
            }
        end
    end
    ---@async
    ---@param node integer
    ---@param owner? integer
    local function visit(node, owner)
        checkpoint()
        local kind = ast.kind[node]
        if kind == 'function' then
            owner = node
        elseif ls.vm.isCall(kind) then
            if async.inspect(param.scope.vm, param.uri, ast, node, param.getCallable, checkArgument) then
                owners[node] = owner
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
        if owner and not asyncArguments[owner] then
            local callee = ast.first[node]
            if callee and not permits(param, owner, callee) then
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
