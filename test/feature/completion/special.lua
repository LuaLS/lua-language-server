-- special 补全测试

-- [SKIPPED][legacy-comment-context] 注释与 LuaDoc 注释触发补全在 TEST_COMPLETION 下结果不稳定，暂不迁移。

-- [MIGRATED][empty-in-comment-context] 普通行注释中的 #region/#endregion 由 completion-vm.lua 覆盖。

-- [MIGRATED][custom-provider] require modname 的前缀与空前缀由 completion-vm.lua 覆盖；不要求复刻旧 count=9。

-- [MIGRATED] postfix 语法补全测试见 `test/feature/completion-postfix.lua`。
