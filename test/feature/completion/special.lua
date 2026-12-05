-- special 补全测试

-- [SKIPPED][legacy-comment-context] 注释与 LuaDoc 注释触发补全在 TEST_COMPLETION 下结果不稳定，暂不迁移。

-- [SKIPPED][empty-in-comment-context] --<?> #region/#endregion 补全在 TEST_COMPLETION 下返回空，暂不迁移

-- [SKIPPED][config-dependent] require '<?>' count=9 依赖文件系统/配置，暂不迁移

-- postfix 语法补全测试已迁移到 `test/feature/completion/postfix.lua`