# Tasks

## 1. 实现与验证

- [x] 1.1 搭建进程内 handler 测试入口，运行 `--test lsp.hover`，验证文档生命周期和 UTF-16 悬浮范围。
- [x] 1.2 修复抽象类型的悬浮显示；验证依赖发布后同一处悬浮依次显示 `integer`、`boolean`、`string`。
- [x] 1.3 运行 `bin\lua-language-server.exe --test --mem-limit=2` 并复查 VS Code 相关文件的问题面板；目标工程语义诊断未接入，无法做项目诊断基线比对。
- [x] 1.4 将结论记入求值上下文事实台账，并通过 `--test tools.facts`。
