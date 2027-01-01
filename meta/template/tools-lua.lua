---@meta _

---#DES('Lua.ByteLength', false)
--[[@@@ alias(transparent) Lua.ByteLength<S: string|number|table>
    local text = S:literal()
    if type(text) ~= 'string' then return lua.type 'integer' end
    return lua.value(#text)
]]

---#DES('Lua.Unpack', false)
--[[@@@ alias(transparent) Lua.Unpack<T: table, I: integer, J: integer?>
    local first = math.tointeger(I:literal())
    local last = math.tointeger(J:literal())
    return T:every(function (t)
        local n = t:len()
        local finish = last or n
        if not n and (not finish or not first) then
            local item, status = t:get(1)
            if item and first == 1 then return t end
            if item then return item:array() end
            if status == 'missing' then finish = 0 end
        end
        if not finish or not first then return lua.type('any'):array() end
        if finish < first then return lua.tuple {} end
        if first == 1 and finish == n then return t:slice(1) end
        local span = finish - first
        if span < 0 or span >= 256 then return lua.type('any'):array() end
        local result = {}
        for i = first, finish do
            local node, status = t:get(i)
            if status == 'missing' then node = lua.value(nil) end
            result[#result+1] = node or lua.type 'any'
        end
        return lua.tuple(result)
    end)
]]

---#DES('Lua.RawMember', false)
--[[@@@ alias(transparent) Lua.RawMember<T: table, K>
    local raw = T:raw()
    if not raw then return lua.type 'any' end
    local member, status = raw:get(K)
    if member then return member end
    if status == 'missing' then return lua.value(nil) end
    return lua.type 'any'
]]

---#DES('Lua.WithFallback', false)
--[[@@@ alias(transparent) Lua.WithFallback<T, F>
    return T:fallback(F)
]]

---#DES('Lua.WithMetatable', false)
--[[@@@ alias(transparent) Lua.WithMetatable<T, MT, F = never>
    local base, state = MT:raw():get('__index')
    if not base and state ~= 'missing' then
        base = F:valueType() ~= 'never' and F or lua.type 'any'
    end
    return T:fallback(base or lua.value(nil), MT)
]]

---#DES('Lua.MetatableOf', false)
--[[@@@ alias(transparent) Lua.MetatableOf<T, Raw = false>
    return T:every(function (t)
        local mt = t:metatable()
        if not mt then return lua.type('table') | lua.value(nil) end
        if Raw:literal() or mt:valueType() == 'nil' then return mt end
        local protected, state = mt:raw():get('__metatable')
        if state == 'missing' then return mt end
        if not protected then return lua.type 'any' end
        return protected:every(function (value)
            if value:valueType() == 'nil' then return mt end
            return value
        end)
    end)
]]

---#DES('Lua.Constructor', false)
--[[@@@ alias(transparent) Lua.Constructor<T: table, Method: string|integer, Fallback: function = never>
    local method, status = T:get(Method)
    if status == 'missing' then
        return Fallback:signature()
    end
    if not method then return nil end
    return method:signature { omitReceiver = true, returns = { T } }
]]

---#DES('Lua.Module', false)
--[[@@@ alias(transparent) Lua.Module<T: string>
    return lua.moduleReturn(T)
]]

---#DES('Lua.FileReturn', false)
--[[@@@ alias(transparent) Lua.FileReturn<T: string>
    return lua.fileReturn(T)
]]

---#DES('Lua.FileReturns', false)
--[[@@@ alias(transparent) Lua.FileReturns<T: string, Mode: 'b'|'t'|'bt'|'tb' = 'bt'>
    local mode = Mode:literal()
    if mode == 't' or mode == 'bt' or mode == 'tb' then
        local results = lua.fileReturns(T)
        if results then return results end
    end
    return lua.type('any'):array()
]]

---#DES('Lua.FileResult', false)
---@alias Lua.FileResult<T> [T] | [nil, string, integer]

---#DES('Lua.LoadResult', false)
---@alias Lua.LoadResult<R: table> [fun(...): (...R)] | [nil, string]

---#DES('Lua.FilePath', false)
--[[@@@ alias Lua.FilePath string
@definition
    return lua.findFiles(lua.text):map(lua.definition)
@hover
    local matches = lua.findFiles(lua.text)
    local description
    for i = 1, #matches do
        local item = matches[i].documentation
        description = description and markdown.concat(description, item) or item
    end
    if description then
        return { label = '文件', description = description }
    end
@completion
    local matches = lua.completeFiles(lua.prefix)
    local items = {}
    for i = 1, #matches do
        local match = matches[i]
        items[i] = {
            label = match.name,
            kind = lua.kind.File,
            detail = match.path,
            documentation = match.documentation,
        }
    end
    return items
]]

---#DES('Lua.ModName', false)
--[[@@@ alias Lua.ModName string
@definition
    return lua.findModules(lua.text):map(lua.definition)
@hover
    local matches = lua.findModules(lua.text)
    local description
    for i = 1, #matches do
        local item = matches[i].documentation
        description = description and markdown.concat(description, item) or item
    end
    if #matches > 0 then
        return { label = '模块', description = description }
    end
@completion
    local matches = lua.completeModules(lua.prefix)
    local items = {}
    for i = 1, #matches do
        local match = matches[i]
        items[i] = {
            label = match.name,
            kind = lua.kind.Module,
            detail = match.path,
            documentation = match.documentation,
        }
    end
    return items
]]

---@class Lua.DigitString: string
---#DES('Lua.PatternMode', false)
---@alias Lua.PatternMode 'find' | 'match' | 'iterate' | 'replace'

---#DES('Lua.PatternCaptures', false)
--[[@@@ alias(transparent) Lua.PatternCaptures<P: string|number, Mode: Lua.PatternMode, Plain: boolean = false, Init: integer = 1>
    local pattern = P:literal()
    local mode = Mode:literal()
    local text = lua.type 'string'
    local position = lua.type 'integer'
    local plain = Plain:literal()
    local function findResult(captures, tail)
        local pair = lua.tuple { position, position }
        local found = pair
        if captures and #captures > 0 then
            local all = { position, position }
            for i = 1, #captures do all[i+2] = captures[i] end
            found = lua.tuple(all)
            if plain ~= false then found = found | pair end
        end
        local missing = tail and lua.tuple { lua.value(nil), lua.value(nil) } or lua.tuple { lua.value(nil) }
        return lua.table {
            results = found | missing,
            tail = tail or lua.tuple {},
        }
    end
    local function dynamic()
        if mode == 'iterate' then return (text | position):array() end
        if mode == 'find' then return findResult(nil, lua.type('any'):array()) end
        return lua.type('any'):array()
    end
    if mode == 'find' and plain == true then return findResult() end
    if type(pattern) ~= 'string' or #pattern > 4096 then return dynamic() end

    local digits
    local function capture(start, group)
        local stop
        if pattern:sub(start, start + 1) == '%d' then
            stop = start + 2
        elseif pattern:sub(start, start + 4) == '[0-9]' then
            stop = start + 5
        else
            return text
        end
        if pattern:sub(stop, stop) == '+' then stop = stop + 1 end
        if group then
            if pattern:sub(stop, stop) ~= ')' then return text end
        elseif stop <= #pattern and (stop ~= #pattern or pattern:sub(stop) ~= '$') then
            return text
        end
        digits = digits or lua.type 'Lua.DigitString'
        return digits
    end
    local fields = {}
    local depth = 0
    local anchored = pattern:sub(1, 1) == '^'
    local nullable = true
    local coversAll = false
    local i = anchored and 2 or 1
    while i <= #pattern do
        local ch = pattern:sub(i, i)
        i = i + 1
        local item = true
        if ch == '%' then
            local escape = pattern:sub(i, i)
            if escape == '' then return dynamic() end
            i = i + 1
            if escape == 'b' then
                if i + 1 > #pattern then return dynamic() end
                i = i + 2
                nullable = false
            elseif escape == 'f' then
                if pattern:sub(i, i) ~= '[' then return dynamic() end
                nullable = false
            elseif escape >= '0' and escape <= '9' then
                nullable = false
            end
        elseif ch == '[' then
            if pattern:sub(i, i) == '^' then i = i + 1 end
            repeat
                i = i + (pattern:sub(i, i) == '%' and 2 or 1)
                if i > #pattern then return dynamic() end
            until pattern:sub(i, i) == ']'
            i = i + 1
        elseif ch == '(' then
            item = false
            if #fields == 32 then return dynamic() end
            if pattern:sub(i, i) == ')' then
                fields[#fields+1] = position
                i = i + 1
            else
                fields[#fields+1] = capture(i, true)
                depth = depth + 1
            end
        elseif ch == ')' then
            item = false
            if depth == 0 then return dynamic() end
            depth = depth - 1
        elseif ch == '$' and i > #pattern then
            item = false
            if anchored and not coversAll then nullable = false end
        end
        if item then
            local suffix = pattern:sub(i, i)
            if suffix == '*' or suffix == '-' or suffix == '?' then
                if ch == '.' and suffix ~= '?' then coversAll = true end
                i = i + 1
            else
                nullable = false
                if suffix == '+' then i = i + 1 end
            end
        end
    end
    if depth ~= 0 then return dynamic() end
    if mode == 'find' then return findResult(fields) end
    if #fields == 0 then
        fields[1] = capture(anchored and mode ~= 'iterate' and 2 or 1, false)
    end
    local result = lua.tuple(fields)
    if mode == 'match' then
        local init = Init:literal()
        if nullable and type(init) == 'number' and init <= 1 then return result end
        return result | lua.tuple { lua.value(nil) }
    end
    return result
]]

--[[@@@function luaPackFormat(fmt: string)
    if type(fmt) ~= 'string' or #fmt > 4096 then return nil end
    local items = {}
    local maxAlign = 1
    local i = 1
    while i <= #fmt and fmt:byte(i) ~= 0 do
        local first = i
        local option = fmt:sub(i, i)
        local align = option == 'X'
        if align then
            i = i + 1
            option = fmt:sub(i, i)
            if not option:find('[bBhHlLjJTiIfdnxs]') then
                local last = fmt:match('^c%d*()', i)
                return nil, first, last and last - 1 or math.min(#fmt, i), "Invalid alignment option after 'X'."
            end
        end
        i = i + 1
        local width
        if option:find('[iIcs!]') then
            local digits = fmt:match('^%d*', i)
            i = i + #digits
            width = tonumber(digits)
            if option == 'c' then
                if not width then return nil, first, i - 1, "Missing width for 'c'." end
            elseif width and (width < 1 or width > 16) then
                return nil, first, i - 1, 'Width must be between 1 and 16.'
            end
        elseif option == 'b' or option == 'B' then
            width = 1
        end
        local kind
        if option:find('[bBhHlLjJTiI]') then
            kind = 'integer'
        elseif option:find('[fdn]') then
            kind = 'number'
        elseif option:find('[czs]') then
            kind = 'string'
        elseif option == '!' then
            maxAlign = width
        elseif not option:find('[<>=x ]') then
            return nil, first, i - 1, 'Unknown pack format option.'
        end
        if width and maxAlign and option ~= '!' and option ~= 'c' then
            local size = math.min(width, maxAlign)
            if size & (size - 1) ~= 0 then
                return nil, first, i - 1, 'Alignment must be a power of two.'
            end
        end
        if kind and not align then
            if #items >= 256 then return nil end
            items[#items+1] = { kind = kind, option = option, width = width, first = first, last = i - 1 }
        end
    end
    return items
]]

---#DES('Lua.UnpackResults', false)
--[[@@@ alias(transparent) Lua.UnpackResults<F: string>
    local items = luaPackFormat(F:literal())
    if not items then return lua.type('any'):array() end
    local fields = {}
    for i, item in ipairs(items) do
        fields[i] = lua.type(item.kind)
    end
    fields[#fields+1] = lua.type 'integer'
    return lua.tuple(fields)
]]

---#DES('Lua.StringBytes', false)
--[[@@@ alias(transparent) Lua.StringBytes<S: string|number, I: integer, J: integer>
    local text = S:literal()
    local first = math.tointeger(I:literal())
    local last = math.tointeger(J:literal())
    if type(text) ~= 'string' or not first or not last then return lua.type('integer'):array() end
    if first < 0 then first = #text + first + 1 end
    if last < 0 then last = #text + last + 1 end
    first = math.max(first, 1)
    last = math.min(last, #text)
    if last < first then return lua.tuple {} end
    if last - first >= 256 then return lua.type('integer'):array() end
    local bytes = {}
    for i = first, last do
        bytes[#bytes+1] = lua.value(text:byte(i))
    end
    return lua.tuple(bytes)
]]

---#DES('Lua.Select', false)
--[[@@@ alias(transparent) Lua.Select<I: integer, T: table>
    local index = math.tointeger(I:literal())
    if index == 1 then return T end
    if not index or index == 0 then return lua.type('any'):array() end
    return T:every(function (t)
        local n = t:len()
        if n and index < -n then return lua.type('any'):array() end
        local result = t:slice(index)
        if result then return result end
        if index > 0 and not t:get(2) then return t end
        local tail = index > 0 and t:get(index)
        if tail and not t:get(index + 1) then return tail:array() end
        return lua.type('any'):array()
    end)
]]

---#DES('Lua.NumberFromText', false)
--[[@@@ alias(transparent) Lua.NumberFromText<S, B: integer? = nil>
    local text = S:literal()
    local plain = B:valueType() == 'nil'
    if plain and type(text) ~= 'string' then
        local kind = S:valueType()
        if kind == 'Lua.DigitString' then return lua.type 'number' end
        if kind == 'integer' or kind == 'float' or kind == 'number' then return S end
        if kind == 'nil' or kind == 'boolean' or kind == 'table' or kind == 'function' or kind == 'thread' then
            return lua.value(nil)
        end
    end
    local base = plain and 10 or math.tointeger(B:literal())
    local function fallback()
        local failed = lua.value(nil)
        if type(text) ~= 'string' then failed = failed:maybe() end
        return lua.type(plain and 'number' or 'integer') | failed
    end
    if type(text) ~= 'string' or #text > 64 or not base or base < 2 or base > 36 then
        return fallback()
    end
    local sign, digits = text:match('^%s*([+-]?)([a-zA-Z0-9]+)%s*$')
    if not digits then return fallback() end
    local value = 0
    for i = 1, #digits do
        local digit = tonumber(digits:sub(i, i), base)
        if not digit then return fallback() end
        value = value * base + digit
        if value > 0xffffff then return fallback() end
    end
    return lua.value(sign == '-' and -value or value)
]]

---@class (shape) Lua.DebugInfo
---@field name?           string
---@field namewhat        string
---@field source          string
---@field short_src       string
---@field linedefined     integer
---@field lastlinedefined integer
---@field what            string
---@field currentline     integer
---#if VERSION >= 5.2 then
---@field istailcall      boolean
---#end
---@field nups            integer
---#if VERSION >= 5.2 or JIT then
---@field nparams         integer
---@field isvararg        boolean
---#end
---@field func            function
---#if VERSION >= 5.4 then
---@field ftransfer       integer
---@field ntransfer       integer
---#end
---#if VERSION >= 5.5 then
---@field extraargs       integer
---#end
---@field activelines?    table

---#DES('Lua.DebugInfoFor', false)
--[[@@@ alias(transparent) Lua.DebugInfoFor<W: string>
    if not cache.fields then
        local info = lua.type 'Lua.DebugInfo'
        if not info then return nil end
        local keys = {
            S = lua.value 'source' | lua.value 'short_src' | lua.value 'what'
              | lua.value 'linedefined' | lua.value 'lastlinedefined',
            l = lua.value 'currentline',
            u = lua.value 'nups' | lua.value 'nparams' | lua.value 'isvararg',
            n = lua.value 'name' | lua.value 'namewhat',
            r = lua.value 'ftransfer' | lua.value 'ntransfer',
            t = lua.value 'istailcall' | lua.value 'extraargs',
            L = lua.value 'activelines',
            f = lua.value 'func',
        }
        local fields = {}
        for field in info:fields() do
            for flag, names in pairs(keys) do
                if field:matchesKey(names) then
                    fields[#fields+1] = { flag = flag, field = field }
                    break
                end
            end
        end
        if #fields == 0 then return nil end
        cache.fields = fields
    end
    local what = W:literal()
    local result = {}
    for _, entry in ipairs(cache.fields) do
        if type(what) ~= 'string' then
            result[#result+1] = entry.field:optional()
        elseif what:find(entry.flag, 1, true) then
            result[#result+1] = entry.field
        end
    end
    return lua.record(result)
]]

---#DES('Lua.ReadResults', false)
--[[@@@ alias(transparent) Lua.ReadResults<F: table, Iterate: boolean = false>
    local text = lua.type 'string'
    local num = lua.type 'number'
    local empty = lua.value(nil)
    local iterate = Iterate:literal()
    return F:every(function(formats)
        local n = formats:len()
        if not n or n > 32 then return lua.type('any'):array() end
        local result
        if not iterate then
            result = lua.tuple { empty, text, lua.type 'integer' }
        end
        local prefix = {}
        for i = 1, math.max(n, 1) do
            local mode
            if n == 0 then
                mode = '*l'
            else
                local format = formats:get(i)
                if not format then return lua.type('any'):array() end
                mode = format:literal()
                if mode == nil and format:valueType() == 'integer' then mode = 0 end
            end
            if mode ~= '*a' and mode ~= 'a' then
                prefix[i] = empty
                local stopped = lua.tuple(prefix)
                result = result and result | stopped or stopped
            end
            if mode == '*n' or mode == 'n' then
                prefix[i] = num
            elseif mode == nil then
                prefix[i] = text | num
            else
                prefix[i] = text
            end
        end
        local success = lua.tuple(prefix)
        return result and success | result or success
    end)
]]

---#DES('Lua.UTF8Results', false)
--[[@@@ alias(transparent) Lua.UTF8Results<S: string, I: integer, J: integer, Lax: boolean, Count: boolean>
    local text = S:literal()
    local first = math.tointeger(I:literal())
    local last = math.tointeger(J:literal())
    local counting = Count:literal()
    local function fallback()
        local int = lua.type 'integer'
        if counting then return lua.tuple { int } | lua.tuple { lua.value(nil), int } end
        return int:array()
    end
    if type(text) ~= 'string' or not first or not last then return fallback() end
    if first < 0 then first = #text + first + 1 end
    if last < 0 then last = #text + last + 1 end
    if first < 1 or last > #text or counting and first > #text + 1 then return fallback() end
    if first > last then
        if counting then return lua.tuple { lua.value(0) } end
        return lua.tuple {}
    end
    if last - first >= 4096 then return fallback() end
---#if VERSION <= 5.3 then
    local lax = true
---#else
    local lax = Lax:literal()
---#end
    local n, invalid = utf8.len(text, first, last, lax)
---#if VERSION <= 5.3 then
    local slice = text:sub(first, last + 1)
    local outside = math.min(slice:find('[\245-\255]') or math.huge, slice:find('\244[\144-\191]') or math.huge)
    if outside <= last - first + 1 and (not invalid or first + outside - 1 < invalid) then
        invalid = first + outside - 1
    end
---#end
    if invalid then
        if not counting then return fallback() end
        if lax == nil then
            local _, other = utf8.len(text, first, last, true)
            if other ~= invalid then return fallback() end
        end
        return lua.tuple { lua.value(nil), lua.value(invalid) }
    end
    if counting then return lua.tuple { lua.value(n) } end
    if n > 256 then return fallback() end
    local points = { utf8.codepoint(text, first, last, lax) }
    for i = 1, n do points[i] = lua.value(points[i]) end
    return lua.tuple(points)
]]
