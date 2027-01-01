---@class Feature.Diagnostic.Define
local M = {}
local registry = require 'metaprogram.registry'
local diagnostic = require 'config.diagnostic'
local compatibility = require 'config.compatibility'

local function info(scope, name)
    local builtin = M.diagnosticDatas[name]
    if builtin then return builtin end
    local entry = scope.vm and registry.get(scope.vm)?.diagnostic[name]?[1]
    if entry then
        return { severity = entry.options.severity or 'Warning', status = entry.options.status or 'None' }
    end
    return nil
end

M.DiagnosticSeverity = ls.spec.DiagnosticSeverity

---@class Feature.Diagnostic.Info
---@field severity string
---@field status string

M.diagnosticDatas  = {}
M.diagnosticGroups = {}
local legacyGroups = {}

--- 配置和源码抑制兼容旧名，诊断与编辑操作统一使用当前名称。
---@param name string
---@return string
function M.canonicalName(name)
    return (compatibility.resolve(compatibility.codes, name))
end

for group, members in pairs(diagnostic.legacyGroups) do
    local names = {}
    M.diagnosticGroups[group] = names
    for _, member in ipairs(members) do
        local name = M.canonicalName(member)
        names[name] = true
        legacyGroups[name] = group
    end
end

M.metaRules = {
    ['cats-missing-local-export'] = true,
    ['cats-invalid-format-tag'] = true,
    ['type-invalid-format'] = true,
}

--- 判断诊断 ID 是否与单个名称或模式匹配。
---@param pattern string
---@param name string
---@return boolean
function M.matches(pattern, name)
    return diagnostic.matches(M.canonicalName(pattern), M.canonicalName(name))
end

--- 判断诊断 ID 是否命中已规范化的名称和模式集合。
---@param patterns table<string, true>
---@param name string
---@return boolean
function M.matchesAny(patterns, name)
    name = M.canonicalName(name)
    if patterns[name] then
        return true
    end
    for pattern in pairs(patterns) do
        if diagnostic.matches(pattern, name) then
            return true
        end
    end
    return false
end

--- 判断是否为带统一前缀的编译期错误。
---@param name string
---@return boolean
function M.isSyntax(name)
    return name:sub(1, 7) == 'syntax-'
end

--- 注册内置诊断的默认等级和检查范围。
---@param names string[]
---@return fun(info: Feature.Diagnostic.Info)
function M.register(names)
    return function (info)
        for _, original in ipairs(names) do
            local name = M.canonicalName(original)
            M.diagnosticDatas[name] = {
                severity = info.severity,
                status   = info.status,
            }
        end
    end
end

--- 查询旧版分组配置对应的组名。
---@param name string
---@return string[]
function M.getGroups(name)
    name = M.canonicalName(name)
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
    'unreachable-code',
} {
    severity = 'Hint',
    status   = 'Opened',
}

M.register {
    'redefined-local',
    'type-assumed-initialized',
} {
    severity = 'Hint',
    status   = 'Opened',
}

M.register {
    'implicit-return',
} {
    severity = 'Hint',
    status   = 'Any',
}

M.register {
    'duplicate-index',
} {
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'slow-metaprogram',
} {
    severity = 'Information',
    status   = 'Any',
}

M.register {
    'cats-duplicate-param',
    'unknown-diag-code',
    'metaprogram',
    'cats-undefined-param',
    'cats-duplicate-alias',
    'cats-unknown-cast-variable',
    'cats-undefined-name',
    'cats-type-argument-count',
    'cats-type-argument-mismatch',
    'cats-undefined-class',
    'cats-field-no-class',
    'cats-circle-class',
    'cats-duplicate-field',
} {
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'cats-incomplete-signature',
    'cats-missing-public-signature',
    'cats-missing-internal-signature',
    'cats-missing-global',
} {
    severity = 'Warning',
    status   = 'None',
}

M.register {
    'unbalanced-assignments',
    'redundant-value',
    'redundant-parameter',
    'missing-parameter',
} {
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'lowercase-global',
} {
    severity = 'Information',
    status   = 'Any',
}

M.register {
    'global-in-nil-env',
} {
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'global-element',
} {
    severity = 'Warning',
    status   = 'None',
}

M.register {
    'count-down-loop',
    'newline-call',
    'newfield-call',
} {
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'close-non-object',
} {
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'undefined-field',
    'need-check-nil',
    'type-not-indexable',
    'type-not-callable',
    'type-invalid-operator',
    'assign-type-mismatch',
    'param-type-mismatch',
    'return-type-mismatch',
    'missing-return-value',
    'redundant-return-value',
} {
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'undefined-global',
} {
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'deprecated',
    'version-mismatch',
    'discard-returns',
} {
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'await-in-sync',
    'not-yieldable',
} {
    severity = 'Warning',
    status   = 'None',
}

-- 上游 master 已有、本仓库尚未实现的诊断码：
-- 只参与「未知诊断码」识别与配置键（分组/等级/状态与 master 保持一致），不产生报告

M.register {
    'missing-return',
    'missing-fields',
} {
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'cast-local-type',
    'cast-type-mismatch',
    'inject-field',
} {
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'cats-unknown-operator',
    'cats-invalid-operator',
    'cats-invalid-format-tag', 'type-invalid-format',
} {
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'cats-missing-local-export',
} {
    severity = 'Warning',
    status   = 'None',
}

M.register {
    'codestyle-check',
    'name-style-check',
} {
    severity = 'Warning',
    status   = 'None',
}

M.register {
    'spell-check',
} {
    severity = 'Information',
    status   = 'None',
}

M.register {
    'ambiguity-1',
    'different-requires',
} {
    severity = 'Warning',
    status   = 'Any',
}


M.register {
    'cannot-infer-type',
} {
    severity = 'Warning',
    status   = 'None',
}

M.register {
    'undefined-env-child',
} {
    severity = 'Information',
    status   = 'Any',
}

M.register {
    'duplicate-set-field',
} {
    severity = 'Warning',
    status   = 'Any',
}

M.register {
    'invisible',
} {
    severity = 'Warning',
    status   = 'Any',
}

--- 查询文件内指定诊断的有效等级。
---@param scope Scope
---@param uri Uri
---@param name string
---@return LSP.DiagnosticSeverity
function M.getSeverity(scope, uri, name)
    name = M.canonicalName(name)
    local severity = scope.config:getDiagnostic(uri, 'Lua.diagnostics.severity', name, legacyGroups[name])
                  or info(scope, name)?.severity
                  or 'Warning'
    return M.DiagnosticSeverity[severity]
end

--- 查询文件内指定诊断的有效检查范围。
---@param scope Scope
---@param uri Uri
---@param name string
---@return string
function M.getFileStatus(scope, uri, name)
    name = M.canonicalName(name)
    return scope.config:getDiagnostic(uri, 'Lua.diagnostics.neededFileStatus', name, legacyGroups[name])
        or info(scope, name)?.status
        or 'Any'
end

return M
