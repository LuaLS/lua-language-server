local M = {}

M.groupKeys = {
    ['Lua.diagnostics.severity'] = 'Lua.diagnostics.groupSeverity',
    ['Lua.diagnostics.neededFileStatus'] = 'Lua.diagnostics.groupFileStatus',
}

---@type table<string, string[]>
M.legacyGroups = {
    unused = {
        'empty-block', 'unused-local', 'unused-function', 'unused-label', 'unused-vararg',
        'trailing-space', 'unreachable-code',
    },
    redefined = { 'redefined-local' },
    duplicate = { 'duplicate-index', 'duplicate-set-field' },
    luadoc = {
        'slow-metaprogram', 'duplicate-doc-param', 'unknown-diag-code', 'metaprogram',
        'undefined-doc-param', 'duplicate-doc-alias', 'unknown-cast-variable', 'undefined-doc-name',
        'undefined-doc-class', 'doc-field-no-class', 'circle-doc-class', 'duplicate-doc-field',
        'incomplete-signature-doc', 'missing-global-doc', 'unknown-operator', 'missing-local-export-doc',
    },
    unbalanced = {
        'unbalanced-assignments', 'redundant-value', 'redundant-parameter', 'missing-parameter',
        'missing-return', 'implicit-return', 'missing-fields',
    },
    ['global'] = { 'lowercase-global', 'global-in-nil-env', 'undefined-global', 'undefined-env-child' },
    conventions = { 'global-element' },
    ambiguity = {
        'count-down-loop', 'newline-call', 'newfield-call', 'ambiguity-1', 'different-requires',
    },
    strict = { 'close-non-object', 'deprecated', 'discard-returns', 'invisible' },
    ['type-check'] = {
        'undefined-field', 'need-check-nil', 'type-not-indexable', 'type-not-callable', 'type-invalid-operator',
        'assign-type-mismatch', 'param-type-mismatch',
        'return-type-mismatch', 'missing-return-value', 'redundant-return-value', 'cast-local-type',
        'cast-type-mismatch', 'inject-field', 'invalid-format',
    },
    await = { 'await-in-sync', 'not-yieldable' },
    codestyle = { 'codestyle-check', 'name-style-check', 'spell-check' },
    strong = { 'cannot-infer-type' },
}

--- 按完整诊断名匹配，仅星号具有通配含义。
---@param pattern string
---@param name string
---@return boolean
function M.matches(pattern, name)
    local star = pattern:find('*', 1, true)
    if not star then
        return pattern == name
    end
    if pattern:sub(1, star - 1) ~= name:sub(1, star - 1) then
        return false
    end
    local offset = star
    while true do
        local nextStar = pattern:find('*', star + 1, true)
        if not nextStar then
            local tail = pattern:sub(star + 1)
            return #name - #tail + 1 >= offset and name:sub(#name - #tail + 1) == tail
        end
        local part = pattern:sub(star + 1, nextStar - 1)
        local _, finish = name:find(part, offset, true)
        if not finish then
            return false
        end
        offset = finish + 1
        star = nextStar
    end
end

---@param values table<string, any>
---@param name string
---@return any
local function selectPattern(values, name)
    if values[name] ~= nil then
        return values[name]
    end
    local best, length = nil, -1
    for pattern in pairs(values) do
        if type(pattern) == 'string' and M.matches(pattern, name) then
            local _, stars = pattern:gsub('%*', '')
            local size = (utf8.len(pattern) or #pattern) - stars
            if not best or size > length or size == length and pattern < best then
                best, length = pattern, size
            end
        end
    end
    return best and values[best]
end

---@class Config.Diagnostic.Layer
---@field rank integer
---@field values table<string, any>

--- 优先采用最高匹配层的设置，同层沿用旧分组与强制值的优先级。
---@param layers Config.Diagnostic.Layer[]?
---@param name string
---@param groupLayers Config.Diagnostic.Layer[]?
---@param group string?
---@return string?
function M.select(layers, name, groupLayers, group)
    local groupValue, groupRank
    if group and groupLayers then
        for i = #groupLayers, 1, -1 do
            local layer = groupLayers[i]
            local value = layer.values[group]
            if value ~= nil then
                if value ~= 'Fallback' and value ~= ls.json.null then
                    groupValue, groupRank = value, layer.rank
                end
                break
            end
        end
    end
    if layers then
        for i = #layers, 1, -1 do
            local layer = layers[i]
            if groupRank and layer.rank < groupRank then
                break
            end
            local value = selectPattern(layer.values, name)
            if value == ls.json.null then
                return nil
            end
            if value then
                if value:sub(-1) == '!' then
                    return value:sub(1, -2)
                end
                if groupRank == layer.rank then
                    return groupValue
                end
                return value
            end
        end
    end
    return groupValue
end

return M
