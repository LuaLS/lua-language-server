---@class Feature.Diagnostic.Define
local M = {}
local registry = require 'metaprogram.registry'

local function info(scope, name)
    local builtin = M.diagnosticDatas[name]
    if builtin then return builtin end
    local entry = scope.vm and registry.get(scope.vm)?.diagnostic[name]?[1]
    if entry then
        return { severity = entry.options.severity or 'Warning', status = entry.options.status or 'None',
            group = entry.options.group }
    end
    return nil
end

M.DiagnosticSeverity = ls.spec.DiagnosticSeverity

---@class Feature.Diagnostic.Info
---@field severity string
---@field status string
---@field group string

M.diagnosticDatas  = {}
M.diagnosticGroups = {}
M.metaRules = { ['missing-local-export-doc'] = true }

local previousNames = {
    ['cannot-infer-type'] = 'no-unknown',
    ['unreachable-code'] = 'code-after-break',
}
local currentNames = {}
for name, previous in pairs(previousNames) do
    currentNames[previous] = name
end

--- 配置和源码抑制兼容旧名，诊断与编辑操作统一使用当前名称。
---@param name string
---@return string
function M.canonicalName(name)
    return currentNames[name] or name
end

---@param names string[]
---@return fun(info: Feature.Diagnostic.Info)
function M.register(names)
    return function (info)
        for _, name in ipairs(names) do
            M.diagnosticDatas[name] = {
                severity = info.severity,
                status   = info.status,
            }
            local group = M.diagnosticGroups[info.group]
            if not group then
                group = {}
                M.diagnosticGroups[info.group] = group
            end
            group[name] = true
        end
    end
end

---@param name string
---@return string[]
function M.getGroups(name)
    local groups = {}
    for groupName, names in pairs(M.diagnosticGroups) do
        if names[name] then
            groups[#groups+1] = groupName
        end
    end
    return groups
end

M.register {
    'empty-block',
    'unused-local',
    'unused-function',
    'unused-label',
    'unused-vararg',
    'trailing-space',
    'redundant-return',
    'unreachable-code',
} {
    group    = 'unused',
    severity = 'Hint',
    status   = 'Opened',
}

M.register {
    'redefined-local',
} {
    group    = 'redefined',
    severity = 'Hint',
    status   = 'Opened',
}

M.register {
    'duplicate-index',
} {
    group    = 'duplicate',
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'slow-metaprogram',
} {
    group    = 'luadoc',
    severity = 'Information',
    status   = 'Any',
}

M.register {
    'duplicate-doc-param',
    'unknown-diag-code',
    'metaprogram',
    'undefined-doc-param',
    'duplicate-doc-alias',
    'unknown-cast-variable',
    'undefined-doc-name',
    'undefined-doc-class',
    'doc-field-no-class',
    'circle-doc-class',
    'duplicate-doc-field',
} {
    group    = 'luadoc',
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'incomplete-signature-doc',
    'missing-global-doc',
} {
    group    = 'luadoc',
    severity = 'Warning',
    status   = 'None',
}

M.register {
    'unbalanced-assignments',
    'redundant-value',
    'redundant-parameter',
    'missing-parameter',
} {
    group    = 'unbalanced',
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'lowercase-global',
} {
    group    = 'global',
    severity = 'Information',
    status   = 'Any',
}

M.register {
    'global-in-nil-env',
} {
    group    = 'global',
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'global-element',
} {
    group    = 'conventions',
    severity = 'Warning',
    status   = 'None',
}

M.register {
    'count-down-loop',
    'newline-call',
    'newfield-call',
} {
    group    = 'ambiguity',
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'close-non-object',
} {
    group    = 'strict',
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'undefined-field',
    'need-check-nil',
    'assign-type-mismatch',
    'param-type-mismatch',
    'return-type-mismatch',
    'missing-return-value',
    'redundant-return-value',
} {
    group    = 'type-check',
    severity = 'Warning',
    status   = 'Opened',
}

M.register {
    'undefined-global',
} {
    group    = 'global',
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'deprecated',
    'discard-returns',
} {
    group    = 'strict',
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'await-in-sync',
    'not-yieldable',
} {
    group    = 'await',
    severity = 'Warning',
    status   = 'None',
}

-- 上游 master 已有、本仓库尚未实现的诊断码：
-- 只参与「未知诊断码」识别与配置键（分组/等级/状态与 master 保持一致），不产生报告

M.register {
    'missing-return',
    'implicit-return',
    'missing-fields',
} {
    group    = 'unbalanced',
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'cast-local-type',
    'cast-type-mismatch',
    'inject-field',
} {
    group    = 'type-check',
    severity = 'Warning',
    status   = 'Opened',
}

M.register {
    'unknown-operator',
    'invalid-operator',
} {
    group    = 'luadoc',
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'missing-local-export-doc',
} {
    group    = 'luadoc',
    severity = 'Warning',
    status   = 'None',
}

M.register {
    'codestyle-check',
    'name-style-check',
} {
    group    = 'codestyle',
    severity = 'Warning',
    status   = 'None',
}

M.register {
    'spell-check',
} {
    group    = 'codestyle',
    severity = 'Information',
    status   = 'None',
}

M.register {
    'ambiguity-1',
    'different-requires',
} {
    group    = 'ambiguity',
    severity = 'Warning',
    status   = 'Any',
}


M.register {
    'cannot-infer-type',
} {
    group    = 'strong',
    severity = 'Warning',
    status   = 'None',
}

M.register {
    'undefined-env-child',
} {
    group    = 'global',
    severity = 'Information',
    status   = 'Any',
}

M.register {
    'duplicate-set-field',
} {
    group    = 'duplicate',
    severity = 'Warning',
    status   = 'Opened',
}

M.register {
    'invisible',
} {
    group    = 'strict',
    severity = 'Warning',
    status   = 'Any',
}

---@param scope Scope
---@param uri Uri
---@param name string
---@return integer
function M.getSeverity(scope, uri, name)
    local severityConfig = scope.config:get(uri, 'Lua.diagnostics.severity') or {}
    local data = info(scope, name)
    local severity = severityConfig[name] or severityConfig[previousNames[name]] or (data and data.severity) or 'Warning'
    if severity:sub(-1) == '!' then
        return M.DiagnosticSeverity[severity:sub(1, -2)]
    end

    local groupSeverity = scope.config:get(uri, 'Lua.diagnostics.groupSeverity') or {}
    local groupLevel
    local groups = M.getGroups(name)
    if data?.group then groups[#groups+1] = data.group end
    for _, groupName in ipairs(groups) do
        local gseverity = groupSeverity[groupName]
        if gseverity and gseverity ~= 'Fallback' then
            local level = M.DiagnosticSeverity[gseverity]
            if level and (not groupLevel or level < groupLevel) then
                groupLevel = level
            end
        end
    end
    if not groupLevel then
        return M.DiagnosticSeverity[severity]
    end
    return groupLevel
end

---@param scope Scope
---@param uri Uri
---@param name string
---@return string
function M.getFileStatus(scope, uri, name)
    local statusConfig = scope.config:get(uri, 'Lua.diagnostics.neededFileStatus') or {}
    local data = info(scope, name)
    local status = statusConfig[name] or statusConfig[previousNames[name]] or (data and data.status) or 'Any'
    if status:sub(-1) == '!' then
        return status:sub(1, -2)
    end

    local groupFileStatus = scope.config:get(uri, 'Lua.diagnostics.groupFileStatus') or {}
    local groups = M.getGroups(name)
    if data?.group then groups[#groups+1] = data.group end
    for _, groupName in ipairs(groups) do
        local gstatus = groupFileStatus[groupName]
        if gstatus and gstatus ~= 'Fallback' then
            return gstatus
        end
    end
    return status
end

return M
