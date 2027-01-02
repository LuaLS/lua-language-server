local l     = require 'lpeglabel'
local class = require 'class'
local annotationTags = require 'parser.annotation-tags'

---@class Lexer
local Lexer = class.declare 'Lexer'

local escapes = {
    a = '\a', b = '\b', f = '\f', n = '\n', r = '\r', t = '\t', v = '\v',
    ['\\'] = '\\', ['"'] = '"', ["'"] = "'", ['`'] = '`',
}

---@param text string
---@param boundary integer # 反斜杠的 1 基下标
---@return integer cursor
---@return string? value
---@return integer? minimum
local function decodeEscape(text, boundary)
    local escapeStart = boundary + 1
    local escape = text:sub(escapeStart, escapeStart)
    local value = escapes[escape]
    local minimum
    local cursor = escapeStart + #escape
    if escape == '\r' or escape == '\n' then
        local following = text:sub(cursor, cursor)
        if (following == '\r' or following == '\n') and following ~= escape then
            cursor = cursor + 1
        end
        value = '\n'
    elseif escape == 'z' then
        cursor = text:match('^%s*()', cursor) or cursor
        value = ''
    elseif escape == 'x' then
        local digits = text:match('^%x%x', cursor)
        local byte = digits and tonumber(digits, 16)
        if byte then
            cursor = cursor + 2
            value = string.char(byte)
            minimum = 2
        end
    elseif escape == 'u' then
        local digits, finish = text:match('^{0*(%x+)}()', cursor)
        if digits then
            cursor = finish
            local codepoint = #digits <= 8 and tonumber(digits, 16)
            minimum = codepoint and codepoint > 0x10FFFF and codepoint <= 0x7FFFFFFF and 4 or 3
            if codepoint and codepoint <= 0x7FFFFFFF then
                value = utf8.char(codepoint)
            end
        end
    elseif escape:match('%d') then
        local digits = text:match('^%d%d?%d?', escapeStart) or escape
        cursor = escapeStart + #digits
        local byte = tonumber(digits, 10)
        if byte and byte <= 255 then
            value = string.char(byte)
        end
    end
    return cursor, value, minimum
end

--- 扫描短字符串并解码转义，遇到错误时通过回调报告。
---@param text string
---@param start integer # 开引号的零基字节偏移
---@param quote string
---@param minor integer # Lua 5.x 的次版本号
---@param report fun(code: string, token: string?, offset: integer)
---@return string value
---@return integer finish # 结束位置，零基且不包含
function Lexer:scanShortString(text, start, quote, minor, report)
    local cursor = start + 2
    local pieces = {}
    while true do
        local boundary = text:find('[\\\r\n' .. quote .. ']', cursor) or #text + 1
        pieces[#pieces+1] = text:sub(cursor, boundary - 1)
        local marker = text:sub(boundary, boundary)
        if marker == quote then
            return table.concat(pieces), boundary
        end
        if marker ~= '\\' then
            report('unfinished-string', nil, boundary - 1)
            return table.concat(pieces), boundary - 1
        end

        local value, minimum
        cursor, value, minimum = decodeEscape(text, boundary)
        if minimum and minor < minimum then
            report('unsupported-version-symbol', text:sub(boundary, cursor - 1), boundary - 1)
        end
        if value then
            pieces[#pieces+1] = value
        else
            report('invalid-string-escape', text:sub(boundary, cursor - 1), boundary - 1)
        end
    end
end

---@alias LuaParser.SnapshotReport fun(code: string, token: string?, start: integer)
---@alias LuaParser.SnapshotRecordComment fun(kind: string, start: integer, finish: integer): (integer, integer)

--- 识别列首 LuaJIT 行号指令，并保留编辑器的物理位置。
---@param text string
---@param start integer
---@param report LuaParser.SnapshotReport
---@return integer? finish
function Lexer:scanLineDirective(text, start, report)
    if start > 0 and text:byte(start) ~= 10 and text:byte(start) ~= 13 then
        return nil
    end
    local first, digits, cursor = text:match('^#[ \t]*()(%d+)[ \t]*()', start + 1)
    if not digits then
        return nil
    end
    local finish = (text:find('[\r\n]', cursor) or #text + 1) - 1
    local line = tonumber(digits)
    if not line or line >= (0x7fffff00 - 9) // 10 * 10 then
        report('malformed-number', digits, first - 1)
    end
    local tail = cursor
    if text:sub(cursor, cursor) == '"' then
        local name = text:sub(cursor, finish)
        local nameStart = cursor - 1
        local _, close = self:scanShortString(name, 0, '"', 3, function (code, token, offset)
            report(code, token, nameStart + offset)
        end)
        tail = cursor + close
    end
    local extra = text:find('[^ \t]', tail)
    if extra and extra <= finish then
        report('unsupported-statement', text:sub(extra, finish), extra - 1)
    end
    return finish
end

--- 扫描注释并按源码顺序记录，返回注解正文的零基范围及所属注释。
---@param text string
---@param tokens Lexer.Result
---@param start integer
---@param token string
---@param nonstandard table<string, boolean>
---@param report LuaParser.SnapshotReport
---@param recordComment LuaParser.SnapshotRecordComment
---@return 'line'|'block'|'long'?
---@return integer? annotationStart
---@return integer? annotationFinish
---@return integer? commentId
---@return integer? group
function Lexer:scanComment(text, tokens, start, token, nonstandard, report, recordComment)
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
        else
            local _, offset = annotationTags.long(text, start)
            if offset then
                return 'long', offset, closingStart - 1, commentId, group
            end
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
---@param separators? boolean
---@return string?
---@return number? value
---@return integer? finish
---@return string? suffix
function Lexer:scanNumber(text, tokens, start, jit, report, separators)
    local cursor = start + 1
    local hex = text:match(separators and '^0_*[xX]()' or '^0[xX]()', cursor)
    local binary = text:match(separators and '^0_*[bB]()' or '^0[bB]()', cursor)
    local digits = hex and '%x' or binary and '[01]' or '%d'
    if separators then
        digits = hex and '[%x_]' or binary and '[01_]' or '[%d_]'
    end
    cursor = hex or binary or cursor
    cursor = text:match('^' .. digits .. '*()', cursor)
    local integerEnd = cursor
    if not binary then
        cursor = text:match('^%.' .. digits .. '*()', cursor) or cursor
        local exponent = hex and '[pP]' or '[eE]'
        local power = separators and '[+-]?[%d_]*()' or '[+-]?%d*()'
        cursor = text:match('^' .. exponent .. power, cursor) or cursor
    end
    local suffixStart = cursor
    local suffix = text:match('^[iI]', cursor)
    if not suffix and cursor == integerEnd then
        suffix = text:match('^[uU][lL][lL]', cursor)
              or text:match('^[lL][lL][uU]', cursor)
              or text:match('^[lL][lL]', cursor)
    end
    local spelling = text:sub(start + 1, cursor - 1)
    if separators then
        spelling = spelling:gsub('_', '')
    end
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
function Lexer:scanString(text, tokens, token, start, minor, nonstandard, report)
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
    local value, finish = self:scanShortString(text, start, token, minor, report)
    tokens:fastForward(finish)
    return value, finish
end

--- 分离 Custom 别名中的独立入口，跳过 Lua 字符串和注释。
---@param body string
---@return table<string, string>? sections
---@return integer? invalid # 无效段标记的零基偏移
---@param starts? table<string, integer>
function Lexer:splitCustomAlias(body, starts)
    local tokens = self:parse(body)
    local sections = {}
    local allowed = { value = true, definition = true, hover = true, completion = true }
    ---@type { name: string, start: integer }?
    local section
    local function ignoreError() end
    while true do
        local token, _, start = tokens:peek()
        if not token or not start then
            break
        end
        if token == '--' then
            self:scanComment(body, tokens, start, token, {}, ignoreError, function () return 0, 0 end)
        elseif self:scanString(body, tokens, token, start, 5, {}, ignoreError) == nil then
            if token == '@' then
                local name, nextLine = body:match('^@([%a_][%w_]*)[ \t]*()[\r\n]', start + 1)
                if not name then
                    name, nextLine = body:match('^@([%a_][%w_]*)[ \t]*()$', start + 1)
                end
                if name and type(nextLine) == 'number' then
                    local lineStart = start + 1
                    while lineStart > 1 and body:sub(lineStart - 1, lineStart - 1):match('[ \t]') do
                        lineStart = lineStart - 1
                    end
                    local previous = body:sub(lineStart - 1, lineStart - 1)
                    if lineStart == 1 or previous == '\n' or previous == '\r' then
                        if section then
                            sections[section.name] = body:sub(section.start, lineStart - 1)
                        elseif body:sub(1, lineStart - 1):find('%S') then
                            return nil, start
                        end
                        if not allowed[name] or sections[name] then
                            return nil, start
                        end
                        local _, newlineEnd = body:find('^\r\n', nextLine)
                        if not newlineEnd then
                            _, newlineEnd = body:find('^[\r\n]', nextLine)
                        end
                        section = { name = name, start = newlineEnd and newlineEnd + 1 or nextLine }
                        if starts then starts[name] = section.start end
                    end
                end
            end
            tokens:next()
        end
    end
    if section then
        sections[section.name] = body:sub(section.start)
    elseif body:find('%S') then
        sections.value = body
        if starts then starts.value = 1 end
    end
    return sections
end

Lexer.Sp = l.S' \t\v\f'
Lexer.Nl = l.P'\r\n' + l.S'\r\n'
Lexer.Number = l.R'09'^1
Lexer.Word   = l.R('AZ', 'az', '__', '\x80\xff') * l.R('AZ', 'az', '09', '__', '\x80\xff')^0
Lexer.Symbol = l.P'~>>='
            +  l.P'~>>'
            +  l.P'..='
            +  l.P'->'
            +  l.P'??'
            +  l.P'=='
            +  l.P'~='
            +  l.P'--'
            -- non-standard:
            +  l.P'//='
            -- end non-standard
            +  l.P'<='
            +  l.P'>='
            +  l.P'//'
            +  l.P'...'
            +  l.P'..'
            +  l.P'::'
            -- non-standard:
            +  l.P'!='
            +  l.P'&&'
            +  l.P'||'
            +  l.P'/*'
            +  l.P'*/'
            +  l.P'+='
            +  l.P'-='
            +  l.P'*='
            +  l.P'%='
            +  l.P'&='
            +  l.P'|='
            +  l.P'^='
            +  l.P'/='
            -- end non-standard
            -- singles
            +  l.S'+-*/!#%^&()={}[]|\\\'":;<>,.?~`$'

---@param code string
---@return Lexer.Result
function Lexer:parse(code)
    if not self.Unknown then
        ---@private
        self.Unknown = (1 - self.Number - self.Word - self.Symbol - self.Sp - self.Nl)^1
        ---@private
        self.Token   = l.Cp() * l.C(
              self.Nl      * l.Cc 'NL'
            + self.Number  * l.Cc 'Num'
            + self.Word    * l.Cc 'Word'
            + self.Symbol  * l.Cc 'Symbol'
            + self.Unknown * l.Cc 'Unknown'
        )
        self.Parser  = l.Ct((self.Sp^1 + self.Token)^0)
    end
    local result = class.new 'Lexer.Result' (code, self.Parser)
    return result
end

---@alias Lexer.Type
---| 'NL'
---| 'Num'
---| 'Word'
---| 'Symbol'
---| 'Unknown'

---@class Lexer.Result
local M = class.declare 'Lexer.Result'

---@param code string
---@param parser any
function M:__init(code, parser)
    local results = parser:match(code)
    self.len = #code -- 总长度
    ---@type string[]
    self.tokens = {} -- 分离出来的词
    ---@type integer[]
    self.poses  = {} -- 每个词的字节开始位置（光标位置，第一个字符为0）
    ---@type Lexer.Type[]
    self.types  = {} -- 每个词的类型
    ---@type integer[]
    self.nls    = {} -- 每个换行符的字节结束位置（下一行的开始位置）
    self.ci     = 1  -- 当前词的索引
    for i, res in ipairs(results) do
        if i % 3 == 1 then
            self.poses[#self.poses+1] = res - 1
        elseif i % 3 == 2 then
            self.tokens[#self.tokens+1] = res
        elseif i % 3 == 0 then
            self.types[#self.types+1] = res
            if res == 'NL' then
                self.nls[#self.nls+1] = results[i-2] + #results[i-1] - 1
            end
        end
    end
end

-- 看看当前的词
---@param next? integer # 默认为0表示当前的词，1表示下一个词，以此类推
---@return ...[string, Lexer.Type, integer] | ...[nil, nil, nil]
function M:peek(next)
    local i = self.ci + (next or 0)
    local token = self.tokens[i]
    local tp    = self.types[i]
    local pos   = self.poses[i]
    return token, tp, pos
end

-- 消耗一个词，返回这个词
---@param count? integer # 默认为1表示消耗一个词，2表示消耗两个词，以此类推
---@return ...[string, Lexer.Type, integer] | ...[nil, nil, nil]
function M:next(count)
    local i = self.ci + (count or 1)
    local token = self.tokens[i]
    local tp    = self.types[i]
    local pos   = self.poses[i]
    self.ci = i
    return token, tp, pos
end

-- 消耗一个指定的词，返回消耗掉词的位置
---@param token string
---@return integer?
function M:consume(token)
    local ci = self.ci
    if self.tokens[ci] == token then
        self.ci = ci + 1
        return self.poses[ci]
    end
    return nil
end

-- 消耗一个 '>'（泛型闭合符，>> 已从分词器移除，直接等同 consume '>'）
---@return integer?
function M:consumeGT()
    local ci = self.ci
    if self.tokens[ci] == '>' then
        self.ci = ci + 1
        return self.poses[ci]
    end
    return nil
end

-- 消耗一个指定的类型，返回消耗掉词和位置
---@param tp Lexer.Type
---@return ...[string, integer] | ...[nil, nil]
function M:consumeType(tp)
    local ci = self.ci
    if self.types[ci] == tp then
        self.ci = ci + 1
        return self.tokens[ci], self.poses[ci]
    end
    return nil, nil
end

-- 获取当前词的2侧光标位置
---@param offset? integer # 偏移量，默认为0
---@return integer?
---@return integer?
function M:range(offset)
    local i = self.ci + (offset or 0)
    local token = self.tokens[i]
    local pos   = self.poses[i]
    if not token then
        return nil, nil
    end
    return pos, pos + #token
end

-- 快进到某个光标位置
---@param pos integer
function M:fastForward(pos)
    for i = self.ci + 1, #self.poses do
        if self.poses[i] >= pos then
            self.ci = i
            return
        end
    end
    self.ci = #self.poses + 1
end

---回退导某个光标位置
---@param pos integer
function M:rewind(pos)
    for i = self.ci - 1, 1, -1 do
        if self.poses[i] < pos then
            self.ci = i + 1
            return
        end
    end
    self.ci = 1
end

function M:moveTo(pos)
    local curPos = self.poses[self.ci]
    if curPos == pos then
        return
    end
    if curPos and curPos < pos then
        self:fastForward(pos)
    else
        self:rewind(pos)
    end
end

-- 根据偏移量获取行列
---@param offset integer
---@return integer row # 第一行是0
---@return integer col # 第一列是0
function M:rowcol(offset)
    local nls = self.nls

    if #nls == 0 then
        return 0, offset
    end

    if offset < nls[1] then
        return 0, offset
    end

    if offset >= nls[#nls] then
        return #nls, offset - nls[#nls]
    end

    -- 使用二分法查找
    local low, high = 1, #nls
    while low <= high do
        local mid = (low + high) // 2
        if offset < nls[mid] then
            high = mid - 1
        elseif offset >= nls[mid+1] then
            low = mid + 1
        else
            return mid, offset - nls[mid]
        end
    end

    return 0, offset
end

--- 根据行列获取偏移量
---@param row integer # 第一行是0
---@param col integer # 第一列是0
---@return integer
function M:offset(row, col)
    local nls = self.nls

    if row < 0 then
        return 0
    end

    if row >= #nls then
        return self.len
    end

    -- 不得超出行的长度
    local start = nls[row - 1] or 0
    if col <= 0 then
        return start
    end
    local nextStart = nls[row] or self.len
    if start + col >= nextStart then
        return nextStart
    end
    return start + col
end

-- 设置保存点
---@return fun()
function M:savePoint()
    local ci = self.ci
    return function ()
        self.ci = ci
    end
end

---@class Lexer.API
local API = {}

---@return Lexer
function API.new()
    return class.new 'Lexer' ()
end

---@param str string
---@return boolean
function API.isWord(str)
    return Lexer.Word:match(str) == #str + 1
end

---@alias Lexer.StringSpan { first: integer, after: integer, start: integer, finish: integer }

--- 记录字面量的内容起点和转义边界。解码值从 1 计数，源码从 0 计数，终点均不包含。
---@param raw string # 含引号或长括号的字面量原文
---@return Lexer.StringSpan[]
function API.stringSpans(raw)
    local content = raw:match('^%[=*%[\r?\n?()')
    local base = (content or 2) - 1
    ---@type Lexer.StringSpan[]
    local spans = { { first = 1, after = 1, start = base, finish = base } }

    ---@param start integer
    ---@param finish integer
    ---@param length integer
    local function record(start, finish, length)
        local previous = spans[#spans]
        local first = previous.after + start - previous.finish
        spans[#spans+1] = { first = first, after = first + length, start = start, finish = finish }
    end

    if content then
        for pos in raw:gmatch('()\r\n', content) do
            record(pos - 1, pos + 1, 1)
        end
    else
        local slash = raw:find('\\', 2, true)
        while slash do
            local cursor, value = decodeEscape(raw, slash)
            record(slash - 1, cursor - 1, value and #value or 0)
            slash = raw:find('\\', cursor, true)
        end
    end
    return spans
end

return API
