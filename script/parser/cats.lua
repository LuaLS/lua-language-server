local lexer = require 'parser.lexer'.new()
local candidates = require 'parser.candidates'
local parameterDefault = require 'parser.parameter-default'
local guide = require 'parser.guide'
local mergeVisibility = require 'parser.visibility'

local operators = {
    ['|'] = { level = 1, kind = 'cat-union' },
    ['&'] = { level = 2, kind = 'cat-intersection' },
    ['-'] = { level = 3, kind = 'cat-subtract' },
}
local internalTags = {
    name = true, template = true, boolean = true, integer = true, string = true,
    array = true, index = true, tuple = true, table = true, paren = true,
    call = true, ['function'] = true, optional = true, maybe = true,
    union = true, intersection = true, subtract = true, reference = true, described = true,
}
local builtinTypes = {
    any          = true,
    boolean      = true,
    cdata        = true,
    falsy        = true,
    ['function'] = true,
    integer      = true,
    never        = true,
    ['nil']      = true,
    number       = true,
    string       = true,
    table        = true,
    thread       = true,
    truly        = true,
    unknown      = true,
    userdata     = true,
    lightuserdata = true,
}

--- 将一条 LuaCats 注解解析并挂入 AST 快照，返回注解根节点。
---@param text string
---@param offset integer # 注解正文在源码中的零基字节偏移
---@param ast LuaParser.Ast
---@param add fun(kind: string, start: integer, finish: integer, data?: string|number|boolean): integer
---@param report fun(code: string, token: string?, offset: integer)
---@param minor integer # Lua 5.x 的次版本号
---@param castTarget fun(source: string, offset: integer): integer?
---@param customBody? string # 静态自定义别名头之后的分段代码
---@return integer? nodeId
local function parse(text, offset, ast, add, report, minor, castTarget, customBody)
    local tagStart, nameStart, name, textStart, payload = text:match('^[ \t]*()tag[ \t]+()(%S+)[ \t]*()([^\r\n]*)')
    if tagStart then
        local finish = offset + textStart - 1 + #payload
        local annotation = add('cat-tag', offset + tagStart - 1, finish, name)
        local start = offset + nameStart - 1
        local key = add('cat-tag-name', start, start + #name, name)
        ast.first[annotation] = key
        if payload ~= '' then
            ast.next[key] = add('cat-tag-text', finish - #payload, finish, payload)
        end
        return annotation
    end
    local tokens = lexer:parse(text)
    local firstLine = tokens.nls[1] and text:find('[\r\n][ \t]*|') and text:find('[\r\n]')
    local headerTail, nextNote
    ---@type fun(minimum: integer, outer?: string, marker?: '>'|'+', leading?: string, returnSpread?: boolean): (integer?, boolean?)
    local expression
    local nesting = 0

    ---@return ...[string, Lexer.Type, integer] | ...[nil, nil, nil]
    local function peek()
        local token, kind, position = tokens:peek()
        while nesting > 0 and kind == 'NL' do
            token, kind, position = tokens:next()
        end
        return token, kind, position
    end

    ---@return ...[string, Lexer.Type, integer] | ...[nil, nil, nil]
    local function operatorPeek()
        local token, kind, position = peek()
        if kind == 'NL' then
            if operators[tokens:peek(1)] then
                return tokens:next()
            end
            if firstLine and position then
                local bar, note = candidates.following(text, position)
                if bar then
                    nextNote = note
                    tokens:fastForward(bar)
                    return tokens:peek()
                end
            end
        end
        return token, kind, position
    end

    ---@param operator string
    ---@return ('>'|'+')?
    ---@return string? leading
    local function consumeOperator(operator)
        if operator == '|' and select(2, tokens:peek(-1)) == 'NL' then
            local leading = nextNote or ''
            nextNote = nil
            local marker = tokens:peek(1)
            if marker == '>' or marker == '+' then
                tokens:next(2)
                return marker, leading
            end
            tokens:next()
            return nil, leading
        end
        tokens:next()
    end

    ---@param symbol string
    ---@return integer?
    local function consume(symbol)
        peek()
        local position = tokens:consume(symbol)
        return position and offset + position + #symbol
    end

    ---@param symbol string
    ---@param code string
    ---@param finish integer
    ---@return integer
    local function expect(symbol, code, finish)
        local closing = consume(symbol)
        if closing then
            return closing
        end
        local token, _, position = tokens:peek()
        report(code, token, position and offset + position or offset + #text)
        return finish
    end

    ---@param parent integer
    ---@param previous? integer
    ---@param child integer
    local function append(parent, previous, child)
        if previous then
            ast.next[previous] = child
        else
            ast.first[parent] = child
        end
    end

    ---@param kind string
    ---@param aliasDeclaration? boolean
    ---@return integer?
    local function identifier(kind, aliasDeclaration)
        local name, tokenKind, position = peek()
        if position and (kind == 'class' or aliasDeclaration) then
            local pattern = aliasDeclaration and '^[%a_\128-\255][%w_\128-\255%.%-]*%*?'
                                          or '^[%a_\128-\255][%w_\128-\255%.%*%-]*'
            local spelling = text:match(pattern, position + 1)
            if spelling then
                local finish = position + #spelling
                tokens:fastForward(finish)
                return add(kind, offset + position, offset + finish, spelling)
            end
        elseif position and kind == 'cat-name' then
            local spelling = text:match('^[%a_`\128-\255][%w_`\128-\255%.%*%-]*', position + 1)
            if name == '`' then
                local code = text:match('^`[^`\r\n]+`', position + 1)
                if code and (not spelling or #code > #spelling) then
                    spelling = code
                end
            end
            if spelling and spelling:find('`', 1, true) then
                local finish = position + #spelling
                tokens:fastForward(finish)
                local nodeId = add(kind, offset + position, offset + finish, spelling)
                local previous
                for opening, template in spelling:gmatch('()`([^`]+)`') do
                    local start = offset + position + opening - 1
                    local child = add('cat-template', start, start + #template + 2, template)
                    append(nodeId, previous, child)
                    previous = child
                end
                return nodeId
            end
        end
        if not position or not name or tokenKind ~= 'Word' and name ~= '...' then
            return nil
        end
        tokens:next()
        local finish = position + #name
        while true do
            if tokens:peek() == '.' and select(2, tokens:peek(1)) == 'Word' then
                local part, _, partStart = tokens:next()
                if not part or not partStart then break end
                tokens:next()
                name = name .. '.' .. part
                finish = partStart + #part
            elseif kind == 'cat-name' and text:sub(finish + 1, finish + 1) == '.' then
                local part = text:match('^%.%d[%w_\128-\255]*', finish + 1)
                if not part then break end
                name = name .. part
                finish = finish + #part
                tokens:fastForward(finish)
            else
                break
            end
        end
        if kind == 'cat-name' and text:sub(finish + 1, finish + 1) == '*' then
            name = name .. '*'
            finish = finish + 1
            tokens:fastForward(finish)
        end
        return add(kind, offset + position, offset + finish, name)
    end

    ---@param ahead integer
    ---@return boolean
    local function startsProse(ahead)
        local word, kind = tokens:peek(ahead)
        if kind ~= 'Word' or word == 'async' or word == 'fun' then return false end
        local nextToken, nextKind = tokens:peek(ahead + 1)
        return nextKind == 'Word' or nextKind == 'Num' or nextToken == ':'
            or nextToken == '`' or nextToken == '"' or nextToken == "'"
    end

    ---@param ahead integer
    ---@return boolean
    local function hasNameSeparator(ahead)
        local token = tokens:peek(ahead + 1)
        return token == ':' or token == '?' and tokens:peek(ahead + 2) == ':'
    end

    ---@param outer string
    ---@param item integer
    ---@return boolean
    local function endsInlineReturns(outer, item)
        local mode = ast.data[item]
        if mode == 'spread' or mode == 'variadic' then
            return true
        end
        local ahead = 1
        local token, kind = tokens:peek(ahead)
        while nesting > 0 and kind == 'NL' do
            ahead = ahead + 1
            token, kind = tokens:peek(ahead)
        end
        local named = kind == 'Word' and hasNameSeparator(ahead)
        if outer == 'cat-param' then
            return named or token == '...' or token == '('
        elseif outer == 'cat-table-field' then
            return named or token == '['
        elseif outer == 'cat-type-parameter' then
            return named or token == '...' or tokens:peek(ahead + 1) == '='
        elseif outer == 'cat-cast-item' then
            return token == '+' or token == '-' or token == '?'
        elseif outer == 'cat-return' or outer == 'cat-return-entry' then
            return named and ast.kind[ast.first[item]] ~= 'cat-entry-name'
        end
        return false
    end

    ---@param parent integer
    ---@param previous? integer
    ---@param finish integer
    ---@param parseItem? fun(): integer?
    ---@param outer? string
    ---@return integer finish
    ---@return integer? last
    local function list(parent, previous, finish, parseItem, outer)
        while true do
            local item
            if parseItem then
                item = parseItem()
            else
                item = expression(1, ast.kind[parent])
            end
            if not item then
                return finish, previous
            end
            append(parent, previous, item)
            previous = item
            local _, itemFinish = guide.getRange(ast, item)
            finish = itemFinish
            if outer and peek() == ',' and endsInlineReturns(outer, item) then
                return finish, previous
            end
            local separator = consume(',')
                           or ast.kind[parent] == 'cat-table' and consume(';')
            if not separator then
                return finish, previous
            end
            finish = separator
        end
    end

    ---@param opening integer
    ---@return integer attributes
    ---@return integer finish
    local function parseAttributes(opening)
        tokens:next()
        local attributes = add('cat-attributes', opening, opening + 1)
        local ending = list(attributes, nil, opening + 1, function () return identifier('cat-attribute') end)
        ending = expect(')', 'expected-cat-attribute-end', ending)
        guide.setRange(ast, attributes, opening, ending)
        return attributes, ending
    end

    ---@param kind string
    ---@param requireName boolean
    ---@param bareType? boolean
    ---@return integer?
    local function entry(kind, requireName, bareType)
        local token, tokenKind, position = peek()
        if not token then
            return nil
        end
        local start = offset + position
        local finish = start
        local attributes
        if token == '(' and requireName and (kind == 'cat-param-entry' or kind == 'cat-param') then
            attributes, finish = parseAttributes(start)
            token, tokenKind, position = peek()
        end
        local key
        local mode
        local pack
        local fieldErrors = kind == 'cat-table-field' and #ast.errors
        if token == '[' and (kind == 'cat-table-field' or kind == 'cat-field-entry') then
            tokens:next()
            nesting = nesting + 1
            key = expression(1)
            local keyFinish = start + 1
            if key then
                local _, ending = guide.getRange(ast, key)
                keyFinish = ending
            end
            finish = expect(']', 'expected-cat-close-bracket', keyFinish)
            nesting = nesting - 1
            mode = 'index'
        elseif token == '...' and kind == 'cat-type-parameter' then
            tokens:next()
            key = identifier('cat-entry-name')
            if not key then
                report('expected-cat-type', nil, start + #token)
                return nil
            end
            local _, nameFinish = guide.getRange(ast, key)
            finish = nameFinish
            mode = 'pack'
        elseif token == '...' and position then
            key = identifier('cat-entry-name')
            finish = offset + position + #token
            local isReturn = kind == 'cat-return-entry' or kind == 'cat-return'
            mode = isReturn and tokens:peek() ~= ':' and 'spread' or 'variadic'
            local packName, packKind, packStart = tokens:peek()
            if  (kind == 'cat-param-entry' or kind == 'cat-param')
            and packKind == 'Word'
            and offset + packStart == finish
            and not builtinTypes[packName]
            and tokens:peek(1) ~= '.'
            and tokens:peek(1) ~= '<'
            and tokens:peek(1) ~= '[' then
                tokens:next()
                finish = offset + packStart + #packName
                pack = add('cat-param-pack', offset + packStart, finish, packName)
            end
        elseif tokenKind == 'Word'
        and (requireName or hasNameSeparator(0)) then
            key = identifier('cat-entry-name')
            if key then
                local _, keyFinish = guide.getRange(ast, key)
                finish = keyFinish
            end
        elseif requireName then
            if attributes then
                report('expected-cat-type', token, position and offset + position or finish)
            end
            return nil
        end
        local optional = key and consume('?')
        if optional then
            mode = mode and mode .. '-optional' or 'optional'
            finish = optional
        end
        local separator = key and consume(':')
        local value
        local description = mode == 'spread' and not separator and nesting == 0
                        and not builtinTypes[tokens:peek()]
                        and select(2, tokens:peek()) == 'Word'
                        and select(2, tokens:peek(1)) == 'Word'
                        and select(2, tokens:peek(2)) == 'Word'
        if not description and (separator or not key or mode == 'variadic' or mode == 'spread' or bareType) then
            local returnSpread
            if (kind == 'cat-return-entry' or kind == 'cat-return') and (not key or mode == 'spread') then
                returnSpread = mode == 'spread'
            end
            local grouped
            value, grouped = expression(1, kind, nil, nil, returnSpread)
            if grouped then mode = 'spread' end
            if value then
                local _, valueFinish = guide.getRange(ast, value)
                finish = valueFinish
            elseif separator then
                finish = separator
                report('expected-cat-type', nil, finish)
            elseif not key then
                return nil
            end
        elseif fieldErrors and key and #ast.errors == fieldErrors and (tokenKind == 'Word' or token == '[') then
            local ending = peek()
            if ending == '}' or ending == ',' or ending == ';' then
                value = add('cat-implicit-unknown', finish, finish)
            end
        end
        local defaultNode
        if (kind == 'cat-param-entry' or kind == 'cat-param')
        and key and value and (not mode or mode == 'optional') and peek() == '=' then
            local from, to, display = parameterDefault(lexer, tokens, text, minor)
            if from and to and display then
                mode = 'optional'
                finish = offset + to
                defaultNode = add('cat-param-default', offset + from, finish, display)
                ast.next[value] = defaultNode
            end
        elseif kind == 'cat-type-parameter' then
            local equals = consume('=')
            if equals then
                local default = expression(1, kind)
                finish = equals
                if default then
                    local _, ending = guide.getRange(ast, default)
                    finish = ending
                else
                    report('expected-cat-type', nil, finish)
                end
                local node = add('cat-default', equals - 1, finish)
                ast.first[node] = default
                if value then
                    ast.next[value] = node
                else
                    value = node
                end
            end
        end
        if kind == 'cat-return-entry' and value then
            local suffix, suffixKind = peek()
            if suffixKind == 'Word' or suffix == '...' and not key then
                if suffix == '...' then
                    mode = 'variadic'
                end
                key = identifier('cat-entry-name')
                if key then
                    local _, keyFinish = guide.getRange(ast, key)
                    finish = keyFinish
                end
            end
        end
        local nodeId = add(kind, start, finish, mode)
        if kind == 'cat-param' and separator and not pack and (mode == 'variadic' or mode == 'variadic-optional') then
            ast.variadicElements = ast.variadicElements or {}
            ast.variadicElements[nodeId] = true
        end
        ast.first[nodeId] = key or value
        if key then
            ast.next[key] = pack or value
        end
        if pack then
            ast.next[pack] = value
        end
        if attributes then
            append(nodeId, defaultNode or value or pack or key, attributes)
        end
        return nodeId
    end

    ---@param start integer
    ---@param finish integer
    ---@param isAsync? boolean
    ---@param outer? string
    ---@param operator? boolean
    ---@param names? integer
    ---@return integer
    local function functionType(start, finish, isAsync, outer, operator, names)
        local nodeId = add('cat-function', start, finish, isAsync)
        local previous

        ---@param kind string
        ---@param opening string
        ---@param closing string
        ---@param parseItem fun(): integer?
        local function group(kind, opening, closing, parseItem)
            local open = consume(opening)
            if not open then
                return
            end
            local groupStart = open - #opening
            local groupId = add(kind, groupStart, open)
            nesting = nesting + 1
            finish = list(groupId, nil, open, parseItem)
            finish = expect(closing, 'expected-cat-function-delimiter', finish)
            nesting = nesting - 1
            guide.setRange(ast, groupId, groupStart, finish)
            append(nodeId, previous, groupId)
            previous = groupId
        end

        if names then
            append(nodeId, nil, names)
            previous = names
        end
        group('cat-generics', '<', '>', function () return entry('cat-type-parameter', true) end)
        group('cat-params', '(', ')', function () return entry('cat-param', not operator) end)
        local separator = consume(':')
        if separator then
            local opening = consume('(')
            local returns = add('cat-returns', separator, opening or separator)
            local function result() return entry('cat-return', false) end
            if opening then
                nesting = nesting + 1
                outer = nil
            end
            finish = list(returns, nil, opening or separator, result, outer)
            if opening then
                finish = expect(')', 'expected-cat-close-paren', finish)
                nesting = nesting - 1
            end
            guide.setRange(ast, returns, separator, finish)
            append(nodeId, previous, returns)
        end
        guide.setRange(ast, nodeId, start, finish)
        return nodeId
    end

    ---@param outer? string
    ---@return integer?
    local function term(outer)
        local token, kind, position = peek()
        if not token then
            return nil
        end
        ---@cast position integer
        local start = offset + position
        if token == 'fun' or token == 'async' and (tokens:peek(1) == 'fun' or tokens:peek(1) == '[') then
            local finish = start + #token
            local isAsync, names
            if token == 'async' then
                tokens:next()
                local open = consume('[')
                if open then
                    names = add('cat-async-params', open - 1, open)
                    finish = list(names, nil, open, function () return identifier('cat-async-param') end)
                    finish = expect(']', 'expected-cat-function-delimiter', finish)
                    guide.setRange(ast, names, open - 1, finish)
                else
                    isAsync = true
                end
                finish = expect('fun', 'expected-cat-type', finish)
            else
                tokens:next()
            end
            return functionType(start, finish, isAsync, outer, nil, names)
        elseif token == '{' or token == '[' then
            tokens:next()
            nesting = nesting + 1
            local isTable = token == '{'
            local nodeId = add(isTable and 'cat-table' or 'cat-tuple', start, start + 1)
            local parseItem
            if isTable then
                parseItem = function () return entry('cat-table-field', true) end
            end
            local finish = list(nodeId, nil, start + 1, parseItem)
            finish = expect(isTable and '}' or ']', 'expected-cat-type-delimiter', finish)
            nesting = nesting - 1
            guide.setRange(ast, nodeId, start, finish)
            return nodeId
        elseif token == '"' or token == "'" then
            local value, finish = lexer:scanShortString(text, position, token, minor, function (code, symbol, at)
                report(code == 'unfinished-string' and 'unfinished-cat-string' or code, symbol, offset + at)
            end)
            tokens:fastForward(finish)
            return add('cat-string', start, offset + finish, value)
        elseif token == '(' then
            tokens:next()
            nesting = nesting + 1
            local child = expression(1)
            local finish = start + 1
            if child then
                local _, childFinish = guide.getRange(ast, child)
                finish = childFinish
            end
            finish = expect(')', 'expected-cat-close-paren', finish)
            nesting = nesting - 1
            local nodeId = add('cat-paren', start, finish)
            ast.first[nodeId] = child
            return nodeId
        elseif token == 'true' or token == 'false' then
            tokens:next()
            return add('cat-boolean', start, start + #token, token == 'true')
        elseif token == '$' then
            local spelling = text:match('^[%a_`\128-\255][%w_`\128-\255%.%*%-]*', position + 2)
            if not spelling then
                return nil
            end
            local finish = position + 1 + #spelling
            tokens:fastForward(finish)
            local nodeId = add('cat-reference', start, offset + finish, spelling)
            ast.first[nodeId] = castTarget(spelling, start + 1)
            return nodeId
        elseif kind == 'Num' or token == '-' or token == '.' and text:find('^%.%d', position + 1) then
            local digitStart = position
            if token == '-' then
                tokens:next()
                local nextToken, nextKind, nextStart = tokens:peek()
                if not nextStart or nextKind ~= 'Num' and not (nextToken == '.' and text:find('^%.%d', nextStart + 1)) then
                    report('expected-cat-integer', nil, start + 1)
                    return add('cat-integer', start, start + 1)
                end
                digitStart = nextStart
            end
            local _, value, finish = lexer:scanNumber(text, tokens, digitStart, false, function (code, bad, pos)
                report(code, bad, offset + pos)
            end)
            if not finish or not value then
                return add('cat-integer', start, start + #token)
            end
            local spelling = text:sub(digitStart + 1, finish)
            if token == '-' then
                spelling = '-' .. spelling
                value = tonumber(spelling) or -value
            end
            local node = add(math.type(value) == 'integer' and 'cat-integer' or 'cat-float', start, offset + finish, value)
            if spelling ~= tostring(value) then
                ast.numberSpellings = ast.numberSpellings or {}
                ast.numberSpellings[node] = spelling
            end
            return node
        end
        return identifier('cat-name')
    end

    ---@param beforeType boolean
    ---@param outer? string
    local function skipHeaderTail(beforeType, outer)
        if not firstLine or nesting > 0 or headerTail then return end
        local token, kind, position = tokens:peek()
        if not position or position >= firstLine - 1 then return end
        if token == '@' or beforeType and token == '#'
        or outer == 'cat-param-entry' and kind == 'Word' and candidates.startsWithLiteral(text) then
            headerTail = position
            tokens:fastForward(firstLine - 1)
        end
    end

    ---@param node integer
    ---@return integer
    local function returnTuple(node)
        if ast.kind[node] == 'cat-tuple' then return node end
        local start, finish = guide.getRange(ast, node)
        local tuple = add('cat-tuple', start, finish, 'return-branch')
        ast.first[tuple] = node
        return tuple
    end

    ---@param minimum integer
    ---@param outer? string
    ---@param marker? '>'|'+'
    ---@param leading? string
    ---@param returnSpread? boolean 仅返回项顶层传入，表示首个分支是否带展开符。
    ---@return integer?
    ---@return boolean? grouped
    function expression(minimum, outer, marker, leading, returnSpread)
        local grouped
        if minimum == 1 then
            skipHeaderTail(true)
            if operatorPeek() == '|' then
                marker, leading = consumeOperator('|')
            end
        end
        local left = term(outer)
        if not left then
            return nil
        end
        if marker then
            ast.candidateMarkers = ast.candidateMarkers or {}
            ast.candidateMarkers[left] = marker
        end
        local start, finish = guide.getRange(ast, left)
        while true do
            local token, _, position = peek()
            if token == '[' then
                if nesting == 0 and offset + position > finish
                and (text:find('^%[[%a_][%w_]*%][ \t]*=[^=]', position + 1)
                  or text:find('^%[[^%]\r\n]*%]%(', position + 1)
                  or text:find('^%[[%a_][%w_]*[ \t]*=', position + 1)) then
                    break
                end
                tokens:next()
                local index = expression(1)
                local _, indexFinish = guide.getRange(ast, index or left)
                local invalidEnd = not index and text:match('^[ \t]*%*[,%* \t]*%]()', position + 2)
                if invalidEnd then
                    local invalid, _, invalidStart = tokens:peek()
                    report('expected-cat-index-type', invalid, offset + (invalidStart or position + 1))
                    finish = offset + invalidEnd - 1
                    tokens:fastForward(invalidEnd - 1)
                else
                    finish = expect(']', 'expected-cat-close-bracket', math.max(offset + position + 1, indexFinish))
                end
                local nodeId = add(index and 'cat-index' or 'cat-array', start, finish)
                ast.first[nodeId] = left
                ast.next[left] = index
                left = nodeId
            elseif token == '<' or token == '(' then
                if token == '(' and nesting == 0 and offset + position > finish
                and startsProse(1) then break end
                tokens:next()
                nesting = nesting + 1
                finish = offset + position + 1
                local nodeId = add(token == '<' and 'cat-generic' or 'cat-call', start, finish)
                ast.first[nodeId] = left
                finish = list(nodeId, left, finish)
                local closing = token == '<' and '>' or ')'
                local contentEnd = finish
                finish = expect(closing, 'expected-cat-generic-end', finish)
                if token == '<' and finish == contentEnd then
                    ast.incompleteTypeArguments = ast.incompleteTypeArguments or {}
                    ast.incompleteTypeArguments[nodeId] = true
                end
                nesting = nesting - 1
                guide.setRange(ast, nodeId, start, finish)
                left = nodeId
            elseif token == '?' or token == '~' then
                tokens:next()
                finish = offset + position + 1
                local suffix
                if token == '?' and text:sub(position+2, position+2) == '~' then
                    tokens:next()
                    finish = finish + 1
                    suffix = '~'
                end
                local nodeId = add(token == '?' and 'cat-optional' or 'cat-maybe', start, finish, suffix)
                ast.first[nodeId] = left
                left = nodeId
            else
                break
            end
        end
        if not leading then skipHeaderTail(false, outer) end
        while true do
            local description, ending = candidates.description(text, tokens, leading)
            leading = nil
            if description then
                if ending then finish = offset + ending end
                local nodeId = add('cat-described', start, finish, description)
                ast.first[nodeId] = left
                left = nodeId
            end
            local operator, _, position = operatorPeek()
            local info = operator and operators[operator]
            if not info or info.level < minimum then
                return left, grouped
            end
            if operator == '-' and nesting == 0 and offset + position > finish
            and (outer == 'cat-param-entry' or outer == 'cat-field-entry' or outer == 'cat-return-entry')
            and (not builtinTypes[tokens:peek(1)] and startsProse(1)
              or text:find('^%-[ \t]+%*%*', position + 1)
              or text:find('^%-[ \t]+%[[^%]\r\n]+%]%(', position + 1)) then
                return left, grouped
            end
            local nextMarker, note = consumeOperator(operator)
            while select(2, tokens:peek()) == 'NL' do
                tokens:next()
            end
            local spread = operator == '|' and returnSpread ~= nil
                       and tokens:peek() == '...' and tokens:peek(1) == '['
            if spread then tokens:next() end
            local right = expression(info.level + 1, outer, nextMarker, note)
            if right then
                if operator == '|' and (grouped or spread or returnSpread and ast.kind[left] == 'cat-tuple') then
                    if not grouped then left = returnTuple(left) end
                    right = returnTuple(right)
                    grouped = true
                end
                local _, rightFinish = guide.getRange(ast, right)
                finish = rightFinish
            else
                finish = offset + position + #operator
                report('expected-cat-type', nil, finish)
            end
            local nodeId = add(info.kind, start, finish)
            ast.first[nodeId] = left
            ast.next[left] = right
            left = nodeId
        end
    end

    local tag, _, start = tokens:peek()
    if not tag or not start then
        return nil
    end
    tokens:next()
    start = offset + start
    local finish = start + #tag
    local attributes
    local following, _, followingStart = tokens:peek()
    if  following == '(' and tag ~= 'param'
    and (offset + followingStart == finish or tag == 'enum' or tag == 'class' or tag == 'alias' or tag == 'field') then
        attributes, finish = parseAttributes(offset + followingStart)
    end
    local classAnnotation
    local previous
    if tag == 'class' then
        classAnnotation = identifier('class')
        if classAnnotation then
            local _, nameFinish = guide.getRange(ast, classAnnotation)
            finish = nameFinish
        end
    end
    local annotation = classAnnotation
                    or internalTags[tag] and add('cat-unknown', start, finish, tag)
                    or add(tag == 'enum' and 'cat-alias' or 'cat-' .. tag, start, finish)

    ---@param child? integer
    local function addChild(child)
        if child then
            append(annotation, previous, child)
            previous = child
            local _, childFinish = guide.getRange(ast, child)
            finish = childFinish
        end
    end

    if attributes then
        local valueFinish = finish
        addChild(attributes)
        finish = valueFinish
    end

    local function generics()
        local opening = consume('<')
        if opening then
            local nodeId = add('cat-generics', opening - 1, opening)
            nesting = nesting + 1
            local ending = list(nodeId, nil, opening, function () return entry('cat-type-parameter', true) end)
            ending = expect('>', 'expected-cat-generic-end', ending)
            nesting = nesting - 1
            guide.setRange(ast, nodeId, opening - 1, ending)
            addChild(nodeId)
        end
    end

    local function parseDiagnostic()
        local _, _, position = tokens:peek()
        local mode = position and text:match('^[%a%-]+', position + 1)
        if  mode == 'disable'
        or  mode == 'enable'
        or  mode == 'disable-line'
        or  mode == 'disable-next-line' then
            ---@cast position -nil
            local ending = position + #mode
            addChild(add('cat-diagnostic-mode', offset + position, offset + ending, mode))
            local colon = text:match('^[ \t]*:()', ending + 1)
            if colon then
                finish = offset + colon - 1
                while true do
                    local nameStart, name, following = text:match('^[ \t,]*()([%a_*][%w_%-%*]*)()', colon)
                    if not name then
                        break
                    end
                    addChild(add('cat-diagnostic-name', offset + nameStart - 1, offset + following - 1, name))
                    colon = following
                end
            end
        else
            report('expected-cat-diagnostic-mode', mode, position and offset + position or finish)
        end
    end

    local function parseCast()
        local _, _, position = tokens:peek()
        if position then
            local ending = text:find('[\r\n]', position + 1) or #text + 1
            local target = castTarget(text:sub(position + 1, ending - 1), offset + position)
            if target then
                addChild(target)
                tokens:fastForward(finish - offset)
            end
        end

        ---@return integer?
        local function castItem()
            local operator, _, position = tokens:peek()
            if not position then
                return nil
            end
            local itemStart = offset + position
            if operator == '+' or operator == '-' then
                tokens:next()
            else
                operator = nil
            end
            local optional = consume('?')
            local value
            local itemFinish
            if optional then
                itemFinish = optional
                value = add('cat-cast-optional', optional - 1, optional)
            else
                value = expression(1, 'cat-cast-item')
                if value then
                    local _, valueFinish = guide.getRange(ast, value)
                    itemFinish = valueFinish
                elseif operator then
                    itemFinish = itemStart + 1
                    report('expected-cat-type', nil, itemFinish)
                else
                    return nil
                end
            end
            local item = add('cat-cast-item', itemStart, itemFinish, operator)
            ast.first[item] = value
            return item
        end

        finish, previous = list(annotation, previous, finish, castItem)
    end

    if tag == 'enum' then
        local name = identifier('cat-entry-name')
        addChild(name)
        if name then
            local keys = false
            local attribute = ast.first[attributes]
            while attribute do
                if ast.data[attribute] == 'key' then
                    keys = true
                end
                attribute = ast.next[attribute]
            end
            addChild(add(keys and 'cat-enum-keys' or 'cat-enum-values', finish, finish))
        end
    elseif tag == 'class' or tag == 'alias' then
        if tag == 'alias' then
            addChild(identifier('cat-entry-name', true))
        end
        generics()
        if tag == 'alias' then
            local staticType = tokens:peek() ~= nil
            finish, previous = list(annotation, previous, finish, function () return expression(1) end)
            if customBody then
                local starts = {}
                local sections, invalid = lexer:splitCustomAlias(customBody, starts)
                if not sections then
                    report('invalid-custom-alias-section', nil, offset + #text + assert(invalid))
                elseif staticType and sections.value then
                    report('invalid-custom-alias-section', nil, offset + #text)
                else
                    if next(starts) then
                        for name, pos in pairs(starts) do starts[name] = offset + #text + pos - 1 end
                        ast.customHeaders = ast.customHeaders or {}
                        ast.customHeaders[annotation] = text
                        ast.customOffsets = ast.customOffsets or {}
                        ast.customOffsets[annotation] = starts
                    end
                    ast.data[annotation] = sections.value
                    sections.value = nil
                    if next(sections) then
                        ast.customSections[annotation] = sections
                    end
                end
            end
        elseif consume(':') then
            finish, previous = list(annotation, previous, finish)
        end
    elseif tag == 'param' or tag == 'field' then
        if tag == 'field' and attributes then
            local permission
            local child = ast.first[attributes]
            while child do
                local attr = ast.data[child]
                if attr == 'get' or attr == 'set' or attr == 'readonly' then
                    ast.data[annotation] = attr
                else
                    permission = mergeVisibility(permission, attr)
                end
                child = ast.next[child]
            end
            ast.kind[attributes] = 'cat-visibility'
            ast.data[attributes] = permission or 'public'
        end
        local modifier = tokens:peek()
        if  tag == 'field' and not attributes
        and (modifier == 'public' or modifier == 'private' or modifier == 'protected' or modifier == 'package') then
            addChild(identifier('cat-visibility'))
        end
        local child = entry(tag == 'param' and 'cat-param-entry' or 'cat-field-entry', true, true)
        addChild(child)
    elseif tag == 'return' then
        finish, previous = list(annotation, previous, finish, function () return entry('cat-return-entry', false) end)
    elseif tag == 'generic' then
        finish, previous = list(annotation, previous, finish, function () return entry('cat-type-parameter', true) end)
    elseif tag == 'overload' or tag == 'as' then
        addChild(expression(1))
    elseif tag == 'type' or tag == 'vararg' then
        finish, previous = list(annotation, previous, finish)
        if tag == 'type' and (not ast.first[annotation] or attributes and not ast.next[attributes]) then
            report('expected-cat-type', nil, finish)
        end
    elseif tag == 'operator' then
        local name = identifier('cat-operator-name')
        if name then
            addChild(name)
            ast.data[annotation] = ast.data[name]
            addChild(functionType(finish, finish, nil, nil, true))
        end
    elseif tag == 'diagnostic' then
        parseDiagnostic()
    elseif tag == 'import' then
        addChild(identifier('cat-import-library', true))
        local quote, _, position = peek()
        if position and (quote == '"' or quote == "'") then
            local value, ending = lexer:scanShortString(text, position, quote, minor, function (code, symbol, at)
                report(code == 'unfinished-string' and 'unfinished-cat-string' or code, symbol, offset + at)
            end)
            tokens:fastForward(ending)
            addChild(add('cat-import-source', offset + position, offset + ending, value))
        end
        if consume('as') then
            local star = consume('*')
            if star then
                addChild(add('cat-import-star', star - 1, star))
            else
                addChild(identifier('cat-import-namespace'))
            end
        elseif consume('{') then
            while true do
                local item = identifier('cat-import-name', true)
                if not item then break end
                addChild(item)
                if consume('as') then
                    local alias = identifier('cat-import-as')
                    if alias then
                        ast.first[item] = alias
                        local _, ending = guide.getRange(ast, alias)
                        finish = ending
                    end
                end
                if not consume(',') then break end
            end
            finish = expect('}', 'expected-cat-type-delimiter', finish)
        end
    elseif tag == 'see' then
        local _, _, position = tokens:peek()
        local name = position and text:match('^[%a\128-\255_][%w\128-\255_%.%*%-]*', position + 1)
        if name then
            addChild(add('cat-see-name', offset + position, offset + position + #name, name))
        end
    elseif tag == 'cast' then
        parseCast()
    elseif tag == 'reads' then
        local function parameter()
            local name, kind, position = peek()
            if kind ~= 'Word' or not position then return nil end
            tokens:next()
            return add('cat-entry-name', offset + position, offset + position + #name, name)
        end
        local target = parameter()
        addChild(target)
        local opening = target and consume('[')
        local token = peek()
        local key = opening and expression(1)
        if not key then
            report('expected-cat-read-source', token, opening or finish)
        else
            local closing = consume(']')
            if closing then
                addChild(key)
                finish = closing
            else
                local _, ending = guide.getRange(ast, key)
                finish = expect(']', 'expected-cat-close-bracket', ending)
            end
        end
    elseif tag == 'writes' then
        addChild(identifier('cat-entry-name'))
        if peek() == '[' and tokens:peek(1) ~= ']' then
            local errors = #ast.errors
            local field = entry('cat-table-field', true)
            if field and #ast.errors == errors then
                local start, ending = guide.getRange(ast, field)
                local value = ast.next[ast.first[field]]
                if value and ast.kind[value] ~= 'cat-implicit-unknown' then
                    local record = add('cat-table', start, ending)
                    ast.first[record] = field
                    addChild(record)
                else
                    report('expected-cat-type', nil, ending)
                end
            end
        else
            local opening = consume('[')
            if opening then
                local closing = expect(']', 'expected-cat-close-bracket', opening)
                addChild(add('cat-write-element', opening - 1, closing, '[]'))
            end
            local colon = consume(':')
            local value = colon and expression(1)
            if value then
                addChild(value)
            else
                report('expected-cat-type', nil, colon or finish)
            end
        end
    elseif tag == 'declareclass' then
        addChild(identifier('cat-entry-name'))
        local colon = consume(':')
        if colon then
            local base = expression(1)
            if not base then report('expected-cat-type', nil, colon) end
            addChild(base)
        end
    elseif tag == 'async' then
        finish, previous = list(annotation, previous, finish, function () return identifier('cat-async-param') end)
    elseif tag == 'narrow' then
        addChild(identifier('cat-entry-name'))
        addChild(expression(1))
    else
        local _, _, position = tokens:peek()
        if position then
            local ending = (text:find('[\r\n]', position + 1) or #text + 1) - 1
            addChild(add('cat-payload', offset + position, offset + ending, text:sub(position + 1, ending)))
        end
    end
    local tailStart, tail = text:match('^[ \t]*[@#]?[ \t]*()([^\r\n]*)', (headerTail or finish - offset) + 1)
    tail = tail?:gsub('[ \t]+$', '')
    if tailStart and tail and tail ~= '' then
        local ending = finish
        addChild(add('cat-tail', offset + tailStart - 1, offset + tailStart + #tail - 1, tail))
        if headerTail then finish = ending end
    end
    if ast.kind[annotation] ~= 'class' then
        guide.setRange(ast, annotation, start, finish)
    end
    return annotation
end

return { parse = parse }
