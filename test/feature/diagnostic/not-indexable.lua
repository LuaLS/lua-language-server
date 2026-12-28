local code = 'type-not-indexable'

---@async
local function check(text, expected, disabled, mode)
    TEST_FRAME(text, function (_, uri, scope)
        local found = {}
        lt.assertEquals(#scope.vm.files[uri].errors, 0, text)
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == code then
                found[#found+1] = text:sub(diag.start + 1, diag.finish)
            end
        end
        table.sort(found)
        table.sort(expected)
        lt.assertEquals(found, expected, text)
    end, {
        ['Lua.runtime.nonstandardSymbol'] = { '?.', '?:', '?[', '?(' },
        ['Lua.runtime.optionalChainMode'] = mode,
        ['Lua.diagnostics.disable'] = disabled and { code } or {},
    })
end

check([[
---@param read integer[]|false|nil
local function use(read)
    local x = read?[1]
    local y = read[1]
    if read then
        return read?[1], read[1]
    end
end
]], { 'read', 'read' })

check([[
---@param obj { child: { id: integer }, other: false }|false|nil
---@param flag boolean
local function use(obj, flag)
    local a = obj?.child.id
    local b = obj?['child'].id
    local c = obj.child
    local d = (obj?.child).id
    local e = obj?.other.id
    local f = obj?.other?.id
    local g = flag?.id
    local h = obj?[obj.child]
end
]], { 'obj', '(obj?.child)', 'obj?.other', 'flag' }, nil, 'falsy')

check([[
---@alias Source false|{ id: integer }
---@param src Source
local function test(src)
    if src == false then return end
    return src.id
end
---@param src Source
local function use(src)
    local x = src?.id
    local y = src and src.id
    src.id = 1
    src:run()
    src?:run()
end
]], { 'src', 'src', 'src', 'src' })

check([[
---@param n number
---@param i integer
---@param co thread
---@param ok boolean
local function use(n, i, co, ok)
    n.field = 1
    i[1] = 2
    co:resume()
    return ok?.id
end
local function f() end
local v = f.name
local b = false
local z = b?[1]
local x = (3.5).id
]], { 'n', 'i', 'co', 'ok', 'f', 'b', '(3.5)' })

check([[
---@param a any
---@param b unknown
---@param c userdata
---@param d string
---@param e table
---@param f integer[]?
local function use(a, b, c, d, e, f)
    return a.x, b.x, c.x, d:sub(1), e[1], f?[1], missing().x
end
---@diagnostic disable-next-line: type-not-indexable
local t = (false).x
if false then
    local v = (true).x
end
]], {})

check([[
---@class boolean
---@field marker integer
---@class integer: number
---@class number
---@field marker integer
---@class function
---@field marker integer
local function f() end
local a = (true).marker
local b = (1).marker
local c = f.marker
]], {})

check([[
local a = (false).id
]], {}, true)

check([[
Namespace = {}
---@type string
Namespace.first = nil
---@type number
Namespace.second = nil
local x = Namespace.first
]], {})

check([[
Factory = {}
function Factory() end
function Factory.new() end
]], { 'Factory' })
