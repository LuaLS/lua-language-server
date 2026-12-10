-- [MIGRATED][word] 局部变量模糊匹配、ZABC 全局/局部混合、全局函数、大小写匹配、嵌套循环形参及局部注解函数补全已迁入 completion-vm.lua。

-- [MIGRATED] 全局变量 detail/documentation 已迁至 test/feature/completion-vm.lua
-- [MIGRATED][word] 全局变量赋值后在空行触发存在性补全见 completion-vm.lua。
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

-- [MIGRATED][custom-provider] require modname 的前缀与空前缀由 completion-vm.lua 覆盖；不要求复刻旧 count=9。
