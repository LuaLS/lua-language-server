local M = {}

---@type table<string, string>
M.keys = {}

---@type table<string, string>
M.codes = {
    ['no-unknown'] = 'cannot-infer-type',
    ['code-after-break'] = 'unreachable-code',
}

--- 沿历次改名找到当前名称，并返回与当前名称相隔的改名次数。
---@param aliases table<string, string>
---@param name string
---@return string current
---@return integer distance
function M.resolve(aliases, name)
    local distance = 0
    local seen
    while aliases[name] do
        seen = seen or {}
        if seen[name] then
            return name, distance
        end
        seen[name] = true
        name = aliases[name]
        distance = distance + 1
    end
    return name, distance
end

--- 合并同层的新旧名称，优先保留当前名称对应的值。
---@param aliases table<string, string>
---@param values table<string, any>
---@return table<string, any>
function M.canonicalize(aliases, values)
    local result, distances = {}, {}
    for name, value in pairs(values) do
        local current, distance = M.resolve(aliases, name)
        if not distances[current] or distance < distances[current] then
            result[current] = value
            distances[current] = distance
        end
    end
    return result
end

return M
