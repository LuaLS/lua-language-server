TEST_HOVER([[
---@param mode 'r' | 'w'
---@param ... 'x' | 'y'
---@return 'ok' | 'fail' status
---@return ...: 'a' | 'b'
local function <?open?>(mode, ...) end
]], function (result)
    local text = assert(result).value
    assert(text:find([=[#### `mode`

- `'r'`
- `'w'`

#### `...(param)`

- `'x'`
- `'y'`

#### `status`

- `'ok'`
- `'fail'`

#### `...(return)`

- `'a'`
- `'b'`]=], 1, true), text)
end)

TEST_FRAME([[
--- 打开方式。
---@alias <?Mode?>
---|> 'r' # **读取**
---| 'w' # [写入](https://example.org)
---@param mode Mode
local function <?open?>(<?mode?>)
    return <?mode?>
end
---@type <?Mode?>
local <?m?>
]], function (marks, uri)
    for _, mark in ipairs(marks['?']) do
        local text = assert(ls.feature.hover(uri, mark[1])).value
        assert(text:find("- `'r'`" .. ls.locale.get('hover.choice.preferred') .. " — **读取**", 1, true), text)
        assert(text:find("- `'w'` — [写入](https://example.org)", 1, true), text)
        local _, count = text:gsub('打开方式。', '')
        assert(count == 1, text)
    end
end)

TEST_HOVER([[
---@param opt string # 参数说明
---|+ 'x' # **组合**
---| 'a`b' # 反引号
---@return true | false
local function <?take?>(opt) end
]], function (result)
    local text = assert(result).value
    assert(text:find("- `'x'`" .. ls.locale.get('hover.choice.combinable') .. " — **组合**", 1, true), text)
    assert(text:find("- ``'a`b'`` — 反引号", 1, true), text)
    assert(text:find('#### `return #1`\n\n- `true`\n- `false`', 1, true), text)
    assert(not text:find(' — 参数说明', 1, true), text)
end)

TEST_FRAME([[
---@alias Mode 'a' | 'b' | 'c' | 'd' | 'e'
---@param mode Mode
local function <?choose?>(mode) end
]], function (marks, uri)
    local offset = marks['?'][1][1]
    local first, level = ls.feature.helper.hoverAtLevel(uri, offset, 1)
    local text = assert(first).value
    assert(text:find("- `'b'`", 1, true) and not text:find("- `'c'`", 1, true), text)
    assert(text:find('...(+3)', 1, true), text)
    local full = assert(ls.feature.helper.hoverAtLevel(uri, offset, level)).value
    assert(full:find("- `'e'`", 1, true) and not full:find('...(+', 1, true), full)
end, { ['Lua.hover.maxTypes'] = 2 })

TEST_FRAME([[
---@param mode State
---@param key StateKey
local function <?send?>(mode, key) end
---@type State
local <?state?>
]], function (marks, uri, scope)
    local source = scope.uri / 'hover-states.lua'
    local text = [[
--- 消息状态
---@enum State
local State = {
    --- **有效**
    Active = 2,
    --- [失效](https://example.org)
    Inactive = 0,
    --- 备用
    Other = 0,
}

---@enum(key) StateKey
local Key = {
    --- 键说明
    Active = 1,
    Inactive = 2,
}
]]
    local file <close> = ls.file.setServerText(source, text)
    assert(scope:awaitSnapshot(source))
    for _, mark in ipairs(marks['?']) do
        local value = assert(ls.feature.hover(uri, mark[1])).value
        assert(value:find('- `2` — **有效**\n- `0` — [失效](https://example.org)\n  备用', 1, true), value)
        local _, count = value:gsub('%- `0`', '')
        lt.assertEquals(count, 1)
    end
    local offset = marks['?'][1][1]
    local first = assert(ls.feature.hover(uri, offset)).value
    assert(first:find("- `'Active'` — 键说明\n- `'Inactive'`", 1, true), first)
    file:setServerText((text:gsub('有效', '活跃')))
    assert(scope:awaitSnapshot(source))
    local updated = assert(ls.feature.hover(uri, offset)).value
    assert(updated:find('**活跃**', 1, true) and not updated:find('**有效**', 1, true), updated)
    scope.vm:publish(source, nil)
end)

TEST_FRAME([[
<?readMode?>('a')
]], function (marks, uri, scope)
    local source = scope.uri / 'hover-choice-api.lua'
    local file <close> = ls.file.setServerText(source, [[
--- 可用模式
---@alias (local) Choice
---| 'a' # [Alpha](https://example.org)
---| 'b' # **Beta**

--- 读取模式
---@param mode Choice
---@return Choice
function readMode(mode) end
]])
    assert(scope:awaitSnapshot(source))
    local result = assert(ls.feature.hover(uri, marks['?'][1][1]))
    assert(result.value:find('读取模式', 1, true), result.value)
    local _, count = result.value:gsub('可用模式', '')
    lt.assertEquals(count, 1)
    local _, rows = result.value:gsub('%- `\'a\'` — %[%a+%]', '')
    assert(rows == 2, result.value)
    local plain = assert(result.items[#result.items].plaintext)
    assert(plain:find("mode\n- 'a'", 1, true) and not plain:find('####', 1, true), plain)
    scope.vm:publish(source, nil)
end)

TEST_HOVER([[
---@type fun(mode: 'a' | 'b'): 'one' | 'two'
local <?convert?>
]], function (result)
    local text = assert(result).value
    assert(text:find("#### `mode`\n\n- `'a'`", 1, true), text)
    assert(text:find("#### `return #1`\n\n- `'one'`", 1, true), text)
end)

TEST_HOVER([[
---@alias A B
---@alias B A
---@type <?A?>
local v
]], function (result)
    assert(not result?.value:find('####', 1, true))
end)

TEST_HOVER([[
---@param mode 'a' | 'b' # 整个参数
---@param cb fun(opt: 'c' | 'd')
local function <?take?>(mode, cb) end
]], function (result)
    local text = assert(result).value
    assert(text:find("- `'a'`\n- `'b'`", 1, true), text)
    assert(not text:find(' — 整个参数', 1, true) and not text:find('#### `cb`', 1, true), text)
end)

TEST_HOVER([[
---@enum(key) <?Flags?>
local flags = {
    --- 显示说明
    ["with-dash"] = true,
    --- 隐藏说明
    Hidden = false,
}
]], function (result)
    local text = assert(result).value
    assert(text:find("- `'with-dash'` — 显示说明", 1, true), text)
    assert(text:find("- `'Hidden'` — 隐藏说明", 1, true), text)
end)

TEST_HOVER([[
---@param cb
---| `function(data) end` # **处理数据**
---| false # 禁用
local function <?listen?>(cb) end
]], function (result)
    local text = assert(result).value
    assert(text:find('- `function(data) end` — **处理数据**', 1, true), text)
    assert(text:find('- `false` — 禁用', 1, true), text)
end)

TEST_HOVER([[
---@alias Text
--- 第一行
---| '#' # 第二行
---| 'b'
---@type Text
local <?text?>
]], function (result)
    local text = assert(result).value
    assert(text:find("- `'#'` — 第一行\n  第二行", 1, true), text)
end)

do
    local literals = {}
    for i = 1, 256 do literals[i] = tostring(i) end
    local source = '---@alias Long ' .. table.concat(literals, '|') .. '\n---@param value Long\nlocal function <?f?>(value) end'
    TEST_FRAME(source, function (marks, uri)
        local offset = marks['?'][1][1]
        local hover, level = ls.feature.helper.hoverAtLevel(uri, offset, 1)
        local text = assert(hover).value
        assert(text:find('- `10`\n- ...(+246)', 1, true) and not text:find('- `11`', 1, true), text)
        local full = assert(ls.feature.helper.hoverAtLevel(uri, offset, level)).value
        assert(full:find('- `256`', 1, true) and not full:find('...(+', 1, true))
    end)
    for _, limit in ipairs { 0, -1 } do
        TEST_FRAME(source, function (marks, uri)
            local text = assert(ls.feature.hover(uri, marks['?'][1][1])).value
            assert(text:find('function f(value: Long)', 1, true))
            lt.assertEquals(text:find('- `256`', 1, true) ~= nil, limit == -1)
            assert(not text:find('...(+', 1, true))
        end, { ['Lua.hover.maxTypes'] = limit })
    end
end

TEST_FRAME([[
---@alias <?Special?> -1 | 0 | integer
---@type <?Special?>
local <?n?> = 1
]], function (marks, uri)
    for _, mark in ipairs(marks['?']) do
        local text = assert(ls.feature.hover(uri, mark[1])).value
        assert(text:find("- `-1`\n- `0`\n- `integer`", 1, true), text)
    end
end)

TEST_HOVER([[
---@alias Text 'string' | string | 'b'
---@param mode Text | string
---@param count integer | number
---@return Text
local function <?convert?>(mode, count) end
]], function (result)
    local hover = assert(result)
    local text = hover.value
    local row = "- `'string'`\n- `string`\n- `'b'`"
    assert(text:find('#### `mode`\n\n' .. row, 1, true), text)
    assert(text:find('#### `return #1`\n\n' .. row, 1, true), text)
    local _, count = text:gsub('%- `string`', '')
    lt.assertEquals(count, 2)
    assert(not text:find('#### `count`', 1, true), text)
    local plain = assert(hover.items[#hover.items].plaintext)
    assert(plain:find("mode\n- 'string'\n- string\n- 'b'", 1, true), plain)
end)

TEST_FRAME([[
---@alias One 1 | integer
---@type One
local <?n?>
]], function (marks, uri)
    local offset = marks['?'][1][1]
    local first, level = ls.feature.helper.hoverAtLevel(uri, offset, 1)
    local text = assert(first).value
    assert(text:find('- `1`\n- ...(+1)', 1, true), text)
    local full = assert(ls.feature.helper.hoverAtLevel(uri, offset, level)).value
    assert(full:find('- `1`\n- `integer`', 1, true), full)
end, { ['Lua.hover.maxTypes'] = 1 })

TEST_HOVER([[
---@alias Disabled false | boolean
---@type Disabled
local <?flag?>
]], function (result)
    local text = assert(result).value
    assert(text:find('- `false`\n- `boolean`', 1, true), text)
end)

TEST_FRAME([=[
--- Pick a mode.
---@param bar any This is the description
---           for bar.
---@param mode 'fast'|'safe' # Select a mode
--- by name.
local function <?pick?>(<?bar?>, mode)
    return <?bar?>
end
<?pick?>(0, 'safe')
]=], function (marks, uri)
    for index, mark in ipairs(marks['?']) do
        local hover = assert(ls.feature.hover(uri, mark[1]))
        local text = hover.value
        assert(text:find('This is the description for bar.', 1, true), text)
        local _, count = text:gsub('for bar%.', '')
        assert(count == 1, text)
        if index == 1 or index == 4 then
            assert(text:find('#### `bar`\n\nThis is the description for bar.', 1, true), text)
            assert(text:find("#### `mode`\n\nSelect a mode by name.\n\n- `'fast'`\n- `'safe'`", 1, true), text)
            local plain = assert(hover.items[#hover.items].plaintext)
            assert(plain:find('bar\nThis is the description for bar.', 1, true), plain)
        else
            assert(not text:find('Select a mode', 1, true), text)
        end
    end
end)

TEST_HOVER([=[
---@param source string # Use it like this.
---
---```lua
---local answer = 42
---print(answer)
---```
---@param size number # Limit
--- - in bytes
--- - optional
local function <?read?>(source, size) end
]=], function (result)
    local text = assert(result).value
    assert(text:find('Use it like this.\n\n```lua\nlocal answer = 42\nprint(answer)\n```', 1, true), text)
    assert(text:find('Limit\n- in bytes\n- optional', 1, true), text)
end)

TEST_FRAME([=[
---@param ... string # List of files
--- sent by the client.
local function <?collect?>(<?...?>)
    return <?...?>
end
]=], function (marks, uri)
    for _, mark in ipairs(marks['?']) do
        local text = assert(ls.feature.hover(uri, mark[1])).value
        assert(text:find('List of files sent by the client.', 1, true), text)
    end
end)

TEST_FRAME([=[
---@overload fun(value: string): number
---@param value number # A count
local function convert(value) return value end
<?convert?>(1)
<?convert?>('s')
]=], function (marks, uri)
    local first = assert(ls.feature.hover(uri, marks['?'][1][1])).value
    local second = assert(ls.feature.hover(uri, marks['?'][2][1])).value
    assert(first:find('A count', 1, true), first)
    assert(not second:find('A count', 1, true), second)
end)

TEST_FRAME([[
---@class Fast
---@class Safe
---@alias <?Mode?>
---| Fast # **Low latency**
---| Safe # Avoid data loss
---| Fast # Also for local use
---| Fast # **Low latency**
---@param mode <?Mode?>
local function <?set?>(<?mode?>) end
]], function (marks, uri)
    for _, mark in ipairs(marks['?']) do
        local hover = assert(ls.feature.hover(uri, mark[1]))
        local text = hover.value
        assert(text:find('- `Fast` — **Low latency**\n  Also for local use\n- `Safe` — Avoid data loss', 1, true), text)
        local _, count = text:gsub('%- `Fast`', '')
        lt.assertEquals(count, 1)
    end
end)

TEST_HOVER([[
---@class Fast
---@enum Mode
local modes = { First = 1, Second = 2 }
---@alias Option
---| 'Fast' # Name
---| Fast # Class
---| Mode # All modes
---| Mode.First # Unresolved
---| 1 # First value
---@param value Option
---@param other 'none' | Fast # Whole parameter
local function <?choose?>(value, other) end
]], function (result)
    local text = assert(result).value
    assert(text:find([=[- `'Fast'` — Name
- `Fast` — Class
- `Mode` — All modes
- `1` — First value
- `2`
- `Mode.First` — Unresolved]=], 1, true), text)
    assert(text:find("#### `other`\n\nWhole parameter\n\n- `'none'`", 1, true), text)
    assert(not text:find(' — Whole parameter', 1, true), text)
end)

TEST_FRAME([[
---@alias <?Argument?> string comment from alias
---@param arg <?Argument?>
local function <?use?>(<?arg?>)
    return <?arg?>
end
]], function (marks, uri)
    for index, mark in ipairs(marks['?']) do
        local text = assert(ls.feature.hover(uri, mark[1])).value
        local _, count = text:gsub('comment from alias', '')
        assert(count == 1, text)
        if index == 3 then
            assert(text:find('#### `arg`\n\ncomment from alias', 1, true), text)
        end
    end
end, { ['Lua.hover.maxTypes'] = 0 })

TEST_FRAME([[
---@param data RemoteArg?
---@param own RemoteArg # Use this here
local function <?read?>(<?data?>, <?own?>)
    return <?data?>, <?own?>
end
]], function (marks, uri, scope)
    local source = scope.uri / 'hover-alias-description.lua'
    local text = [[
---@alias RemoteArg string | number # **Remote note**
]]
    local file <close> = ls.file.setServerText(source, text)
    assert(scope:awaitSnapshot(source))
    for index, mark in ipairs(marks['?']) do
        local hover = assert(ls.feature.hover(uri, mark[1]))
        local value = hover.value
        if index == 1 then
            assert(value:find('#### `data`\n\n**Remote note**\n\n#### `own`\n\nUse this here', 1, true), value)
            assert(assert(hover.items[#hover.items].plaintext):find('data\n**Remote note**', 1, true))
        elseif index % 2 == 0 then
            assert(value:find('**Remote note**', 1, true) and not value:find('Use this here', 1, true), value)
        else
            assert(value:find('Use this here', 1, true) and not value:find('Remote note', 1, true), value)
        end
    end
    file:setServerText((text:gsub('Remote note', 'Updated note')))
    assert(scope:awaitSnapshot(source))
    local updated = assert(ls.feature.hover(uri, marks['?'][1][1])).value
    assert(updated:find('Updated note', 1, true) and not updated:find('Remote note', 1, true), updated)
    scope.vm:publish(source, nil)
end)

TEST_HOVER([[
---@alias Choice string # Choose a mode
---| 'a' # Alpha
---@alias Other integer # Number
---@alias Only
---| 'a' # Only choice
---@param mode Choice
---@param other Choice | Other
---@param single Only
local function <?read?>(mode, other, single) end
]], function (result)
    local value = assert(result).value
    assert(value:find("#### `mode`\n\nChoose a mode\n\n- `string`\n- `'a'` — Alpha", 1, true), value)
    assert(value:find("#### `single`\n\n- `'a'` — Only choice", 1, true), value)
    local _, count = value:gsub('Choose a mode', '')
    assert(count == 1 and not value:find('Number', 1, true), value)
end)

TEST_FRAME([[
---@alias T 'x' | 'y' # External alias

---@generic T
---@param arg T
local function <?take?>(<?arg?>)
    return <?arg?>
end
]], function (marks, uri)
    for _, mark in ipairs(marks['?']) do
        local text = assert(ls.feature.hover(uri, mark[1])).value
        assert(not text:find('External alias', 1, true) and not text:find("- `'x'`", 1, true), text)
    end
end)

TEST_HOVER([[
---Position.
---@param t table # Input
--- - **point**
---@return string anchor # Output
--- - **fallback** if missing
---@return number x, number y # Last axis
--- - In pixels
local function <?locate?>(t) end
]], function (result)
    local value = assert(result).value
    local previous = 0
    for _, label in ipairs {
        'Position.', '#### `t`', 'Input', '- **point**', '#### `anchor`', 'Output',
        '- **fallback** if missing', '#### `y`', 'Last axis', '- In pixels',
    } do
        local start = assert(value:find(label, 1, true), value)
        assert(start > previous and not value:find(label, start + 1, true), value)
        previous = start
    end
    assert(not value:find('#### `x`', 1, true), value)
end)

TEST_HOVER([[
---@return string # Read result
---More details.
---@return
---| 'ok' # Successful
---| 'error' # Failed
local function <?read?>() end
]], function (result)
    local value = assert(result).value
    assert(value:find('#### `return #1`\n\nRead result More details.', 1, true), value)
    assert(value:find("#### `return #2`\n\n- `'ok'` — Successful", 1, true), value)
    local _, count = value:gsub('Successful', '')
    assert(count == 1, value)
end)

TEST_FRAME([[
---@class Texture
---@field path? string # Path to file
--- - **Format** must match
--- - [Guide](https://example.org)
---@field label string # Next field

---Unrelated
---@type Texture
local t
local a = t.<?path?>
local b = t.<?label?>
]], function (marks, uri)
    local path = assert(ls.feature.hover(uri, marks['?'][1][1])).value
    assert(path:find('Path to file\n- **Format** must match\n- [Guide](https://example.org)', 1, true), path)
    assert(not path:find('Next field', 1, true), path)
    local label = assert(ls.feature.hover(uri, marks['?'][2][1])).value
    assert(label:find('Next field', 1, true), label)
    assert(not label:find('Format', 1, true) and not label:find('Unrelated', 1, true), label)
end)

TEST_FRAME([[
---@class Left
---@field id string # Left identifier
---@class Right
---@field id string # Right identifier
---@type Left | Right
local obj
local id = obj.<?id?>
]], function (marks, uri)
    local text = assert(ls.feature.hover(uri, marks['?'][1][1])).value
    assert(not text:find('identifier', 1, true), text)
end)

TEST_HOVER([[
---@alias DeviceSide
---| 'left' # The left side of the device
---| 'right' # The right side of the device
---@param side DeviceSide
local function checkSide(side) end
checkSide("<?left?>")
]], function (result)
    local text = assert(result).value
    assert(text:find('The left side of the device', 1, true), text)
    assert(not text:find('The right side', 1, true), text)
    assert(text:find('4 个字节', 1, true), text)
end)

TEST_HOVER([[
---@alias First
---| 'red' # First meaning
---| 'blue'
---@alias Second
---| 'red' # Second meaning
---| 'green'
local obj = {}
---@overload fun(self: table, group: 'first', color: First)
---@param group 'second'
---@param color Second
function obj:paint(group, color) end
obj:paint('second', ("<?r?>\101d"))
]], function (result)
    local text = assert(result).value
    assert(text:find('Second meaning', 1, true), text)
    assert(not text:find('First meaning', 1, true), text)
    assert(text:find('red', 1, true), text)
end)

TEST_HOVER([[
---@alias Size
---| 'small' # Small size
---| 'large'
---@param size Size
local function use(size) end
use('prefix' .. '<?small?>')
]], function (result)
    local text = assert(result).value
    assert(not text:find('Small size', 1, true), text)
end)
