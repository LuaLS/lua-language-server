local guide = require 'parser.guide'

---@class Feature.Diagnostic.Syntax
local M = {}

local codeMap = {
    ['break-outside-loop']    = 'break-outside',
    ['expected-expression']   = 'miss-exp',
    ['expected-end']          = 'miss-end',
    ['invalid-string-escape'] = 'err-esc',
}

local messages = {
    ['break-outside']          = '<break> not inside a loop.',
    ['miss-exp']               = '<exp> expected.',
    ['miss-end']               = 'Miss corresponding `end`.',
    ['err-esc']                = 'Invalid escape sequence.',
    ['expected-close-brace']   = 'Missed symbol `}`.',
    ['expected-close-bracket'] = 'Missed symbol `]`.',
    ['expected-close-paren']   = 'Missed symbol `)`.',
    ['expected-table-separator'] = 'Miss symbol `,` or `;`.',
    ['expected-field-name']    = 'Unexpected field name.',
    ['unfinished-string']      = 'Unfinished string.',
    ['unfinished-comment']     = 'Unfinished comment.',
    ['malformed-number']       = 'Malformed number.',
    ['invalid-assignment-target'] = 'Cannot assign to this expression.',
    ['varargs-outside-function']  = 'Cannot use `...` outside a vararg function.',
    ['parameter-after-varargs']   = '`...` should be the last arg.',
    ['statement-after-return']    = '<eof> expected after `return`.',
    ['branch-after-else']         = 'Unexpected block after `else`.',
}

--- 已知的语法诊断码集合，供 `---@diagnostic` 校验。
---@type table<string, true>
M.validCodes = {}
for code in pairs(messages) do
    M.validCodes[code] = true
end
for _, code in pairs(codeMap) do
    M.validCodes[code] = true
end

--- 把快照错误码映射为对外诊断码与消息。
---@param code string
---@return string public
---@return string message
function M.describe(code)
    local public = codeMap[code] or code
    local message = messages[public]
        or messages[code]
        or 'Unknown syntax error.'
    return public, message
end

---@param callback fun(diag: Feature.Diagnostic)
---@param code string
---@param start integer
---@param finish integer
---@param message string
function M.push(callback, code, start, finish, message)
    callback {
        code    = code,
        level   = ls.spec.DiagnosticSeverity.Error,
        start   = start,
        finish  = finish,
        message = message,
        data    = 'syntax',
    }
end

--- 判断范围是否落在字符串或注释内。
---@param ast LuaParser.Ast
---@param start integer
---@param finish integer
---@return boolean
function M.isInStringOrComment(ast, start, finish)
    for _, node in ipairs(ast.comments) do
        local commentStart, commentFinish = guide.getRange(ast, node)
        if commentStart <= start and commentFinish >= finish then
            return true
        end
    end
    for node, kind in ipairs(ast.kind) do
        if kind == 'string' then
            local stringStart, stringFinish = guide.getRange(ast, node)
            if stringStart <= start and stringFinish >= finish then
                return true
            end
        end
    end
    return false
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function syntaxProvider(param, callback)
    if #param.errors == 0 then
        return
    end
    for _, err in ipairs(param.errors) do
        local code, message = M.describe(err.code)
        M.push(callback, code, err.start, err.finish, message)
    end
end

ls.feature.provider.diagnostic(syntaxProvider)

return M
