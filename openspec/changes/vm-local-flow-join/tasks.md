# Tasks

## 1. 局部分支合流

- [x] 1.1 对照 `688e8c889` 的分支终止行为与已有局部判空规格，核实实现边界。
- [x] 1.2 实现局部判空的非空路径与可达出口交集，处理显式 `return`，保持不可达语句的绑定功能。
- [x] 1.3 添加目标 VM 验证：提前返回与自然合流对照、终止路径写入、内层函数边界。不迁移旧回归。

## 2. 验证

- [x] 2.1 运行 `bin\lua-language-server.exe --test vm.snapshot.narrowing` 和全量 `bin\lua-language-server.exe --test --mem-limit=2`。
- [x] 2.2 将实测结论记入收窄 fact 并通过全量测试中的 `tools.facts` 校验。
- [x] 2.3 核实目标工程基线比对能力 `--test project.external-diagnostic --test-project=... --mem-limit=2`；目前测试入口只加载独立项目快照，未接入目标工程语义诊断，无诊断基线。
- [x] 2.4 只读检查 VS Code 问题面板：`script/vm` 和 `test/vm/snapshot/narrowing.lua` 范围内 Information 及以上 0 条。
