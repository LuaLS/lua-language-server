local builder = require 'scope.meta-builder'

---@param scope Scope
---@param name string
---@param source? Uri
---@return string?
local function message(scope, name, source)
    for _, root in ipairs(scope.roots) do
        if root.kind == 'builtin' then
            if source then
                local library = source:match('/([^/]+)%.lua$')
                if not library or source ~= root.uri / (library .. '.lua') then return nil end
                name = library .. '.' .. name
            end
            local versions = builder.unavailable[root.uri]?[name]
            if versions then
                return ~'Standard library member `{}` is unavailable in {}. Supported runtimes include {}.' % {
                    name, scope.config:get(scope.uri, 'Lua.runtime.version'), versions,
                }
            end
            return nil
        end
    end
end

local M = {}

--- 解释当前工作区标准库中缺失的全局名。
---@param scope Scope
---@param name string
---@return string?
function M.global(scope, name)
    return message(scope, name)
end

--- 只为能追溯到当前内置库的字段补充版本信息。
---@param param Feature.Diagnostic.Param
---@param receiver integer
---@param name string
---@return string?
function M.field(param, receiver, name)
    local scope, uri = param.scope, param.uri
    local vm = scope.vm
    local graph = vm:getGraph(uri)
    for _ = 1, 8 do
        local definitions = vm:getDefinitions(uri, receiver)
        if not definitions then return nil end
        local source, nodes = next(definitions)
        if not source or not nodes or next(definitions, source) then return nil end
        if source ~= uri then return message(scope, name, source) end
        if #nodes ~= 1 or not graph then return nil end
        local definition = nodes[1]
        local init = graph.declaredInitializers[definition]
        if type(init) ~= 'number' or param.ast.kind[init] ~= 'read' then return nil end
        local reads = graph.valueReads[receiver]
        if reads == false or reads and (#reads ~= 1 or reads[1] ~= definition) then return nil end
        receiver = init
    end
end

return M
