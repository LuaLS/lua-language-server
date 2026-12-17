---@meta _

--[[@@@diagnostic invalid-format-tag { status = 'Any', group = 'luadoc' }
for func, tag in functionsWithTag('$Format') do
    if not func:paramIndex(tag.text) then
        push(tag, 'Unknown format parameter.')
    end
end
]]

--[[@@@diagnostic invalid-format { status = 'Any', group = 'type-check' }
for call, tag in callsWithTag('$Format') do
    local arg, index = call:arg(tag.text)
    local value = arg?:asString()?:viewLiteral()
    if value then
        local _, max = call:argCount()
        local cursor = 1
        while true do
            local first = value:find('%', cursor, true)
            if not first then break end
            if value:sub(first + 1, first + 1) == '%' then
                cursor = first + 2
            else
                local _, last = value:find('^%%[ #+%-0]*%d*%.?%d*[aAcdeEfgGiopqsuxX]', first)
                if not last then break end
                index = index + 1
                if index > max then
                    local span = arg:literalRange(first, last)
                    local diagnostic = push(span or arg:range(), 'Missing argument for format specifier.')
                    if not span then
                        local source = arg:literalSource()?:literalRange(first, last)
                        if source then diagnostic:related(source, 'Format specifier.') end
                    end
                end
                cursor = last + 1
            end
        end
    end
end
]]
