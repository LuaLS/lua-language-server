--- 只记录语法上的目标。是否把某类目标当作引用由各功能决定。
---@alias Feature.WriteTargets {
---    assignments: table<integer, true>,
---    functions: table<integer, true>,
---    localFunctions: table<integer, true>,
---    casts: table<integer, true>,
---}

---@type table<LuaParser.Ast, Feature.WriteTargets>
local bySnapshot = setmetatable({}, { __mode = 'k' })

local M = {}

---@return Feature.WriteTargets
local function create()
    return { assignments = {}, functions = {}, localFunctions = {}, casts = {} }
end

---@param targets Feature.WriteTargets
---@param ast LuaParser.Ast
---@param node integer
---@param kind string
local function collect(targets, ast, node, kind)
    local target = ast.first[node]
    if not target then
        return
    end
    if kind == 'assign' or kind == 'compound-assign' then
        if kind == 'compound-assign' then target = ast.next[target] end
        for _ = 1, ast.data[node] do
            if not target then
                break
            end
            targets.assignments[target] = true
            target = ast.next[target]
        end
    elseif kind == 'function-declaration' or kind == 'global-function' then
        targets.functions[target] = true
    elseif kind == 'local-function' then
        targets.localFunctions[target] = true
    elseif kind == 'cat-cast' then
        targets.casts[target] = true
    end
end

--- 同步导航不得让出执行权。
---@param ast LuaParser.Ast
---@return Feature.WriteTargets
function M.get(ast)
    if bySnapshot[ast] then
        return bySnapshot[ast]
    end
    local targets = create()
    for node, kind in ipairs(ast.kind) do
        collect(targets, ast, node, kind)
    end
    bySnapshot[ast] = targets
    return targets
end

--- 诊断可中途取消，只有完整的索引可以发布。
---@async
---@param ast LuaParser.Ast
---@param checkpoint async fun()
---@return Feature.WriteTargets
function M.getAsync(ast, checkpoint)
    if bySnapshot[ast] then
        return bySnapshot[ast]
    end
    local targets = create()
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        collect(targets, ast, node, kind)
    end
    bySnapshot[ast] = targets
    return targets
end

return M
