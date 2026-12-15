# LSP 恢复核对与 Tasklist

## 2026-12-13 恢复验收

本轮以 `fd1ade8d4` 为起点。对照本地 v3 的 `script/provider/provider.lua`，48 个方法均在 v4 注册，另有 `textDocument/declaration`，合计 49 个。方法名对账、行为回归和诊断规则分别核验。文末保留修复前的逐项调查及历史性能数据。

### 证据入口

- [真实 stdio 编辑与生命周期](../../test/lsp/stdio-restoration.mjs) 启动隔离进程，在临时目录中验证七组会话，并检查服务端错误日志。
- [连续补全](../../test/lsp/stdio-completion.mjs) 验证动态注册、版本切换、候选解析、保存和正常退出。
- [本地套接字](../../test/lsp/socket.mjs) 启动本仓库宿主及独立客户端，覆盖退出通知与断连。
- [协议能力](../../test/lsp/capability.lua)、[导航](../../test/lsp/navigation.lua)、[进度](../../test/lsp/progress.lua)、[关联位置](../../test/lsp/related.lua) 及 [pull](../../test/feature/diagnostic/pull.lua)、[push](../../test/feature/diagnostic/push.lua) 由 `bin/lua-language-server.exe --test` 执行。三个 Node 夹具须从仓库根分别运行。

### 工作区、协议与诊断

- [x] **LSP-01** 支持 workspaceFolders、仅 rootUri、无根及根外单文档。单文档独立 VM，关闭后释放。Windows 盘符 URI 进入处理器前归一化。
- [x] **LSP-02** 优先使用标准 positionEncodings，未声明时兼容旧 offsetEncoding，默认 UTF-16。覆盖中文、非 BMP、编辑与关联位置。
- [x] **LSP-03** 按能力拉取配置、注册通知、处理失败和 settings 回退。指定 JSON/JSONC 配置覆盖目录配置，目录配置优先于客户端，同目录 JSON 优先于 JSONC。未引入自动执行 Lua 配置。
- [x] **LSP-04** 动态增删、嵌套根、共享库、移除后仍打开的文档已实测。最具体工作区优先，所有使用同一文件的 VM 均收到变动。
- [x] **LSP-05** 保留关闭、重开、磁盘恢复与版本过滤回归。
- [x] **LSP-06** 保存发布待生效快照，按 OnSave 合并工作区任务。保存前后对依赖文件分别断言。
- [x] **LSP-07** 文件关联、UTF-16、配置文件增删、忽略项、创建、改名、删除、未保存文本优先、共享库撤销及重载回归通过。读取完成时复核监听器和读取次序。
- [x] **LSP-08** 保留六类绑定诊断及禁用、关联位置和双编码回归。
- [x] **LSP-09** 工作区按 OnSave、OnChange、None 和延迟、速率调度。以 VM 代次失效并复用仍有效的缓存。没有引入新的逐符号依赖分析。
- [x] **LSP-10** push 携带打开文件的客户端版本，过期结果不发布，关闭临时文件发送清空报告。
- [x] **LSP-11** 关联范围由目标文档转换，跳过已不存在的目标，保留 tags、原始消息、语法诊断本地化与已有去重策略。部分语义规则仍使用英文消息。
- [x] **LSP-12** 默认 push，客户端只声明 pull 时互斥切换。保留缓存与 refresh 协商，覆盖 full、unchanged、取消、多个根、分批结果和已删除 URI。
- [x] **LSP-13** 初始化选项和 window.statusBar 共同控制状态通知。关闭时释放计时器。
- [x] **LSP-14** 生命周期门控、重复初始化、未知请求、无效参数、JSON 解析失败、请求取消、shutdown 后请求和 EOF 走真实传输。
- [x] **LSP-15** 进度按能力和创建响应启用，区分请求令牌与服务端令牌，加载、诊断和请求均绑定取消路径。单测覆盖创建失败、晚到响应、重复结束和客户端取消。

### 编辑功能

- [x] **LSP-16** 连续输入稳定语义视图、动态触发符和详情延迟解析沿用独立回归。
- [x] **LSP-17** 类型定义、文档高亮、跨文件导航和补全视图共存。
- [x] **LSP-18** prepareRename 与 rename 复用引用、可见局部名和字段检查。覆盖局部、跨文件全局、字段、方法、参数注解、类表字段注解、类型别名、同名泛型、重名拒绝与版本化编辑。动态键和无法确认的引用不强行改写。
- [x] **LSP-19** 签名帮助使用 VM 签名、重载筛选和泛型实例化。覆盖嵌套、未闭合、变参以及点号和冒号交叉调用。
- [x] **LSP-20** 文档层次、工作区查询和源码选择范围按快照生成，查询可取消。新增、移动、删除和嵌套根做真实文件事件回归。
- [x] **LSP-21** 对齐六个公开命令，支持参数校验、客户端编辑确认和拒绝。setConfig 只改会话配置。v3 未公开声明的 exportDocument、reloadFFIMeta 不在命令集合。
- [x] **LSP-22** 行尾空白快速修复、默认值括号及 JSON 转表重构、版本检查与引用 CodeLens。扩展声明支持时使用 lua.showReferences。没有按旧引擎逐条移植全部动作。
- [x] **LSP-23** 语义着色的 legend、全量和范围请求、差分编码、非重叠与开关已接入。useSemanticByRange 限制全量声明。未声明 delta。
- [x] **LSP-24** 按可见范围计算参数名与类型提示，提供来源、tooltip、padding、resolve 及旧请求适配。未新增数组下标、分号等其他样式。
- [x] **LSP-25** 多行语法块、注释、区域、行折叠模式，以及 带或不带井号的六位 RGB 与八位 ARGB 字符串颜色和替换范围。
- [x] **LSP-26** 使用随宿主构建的 code_format，读取 .editorconfig，覆盖整篇、范围、换行、CRLF、Unicode 和 fixIndents 的成对换行空白修正。没有格式化模块时不声明能力。
- [x] **LSP-27** 工作区文件及目录移动按搜索路径和实参定义回调筛选，确认后发送版本化编辑。普通字符串与同名局部函数保持不变。
- [x] **LSP-28** 协商纯文本与 Markdown，保留 Location/LocationLink、来源范围和引用声明开关。覆盖加载期间查询和 Unicode。

### 兼容核对与最终验收

- [x] **LSP-29** 完成下表 16 项生产者对账。该项按原验收范围只做核对，未将旧诊断规则作为新语义启用。
- [x] **LSP-30** `--socket=<数字>` 监听日志目录下的 `unix/<数字>` 本地套接字。默认 stdio。独立客户端覆盖两种结束方式。
- [x] **LSP-31** 状态栏点击、私有提示、PSI 查看与选择、语言配置通知、API 报告均有处理器。API 报告按当前会话构造虚拟声明，已验证字段悬浮，未生成磁盘文件或改写用户配置。
- [x] **LSP-32** 独立进程覆盖初始化、配置、编辑生命周期、请求取消、协议错误、EOF 与关闭。夹具采用有限超时并清理子进程。
- [x] **LSP-33** 编辑会话、项目扫描、实机问题面板与重载资源量见下方。时延是本机样本。

### v3 诊断生产者对账

以下是迁移边界与待讨论的设计问题。配置中登记规则名不代表存在生产者。

| v3 规则 | 核对结果 |
| --- | --- |
| ambiguity-1 | 已恢复主动诊断。V3 注册为 Warning、Any。默认值的结合顺序可能悄悄改变结果，显式括号消歧后不报。保留已实现的补括号重构。 |
| cast-local-type | 2026-12-13 已定案。初值推断不限制后续重赋值，读点类型随控制流变化。显式契约由 assign-type-mismatch 检查，不单独恢复此规则。 |
| cast-type-mismatch | 2026-12-14 已实现。普通 `@cast` 和内联 `@as` 按转换前流类型检查，仅在可证完全不相交时报告。增减式豁免，诊断不阻止转换。 |
| different-requires | 2026-12-13 已定案，待实现。`ModName` 只查找模块。`RequireName` 复用其编辑能力，并表示按模块名加载和缓存，供标准库与自定义加载器参与多名称加载检查。 |
| duplicate-set-field | 2026-12-13 已实现。仅检查同一文件、同一直线执行路径上未读取即被覆盖的方法。先读取旧方法再包装不报告。表构造内重键仍由 duplicate-index 处理。 |
| inject-field | 2026-12-13 已实现。普通类的类表和方法接收者可扩展成员，外部实例写入须命中已有成员或索引签名。`exact` 类沿用 v3，初始化表、类表和方法内也限制新增字段，允许在类表上声明冒号方法。 |
| invisible | 2026-12-14 已实现。类访问权限与成员声明文件权限取并集，字段支持括号组合，方法支持多标签。补全与访问诊断共用判断。 |
| missing-local-export-doc | 已确认通过元编程实现，默认关闭。仅检查本文件直接导出的函数和模块表第一层公开函数，不递归，不检查其他文件定义的函数。待实现。 |
| cannot-infer-type | 已实现形参、回调和局部初始化的源头检查，默认关闭。未标注形参隐式回退到 `any` 时也要提示。显式标注和可推断的形参不报，尽量只在源头提示一次。V4 采用 `cannot-infer-type`，配置与抑制注解长期兼容旧 ID，补全、文档、快速修复和 LSP 统一输出新 ID。跨文件传播去重待评估。原始需求见 [#328](https://github.com/LuaLS/lua-language-server/issues/328)。 |
| not-yieldable | 已实现。用 `@async f` 和内联 `async[f] fun` 声明传播契约。调用方按声明判断，函数体内违反契约的调用就地报告，仅缺少声明时推断传播关系。回调约束检查、await-in-sync 和 await 行内提示共用签名判断。普通调用链按 awaitPropagate 仅传播行内提示，提示开关不影响诊断。 |
| unknown-operator | 已实现。独立声明、类内简写、类调用和比较返回值的规则见 [Operator](../../openspec/changes/rewrite-ast-vm/design.md#运算符声明2026-12-14-已实现)。 |
| unnecessary-assert | 2026-12-13 确认不恢复。V3 在合并 PR #3128 当天因误报过多停用（`09900e7da`）。静态类型无法证明运行时检查多余，保留普通 `@narrow`。 |
| unreachable-code | 已实现。默认标灰控制流终止、常量条件、路径矛盾和明确不正常返回的调用所排除的代码。仅凭注解或普通返回类型推断出的不可达分支不标灰。合入 code-after-break，同一段只提示一次，暂不增加配置。 |
| trailing-space | 保留 Lua 专有检查。跳过长字符串、单行注释、文档注释及长注释内部的空白，保护 Markdown 硬换行。 |
| lowercase-global | 保留 Information 等级，允许用户自行关闭。 |
| codestyle-check、name-style-check、spell-check | V3 默认关闭，宿主转发第三方库的诊断。三项均推迟到最后评估，暂不迁移，不影响格式化。 |

### 实测

- 2026-12-13，Windows，本仓库宿主。七组隔离 stdio 会话中，启动至首次 hover 和 definition 合计约 85–116 ms。取消约 1 ms。小文件语法首报约 0–1 ms，OnChange 延迟设为 30 ms 时包含语义错误的报告约 31–32 ms。OnSave 后依赖文件约 30–31 ms 清空。此处的延迟配置仅用于测试调度。
- 实际 v4 工作区的隔离 stdio 进程，使用项目配置，一次冷启动、四次重复配置重载。启动或发出重载通知至完整诊断进度结束分别为 9.719、9.787、9.860、9.764、9.824 秒。各轮状态栏采样的文件、文档、快照均为 383，Lua 堆 116–131 MiB，进程工作集 206–270 MiB。该样本未证明长期内存上界。
- 同一进程中 main.lua 的 EventLoop 悬浮 3 ms，尾部逐字符输入首个候选请求 9 ms，点号 31 ms，后续前缀 7–8 ms。实机重启后，自举窗口的 assign-type-mismatch 检查曾有 103 ms 未让出，v3 源码窗口的后台诊断曾有 120 ms 未让出。保留警告便于后续定位。
- 全量测试、独立 stdio 和 socket 命令，以及项目扫描分别执行。test-project 项目 347 个文件，标准库 20 个，配置库 16 个，加载 1.294 秒，完整诊断 9.962 秒，GC 后 Lua 堆 109.09 MiB。项目 71 条 Hint，标准库和配置库均为 0。VS Code Operator 核对 v4 自举窗口，EventLoop 悬浮正确。问题面板未见 Error、Warning 或 Information。

## 恢复前基线与历史过程

以下保留原有缺口、验收条件及历史记录。当前状态以上方验收表为准。

### 核对范围与结论

- 2026-12-13 复核。代码基线为 `7f6f86464`，以下状态含本批 LSP-17 类型定义与文档高亮。
- v3 对照：本仓库本地标签 `3.19.2`（提交 `b144c872f`）。以下 v3 链接便于定位，核对使用本地 Git 对象，没有运行上游二进制或读取其他工作区。
- 重构前对照：`688e8c889`。该版本已经采用部分新 LSP 外壳，不等于完整 v3；因此不能只比较这个基线来判断 v3 功能是否恢复。
- 本文是源码核对和待办，不是新的语义设计决议或实施授权。旧测试迁移已完成，证据见[重构任务清单](../../openspec/changes/rewrite-ast-vm/tasks.md#7-旧测试迁移已完成)；复杂语义差异、兼容策略和显著成本取舍仍需先确认。
- 优先级为建议：P0 修通现有链路；P1 恢复日常编辑功能；P2 恢复扩展集成及可选能力。无明确依赖的任务不必串行。

**常规 stdio 已覆盖初始化、配置响应、工作区加载、文档开关与增量编辑、补全解析、push 诊断和正常退出。保存、取消、异常断连和多根工作区等场景仍待验收。**

v3 注册了 48 个方法，当前注册了 23 个，共有 22 个同名方法。当前新增 `textDocument/declaration`，v3 另有 26 个方法尚未注册。入口数量仅用于核对覆盖范围。

- v3 `textDocument/semanticTokens/full` 受 `useSemanticByRange` 控制。
- v3 `textDocument/diagnostic` 受 `PREVIEW` 控制，而且也采用触发 push 后返回 `unchanged` 的过渡实现。
- v3 `workspace/diagnostic` 有 handler，但未宣告 workspace diagnostic capability。
- `completionItem/resolve` 按客户端支持的属性延迟生成类型详情与文档，见 LSP-16。
- `textDocument/declaration` 查询成员的注解声明，`textDocument/typeDefinition` 查询值的类型来源。两项能力独立注册。

### 已有实现与证据边界

| 层次 | 当前状态 | 证据 |
| --- | --- | --- |
| 启动与传输 | 常规入口创建 server，接 stdio、JSON-RPC 编解码和 Task 分发 | [main](../../main.lua)、[server](../../script/language-server/language-server.lua)、[transport](../../script/transport/transport.lua) |
| 生命周期 | initialize、initialized、shutdown、exit、请求取消有 handler；有状态门控 | [注册入口](../../script/language-server/init.lua)、[Task](../../script/language-server/task.lua) |
| 文档同步 | didOpen、didChange、didClose 已注册；支持增量与全文更新、版本过滤和坐标转换 | [文件层](../../script/file/file.lua)、[file 回归](../../test/file/init.lua)、[LSP hover 回归](../../test/lsp/hover.lua) |
| 工作区 | 初始 workspaceFolders、scope 扫描、真实 meta、library、磁盘 watcher、配置重载已有代码 | [scope](../../script/scope/scope.lua)、[load](../../script/scope/load.lua)、[config 回归](../../test/config/init.lua) |
| 主要查询 | hover、completion、definition、declaration、typeDefinition、documentHighlight、implementation、references 调用新 feature/VM | [feature 入口](../../script/feature/init.lua)、[协议注册](../../script/language-server/init.lua) |
| 协议回归 | UTF-16 hover 与依赖更新、补全编辑、定义/声明/实现分流已有直接 handler 回归 | [capability](../../test/lsp/capability.lua)、[hover](../../test/lsp/hover.lua) |
| 诊断 | 已迁移 provider、文件与 scope 调度、push、两个 pull handler 存在；绑定诊断已接入 | [诊断入口](../../script/feature/diagnostic/init.lua)、[文件调度](../../script/feature/diagnostic/file.lua)、[scope 调度](../../script/feature/diagnostic/scope.lua) |
| 诊断测试 | push 有 mock 和 stdio 覆盖，pull 直接调用 handler | [push](../../test/feature/diagnostic/push.lua)、[pull](../../test/feature/diagnostic/pull.lua) |
| 进度与取消 | 进度通知和显式请求取消已有实现；客户端能力与清理仍需验收 | [progress](../../script/language-server/progress.lua)、[取消 handler](../../script/language-server/capability/lifecycle-messages/cancel-request.lua) |

[harness](../../test/lsp/harness.lua) 直接调用 callback，绕过 transport、真实 initialize、server 状态门控和客户端请求响应。因此这些测试通过不能推出“整套 LSP 已恢复”。

2026-12-12 运行全量 `--test --mem-limit=2`、`node test/lsp/stdio-completion.mjs` 和本仓库 `--test-project`。前两者通过，项目诊断仅剩 Hint。真实 VS Code 自举与大文件编辑结果见 LSP-33。

### P0：先修通现有链路

#### 初始化、工作区与配置

- **LSP-01 — 恢复 rootUri 与无工作区文件模式。** 当前 `LanguageServer:initialized` 只遍历 workspaceFolders；scope 查找没有 fallback，范围外 didOpen 只创建 File，feature 找不到 Scope。对照 v3 [initialize](https://github.com/LuaLS/lua-language-server/blob/3.19.2/script/provider/provider.lua#L111) 和 `script/workspace/scope.lua`。验收：workspaceFolders、仅 rootUri、无根目录、工作区外文件及 untitled 分别打开后可查询、关闭后正确释放；fallback 的范围与隔离方案先确认。入口：[server](../../script/language-server/language-server.lua)、[scope](../../script/scope/scope.lua)。

- **LSP-02 — 修复坐标编码协商的一致性。** 握手已声明选中的 `positionEncoding`。v3 通过 [capability](https://github.com/LuaLS/lua-language-server/blob/3.19.2/script/provider/capability.lua#L48) 返回旧扩展 `offsetEncoding`。验收：默认 UTF-16、声明支持 UTF-8 的客户端在握手、编辑、补全、悬浮、跳转和诊断上使用同一种编码，覆盖中文及非 BMP 字符；是否兼容旧 offsetEncoding 扩展先确认。入口：[initialize](../../script/language-server/capability/lifecycle-messages/initialize.lua)、[编码 getter](../../script/language-server/language-server.lua)。
  - 进展：initialize 已返回协商出的 `positionEncoding`，[capability 测试](../../test/lsp/capability.lua)覆盖 UTF-8/UTF-16 两种客户端；旧 offsetEncoding 兼容与全功能编码验收未做。

- **LSP-03 — 恢复客户端配置能力协商及本地配置入口。** 当前不检查 `workspace.configuration` 就发送请求；didChangeConfiguration 忽略 settings，固定重新请求；配置通知仍待协商动态注册，补全独立注册见 LSP-16。当前加载与监听 `.luarc.json`，虽然解析器支持 JSONC 内容，但没有同等的 `.luarc.jsonc` 文件发现链路。对照 v3 [updateConfig](https://github.com/LuaLS/lua-language-server/blob/3.19.2/script/provider/provider.lua#L29)。验收：支持/不支持 configuration、动态通知注册、配置请求失败、JSON/JSONC 修改及删除、v3 指定配置路径和配置优先级；旧 CLI 兼容范围先确认。入口：[server](../../script/language-server/language-server.lua)、[配置 handler](../../script/language-server/capability/workspace/did-change-configuration.lua)、[配置加载](../../script/config/config.lua)。

- **LSP-04 — 恢复动态工作区增删及释放。** 缺 `workspace/didChangeWorkspaceFolders` 和对应 capability；目前只建立初始工作区。对照 v3 [handler](https://github.com/LuaLS/lua-language-server/blob/3.19.2/script/provider/provider.lua#L246)。验收：新增、移除、重叠根目录、共享库时 scope 归属正确；撤销声明索引、诊断、watcher、后台任务与进度条，不能影响仍存活工作区。依赖 LSP-01/03 的工作区与配置契约。

- **LSP-05 — 完成 open/change/close/reopen 状态闭环。** 关闭时恢复磁盘文本、重置客户端版本和增量合并器，忽略关闭后迟到的 change。同内容切换打开状态复用 AST，刷新 Opened 诊断并更新 pull 的 resultId。见 [hover](../../test/lsp/hover.lua)、[pull](../../test/feature/diagnostic/pull.lua) 和 [stdio](../../test/lsp/stdio-completion.mjs) 回归。

- **LSP-06 — 恢复 didSave 通知与保存调度。** 已注册 [didSave](../../script/language-server/capability/document-synchronization/did-save-text-document.lua) 并声明 save 能力。保存时发布连续补全持有的待发布快照，OnSave 诊断调度待验收。v3 [didSave](https://github.com/LuaLS/lua-language-server/blob/3.19.2/script/provider/provider.lua#L324) 将事件交给诊断调度。验收：保存不重复覆盖未保存文本；即使磁盘 watcher 先到/后到，OnSave 工作区诊断仍按约定执行且不重复启动。依赖 LSP-05；与 LSP-09 联合验收。

- **LSP-07 — 核对加载、重载和磁盘事件的完整性。** watcher 已实现，不应列为“全部缺失”；但当前文件资格只检查 `.lua`，v3 的文件关联和非默认文件编码需对账；重载还需验证移除 library/更换标准库后旧快照和索引撤销。验收：创建/删除/重命名文件与目录、修改忽略项、文件关联、重复配置重载、未保存文件与磁盘修改冲突；重载中旧任务不能覆盖新结果。入口：[load](../../script/scope/load.lua)、[scope](../../script/scope/scope.lua)。依赖 LSP-03/05，涉及新关联/编码策略先确认。

#### 诊断链路

- **LSP-08 — 接入绑定阶段诊断。** [绑定 provider](../../script/feature/diagnostic/providers/binding.lua) 消费六类绑定错误，覆盖禁用、关联位置、UTF-8/16 以及 push/pull。见[事实台账](../skills/luals-server-dev/references/facts/binding-diagnostics.md)。

- **LSP-09 — 恢复诊断依赖失效和工作区调度配置。** 缓存已核对文档版本、VM 代次和打开状态。文件变更仍需调度受影响的其他文件。`workspaceEvent`、`workspaceDelay`、`workspaceRate` 虽有配置定义，当前诊断调度没有消费。v3 [事件调度](https://github.com/LuaLS/lua-language-server/blob/3.19.2/script/provider/diagnostic.lua#L427) 在更新、保存、增删、配置变化时调度。验收：A 修改全局/类/模块后 B 无须编辑即可更新诊断；配置开关、严重度、白名单变化立即生效；OnSave/OnChange/None、负延迟、节流和取消按配置工作。依赖 LSP-03/06/07；跨文件调度策略待确认。

- **LSP-10 — 完成 push 的版本、删除和取消清理。** 当前发布不带文档客户端 version。文档已绑定诊断对象，销毁时会清理刷新计时器和任务。验收：快速连续编辑时旧结果不覆盖新结果；删文件、关临时文档、关工作区、取消未完成诊断后不残留问题或迟到推送；合法关闭仍保留的磁盘文件遵守诊断配置。依赖 LSP-04/05/09。入口：[文件诊断](../../script/feature/diagnostic/file.lua)、[Document](../../script/scope/document.lua)。

- **LSP-11 — 核对诊断输出转换和去重契约。** 已按语义码与起点去重，同范围不同码与编译错误并存。仍需按关联位置所属文档转换，覆盖跨文件、UTF-8/16、tags、禁用、消息本地化。入口：[organize](../../script/feature/diagnostic/file.lua)、[converter](../../script/feature/diagnostic/converter.lua)。

- **LSP-12 — 验收 pull 诊断协议。** 已确定默认 push，仅声明支持 pull 且未声明 publishDiagnostics 时启用 pull。两种模式互斥。已有 [初始化协商](../../script/language-server/capability/lifecycle-messages/initialize.lua) 和[文档与工作区回归](../../test/feature/diagnostic/pull.lua)，覆盖 full、unchanged、依赖变化和打开状态。2026-12-13 两种通道共用后台计算和结果缓存。支持刷新时先读报告，已交付的报告变化后合并刷新。客户端不支持刷新时等待完整结果。进程内测试覆盖语法快报、完整结果、在途合并和失效重试，独立 stdio 回放验证两种能力且均无 push。仍需核对 partialResultToken、多根工作区取消和真实 pull 编辑器交互。依赖 LSP-09/10/11。

#### 传输、取消与状态栏

- **LSP-13 — 修复状态栏旧引擎残留并恢复配置门控。** 当前 [status](../../script/language-server/status.lua) 已使用新 VM 的快照统计，允许缺失初始化选项。v3 [状态栏](https://github.com/LuaLS/lua-language-server/blob/3.19.2/script/provider/provider.lua#L1629) 按初始化选项和 Lua.window.statusBar 控制 show/hide。验收：刷新不加载旧 VM；开启、关闭、缺初始化选项、重复刷新和 shutdown 都不报错或遗留 timer；统计改用新引擎数据。
  - 进展：已移除 `vm.virtual_file` 引用，缺 initializationOptions 时不再报错，实机冒烟中刷新循环无日志错误；Lua.window.statusBar 门控、shutdown 后 timer 清理未做。

- **LSP-14 — 验收并补齐生命周期、取消与断连清理。** handlers 和 Task 取消已有实现，不重做；当前 shutdown 只设置状态，传输出错/EOF 后的 scope、worker、pending request、诊断和进度清理尚无真实进程回归。验收：初始化前请求、重复初始化、未知方法、通知无响应、shutdown 后请求、正常/异常 exit、EOF、请求异常、取消未知/已完成/等待中请求；每个请求至多响应一次，取消不影响其他请求。入口：[server](../../script/language-server/language-server.lua)、[transport](../../script/transport/transport.lua)、[Task](../../script/language-server/task.lua)。v3 的文件更新 ContentModified 关闭调用本来就被注释，不能声称要恢复它；本次另验收新快照的迟到结果防护。

- **LSP-15 — 验收进度协议的客户端能力与请求关联。** 当前会直接请求 workDoneProgress/create 并立即发送 begin，未检查客户端能力或创建响应；诊断取消有回调，但加载进度和请求取消的联动仍需核对。验收：不支持进度的客户端不收到不适用请求；创建失败、begin/report/end 顺序、取消加载/诊断、异常退出均正确收尾。入口：[progress](../../script/language-server/progress.lua)、[scope 加载](../../script/scope/scope.lua)、[scope 诊断](../../script/feature/diagnostic/scope.lua)。依赖 LSP-14 的任务清理契约。

### P1：恢复 v3 日常编辑能力

下表“未接入”指当前没有对应 handler/能力声明，不能从 `script/lsp/spec.lua` 中存在协议类型推断为已实现。语义必须复用新 VM，不移植旧 Coder/Node 接口。

| 待办 | v3 对照方法 / 源码 | 当前与验收目标 | 依赖 |
| --- | --- | --- | --- |
| **LSP-16 补全协议收尾** | completion、completionItem/resolve，见[协议测试](../../test/lsp/completion.lua)与 [stdio](../../test/lsp/stdio-completion.mjs) | 按客户端逐项协商详情和文档，支持重复解析、失效保护、snippet、Markdown、稳定排序、追加编辑与重触发 context。完整候选返回数组。静态客户端使用默认触发集，动态客户端按工作区配置合并单字符触发器。LuaDoc 和后缀见[后缀测试](../../test/feature/completion-postfix.lua)与现有补全测试。 | LSP-02/03 |
| **LSP-17 类型定义与高亮** | textDocument/typeDefinition、textDocument/documentHighlight，见[导航测试](../../test/lsp/navigation.lua)与[连续补全测试](../../test/lsp/completion.lua) | 类、别名、联合类型和函数签名支持 Location 与 LocationLink。文档高亮区分读写、同名绑定、静态键、变参和标签，配对控制流关键字与 region。交互查询覆盖 UTF-8、UTF-16 和编辑后的坐标。 | LSP-02 |
| **LSP-18 重命名** | textDocument/prepareRename、textDocument/rename；v3 `provider/provider.lua:559/600`、`core/rename.lua` | 未接入。验收合法性、冲突、局部/全局/字段/注解/跨文件编辑，取消与版本变化；不能按文本同名替换。 | LSP-02/05/14 |
| **LSP-19 参数签名帮助** | textDocument/signatureHelp；v3 `provider/provider.lua:773`、`core/signature.lua` | 未接入。验收活动参数、冒号 self、重载、变参、嵌套调用、触发与重复触发；signatureHelp 与 completion 的函数骨架不是同一能力。 | LSP-02 |
| **LSP-20 文档与工作区符号** | textDocument/documentSymbol、workspace/symbol；v3 `provider/provider.lua:825/1023` | 未接入。验收层次结构/选择范围、跨文件搜索、增删改后索引刷新、多根隔离及长查询取消。 | LSP-02/04/07/14 |
| **LSP-21 命令基础设施** | workspace/executeCommand；v3 `provider/provider.lua:977` | 未接入。逐项核对 lua.removeSpace、lua.solve、lua.jsonToLua、lua.setConfig、lua.getConfig、lua.autoRequire；exportDocument/reloadFFIMeta 有分支但不在 v3 advertised commands 中，另作兼容决策。验收声明与 dispatcher 一致、参数校验、错误响应及 applyEdit 确认；只执行用户明确请求的编辑。 | LSP-03/14 |
| **LSP-22 代码动作与 CodeLens** | textDocument/codeAction、textDocument/codeLens、codeLens/resolve；v3 `provider/provider.lua:877/930/967` | 未接入。验收动作与诊断 code/range 绑定、quickfix/重构分类、版本过期处理；CodeLens 内容、解析和执行命令完整闭环。 | LSP-08/11/21 |
| **LSP-23 语义着色** | textDocument/semanticTokens/full、textDocument/semanticTokens/range；v3 `provider/provider.lua:1082/1111` | 未接入。验收 legend、token 顺序与差分编码、非重叠范围、配置开关及更新；v3 full 为条件注册，不把 full/delta 当作 v3 已有能力。 | LSP-02/03/05 |
| **LSP-24 内联提示** | textDocument/inlayHint、inlayHint/resolve；v3 `provider/provider.lua:1407/1456` | 未接入。验收参数名/类型提示、范围、padding、tooltip、来源位置、开关与编辑后刷新；旧 $/requestHint 见 LSP-31。 | LSP-02/03 |
| **LSP-25 折叠与颜色** | textDocument/foldingRange、textDocument/documentColor、textDocument/colorPresentation；v3 `provider/provider.lua:1142/1183/1211` | 未接入。验收块/注释/区域折叠和客户端行范围能力；颜色识别、presentation 与替换范围，保留非目标文本。 | LSP-02 |
| **LSP-26 格式化与输入缩进** | textDocument/formatting、textDocument/rangeFormatting、textDocument/onTypeFormatting；v3 `provider/provider.lua:1259/1297/1335`、`core/fix-indent.lua` | 未接入，依赖目录存在不代表已接线。核对 formatter、配置和 .editorconfig；验收整篇/范围/输入格式化、CRLF、缩进、Unicode 编辑范围及关闭行为。didChange 中 v3 fix-indent 的等价行为另验收，不与补全片段缩进混淆。 | LSP-02/03/05 |
| **LSP-27 文件重命名后的模块引用更新** | workspace/didRenameFiles；v3 `provider/provider.lua:190`、`core/modifyRequirePath.lua` | watcher 发现增删不等于恢复此功能。验收文件/目录批量移动、模块搜索路径、引用更新和客户端 applyEdit 响应；避免编辑无关字符串。 | LSP-03/07/14 |
| **LSP-28 已有查询的协议兼容验收** | hover、definition、declaration、implementation、references | 不重做现有语义。补 Location/LocationLink、originSelectionRange、includeDeclaration、空结果、跨文件中文范围、打开前/加载中请求及编辑时过期结果；hover 内容格式协商也需核对。 | LSP-01/02/05/14 |

### 诊断语义差额：另行逐码核对

- **LSP-29 — 对账 v3 诊断生产者与现行语义。** 路由已恢复不代表诊断规则全量恢复。v3 `script/core/diagnostics/` 与当前 [providers](../../script/feature/diagnostic/providers) 对照，当前状态见上方对账表。
  - 待恢复或整合：different-requires。
  - 待通过元编程恢复：missing-local-export-doc。最后评估：codestyle-check、name-style-check、spell-check。
  - duplicate-set-field、inject-field 已实现。cast-local-type 由现有规则承接。
  - `missing-fields` 已有独立 provider。`undefined-env-child` 已由 `undefined-global.lua` 产出，不能因没有同名文件重复列为缺失。复核已有规则的覆盖边界以[诊断事实台账](../skills/luals-server-dev/references/facts/)和现行测试为准；旧例对照见[迁移阻碍报告](./archive/migration-blockers.md)。
  - 对外恢复依赖 LSP-08/09/11；旧例对账完成不代表这里的协议和诊断覆盖验收已完成。

### P2：传输选项及扩展集成

- **LSP-30 — 核对非 stdio 传输兼容。** v3 `script/proto/proto.lua` 的 listen 有 socket 分支；当前 LanguageServer.Options 注解包含 socket/port，但 startTransport 只配置 stdio，Transport 没有对应 socket 实现，main 也未传启动选项。先确认 v4 保留的外部启动契约；若保留，验收参数传递、连接/断连、读写及退出。依赖 LSP-14；不要通过空实现继续宣称支持。

- **LSP-31 — 对账 VS Code 私有集成。** 当前只有 $/status/refresh；缺 v3 的 $/status/click、$/requestHint、$/api/report、$/psi/view、$/psi/select，以及配置事件驱动的 $/languageConfiguration 通知。对照 v3 `provider/provider.lua:1225/1380/1556/1585/1600/1615`。先确认哪些旧扩展契约仍需兼容；保留项要验证请求/通知载荷、选项开关及错误路径。PSI 必须基于新 AST，不能恢复旧对象图；API report 涉及生成文件和配置编辑，需单独确认范围。依赖 LSP-13/21/24，PSI 查询可独立。

### 最终验收

- **LSP-32 — 增加真实 stdio 生命周期集成验收。** 用本仓库宿主启动隔离的小型工作区客户端夹具，走 initialize → initialized → 配置响应 → 加载 → open/change/save/close → shutdown → exit；测试 JSON-RPC 帧、请求/响应/通知、编码、取消、EOF，限定超时并清理本次进程。不得以直接 callback harness 或编辑器当前运行的其他版本替代。依赖 LSP-01 至 LSP-15 的相应路径修复；已有[独立夹具](../../test/lsp/stdio-completion.mjs)，覆盖动态注册与更新、开关文档、增量编辑、push 和正常退出。已覆盖保存触发快照更新，仍缺取消、编码矩阵与 EOF。
  - 首轮 stdio 冒烟（临时驱动，未入库）：握手、didOpen/didChange/didClose、诊断推送、hover、definition、completion、状态栏、shutdown/exit 走通。已修：跨文件 `require` 模块的字段补全为空（`Module<T>` 别名未展开、未收集来源文件 return 表的字段写入）。待办：服务端不规范化客户端 URI，`file:///C:/...` 形式（非 VS Code 客户端）与内部 `file:///c%3A/...` 不一致，导致工作区找不到文件；打开时会给标准库 meta 文件推送空诊断。
- **LSP-33 — 完整编辑会话与性能验收。** 当前主查询和每项恢复的 feature 都走真实客户端一次；记录冷启动、首次查询、编辑后首次补全、诊断刷新、取消响应和多次重载后的资源量。2026-12-13 用户确认优先关注补全和工作区诊断。补全与单文件诊断以 100 ms 为体验目标。大文件允许更久，优先保证后台及时让出，尤其不能拖慢补全。悬停和跳转约 1 秒可以接受。单独报告语法快报、完整语义诊断和工作区总耗时，不用快报代替完整诊断。覆盖多根、只给 rootUri、无工作区、UTF-8/16、不支持可选能力的客户端。功能变更跑定向与全量测试，收尾读取问题面板；按批次更新本表状态、测试证据和未解决项。
  - 2026-12-13 验证 LSP-17。VS Code 中从 main.lua 第 41 行的 eventLoop 转到类型定义，光标落在 script/tools/event-loop.lua 第 4 行第 11 列，普通定义仍指向 script/luals.lua 的赋值。高亮返回当前文件的读取范围。旧项目 script/parser/compile.lua 在加载后连续请求 50 个位置，高亮中位 11 ms、P95 14 ms、最长 81 ms，类型定义中位 1 ms、P95 4 ms，50 处中 7 处有类型目标。自举扫描 328 个文件，工作区诊断 9.259 秒，68 条 Hint。编辑器冷启动期间另观察到后台诊断连续执行 101 ms 和 154 ms，前者停在 assign-type-mismatch 的查询检查点，后者停在规则边界，具体耗时来源待复测。
  - 文档高亮在尚未发布的语法快照上仅做词法绑定，保留当前补全视图。快照正式发布时接管同一份绑定。字段按静态路径和稳定局部别名匹配，无法证明一致的动态键与重绑别名不跨对象合并。标签跳转与高亮共享绑定诊断收集的可见目标。
  - 2026-12-13 继续检查自举。独立 stdio 访问 12 处符号和模块字符串，核对 hover 与 definition。VS Code 复验 EventLoop、VM:prepareGraph、bee.time.monotonic 和 bee.copy_options.overwrite_existing。具名 @meta 优先于路径匹配，@meta _ 不参与导入，匿名 @meta 沿用文件路径。局部表字段直接绑定类表时，跨模块保留类字段契约与其他初始化成员。Scope.vm 明确声明 VM，日志通道直接绑定非空断言返回值。
  - 同日复测 323 个项目文件，工作区诊断 9.193 秒，68 条 Hint，错误、警告、信息均为 0，GC 后 Lua 堆 104.36 MiB。代码块按起点二分并沿外层查找。工作区先调度尚未完成控制流的超大文件（本轮以 16384 个 AST 节点为界），减少其他文件首次读取模块时的同步建图。修改普通文件保留已有路径命中，配置、文件集及具名 meta 发布变化时刷新。两轮独立进程打开旧项目，均未观察到连续执行超过 100 ms 的协程；同下方 compiler.lua 场景，共 6 次编辑、144 次补全，全部包含 abs，中位 7 ms、P95 31 ms、最慢 74 ms。完整文件诊断中位 386 ms，最长连续片段 45 ms。样本最大值有波动，冷启动仍可能按需同步构图。
  - 2026-12-13 已实现。跨文件全局表的其他字段求值失败时，静态路径可能足以跳到唯一的工厂函数，但调用返回值仍不确定。尝试在调用求值失败时普遍采用导航来源，在当时的自举扫描中出现 42 条非 Hint 诊断，已撤回试验。仅悬浮和签名帮助可展示唯一且无已知冲突的候选声明。返回值按位置保留已知部分，无法推断的项显示 `unknown?`，不影响 VM 求值或诊断。见[验收清单](../../openspec/changes/rewrite-ast-vm/tasks.md)。
  - 2026-12-13 已实现。闭包可继承外层局部变量在创建点成立的非空事实。只在判空前赋值不妨碍继承。若创建后仍有可达写入、循环可回到写入点或其他闭包可能改写绑定，保守处理。
  - 2026-12-13 对比 `28d5d8707`，旧项目 `compiler.lua` 在末尾编辑 3 轮，停键 350 ms 后每 35 ms 请求一次数学库成员补全，每轮 24 次并核对 abs。独立 stdio 进程计时，72 次往返中位数均为 7 ms，P95 从 50 降至 29 ms，最大值从 64 降至 43 ms。文件诊断三轮中位数从 515 降至 409 ms，最长连续执行从 77 降至 14 ms。自举项目扫描 323 个文件，工作区诊断墙钟 9.127 秒，68 条 Hint。本轮扫描中未记录超过 100 ms 的协程执行片段。阈值用于定位热点，单轮极值不作为保证。
  - 2026-12-13 在旧项目的 `script/vm/compiler.lua` 尾部逐字输入，v4 独立 stdio 进程等待首次工作区诊断完成后测得日志类 15 个成员，点号补全含一次详情请求 79 ms。输入点号至语法错误发布 24 ms，删除至清除 25 ms。完整单文件规则计算 701–785 ms，另有 350 ms 静默期，超出 100 ms 目标。优先分析 `await-in-sync` 和 `need-check-nil`。自举项目独立扫描 323 个 Lua 文件，工作区诊断墙钟 9.408 秒，68 条 Hint，其他级别为 0。
  - 2026-12-12，VS Code 自举窗口 `main.lua` 的 EventLoop 返回 14 项，首次请求 248 ms，后续 12、13、12 ms，单项解析 0–2 ms。服务日志按接收请求到写响应计时。旧项目 2813 行 compiler.lua 的单次编辑中，130 个成员的补全仍有超过 1 秒的样本，连续输入另测。
  - 同日使用 v4 打开旧项目，在 2813 行 `script/vm/compiler.lua` 末尾通过 VS Code 逐字符输入，命令间隔约 50 ms 外加 MCP 耗时，逐次撤销。原来三次点号请求有两次在后续输入后返回空。加入解析排队、前缀检查、诊断让行和局部类索引后，两轮共六次均包含目标成员。130 项的四次服务端耗时为 660、604、614、639 ms，37 项的两次为 325、402 ms。数据不含弹窗渲染。仍需优化大文件重新绑定、流分析与候选求值。
  - 同日优化比较状态传播、字段覆盖检查、方法签名索引与类字段求值后，在首轮诊断完成的同一 VS Code 工作区再做两轮。6 次均包含目标成员，130 项的服务端耗时为 473、451、475、458 ms，37 项为 433、309 ms。后者样本不足以说明有改善。自举窗口 EventLoop 返回 14 项，3 次分别为 5、3、4 ms。
  - 直接对照 v3（`610157a15`）和当前重写分支。独立 stdio 进程加载同一 v3 项目，配置关闭后台诊断，确认项目预加载后打开 `compiler.lua`，等 1.7 秒，在末尾添加局部赋值前缀，120 ms 后每 90 ms 输入一个字符，点号后立即请求并继续输入。按客户端发请求到收到响应计时，不含 UI。两轮 VM 首次请求 v3 为 232、213 ms，当前 v4 为 1376、1347 ms。后续 6 次分别为 192–299、182–299 ms。第二轮末次按名称去掉参数后，v4 的 130 项包含 v3 的 87 项，额外 43 项在源码中可找到定义或赋值。数学库均为 37 项，v3 为 34–39 ms，当前 v4 为 127–220 ms。首请求与少量候选的成本仍待优化。

  - 同日优化全局接收者和环境别名判定。v4 使用相同采集配置时，首个 130 项请求从 1307 降至 549 ms，37 项请求从 193、136 降至 103、46 ms。Tracy 之前完整记录 5 个请求，之后为 6 个，单次最长流分析从 712 降至 98 ms。前后导出的两组名称分别一致。
  - 另用默认配置独立启动 v3 和当前分支。等各自首轮诊断完成后在 v3 项目同一大文件末尾逐字符输入，按 stdio 往返计时。v3 的 VM 87 项为 252、448、107、115 ms，数学库 37 项为 278、45 ms。v4 的 VM 130 项为 177、289、173、177 ms，数学库 37 项为 49、47 ms。两版返回范围不同，样本不能推断整体性能。
  - 关闭 Tracy 的 VS Code 旧项目窗口两轮 6 次均命中目标。130 项服务端耗时 497、572、455、464 ms，37 项为 75、83 ms。首组点号触发后只有一次补全，后四次变更在服务写出响应之后才被处理。简单的候选过滤复用无法消除首请求阻塞。
  - 2026-12-12 连续输入复用补全快照。测试覆盖同词退格、关键字前缀、成员触发、UTF-16 范围、延迟详情、非连续编辑、保存和停键更新。增加后缀、条件块和函数片段回归。独立扫描 316 个 Lua 文件，工作区诊断耗时 22.598 秒。两个窗口分开重启，分别发布 458、352 个文件，自举面板与独立扫描均为 69 条 Hint，其他级别为 0。EventLoop 连续三次均有 14 项，服务端为 6、4、4 ms。
  - VS Code 旧项目窗口使用当前 v4，在 `script/vm/compiler.lua` 末尾从空行逐字输入，130 项请求为 443、507、397、418 ms，37 项为 83、34 ms。先悬停预热接收者再输入成员分隔符时分别为 154、161 ms 和 22 ms。共 9 次均命中预期候选，已还原文件和自动保存设置。新输入接收者的首请求仍慢。
  - 独立 stdio 对照使用同一 v4、同一文件和悬停预热，关闭诊断。仅在对照进程禁用补全视图，130 项往返为 306、216、202、201 ms，启用时为 188、53、68、52 ms。37 项为 76、49 ms 和 10、10 ms。两组最终导出的候选名称分别一致。该样本不代表从空行输入或客户端渲染耗时。

  - 2026-12-12 同行空白编辑。在 v3 项目 `script/vm/compiler.lua` 第 2809 行开头交替加空格和退格，预热后立即悬停 getNode。相同 v4 独立 stdio 进程关闭诊断，禁用空白复用时 10 次编辑至悬停响应中位数 112.5 ms，开启时 5 ms。真实 VS Code 中插入和撤销各三次，单独计算 hover 请求到响应为 9、5、6、6、6、6 ms，范围随编辑在列 20–27 与 21–28 之间切换。以上未计 UI 渲染，不代表新增读点或首次补全。

  - 2026-12-12 函数流分析复用。v3 项目 `script/vm/compiler.lua` 第 2809 行交替增删一个读取字段的局部声明，立即请求原字段悬停。独立 stdio 关闭诊断，完整求解和开启复用按前后交叉顺序各跑两轮，每轮 10 次，耗时中位数分别为 109.5、109.5 ms 和 83.5、84 ms。文件结尾一次插入局部声明到点号并请求补全，首次 515 → 463 ms，后续 6 次中位数 178 → 149.5 ms。两组 130 项名称一致。
  - 同日真实 VS Code 旧项目窗口连续输入两轮，VM 130 项服务端为 332、407、434、370 ms，数学库 37 项为 33、30 ms。操作包含逐字符变化和客户端触发，不能与独立进程的单次插入直接比较。首次请求仍有明显延迟。

  - 2026-12-12 局部读取后的求值复用。v3 项目 `script/vm/compiler.lua` 第 2813 行一次插入局部声明至 VM 点号，独立 v4 进程关闭诊断，先悬停预热，交叉顺序测试两轮。仅关闭本轮复用时首次 489、484 ms，开启时 460、467 ms。每组后续 12 次编辑到响应的中位数从 153 ms 降至 106.5 ms，首轮导出的 130 项候选名称排序后哈希一致。
  - 同日真实 VS Code 旧项目窗口逐字符输入两轮，服务端收到点号补全请求至响应，VM 130 项为 273、262、415、221 ms，数学库 37 项为 37、59 ms，分别包含 getNode 和 abs。未计 UI 渲染。仍有超过 400 ms 的样本，不能按独立进程预热数据推断实机首次延迟。

  - 2026-12-12 按需建流图。旧项目 `script/vm/compiler.lua` 第 2813 行先插入局部声明，等待 120 ms 后逐字输入，每字间隔 90 ms。独立 v4 进程关闭诊断，关闭 Tracy，按 b8f6a8cda、工作树、工作树、b8f6a8cda 的顺序运行。两组 VM 点号补全首次往返分别为 536、530 ms 和 464、472 ms，后续每组 6 次中位数为 108 和 33.5 ms。VM 130 项与数学库 37 项的标签、种类和文本编辑一致。
  - 单独开启 Tracy 采集，首次 VM 请求中的流分析从 37 次减少到 27 次，后续三次从每次一次降到零次。保留按需建图，仅在独立进程禁用第三阶段求值复用，按关、开、关测试，预热后每轮中位数为 148、30、202 ms。两项优化在这个输入场景中有互补作用。首次仍需分析模块与无返回注解的函数。
  - 在真实 VS Code 旧项目窗口关闭并重开文件三轮，每轮逐字输入两次 VM 和一次数学库。点号补全的服务端耗时依次为 VM 88、90、102、68、277、71 ms，中位数 89 ms，数学库 32、31、30 ms。均包含目标候选。未计 UI 渲染。277 ms 样本中，服务端收到名称末字与点号相隔 403 ms。独立进程固定停顿 450 ms 后，三个预热请求均重新出现一次流分析。停键后已有真实读点，暂保留对收窄信息的完整查询。
  - 同文本重开再查询当前快照时，原实现保留了旧的解析会话号，第一次编辑会额外清空求值缓存。已用 `test/lsp/value-cache.lua` 回归这一情况和丢弃未保存修改的情况。原有延迟详情仍按客户端会话隔离。

  - 2026-12-12 控制流分析。对照 c4e5409d4，在独立进程完成解析和词法绑定后，依次对 v3 项目 `script/` 下的 vm/compiler、parser/compile、core/completion/completion、parser/luadoc、provider/provider、parser/guide、utility 和 vm/tracer 执行首次建图，包含绑定诊断。关闭采样，按旧、新、新、旧、旧、新交叉跑三组。合计耗时中位数 962 → 427 ms，其中 parser/compile 为 659 → 189 ms，vm/compiler 为 78 → 67 ms。八个文件建图后 GC 保留的堆增量约 8,812 → 7,517 KiB。
  - 同一基准扩大到 v3 项目全部 438 份项目源码，旧版三轮 2444、2415、2456 ms，本轮 1363、1314、1352 ms。GC 后堆增量 36,261 → 22,852 KiB。发现顶层方法转移写入时丢失固定键，导致不同键的覆盖关系随遍历顺序变化。旧版单独补上固定键后，对字段约束排序、对同一结束偏移的写入按目标节点排序，逐项比较 57,580 条返回流、读点、写入和诊断记录，结果一致。
  - 另测独立 stdio 往返。使用前一轮 compiler.lua 的逐字序列，关闭诊断和 Tracy。VM 首次点号旧 459、464 ms，新 437、415 ms。双方后续六次中位数均为 31.5 ms。改为点号前停顿 450 ms，后续六次中位数 106 → 95.5 ms。对照中标签、种类、文本编辑一致。
  - 同工作区内存对照。Windows 独立 stdio 服务，v3 为 610157a15，v4 分别测 c4e5409d4 和本轮优化中间版本（尚未加入按函数排除无关写入的判断）。先 v3 后 v4，再反序执行。仅指定日志目录，保留默认诊断和内存设置，不强制 GC。按预加载日志核对 438 份项目源码路径完全一致，默认库 v3 另有 22 份，v4 另有 20 份。每秒采样服务 PID 的 WorkingSet64，空闲阶段取最后 10 秒中位数，单位 MiB。
  - 初次诊断结束后空闲 20 秒，v3 两轮 548.9、547.3，v4 为 182.4、163.4。打开 compiler.lua，在末尾逐字输入和撤销六次，关闭后空闲 60 秒，v3 为 593.6、589.3，v4 为 197.1、175.3。峰值工作集 v3 为 629.6、626.3，v4 为 229.3、182.0。默认功能与候选范围有差异，工作集还受分配器和 GC 时机影响，不能用单次工作集变化推算某一个优化的收益。
  - 最终流分析版本补测相同默认会话，诊断后工作集 163.3 MiB，编辑后空闲一分钟为 170.8 MiB，峰值 180.6 MiB。此处统计独立语言服务进程，不包含编辑器。
  - 2026-12-12 诊断耗时对照 c2668e9c2。自举项目 322 份源码，`--test-project` 诊断阶段单次墙钟 21.899 → 15.324 秒。另开 Tracy 复测 19.540 → 15.493 秒。两次复测均为 69 条 Hint，按文件、规则、级别和消息比较一致，无 Error、Warning 和 Information。
  - Tracy 中，按弃用声明名排除无关的静态字段后，deprecated 累计 3503 → 1131 ms。匹配的静态名称和下标表达式仍通过 VM 查来源。每轮文件诊断复用文本行索引和注解分组后，undefined-doc-param、incomplete-signature-doc、missing-global-doc 和 doc-field-no-class 四项合计 2071 → 159 ms。当前耗时较多的还有 param-type-mismatch、绑定及 undefined-field，各项会共用求值缓存，需同时看总耗时。
  - 默认配置、无 Tracy 的独立 stdio 服务打开 v3 工作区。启动到收到 458 个不同 URI 的诊断发布，按 250 ms 间隔检查，单次 20.627 → 15.404 秒。compiler.lua 末尾逐字输入的六次补全往返分别为 36、17、31、29、15、29 ms，VM 与 math 分别返回 130 和 37 项，均包含目标。
  - 2026-12-12 对照 cc6c5bdf5。在同一份自举源码上，旧引擎预加载该提交中的对应模块，新引擎直接加载工作区模块。串行按旧、新、新、旧、旧、新交错运行，均为 322 个项目文件、3,266,443 字节，关闭 Tracy。诊断阶段墙钟旧 15.458、15.511、15.368 秒，新 10.496、10.573、10.403 秒，中位数下降 32.1%。六轮 69 条 Hint 的文件、规则、级别、消息和起止位置完全一致，诊断后 GC 的 Lua 堆为 101.14–101.16 MiB。
  - 临时采样发现仅全局名 `ls` 就查询 41,290 次，每次涉及 36 份文件、83 处写入。VM 同一代内复用静态来源，写入文件内部按读点过滤。单轮文件诊断中共用调用签名，按语句链检查返回及中断，扫描让出器直接调用计数函数。对照前轮与本轮的 Tracy，三条参数检查合计 4187 → 2190 ms，undefined-field 1701 → 1005 ms，redundant-return 和 code-after-break 合计 438 → 35 ms。首次建图和求值可能计入先执行的规则，各规则时间不能作为独立收益相加。
  - v3 工作区独立 stdio 服务复测，默认配置、无 Tracy，启动到发布 458 个 URI 的单次时间 15.404 → 13.402 秒，六次补全往返为 30、16、27、28、15、30 ms，候选数与目标项保持一致。已通过全量测试、事实台账、普通及 Tracy stdio 测试。
  - 2026-12-12 对照 97e0bb72e 的控制流和结构类型比较。固定该提交的自举项目 322 份源码和 v3 工作区 438 份源码。先完成解析与词法绑定，分别测首次建图（含绑定诊断）。单次自举 2419 → 1811 ms，v3 项目 1306 → 1209 ms。按此前方案规范化字段约束及同位置写入的顺序后，74,682 和 57,580 条返回流、读点、写入与诊断记录逐条相同。文件检查结束后没有保留新的字段比较缓存。
  - 自举参数规则的临时对照中，17,272 次类型比较的结果完全一致。按文件复用非泛型类的完整字段后，枚举次数 2971 → 777，比较累计 0.980 → 0.497 秒。两种比较在同一进程中先后执行，正式扫描关闭此计数。
  - 同一份工作区源码（322 个文件，3,269,269 字节）交错运行旧、新、新、旧、旧、新引擎。关闭 Tracy，旧引擎预加载对应提交中三个模块。诊断阶段墙钟旧 10.291、10.447、10.387 秒，新 9.233、9.282、9.345 秒，中位数降低 10.6%。69 条 Hint 的文件、规则、级别、消息和起止位置六轮一致，诊断后 GC 的 Lua 堆 101.29–101.30 MiB。
  - 默认配置独立 stdio 打开 v3 工作区，按新、旧、旧、新交错。启动到 458 个不同 URI 发布诊断，新 13.404、13.376 秒，旧 13.522、13.642 秒，轮询间隔 250 ms。四轮各在 compiler.lua 末尾做六次点号补全，候选名称集合一致。VM 往返中位数旧 29.5、新 32.5 ms（各八次），math 旧 15.5、新 16 ms（各四次），本轮未体现补全加速。另开 Tracy 复查，六次均复用快照，编辑阶段未见 vm.flow 与参数类型检查，补全请求开始到候选返回期间主文件 vm.bind 约 6–12 ms，VM 的 completion.fields 约 14–18 ms，可继续定位这两处。
  - 2026-12-12 对照 07a834324，两个版本均为 v4 服务。默认配置独立 stdio 打开 v3 工作区，等 458 个 URI 发布完成后，在 compiler.lua 末尾以 90 ms 间隔逐字输入，计点号请求到响应。旧、新、新、旧交错四轮，VM 每版 8 次，中位数 32.5 → 18 ms，math 每版 4 次，中位数 16.5 → 8.5 ms。分别为 130 和 37 项，候选标签、种类、文本编辑与基线一致。启动到诊断发布完成旧 13.398、13.148 秒，新 13.152、13.251 秒，轮询粒度为 250 ms。
  - 同一序列另开 Tracy，六次均命中旧视图。首字符后约 40 ms 准备旧快照词法绑定，主文件绑定约 6 ms 已在点号请求前完成。合并类只在没有继承、索引签名和泛型实参时复用字段写入的来源声明。VM 的 completion.fields 约 8–11 ms。跨文件直接写入先排除声明文件没有对应全局名称的候选，仍检查遮蔽。
  - 关闭诊断与 Tracy 的独立进程对照。首次 VM 补全 367 → 352 ms，首次 math 补全 76 → 9 ms。VM 在点号前停顿 450 ms，后续三次中位数 90 → 79 ms。首次 VM 仍需对模块依赖和多处类扩展求值，冷启动可继续测量。自举扫描 322 个项目文件，诊断阶段 9.419 秒，69 条 Hint。

- [ ] **冷文件内存策略（2026-12-12 用户建议，后续评估）。** 当前优先优化耗时。后续单独测量长期未访问文件，尤其是 meta 文件以及语义依赖单向的文件，区分快照、绑定、流分析与求值结果各自的保留量。比较按需丢弃可重建中间结果、压缩存储和二进制序列化，参考 `D:/github/utility` 的序列化库。评估重新访问延迟、依赖失效、节点身份和维护成本后再决定是否实施。

- [ ] **第三方库配置的工作区信任（v3 3.19.4）。** 服务端 `3118a3da0` 和上层插件 `08941a0` 的差异、受限配置与加载回归见 [OpenSpec 任务](../../openspec/changes/rewrite-ast-vm/tasks.md)「第三方库配置的工作区信任」。与 Plugin 分别验收。

- [ ] **长期复查元编程读取工作区文件的外传风险。** 允许通过宿主只读访问工作区内的非 Lua 文件，前提是数据不能外传。每次新增读取能力或修改宿主接口、客户端渲染、跳转、日志和遥测时，按 [OpenSpec 验收清单](../../openspec/changes/rewrite-ast-vm/tasks.md#元编程读取工作区文件与防止数据外传2026-12-14) 复查。

- [ ] **Plugin 恢复时检查工作区信任。** 加载前按 OpenSpec 的「Plugin 工作区信任」任务验收，参考 v3 的 `test/tclient/tests/plugin-trust.lua`。保留未受信任工作区中的 Custom 沙盒功能。

- [x] **重载方法补全的接收者展示（2026-12-13）。** 每条重载独立识别接收者，裸 self 可推断声明类。冒号补全省去接收者，点号补全只保留一个。实机验证 GCHost.bindGC 的表和函数两条候选均只提示 obj，插入文本及诊断见 7.4c-METHOD-RECEIVER。

- [ ] **实机空前缀补全耗时（2026-12-13）。** V4 自举工作区重启并加载后，通过 VS Code Operator 在 `script/feature/calls.lua` 的 hints 排序回调起点请求补全（当时为 191 行 23 列）。verb 日志中两次重启首个请求分别约 1237、560 ms，返回 1016 项，重复请求约 161 ms。独立 stdio 进程等待 397 份诊断后，该处改动前后均约 40–50 ms。后续对齐客户端配置、打开文档和请求时序，分开测量全局候选、文档信息和响应编码，暂未确定归因。
- [x] **自举启动期间的协程让出（2026-12-13）。** 按请求与响应时间核实 `main.lua` 第 45 行的两段阻塞。工作区加载完成后，首次悬浮 `ls.eventLoop` 从 363 ms 降至 146 ms，随后首次 `ls.` 补全从 363 ms 降至 98 ms。悬浮保持 `EventLoop`，补全保持 31 项。独立进程对照和剩余耗时见 [OpenSpec 任务](../../openspec/changes/rewrite-ast-vm/tasks.md)「冷启动的全局读取」。
- [x] **首次请求直接补全（2026-12-13）。** 已复查输入排队。按 80 ms 间隔将 `ls.` 补到 `ls.ev`，三次响应中位耗时从 268、194、119 ms 降至 154、80、7 ms。普通全局名跳过无关的 `@cast` 接收者求值，stdio 在线程内读完整条消息后再交给主线程。首次仍有约 130 ms 连续计算，重复补全约 15 ms。对照条件见 [OpenSpec 任务](../../openspec/changes/rewrite-ast-vm/tasks.md)「冷启动连续输入」。

- [x] **验证客户端重复启动（2026-12-13）。** 插件串行处理启动、停止和授权重启，等待旧客户端释放，再注册新悬浮。客户端生命周期测试 6 项通过。两个 Insiders 窗口重新加载插件后，分别在 v4 自举和 v3 仓库中验证 v4 服务，重启后直接请求悬浮均得到预期类型。v4 的首次悬浮约 1.1–1.2 秒，v3 仓库中约 0.5 秒。
  - 开发模式曾有一次标准输出工作线程创建失败，底层通道错误也可能表示事件对象初始化失败。另一次卡死停在同一启动阶段，尚未证明两者同因。参考 v3 改用 `bee.filesystem` 查找调试器，避免多个线程并发启动外部命令。之后默认和开发模式各 100 次独立 stdio 初始化、关闭与退出全部通过，耗时中位数分别为 105 和 128 ms。

## 不应误列的“恢复任务”

- stdio、三个文档同步 handler、主要查询、watcher、Task 取消、诊断 push 已有实现，任务应修缺口和补验收，不从零重写。
- 未发现 v3 声明实现 semanticTokens/full/delta、call hierarchy、type hierarchy 等的证据，不因 LSP 标准包含它们就列为 v3 恢复。
- workspace/didChangeWatchedFiles 不是本次从 v3 得出的缺失项：v3 与当前都存在自己的文件 watcher，先验收实际文件事件闭环。
- 文档拉取诊断和文件更新自动 ContentModified 不能按“v3 完整实现”照搬：前者 preview，后者实际关闭调用被注释。
- 语义差异沿用[重构设计](../../openspec/changes/rewrite-ast-vm/design.md)及已确认决定，v3 只用于行为对照，不覆盖新引擎契约。
