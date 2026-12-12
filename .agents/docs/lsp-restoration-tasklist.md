# LSP 恢复核对与 Tasklist

## 核对范围与结论

- 核对日期：2026-12-11；当前代码基线：`037d52388`。
- v3 对照：本仓库本地标签 `3.19.2`（提交 `b144c872f`）。以下 v3 链接便于定位，核对使用本地 Git 对象，没有运行上游二进制或读取其他工作区。
- 重构前对照：`688e8c889`。该版本已经采用部分新 LSP 外壳，不等于完整 v3；因此不能只比较这个基线来判断 v3 功能是否恢复。
- 本文是源码核对和待办，不是新的语义设计决议或实施授权。旧测试迁移已完成，证据见[重构任务清单](../../openspec/changes/rewrite-ast-vm/tasks.md#7-旧测试迁移已完成)；复杂语义差异、兼容策略和显著成本取舍仍需先确认。
- 优先级为建议：P0 修通现有链路；P1 恢复日常编辑功能；P2 恢复扩展集成及可选能力。无明确依赖的任务不必串行。

**结论：常规 stdio 启动、文档增量同步、主要查询和部分诊断已接线，但尚未恢复到 v3 的完整编辑体验，也未完成真实客户端端到端验收。**

源码中 v3 有 48 处方法注册，当前有 20 个方法注册；共同方法名 19 个，当前新增 `textDocument/declaration`，v3 另有 29 个方法名当前未注册。这是入口盘点，**不是完成率**：

- v3 `textDocument/semanticTokens/full` 受 `useSemanticByRange` 控制。
- v3 `textDocument/diagnostic` 受 `PREVIEW` 控制，而且也采用触发 push 后返回 `unchanged` 的过渡实现。
- v3 `workspace/diagnostic` 有 handler，但未宣告 workspace diagnostic capability。
- 当前 `completionItem/resolve` 原样返回参数；注册存在不代表已恢复 v3 延迟解析。
- 当前 `textDocument/declaration` 不等于 v3 `textDocument/typeDefinition`，不能互相抵账。

## 已有实现与证据边界

| 层次 | 当前状态 | 证据 |
| --- | --- | --- |
| 启动与传输 | 常规入口创建 server，接 stdio、JSON-RPC 编解码和 Task 分发 | [main](../../main.lua)、[server](../../script/language-server/language-server.lua)、[transport](../../script/transport/transport.lua) |
| 生命周期 | initialize、initialized、shutdown、exit、请求取消有 handler；有状态门控 | [注册入口](../../script/language-server/init.lua)、[Task](../../script/language-server/task.lua) |
| 文档同步 | didOpen、didChange、didClose 已注册；支持增量与全文更新、版本过滤和坐标转换 | [文件层](../../script/file/file.lua)、[file 回归](../../test/file/init.lua)、[LSP hover 回归](../../test/lsp/hover.lua) |
| 工作区 | 初始 workspaceFolders、scope 扫描、真实 meta、library、磁盘 watcher、配置重载已有代码 | [scope](../../script/scope/scope.lua)、[load](../../script/scope/load.lua)、[config 回归](../../test/config/init.lua) |
| 主要查询 | hover、completion、definition、declaration、implementation、references 调用新 feature/VM | [feature 入口](../../script/feature/init.lua)、[协议注册](../../script/language-server/init.lua) |
| 协议回归 | UTF-16 hover 与依赖更新、补全编辑、定义/声明/实现分流已有直接 handler 回归 | [capability](../../test/lsp/capability.lua)、[hover](../../test/lsp/hover.lua) |
| 诊断 | 已迁移 provider、文件与 scope 调度、push、两个 pull handler 存在；绑定诊断尚未消费 | [诊断入口](../../script/feature/diagnostic/init.lua)、[文件调度](../../script/feature/diagnostic/file.lua)、[scope 调度](../../script/feature/diagnostic/scope.lua) |
| 诊断测试 | push 用 mock client，pull 直接调用 handler；还不是 wire-level 验收 | [push](../../test/feature/diagnostic/push.lua)、[pull](../../test/feature/diagnostic/pull.lua) |
| 进度与取消 | 进度通知和显式请求取消已有实现；客户端能力与清理仍需验收 | [progress](../../script/language-server/progress.lua)、[取消 handler](../../script/language-server/capability/lifecycle-messages/cancel-request.lua) |

[harness](../../test/lsp/harness.lua) 直接调用 callback，绕过 transport、真实 initialize、server 状态门控和客户端请求响应。因此这些测试通过不能推出“整套 LSP 已恢复”。

同一代码基线在本次会话上一轮已运行 `bin\lua-language-server.exe --test --mem-limit=2`：全量通过，实际总耗时 13.22 秒。本轮只核对代码和编写文档，没有新增或执行真实客户端测试；下列静态风险未冒充运行时复现。

## P0：先修通现有链路

### 初始化、工作区与配置

- [ ] **LSP-01 — 恢复 rootUri 与无工作区文件模式。** 当前 `LanguageServer:initialized` 只遍历 workspaceFolders；scope 查找没有 fallback，范围外 didOpen 只创建 File，feature 找不到 Scope。对照 v3 [initialize](https://github.com/LuaLS/lua-language-server/blob/3.19.2/script/provider/provider.lua#L111) 和 `script/workspace/scope.lua`。验收：workspaceFolders、仅 rootUri、无根目录、工作区外文件及 untitled 分别打开后可查询、关闭后正确释放；fallback 的范围与隔离方案先确认。入口：[server](../../script/language-server/language-server.lua)、[scope](../../script/scope/scope.lua)。

- [ ] **LSP-02 — 修复坐标编码协商的一致性。** 当前 server 可选择 UTF-8，但 initialize 直接返回静态 capabilities，没有声明选中的 `positionEncoding`；客户端可能仍按默认 UTF-16 解释。v3 通过 [capability](https://github.com/LuaLS/lua-language-server/blob/3.19.2/script/provider/capability.lua#L48) 返回旧扩展 `offsetEncoding`。验收：默认 UTF-16、声明支持 UTF-8 的客户端在握手、编辑、补全、悬浮、跳转和诊断上使用同一种编码，覆盖中文及非 BMP 字符；是否兼容旧 offsetEncoding 扩展先确认。入口：[initialize](../../script/language-server/capability/lifecycle-messages/initialize.lua)、[编码 getter](../../script/language-server/language-server.lua)。
  - 进展：initialize 已返回协商出的 `positionEncoding`，[capability 测试](../../test/lsp/capability.lua)覆盖 UTF-8/UTF-16 两种客户端；旧 offsetEncoding 兼容与全功能编码验收未做。

- [ ] **LSP-03 — 恢复客户端配置能力协商及本地配置入口。** 当前不检查 `workspace.configuration` 就发送请求；didChangeConfiguration 忽略 settings，固定重新请求；没有 v3 的动态注册。当前加载与监听 `.luarc.json`，虽然解析器支持 JSONC 内容，但没有同等的 `.luarc.jsonc` 文件发现链路。对照 v3 [updateConfig](https://github.com/LuaLS/lua-language-server/blob/3.19.2/script/provider/provider.lua#L29)。验收：支持/不支持 configuration、动态通知注册、配置请求失败、JSON/JSONC 修改及删除、v3 指定配置路径和配置优先级；旧 CLI 兼容范围先确认。入口：[server](../../script/language-server/language-server.lua)、[配置 handler](../../script/language-server/capability/workspace/did-change-configuration.lua)、[配置加载](../../script/config/config.lua)。

- [ ] **LSP-04 — 恢复动态工作区增删及释放。** 缺 `workspace/didChangeWorkspaceFolders` 和对应 capability；目前只建立初始工作区。对照 v3 [handler](https://github.com/LuaLS/lua-language-server/blob/3.19.2/script/provider/provider.lua#L246)。验收：新增、移除、重叠根目录、共享库时 scope 归属正确；撤销声明索引、诊断、watcher、后台任务与进度条，不能影响仍存活工作区。依赖 LSP-01/03 的工作区与配置契约。

- [ ] **LSP-05 — 完成 open/change/close/reopen 状态闭环。** 这不是重新实现已存在的三个 handler。源码可见 `removeByClient` 保留磁盘内容时不发变更事件，也不重置 clientVersion；同内容 open 不触发内容变更。需覆盖关闭未保存编辑后恢复磁盘快照、重新打开后版本从低值开始、Opened-only 诊断随打开状态变化等。验收这些场景下 AST/VM/诊断与实际文本一致，并补真实协议回归。入口：[File](../../script/file/file.lua)、[Document](../../script/scope/document.lua)。

- [ ] **LSP-06 — 恢复 didSave 通知与保存调度。** 当前缺 `textDocument/didSave`，也没有 save capability；v3 [didSave](https://github.com/LuaLS/lua-language-server/blob/3.19.2/script/provider/provider.lua#L324) 将事件交给诊断调度。验收：保存不重复覆盖未保存文本；即使磁盘 watcher 先到/后到，OnSave 工作区诊断仍按约定执行且不重复启动。依赖 LSP-05；与 LSP-09 联合验收。

- [ ] **LSP-07 — 核对加载、重载和磁盘事件的完整性。** watcher 已实现，不应列为“全部缺失”；但当前文件资格只检查 `.lua`，v3 的文件关联和非默认文件编码需对账；重载还需验证移除 library/更换标准库后旧快照和索引撤销。验收：创建/删除/重命名文件与目录、修改忽略项、文件关联、重复配置重载、未保存文件与磁盘修改冲突；重载中旧任务不能覆盖新结果。入口：[load](../../script/scope/load.lua)、[scope](../../script/scope/scope.lua)。依赖 LSP-03/05，涉及新关联/编码策略先确认。

### 诊断链路

- [x] **LSP-08 — 接入绑定阶段诊断。** [绑定 provider](../../script/feature/diagnostic/providers/binding.lua) 消费六类绑定错误，覆盖禁用、关联位置、UTF-8/16 以及 push/pull。见[事实台账](../skills/luals-server-dev/references/facts/binding-diagnostics.md)。

- [ ] **LSP-09 — 恢复诊断依赖失效和工作区调度配置。** 当前文件缓存只检查本文件 document.version；文件变更只刷新自身，配置重载也可能命中未改文本的诊断缓存。`workspaceEvent`、`workspaceDelay`、`workspaceRate` 虽有配置定义，当前诊断调度没有消费。v3 [事件调度](https://github.com/LuaLS/lua-language-server/blob/3.19.2/script/provider/diagnostic.lua#L427) 在更新、保存、增删、配置变化时调度。验收：A 修改全局/类/模块后 B 无须编辑即可更新诊断；配置开关、严重度、白名单变化立即生效；OnSave/OnChange/None、负延迟、节流和取消按配置工作。依赖 LSP-03/06/07；缓存/依赖机制需先设计确认。

- [ ] **LSP-10 — 完成 push 的版本、删除和取消清理。** 当前发布不带文档客户端 version；`Feature.Diagnostic.File.__del` 没有移除 refreshTimer，Document 也没有显式诊断销毁链路。以上为静态风险，需先复现。验收：快速连续编辑时旧结果不覆盖新结果；删文件、关临时文档、关工作区、取消未完成诊断后不残留问题或迟到推送；合法关闭仍保留的磁盘文件遵守诊断配置。依赖 LSP-04/05/09。入口：[文件诊断](../../script/feature/diagnostic/file.lua)、[Document](../../script/scope/document.lua)。

- [ ] **LSP-11 — 核对诊断输出转换和去重契约。** 已按语义码与起点去重，同范围不同码与编译错误并存。仍需按关联位置所属文档转换，覆盖跨文件、UTF-8/16、tags、禁用、消息本地化。入口：[organize](../../script/feature/diagnostic/file.lua)、[converter](../../script/feature/diagnostic/converter.lua)。

- [ ] **LSP-12 — 确认 pull 诊断的支持目标，再实现对应协议。** 当前不宣告 diagnosticProvider；文档请求触发刷新后固定返回 unchanged，workspace 请求不使用 previousResultIds/partialResultToken。v3 [文档入口](https://github.com/LuaLS/lua-language-server/blob/3.19.2/script/provider/provider.lua#L1468) 同样是 preview/过渡实现，[workspace 入口](https://github.com/LuaLS/lua-language-server/blob/3.19.2/script/provider/provider.lua#L1509) 则支持分批结果。先决定维持 push-only 兼容还是完成标准 pull，不把标准化当作已经确认的 v3 恢复任务。若支持 pull，验收首次 full、稳定 resultId、unchanged、依赖失效、partial result、取消和 capability 一致性。依赖 LSP-09/10/11。

### 传输、取消与状态栏

- [ ] **LSP-13 — 修复状态栏旧引擎残留并恢复配置门控。** 当前 [status](../../script/language-server/status.lua) 仍 require 已删除的 `vm.virtual_file`；读取 initializationOptions.statusBar 时也没有处理缺失 initializationOptions。v3 [状态栏](https://github.com/LuaLS/lua-language-server/blob/3.19.2/script/provider/provider.lua#L1629) 按初始化选项和 Lua.window.statusBar 控制 show/hide。验收：刷新不加载旧 VM；开启、关闭、缺初始化选项、重复刷新和 shutdown 都不报错或遗留 timer；统计改用新引擎数据。
  - 进展：已移除 `vm.virtual_file` 引用，缺 initializationOptions 时不再报错，实机冒烟中刷新循环无日志错误；Lua.window.statusBar 门控、shutdown 后 timer 清理未做。

- [ ] **LSP-14 — 验收并补齐生命周期、取消与断连清理。** handlers 和 Task 取消已有实现，不重做；当前 shutdown 只设置状态，传输出错/EOF 后的 scope、worker、pending request、诊断和进度清理尚无真实进程回归。验收：初始化前请求、重复初始化、未知方法、通知无响应、shutdown 后请求、正常/异常 exit、EOF、请求异常、取消未知/已完成/等待中请求；每个请求至多响应一次，取消不影响其他请求。入口：[server](../../script/language-server/language-server.lua)、[transport](../../script/transport/transport.lua)、[Task](../../script/language-server/task.lua)。v3 的文件更新 ContentModified 关闭调用本来就被注释，不能声称要恢复它；本次另验收新快照的迟到结果防护。

- [ ] **LSP-15 — 验收进度协议的客户端能力与请求关联。** 当前会直接请求 workDoneProgress/create 并立即发送 begin，未检查客户端能力或创建响应；诊断取消有回调，但加载进度和请求取消的联动仍需核对。验收：不支持进度的客户端不收到不适用请求；创建失败、begin/report/end 顺序、取消加载/诊断、异常退出均正确收尾。入口：[progress](../../script/language-server/progress.lua)、[scope 加载](../../script/scope/scope.lua)、[scope 诊断](../../script/feature/diagnostic/scope.lua)。依赖 LSP-14 的任务清理契约。

## P1：恢复 v3 日常编辑能力

下表“未接入”指当前没有对应 handler/能力声明，不能从 `script/lsp/spec.lua` 中存在协议类型推断为已实现。语义必须复用新 VM，不移植旧 Coder/Node 接口。

| 待办 | v3 对照方法 / 源码 | 当前与验收目标 | 依赖 |
| --- | --- | --- | --- |
| [ ] **LSP-16 补全协议收尾** | completion、completionItem/resolve；v3 `provider/provider.lua:621/732`、`provider/completion.lua` | 当前只声明六个固定触发字符，不传入请求 context；resolve 透传。核对 LuaDoc/postfix/自定义分隔符触发、动态能力、snippet/文档格式支持、排序、incomplete 重触发及追加编辑。返回数组本身合法，不能单凭与 v3 形状不同判错；是否保留 eager 或恢复 lazy resolve 先确认。 | LSP-02/03 |
| [ ] **LSP-17 类型定义与高亮** | textDocument/typeDefinition、textDocument/documentHighlight；v3 `provider/provider.lua:445/530` | 两入口未接入。验收类型声明跳转与普通 definition/declaration 区分；高亮区分读写及同名不同绑定，使用协议坐标。 | LSP-02 |
| [ ] **LSP-18 重命名** | textDocument/prepareRename、textDocument/rename；v3 `provider/provider.lua:559/600`、`core/rename.lua` | 未接入。验收合法性、冲突、局部/全局/字段/注解/跨文件编辑，取消与版本变化；不能按文本同名替换。 | LSP-02/05/14 |
| [ ] **LSP-19 参数签名帮助** | textDocument/signatureHelp；v3 `provider/provider.lua:773`、`core/signature.lua` | 未接入。验收活动参数、冒号 self、重载、变参、嵌套调用、触发与重复触发；signatureHelp 与 completion 的函数骨架不是同一能力。 | LSP-02 |
| [ ] **LSP-20 文档与工作区符号** | textDocument/documentSymbol、workspace/symbol；v3 `provider/provider.lua:825/1023` | 未接入。验收层次结构/选择范围、跨文件搜索、增删改后索引刷新、多根隔离及长查询取消。 | LSP-02/04/07/14 |
| [ ] **LSP-21 命令基础设施** | workspace/executeCommand；v3 `provider/provider.lua:977` | 未接入。逐项核对 lua.removeSpace、lua.solve、lua.jsonToLua、lua.setConfig、lua.getConfig、lua.autoRequire；exportDocument/reloadFFIMeta 有分支但不在 v3 advertised commands 中，另作兼容决策。验收声明与 dispatcher 一致、参数校验、错误响应及 applyEdit 确认；只执行用户明确请求的编辑。 | LSP-03/14 |
| [ ] **LSP-22 代码动作与 CodeLens** | textDocument/codeAction、textDocument/codeLens、codeLens/resolve；v3 `provider/provider.lua:877/930/967` | 未接入。验收动作与诊断 code/range 绑定、quickfix/重构分类、版本过期处理；CodeLens 内容、解析和执行命令完整闭环。 | LSP-08/11/21 |
| [ ] **LSP-23 语义着色** | textDocument/semanticTokens/full、textDocument/semanticTokens/range；v3 `provider/provider.lua:1082/1111` | 未接入。验收 legend、token 顺序与差分编码、非重叠范围、配置开关及更新；v3 full 为条件注册，不把 full/delta 当作 v3 已有能力。 | LSP-02/03/05 |
| [ ] **LSP-24 内联提示** | textDocument/inlayHint、inlayHint/resolve；v3 `provider/provider.lua:1407/1456` | 未接入。验收参数名/类型提示、范围、padding、tooltip、来源位置、开关与编辑后刷新；旧 $/requestHint 见 LSP-31。 | LSP-02/03 |
| [ ] **LSP-25 折叠与颜色** | textDocument/foldingRange、textDocument/documentColor、textDocument/colorPresentation；v3 `provider/provider.lua:1142/1183/1211` | 未接入。验收块/注释/区域折叠和客户端行范围能力；颜色识别、presentation 与替换范围，保留非目标文本。 | LSP-02 |
| [ ] **LSP-26 格式化与输入缩进** | textDocument/formatting、textDocument/rangeFormatting、textDocument/onTypeFormatting；v3 `provider/provider.lua:1259/1297/1335`、`core/fix-indent.lua` | 未接入，依赖目录存在不代表已接线。核对 formatter、配置和 .editorconfig；验收整篇/范围/输入格式化、CRLF、缩进、Unicode 编辑范围及关闭行为。didChange 中 v3 fix-indent 的等价行为另验收，不与补全片段缩进混淆。 | LSP-02/03/05 |
| [ ] **LSP-27 文件重命名后的模块引用更新** | workspace/didRenameFiles；v3 `provider/provider.lua:190`、`core/modifyRequirePath.lua` | watcher 发现增删不等于恢复此功能。验收文件/目录批量移动、模块搜索路径、引用更新和客户端 applyEdit 响应；避免编辑无关字符串。 | LSP-03/07/14 |
| [ ] **LSP-28 已有查询的协议兼容验收** | hover、definition、declaration、implementation、references | 不重做现有语义。补 Location/LocationLink、originSelectionRange、includeDeclaration、空结果、跨文件中文范围、打开前/加载中请求及编辑时过期结果；hover 内容格式协商也需核对。 | LSP-01/02/05/14 |

## 诊断语义差额：另行逐码核对

- [ ] **LSP-29 — 对账 v3 诊断生产者与现行语义。** 路由已恢复不代表诊断规则全量恢复。v3 `script/core/diagnostics/` 与当前 [providers](../../script/feature/diagnostic/providers) 对照，以下 17 个 v3 名称没有对应现行独立 provider，也未在现行 providers 中找到同名产出：
  - ambiguity-1、cast-local-type、cast-type-mismatch、different-requires、duplicate-set-field；
  - inject-field、invisible、missing-fields、missing-local-export-doc；
  - no-unknown、not-yieldable、unknown-operator、unnecessary-assert、unreachable-code；
  - codestyle-check、name-style-check、spell-check。
  - 这只是待核对候选，不是已确认全部必须照搬：逐码检查新语义是否已由其他诊断承接、已有暂缓决定、旧行为是否仍合理；确认后再补正反例、白名单及范围断言。源码风格/拼写检查也需核对外部依赖和配置。
  - `undefined-env-child` 已由 `undefined-global.lua` 产出，不能因没有同名文件重复列为缺失。复核已有规则的覆盖边界以[诊断事实台账](../skills/luals-server-dev/references/facts/)和现行测试为准；旧例对照见[迁移阻碍报告](./archive/migration-blockers.md)。
  - 对外恢复依赖 LSP-08/09/11；旧例对账完成不代表这里的协议和诊断覆盖验收已完成。

## P2：传输选项及扩展集成

- [ ] **LSP-30 — 核对非 stdio 传输兼容。** v3 `script/proto/proto.lua` 的 listen 有 socket 分支；当前 LanguageServer.Options 注解包含 socket/port，但 startTransport 只配置 stdio，Transport 没有对应 socket 实现，main 也未传启动选项。先确认 v4 保留的外部启动契约；若保留，验收参数传递、连接/断连、读写及退出。依赖 LSP-14；不要通过空实现继续宣称支持。

- [ ] **LSP-31 — 对账 VS Code 私有集成。** 当前只有 $/status/refresh；缺 v3 的 $/status/click、$/requestHint、$/api/report、$/psi/view、$/psi/select，以及配置事件驱动的 $/languageConfiguration 通知。对照 v3 `provider/provider.lua:1225/1380/1556/1585/1600/1615`。先确认哪些旧扩展契约仍需兼容；保留项要验证请求/通知载荷、选项开关及错误路径。PSI 必须基于新 AST，不能恢复旧对象图；API report 涉及生成文件和配置编辑，需单独确认范围。依赖 LSP-13/21/24，PSI 查询可独立。

## 最终验收

- [ ] **LSP-32 — 增加真实 stdio 生命周期集成验收。** 用本仓库宿主启动隔离的小型工作区客户端夹具，走 initialize → initialized → 配置响应 → 加载 → open/change/save/close → shutdown → exit；测试 JSON-RPC 帧、请求/响应/通知、编码、取消、EOF，限定超时并清理本次进程。不得以直接 callback harness 或编辑器当前运行的其他版本替代。依赖 LSP-01 至 LSP-15 的相应路径修复；无需等待所有新增编辑功能，后者逐项扩充夹具。
  - 首轮 stdio 冒烟（临时驱动，未入库）：握手、didOpen/didChange/didClose、诊断推送、hover、definition、completion、状态栏、shutdown/exit 走通。已修：跨文件 `require` 模块的字段补全为空（`Module<T>` 别名未展开、未收集来源文件 return 表的字段写入）。待办：服务端不规范化客户端 URI，`file:///C:/...` 形式（非 VS Code 客户端）与内部 `file:///c%3A/...` 不一致，导致工作区找不到文件；打开时会给标准库 meta 文件推送空诊断。
- [ ] **LSP-33 — 完整编辑会话与性能验收。** 当前主查询和每项恢复的 feature 都走真实客户端一次；记录冷启动、首次查询、编辑后首次补全、诊断刷新、取消响应和多次重载后的资源量。时间阈值及工作区规模先确认，不以本轮全量单测 13.22 秒充当 LSP 延迟基线。覆盖多根、只给 rootUri、无工作区、UTF-8/16、不支持可选能力的客户端。功能变更跑定向与全量测试，收尾读取问题面板；按批次更新本表状态、测试证据和未解决项。

## 不应误列的“恢复任务”

- stdio、三个文档同步 handler、主要查询、watcher、Task 取消、诊断 push 已有实现，任务应修缺口和补验收，不从零重写。
- 未发现 v3 声明实现 semanticTokens/full/delta、call hierarchy、type hierarchy 等的证据，不因 LSP 标准包含它们就列为 v3 恢复。
- workspace/didChangeWatchedFiles 不是本次从 v3 得出的缺失项：v3 与当前都存在自己的文件 watcher，先验收实际文件事件闭环。
- 文档拉取诊断和文件更新自动 ContentModified 不能按“v3 完整实现”照搬：前者 preview，后者实际关闭调用被注释。
- 语义差异沿用[重构设计](../../openspec/changes/rewrite-ast-vm/design.md)及已确认决定，v3 只用于行为对照，不覆盖新引擎契约。
