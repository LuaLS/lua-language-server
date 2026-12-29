local M = {}

local lengthBase = {
    3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
    35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258,
}
local distanceBase = {
    1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
    257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
}
local order = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 }
local chars = {}
for i = 0, 255 do chars[i] = string.char(i) end

local function decoder(lengths)
    local counts, first, nextCode = {}, {}, 0
    local max = 0
    for _, n in ipairs(lengths) do
        if n > 0 then
            counts[n] = (counts[n] or 0) + 1
            if n > max then max = n end
        end
    end
    for n = 1, max do
        first[n] = nextCode
        nextCode = nextCode + (counts[n] or 0)
        if nextCode > 1 << n then return nil end
        nextCode = nextCode << 1
    end
    local codes = {}
    for i, n in ipairs(lengths) do
        if n > 0 then
            codes[(1 << n) | first[n]] = i - 1
            first[n] = first[n] + 1
        end
    end
    return function (take)
        local code = 1
        for _ = 1, max do
            code = (code << 1) | take(1)
            local value = codes[code]
            if value then return value end
        end
        return nil
    end
end

local function fixed()
    local literals, distances = {}, {}
    for i = 0, 287 do
        literals[i+1] = i < 144 and 8 or i < 256 and 9 or i < 280 and 7 or 8
    end
    for i = 1, 32 do distances[i] = 5 end
    return decoder(literals), decoder(distances)
end

local fixedLiteral, fixedDistance = fixed()

local function dynamic(take)
    local nl, nd, nc = take(5) + 257, take(5) + 1, take(4) + 4
    if nl > 286 or nd > 32 then return nil end
    local sizes = {}
    for i = 1, 19 do sizes[order[i]+1] = i <= nc and take(3) or 0 end
    local read = decoder(sizes)
    if not read then return nil end
    local lengths = {}
    while #lengths < nl + nd do
        local value = read(take)
        if not value then return nil end
        local count = 1
        if value == 16 then
            if #lengths == 0 then return nil end
            count, value = take(2) + 3, lengths[#lengths]
        elseif value == 17 then
            count, value = take(3) + 3, 0
        elseif value == 18 then
            count, value = take(7) + 11, 0
        end
        if #lengths + count > nl + nd then return nil end
        for _ = 1, count do lengths[#lengths+1] = value end
    end
    if lengths[257] == 0 then return nil end
    local distances = table.move(lengths, nl + 1, nl + nd, 1, {})
    for i = nl + 1, nl + nd do lengths[i] = nil end
    return decoder(lengths), decoder(distances)
end

--- 解码一个限定长度的 RFC 1951 数据流，保留最近 32 KiB 供重叠复制。
---@param data string
---@param expected integer
---@return string?
function M.decode(data, expected)
    local pos, bits, buffer = 1, 0, 0
    local function take(n)
        while bits < n do
            buffer = buffer | ((data:byte(pos) or 0) << bits)
            bits = bits + 8
            pos = pos + 1
        end
        local value = buffer & ((1 << n) - 1)
        buffer = buffer >> n
        bits = bits - n
        return value
    end
    local chunks, window = {}, {}
    local size = 0
    local function emit(c)
        size = size + 1
        local slot = ((size - 1) & 32767) + 1
        window[slot] = c
        if slot == 32768 then chunks[#chunks+1] = table.concat(window) end
    end
    local last
    repeat
        last = take(1)
        local kind = take(2)
        if kind == 0 then
            bits, buffer = 0, 0
            local n, inverse = take(16), take(16)
            if (n ~ inverse) ~= 65535 or pos + n > #data + 1 or size + n > expected then return nil end
            for _ = 1, n do emit(chars[take(8)]) end
        elseif kind == 1 or kind == 2 then
            local literal, distance = fixedLiteral, fixedDistance
            if kind == 2 then literal, distance = dynamic(take) end
            if not literal or not distance then return nil end
            while true do
                local code = literal(take)
                if not code or code > 285 or pos > #data + 1 then return nil end
                if code == 256 then break end
                if code < 256 then
                    if size == expected then return nil end
                    emit(chars[code])
                else
                    local n = lengthBase[code-256]
                    if code >= 265 and code < 285 then n = n + take((code - 261) // 4) end
                    local d = distance(take)
                    if not d or d > 29 then return nil end
                    local offset = distanceBase[d+1]
                    if d >= 4 then offset = offset + take(d // 2 - 1) end
                    if offset > size or size + n > expected then return nil end
                    for _ = 1, n do emit(window[((size - offset) & 32767) + 1]) end
                end
            end
        else
            return nil
        end
    until last == 1
    if size ~= expected or pos ~= #data + 1 then return nil end
    chunks[#chunks+1] = table.concat(window, '', 1, size & 32767)
    return table.concat(chunks)
end

return M
