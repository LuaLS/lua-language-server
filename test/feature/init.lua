require 'config'
require 'scope'
require 'feature'

local root = test.rootUri / 'feature'
local scope <close> = ls.scope.create('feature-test', root)
local caseIndex = 0

---@async
---@param script string
---@return { items: Feature.Hover.Item[], value: string }?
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
    return ls.feature.hover(uri, mark)
end

---@async
---@param script string
---@param expects string|string[]|fun(hover: { items: Feature.Hover.Item[], value: string }?)
function TEST_HOVER(script, expects)
    local hover = openHover(script:gsub('\n$', ''))
    if type(expects) == 'function' then
        expects(hover)
        return
    end
    local labels = {}
    for index, item in ipairs(hover?.items or {}) do
        labels[index] = item.label
    end
    if type(expects) == 'string' then
        lt.assertEquals(labels[1], expects, script)
        return
    end
    lt.assertEquals(#labels, #expects, script)
    for index, label in ipairs(expects) do
        lt.assertEquals(labels[index], label, script)
    end
end

-- 旧引擎用例保留在 test/feature/*-legacy，供迁移对照，不在此加载。
test.require 'test.feature.hover'
