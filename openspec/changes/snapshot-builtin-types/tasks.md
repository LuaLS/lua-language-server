# Tasks

## 1. 内置类型求值

- [x] 1.1 统一新增预设与 `any` 的解析；在 `vm.snapshot.evaluation` 中分别断言注解与别名结果、`never` 与 `nil` 和未完成的区别，以及 `falsy` 的两个实际成员。
- [x] 1.2 验证普通签名复用预设求值，覆盖固定参数和调用的 `falsy`、显式 `nil`、`never` 槽位；运行 `bin\lua-language-server.exe --test vm.snapshot`，不加入新的流分析断言。

## 2. 回归与事实记录

- [x] 2.1 `bin\lua-language-server.exe --test` 全量绿；核对目录夹具维持 2 个文件、0 条语法错误、3/3 个查询完成及 `integer` 返回类型。
- [x] 2.2 目标工程基线比对：当前未启用语义诊断，记录改前、改后、移除和新增均不可测，不运行目标工程扫描。恢复诊断后另行使用 `--test project.external-diagnostic --test-project=... --mem-limit=2` 比对。
- [x] 2.3 把已验证行为上提成一条 fact，并运行 `bin\lua-language-server.exe --test tools.facts` 和 `openspec validate snapshot-builtin-types --type change --strict`。
