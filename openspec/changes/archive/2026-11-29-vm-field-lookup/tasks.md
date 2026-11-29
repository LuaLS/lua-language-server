# Tasks

## 1. 字段查询

- [x] 1.1 将字段查找抽到独立 VM 模块，复用表达式求值和类型解析；运行现有 `--test vm.snapshot`，核对表字段、类继承优先级及缓存换代行为不变。
- [x] 1.2 提供独立命中状态；在现有 VM 用例中验证 `false` 命中、`nil` 删除、未解析写入、声明命中但类型未解析，以及完整和不完整继承链的缺字段区别，同时核对原求值结果。

## 2. 验证

- [x] 2.1 确认 `bin\lua-language-server.exe --test --mem-limit=2` 全量绿（当前启用套件），目录夹具完成 3/3 个查询；VS Code 问题面板用 `**/script/vm/**` 筛选无结果。
- [x] 2.2 核对目标工程基线比对入口 `--test project.external-diagnostic --test-project=... --mem-limit=2` 的适用性；`test.lua` 未加载该套件，新 VM 尚未接入语义诊断，基线不可测。
- [x] 2.3 将实测结论记入求值上下文事实台账 S9；`bin\lua-language-server.exe --test tools.facts` 通过。
