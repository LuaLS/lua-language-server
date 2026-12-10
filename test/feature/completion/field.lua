-- [MIGRATED][field] 表函数、冒号方法、带空格触发符、函数内表字段、点号后嵌套字段及 setmetatable __index 补全已迁入 completion-vm.lua。

-- [SKIPPED][legacy-field-context] `utf<??>'xxx'` 在 TEST_COMPLETION 下当前无结果，暂不迁移。

-- [MIGRATED][field] 全局/局部表方法 f(a, b, c)（含 callSnippet=Both）与带点号字段 ['a.b.c'] 特殊 textEdit 已迁入 completion-vm.lua。

-- [MIGRATED][global-field] 含点号的全局名在 Lua 5.4 与 5.1 下分别插入 _ENV 与已确认的 _G 索引表达式，见 completion-vm.lua。
-- [MIGRATED][global-field] Unicode 开关控制裸全局名或索引表达式，均使用现行 Field 候选类别，见 completion-vm.lua。

-- [MIGRATED][field] 表函数 GG.ff() 补全（含 insertText = 'ff'）已迁入 completion-vm.lua。
-- [MIGRATED] utf8.charpattern detail/documentation 已迁至 test/feature/completion-vm.lua
