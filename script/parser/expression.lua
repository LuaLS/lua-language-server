local guide = require 'parser.guide'

local binaryLevel = {
    ['or'] = 1, ['||'] = 1, ['??'] = 1,
    ['and'] = 2, ['&&'] = 2,
    ['<='] = 3, ['>='] = 3, ['<'] = 3, ['>'] = 3, ['~='] = 3, ['=='] = 3, ['!='] = 3,
    ['|'] = 4, ['~'] = 5, ['&'] = 6, ['<<'] = 7, ['>>'] = 7, ['~>>'] = 7,
    ['..'] = 8, ['+'] = 9, ['-'] = 9,
    ['*'] = 10, ['//'] = 10, ['/'] = 10, ['%'] = 10,
    ['^'] = 12,
}
local unaryLevel = 11
local unary = { ['not'] = true, ['#'] = true, ['~'] = true, ['-'] = true, ['!'] = true }
local aliases = { ['||'] = true, ['&&'] = true, ['!='] = true, ['!'] = true }
local rightAssociative = { ['..'] = true, ['^'] = true }

---@alias LuaParser.SnapshotPeek fun(): ...[string, Lexer.Type, integer] | ...[nil, nil, nil]

---@class LuaParser.SnapshotExpressionContext
---@field text string
---@field ast LuaParser.Ast
---@field lexer Lexer
---@field tokens Lexer.Result
---@field minor integer
---@field jit? boolean
---@field nonstandard table<string, boolean>
---@field peek LuaParser.SnapshotPeek
---@field expressionPeek LuaParser.SnapshotPeek
---@field add fun(kind: string, start: integer, finish: integer, data?: string|number|boolean): integer
---@field report fun(code: string, token?: string, start?: integer)
---@field requireVersion fun(minimum: integer, token: string, start: integer)
---@field isReserved fun(token?: string): boolean?
---@field parseComment fun(start: integer, token: string): integer?
---@field attachTrailingAsync fun(annotation: integer, start: integer)
---@field parseInlineAnnotation fun(payload: string, offset: integer, start: integer, finish: integer): integer?
---@field assignmentOperator fun(token?: string, position?: integer, statement?: boolean): (string?, integer?)
---@field shortFunction fun(start: integer, token: string): integer
---@field functionBody fun(start: integer, finish: integer): integer
---@field allowsVarargs fun(): boolean

---@class LuaParser.SnapshotExpressions
---@field parse fun(minimum?: integer, noMethod?: boolean, statement?: boolean): integer? # 解析完整表达式。
---@field list fun(previous?: integer, finish: integer, mode?: 'assignment'): (integer?, integer, integer?) # 解析表达式列表，返回恢复出的下一条赋值目标。
---@field fieldAccess fun(base: integer, token: string, position: integer, start: integer, safe?: boolean): integer # 解析字段或方法访问。
---@field term fun(noMethod?: boolean, castTarget?: boolean): integer? # 仅解析一个表达式项及其后缀。
---@field uniqueFunctionArgument fun(callee: integer): integer? # 查找唯一的直接函数字面量参数。

--- 为当前快照创建共用游标的表达式解析器。
---@param context LuaParser.SnapshotExpressionContext
---@return LuaParser.SnapshotExpressions
local function create(context)
    local text, ast, tokens = context.text, context.ast, context.tokens
    local lexer = context.lexer
    local minor, nonstandard = context.minor, context.nonstandard
    local peek, expressionPeek = context.peek, context.expressionPeek
    local add, report = context.add, context.report
    local requireVersion, isReserved = context.requireVersion, context.isReserved

    ---@param callee integer
    ---@return integer?
    local function uniqueFunctionArgument(callee)
        local argument = ast.next[callee]
        local functionNode
        while argument do
            if ast.kind[argument] == 'function' then
                if functionNode then
                    return nil
                end
                functionNode = argument
            end
            argument = ast.next[argument]
        end
        return functionNode
    end

    ---@param start integer
    ---@return integer?
    local function numberLiteral(start)
        local kind, value, finish, suffix = lexer:scanNumber(text, tokens, start, context.jit, report, nonstandard.number_underscore)
        if not kind or not finish then
            return nil
        end
        local nodeId = add(kind, start, finish, value)
        ast.numberSuffixes[nodeId] = suffix
        return nodeId
    end

    ---@param token? string
    ---@param start? integer
    ---@return integer?
    local function stringLiteral(token, start)
        if not token or not start then
            return nil
        end
        local value, finish = lexer:scanString(text, tokens, token, start, minor, nonstandard, report)
        if not finish then
            return nil
        end
        return add('string', start, finish, value)
    end

    ---@type fun(minimum?: integer, noMethod?: boolean, statement?: boolean): integer?
    local expression

    ---@param start integer
    ---@return integer
    local function tableConstructor(start)
        tokens:next()
        local finish = start + 1
        local first, previous
        local annotations
        local pendingAsync
        local pendingGroup
        local pendingAnnotations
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
            ---@cast position -nil
            if token == ',' or token == ';' then
                if separated then
                    report('expected-expression', token, position)
                end
                tokens:next()
                separated = true
                finish = position + 1
                goto continue
            end
            if token == '--' or token == '/*' or (token == '//' and nonstandard['//']) then
                local annotation = context.parseComment(position, token)
                if annotation then
                    context.attachTrailingAsync(annotation, position)
                    annotations = annotations or {}
                    annotations[#annotations+1] = annotation
                    local trailing = ast.trailingAnnotations[annotation] ~= nil
                    if previous then
                        local _, previousFinish = guide.getRange(ast, previous)
                        trailing = trailing
                               or tokens:rowcol(previousFinish) == tokens:rowcol(position)
                    end
                    if not trailing then
                        local group = ast.annotationGroups[annotation]
                        if group ~= pendingGroup then
                            pendingGroup = group
                            pendingAsync = nil
                            pendingAnnotations = nil
                        end
                        pendingAnnotations = pendingAnnotations or {}
                        local previousAnnotation = pendingAnnotations[#pendingAnnotations]
                        if previousAnnotation then
                            ast.next[previousAnnotation] = annotation
                        end
                        pendingAnnotations[#pendingAnnotations+1] = annotation
                        if ast.kind[annotation] == 'cat-async' then
                            pendingAsync = annotation
                        end
                    end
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
                local closing, _, closeStart = peek()
                if closing == ']' then
                    tokens:next()
                    keyFinish = closeStart + 1
                else
                    report('expected-close-bracket', closing, closeStart)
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
            local equalFinish
            if fieldKind ~= 'table-item' then
                local equal, _, equalStart = peek()
                if equal == '=' then
                    tokens:next()
                    equalFinish = equalStart + 1
                else
                    report('expected-equals', equal, equalStart)
                end
            end

            local value = expression()
            if value then
                local _, valueFinish = guide.getRange(ast, value)
                finish = valueFinish
                if pendingAsync then
                    local functionNode = value
                    while functionNode do
                        local functionKind = ast.kind[functionNode]
                        if functionKind ~= 'paren' then
                            if functionKind == 'function' then
                                ast.asyncFunctions[functionNode] = pendingAsync
                            end
                            break
                        end
                        functionNode = ast.first[functionNode]
                    end
                end
            elseif equalFinish and (fieldKind == 'table-name' or key) then
                finish = equalFinish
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
            ast.tableFieldAnnotations[field] = pendingAnnotations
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
            pendingAsync = nil
            pendingGroup = nil
            pendingAnnotations = nil
            ::continue::
        end
        local constructor = add('table', start, finish)
        ast.first[constructor] = first
        ast.tableAnnotations[constructor] = annotations
        return constructor
    end

    ---@return integer?
    local function primary()
        local token, kind, start = peek()
        if not token then
            report('expected-expression', token, start)
            return nil
        end
        ---@cast start -nil
        local valueKind, value
        if kind == 'Num' or (token == '.' and select(2, tokens:peek(1)) == 'Num') then
            return numberLiteral(start)
        elseif token == 'true' or token == 'false' then
            valueKind, value = 'boolean', token == 'true'
        elseif token == 'nil' then
            valueKind = 'nil'
        elseif token == '...' then
            if not context.allowsVarargs() then
                report('varargs-outside-function', token, start)
            end
            valueKind = 'varargs'
        elseif token == 'function' then
            tokens:next()
            return context.functionBody(start, start + #token)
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
        elseif (token == '|' or token == '||') and (nonstandard['->'] or nonstandard['|lambda|']) then
            return context.shortFunction(start, token)
        elseif kind == 'Word' and not isReserved(token) then
            if nonstandard['->'] and tokens:peek(1) == '->' then
                return context.shortFunction(start, token)
            end
            tokens:next()
            return add('read', start, start + #token, token)
        else
            report('expected-expression', token, start)
            return nil
        end
        tokens:next()
        return add(valueKind, start, start + #token, value)
    end

    ---@param previous? integer
    ---@param finish integer
    ---@param mode? 'call'|'assignment'
    ---@return integer? first
    ---@return integer finish
    ---@return integer? nextTarget
    local function expressionList(previous, finish, mode)
        local first, beforeComma
        local pendingAsync
        local signature, annotationGroup, annotationRow
        while true do
            ::continue::
            local token, kind, position = expressionPeek()
            if token == '--' or token == '/*' or (token == '//' and nonstandard['//']) then
                local annotation
                if type(position) == 'number' then
                    annotation = context.parseComment(position, token)
                    if annotation then
                        context.attachTrailingAsync(annotation, position)
                    end
                end
                if annotation then
                    if not ast.trailingAnnotations[annotation] and ast.kind[annotation] == 'cat-async' then
                        pendingAsync = annotation
                    end
                    if  mode == 'call' and position and not ast.trailingAnnotations[annotation]
                    and tokens:rowcol(position) > tokens:rowcol(finish) then
                        local group = ast.annotationGroups[annotation]
                        if group ~= annotationGroup then
                            annotationGroup = group
                            signature = nil
                        end
                        local tag = ast.kind[annotation]
                        if tag == 'cat-return' or tag == 'cat-param' or tag == 'cat-generic' or tag == 'cat-vararg' then
                            signature = signature or {}
                            signature[#signature+1] = annotation
                        end
                        local _, annotationFinish = guide.getRange(ast, annotation)
                        annotationRow = tokens:rowcol(annotationFinish)
                    end
                end
                goto continue
            end
            local item = expression()
            if not item then
                return first, finish
            end
            if mode == 'assignment' and beforeComma and position and tokens:peek() == '='
            and tokens:rowcol(position) > tokens:rowcol(finish - 1) then
                local target = ast.kind[item]
                if target == 'read' or target == 'field' or target == 'safe-field' then
                    report('unexpected-comma', ',', finish - 1)
                    return first, beforeComma, item
                end
            end
            if  signature and ast.kind[item] == 'function' and position and annotationRow
            and tokens:rowcol(position) == annotationRow + 1 then
                for index, annotation in ipairs(signature) do
                    if index > 1 then ast.next[signature[index-1]] = annotation end
                    if ast.kind[annotation] == 'cat-return' and not ast.argumentReturns[item] then
                        ast.argumentReturns[item] = annotation
                    end
                end
                ast.argumentSignatures = ast.argumentSignatures or {}
                ast.argumentSignatures[item] = signature[1]
            end
            signature, annotationGroup, annotationRow = nil, nil, nil
            if pendingAsync then
                local functionNode = item
                while functionNode do
                    local functionKind = ast.kind[functionNode]
                    if functionKind ~= 'paren' then
                        if functionKind == 'function' then
                            ast.asyncFunctions[functionNode] = pendingAsync
                        end
                        break
                    end
                    functionNode = ast.first[functionNode]
                end
                pendingAsync = nil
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
            beforeComma = finish
            finish = separatorStart + 1
        end
    end

    ---@param base integer
    ---@param token string
    ---@param position integer
    ---@param start integer
    ---@param safe? boolean
    ---@return integer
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
            if  kind == 'Word'
            and nameStart
            and (not keyword or tokens:rowcol(nameStart) == tokens:rowcol(position)) then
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

    ---@param value integer
    ---@param start integer
    ---@param position integer
    ---@return integer?
    local function inlineCast(value, start, position)
        local equals, payloadStart = text:match('^%[(=*)%[%s*@()as[%s]+', position + 3)
        if not payloadStart then
            return nil
        end
        local closingStart, closingFinish = text:find(']' .. equals .. ']', payloadStart, true)
        local finish = closingFinish or #text
        if not closingStart then
            report('unfinished-comment', nil, #text)
        end
        local payload = text:sub(payloadStart, closingStart and closingStart - 1 or finish)
        local annotation = context.parseInlineAnnotation(payload, payloadStart - 1, position, finish)
        local nodeId = add('annotated-expression', start, finish)
        ast.first[nodeId] = value
        ast.next[value] = annotation
        return nodeId
    end

    ---@param position integer
    ---@return boolean
    local function annotationBeforeFieldSuffix(position)
        local cursor = position + 1
        while text:find('^%-%-%-[ \t]*@', cursor) do
            local _, finish = text:find('^[^\r\n]*[\r\n]+[ \t\v\f]*', cursor)
            if not finish then
                return false
            end
            local following = finish + 1
            if text:find('^%.%s*[%a_\128-\255]', following)
            or text:find('^:%s*[%a_\128-\255]', following) then
                return true
            end
            cursor = following
        end
        return false
    end

    ---@param position integer
    ---@return string? token
    ---@return integer? start
    local function safeSuffix(position)
        local following, _, at = tokens:peek(1)
        if at ~= position + 1 then return end
        if following == '.' then
            local token, _, start = tokens:peek(2)
            local symbol = '?.'
            if token == '[' and not text:find('^%[=*%[', start + 1) then
                symbol = '?.['
            elseif token == '(' or token == '{' or token == '"' or token == "'" or token == '[' then
                symbol = '?.('
            elseif token == ':' then
                symbol = '?.:'
            else
                token, start = following, at
            end
            if not nonstandard[symbol] then
                report('nonstandard-symbol', symbol, position)
            end
            tokens:next(token == '.' and 1 or 2)
            return token, start
        end
        if following == ':' or following == '[' or following == '(' then
            local symbol = '?' .. following
            if not nonstandard[symbol] then
                if nonstandard.ternary then return end
                report('nonstandard-symbol', symbol, position)
            end
            tokens:next()
            return following, at
        end
    end

    ---@param callee integer
    ---@param allowsSuffix boolean
    ---@param noMethod? boolean
    ---@param castTarget? boolean
    ---@return integer
    local function suffixes(callee, allowsSuffix, noMethod, castTarget)
        local start = guide.getRange(ast, callee)
        local pendingAsync
        while true do
            local token, _, position = expressionPeek()
            local finish
            local safe = false
            if allowsSuffix and token == '?' and position then
                local following, at = safeSuffix(position)
                if following and at then
                    token, position, safe = following, at, true
                end
            end
            if noMethod and token == ':' and not safe then
                return callee
            end
            local method = ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method'
            if token == '--' then
                ---@cast position -nil
                local annotated = inlineCast(callee, start, position)
                if not annotated then
                    if allowsSuffix and not method and annotationBeforeFieldSuffix(position) then
                        local annotation = context.parseComment(position, token)
                        if ast.kind[annotation] == 'cat-async' then
                            pendingAsync = annotation
                        end
                        goto continue
                    end
                    return callee
                end
                callee = annotated
                goto continue
            elseif not allowsSuffix then
                return callee
            elseif not method and position
            and    (token == '.' or token == ':'
                 or (token == '[' and not text:find('^%[=*%[', position + 1))) then
                ---@cast position -nil
                callee = fieldAccess(callee, token, position, start, safe)
                pendingAsync = token == ':' and pendingAsync or nil
                goto continue
            elseif token == '(' and position then
                tokens:next()
                finish = position + 1
                if expressionPeek() ~= ')' then
                    local _, argumentsFinish = expressionList(callee, finish, 'call')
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
                local argument
                if castTarget and not method and (token == '{' or token == '"' or token == "'")
                and position and text:find('^%s', position) then
                    return callee
                end
                if token == '{' then
                    ---@cast position -nil
                    argument = tableConstructor(position)
                else
                    argument = stringLiteral(token, position)
                end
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
                ---@cast position -nil
                local _, calleeFinish = guide.getRange(ast, callee)
                if tokens:rowcol(calleeFinish) ~= tokens:rowcol(position) then
                    report('ambiguous-call', text:sub(position + 1, finish), position)
                end
            end
            local call = add(safe and 'safe-call' or 'call', start, finish)
            ast.first[call] = callee
            if pendingAsync then
                local functionNode = uniqueFunctionArgument(callee)
                if functionNode then
                    ast.asyncFunctions[functionNode] = pendingAsync
                end
                pendingAsync = nil
            end
            callee = call
            ::continue::
        end
    end

    ---@param noMethod? boolean
    ---@param castTarget? boolean
    ---@return integer?
    local function term(noMethod, castTarget)
        local value = primary()
        if value then
            return suffixes(value, ast.kind[value] == 'read' or ast.kind[value] == 'paren', noMethod, castTarget)
        end
    end

    ---@param position integer
    ---@return integer?
    local function castContinuationLevel(position)
        local cursor = position + 1
        if not text:find('^%-%-%-[ \t]*@cast[ \t]', cursor) then
            return nil
        end
        while text:find('^%-%-', cursor) do
            if text:find('^%-%-%[=*%[', cursor)
            or text:find('^%-%-%-[ \t]*@', cursor) and not text:find('^%-%-%-[ \t]*@cast[ \t]', cursor) then
                return nil
            end
            local _, finish = text:find('^[^\r\n]*[\r\n]%s*', cursor)
            if not finish then
                return nil
            end
            cursor = finish + 1
        end
        local operator = text:match('^([%w_\128-\255]+)', cursor)
        if operator == 'and' or operator == 'or' then
            return binaryLevel[operator]
        end
        return nil
    end

    ---@param condition integer
    ---@param start integer
    ---@param noMethod? boolean
    ---@return integer
    local function ternary(condition, start, noMethod)
        tokens:next()
        local yes = expression(nil, true)
        local separator, _, position = expressionPeek()
        if separator ~= ':' then
            report('expected-colon', separator, position)
            return condition
        end
        tokens:next()
        local no = expression(nil, noMethod)
        if not yes or not no then return condition end
        local _, finish = guide.getRange(ast, no)
        local node = add('ternary', start, finish)
        ast.first[node] = condition
        ast.next[condition] = yes
        ast.next[yes] = no
        return node
    end

    ---@param node integer
    ---@param previous integer
    local function markIncomplete(node, previous)
        for index = #ast.errors, previous + 1, -1 do
            local issue = ast.errors[index]
            if not issue.annotation and (issue.code:sub(1, 9) == 'expected-' or issue.code:sub(1, 11) == 'unfinished-') then
                ast.incompleteOperations = ast.incompleteOperations or {}
                ast.incompleteOperations[node] = true
                return
            end
        end
    end

    function expression(minimum, noMethod, statement)
        local token, _, start = expressionPeek()
        local previous = #ast.errors
        local left
        if token and unary[token] then
            ---@cast start -nil
            tokens:next()
            if aliases[token] and not nonstandard[token] then
                report('nonstandard-symbol', token, start)
            elseif token == '~' and not context.jit then
                requireVersion(3, token, start)
            end
            local operand = expression(unaryLevel, noMethod)
            local finish = start + #token
            if operand then
                local _, operandFinish = guide.getRange(ast, operand)
                finish = operandFinish
            end
            left = add('unary', start, finish, token)
            ast.first[left] = operand
            if #ast.errors > previous and (token == 'not' or token == '!') then
                markIncomplete(left, previous)
            end
        else
            left = term(noMethod)
            if not left then
                return nil
            end
        end
        local leftStart, leftFinish = guide.getRange(ast, left)
        while true do
            local operator, _, operatorStart = expressionPeek()
            local firstCast, lastCast
            if operator == '--' and operatorStart then
                local continuationLevel = castContinuationLevel(operatorStart)
                if continuationLevel and continuationLevel >= (minimum or 1) then
                    repeat
                        local annotation = context.parseComment(operatorStart, operator)
                        if annotation then
                            if lastCast then
                                ast.next[lastCast] = annotation
                            else
                                firstCast = annotation
                            end
                            lastCast = annotation
                        end
                        operator, _, operatorStart = expressionPeek()
                    until operator ~= '--' or not operatorStart
                end
            end
            if operator == '?' and not minimum and nonstandard.ternary then
                return ternary(left, leftStart, noMethod)
            end
            if context.assignmentOperator(operator, operatorStart, statement) then
                return left
            end
            local shift = false
            if operatorStart and (operator == '<' or operator == '>') then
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
            ---@cast operator -nil
            ---@cast operatorStart -nil
            tokens:next()
            if shift then
                tokens:next()
            end
            if  (operator == '//' and not nonstandard.floor_division)
            or  (level >= 4 and level <= 7 and not context.jit and operator ~= '~>>') then
                requireVersion(3, operator, operatorStart)
            end
            if (aliases[operator] or operator == '??' or operator == '~>>') and not nonstandard[operator] then
                report('nonstandard-symbol', operator, operatorStart)
            end
            local right = expression(rightAssociative[operator] and level or level + 1, noMethod)
            local finish = operatorStart + #operator
            if right then
                local _, rightFinish = guide.getRange(ast, right)
                finish = rightFinish
            end
            local binary = add('binary', leftStart, math.max(leftFinish, finish), operator)
            ast.first[binary] = left
            ast.next[left] = right
            if level == 3 and #ast.errors > previous then markIncomplete(binary, previous) end
            if right and firstCast then
                ast.next[right] = firstCast
            end
            left, leftFinish = binary, finish
            if not right then
                return left
            end
        end
    end

    return {
        parse                  = expression,
        list                   = expressionList,
        fieldAccess            = fieldAccess,
        term                   = term,
        uniqueFunctionArgument = uniqueFunctionArgument,
    }
end

return create
