# V4 元编程交接（2026-12-15）

## 从这里继续

当前开发仓库是 `D:\Github\vscode-lua-new\server`，分支为 `rewrite-ast-vm`。同机的 `D:\Github\vscode-lua\server` 是 V3 对照仓库。VS Code 已切换到 V4 自举，操作前先用 MCP 核对窗口和工作区。启动后从 `log/service.log` 的路径提示找到对应工作区日志。

当前处于设计讨论阶段。优先讨论一旦发布就难以调整的决定，例如用户代码的兼容边界、扩展权限和跨模块架构。已确认范围内、调整成本低的细节由实施者自行决定，发现问题再修正。一次只问一个问题，确认后同步设计与验收清单，等明确开工后再改实现。

元编程性能统计和慢执行诊断的设计已确认，尚未实现。初始化与回调分开统计，CodeLens 展示 CPU 和 wall 时间。仅单次 CPU 时间超限触发诊断，默认开启、等级为 `Information`。跨平台计时由静态链接进宿主的自研辅助库提供，阈值留到实现时实测。

- [设计](../../openspec/changes/rewrite-ast-vm/design.md)中查找“性能诊断备忘”和“元编程执行调度”。[任务清单](../../openspec/changes/rewrite-ast-vm/tasks.md)从“元编程首轮集成验收”往下看，未勾选项包括部分已接入、尚未覆盖全部条件的功能。
- [调度器](../../script/tools/await.lua)对单次协程恢复超过 100 ms 记录警告。一次回调可以多次让出，这个数值不能代表整次回调耗时。[宿主补丁](../../make/lua-interrupt.patch)用指令计数控制让出和终止预算。两处都没有实现面向元编程作者的慢执行诊断。

## 已接入的功能

| 范围 | 当前状态与代码入口 |
| --- | --- |
| 工作区诊断 | 默认 push，仅客户端声明只支持 pull 时改用 pull。两者共用后台结果，语法错误先报，语义诊断使用后台优先级。见[诊断流程](./diagnostic-workflow.md)。 |
| LSP 自举 | 已恢复协议主路径，连续输入复用稳定语义，合并解析请求，按客户端能力延迟生成补全详情。实机复现、脚本和历史指标见[LSP 恢复清单](./lsp-restoration-tasklist.md)。 |
| 类型系统 | 已接入类工厂与私有字段注入、构造签名、泛型默认值、运算符重载、组合可见性及异步传播。类型和流分析入口见[模块地图](../skills/luals-server-dev/references/module-map.md)。 |
| 元编程首轮 | [解析](../../script/parser/metaprogram.lua)、[注册](../../script/metaprogram/registry.lua)、[执行](../../script/metaprogram/runtime.lua)与[贡献](../../script/metaprogram/providers.lua)已接入共享声明、具名诊断、悬浮和定义入口。还有块内编辑支持、Tag 和实参查询、格式串检查、工作区资源读取及缓存失效。 |

## 最近确认、待实现或补全验收

1. **独立 Scope**。元编程统一采用 Lua 5.5，使用与沙盒一致的标准库开放清单。块间共享类型声明，与普通项目隔离。用户块禁止嵌套，宿主可以提供内置规则。块内抑制只影响本块，向项目提交的诊断按项目主位置过滤。
2. **共享函数**。显式返回签名约束调用方和实现，省略时推断。裸名依次查询词法作用域、可见共享声明和宿主 API。用 `api` 表显式访问当前环境可用的宿主能力。共享函数从参数取得 `push`。沿静态可解析的调用链检查入口所需能力。
3. **编译位置与调用栈**。使用实际文件名和原始行号，保留完整用户调用路径，过滤包装帧。当前宿主补丁按 `=meta` 识别受调度代码，运行时也从错误字符串解析行号。改编译标识时要一起替换这两处依赖并复测中断、取消和预算终止。
4. **异常去重和清除**。按出错位置只保留首条 Lua 消息，另行合并不同调用路径。快照失效、缓存清空、后续成功或取消均保留记录。修改或移除栈中的块时只撤回经过它的路径，最后一条路径消失时撤回主诊断。提供清除当前异常和清除全部元编程运行时异常两项快速修复，再次触发仍报告。记录不得持有旧快照。当前实现仍使用入口上的单条通用消息，成功执行和快照失效都会清除它。
5. **复查重点**。覆盖等待中的旧求值、调试器断点、受限和受信任客户端的渲染。工作区内容可能进入异常消息，`verb` 会记录完整 JSON-RPC 消息，分享日志前检查敏感内容。独立 Plugin 和解析前文本转换均暂缓。优先用 meta 声明和沙盒内的元编程覆盖[既有插件用例](../../openspec/changes/rewrite-ast-vm/tasks.md#既有-ast-插件用例对照)，深度定制可自行 fork。

## 验证入口

在 V4 的 server 根目录使用仓库自带的宿主。以下两条命令在本次交接时通过。缺少 `debug.interrupt` 时中断套件会跳过，修改宿主补丁后需重新构建并核对。

```powershell
.\bin\lua-language-server.exe --test feature.metaprogram --mem-limit=2
.\bin\lua-language-server.exe --test tools.interrupt --mem-limit=2
```

进一步验证可运行全量 Lua 与真实 stdio 夹具，再按[协作指南](../../AGENTS.md)检查 V4 问题面板。

```powershell
.\bin\lua-language-server.exe --test --mem-limit=2
node test/lsp/stdio-completion.mjs
node test/lsp/stdio-restoration.mjs
openspec validate rewrite-ast-vm --strict --no-interactive
```

首轮集成时的历史基线为 437 个 URI，独立扫描 15.498 秒，诊断后 GC 的 Lua 堆为 127.44 MiB，实机诊断进度为 34.329 秒。两次均仅有 97 条 Hint。测量范围不同，比较性能时分别复现。
