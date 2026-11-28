# Tasks

## 1. 声明类型

- [x] 1.1 用单变量局部声明的 `---@type` 接入现有抽象类型；运行 `bin\lua-language-server.exe --test vm.snapshot.evaluation`，验证显式 `string` 优先于 `integer` 初始化、显式 `any` 是完成态、无注解读取仍为隐式类型且不传播常量。
- [x] 1.2 通过已有声明索引解析基础别名和类；运行 `bin\lua-language-server.exe --test vm.snapshot`，验证发布、替换、移除依赖后的结果，且缺失、歧义与别名环都不产生完成态缓存。
- [x] 1.3 从显式类类型读取直接声明的具名字段；在 `vm.snapshot.evaluation` 验证跨文件字段不依赖初始化表，并保留普通表字段与既有函数签名回归。

## 2. 验收

- [x] 2.1 运行 `bin\lua-language-server.exe --test` 确认当前启用的全量测试通过；使用 `--test project.snapshot --mem-limit=2` 对比目录夹具的文件数、语法错误数、查询完成数和返回类型。
- [x] 2.2 把实测结论上提成一条 fact，并运行 `bin\lua-language-server.exe --test tools.facts` 校验证据引用。

目标工程诊断基线比对（`--test project.external-diagnostic --test-project=... --mem-limit=2`）在流分析和语义诊断接入后执行，不属于本变更验收。
