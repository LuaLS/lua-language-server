# Proposal

## Why

当前主线程常驻 Coder 生成的语义关系图；工作区诊断后又积累大量求值结果，且两者带有用于增量失效的依赖记录。现有实践观察到内存膨胀，未见预期的诊断与补全加速，因此改建紧凑 AST 与 VM，先采用整代失效。

## What Changes

- 以可序列化的紧凑文件 AST 快照替代旧对象树；子线程解析，主线程从快照按需求语义。位置数据与节点结构分存，同版本发布。
- 语义图与求值结果可在同代复用；任一文件 AST 的有效状态变化后，所属 VM 的两层缓存全部失效，不维护反向依赖图。
- 首个里程碑只完成新 AST：用独立解析快照测试验收 Lua、LuaCats、语言配置、节点结构与字节范围、错误恢复。VM 求值、worker 发布和 LSP 接入不作为该里程碑的条件。
- 重构初版以可测试的 AST 与基础 VM 语义为交付：AST 与语义单测通过，有类型收窄的初步流分析方案，并能通过测试入口批量加载一个目录中的全部文件，验证语义并记录时间、内存等实测数据。完整 LuaCats 语义、标准库行为注解和 LSP 接入不阻塞初版。
- **BREAKING**：旧 AST、Coder 和 VM 主链路直接退役，不维护兼容层或双引擎。旧实现以 Git 基线 `688e8c889` 对照；保留行为测试，迁移有价值的语义断言，不迁移旧中间表示的形状断言。

## Capabilities

### New Capabilities

- `ast-snapshot`: 定义文件 AST 快照、节点身份、位置数据及跨线程发布约定。

### Modified Capabilities

- `eval-context`: 以 VM 代数整体失效替代细粒度失效，并保持单次求值视图稳定。
- `return-invalidation`: 保留过早求值不得污染后续调用的语义，移除反向依赖登记要求。
- `luacats-function-signatures`: 函数签名槽位保留未声明类型名，使定义来源与返回类型引用不丢失。
- `luacats-named-type-merging`: 普通具名类型无声明时仍按名称作为名义类型求值；声明可见性只决定绑定的类或别名。
- `vm-field-lookup`: 表构造实参的具名键可通过调用签名参数定位同名字段声明。

## Impact

- 涉及解析器的 AST 表示、worker 产物、文档与工作区发布、VM、内部测试入口和后续 LSP 接入。Lua 与 LuaCats 语义以本仓库既有用例及对应语言语义为准，不以上游实现的输出为判据。
- 目标工程诊断：改前 841 条（151 个文件）→ 改后待测（移除、新增待基线比对）。引擎 `688e8c889`，目标工程 `D:\github\vscode-lua\server`（`a58fc7b01`），扫描 457 个文件、0 个语法错误。复现：`bin\lua-language-server.exe --test project.external-diagnostic --test-project=D:\github\vscode-lua\server --mem-limit=2 --save=tmp\rewrite-ast-vm-baseline.txt`。
- 试过但不沿用：常驻关系图加按需值缓存、反向依赖驱动的细粒度失效。旧引擎本轮加载 3.74 秒、语义诊断 6.17 秒、进程墙钟 14.11 秒。此诊断命令不采集分层驻留、峰值或编辑后补全延迟，相关指标留待采用同一采样方法对比；内存问题的定性背景见[现状记录](../../../.agents/docs/ast-coder-vm-memory.md)。
