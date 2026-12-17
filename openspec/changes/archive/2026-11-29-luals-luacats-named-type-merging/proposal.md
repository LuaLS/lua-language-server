# Proposal

## Why

快照 VM 目前要求命名类型声明唯一，无法表示旧 Node 已支持的分散声明。普通函数签名接入命名类型前，需要先确定同名声明在共享类型解析中的行为。

## What Changes

- 收集当前查询可见的同名声明：合并 class 的字段和继承；没有 class 时，将同名 alias 的结果取联合。同名 class 和 alias 共存时只取 class。
- 让普通函数的固定 `---@param` 和 `---@return` 项按函数声明所在文件解析命名类型，与 `---@type` 共用解析规则。
- 不接入泛型实例化、流分析、标准库行为、实参校验及 LSP；不改变现有绑定值字段推断契约。

## Capabilities

### New Capabilities

- `luacats-named-type-merging`：共享命名类型解析的同名声明选择和合并。

### Modified Capabilities

- `luacats-function-signatures`：普通签名支持非泛型命名类型。

## Impact

- 影响快照 VM 的命名类型解析、类字段读取、普通函数签名及相关快照测试。不新增 AST 或 worker 协议。
- 语义依据：用户确认的合并规则，以及本仓库基线 `688e8c889` 的 `Node.Type` 字段、继承和类型值求值。
- 回归基线：内置目录夹具 2 个文件、0 条语法错误、3/3 个查询完成，返回类型 `integer`。目标工程语义诊断改前和改后均不可测，移除与新增不适用。
- 试过但未采用：本轮规划未运行备选实现，没有实测数字。沿用唯一性限制不符合已确认的合并行为。
