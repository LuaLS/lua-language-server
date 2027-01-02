---#LIBRARY 'JIT'
---@meta bit

---@version JIT
---@class Lua.BitLib
bit = {}

---@param x integer
---@return integer y
---@nodiscard
function bit.tobit(x) end

---@param x  integer
---@param n? integer
---@return string y
---@nodiscard
function bit.tohex(x, n) end

---@param x integer
---@return integer y
---@nodiscard
function bit.bnot(x) end

--[[@@@ alias(local, transparent) Lua.BitOr<X: integer, Rest: table>
    local function operand(node)
        local value = node and node:literal()
        if math.type(value) == 'integer' and value >= -0x80000000 and value <= 0xffffffff then
            return value
        end
    end
    local result = operand(X)
    local length = Rest:len()
    if not result or not length then return lua.type 'integer' end
    for index = 1, length do
        local value = operand(Rest:get(index))
        if not value then return lua.type 'integer' end
        result = result | value
    end
    result = result & 0xffffffff
    if result >= 0x80000000 then result = result - 0x100000000 end
    return lua.value(result)
]]

---@generic X: integer, ...Rest: integer
---@param x X
---@param ...Rest
---@return Lua.BitOr<X, Rest> y
---@nodiscard
function bit.bor(x, ...) end

---@param x   integer
---@param ... integer
---@return integer y
---@nodiscard
function bit.band(x, ...) end

---@param x   integer
---@param ... integer
---@return integer y
---@nodiscard
function bit.bxor(x, ...) end

---@param x integer
---@param n integer
---@return integer y
---@nodiscard
function bit.lshift(x, n) end

---@param x integer
---@param n integer
---@return integer y
---@nodiscard
function bit.rshift(x, n) end

---@param x integer
---@param n integer
---@return integer y
---@nodiscard
function bit.arshift(x, n) end

---@param x integer
---@param n integer
---@return integer y
---@nodiscard
function bit.rol(x, n) end

---@param x integer
---@param n integer
---@return integer y
---@nodiscard
function bit.ror(x, n) end

---@param x integer
---@return integer y
---@nodiscard
function bit.bswap(x) end

return bit
