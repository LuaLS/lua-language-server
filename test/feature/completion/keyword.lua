-- keyword 补全测试

-- 基础关键字前缀匹配（stdlib 全局可能模糊混入，断言包含）
TEST_COMPLETION [[
loc<??>
]] {
    include = true,
    {
        label = 'local',
        kind  = ls.spec.CompletionItemKind.Keyword,
    },
}

TEST_COMPLETION [[
do<??>
]] {
    include = true,
    {
        label = 'do',
        kind  = ls.spec.CompletionItemKind.Keyword,
    },
}

TEST_COMPLETION [[
retu<??>
]] {
    include = true,
    {
        label = 'return',
        kind  = ls.spec.CompletionItemKind.Keyword,
    },
}

-- 多关键字同前缀
TEST_COMPLETION [[
els<??>
]] {
    include = true,
    {
        label = 'else',
        kind  = ls.spec.CompletionItemKind.Keyword,
    },
    {
        label = 'elseif',
        kind  = ls.spec.CompletionItemKind.Keyword,
    },
}

-- if 块内 else<??> — 只有关键字（无同名变量干扰）
TEST_COMPLETION [[
local function f()
    if a then
    else<??>
end
]] {
    include = true,
    {
        label = 'else',
        kind  = ls.spec.CompletionItemKind.Keyword,
    },
    {
        label = 'elseif',
        kind  = ls.spec.CompletionItemKind.Keyword,
    },
}

TEST_COMPLETION [[
if<??>
]] (EXISTS)

-- [MIGRATED][legacy-keyword-context] `then` 片段及空条件位置不出现关键字或片段的回归见 completion-vm.lua。

-- else<?> 同时存在同名前缀局部变量和全局变量
TEST_COMPLETION [[
local elseaaa
ELSE = 1
if a then
else<??>
]] {
    include = true,
    {
        label = 'else',
        kind  = ls.spec.CompletionItemKind.Keyword,
    },
    {
        label = 'elseif',
        kind  = ls.spec.CompletionItemKind.Keyword,
    },
    {
        label = 'elseaaa',
        kind  = ls.spec.CompletionItemKind.Variable,
    },
}

-- [MIGRATED][empty-in-declaration-context] 函数声明与函数字面量的片段由 completion-vm.lua 覆盖。

-- in<?> 关键字补全（inferCache 变量暂不出现，参见 legacy 测试）
TEST_COMPLETION [[
local function f()
    local inferCache
    in<??>
end
]] (function (results)
    local hasIn = false
    for _, r in ipairs(results or {}) do
        if r.label == 'in' and r.kind == ls.spec.CompletionItemKind.Keyword then
            hasIn = true
        end
    end
    assert(hasIn, '期望在 in<?> 补全中看到 `in` 关键字')
end)
