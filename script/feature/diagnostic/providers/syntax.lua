local guide = require 'parser.guide'

---@class Feature.Diagnostic.Syntax
local M = {}

local codeMap = {
    LOCAL_LIMIT          = 'local-limit',
    REDEFINED_LABEL      = 'redefined-label',
    NO_VISIBLE_LABEL     = 'no-visible-label',
    JUMP_LOCAL_SCOPE     = 'jump-local-scope',
    SET_CONST            = 'set-const',
    GLOBAL_NOT_DECLARED  = 'global-not-declared',
    ['break-outside-loop']    = 'break-outside',
    ['expected-expression']   = 'miss-exp',
    ['expected-end']          = 'miss-end',
    ['invalid-string-escape'] = 'err-esc',
}

local parserCodes = {
    'ambiguous-call',
    'branch-after-else',
    'break-outside-loop',
    'expected-attribute-name',
    'expected-call-arguments',
    'expected-cat-attribute-end',
    'expected-cat-close-bracket',
    'expected-cat-close-paren',
    'expected-cat-diagnostic-mode',
    'expected-cat-function-delimiter',
    'expected-cat-generic-end',
    'expected-cat-index-type',
    'expected-cat-integer',
    'expected-cat-type',
    'expected-cat-type-delimiter',
    'expected-close-angle',
    'expected-close-brace',
    'expected-close-bracket',
    'expected-close-paren',
    'expected-do',
    'expected-equals',
    'expected-end',
    'expected-expression',
    'expected-field-name',
    'expected-for-name',
    'expected-for-operator',
    'expected-function-name',
    'expected-global-name',
    'expected-label-end',
    'expected-label-name',
    'expected-local-name',
    'expected-open-paren',
    'expected-parameter',
    'expected-single-for-name',
    'expected-table-separator',
    'expected-then',
    'expected-until',
    'invalid-assignment-target',
    'invalid-custom-alias-section',
    'invalid-numeric-for-range',
    'invalid-string-escape',
    'keyword-field-name',
    'malformed-number',
    'nested-long-string',
    'nonstandard-symbol',
    'parameter-after-varargs',
    'statement-after-return',
    'unfinished-comment',
    'unfinished-string',
    'unfinished-cat-string',
    'unsupported-statement',
    'unsupported-version-symbol',
    'unknown-attribute',
    'unicode-name',
    'varargs-outside-function',
}

local messages = {
    ['local-limit']            = 'More than 200 local variables are active in this function.',
    ['redefined-label']        = 'A label with this name is already visible.',
    ['no-visible-label']       = 'No label with this name is visible here.',
    ['jump-local-scope']       = 'This jump enters the scope of a local variable.',
    ['set-const']              = 'Cannot assign to a constant variable.',
    ['global-not-declared']    = 'This global variable has not been declared.',
    ['break-outside']          = '<break> not inside a loop.',
    ['miss-exp']               = '<exp> expected.',
    ['miss-end']               = 'Miss corresponding `end`.',
    ['err-esc']                = 'Invalid escape sequence.',
    ['expected-then']          = 'Expected `then`.',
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
for _, code in ipairs(parserCodes) do
    M.validCodes[codeMap[code] or code] = true
end

--- 把解析或绑定错误码映射为对外诊断码与消息。
---@param code string
---@return string public
---@return string message
function M.describe(code)
    local public = codeMap[code] or code
    local message = messages[public]
        or messages[code]
        or 'Unknown syntax error.'
    return public, ls.locale.get(message) or message
end

--- 按编译错误的级别与禁用规则输出诊断。
---@param callback fun(diag: Feature.Diagnostic)
---@param code string
---@param start integer
---@param finish integer
---@param message string
---@param related? Feature.Diagnostic.Related[]
---@param fromParser? true
function M.push(callback, code, start, finish, message, related, fromParser)
    ---@type Feature.Diagnostic
    local diagnostic = {
        code    = code,
        level   = ls.spec.DiagnosticSeverity.Error,
        start   = start,
        finish  = finish,
        message = message,
        data    = 'syntax',
        fromParser = fromParser,
    }
    if related then
        diagnostic.related = related
    end
    callback(diagnostic)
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

--- 按解析顺序输出语法诊断，跳过上一条保留范围内的后续错误。
---@param uri Uri
---@param ast LuaParser.Ast
---@param callback fun(diag: Feature.Diagnostic)
function M.collect(uri, ast, callback)
    local previous
    for _, err in ipairs(ast.errors) do
        if previous and previous.start <= err.start and err.finish <= previous.finish then
            goto continue
        end
        previous = err
        local code, message = M.describe(err.code)
        local related
        if err.related then
            related = {{
                uri = uri,
                start = err.related.start,
                finish = err.related.finish,
                message = ~'This block starts here.',
            }}
        end
        M.push(callback, code, err.start, err.finish, message, related, true)
        ::continue::
    end
end

ls.feature.provider.diagnostic(function (param, callback)
    M.collect(param.uri, param.ast, callback)
end)

return M
