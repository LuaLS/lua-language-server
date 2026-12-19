---
name: luals-server-dev
description: '用于开发 lua-language-server server 仓库的项目 skill。适用于修改 parser、LuaCats、快照 AST、VM 求值与流收窄、language-server/LSP、workspace scope、configuration 或 tests。也适用于 completion（补全）相关的一切：字段/成员补全、word 与关键字补全、字符串枚举补全、luadoc 补全、setmetatable/metatable/__index 推导、workspaceWord/showWord 词补全、postfix、definition、hover 等 feature 行为。包含项目架构、模块分工、代码风格、调试流程与验证命令。'
argument-hint: '请描述你要修改的子系统或功能，例如 parser 语法、VM 流收窄、completion 补全（字段/word/metatable/luadoc/字符串枚举）、LSP 请求处理。'
---

# LuaLS Server 开发

当你在这个 server 仓库内开发，需要项目专属上下文而不是通用 Lua 建议时，使用这个 skill。

## 何时使用
- 需要新增或修改 parser、AST、LuaCats 相关行为。
- 需要新增或修改 VM 类型、类型推断或收窄。
- 需要排查 AST 绑定、VM 求值或读点可达性。
- 需要实现或调整 completion 补全：字段补全、word/关键字补全、字符串枚举、luadoc 补全、
  setmetatable/metatable/__index 推导、workspaceWord/showWord 词补全、postfix 等。
- 需要实现或调整 language-server、feature 下的其他 LSP 功能（definition、hover 等）。
- 需要在 `test/parser`、`test/vm`、`test/feature`、`test/lsp` 中新增或修复测试。
- 在动手编辑前，需要快速了解仓库约束、代码风格和验证命令。

## 仓库入口
- 进程启动链路：`main.lua` -> `script/luals.lua` -> `script/master.lua` -> `script/language-server/language-server.lua`。
- 测试启动链路：`main.lua` 在 `ls.args.TEST` 模式下进入 `test.lua`。
- 全局启动对象：`script/luals.lua` 中初始化的 `ls`。

## 当前实机诊断环境（2026-12-12）
性能设计和基准优先参考 v3（D:\Github\vscode-lua\server，master）。旧 v4 重构的历史代码仅供追溯，不作为性能基线。区分待测服务和输入项目，在旧项目窗口测试仍然测的是当前 v4。v3 使用默认行为，不调整缓存、诊断等性能参数。跨版本对比要确认实际启动的二进制及源码根、工作区、配置、输入序列、预热状态、计时起止和候选范围。可选 Tracy 采集步骤见 [工作流](references/workflow-and-style.md#windows-本机-tracy-性能采集)。

优化前先用分段实测估算端到端收益、CPU 和内存代价，优先验证能减少整段工作、共享数据或改变调度的架构方案。小收益不足以抵消实现和维护成本时停止该方向。基准覆盖首诊、首诊中途输入及首诊后的大批失效，避免只改善首次测量。

用户已切换到 v4 自举。VS Code Operator MCP 指定工作区 D:\Github\vscode-lua-new\server 时，实测连接 VS Code Insiders 中的 v4。首次核对时问题面板为 0 Error、0 Warning、0 Information、70 Hint，与服务端最新发布逐条一致。
两个工作区目前都运行 v4。默认日志目录在 D:\Github\vscode-lua-new\server\log，自举窗口写 file_d%3A_Github_vscode-lua-new_server.log（verb），旧项目窗口写 file_d%3A_Github_vscode-lua_server.log（trace 且开启 --trace-rpc）。service.log 只作启动入口。切换窗口或重启后，可在当前 Lua 文件请求一次 MCP 悬浮，核对初始化工作区、服务端根目录、请求位置和响应。当前重写分支启动日志仍显示 3.7.3，不能只凭版本字符串判断。按 URI 取最后一次 publishDiagnostics（空数组清除旧结果），必要时用下述 test-project 串行复现。

## 开发规则
- 从 server 根目录运行测试：`bin\luals.exe --test <suite-or-file>`。
- 正常功能开发不要运行 `PreCompile` 或 `Compile` 任务。
- 改动保持小而聚焦，避免无关重构和整仓格式化。
- 临时调试输出统一放到 `tmp/`。
- 批量快照扫描（`--test project.snapshot --test-project=<path>`）必须带 `--mem-limit=2`，且不要并发跑多个扫描进程；
  需要逐文件诊断明细时，在同一命令加 `--loglevel=verb` 并读取 `log/test.log`，不改扫描代码、不另启 LSP。
  完整命令、日志位置与内存护栏见 [workflow and style](./references/workflow-and-style.md#批量扫描与内存护栏)。
- **新增文件可以，但尽量不要删除文件**：`del`/`rm` 等删除操作会被拦截，需用户手动确认。尽量复用已有文件或就地修改；确需清理时先征询用户。
- 当前收窄和读点可达性由 `script/vm/flow.lua` 和 `script/vm/flow-read.lua` 负责；旧 Node、Coder 和 tracer 已退役，只作历史对照。
- 新增能力前先查 [模块复用入口](./references/module-map.md)：明确谁生产数据、谁拥有状态、谁消费结果，再决定是否需要新抽象。
- 查看 VS Code「问题」面板、重启 LuaLS 和验证全局诊断完成，按 [VS Code 问题面板与 LuaLS 日志](./references/workflow-and-style.md#vs-code-问题面板与-luals-日志) 操作。命令行扫描不能代替问题面板。
- 之前能调用的 MCP 突然失联时，停止当前任务，提醒用户新建并切换会话，生成交接文件后等待；不反复重试或绕过。背景与交接要求见 [MCP 会话失联](./references/workflow-and-style.md#mcp-会话失联)。
- Windows PowerShell 写入文件必须指定 `-Encoding UTF8`（默认 GBK/UTF-16 LE 会破坏源码）；项目源码统一 UTF-8 无 BOM。
- `test/feature/init.lua` 的 `TEST_FRAME` 默认不加载标准库。用例若需 `string`/`table`/`ipairs`/`select` 等标准库函数，用 `--!include <name>` 导入夹具（见 `test/include.lua`），或自行定义。用例尽量写抽象通用代码。

## 使用步骤
1. 先看 [architecture](./references/architecture.md)，确认你要改的能力属于哪个子系统。
2. 再看 [module map](./references/module-map.md)，确认应该落在哪些文件和扩展点。
3. 按 [workflow and style](./references/workflow-and-style.md) 中的项目约定实施修改。
4. 保持最小改动，遵守已有模块边界。
5. 运行最小相关测试，再根据需要扩展验证范围。
6. **改收窄 / 诊断前，先读对应的「事实台账」**（`references/facts/`，每能力一份）：
   每条事实 = 断言 + 证据（测试文件或目标工程坐标）+ 代码 + 状态；
   `状态: 未满足(open)` 的就是下一轮入口，`试过:` 记的是被否决的方案与实测数据，不要重走。
  改动后把结论上提成一条 fact（[诊断实践纪要](../../docs/diagnostic-history.md)只留时间线摘要）。
   台账的引用由 `--test tools.facts` 校验（`证据：` 里的 `test/*.lua` 必须存在）。

> 注：已搁置方向的调研结论见 [tree-sitter 预研记录](./references/tree-sitter-pre-research.md)（已暂停，重启前先读该文档第 5 节与第 8 节）。
>
> 注：旧引擎问题排查记录见 [known-issues](./references/known-issues.md)（历史参考）。
>
> 注：assert 签名注解收窄规划见 [assert-narrow-plan](./references/assert-narrow-plan.md)。
>
> 注：Task / Await / Progress 并发系统（取消语义、让出点、进度条）见 [task-await-progress](./references/task-await-progress.md)。

## 快速路由
- 改 parser 或语法：先看 [architecture](./references/architecture.md) 和 `script/parser/`。
- 改 VM 值、类型、绑定、求值或流收窄：先看 [module map](./references/module-map.md) 和 `script/vm/`。
- 改 LSP 请求处理：重点看 `script/language-server/` 和 `script/feature/`。
- 改长耗时任务的让出点、取消逻辑或进度条：先看 [task-await-progress](./references/task-await-progress.md)。
- 改 completion：重点看 `script/feature/completion/`、`script/feature/text-scanner.lua` 和 completion tests。
- 增加测试或排查回归：先看 [workflow and style](./references/workflow-and-style.md) 和 `test/`。

## 高价值触发词
- "修改 parser"
- "新增 LuaCats 语法"
- "修改 VM 类型"
- "排查读点收窄"
- "检查 AST 绑定"
- "修复 completion provider"
- "实现 LSP feature"
- "增加 feature test"
- "了解项目架构"
- "加进度条或取消功能"
- "长任务卡住其他请求"
