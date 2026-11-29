# Tasks

## 1. 局部读取收窄

- [x] 1.1 在独立的快照收窄套件中验证真分支的原联合在改后排除 `nil`，并覆盖 `else`、分支外、`boolean` 成员、遮蔽和内层函数；运行 `bin\lua-language-server.exe --test vm.snapshot.narrowing`。
- [x] 1.2 对同一绑定的写入撤销判空事实，用用例验收赋值右侧、写入之后、同名局部写入和嵌套分支可能写入；运行 `bin\lua-language-server.exe --test vm.snapshot`。

## 2. 回归与事实记录

- [x] 2.1 `bin\lua-language-server.exe --test` 全量绿；复核内置目录夹具维持 2 个文件、0 条语法错误、3/3 个查询完成及 `integer` 返回类型。
- [x] 2.2 目标工程基线比对：当前未启用语义诊断，记录改前、改后、移除和新增均不可测，不运行目标工程扫描。恢复诊断后另行使用 `--test project.external-diagnostic --test-project=... --mem-limit=2` 比对。
- [x] 2.3 把已验证行为上提成一条 fact，并运行 `bin\lua-language-server.exe --test tools.facts` 和 `openspec validate snapshot-local-nil-narrowing --strict`。
