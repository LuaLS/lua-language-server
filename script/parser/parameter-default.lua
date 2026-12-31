--- 读取参数默认值的展示文本，位置均为注解正文中的零基偏移。
---@param lexer Lexer
---@param tokens Lexer.Result
---@param text string
---@param minor integer
---@return ...[integer, integer, string] | ...[nil, nil, nil]
return function (lexer, tokens, text, minor)
    local restore = tokens:savePoint()
    tokens:next()
    local token, kind, start = tokens:peek()
    if not token or not start then
        restore()
        return nil, nil, nil
    end
    local invalid = false
    local function reject()
        invalid = true
    end
    local finish
    if token == '"' or token == "'" or token == '[' then
        local _, ending = lexer:scanString(text, tokens, token, start, minor, {}, reject)
        finish = ending
    elseif token == '{' then
        local _, ending = text:find('^%{[ \t]*%}', start + 1)
        finish = ending
        if finish then tokens:fastForward(finish) end
    elseif token == '`' then
        finish = text:find('`', start + 2, true)
        if finish then tokens:fastForward(finish) end
    elseif kind == 'Word' then
        finish = start + #token
        tokens:next()
        while tokens:peek() == '.' do
            tokens:next()
            local name, pos = tokens:consumeType('Word')
            if not name or not pos then
                invalid = true
                break
            end
            finish = pos + #name
        end
    else
        local number = text:match('^%-?[ \t]*()%.?%d', start + 1)
        if number then
            local _, _, ending = lexer:scanNumber(text, tokens, number - 1, true, reject)
            finish = ending
        end
    end
    local tail, tailKind = tokens:peek()
    if not finish or invalid or tail == 'and' or tail == 'or'
    or tail and tailKind ~= 'Word' and tailKind ~= 'NL'
    and tail ~= ')' and tail ~= ',' and tail ~= '#' and tail ~= '@' and tail ~= '--'
    and not text:find('^[ \t]*%-%-', finish + 1) then
        restore()
        return nil, nil, nil
    end
    local display = token == '`' and text:sub(start + 2, finish - 1) or text:sub(start + 1, finish)
    if token == '`' and not display:find('%S') then
        restore()
        return nil, nil, nil
    end
    return start, finish, display
end
