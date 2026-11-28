# Tasks

## 1. 普通函数签名

- [x] 1.1 将已有 AST 注解组关联到简单名称的局部和全局函数，按名称补充固定形参类型；用 `--test vm.snapshot.evaluation` 验证逆序注解、未标注形参的 `any`、默认返回和相邻函数不串用注解。
- [x] 1.2 将固定 `---@return` 项并入现有签名结构；用 `--test vm.snapshot.evaluation` 验证多条注解按源码顺序合并、`integer, nil, string` 三个位置不偏移、函数体不改变调用结果，并复跑现有 `---@type fun(...)` 回归。
- [x] 1.3 用 `--test vm.snapshot` 验证跨文件全局函数的返回注解在声明替换后更新，移除声明后返回未完成。

## 2. 验收

- [x] 2.1 运行 `bin\lua-language-server.exe --test` 确认当前启用的全量测试通过；用 `--test project.snapshot --mem-limit=2` 复测目录夹具，确认文件数、语法错误数、查询完成数和返回类型与基线一致。
- [x] 2.2 将实测结论上提成一条 fact，并运行 `bin\lua-language-server.exe --test tools.facts` 校验证据引用。

目标工程诊断基线比对（`--test project.external-diagnostic --test-project=... --mem-limit=2`）在流分析和语义诊断接入后执行，不属于本变更验收。
