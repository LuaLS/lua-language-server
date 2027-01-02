local guide             = require 'parser.guide'
local cats              = require 'parser.cats'
local annotationTags    = require 'parser.annotation-tags'
local metaprogram       = require 'parser.metaprogram'
local lexer             = require 'parser.lexer'.new()
local createExpressions = require 'parser.expression'
local unpackFields      = require 'parser.unpack'

local reserved = {
    ['and'] = true, ['break'] = true, ['do'] = true, ['else'] = true, ['elseif'] = true,
    ['end'] = true, ['false'] = true, ['for'] = true, ['function'] = true, ['goto'] = true,
    ['if'] = true, ['in'] = true, ['local'] = true, ['nil'] = true, ['not'] = true,
    ['or'] = true, ['repeat'] = true, ['return'] = true, ['then'] = true, ['true'] = true,
    ['until'] = true, ['while'] = true,
}

local compound = {
    ['+='] = true, ['-='] = true, ['*='] = true, ['/='] = true, ['//='] = true,
    ['%='] = true, ['^='] = true, ['&='] = true, ['|='] = true, ['..='] = true, ['~>>='] = true,
}
local jitSymbols = {
    '+=', '-=', '*=', '/=', '//=', '%=', '^=', '|=', '&=', '<<=', '>>=', '~>>=', '..=', '~=',
    '||', '&&', '!', '!=', 'continue', '?.', '?.:', '?.(', '?.[', '??', 'ternary', '~>>',
    'const', '->', 'number_underscore', 'line_directive',
}
local identifiers = { name = true, read = true, param = true, ['field-name'] = true, ['label-name'] = true }
local blockEnd = { ['end'] = true, ['elseif'] = true, ['else'] = true, ['until'] = true }

---@class LuaParser.Ast
---@field root integer
---@field version string
---@field jit? boolean
---@field optionalChainFalsy? boolean
---@field binary? boolean
---@field hasLineDirectives? true
---@field environment? integer
---@field unpackings? table<integer, LuaParser.Unpacking>
---@field kind string[]
---@field first table<integer, integer?>
---@field next table<integer, integer?>
---@field data table<integer, any>
---@field errors { code: string, start: integer, finish: integer, annotation?: true, related?: { start: integer, finish: integer } }[]
---@field positions integer[]
---@field numberSuffixes table<integer, string?>
---@field numberSpellings? table<integer, string>
---@field incompleteTypeArguments? table<integer, true> # 缺少右尖括号的类型实参列表
---@field incompleteOperations? table<integer, true> # 操作数存在语法缺口的布尔运算
---@field comments integer[]
---@field metaBlocks? LuaParser.MetaBlock[]
---@field customHeaders? table<integer, string>
---@field customOffsets? table<integer, table<string, integer>>
---@field customLines? table<integer, integer>
---@field candidateMarkers? table<integer, '>'|'+'>
---@field variadicElements? table<integer, true> # 内联函数通过冒号指定的单项变参类型
---@field annotationComments table<integer, integer?>
---@field annotationGroups table<integer, integer?>
---@field detachedStatements? table<integer, true> # 与前置注解之间有空行的语句
---@field trailingAnnotations table<integer, integer?>
---@field nameAnnotations? table<integer, integer> # 声明名后紧跟的长注释类型
---@field tableAnnotations table<integer, integer[]?>
---@field tableFieldAnnotations table<integer, integer[]?>
---@field argumentReturns table<integer, integer?>
---@field argumentSignatures? table<integer, integer>
---@field asyncFunctions table<integer, integer?>
---@field customSections table<integer, table<string, string?>?>

---@class (shape) LuaParser.CompileOptions
---@field version? string
---@field jit? boolean
---@field optionalChainFalsy? boolean
---@field binary? boolean
---@field environment? string
---@field enableLuaJITExtensions? boolean
---@field unicodeName? boolean
---@field nonestandardSymbols? string[]
---@field nonstandardSymbols? string[]

--- 将 Lua 源码解析成带位置和语法错误的 AST 快照。
---@param text string
---@param options? LuaParser.CompileOptions
---@param termOnly? boolean|'cast' # 只解析一个表达式项，cast 模式保留后面的类型
---@param destination? LuaParser.Ast
---@return LuaParser.Ast
local function parse(text, options, termOnly, destination)
    local version = options?.version or 'Lua 5.5'
    local minor = math.tointeger(version:match('^Lua 5%.(%d+)$')) or 4
    local gotoKeyword = minor >= 2
    ---@param token? string
    ---@return boolean?
    local function isReserved(token)
        return reserved[token] and (token ~= 'goto' or gotoKeyword)
    end
    ---@type table<string, boolean>
    local nonstandard = {}
    if options?.jit and options?.enableLuaJITExtensions then
        for _, symbol in ipairs(jitSymbols) do
            nonstandard[symbol] = true
        end
    end
    for _, symbol in ipairs(options?.nonstandardSymbols or options?.nonestandardSymbols or {}) do
        nonstandard[symbol] = true
    end
    local tokens = lexer:parse(text)
    ---@type LuaParser.Ast
    local ast = destination or {
        root = 1,
        version = version,
        jit = options?.jit,
        binary = options?.binary,
        optionalChainFalsy = options?.optionalChainFalsy,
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
        tableFieldAnnotations = {},
        argumentReturns = {},
        asyncFunctions = {},
        customSections = {},
    }
    if not destination then
        guide.setRange(ast, ast.root, 0, #text)
    end

    ---@param code string
    ---@param token? string
    ---@param start? integer
    ---@param related? { start: integer, finish: integer }
    ---@param annotation? true
    local function report(code, token, start, related, annotation)
        start = start or #text
        ast.errors[#ast.errors+1] = {
            code = code,
            start = start,
            finish = start + (token and #token or 0),
            related = related,
            annotation = annotation,
        }
    end

    ---@return ...[string, Lexer.Type, integer] | ...[nil, nil, nil]
    local function peek()
        local token, kind, start = tokens:peek()
        while true do
            while kind == 'NL' do
                token, kind, start = tokens:next()
            end
            if token ~= '#' or not nonstandard.line_directive or not start then
                return token, kind, start
            end
            local finish = lexer:scanLineDirective(text, start, report)
            if not finish then
                return token, kind, start
            end
            ast.hasLineDirectives = true
            tokens:fastForward(finish)
            token, kind, start = tokens:peek()
        end
    end

    local function reportAnnotation(code, token, start)
        report(code, token, start, nil, true)
    end

    ---@param minimum integer
    ---@param token string
    ---@param start integer
    local function requireVersion(minimum, token, start)
        if minor < minimum then
            report('unsupported-version-symbol', token, start)
        end
    end

    ---@param stopAtBlockEnd? boolean
    local function recover(stopAtBlockEnd)
        while true do
            local token, kind = tokens:peek()
            if  not token
            or  (stopAtBlockEnd and blockEnd[token])
            or  kind == 'NL'
            or  token == ';' or token == 'local' or token == 'return' or token == 'do' then
                return
            end
            tokens:next()
        end
    end

    ---@param kind string
    ---@param start integer
    ---@param finish integer
    ---@param data? string|number|boolean
    ---@return integer
    local function add(kind, start, finish, data)
        if identifiers[kind] and not options?.unicodeName then
            ---@cast data string
            if data:find('[\128-\255]') then
                report('unicode-name', data, start)
            end
        end
        local id = #ast.kind + 1
        ast.kind[id] = kind
        guide.setRange(ast, id, start, finish)
        ast.data[id] = data
        return id
    end

    ---@param source string
    ---@param offset integer
    ---@return integer?
    local function castTarget(source, offset)
        local fragment = parse(source, options, 'cast')
        for _, problem in ipairs(fragment.errors) do
            ast.errors[#ast.errors+1] = {
                code   = problem.code,
                start  = offset + problem.start,
                finish = offset + problem.finish,
                annotation = true,
            }
        end
        local target = fragment.first[fragment.root]
        if not target then
            return nil
        end
        local base = #ast.kind - 1
        for nodeId = 2, #fragment.kind do
            local copiedId = base + nodeId
            local start, finish = guide.getRange(fragment, nodeId)
            ast.kind[copiedId] = fragment.kind[nodeId]
            ast.data[copiedId] = fragment.data[nodeId]
            local first, following = fragment.first[nodeId], fragment.next[nodeId]
            ast.first[copiedId] = first and base + first
            ast.next[copiedId] = following and base + following
            guide.setRange(ast, copiedId, offset + start, offset + finish)
        end
        return base + target
    end

    local commentGroup
    local previousCommentFinish
    ---@param kind string
    ---@param start integer
    ---@param finish integer
    ---@return integer commentId
    ---@return integer group
    local function recordComment(kind, start, finish)
        local commentId = add('comment', start, finish, kind)
        ast.comments[#ast.comments+1] = commentId
        local currentRow = tokens:rowcol(start)
        if  not previousCommentFinish
        or  currentRow > tokens:rowcol(previousCommentFinish) + 1
        or  text:match('^[ \t\v\f\r\n]*()', previousCommentFinish + 1) ~= start + 1 then
            commentGroup = commentId
        end
        previousCommentFinish = finish
        return commentId, commentGroup or commentId
    end

    ---@param annotation? integer
    ---@param commentId? integer
    ---@param group? integer
    ---@return integer?
    local function relateAnnotation(annotation, commentId, group)
        if annotation then
            ast.annotationComments[annotation] = commentId
            ast.annotationGroups[annotation] = group
        end
        return annotation
    end

    ---@param start integer
    ---@param token string
    ---@return integer? annotation
    local function parseComment(start, token)
        local kind, annotationStart, annotationFinish, commentId, group =
            lexer:scanComment(text, tokens, start, token, nonstandard, report, recordComment)
        if not annotationStart or not annotationFinish then
            return nil
        end
        if kind == 'block' then
            if destination then
                return relateAnnotation(add('cat-block', annotationStart, annotationFinish), commentId, group)
            end
            local payload = text:sub(annotationStart + 1, annotationFinish)
            local start, header, bodyStart = payload:match('^[ \t]*()(alias[ \t]+[%a_\128-\255][^\r\n]*)()')
            if not header then
                local attributes
                start, header, attributes, bodyStart = payload:match('^[ \t]*()(alias[ \t]*%(([%a_, \t]+)%)[ \t]+[^\r\n]*)()')
                if attributes then
                    -- 未支持的 Custom 声明仍按普通注释块保留。
                    for attribute in attributes:gmatch('[%a_]+') do
                        if attribute ~= 'local' and attribute ~= 'transparent' then
                            header = nil
                            break
                        end
                    end
                end
            end
            if start and header and bodyStart then
                local errorCount = #ast.errors
                local annotation = cats.parse(header, annotationStart + start - 1, ast, add, reportAnnotation, minor,
                    castTarget, payload:sub(bodyStart))
                if annotation and #ast.errors > errorCount then
                    ast.kind[annotation] = 'cat-block'
                end
                return relateAnnotation(annotation, commentId, group)
            end
            local block = metaprogram.parse(payload, annotationStart)
            if block then
                local previous = ast.metaBlocks and ast.metaBlocks[#ast.metaBlocks]
                local line = previous?.bodyLine or 1
                local at = previous?.bodyStart or 0
                for _ in text:sub(at + 1, block.bodyStart):gmatch('\n') do line = line + 1 end
                block.bodyLine = line
                ast.metaBlocks = ast.metaBlocks or {}
                ast.metaBlocks[#ast.metaBlocks+1] = block
            end
            return relateAnnotation(add('cat-block', annotationStart, annotationFinish), commentId, group)
        end
        local payload = text:sub(annotationStart + 1, annotationFinish)
        if kind == 'line' then
            payload = payload:gsub('([\r\n][ \t]*)%-%-%-', '%1   ')
        end
        local annotation = cats.parse(payload, annotationStart, ast, add, reportAnnotation, minor, castTarget)
        return relateAnnotation(annotation, commentId, group)
    end

    ---@return ...[string, Lexer.Type, integer] | ...[nil, nil, nil]
    local function expressionPeek()
        local token, kind, start = peek()
        while token == '--' or token == '/*' or (token == '//' and nonstandard['//']) do
            ---@cast start -nil
            if  token == '--'
            and (text:find('^%-[ \t]*@', start + 3) and not text:find('^%-[ \t]*@diagnostic%f[%W]', start + 3)
              or text:find('^%[=*%[%s*@as[%s]', start + 3)
              or text:find('^%[=*%[@@@', start + 3)
              or annotationTags.long(text, start)) then
                break
            end
            parseComment(start, token)
            token, kind, start = peek()
        end
        return token, kind, start
    end

    ---@param payload string
    ---@param offset integer
    ---@param start integer
    ---@param finish integer
    ---@return integer?
    local function parseInlineAnnotation(payload, offset, start, finish)
        local annotation = cats.parse(payload, offset, ast, add, reportAnnotation, minor, castTarget)
        tokens:fastForward(finish)
        local commentId, group = recordComment('long', start, finish)
        return relateAnnotation(annotation, commentId, group)
    end

    ---@type LuaParser.SnapshotExpressions
    local expressions
    local inLoop = false
    local allowsVarargs = true

    ---@param token? string
    ---@param position? integer
    ---@param statement? boolean
    ---@return string? operator
    ---@return integer? tokenCount
    local function assignmentOperator(token, position, statement)
        if token and (token == '=' or compound[token] or statement and token == '~=' and nonstandard[token]) then
            return token, 1
        end
        if token == '<' or token == '>' then
            local following, _, followingStart = tokens:peek(1)
            if following and position and following == token .. '=' and followingStart == position + 1 then
                return token .. following, 2
            end
        end
        return nil
    end

    ---@param first? integer
    ---@param last? integer
    ---@param position integer
    ---@return integer
    ---@return LuaParser.Unpacking?
    local function unpackValues(first, last, position)
        if not nonstandard['in'] then
            report('nonstandard-symbol', 'in', position)
        end
        tokens:next()
        local token, kind, at = expressionPeek()
        if token ~= '(' and (kind ~= 'Word' or isReserved(token)) then
            report('expected-expression', token, at)
            return position + 2
        end
        local source = expressions.term()
        if not source then return position + 2 end
        local _, finish = guide.getRange(ast, source)
        return finish, unpackFields(ast, add, first, last, source, position, function (node)
            local left, right = guide.getRange(ast, node)
            report('invalid-assignment-target', text:sub(left + 1, right), left)
        end)
    end

    ---@param first integer
    ---@return integer
    ---@return integer? nextTarget
    local function assignment(first)
        local start, finish = guide.getRange(ast, first)
        local target = first
        local count = 0
        while true do
            count = count + 1
            local kind = ast.kind[target]
            if kind ~= 'read' and kind ~= 'field' and kind ~= 'safe-field' then
                local targetStart, targetFinish = guide.getRange(ast, target)
                report('invalid-assignment-target', text:sub(targetStart + 1, targetFinish), targetStart)
            end
            local separator, _, separatorStart = peek()
            if separator ~= ',' then
                break
            end
            tokens:next()
            finish = separatorStart + 1
            local nextTarget = expressions.parse()
            if not nextTarget then
                break
            end
            ast.next[target] = nextTarget
            target = nextTarget
            local _, targetFinish = guide.getRange(ast, target)
            finish = targetFinish
        end
        local equal, _, equalStart = peek()
        local operator, tokenCount = assignmentOperator(equal, equalStart, true)
        local unpacking, nextTarget
        if equal == 'in' and equalStart then
            finish, unpacking = unpackValues(first, target, equalStart)
        elseif operator and equalStart then
            if operator ~= '=' and not nonstandard[operator] then
                report('nonstandard-symbol', operator, equalStart)
            end
            tokens:next(tokenCount)
            local _, valuesFinish, recovered = expressions.list(target, equalStart + #operator, 'assignment')
            finish, nextTarget = valuesFinish, recovered
        else
            report('expected-equals', equal, equalStart)
        end
        local kind = operator and operator ~= '=' and 'compound-assign' or 'assign'
        local statement = add(kind, start, finish, count)
        ast.first[statement] = first
        if unpacking then
            ast.unpackings = ast.unpackings or {}
            ast.unpackings[statement] = unpacking
        end
        if kind == 'compound-assign' and operator and equalStart then
            local marker = add('assignment-operator', equalStart, equalStart + #operator, operator)
            ast.first[statement] = marker
            ast.next[marker] = first
        end
        return statement, nextTarget
    end

    ---@type fun(parent: integer, stopAtBlockEnd?: boolean): integer?
    local block

    ---@param kind string
    ---@param start integer
    ---@param declarationKind string
    ---@return integer
    ---@return integer finish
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

    ---@param finish integer
    ---@param errorCode string
    ---@param declarationKind? string
    ---@return integer? first
    ---@return integer? last
    ---@return integer finish
    local function nameList(finish, errorCode, declarationKind)
        local first, last
        while true do
            local name, kind, start = expressionPeek()
            if kind ~= 'Word' or isReserved(name) then
                report(errorCode, name, start)
                break
            end
            ---@cast start -nil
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
                ---@cast separatorStart -nil
                local attr
                attr, finish = attribute('attribute', separatorStart, declarationKind)
                ast.first[nodeId] = attr
                separator, _, separatorStart = expressionPeek()
            end
            if  declarationKind and separator == '--' and separatorStart
            and annotationTags.long(text, separatorStart) == 'type'
            and tokens:rowcol(finish) == tokens:rowcol(separatorStart) then
                local annotation = parseComment(separatorStart, separator)
                if annotation then
                    ast.nameAnnotations = ast.nameAnnotations or {}
                    ast.nameAnnotations[nodeId] = annotation
                    finish = previousCommentFinish or finish
                end
                separator, _, separatorStart = expressionPeek()
            end
            if separator ~= ',' or not separatorStart then
                break
            end
            tokens:next()
            finish = separatorStart + 1
        end
        return first, last, finish
    end

    ---@param start integer
    ---@return integer body
    ---@return integer finish
    local function bodyBlock(start)
        local body = add('block', start, start)
        local finish = block(body, true) or start
        guide.setRange(ast, body, start, finish)
        return body, finish
    end

    ---@param start integer
    ---@return integer body
    ---@return integer finish
    local function loopBody(start)
        local outerLoop = inLoop
        inLoop = true
        local body, finish = bodyBlock(start)
        inLoop = outerLoop
        return body, finish
    end

    ---@param nodeId integer
    ---@param start integer
    ---@param finish integer
    ---@param expected string
    ---@return integer finish
    ---@return boolean closed
    local function closeBlock(nodeId, start, finish, expected)
        local closing, _, closeStart = peek()
        local closed = closing == expected
        if closed and closeStart then
            tokens:next()
            finish = closeStart + #expected
        else
            local related
            if expected == 'end' then
                local opening = text:match('^[%a]+', start + 1)
                if opening then
                    related = { start = start, finish = start + #opening }
                end
            end
            report('expected-' .. expected, closing, closeStart, related)
        end
        guide.setRange(ast, nodeId, start, finish)
        return finish, closed
    end

    local function blockSeparator(expected)
        local token, _, start = peek()
        if token ~= expected then
            report(expected == 'do' and 'expected-do' or 'expected-then', token, start)
            if token ~= 'then' and token ~= 'do' then return nil end
        end
        if not token or not start then return nil end
        tokens:next()
        return start + #token
    end

    local function branchStatement(start)
        local statement = add('if', start, start + 2)
        local previous
        local finish = start + 2
        local hasElse = false
        local keyword, _, position = peek()
        while keyword == 'if' or keyword == 'elseif' or keyword == 'else' do
            ---@cast position -nil
            if hasElse then
                report('branch-after-else', keyword, position)
            end
            tokens:next()
            finish = position + #keyword
            local condition
            if keyword == 'else' then
                hasElse = true
            else
                condition = expressions.parse()
                if condition then
                    local _, conditionFinish = guide.getRange(ast, condition)
                    finish = conditionFinish
                end
                finish = blockSeparator('then') or finish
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
            local condition = expressions.parse()
            if condition then
                local _, conditionFinish = guide.getRange(ast, condition)
                finish = conditionFinish
                ast.first[statement] = condition
            end
            local bodyStart = blockSeparator('do')
            if not bodyStart then
                closeBlock(statement, start, finish, 'end')
                return statement
            end
            local body, bodyFinish = loopBody(bodyStart)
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
                local condition = expressions.parse()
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
        if operatorStart and (operator == '=' or operator == 'in') then
            tokens:next()
            values, finish = expressions.list(last, operatorStart + #operator)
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
        local bodyStart = blockSeparator('do')
        if bodyStart then
            local body
            body, finish = loopBody(bodyStart)
            if last then
                ast.next[last] = body
            else
                ast.first[statement] = body
            end
        end
        closeBlock(statement, start, finish, 'end')
        return statement
    end

    local function jumpStatement(keyword, start)
        tokens:next()
        local finish = start + #keyword
        if keyword == 'break' or keyword == 'continue' then
            if not inLoop then
                report(keyword .. '-outside-loop', keyword, start)
            end
            return add(keyword, start, finish)
        end
        if not options?.jit then
            requireVersion(2, keyword, start)
        end
        local name, kind, nameStart = peek()
        local nameId
        if kind == 'Word' and not isReserved(name) then
            ---@cast nameStart -nil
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

    ---@param delimiter string
    ---@param allowName boolean
    ---@return ...[string, Lexer.Type, integer] | ...[nil, nil, nil]
    local function parameterPeek(delimiter, allowName)
        local token, kind, start = expressionPeek()
        if token ~= '--' then return token, kind, start end

        local restore = tokens:savePoint()
        local function skip() return 0, 0 end
        local function afterComments()
            local word, category, at = tokens:peek()
            while at do
                if category == 'NL' then
                    tokens:next()
                elseif word == '--' or word == '/*' or (word == '//' and nonstandard['//']) then
                    lexer:scanComment(text, tokens, at, word, nonstandard, skip, skip)
                else
                    break
                end
                word, category, at = tokens:peek()
            end
            return word, category
        end
        local following, category = afterComments()
        if allowName and (following == '...' or category == 'Word' and not isReserved(following)) then
            tokens:next()
            if following == '...' then
                local name, kind = tokens:peek()
                if kind == 'Word' and not isReserved(name) then
                    tokens:next()
                end
            end
            following = afterComments()
        end
        restore()
        if following == delimiter or following == ',' then
            while token == '--' and start do
                parseComment(start, token)
                token, kind, start = expressionPeek()
            end
        end
        return token, kind, start
    end

    ---@param start integer
    ---@param delimiter? string
    ---@return integer list
    ---@return integer finish
    ---@return boolean closed
    ---@return boolean hasVarargs
    local function parameters(start, delimiter)
        delimiter = delimiter or ')'
        local finish = start + 1
        local first, previous
        local hasVarargs = false
        if parameterPeek(delimiter, true) ~= delimiter then
            while true do
                local token, kind, position = parameterPeek(delimiter, true)
                local parameter
                if token == '...' then
                    ---@cast position -nil
                    tokens:next()
                    finish = position + #token
                    local name, nameKind, nameStart = tokens:peek()
                    if nameKind == 'Word' and not isReserved(name) then
                        ---@cast name -nil
                        ---@cast nameStart -nil
                        requireVersion(5, name, nameStart)
                        tokens:next()
                        finish = nameStart + #name
                        parameter = add('vararg-param', position, finish)
                        ast.first[parameter] = add('name', nameStart, finish, name)
                    else
                        parameter = add('vararg-param', position, finish)
                    end
                elseif kind == 'Word' and not isReserved(token) then
                    ---@cast position -nil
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
                local separator, _, separatorStart = parameterPeek(delimiter, false)
                if separator ~= ',' then
                    break
                end
                tokens:next()
                finish = separatorStart + 1
            end
        end
        local closing, _, closeStart = parameterPeek(delimiter, false)
        local closed = closing == delimiter
        if closed and closeStart then
            tokens:next()
            finish = closeStart + 1
        else
            report(delimiter == '|' and 'expected-close-pipe' or 'expected-close-paren', closing, closeStart)
        end
        local list = add('params', start, finish)
        ast.first[list] = first
        return list, finish, closed, hasVarargs
    end

    ---@type table<integer, { node: integer, finish: integer }[]>
    local boundaryEntries = {}

    ---@param node integer
    ---@param finish integer
    local function recordBoundary(node, finish)
        local row = tokens:rowcol(finish)
        local entries = boundaryEntries[row]
        if not entries then
            entries = {}
            boundaryEntries[row] = entries
        end
        entries[#entries+1] = { node = node, finish = finish }
    end

    --- 行尾 `---@async` 只绑定到同一行内唯一确定的函数边界之后。
    ---@param annotation integer
    ---@param start integer
    local function attachTrailingAsync(annotation, start)
        if ast.kind[annotation] ~= 'cat-async' then
            return
        end
        local selected
        for _, entry in ipairs(boundaryEntries[tokens:rowcol(start)] or {}) do
            if  entry.finish <= start
            and text:sub(entry.finish + 1, start):match('^[ \t\v\f;]*$') then
                if selected and selected ~= entry.node then
                    return
                end
                selected = entry.node
            end
        end
        if selected then
            ast.asyncFunctions[selected] = annotation
            ast.trailingAnnotations[annotation] = ast.trailingAnnotations[annotation] or selected
        end
    end

    ---@param start integer
    ---@param finish integer
    ---@return integer
    local function functionBody(start, finish)
        local nodeId = add('function', start, finish)
        local opening, _, position = expressionPeek()
        if opening == '(' then
            ---@cast position -nil
            tokens:next()
            local params, paramsFinish, closed, hasVarargs = parameters(position)
            ast.first[nodeId] = params
            finish = paramsFinish
            if closed then
                recordBoundary(nodeId, finish)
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
        local endFinish, ended = closeBlock(nodeId, start, finish, 'end')
        if ended then
            recordBoundary(nodeId, endFinish)
        end
        return nodeId
    end

    ---@param start integer
    ---@param token string
    ---@return integer
    local function shortFunction(start, token)
        tokens:next()
        local finish = start + #token
        local node = add('function', start, finish)
        local params, varargs
        if token == '|' then
            local closed
            params, finish, closed, varargs = parameters(start, '|')
            if not closed then
                ast.first[node] = params
                guide.setRange(ast, node, start, finish)
                return node
            end
        else
            params = add('params', start, finish)
            if token ~= '||' then
                ast.first[params] = add('param', start, finish, token)
            end
        end
        ast.first[node] = params
        local arrow, _, position = expressionPeek()
        if arrow == '->' then
            tokens:next()
            finish = position + 2
        elseif nonstandard['->'] then
            report('expected-arrow', arrow, position)
        end
        recordBoundary(node, finish)
        local outerLoop, outerVarargs = inLoop, allowsVarargs
        inLoop, allowsVarargs = false, varargs or false
        local first, _, bodyStart = expressionPeek()
        local body
        if first == 'do' then
            tokens:next()
            body, finish = bodyBlock(bodyStart + 2)
            finish = closeBlock(node, start, finish, 'end')
        else
            local value = expressions.parse()
            if value then
                finish = select(2, guide.getRange(ast, value))
            end
            local at = value and bodyStart or finish
            body = add('block', at, finish)
            local result = add('return', at, finish)
            ast.first[body] = result
            ast.first[result] = value
            guide.setRange(ast, node, start, finish)
        end
        inLoop, allowsVarargs = outerLoop, outerVarargs
        ast.next[params] = body
        recordBoundary(node, finish)
        return node
    end

    local function functionStatement(start, statementKind)
        local isLocal = statementKind == 'local-function'
        local functionStart = assert(tokens:consume('function'))
        local finish = functionStart + #'function'
        local name, kind, nameStart = peek()
        local target
        if kind == 'Word' and not isReserved(name) then
            ---@cast nameStart -nil
            tokens:next()
            finish = nameStart + #name
            target = add(isLocal and 'name' or 'read', nameStart, finish, name)
            if not isLocal then
                local separator, _, position = peek()
                while separator == '.' or separator == ':' do
                    ---@cast position -nil
                    target = expressions.fieldAccess(target, separator, position, nameStart)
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
        local value = functionBody(target and nameStart or functionStart, finish)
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
            if keyword == 'const' then
                local statement = functionStatement(start, 'local-function')
                ast.data[statement] = 'const'
                return statement
            end
            return functionStatement(start, keyword .. '-function')
        end
        local finish = start + #keyword
        local prefix
        local isConst = keyword == 'const'
        if isConst then
            keyword = 'local'
            prefix = add('prefix-attribute', start, finish, 'const')
        elseif opening == '<' then
            ---@cast position -nil
            prefix, finish = attribute('prefix-attribute', position, keyword)
            opening, _, position = peek()
        end
        local first, last, unpacking, nextTarget
        if keyword == 'global' and opening == '*' then
            ---@cast position -nil
            tokens:next()
            finish = position + 1
            first = add('global-wildcard', position, finish)
        else
            first, last, finish = nameList(finish, 'expected-' .. keyword .. '-name', keyword)
            local equals, _, equalsStart = peek()
            if keyword == 'local' and equals == 'in' and equalsStart then
                finish, unpacking = unpackValues(first, last, equalsStart)
                first = first or unpacking?.source
            elseif not first then
                return nil
            elseif equals == '=' then
                tokens:next()
                local child, valuesFinish, recovered = expressions.list(last, finish, 'assignment')
                nextTarget = recovered
                if child then
                    finish = valuesFinish
                else
                    finish = equalsStart + 1
                end
            end
        end
        local statement = add(keyword, start, finish, isConst and 'const' or nil)
        ast.first[statement] = prefix or first
        if unpacking then
            ast.unpackings = ast.unpackings or {}
            ast.unpackings[statement] = unpacking
        end
        if prefix then
            ast.next[prefix] = first
        end
        return statement, nextTarget
    end

    local function isContinue()
        local token, kind, start = tokens:peek(1)
        if token == '--' or token == '/*' then
            local restore = tokens:savePoint()
            local function skip() return 0, 0 end
            tokens:next()
            while start and (token == '/*' or token == '--' and text:find('^%[=*%[', start + 3)) do
                lexer:scanComment(text, tokens, start, token, nonstandard, skip, skip)
                token, kind, start = tokens:peek()
            end
            restore()
        end
        return not token or kind == 'NL' or token == ';' or token == ')' or blockEnd[token]
            or token == '--' or token == '//' and nonstandard['//']
    end

    local function startsGlobalDeclaration(token)
        if token ~= 'global' then
            return false
        end
        local following, kind = tokens:peek(1)
        return kind == 'Word' or following == '*' or following == '<'
    end

    ---@param root integer
    ---@return integer? functionNode
    local function findUniqueFunction(root)
        if ast.kind[root] == 'call' or ast.kind[root] == 'safe-call' then
            local callee = ast.first[root]
            local argument = callee and expressions.uniqueFunctionArgument(callee)
            if argument then
                return argument
            end
        end
        if ast.kind[root] == 'return' then
            local value = ast.first[root]
            if value and not ast.next[value] then
                while ast.kind[value] == 'paren' do
                    value = ast.first[value]
                end
                if ast.kind[value] == 'function' then
                    return value
                end
            end
        end
        local pending = { root }
        local functionNode
        while #pending > 0 do
            local node = pending[#pending]
            pending[#pending] = nil
            if ast.kind[node] == 'function' then
                if functionNode then
                    return nil
                end
                functionNode = node
            end
            local child = ast.first[node]
            while child do
                pending[#pending+1] = child
                child = ast.next[child]
            end
        end
        return functionNode
    end

    ---@param parent integer
    ---@param stopAtBlockEnd? boolean
    ---@return integer?
    function block(parent, stopAtBlockEnd)
        local previous
        local previousStatement, nextTarget
        local pendingAsyncGroup, pendingAsync
        local enumBodies = {}
        local returned = false
        while true do
            local token, kind, start = peek()
            if not token or (stopAtBlockEnd and blockEnd[token]) then
                break
            end
            ---@cast start -nil
            if token == ';' then
                tokens:next()
                goto continue
            end
            local isComment = token == '--' or token == '//' or token == '/*'
            if returned and not isComment then
                report('statement-after-return', token, start)
                tokens:next()
                recover(stopAtBlockEnd)
                goto continue
            end

            local statement
            local commentFinish = previousCommentFinish
            local detached = not isComment and previous and ast.annotationGroups[previous]
                         and commentFinish and tokens:rowcol(start) > tokens:rowcol(commentFinish) + 1
            if nextTarget then
                statement, nextTarget = assignment(nextTarget)
            elseif isComment then
                statement = parseComment(start, token)
                if not statement then
                    pendingAsyncGroup = nil
                    goto continue
                end
                if previousStatement then
                    local _, finish = guide.getRange(ast, previousStatement)
                    if tokens:rowcol(finish) == tokens:rowcol(start) then
                        ast.trailingAnnotations[statement] = previousStatement
                    end
                end
                attachTrailingAsync(statement, start)
                if ast.trailingAnnotations[statement] then
                    pendingAsyncGroup = nil
                else
                    local group = ast.annotationGroups[statement]
                    if pendingAsyncGroup ~= group then
                        pendingAsyncGroup = nil
                    end
                    if ast.kind[statement] == 'cat-async' then
                        pendingAsyncGroup, pendingAsync = group, statement
                    end
                end
            elseif token == 'local' or startsGlobalDeclaration(token)
            or     (token == 'const' and nonstandard.const and select(2, tokens:peek(1)) == 'Word') then
                statement, nextTarget = declaration(token, start)
                if not statement then
                    recover(stopAtBlockEnd)
                    goto continue
                end
            elseif token == 'function' then
                statement = functionStatement(start, 'function-declaration')
            elseif token == 'return' then
                tokens:next()
                local finish = start + #token
                local following = expressionPeek()
                local child
                if  following
                and following ~= ';'
                and following ~= '--'
                and not blockEnd[following] then
                    child, finish = expressions.list(nil, finish)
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
            elseif (token == 'goto' and (gotoKeyword or select(2, tokens:peek(1)) == 'Word'))
            or     token == '::' or token == 'break'
            or     (token == 'continue' and nonstandard.continue and isContinue()) then
                statement = jumpStatement(token, start)
            elseif token == '(' or (kind == 'Word' and not isReserved(token)) then
                statement = expressions.parse(nil, false, true)
                local following, _, position = peek()
                if statement and (following == ',' or following == 'in' or assignmentOperator(following, position, true)) then
                    statement, nextTarget = assignment(statement)
                elseif not statement
                or     (ast.kind[statement] ~= 'call' and ast.kind[statement] ~= 'safe-call') then
                    report('unsupported-statement', token, start)
                    recover(stopAtBlockEnd)
                    local expressionKind = ast.kind[statement]
                    if expressionKind ~= 'read'
                    and expressionKind ~= 'field' and expressionKind ~= 'safe-field'
                    and expressionKind ~= 'method' and expressionKind ~= 'safe-method'
                    and expressionKind ~= 'index' then
                        goto continue
                    end
                end
            else
                report('unsupported-statement', token, start)
                tokens:next()
                recover(stopAtBlockEnd)
                goto continue
            end

            if not isComment then
                if detached and statement then
                    ast.detachedStatements = ast.detachedStatements or {}
                    ast.detachedStatements[statement] = true
                end
                if pendingAsyncGroup and statement
                and ast.kind[statement] ~= 'function-declaration'
                and ast.kind[statement] ~= 'local-function' then
                    local functionNode = findUniqueFunction(statement)
                    if functionNode then
                        ast.asyncFunctions[functionNode] = pendingAsync
                    end
                end
                pendingAsyncGroup = nil
            end

            if isComment and not ast.trailingAnnotations[statement] and ast.kind[statement] == 'cat-alias' then
                local name = ast.first[statement]
                if ast.kind[name] == 'cat-attributes' then
                    name = ast.next[name]
                end
                local body = ast.next[name]
                if ast.kind[body] == 'cat-enum-values' or ast.kind[body] == 'cat-enum-keys' then
                    enumBodies[#enumBodies+1] = body
                end
            elseif not isComment and #enumBodies > 0 then
                local value = ast.first[statement]
                local statementKind = ast.kind[statement]
                if statementKind == 'local' or statementKind == 'global' then
                    if ast.kind[value] == 'prefix-attribute' then
                        value = ast.next[value]
                    end
                    while ast.kind[value] == 'name' do
                        value = ast.next[value]
                    end
                elseif statementKind == 'assign' then
                    local count = ast.data[statement]
                    ---@cast count integer
                    for _ = 1, count do
                        value = ast.next[value]
                    end
                else
                    value = nil
                end
                while ast.kind[value] == 'paren' do
                    value = ast.first[value]
                end
                if ast.kind[value] == 'table' then
                    for _, body in ipairs(enumBodies) do
                        ast.data[body] = value
                    end
                end
                enumBodies = {}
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

    expressions = createExpressions {
        text                  = text,
        ast                   = ast,
        lexer                 = lexer,
        tokens                = tokens,
        minor                 = minor,
        jit                   = options?.jit,
        nonstandard           = nonstandard,
        peek                  = peek,
        expressionPeek        = expressionPeek,
        add                   = add,
        report                = report,
        requireVersion        = requireVersion,
        isReserved            = isReserved,
        parseComment          = parseComment,
        attachTrailingAsync   = attachTrailingAsync,
        parseInlineAnnotation = parseInlineAnnotation,
        assignmentOperator    = assignmentOperator,
        functionBody          = functionBody,
        shortFunction         = shortFunction,
        allowsVarargs         = function ()
            return allowsVarargs
        end,
    }
    if destination then
        block(destination.root)
    elseif termOnly then
        ast.first[ast.root] = expressions.term(nil, termOnly == 'cast')
    else
        if text:sub(1, 1) == '#' and (not nonstandard.line_directive or text:sub(2, 2) == '!') then
            local finish = (text:find('[\r\n]') or #text + 1) - 1
            ast.comments[#ast.comments+1] = add('comment', 0, finish, 'shebang')
            tokens:fastForward(finish)
        end
        if options?.environment and options.environment ~= '' then
            local binding = add('environment', 0, 0, '_ENV')
            ast.environment = binding
            ast.first[binding] = add('environment-type', 0, 0, options.environment)
        end
        block(ast.root)
    end
    if ast.customOffsets and not destination then
        local offsets = {}
        for _, events in pairs(ast.customOffsets) do
            for _, offset in pairs(events) do offsets[#offsets+1] = offset end
        end
        table.sort(offsets)
        local lines = {}
        local line, at = 1, 0
        for _, offset in ipairs(offsets) do
            for _ in text:sub(at + 1, offset):gmatch('\n') do line = line + 1 end
            lines[offset], at = line, offset
        end
        ast.customLines = lines
    end
    return ast
end

return { parse = parse }
