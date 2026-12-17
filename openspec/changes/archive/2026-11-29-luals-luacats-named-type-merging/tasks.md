# Tasks

## 1. 共享命名类型求值

- [x] 1.1 收集可见声明，按 class 优先或 alias 联合求值；用快照求值覆盖同文件和跨文件贡献、局部类型不外泄、别名环及独立分支重复引用。
- [x] 1.2 按设计排序合并声明字段和具名基类；用快照求值覆盖反向发布、不同目录同名文件、同文件声明顺序、自身字段优先、继承去重与防环。
- [x] 1.3 复用整代失效和未完成协议；用快照缓存用例覆盖优先贡献替换与撤回、未完成联合不入缓存、后续补齐贡献能够重新求值。

## 2. 普通签名复用

- [x] 2.1 为固定 `@param` 和 `@return` 接入共享求值；用跨文件用例确认使用函数声明文件的可见范围，覆盖参数查询、类返回值字段、别名联合返回值及其换代。
- [x] 2.2 验证统一签名消费不读函数体、不改变显式 `nil` 槽位、基础类型、默认 `any` 或既有 `@type fun(...)` 行为，运行 `bin\lua-language-server.exe --test vm.snapshot`。

## 3. 回归与事实记录

- [x] 3.1 `bin\lua-language-server.exe --test` 全量绿；复核内置目录快照基线：2 个文件、0 条语法错误、3/3 个查询完成，返回类型 `integer`。
- [x] 3.2 目标工程基线比对：当前重写阶段未接通语义诊断，记录改前、改后及移除、新增均不可测，不运行目标工程扫描。恢复诊断后再用 `--test project.external-diagnostic --test-project=... --mem-limit=2` 另轮比对。
- [x] 3.3 把已验证行为上提成一条 fact，并运行 `bin\lua-language-server.exe --test tools.facts` 校验引用；运行 `openspec validate luals-luacats-named-type-merging --strict`。
