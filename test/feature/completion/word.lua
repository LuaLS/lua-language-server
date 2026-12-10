TEST_COMPLETION [[
local zabcde
zace<??>
]] {
    {
        label = 'zabcde',
        kind = ls.spec.CompletionItemKind.Variable,
    }
}

TEST_COMPLETION [[
ZABC = x
local zabc
zac<??>
]] {
    {
        label = 'zabc',
        kind = ls.spec.CompletionItemKind.Variable,
    },
    {
        label = 'ZABC',
        kind = ls.spec.CompletionItemKind.Field,
    },
}

-- 全局函数补全
TEST_COMPLETION [[
function myfunc() end
myf<??>
]] {
	care = ls.spec.CompletionItemKind.Function,
	include = true,
    {
		label = 'myfunc()',
        kind  = ls.spec.CompletionItemKind.Function,
    },
}

-- 大小写混合变量同时匹配
TEST_COMPLETION [[
local xxxx
local XXXX
xxxx<??>
]] {
    include = true,
    {
        label = 'XXXX',
        kind = ls.spec.CompletionItemKind.Variable,
    },
    {
        label = 'xxxx',
        kind = ls.spec.CompletionItemKind.Variable,
    },
}

-- 表字段作为 word 补全已迁移到 test.feature.completion.text

TEST_COMPLETION [[
return function ()
    local function fff(xxx)
        for f in xx<??>
    end
end
]] {
    include = true,
    {
        label = 'xxx',
        kind  = ls.spec.CompletionItemKind.Variable,
    },

}

-- 声明位置的文字补全（`local f<?>`）已迁移到 test.feature.completion.text

-- 局部注解函数补全（Function + Snippet 两项，insertText=EXISTS）
TEST_COMPLETION [[
--- JustTest
---@param list table
---@param sep string
---@param i number
---@param j number
---@return string
local function zzzzz(list, sep, i, j) end

zzz<??>
]] {
    care = {label = 'zzzzz(list, sep, i, j)'},
    {
        label     = 'zzzzz(list, sep, i, j)',
        kind      = ls.spec.CompletionItemKind.Function,
        insertText = EXISTS,
    },
    {
        label     = 'zzzzz(list, sep, i, j)',
        kind      = ls.spec.CompletionItemKind.Snippet,
        insertText = EXISTS,
    },
}

-- [MIGRATED] 全局变量 detail/documentation 已迁至 test/feature/completion-vm.lua

-- 全局变量赋值后在空行触发存在性补全
TEST_COMPLETION [[
AAA = 1

<??>
]] (EXISTS)

-- [MIGRATED] xpcal<?> 的 xpcall 全局函数签名片段由 completion-vm.lua 覆盖
-- [MIGRATED][stdlib-enum] collectgarbage/io.*/type 标准库枚举见 completion-vm.lua

do
    test.scope.config:set(test.rootUri, 'Lua.completion.callSnippet', 'Disable')
    TEST_COMPLETION [[
GGG = 1
GGG = function ()
end

GGG<??>
]] {
        include = true,
        {
            label = 'GGG',
            kind  = ls.spec.CompletionItemKind.Enum,
        },
        {
            label      = 'GGG()',
            kind       = ls.spec.CompletionItemKind.Function,
            insertText = 'GGG',
        },
    }
    test.scope.config:set(test.rootUri, 'Lua.completion.callSnippet', 'Both')
end

-- [MIGRATED][custom-provider] require modname 的前缀与空前缀由 completion/custom.lua 覆盖；不要求复刻旧 count=9。
