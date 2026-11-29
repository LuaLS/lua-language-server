local lexer = require 'parser.lexer'.new()
local guide = require 'parser.guide'
local cats  = require 'parser.snapshot-cats'

local reserved = {
    ['and'] = true, ['break'] = true, ['do'] = true, ['else'] = true, ['elseif'] = true,
    ['end'] = true, ['false'] = true, ['for'] = true, ['function'] = true, ['goto'] = true,
    ['if'] = true, ['in'] = true, ['local'] = true, ['nil'] = true, ['not'] = true,
    ['or'] = true, ['repeat'] = true, ['return'] = true, ['then'] = true, ['true'] = true,
    ['until'] = true, ['while'] = true,
}

local binaryLevel = {
    ['or'] = 1, ['||'] = 1,
    ['and'] = 2, ['&&'] = 2,
    ['<='] = 3, ['>='] = 3, ['<'] = 3, ['>'] = 3, ['~='] = 3, ['=='] = 3, ['!='] = 3,
    ['|'] = 4, ['~'] = 5, ['&'] = 6, ['<<'] = 7, ['>>'] = 7,
    ['..'] = 8, ['+'] = 9, ['-'] = 9,
    ['*'] = 10, ['//'] = 10, ['/'] = 10, ['%'] = 10,
    ['^'] = 12,
}
local unaryLevel = 11
local unary = { ['not'] = true, ['#'] = true, ['~'] = true, ['-'] = true, ['!'] = true }
local aliases = { ['||'] = true, ['&&'] = true, ['!='] = true, ['!'] = true }
local compound = {
    ['+='] = true, ['-='] = true, ['*='] = true, ['/='] = true, ['//='] = true,
    ['%='] = true, ['^='] = true, ['&='] = true, ['|='] = true,
}
local identifiers = { name = true, read = true, param = true, ['field-name'] = true, ['label-name'] = true }
local rightAssociative = { ['..'] = true, ['^'] = true }
local blockEnd = { ['end'] = true, ['elseif'] = true, ['else'] = true, ['until'] = true }

---@class LuaParser.AstSnapshot
---@field root integer
---@field kind string[]
---@field first table<integer, integer?>
---@field next table<integer, integer?>
---@field data table<integer, any>
---@field errors { code: string, start: integer, finish: integer }[]
---@field positions integer[]
---@field numberSuffixes table<integer, string?>
---@field comments integer[]
---@field annotationComments table<integer, integer?>
---@field annotationGroups table<integer, integer?>
---@field trailingAnnotations table<integer, integer?>
---@field tableAnnotations table<integer, integer[]?>

---@alias LuaParser.CompileOptions { version?: string, jit?: boolean, unicodeName?: boolean, nonestandardSymbols?: string[] }

--- 将 Lua 源码解析成带位置和语法错误的 AST 快照。
---@param text string
---@param options? LuaParser.CompileOptions
---@param termOnly? boolean # 只解析一个表达式项
---@return LuaParser.AstSnapshot
local function parse(text, options, termOnly)
    local version = options?.version or 'Lua 5.4'
    local minor = tonumber(version:match('^Lua 5%.(%d+)$')) or 4
    local gotoKeyword = minor >= 2
    local function isReserved(token)
        return reserved[token] and (token ~= 'goto' or gotoKeyword)
    end
    local nonstandard = {}
    for _, symbol in ipairs(options?.nonestandardSymbols or {}) do
        nonstandard[symbol] = true
    end
    local tokens = lexer:parse(text)
    ---@type LuaParser.AstSnapshot
    local ast = {
        root = 1,
        kind = { 'chunk' },
        first = {},
        next = {},
        data = {},
        errors = {},
        positions = {},
        numberSuffixes = {},
        comments = {},
        annotationComments = {},
        annotationGroups = {},
        trailingAnnotations = {},
        tableAnnotations = {},
    }
    guide.setRange(ast, ast.root, 0, #text)

    local function peek()
        local token, kind, start = tokens:peek()
        while kind == 'NL' do
            token, kind, start = tokens:next()
        end
        return token, kind, start
    end

    local function report(code, token, start)
        start = start or #text
        ast.errors[#ast.errors+1] = { code = code, start = start, finish = start + (token and #token or 0) }
    end

    local function requireVersion(minimum, token, start)
        if minor < minimum then
            report('unsupported-version-symbol', token, start)
        end
    end

    local function recover(stop)
        while true do
            local token, kind = tokens:peek()
            if  not token or stop and blockEnd[token] or kind == 'NL'
            or  token == ';' or token == 'local' or token == 'return' or token == 'do' then
                return
            end
            tokens:next()
        end
    end

    local function add(kind, start, finish, data)
        if identifiers[kind] and not options?.unicodeName and data:find('[\128-\255]') then
            report('unicode-name', data, start)
        end
        local id = #ast.kind + 1
        ast.kind[id] = kind
        guide.setRange(ast, id, start, finish)
        ast.data[id] = data
        return id
    end

    local function castTarget(source, offset)
        local fragment = parse(source, options, true)
        for _, problem in ipairs(fragment.errors) do
            ast.errors[#ast.errors+1] = { code = problem.code, start = offset + problem.start, finish = offset + problem.finish }
        end
        local target = fragment.first[fragment.root]
        if not target then
            return nil
        end
        local base = #ast.kind - 1
        for nodeId = 2, #fragment.kind do
            local result = base + nodeId
            local start, finish = guide.getRange(fragment, nodeId)
            ast.kind[result] = fragment.kind[nodeId]
            ast.data[result] = fragment.data[nodeId]
            local first, following = fragment.first[nodeId], fragment.next[nodeId]
            ast.first[result] = first and base + first
            ast.next[result] = following and base + following
            guide.setRange(ast, result, offset + start, offset + finish)
        end
        return base + target
    end

    local commentGroup
    local previousCommentFinish
    local function recordComment(kind, start, finish)
        local commentId = add('comment', start, finish, kind)
        ast.comments[#ast.comments+1] = commentId
        local previousRow = previousCommentFinish and tokens:rowcol(previousCommentFinish)
        local currentRow = tokens:rowcol(start)
        if  not previousCommentFinish
        or  not previousRow
        or  currentRow ~= previousRow + 1
        or  text:match('^[ \t\v\f\r\n]*()', previousCommentFinish + 1) ~= start + 1 then
            commentGroup = commentId
        end
        previousCommentFinish = finish
        return commentId, commentGroup
    end

    local function relateAnnotation(annotation, commentId, group)
        if annotation then
            ast.annotationComments[annotation] = commentId
            ast.annotationGroups[annotation] = group
        end
        return annotation
    end

    local function comment(start, token)
        local lineEnd = text:find('[\r\n]', start + 3) or #text + 1
        if token ~= '--' then
            local finish = lineEnd - 1
            local symbol = token
            if token == '/*' then
                symbol = '/**/'
                local _, closing = text:find('*/', start + 3, true)
                finish = closing or #text
                if not closing then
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
        local opening, content = text:match('^%[(=*)%[()', start + 3)
        if opening then
            local closing, finish = text:find(']' .. opening .. ']', content, true)
            tokens:fastForward(finish or #text)
            local commentId, group = recordComment('long', start, finish or #text)
            if not finish then
                report('unfinished-comment', nil, #text)
            elseif text:sub(content, content + 2) == '@@@' then
                return relateAnnotation(add('cat-block', content + 2, closing - 1), commentId, group)
            end
            return nil
        end
        local line = text:sub(start + 3, lineEnd - 1)
        local commentId, group = recordComment('line', start, lineEnd - 1)
        local tagStart = line:match('^%-[ \t]*@()')
        if tagStart then
            local finish = lineEnd - 1
            while true do
                local nextLine = text:match('^\r\n()', finish + 1) or text:match('^[\r\n]()', finish + 1)
                local continuation = nextLine and text:match('^[ \t]*()%-%-%-', nextLine)
                if not continuation or text:find('^[ \t]*@', continuation + 3) then
                    break
                end
                lineEnd = text:find('[\r\n]', continuation + 3) or #text + 1
                finish = lineEnd - 1
                recordComment('line', continuation - 1, finish)
            end
            tokens:fastForward(finish)
            local offset = start + 1 + tagStart
            local payload = text:sub(offset + 1, finish):gsub('([\r\n][ \t]*)%-%-%-', '%1   ')
            return relateAnnotation(cats.parse(payload, offset, ast, add, report, minor, castTarget), commentId, group)
        end
        tokens:fastForward(lineEnd - 1)
        return nil
    end

    local function expressionPeek()
        local token, kind, start = peek()
        while token == '--' or token == '/*' or token == '//' and nonstandard['//'] do
            if  token == '--'
            and (text:find('^%-[ \t]*@', start + 3)
              or text:find('^%[=*%[%s*@as[%s]', start + 3)
              or text:find('^%[=*%[@@@', start + 3)) then
                break
            end
            comment(start, token)
            token, kind, start = peek()
        end
        return token, kind, start
    end

    local function number(start)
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
        tokens:fastForward(cursor - 1)
        if not value or tail then
            report('malformed-number', text:sub(start + 1, cursor - 1), start)
            return nil
        end
        if not options?.jit then
            if binary then
                report('unsupported-version-symbol', spelling, start)
            end
            if suffix then
                report('unsupported-version-symbol', suffix, suffixStart - 1)
            end
        end
        local nodeId = add(imaginary and 'imaginary' or math.type(value), start, cursor - 1, value)
        ast.numberSuffixes[nodeId] = suffix
        return nodeId
    end

    local function stringLiteral(token, start)
        if token == '[' then
            local equals, content = text:match('^%[(=*)%[()', start + 1)
            if not equals then
                return nil
            end
            local closing, finish = text:find(']' .. equals .. ']', content, true)
            if not finish then
                report('unfinished-string', nil, #text)
                finish = #text
            end
            if minor == 1 and equals == '' and closing then
                local nested = text:find('[[', content, true)
                if nested and nested < closing then
                    report('nested-long-string', '[[', nested - 1)
                end
            end
            local value = text:sub(content, closing and closing - 1 or finish)
                : gsub('\r\n', '\n')
                : gsub('\r', '\n')
                : gsub('^\n', '')
            tokens:fastForward(finish)
            return add('string', start, finish, value)
        end
        if token ~= '"' and token ~= "'" and token ~= '`' then
            return nil
        end
        if token == '`' and not nonstandard[token] then
            report('nonstandard-symbol', token, start)
        end

        local value, finish = lexer:scanShortString(text, start, token, minor, report)
        tokens:fastForward(finish)
        return add('string', start, finish, value)
    end

    local expression
    local functionBody
    local inLoop = false
    local allowsVarargs = true

    local function tableConstructor(start)
        tokens:next()
        local finish = start + 1
        local first, previous
        local annotations
        local separated = true
        while true do
            local token, kind, position = peek()
            if token == '}' then
                tokens:next()
                finish = position + 1
                break
            end
            if not token or token == 'local' or token == 'return' or token == 'end' then
                report('expected-close-brace', token, position)
                break
            end
            if token == ',' or token == ';' then
                if separated then
                    report('expected-expression', token, position)
                end
                tokens:next()
                separated = true
                finish = position + 1
                goto continue
            end
            if token == '--' or token == '/*' or token == '//' and nonstandard['//'] then
                local annotation = comment(position, token)
                if annotation then
                    annotations = annotations or {}
                    annotations[#annotations+1] = annotation
                end
                goto continue
            end
            if not separated then
                report('expected-table-separator', token, position)
            end

            local fieldKind = 'table-item'
            local name, key, keyFinish
            if token == '[' and not text:find('^%[=*%[', position + 1) then
                fieldKind = 'table-index'
                tokens:next()
                key = expression()
                if peek() ~= ']' then
                    local closing, _, closeStart = peek()
                    report('expected-close-bracket', closing, closeStart)
                else
                    local _, _, closeStart = tokens:next()
                    keyFinish = closeStart + 1
                end
            elseif kind == 'Word' and not isReserved(token) then
                local offset = 1
                local following, followingKind = tokens:peek(offset)
                while followingKind == 'NL' do
                    offset = offset + 1
                    following, followingKind = tokens:peek(offset)
                end
                if following == '=' then
                    fieldKind, name = 'table-name', token
                    tokens:next()
                end
            end
            if fieldKind ~= 'table-item' then
                local equal, _, equalStart = peek()
                if equal == '=' then
                    tokens:next()
                else
                    report('expected-equals', equal, equalStart)
                end
            end

            local value = expression()
            if value then
                local _, valueFinish = guide.getRange(ast, value)
                finish = valueFinish
            elseif key and keyFinish and peek() == '}' then
                finish = keyFinish
            else
                if peek() == '}' then
                    goto continue
                end
                report('expected-close-brace', nil, finish)
                break
            end
            local field = add(fieldKind, position, finish, name)
            if key then
                ast.first[field] = key
                ast.next[key] = value
            elseif fieldKind ~= 'table-index' then
                ast.first[field] = value
            end
            if previous then
                ast.next[previous] = field
            else
                first = field
            end
            previous, separated = field, false
            ::continue::
        end
        local constructor = add('table', start, finish)
        ast.first[constructor] = first
        ast.tableAnnotations[constructor] = annotations
        return constructor
    end

    local function primary()
        local token, kind, start = peek()
        local valueKind, value
        if kind == 'Num' or token == '.' and select(2, tokens:peek(1)) == 'Num' then
            return number(start)
        elseif token == 'true' or token == 'false' then
            valueKind, value = 'boolean', token == 'true'
        elseif token == 'nil' then
            valueKind = 'nil'
        elseif token == '...' then
            if not allowsVarargs then
                report('varargs-outside-function', token, start)
            end
            valueKind = 'varargs'
        elseif token == 'function' then
            tokens:next()
            return functionBody(start, start + #token)
        elseif token == '{' then
            return tableConstructor(start)
        elseif token == '(' then
            tokens:next()
            local child = expression()
            local closing, _, closeStart = peek()
            local finish = start + 1
            if closing == ')' then
                finish = closeStart + 1
                tokens:next()
            else
                report('expected-close-paren', closing, closeStart)
                if child then
                    local _, childFinish = guide.getRange(ast, child)
                    finish = childFinish
                end
            end
            local paren = add('paren', start, finish)
            ast.first[paren] = child
            return paren
        elseif token == '"' or token == "'" or token == '`' or token == '[' then
            local literal = stringLiteral(token, start)
            if not literal then
                report('expected-expression', token, start)
            end
            return literal
        elseif kind == 'Word' and not isReserved(token) then
            tokens:next()
            return add('read', start, start + #token, token)
        else
            report('expected-expression', token, start)
            return nil
        end
        tokens:next()
        return add(valueKind, start, start + #token, value)
    end

    local function expressionList(previous, finish)
        local first
        while true do
            local item = expression()
            if not item then
                return first, finish
            end
            first = first or item
            if previous then
                ast.next[previous] = item
            end
            previous = item
            local _, itemFinish = guide.getRange(ast, item)
            finish = itemFinish
            local separator, _, separatorStart = expressionPeek()
            if separator ~= ',' then
                return first, finish
            end
            tokens:next()
            finish = separatorStart + 1
        end
    end

    local function fieldAccess(base, token, position, start, safe)
        tokens:next()
        local key
        local finish = position + 1
        if token == '[' then
            key = expression()
            if key then
                local _, keyFinish = guide.getRange(ast, key)
                finish = keyFinish
            end
            local closing, _, closeStart = expressionPeek()
            if closing == ']' then
                tokens:next()
                finish = closeStart + 1
            else
                report('expected-close-bracket', closing, closeStart)
            end
        else
            local name, kind, nameStart = expressionPeek()
            local keyword = kind == 'Word' and isReserved(name)
            if kind == 'Word' and (not keyword or tokens:rowcol(nameStart) == tokens:rowcol(position)) then
                tokens:next()
                if keyword then
                    report('keyword-field-name', name, nameStart)
                end
                finish = nameStart + #name
                key = add('field-name', nameStart, finish, name)
            else
                report('expected-field-name', nil, finish)
            end
        end
        local kind = token == ':' and 'method' or 'field'
        local field = add(safe and 'safe-' .. kind or kind, start, finish)
        ast.first[field] = base
        ast.next[base] = key
        return field
    end

    local function inlineCast(value, start, position)
        local opening, tagStart = text:match('^%[(=*)%[%s*@()as[%s]+', position + 3)
        if not tagStart then
            return nil
        end
        local closing, closingFinish = text:find(']' .. opening .. ']', tagStart, true)
        local finish = closingFinish or #text
        if not closing then
            report('unfinished-comment', nil, #text)
        end
        local annotation = cats.parse(text:sub(tagStart, closing and closing - 1 or finish), tagStart - 1, ast, add, report, minor, castTarget)
        tokens:fastForward(finish)
        local commentId, group = recordComment('long', position, finish)
        relateAnnotation(annotation, commentId, group)
        local nodeId = add('annotated-expression', start, finish)
        ast.first[nodeId] = value
        ast.next[value] = annotation
        return nodeId
    end

    local function suffixes(callee, prefix)
        local start = guide.getRange(ast, callee)
        while true do
            local token, _, position = expressionPeek()
            local finish
            local safe = false
            if prefix and token == '?' then
                local following, _, followingStart = tokens:peek(1)
                if  followingStart and followingStart == position + 1
                and (following == '.' or following == ':' or following == '[' or following == '(') then
                    local symbol = '?' .. following
                    if not nonstandard[symbol] then
                        report('nonstandard-symbol', symbol, position)
                    end
                    tokens:next()
                    token, position, safe = following, followingStart, true
                end
            end
            local method = ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method'
            if token == '--' then
                local annotated = inlineCast(callee, start, position)
                if not annotated then
                    return callee
                end
                callee = annotated
                goto continue
            elseif not prefix then
                return callee
            elseif not method
            and (token == '.' or token == ':' or token == '[' and (safe or not text:find('^%[=*%[', position + 1))) then
                callee = fieldAccess(callee, token, position, start, safe)
                goto continue
            elseif token == '(' then
                tokens:next()
                finish = position + 1
                if expressionPeek() ~= ')' then
                    local _, argumentsFinish = expressionList(callee, finish)
                    finish = argumentsFinish
                end
                local closing, _, closeStart = expressionPeek()
                if closing == ')' then
                    tokens:next()
                    finish = closeStart + 1
                else
                    report('expected-close-paren', closing, closeStart)
                    local partial = add(safe and 'safe-call' or 'call', start, finish)
                    ast.first[partial] = callee
                    return partial
                end
            else
                local argument = token == '{' and tableConstructor(position) or stringLiteral(token, position)
                if not argument then
                    if method and ast.next[ast.first[callee]] then
                        report('expected-call-arguments', token, position)
                    end
                    return callee
                end
                ast.next[callee] = argument
                local _, argumentFinish = guide.getRange(ast, argument)
                finish = argumentFinish
            end
            if minor <= 1 then
                local _, calleeFinish = guide.getRange(ast, callee)
                if tokens:rowcol(calleeFinish) ~= tokens:rowcol(position) then
                    report('ambiguous-call', text:sub(position + 1, finish), position)
                end
            end
            local call = add(safe and 'safe-call' or 'call', start, finish)
            ast.first[call] = callee
            callee = call
            ::continue::
        end
    end

    local function assignmentOperator(token, position)
        if token and (token == '=' or compound[token]) then
            return token, 1
        end
        if token == '<' or token == '>' then
            local following, _, followingStart = tokens:peek(1)
            if following == token .. '=' and followingStart == position + 1 then
                return token .. following, 2
            end
        end
        return nil
    end

    local function term()
        local value = primary()
        if value then
            return suffixes(value, ast.kind[value] == 'read' or ast.kind[value] == 'paren')
        end
    end

    function expression(minimum)
        local token, _, start = expressionPeek()
        local left
        if token and unary[token] then
            tokens:next()
            if aliases[token] and not nonstandard[token] then
                report('nonstandard-symbol', token, start)
            elseif token == '~' then
                requireVersion(3, token, start)
            end
            local operand = expression(unaryLevel)
            local finish = start + #token
            if operand then
                local _, operandFinish = guide.getRange(ast, operand)
                finish = operandFinish
            end
            left = add('unary', start, finish, token)
            ast.first[left] = operand
        else
            left = term()
            if not left then
                return nil
            end
        end
        local leftStart, leftFinish = guide.getRange(ast, left)
        while true do
            local operator, _, operatorStart = expressionPeek()
            if assignmentOperator(operator, operatorStart) then
                return left
            end
            local shift = false
            if operator == '<' or operator == '>' then
                local following, _, followingStart = tokens:peek(1)
                if following == operator and followingStart == operatorStart + 1 then
                    operator = operator .. operator
                    shift = true
                end
            end
            local level = operator and binaryLevel[operator]
            if not level or level < (minimum or 1) then
                return left
            end
            tokens:next()
            if shift then
                tokens:next()
            end
            if level >= 4 and level <= 7 or operator == '//' then
                requireVersion(3, operator, operatorStart)
            end
            if aliases[operator] and not nonstandard[operator] then
                report('nonstandard-symbol', operator, operatorStart)
            end
            local right = expression(rightAssociative[operator] and level or level + 1)
            local finish = operatorStart + #operator
            if right then
                local _, rightFinish = guide.getRange(ast, right)
                finish = rightFinish
            end
            local binary = add('binary', leftStart, math.max(leftFinish, finish), operator)
            ast.first[binary] = left
            ast.next[left] = right
            left, leftFinish = binary, finish
            if not right then
                return left
            end
        end
    end

    local function assignment(first)
        local start, finish = guide.getRange(ast, first)
        local target = first
        local count = 0
        while true do
            count = count + 1
            local kind = ast.kind[target]
            if kind ~= 'read' and kind ~= 'field' then
                local targetStart, targetFinish = guide.getRange(ast, target)
                report('invalid-assignment-target', text:sub(targetStart + 1, targetFinish), targetStart)
            end
            local separator, _, separatorStart = peek()
            if separator ~= ',' then
                break
            end
            tokens:next()
            finish = separatorStart + 1
            local nextTarget = expression()
            if not nextTarget then
                break
            end
            ast.next[target] = nextTarget
            target = nextTarget
            local _, targetFinish = guide.getRange(ast, target)
            finish = targetFinish
        end
        local equal, _, equalStart = peek()
        local operator, length = assignmentOperator(equal, equalStart)
        if operator then
            if operator ~= '=' and not nonstandard[operator] then
                report('nonstandard-symbol', operator, equalStart)
            end
            tokens:next(length)
            local _, valuesFinish = expressionList(target, equalStart + #operator)
            finish = valuesFinish
        else
            report('expected-equals', equal, equalStart)
        end
        local kind = operator and operator ~= '=' and 'compound-assign' or 'assign'
        local statement = add(kind, start, finish, count)
        ast.first[statement] = first
        if kind == 'compound-assign' then
            local marker = add('assignment-operator', equalStart, equalStart + #operator, operator)
            ast.first[statement] = marker
            ast.next[marker] = first
        end
        return statement
    end

    local block

    local function attribute(kind, start, declarationKind)
        tokens:next()
        requireVersion(kind == 'prefix-attribute' and 5 or 4, '<', start)
        local finish = start + 1
        local name, nameKind, position = expressionPeek()
        local value
        if nameKind == 'Word' and not isReserved(name) then
            tokens:next()
            value = name
            finish = position + #name
            if name ~= 'const' and not (declarationKind == 'local' and name == 'close') then
                report('unknown-attribute', name, position)
            end
        else
            report('expected-attribute-name', name, position)
        end
        local closing, _, closeStart = expressionPeek()
        if closing == '>' then
            tokens:next()
            finish = closeStart + 1
        else
            report('expected-close-angle', closing, closeStart)
        end
        return add(kind, start, finish, value), finish
    end

    local function nameList(finish, errorCode, declarationKind)
        local first, last
        while true do
            local name, kind, start = expressionPeek()
            if kind ~= 'Word' or isReserved(name) then
                report(errorCode, name, start)
                break
            end
            tokens:next()
            finish = start + #name
            local nodeId = add('name', start, finish, name)
            if last then
                ast.next[last] = nodeId
            end
            first = first or nodeId
            last = nodeId
            local separator, _, separatorStart = expressionPeek()
            if declarationKind and separator == '<' then
                local attr
                attr, finish = attribute('attribute', separatorStart, declarationKind)
                ast.first[nodeId] = attr
                separator, _, separatorStart = expressionPeek()
            end
            if separator ~= ',' then
                break
            end
            tokens:next()
            finish = separatorStart + 1
        end
        return first, last, finish
    end

    local function bodyBlock(start)
        local body = add('block', start, start)
        local finish = block(body, true) or start
        guide.setRange(ast, body, start, finish)
        return body, finish
    end

    local function loopBody(start)
        local outerLoop = inLoop
        inLoop = true
        local body, finish = bodyBlock(start)
        inLoop = outerLoop
        return body, finish
    end

    local function closeBlock(nodeId, start, finish, expected)
        local closing, _, closeStart = peek()
        if closing == expected then
            tokens:next()
            finish = closeStart + #closing
        else
            report('expected-' .. expected, closing, closeStart)
        end
        guide.setRange(ast, nodeId, start, finish)
    end

    local function branchStatement(start)
        local statement = add('if', start, start + 2)
        local previous
        local finish = start + 2
        local hasElse = false
        local keyword, _, position = peek()
        while keyword == 'if' or keyword == 'elseif' or keyword == 'else' do
            if hasElse then
                report('branch-after-else', keyword, position)
            end
            tokens:next()
            finish = position + #keyword
            local condition
            if keyword == 'else' then
                hasElse = true
            else
                condition = expression()
                if condition then
                    local _, conditionFinish = guide.getRange(ast, condition)
                    finish = conditionFinish
                end
                local separator, _, separatorStart = peek()
                if separator == 'then' then
                    tokens:next()
                    finish = separatorStart + #separator
                else
                    report('expected-then', separator, separatorStart)
                end
            end
            local body, bodyFinish = bodyBlock(finish)
            finish = bodyFinish
            local branch = add('branch', position, finish, keyword)
            if condition then
                ast.first[branch] = condition
                ast.next[condition] = body
            else
                ast.first[branch] = body
            end
            if previous then
                ast.next[previous] = branch
            else
                ast.first[statement] = branch
            end
            previous = branch
            keyword, _, position = peek()
            if keyword ~= 'elseif' and keyword ~= 'else' then
                break
            end
        end
        closeBlock(statement, start, finish, 'end')
        return statement
    end

    local function loopStatement(keyword, start)
        tokens:next()
        local finish = start + #keyword
        local statement = add(keyword, start, finish)
        if keyword == 'while' then
            local condition = expression()
            if condition then
                local _, conditionFinish = guide.getRange(ast, condition)
                finish = conditionFinish
                ast.first[statement] = condition
            end
            local separator, _, separatorStart = peek()
            if separator ~= 'do' then
                report('expected-do', separator, separatorStart)
                closeBlock(statement, start, finish, 'end')
                return statement
            end
            tokens:next()
            local body, bodyFinish = loopBody(separatorStart + #separator)
            if condition then
                ast.next[condition] = body
            else
                ast.first[statement] = body
            end
            closeBlock(statement, start, bodyFinish, 'end')
        else
            local body, bodyFinish = loopBody(finish)
            finish = bodyFinish
            ast.first[statement] = body
            local separator, _, separatorStart = peek()
            if separator == 'until' then
                tokens:next()
                finish = separatorStart + #separator
                local condition = expression()
                if condition then
                    ast.next[body] = condition
                    local _, conditionFinish = guide.getRange(ast, condition)
                    finish = conditionFinish
                end
            else
                report('expected-until', separator, separatorStart)
            end
            guide.setRange(ast, statement, start, finish)
        end
        return statement
    end

    local function forStatement(start)
        tokens:next()
        local first, last, finish = nameList(start + 3, 'expected-for-name')
        local operator, _, operatorStart = peek()
        local numeric = operator == '='
        local statement = add(numeric and 'for-numeric' or 'for-in', start, finish)
        ast.first[statement] = first
        local values
        if numeric or operator == 'in' then
            tokens:next()
            values, finish = expressionList(last, operatorStart + #operator)
            ast.first[statement] = first or values
            if numeric then
                if first ~= last then
                    report('expected-single-for-name', operator, operatorStart)
                end
                local second = values and ast.next[values]
                local third = second and ast.next[second]
                if not second or third and ast.next[third] then
                    report('invalid-numeric-for-range', operator, operatorStart)
                end
            end
        else
            report('expected-for-operator', operator, operatorStart)
        end
        last = values or last
        while last and ast.next[last] do
            last = ast.next[last]
        end
        local separator, _, separatorStart = peek()
        if separator == 'do' then
            tokens:next()
            local body
            body, finish = loopBody(separatorStart + #separator)
            if last then
                ast.next[last] = body
            else
                ast.first[statement] = body
            end
        else
            report('expected-do', separator, separatorStart)
        end
        closeBlock(statement, start, finish, 'end')
        return statement
    end

    local function jumpStatement(keyword, start)
        tokens:next()
        local finish = start + #keyword
        if keyword == 'break' then
            if not inLoop then
                report('break-outside-loop', keyword, start)
            end
            return add('break', start, finish)
        end
        if not options?.jit then
            requireVersion(2, keyword, start)
        end
        local name, kind, nameStart = peek()
        local nameId
        if kind == 'Word' and not isReserved(name) then
            tokens:next()
            finish = nameStart + #name
            nameId = add('label-name', nameStart, finish, name)
        else
            report('expected-label-name', name, nameStart)
        end
        if keyword == '::' then
            local closing, _, closeStart = peek()
            if closing == '::' then
                tokens:next()
                finish = closeStart + #closing
            else
                report('expected-label-end', closing, closeStart)
            end
        end
        local statement = add(keyword == '::' and 'label' or 'goto', start, finish)
        ast.first[statement] = nameId
        return statement
    end

    local function parameters(start)
        local finish = start + 1
        local first, previous
        local hasVarargs = false
        if expressionPeek() ~= ')' then
            while true do
                local token, kind, position = expressionPeek()
                local parameter
                if token == '...' then
                    tokens:next()
                    finish = position + #token
                    local name, nameKind, nameStart = tokens:peek()
                    if nameKind == 'Word' and not isReserved(name) then
                        requireVersion(5, name, nameStart)
                        tokens:next()
                        finish = nameStart + #name
                        parameter = add('vararg-param', position, finish)
                        ast.first[parameter] = add('name', nameStart, finish, name)
                    else
                        parameter = add('vararg-param', position, finish)
                    end
                elseif kind == 'Word' and not isReserved(token) then
                    tokens:next()
                    finish = position + #token
                    parameter = add('param', position, finish, token)
                else
                    report('expected-parameter', token, position)
                    break
                end
                if hasVarargs then
                    report('parameter-after-varargs', token, position)
                end
                hasVarargs = hasVarargs or token == '...'
                if previous then
                    ast.next[previous] = parameter
                else
                    first = parameter
                end
                previous = parameter
                local separator, _, separatorStart = expressionPeek()
                if separator ~= ',' then
                    break
                end
                tokens:next()
                finish = separatorStart + 1
            end
        end
        local closing, _, closeStart = expressionPeek()
        local closed = closing == ')'
        if closed then
            tokens:next()
            finish = closeStart + 1
        else
            report('expected-close-paren', closing, closeStart)
        end
        local list = add('params', start, finish)
        ast.first[list] = first
        return list, finish, closed, hasVarargs
    end

    function functionBody(start, finish)
        local nodeId = add('function', start, finish)
        local opening, _, position = expressionPeek()
        if opening == '(' then
            tokens:next()
            local params, paramsFinish, closed, hasVarargs = parameters(position)
            ast.first[nodeId] = params
            finish = paramsFinish
            if closed then
                local outerLoop, outerVarargs = inLoop, allowsVarargs
                inLoop, allowsVarargs = false, hasVarargs
                local body
                body, finish = bodyBlock(finish)
                inLoop, allowsVarargs = outerLoop, outerVarargs
                ast.next[params] = body
            end
        else
            report('expected-open-paren', opening, position)
        end
        closeBlock(nodeId, start, finish, 'end')
        return nodeId
    end

    local function functionStatement(start, statementKind)
        local isLocal = statementKind == 'local-function'
        local _, _, functionStart = tokens:next()
        local finish = functionStart + #'function'
        local name, kind, nameStart = peek()
        local target
        if kind == 'Word' and not isReserved(name) then
            tokens:next()
            finish = nameStart + #name
            target = add(isLocal and 'name' or 'read', nameStart, finish, name)
            if not isLocal then
                local separator, _, position = peek()
                while separator == '.' or separator == ':' do
                    target = fieldAccess(target, separator, position, nameStart)
                    local _, targetFinish = guide.getRange(ast, target)
                    finish = targetFinish
                    if not ast.next[ast.first[target]] then
                        local missing, _, missingStart = peek()
                        report('expected-function-name', missing, missingStart)
                        break
                    end
                    if separator == ':' then
                        break
                    end
                    separator, _, position = peek()
                end
            end
        else
            report('expected-function-name', name, nameStart)
        end
        local value = functionBody(functionStart, finish)
        local _, valueFinish = guide.getRange(ast, value)
        local statement = add(statementKind, start, valueFinish)
        ast.first[statement] = target or value
        if target then
            ast.next[target] = value
        end
        return statement
    end

    local function declaration(keyword, start)
        tokens:next()
        if keyword == 'global' then
            requireVersion(5, keyword, start)
        end
        local opening, _, position = expressionPeek()
        if opening == 'function' then
            return functionStatement(start, keyword .. '-function')
        end
        local finish = start + #keyword
        local prefix
        if opening == '<' then
            prefix, finish = attribute('prefix-attribute', position, keyword)
            opening, _, position = peek()
        end
        local first, last
        if keyword == 'global' and opening == '*' then
            tokens:next()
            finish = position + 1
            first = add('global-wildcard', position, finish)
        else
            first, last, finish = nameList(finish, 'expected-' .. keyword .. '-name', keyword)
            if not first then
                return nil
            end
            if peek() == '=' then
                tokens:next()
                local child, valuesFinish = expressionList(last, finish)
                if not child then
                    return nil
                end
                finish = valuesFinish
            end
        end
        local statement = add(keyword, start, finish)
        ast.first[statement] = prefix or first
        if prefix then
            ast.next[prefix] = first
        end
        return statement
    end

    local function startsGlobalDeclaration(token)
        if token ~= 'global' then
            return false
        end
        local following, kind = tokens:peek(1)
        return kind == 'Word' or following == '*' or following == '<'
    end

    function block(parent, stop)
        local previous
        local previousStatement
        local returned = false
        while true do
            local token, kind, start = peek()
            if not token or stop and blockEnd[token] then
                break
            end
            if token == ';' then
                tokens:next()
                goto continue
            end
            local isComment = token == '--' or token == '//' or token == '/*'
            if returned and not isComment then
                report('statement-after-return', token, start)
                tokens:next()
                recover(stop)
                goto continue
            end

            local statement
            if isComment then
                statement = comment(start, token)
                if not statement then
                    goto continue
                end
                if previousStatement then
                    local _, finish = guide.getRange(ast, previousStatement)
                    if tokens:rowcol(finish) == tokens:rowcol(start) then
                        ast.trailingAnnotations[statement] = previousStatement
                    end
                end
            elseif token == 'local' or startsGlobalDeclaration(token) then
                statement = declaration(token, start)
                if not statement then
                    recover(stop)
                    goto continue
                end
            elseif token == 'function' then
                statement = functionStatement(start, 'function-declaration')
            elseif token == 'return' then
                tokens:next()
                local finish = start + #token
                local following = expressionPeek()
                local child
                if  following and following ~= ';' and following ~= '--'
                and following ~= 'end' and following ~= 'else' and following ~= 'elseif' and following ~= 'until' then
                    child, finish = expressionList(nil, finish)
                end
                statement = add('return', start, finish)
                ast.first[statement] = child
                returned = true
            elseif token == 'do' then
                tokens:next()
                local finish = start + #token
                statement = add('do', start, finish)
                closeBlock(statement, start, block(statement, true) or finish, 'end')
            elseif token == 'if' then
                statement = branchStatement(start)
            elseif token == 'while' or token == 'repeat' then
                statement = loopStatement(token, start)
            elseif token == 'for' then
                statement = forStatement(start)
            elseif token == 'goto' and (gotoKeyword or select(2, tokens:peek(1)) == 'Word')
            or token == '::' or token == 'break' then
                statement = jumpStatement(token, start)
            elseif token == 'continue' and nonstandard.continue then
                tokens:next()
                statement = add('continue', start, start + #token)
            elseif token == '(' or kind == 'Word' and not isReserved(token) then
                statement = expression()
                local following, _, position = peek()
                if statement and (following == ',' or assignmentOperator(following, position)) then
                    statement = assignment(statement)
                elseif not statement or ast.kind[statement] ~= 'call' and ast.kind[statement] ~= 'safe-call' then
                    report('unsupported-statement', token, start)
                    recover(stop)
                    goto continue
                end
            else
                report('unsupported-statement', token, start)
                tokens:next()
                recover(stop)
                goto continue
            end

            if previous then
                ast.next[previous] = statement
            else
                ast.first[parent] = statement
            end
            previous = statement
            if not isComment then
                previousStatement = statement
            end
            ::continue::
        end
        if previous then
            local _, finish = guide.getRange(ast, previous)
            return finish
        end
    end
    if termOnly then
        ast.first[ast.root] = term()
    else
        if text:sub(1, 1) == '#' then
            local finish = (text:find('[\r\n]') or #text + 1) - 1
            ast.comments[#ast.comments+1] = add('comment', 0, finish, 'shebang')
            tokens:fastForward(finish)
        end
        block(ast.root)
    end
    return ast
end

return { parse = parse }
