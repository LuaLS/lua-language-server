local M = {}

--- 识别显式声明文件和内置库，普通库目录不自动豁免。
---@param scope Scope
---@param uri Uri
---@return boolean
function M.isFile(scope, uri)
    return scope.vm.fileDeclarations[uri]?['meta:file'] ~= nil
        or scope:findRoot(uri)?.kind == 'builtin'
end

--- 只接受当前作用域中写入共享环境的同名 meta 声明。
---@async
---@param scope Scope
---@param name string
---@return boolean
function M.declaresGlobal(scope, name)
    local vm = scope.vm
    for uri, targets in pairs(vm:getDeclarations('global:' .. name) or {}) do
        if M.isFile(scope, uri) then
            local graph = vm:getBindings(uri)
            for _, target in ipairs(targets) do
                if graph?.globalWrites?[target] then return true end
                if  graph?.fieldWritesByNode[target]
                and not graph?.definitions[target]
                and vm.files[uri]?.kind[target] == 'read' then
                    local environment, complete = vm:withEvaluation(ls.vm.evaluateReadEnvironment, uri, target)
                    if complete and environment == vm.environment then return true end
                end
            end
        end
    end
    for uri, targets in pairs(vm:getDeclarations('field-write:' .. name) or {}) do
        if M.isFile(scope, uri) then
            for _, target in ipairs(targets) do
                if vm:getSharedEnvironmentDirectWrite(uri, target) then return true end
            end
        end
    end
    return false
end

return M
