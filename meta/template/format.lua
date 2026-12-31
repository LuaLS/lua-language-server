---@meta _

--[[@@@diagnostic cats-invalid-format-tag { status = 'Any' }
    for func, tag in functionsWithTag('Lua.Format') do
        if not func:paramIndex(tag.text) then
            push(tag, 'Unknown format parameter.')
        end
    end
]]

--[[@@@diagnostic type-invalid-format { status = 'Any' }
    local function signed32(n)
        return (n & 0xffffffff) - ((n & 0x80000000) << 1)
    end

    local function fits(item, n, bytes)
        local width = item.width
        if not width or width >= bytes then return true end
        if item.option == 'B' or item.option == 'I' then
            return n >= 0 and n < 1 << (8 * width)
        end
        local limit = 1 << (8 * width - 1)
        return n >= -limit and n < limit
    end

    local function problem(item, arg)
        local value = arg:viewLiteral()
        local kind = type(value)
        if value == nil then kind = arg:valueType() end
        local object = kind == 'table' or kind == 'function' or kind == 'thread'
                    or kind == 'userdata' or kind == 'lightuserdata'
        if item.kind == 'literal' then
            if object then return 'Expected a value with a Lua literal representation.' end
            return
        end
        if object or kind == 'nil' or kind == 'boolean' then
            if item.kind == 'integer' or item.kind == 'number' then return 'Expected a number.' end
            return 'Expected a string or number.'
        end
        if value == nil or item.kind == 'text' then return end
        local option, width = item.option, item.width
        if item.kind == 'string' then
            if kind == 'number' then
                local n = math.tointeger(value)
                if not n or n ~= signed32(n) then return end
                value = n
            end
            local text = tostring(value)
            if option == 'z' and text:find('\0', 1, true) then
                return 'String contains a zero byte.'
            end
            if option == 'c' and #text > width
            or option == 's' and width and width < 8 and #text >= 1 << (8 * width) then
                return 'String exceeds the available byte count.'
            end
            return
        end
        if not option and kind == 'string' then
            if #value > 4096 then return end
---#if VERSION == 5.1 and not JIT then
            local zero = value:find('\0', 1, true)
            if zero then value = value:sub(1, zero - 1) end
            if value:find('^%s*[+-]?[Nn][Aa][Nn]%([%w_]*%)%s*$') then return end
---#end
        end
        local number = tonumber(value)
        if not number then
            if not option and kind == 'string' then
                if value:find(',', 1, true) and tonumber((value:gsub(',', '.', 1))) then return end
---#if VERSION == 5.1 then
                local word = value:match('^%s*[+-]?(%a+)%s*$')?:lower()
                if word == 'inf' or word == 'infinity' or word == 'nan' then return end
---#end
---#if JIT then
                if value:find('^%s*[+-]?0[bB][01]+%s*$') then return end
---#end
            end
            return 'Expected a number.'
        end
        if item.kind ~= 'integer' then return end
        local n = math.tointeger(number)
        if n and fits(item, n, 8) then return end
        local narrow
        local hex = kind == 'string' and value:find('^%s*[+-]?0[xX]%x+%s*$')
                 or kind == 'number' and not arg:viewCode()?:find('^%s*[+-]?%d+%s*$')
        if n and hex then
            narrow = signed32(n)
        elseif not n then
            local rounded = string.unpack('f', string.pack('f', number))
            narrow = math.tointeger(rounded)
        else
            narrow = n
        end
        if narrow and narrow == signed32(narrow) and fits(item, narrow, 4) then return end
        if not n then return 'Expected an integer.' end
        return 'Integer overflow.'
    end

    local function checkArgument(call, index, item)
        local arg = call:arg(index)
        if not arg then return end
        local reason
        for branch in arg:each() do
            reason = problem(item, branch)
            if not reason then return end
        end
        if reason then push(arg:range(), reason) end
    end

    local function formatLiteral(fmt)
        if not fmt then return end
        local literal
        for branch in fmt:each() do
            local value = branch:viewLiteral()
            if type(value) ~= 'string' or literal and literal ~= value then return end
            literal = value
        end
        return literal
    end

    local number = { kind = 'number' }
---#if VERSION >= 5.3 then
    local integer = { kind = 'integer' }
---#else
    local integer = number
---#end
    local formats = {
        a = number, A = number, e = number, E = number, f = number, g = number, G = number,
        c = integer, d = integer, i = integer, o = integer, u = integer, x = integer, X = integer,
---#if VERSION >= 5.3 then
        q = { kind = 'literal' },
---#elseif not JIT then
        q = { kind = 'text' },
---#end
---#if VERSION == 5.1 and not JIT then
        s = { kind = 'text' },
---#end
    }

    local function checkFormat(call, tag)
        local fmt, index = call:arg(tag.text)
        local value = formatLiteral(fmt)
        if not value then return end
        local _, max = call:argCount()
        local cursor = 1
        while true do
            local first = value:find('%', cursor, true)
            if not first then return end
            if value:sub(first + 1, first + 1) == '%' then
                cursor = first + 2
            else
                local _, last, option = value:find('^%%[ #+%-0]*%d?%d?%.?%d?%d?([aAcdeEfgGiopqsuxX])', first)
                if not last then return end
                index = index + 1
                if index > max then
                    local span = fmt:literalRange(first, last)
                    local diagnostic = push(span or fmt:range(), 'Missing argument for format specifier.')
                    if not span then
                        local source = fmt:literalSource()?:literalRange(first, last)
                        if source then diagnostic:related(source, 'Format specifier.') end
                    end
                elseif formats[option] and #value <= 4096 then
                    checkArgument(call, index, formats[option])
                end
                cursor = last + 1
            end
        end
    end

    for call, tag in callsWithTag('Lua.Format') do
        checkFormat(call, tag)
    end

    if not luaPackFormat then return end
    local function checkPack(call, tag)
        local fmt, index = call:arg(tag.text)
        local literal = formatLiteral(fmt)
        if not literal then return end
        local function report(first, last, message)
            local span = fmt:literalRange(first, last)
            local diagnostic = push(span or fmt:range(), message)
            if not span then
                local source = fmt:literalSource()?:literalRange(first, last)
                if source then diagnostic:related(source, 'Pack format option.') end
            end
        end
        local items, first, last, message = luaPackFormat(literal)
        if not items then
            if message then report(first, last, message) end
            return
        end
        local _, max = call:argCount()
        for i, item in ipairs(items) do
            if index + i > max then
                report(item.first, item.last, 'Missing argument for pack format option.')
                return
            end
            checkArgument(call, index + i, item)
        end
    end

    for call, tag in callsWithTag('Lua.Pack') do
        checkPack(call, tag)
    end
]]
