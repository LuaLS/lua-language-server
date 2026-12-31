--- 为本轮局部变量和局部函数检查复用名称排除规则。
---@param param Feature.Diagnostic.Param
---@return Glob?
local function unusedNameFilter(param)
    if not param.unusedNameFilter then
        local patterns = param.scope.config:get(param.uri, 'Lua.diagnostics.unusedLocalExclude')
        if patterns?[1] then
            param.unusedNameFilter = ls.glob.glob(patterns)
        end
    end
    return param.unusedNameFilter
end

return unusedNameFilter
