require 'config'
require 'scope'
require 'feature'

local root = test.rootUri / 'feature-snapshot'
local scope <close> = ls.scope.create('feature-snapshot-test', root)
local caseIndex = 0

---@async
---@param script string
---@return string? value
local function openHover(script)
    local text, catched = test.catch(script, '!?')
    caseIndex = caseIndex + 1
    local uri = root / ('case{}.lua' % { caseIndex })
    local file <close> = ls.file.setServerText(uri, text)
    assert(scope:awaitSnapshot(uri), '解析失败')
    local mark = catched['?']?[1]?[1]
    if not mark then
        return nil
    end
    local hover = ls.feature.hover(uri, mark)
    return hover and hover.value
end

---@async
---@param script string
---@param expects string|fun(value: string?)
function TEST_HOVER(script, expects)
    local value = openHover(script:gsub('\n$', ''))
    if type(expects) == 'function' then
        expects(value)
        return
    end
    lt.assertEquals(value, '```lua\n{}\n```' % { expects }, script)
end

test.require 'test.feature.snapshot.hover'
