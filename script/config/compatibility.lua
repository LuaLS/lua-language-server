local M = {}

---@type table<string, string>
M.keys = {
    ['Lua.hover.enumsLimit'] = 'Lua.hover.maxTypes',
}

---@type table<string, boolean>
M.retiredCodes = {
    ['redundant-return'] = true,
}

---@type table<string, string>
M.codes = {
    ['assign-type-mismatch'] = 'type-assign-mismatch',
    ['param-type-mismatch'] = 'type-param-mismatch',
    ['return-type-mismatch'] = 'type-return-mismatch',
    ['cast-type-mismatch'] = 'type-cast-mismatch',
    ['cast-local-type'] = 'type-cast-local',
    ['undefined-field'] = 'type-undefined-field',
    ['need-check-nil'] = 'type-need-check-nil',
    ['type-possible-early-call'] = 'type-assumed-initialized',
    ['inject-field'] = 'type-inject-field',
    ['missing-fields'] = 'type-missing-fields',
    ['missing-return-value'] = 'type-missing-return-value',
    ['redundant-return-value'] = 'type-redundant-return-value',
    ['duplicate-doc-param'] = 'doc-duplicate-param',
    ['duplicate-doc-field'] = 'doc-duplicate-field',
    ['duplicate-doc-alias'] = 'doc-duplicate-alias',
    ['undefined-doc-name'] = 'doc-undefined-name',
    ['undefined-doc-class'] = 'doc-undefined-class',
    ['undefined-doc-param'] = 'doc-undefined-param',
    ['circle-doc-class'] = 'doc-circle-class',
    ['incomplete-signature-doc'] = 'doc-incomplete-signature',
    ['missing-global-doc'] = 'doc-missing-global',
    ['unknown-cast-variable'] = 'doc-unknown-cast-variable',
    ['unknown-operator'] = 'doc-unknown-operator',
    ['invalid-operator'] = 'doc-invalid-operator',
    ['invalid-format-tag'] = 'doc-invalid-format-tag',
    ['invalid-format'] = 'type-invalid-format',
    ['missing-local-export-doc'] = 'doc-missing-local-export',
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
