local prefix = [[
---@class Request
---@field id integer
---@param name string
---@param callback fun(owner: integer, data: table)
local function register(name, callback) end
]]

---@async
local function check(code, expected)
    TEST_FRAME(prefix .. code, function (_, uri, scope)
        local text = assert(scope:getDocument(uri)).text
        for part, label in pairs(expected) do
            local offset = assert(text:find(part, 1, true), part)
            local hover = assert(ls.feature.hover(uri, offset), part)
            assert(hover.value:find(label, 1, true), part .. '\n' .. hover.value)
        end
    end)
end

check([[
register('load',
    ---@param data Request
    ---@return string
    function (owner, data)
        local actor = owner
        local payload = data
        local id = data.id
        return 'ok'
    end
)
]], { ['actor ='] = 'integer', ['payload ='] = 'Request', ['id ='] = 'integer', ['data)'] = 'Request' })

check([[
register('save',
    ---@param data Request
    function (_, data)
        local payload = data
        register('nested', function (_, data)
            local nested = data
        end)
    end
)
]], { ['payload ='] = 'Request', ['nested ='] = 'table' })

check([[
register('skip', ---@param data Request
    function (_, data)
        local trailing = data
    end
)
register('blank',
    ---@param data Request

    function (_, data)
        local separated = data
    end
)
register(
    ---@param data Request
    'first',
    function (_, data)
        local later = data
    end
)
]], { ['trailing ='] = 'table', ['separated ='] = 'table', ['later ='] = 'table' })

check([[
register('event',
    ---@param owner any
    ---@param data { enabled: boolean }
    function (owner, data)
        local raw = owner
        local enabled = data.enabled
    end
)
]], { ['raw ='] = 'raw: any', ['enabled ='] = 'enabled: boolean' })

TEST_FRAME(prefix .. [[
---@param text string
local function accept(text) end
register('check',
    ---@return string
    ---@param data Request
    ---@return integer
    function (_, data)
        accept(data.id)
        return 'ok', false
    end
)
]], function (_, uri, scope)
    local text = assert(scope:getDocument(uri)).text
    local found = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-param-mismatch' or diag.code == 'type-return-mismatch' then
            found[diag.code] = text:sub(diag.start + 1, diag.finish)
        end
    end
    lt.assertEquals(found, { ['type-param-mismatch'] = 'data.id', ['type-return-mismatch'] = 'false' })
end)

check([[
local function consume(fn) end
consume(
    ---@vararg string
    function (...)
        local head = ...
    end
)
]], { ['head ='] = 'string' })

check([[
---@generic T
---@param f T
---@return T
local function wrap(f) return f end
---@return number
local wrapped = wrap(
    ---@param data Request
    function (data)
        local payload = data
        return 1
    end
)
local result = wrapped({})
]], { ['payload ='] = 'Request', ['result ='] = 'result: number' })

check([[
---@generic F
---@param f F
---@return F
local function wrap(f) return f end
local identity = wrap(
    ---@generic T
    ---@param value T
    ---@return T
    function (value) return value end
)
local answer = identity(42)
]], { ['answer ='] = 'answer: 42' })
