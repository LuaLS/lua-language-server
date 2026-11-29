local lexer = require 'parser.lexer'.new()

local API = {}

---@alias LuaParser.SnapshotReport fun(code: string, token: string?, start: integer)
---@alias LuaParser.SnapshotRecordComment fun(kind: string, start: integer, finish: integer): (integer, integer)

--- 为快照解析创建独立的词法游标。
---@param text string
---@return Lexer.Result
function API.tokenize(text)
    return lexer:parse(text)
end

--- 扫描注释并按源码顺序记录，返回注解正文的零基范围及所属注释。
---@param text string
---@param tokens Lexer.Result
---@param start integer
---@param token string
---@param nonstandard table<string, boolean>
---@param report LuaParser.SnapshotReport
---@param recordComment LuaParser.SnapshotRecordComment
---@return 'line'|'block'?
---@return integer? annotationStart
---@return integer? annotationFinish
---@return integer? commentId
---@return integer? group
function API.scanComment(text, tokens, start, token, nonstandard, report, recordComment)
    local finish = (text:find('[\r\n]', start + 3) or #text + 1) - 1
    if token ~= '--' then
        local symbol = token
        if token == '/*' then
            symbol = '/**/'
            local _, closingFinish = text:find('*/', start + 3, true)
            finish = closingFinish or #text
            if not closingFinish then
                report('unfinished-comment', nil, #text)
            end
        end
        if not nonstandard[symbol] then
            report('nonstandard-symbol', token, start)
        end
        tokens:fastForward(finish)
        recordComment(token == '/*' and 'long' or 'line', start, finish)
        return nil
    end

    local equals, contentStart = text:match('^%[(=*)%[()', start + 3)
    if equals then
        local closingStart, closingFinish = text:find(']' .. equals .. ']', contentStart, true)
        finish = closingFinish or #text
        tokens:fastForward(finish)
        local commentId, group = recordComment('long', start, finish)
        if not closingFinish then
            report('unfinished-comment', nil, #text)
        elseif text:sub(contentStart, contentStart + 2) == '@@@' then
            return 'block', contentStart + 2, closingStart - 1, commentId, group
        end
        return nil
    end

    local line = text:sub(start + 3, finish)
    local commentId, group = recordComment('line', start, finish)
    local tagStart = line:match('^%-[ \t]*@()')
    if not tagStart then
        tokens:fastForward(finish)
        return nil
    end
    while true do
        local nextLine = text:match('^\r\n()', finish + 1) or text:match('^[\r\n]()', finish + 1)
        local continuation = nextLine and text:match('^[ \t]*()%-%-%-', nextLine)
        if not continuation or text:find('^[ \t]*@', continuation + 3) then
            break
        end
        finish = (text:find('[\r\n]', continuation + 3) or #text + 1) - 1
        recordComment('line', continuation - 1, finish)
    end
    tokens:fastForward(finish)
    return 'line', start + 1 + tagStart, finish, commentId, group
end

--- 扫描数字并推进游标，返回字面量类型、数值、结束位置和后缀。
---@param text string
---@param tokens Lexer.Result
---@param start integer
---@param jit? boolean
---@param report LuaParser.SnapshotReport
---@return string?
---@return number? value
---@return integer? finish
---@return string? suffix
function API.scanNumber(text, tokens, start, jit, report)
    local cursor = start + 1
    local hex = text:find('^0[xX]', cursor) ~= nil
    local binary = text:find('^0[bB]', cursor) ~= nil
    local digits = hex and '%x' or binary and '[01]' or '%d'
    if hex or binary then
        cursor = cursor + 2
    end
    cursor = text:match('^' .. digits .. '*()', cursor)
    local integerEnd = cursor
    if not binary then
        cursor = text:match('^%.' .. digits .. '*()', cursor) or cursor
        local exponent = hex and '[pP]' or '[eE]'
        cursor = text:match('^' .. exponent .. '[+-]?%d*()', cursor) or cursor
    end
    local suffixStart = cursor
    local suffix = text:match('^[iI]', cursor)
    if not suffix and cursor == integerEnd then
        suffix = text:match('^[uU][lL][lL]', cursor)
              or text:match('^[lL][lL][uU]', cursor)
              or text:match('^[lL][lL]', cursor)
    end
    local spelling = text:sub(start + 1, cursor - 1)
    local imaginary = suffix == 'i' or suffix == 'I'
    local value
    if binary then
        value = tonumber(spelling:sub(3), 2)
    elseif suffix and not imaginary and not hex then
        value = tonumber(spelling, 10)
    else
        value = tonumber(spelling)
    end
    if suffix then
        cursor = cursor + #suffix
    end
    local tail = text:match('^[%.%w_\128-\255]+', cursor)
    if tail then
        cursor = cursor + #tail
    end
    local finish = cursor - 1
    tokens:fastForward(finish)
    if not value or tail then
        report('malformed-number', text:sub(start + 1, finish), start)
        return nil
    end
    if not jit then
        if binary then
            report('unsupported-version-symbol', spelling, start)
        end
        if suffix then
            report('unsupported-version-symbol', suffix, suffixStart - 1)
        end
    end
    return imaginary and 'imaginary' or math.type(value), value, finish, suffix
end

--- 扫描字符串并推进游标，返回解码值及零基结束位置。
---@param text string
---@param tokens Lexer.Result
---@param token string
---@param start integer
---@param minor integer
---@param nonstandard table<string, boolean>
---@param report LuaParser.SnapshotReport
---@return string? value
---@return integer? finish
function API.scanString(text, tokens, token, start, minor, nonstandard, report)
    if token == '[' then
        local equals, contentStart = text:match('^%[(=*)%[()', start + 1)
        if not equals then
            return nil
        end
        local closingStart, finish = text:find(']' .. equals .. ']', contentStart, true)
        if not finish then
            report('unfinished-string', nil, #text)
            finish = #text
        end
        if minor == 1 and equals == '' and closingStart then
            local nested = text:find('[[', contentStart, true)
            if nested and nested < closingStart then
                report('nested-long-string', '[[', nested - 1)
            end
        end
        local value = text:sub(contentStart, closingStart and closingStart - 1 or finish)
            : gsub('\r\n', '\n')
            : gsub('\r', '\n')
            : gsub('^\n', '')
        tokens:fastForward(finish)
        return value, finish
    end
    if token ~= '"' and token ~= "'" and token ~= '`' then
        return nil
    end
    if token == '`' and not nonstandard[token] then
        report('nonstandard-symbol', token, start)
    end
    local value, finish = lexer:scanShortString(text, start, token, minor, report)
    tokens:fastForward(finish)
    return value, finish
end

return API
