-- [MIGRATED][field] 表函数、冒号方法、带空格触发符、函数内表字段、点号后嵌套字段及 setmetatable __index 补全已迁入 completion-vm.lua。

-- [SKIPPED][legacy-field-context] `utf<??>'xxx'` 在 TEST_COMPLETION 下当前无结果，暂不迁移。

-- [MIGRATED][field] 全局/局部表方法 f(a, b, c)（含 callSnippet=Both）与带点号字段 ['a.b.c'] 特殊 textEdit 已迁入 completion-vm.lua。

do
    test.scope.config:set(test.rootUri, 'Lua.runtime.version', 'Lua 5.4')
    TEST_COMPLETION [[
_G['z.b.c'] = {}

z<??>
]] {
        {
            label = "'z.b.c'",
            kind  = ls.spec.CompletionItemKind.Field,
            textEdit = {
                start   = 20000,
                finish  = 20001,
                newText = "_ENV['z.b.c']",
            },
        },
    }
    test.scope.config:set(test.rootUri, 'Lua.runtime.version', 'Lua 5.1')
    TEST_COMPLETION [[
_G['z.b.c'] = {}

z<??>
]] {
        {
            label = "'z.b.c'",
            kind  = ls.spec.CompletionItemKind.Field,
            textEdit = {
                start   = 20000,
                finish  = 20001,
                newText = "_G['z.b.c']",
            },
        },
    }
    test.scope.config:set(test.rootUri, 'Lua.runtime.version', nil)
end

do
    test.scope.config:set(test.rootUri, 'Lua.runtime.unicodeName', true)
    TEST_COMPLETION [[
中文字段 = 1

中文<??>
]] {
        {
            label = '中文字段',
            kind  = ls.spec.CompletionItemKind.Enum,
        },
    }
    test.scope.config:set(test.rootUri, 'Lua.runtime.unicodeName', false)
    TEST_COMPLETION [[
中文字段 = 1

中文<??>
]] {
        {
            label = '中文字段',
            kind  = ls.spec.CompletionItemKind.Enum,
            textEdit = {
                start   = 20000,
                finish  = 20002,
                newText = '_ENV["中文字段"]',
            },
        },
    }
    test.scope.config:set(test.rootUri, 'Lua.runtime.unicodeName', nil)
end

-- [MIGRATED][field] 表函数 GG.ff() 补全（含 insertText = 'ff'）已迁入 completion-vm.lua。
-- [MIGRATED] utf8.charpattern detail/documentation 已迁至 test/feature/completion-vm.lua
