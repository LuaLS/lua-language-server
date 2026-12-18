local guide = require 'parser.guide'

---@class Feature.Diagnostic.Syntax
local M = {}

local messages = {
    ['local-limit']            = 'More than 200 local variables are active in this function.',
    ['redefined-label']        = 'A label with this name is already visible.',
    ['no-visible-label']       = 'No label with this name is visible here.',
    ['jump-local-scope']       = 'This jump enters the scope of a local variable.',
    ['set-const']              = 'Cannot assign to a constant variable.',
    ['declare-const']          = 'Cannot redeclare a constant variable.',
    ['global-not-declared']    = 'This global variable has not been declared.',
    ['break-outside-loop']          = '<break> not inside a loop.',
    ['continue-outside-loop']       = '<continue> not inside a loop.',
    ['expected-expression']               = '<exp> expected.',
    ['expected-end']               = 'Miss corresponding `end`.',
    ['invalid-string-escape']                = 'Invalid escape sequence.',
    ['expected-close-pipe']    = 'Expected `|`.',
    ['expected-arrow']         = 'Expected `->`.',
    ['expected-colon']         = 'Expected `:`.',
    ['expected-cat-function-delimiter'] = 'Expected a comma or a closing delimiter in the function type.',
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
M.validCodes = require 'feature.diagnostic.syntax-codes'

--- 把解析或绑定错误码映射为对外诊断码与消息。
---@param code string
---@return string public
---@return string message
function M.describe(code)
    local name = code:lower():gsub('_', '-')
    local message = messages[name] or 'Unknown syntax error.'
    return 'syntax-' .. name, ls.locale.get(message) or message
end

--- 按错误来源输出语法诊断。
---@param callback fun(diag: Feature.Diagnostic)
---@param code string
---@param start integer
---@param finish integer
---@param message string
---@param related? Feature.Diagnostic.Related[]|nil
---@param fromParser? true
---@param annotation? true
function M.push(callback, code, start, finish, message, related, fromParser, annotation)
    ---@type Feature.Diagnostic
    local diagnostic = {
        code    = code,
        level   = annotation and ls.spec.DiagnosticSeverity.Warning or ls.spec.DiagnosticSeverity.Error,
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
        if previous and previous.annotation == err.annotation
        and previous.start <= err.start and err.finish <= previous.finish then
            goto continue
        end
        previous = err
        local code, message = M.describe(err.code)
        ---@type Feature.Diagnostic.Related[]?
        local related
        if err.related then
            related = {{
                uri = uri,
                start = err.related.start,
                finish = err.related.finish,
                message = ~'This block starts here.',
            }}
        end
        M.push(callback, code, err.start, err.finish, message, related, true, err.annotation)
        ::continue::
    end
end

ls.feature.provider.diagnostic(function (param, callback)
    M.collect(param.uri, param.ast, callback)
end)

return M
