# 提交者审查意见与 Tasklist

## 2026-12-18 发布前续审

目标服务端 `1f0e0f028`、扩展 `872caec`。以下与[复测结果](v4-feature-review.md)及[待讨论事项](v4-handoff-2026-12-18.md)合读。CR-036 仍待决定，CR-039 按用户决定仅记录。

#### CR-040 Intel Mac 安装包误装 ARM64 程序

- [x] 已修正两份工作流和本地扩展组包校验。旧扩展 Intel 包中 Mach-O 的 CPU 类型为 ARM64，宿主版本检查仍通过。新扩展 `0cc3fba` 的五项原生构建已通过，下载 Intel 包确认单架构 x86_64。服务端 `8a94f7ccf` 校验六平台，Windows 本机正确和错误标签均已验证，最终服务端 CI 尚待运行。

#### CR-041 手动指定套接字时客户端与服务端分别监听

复测时先用 [Node 客户端](../../test/lsp/socket.mjs)监听系统分配的回环端口，旧实现超时。修复后在 Windows 上验证了初始化、分段和连续消息、主动拒绝、残缺正文、关闭及本地监听。用 V4 扩展安装的 `vscode-jsonrpc/node` 的 `createClientSocketTransport` 和 `createMessageConnection` 联调，完成初始化、打开文件、悬浮查询、后台会话查询及正常退出。会话没有额外的 stdio 读写线程。未改用户窗口的实际启动参数。Linux x64 另用 Python 客户端验证慢读时 18 条大响应按顺序返回、断连和连接拒绝。WSL 挂载盘上本地绑定失败，Linux 原生临时目录通过。

- [x] 2026-12-18 恢复 V3 的 TCP 主动连接，本地监听改用 `--listen-local`。下文保留原始缺口。扩展 `client/src/languageserver.ts` 的 `TransportKind.socket` 让客户端监听本机 TCP 端口。V3 `3.19.4:script/proto/proto.lua:301` 派发 `loadProtoBySocket`，`script/brave/work.lua:44-60` 主动连接客户端的 TCP 端口及服务端内部的 Unix 套接字。V4 `script/transport/socket.lua` 只监听本地套接字，缺少到客户端的 TCP 连接。默认 stdio 无此问题。
- 此次为源码核对，未改用户配置。现有 `test/lsp/socket.mjs` 验证本地客户端主动连接 V4，不能证明与 VS Code 的 TCP 监听兼容。恢复兼容时应由测试客户端先监听回环 TCP，验证服务端主动连接、初始化、双向消息、断连和退出。

#### CR-042 新展示的 Markdown 正文沿用过宽命令权限

- [x] 扩展 `872caec` 将语言客户端的 Markdown 命令限制为内置手册命令。Unix 宿主不再设置全员写权限。已通过 TypeScript 构建及本地 VSIX 脚本核对。安装新版本后仍需人工核对手册 Webview 的实际打开和内容。

## 2026-12-17 编辑器功能核对

固定目标 `8db559016839627e9b802e5c04a5fc90415b02ab`，扩展 `b2ada7695bf1d18991992a69d3aeb5ab2db26e2c`。按[功能核对记录](v4-feature-review.md)复现。以下包含从 V3 迁移时留下的功能差异，未归因于版本文件或打包改动。CR-030 至 CR-033 继续跟踪。

### 阻塞

没有确认新的启动或数据损坏问题。下列功能均有可复现的用户体验缺口，不能按方法已注册判为已完成。

### 应修

#### CR-034 悬浮与签名帮助缺少声明说明

- [x] `80183bce2` 已修复并在 VS Code 和协议中复测。原始现象如下。`script/feature/hover/providers.lua:943`、`script/feature/hover.lua:111-135`、`script/feature/calls.lua:100-119`。Lua 5.5 中文环境悬浮 `print` 或 `string.format` 可见签名，跳转处有中文说明及手册链接，悬浮中却没有正文。带说明和参数注解的局部函数也一样。签名帮助只有标签、活动参数和参数名。
- 方向与验收。沿选中的声明取说明，复用已有声明来源和语言选择。分别在本地函数、全局标准库、库成员和重载上断言正文、当前参数说明及手册链接。无说明时保留原签名。检查切换语言、编辑后失效和多来源去重。

#### CR-035 新注解只给部分名称着色

- [x] `fdfe97117` 已修复并验证两种编码。原始现象如下。`script/feature/outline.lua:147-207`。启用注解着色，解码 `semanticTokens/range`。类名、字段名及部分类型名有返回，`shape`、`readonly`、`get`、`set` 和版本条件没有对应区间。重载里的泛型参数和省略号还会被标成属性。
- 方向与验收。按解析后的注解节点和标记位置处理，核对扩展的 token 映射。对完整和范围请求断言文本、类型、修饰符和不重叠区间，覆盖两种位置编码、关闭注解着色和旧注解。编辑器语法着色与服务端语义着色分开验收。

#### CR-036 Addon 启用成功后随客户端配置刷新失效

- [ ] 待修。扩展 `client/src/addon_manager/models/addon.ts:244-268`、`client/src/languageserver.ts:504-522` 调用 `lua.setConfig`。服务端 `script/language-server/capability/language-features/actions.lua:14-53` 写入会话，`script/config/config.lua:158-164` 重新载入客户端设置时清空旧值。模拟扩展添加库后可跳转，客户端重发原配置后库列表为空，跳转随之失效。
- 方向与验收。保持服务端会话设置语义，由扩展保存启用状态并在重载时恢复，或显式写入用户选择的持久配置。核对启用、无关设置变动、重启、停用和卸载，保留用户手写项，区分多个项目。尚未实测安装器界面。

#### CR-037 扩展导出文档命令无法执行

- [x] 扩展 `872caec` 改用 CLI，保留旧服务端协议边界。选择器使用模拟测试，导出使用真实服务。原始现象如下。扩展 `client/src/languageserver.ts:60-83` 以输出目录 URI 调用 `lua.exportDocument`。`script/language-server/capability/language-features/actions.lua:5,55-61` 没有该命令。按原参数请求返回 `-32602`，无法通过该入口导出，CLI 的 `--doc` 已有进程测试。
- 方向与验收。让扩展入口复用现有导出能力。核对项目和输出路径、含空格的目录、失败提示、用户取消及生成的两份文档。

### 建议

#### CR-038 成员补全详情丢失文档

- [x] `80183bce2` 已修复，补全延迟解析和过期检查已通过。原始现象如下。`script/feature/completion/metadata.lua:117-173`。补全 `string.format` 并执行 `completionItem/resolve` 后有签名，没有 `documentation`。同一会话中的 `print` 和局部函数补全可得到原始注释。
- 方向与验收。核对字段来源、所在文档及注释定位。用成员、全局和局部三种候选对照，断言延迟解析前不取正文，解析后包含匹配声明的说明，编辑后不返回过期说明。

### 待确认与已接受风险

#### CR-039 保留旧的 FFI 重载入口

- [x] 已接受当前风险，未修复。扩展 `client/src/languageserver.ts:85-89` 仍发送 `lua.reloadFFIMeta`。`script/language-server/capability/language-features/actions.lua:5,55-61` 未提供该命令，实测返回 `-32602`。V3 的 LuaJIT C 声明元数据重建与随包的 `ffi` 声明是两件事。
- 用户决定暂时保留扩展入口，只记录缺口。此项不授权删除或恢复。若后续恢复，至少验证 LuaJIT 工程修改 C 声明后能够重新生成元数据、更新引用，其他项目有明确提示。

## 2026-12-17 发布路径续审

固定目标 `a9552ed8da10832a112a0e16c50e3b6c9212f496`。本次只审查[台账](code-review-log.md#2026-12-17-发布路径续审)列出的入口。既有事项状态不变。

### 阻塞

本轮未确认新增的代码阻塞。正式发布仍需校准版本来源、跨平台 CI 和扩展使用的程序路径，见[发布清单](v4-release.md)。旧版本号的解析规则在基线已经存在。

### 应修

#### CR-030 配置生成命令放在通用选项后静默进入 LSP

- [x] `240ac5d95` 已修复并验证。原始现象如下。`script/cli/init.lua:36-42,61-71`、`main.lua:8-13`。在空目录运行 `luals --log-path=logs --build-config=conf`。独立 Windows 包在标准输入 EOF 时退出 0，未生成 `conf/package.json`。只传 `--build-config=conf` 则生成成功。
- 根因与影响。配置生成只特判第一个参数。通用解析已得到 `BUILD_CONFIG`，分派表仍未处理它，调用方可能把空结果当作成功，标准输入保持打开时还会进入服务循环。
- 验收。解析到独立命令后必须执行或明确报错。若不允许其他参数，给出用法并非零退出。扩展 `test/tools/configuration-cli.mjs`，覆盖前置通用参数、多个命令冲突和空路径，保留独立生成时的原始路径及旧拼写。

#### CR-031 Socket 参数不合法时主入口抛出类型异常

- [x] `240ac5d95` 已修复并验证。原始现象如下。`main.lua:42`、`script/runtime/argparser.lua:35-62`。`luals --socket` 传入布尔值，`luals --socket=abc` 传入字符串。二者均返回 1 并在比较数值时输出 Lua 调用栈。脚本无法得到正常的参数错误。
- 验收。启动服务前校验显式传入的值，错误输入输出用法并非零退出，不创建监听、不输出调用栈。缺省 stdio 和有效本地套接字的退出、断连测试继续通过。

### 建议

#### CR-032 帮助误将本地套接字写成 TCP

- [x] `240ac5d95` 已修正帮助。扩展传输另见 CR-041。原始现象如下。`script/cli/init.lua:28` 声称使用 TCP，`script/transport/socket.lua:13-22` 实际在日志目录的 `unix/<数字>` 创建本地套接字。初审只看到 `3.19.4:script/proto/proto.lua:270-274` 的内部监听，漏查工作线程的 TCP 连接。V3 的 TCP 帮助与实际对外行为一致。V4 的兼容缺口见 CR-041。
- 验收。纠正帮助文本，在 `test/tools/cli.mjs` 校验描述，保留 `test/lsp/socket.mjs` 的退出与断连验证。本项只核对当前 V4 行为与帮助是否一致。

#### CR-033 旧设置的生成说明仍暗示会触发检测和执行

- [x] `240ac5d95` 已修正并核对双语生成文件。原始现象如下。`locale/en-us/setting.lua:57,113,122` 与 `locale/zh-cn/setting.lua:57,113,122` 通过 `script/cli/configuration.lua:125` 输出 `docScriptPath`、`workspace.checkThirdParty`、`workspace.userThirdParty`。用 `--build-config` 从空目录生成，说明仍指向旧行为。服务端不执行旧导出脚本，也没有检测流程。
- 验收。参照 `runtime.plugin` 的做法，说明兼容状态与迁移路径。核对中英文清单和两份 Schema，引导用户显式挂载 `workspace.library`。保留对旧输入的兼容。

### 待确认

- [ ] 扩展安装或卸载 Addon 时是否通知服务端重新加载。`script/scope/load.lua:644-663` 只为已存在目录建根，`script/language-server/capability/workspace/did-change-configuration.lua:24-31` 可触发重载。首次缺失且位于项目外的目录没有自己的监听，不能仅依据声明跳转通过就判定之后的安装会生效。此项需要真实客户端联调，尚未认定为扩展缺陷。

## 早期审查目标

目标：`1d313718cb7de1a0bda46ab33d1e71c8bcd49c58`。基线到目标的净变更已按模块审查；本轮发现的 2 项应修均已修复并通过定向验证。`CR-023` 在该目标已验证关闭，其余既有事项状态不变。覆盖范围与验证见 [审阅台账](./code-review-log.md)。

## 2026-12-12 自举前结构审查

### CR-026 同号 AST 节点导致跨文件弃用误报

- [x] 当前文件与来源文件的字段节点编号相同就可能误报。现在用定义所属快照的弃用索引。变更同一个外部声明，`test/feature/diagnostic-vm.lua` 断言报告从无到有再消失。

### CR-027 多变量声明中后续表构造的归属错误

- [x] 引用和实现原先都取第一个变量，第二个表的字段分别少一个引用和一个实现。统一查声明初值。见 `test/feature/references/field.lua` 和 `test/feature/implementation/field.lua`。

### CR-028 已关闭的工作区仍由监听列表强引用

- [x] 销毁与重建工作区都注销监听，过期加载不能重新注册旧根或发布就绪状态。`test/project/ignore.lua` 以弱引用检查关闭后回收。修复前完整 GC 两次仍然存活。

### CR-029 状态报告读取旧 AST 计数，错误通知重复发送

- [x] 状态栏和服务日志统一统计各 VM 的已发布快照。新增、替换、撤销见 `test/lsp/capability.lua`。主线程和工作线程共用 writeLog 通知客户端，宿主替身验证单条错误只触发一次通知。

## 2026-12-04 修复

### CR-024 签名兼容性检查忽略具名变参类型

- [x] 已修复：`script/vm/signature-overload.lua` 打包参数时使用签名保存的变参值；缺少具体值时按变参类型构造值，未标注才回退 `any`。
- 触发与实测：分别用 `---@param ... string`、`---@param ... number` 声明两个变参函数，经宿主求得的签名正确保存 `string` 和 `number`，但严格 `signatureCanCast` 将只接受字符串变参的函数判为可替代接受数字变参的函数。通过该签名检查的回调可能收到其不接受的实参。
- 验收：`test/vm/type-compatibility.lua` 覆盖异型严格比较拒绝、同型接受，以及内联函数类型与声明式变参双向等价；`bin\lua-language-server.exe --test vm.type-compatibility` 通过。

### CR-025 语法错误输出与诊断码校验使用的集合不一致

- [x] 已修复：语法错误诊断为 `expected-then` 提供明确提示；语法诊断注册 parser 错误码清单，并对映射后的公开码进行校验。
- 触发与实测：在 `if` 条件后误写 `do` 时，宿主输出 `expected-then` 和 `Unknown syntax error.`；同一个码不在 `validCodes` 中，会被 `script/feature/diagnostic/providers/unknown-diag-code.lua:25` 判为未知。旧语法诊断为这一类错误提供了具体的 `then` 提示。
- 验收：`test/feature/diagnostic-vm.lua` 验证 `expected-then` 提示，`test/feature/diagnostic/unknown-diag-code.lua` 验证该码可用于禁用指令；`bin\lua-language-server.exe --test feature.diagnostic` 通过。

## 已验证关闭

### CR-023 模块返回值按源码顺序选择，忽略实际可达路径

- [x] 已验证：`script/vm/semantic.lua:63` 复用主块可达返回点；只有唯一可达的返回语句且不会自然退出时才尝试求值。`test/feature/definition/init.lua` 覆盖恒真分支、跳过不可达返回、多条可达返回和自然退出，并验证字段值及导航位置。
- 触发：导入包含下列代码的模块，并读取其字段 `x`。

  ```lua
  if true then return { x = 1 } end
  return { x = 2 }
  ```

- 实测：Lua 返回 `x = 1`；宿主的模块首返回值查询及按注解调用 `import` 都把 `x` 求成 `2` 并标为完成。仅保留条件分支时查询未完成；用 `goto` 跳过一个 `do` 中的返回语句时，VM 反而选中被跳过的表。错误值还可能把字段导航指向不可达的定义。
- 修复方向：用主块控制流选择可达的返回语句，不确定时不要把源码顺序当执行顺序。验收：确定分支、跳过不可达返回、直线返回及跨模块转发均保留正确的值和字段来源。

## 上轮修复，本轮已验证关闭

### CR-021 类型差集把可转换的成员当作完全包含

- [x] 已修复：`script/vm/annotation.lua:929` 改用 `isSubtype` 判断是否删除整个成员；`test/vm/type-compatibility.lua` 验证浮点类型保留、可删除的联合成员仍被移除。
- 触发：

  ```lua
  ---@return float - integer
  local function f() return 1.5 end
  return f()
  ```

- 实测：调用结果已完成，类型却是 `never`。`canCast(float, integer)` 为真，但 `isSubtype(float, integer)` 为假；`1.5` 不属于 `integer`，不能被减掉。类型差集也会把 `number` 整体减空，影响调用返回类型和下游诊断。
- 修复方向：仅在能证明整个左侧成员属于右侧时删除；不可精确表示的剩余集合应保守保留或标为未判定。验收：浮点反例不能得到 `never`，且显式联合中完全被覆盖的成员仍会被删除。

### CR-022 多值赋值只看首个右值，漏掉首个函数字面量

- [x] 已修复：`script/vm/ast.lua:1112` 按序查找首个函数字面量；`test/feature/diagnostic-vm.lua` 验证括号中的首个函数带异步标记，后续函数保持同步。
- 触发：

  ```lua
  local a, b
  ---@async
  a, b = nil, function () end
  return b
  ```

- 实测：解析无错误，`b` 的签名求值完成，但没有 `async` 标记；把函数放到首个右值时标记存在。调用端和函数体内的 `await-in-sync` 因此可能误判。
- 修复方向：按顺序检查赋值右值，找到首个可解包的函数字面量后停止。验收：普通值后的第一个函数字面量正确标记，后续函数不被标记；补括号和后续同步调用的对照。

## 上轮已验证关闭

### CR-018 末位调用明明返回两个值，仍误报缺少参数

- [x] 已修复：`script/feature/diagnostic/signature-info.lua` 的 `returnsCount` 在函数体返回推断完成后使用推断结果；`missing-parameter.lua` 在数量无法确定时不再报告。
- 触发：

  ```lua
  ---@param a string
  ---@param b number
  local function f(a, b) end
  local function g() return 'a', 2 end
  f(g())
  ```

- 预期：末位调用展开后恰好传入两个参数，不报 `missing-parameter`。宿主诊断实测：`This function requires 2 argument(s) but instead it is receiving 1.` VM 对同样形状的调用能求出两个返回槽。基线会从末位调用的返回列表读取 `min`；新 helper 遇到 `canInferReturns` 一律返回未知，调用方又把未知当成一项，产生确定性误报。
- 已实施：签名带 `returnsInferred` 时 `returnsCount` 改用推断出的返回槽；`---@return ...` 这类变参返回在签名上标记 `variadicReturns`，返回包标记 `variadic`，函数体返回推断遇到该标记即放弃，数量保持未知。`missing-parameter` 拿到未知数量时跳过该调用。
- 验收：`test/feature/diagnostic-vm.lua` 新增推断双返回与注解双返回均不报、真实单返回报、括号限制为单值仍报四例；原 `spread`/`wait` 链保持无诊断。

### CR-019 直接转发调用时跳过已知不匹配的返回值

- [x] 已修复：`script/feature/diagnostic/providers/return-type-mismatch.lua` 按求值槽位检查返回表达式。
- 触发：

  ```lua
  local function g() return 's' end
  ---@return number
  local function f() return g() end
  f()
  ```

- 预期：返回值为已知字符串，应报 `return-type-mismatch`。实测：没有诊断；改成 `return (g())` 或直接返回字符串即报告。非末位调用也被跳过。基线遍历返回表达式并比较实际类型，没有这一 AST 节点种类过滤。
- 已实施：新增 `VM:evaluateReturns` 读取调用展开后的返回包；末位调用按包逐槽检查，非末位与括号仍只取一个值，变参表达式与求值未完成的槽跳过。
- 验收：新增直接返回、非末位单值、末位多值第二槽不匹配、相容类型不误报四例；原括号与直接返回字符串用例保持报告。

### CR-020 末位实参展开后不检查第二个及后续参数类型

- [x] 已修复：`script/feature/diagnostic/providers/param-type-mismatch.lua` 改为按 VM 实参槽逐槽比较。
- 触发：

  ```lua
  ---@param a string
  ---@param b number
  local function f(a, b) end
  ---@return string,string
  local function g() return 'a', 'b' end
  f(g())
  ```

- 预期：第二个实参是字符串，应报 `param-type-mismatch`。实测：没有诊断；显式传递两个字符串时会报第二个实参。数量诊断在有明确返回注解时已经认出两个值，但类型诊断仍每个 AST 实参节点只比较一个值。
- 已实施：实参按槽位展开，末位调用取 `VM:evaluateReturns` 的返回包，非末位与括号只取一项；各返回路径长度不一致的槽位不比较，诊断定位到产生该槽的表达式。
- 验收：新增第二槽错误被报告、第二槽匹配无诊断两例；原单实参与方法调用用例保持通过。

## 上轮阻塞

### CR-011 全局表字段赋 `false` 或 `nil` 会中断 VM 求值

- [x] 已修复：`script/vm/field.lua` 的写入树用显式 `leaf` 标记区分叶与内部节点。
- 触发：`X = {}; X.b = false; return X.b`，或将 `false` 改成 `nil`；整数键也受影响。
- 预期：分别求得 `false` 和 `nil`。实测（修复前）：抛出 `attempt to index a boolean value (local 'child')`。`child.leaf and child.value or build(child)` 在叶值为 `false` 或 `nil` 时递归进入叶描述，将其中的 `leaf = true` 当成子节点，导致整次查询失败。
- 已实施：`build` 改为按 `childValue` 显式判断 `leaf`，假值按原样保留，不再参与子节点递归。
- 验收：`test/vm/narrowing.lua` 新增字符串键与整数键的 `false`、`nil` 四例，均求值完成并返回对应假值。

## 上轮应修

### CR-015 逆向跳转后，可能最后执行的字段写入被丢弃

- [x] 已修复：`script/vm/flow-read.lua` 按可达路径计算写入与确定写入的覆盖关系；`script/vm/field.lua` 不再用源码末端位置排除条件写入。
- 触发：

  ```lua
  local t = { x = 0 }
  goto later
  ::earlier::
  if flag then t.x = 1 end
  do return t.x end
  ::later::
  t.x = 8
  goto earlier
  ```

- 实测（修复前）：解析无错误，VM 完成求值但只返回 `8`；宿主设 `flag` 为 `false` 得 `8`，设为 `true` 得 `1`。读点应保留两个值，错误的单值会影响类型判断与诊断。
- 已实施：读点收集阶段登记每次写入所在流点与事件序号，求解各流点到读点的后必经点；条件写入只在被某个确定写入后必经时视为已覆盖，同一流点按事件顺序判断；源码位置只用于没有流点信息的闭包写入。
- 验收：`test/vm/narrowing.lua` 新增用例保留两个值（并集顺序为 `1 | 8`）；`CR-013` 的确定覆盖仍只返回 `1`；原顺序写入与互斥分支用例保持通过。

### CR-016 字段补全混入同名但不同绑定的写入

- [x] 已修复：`script/vm/field.lua` 的字段候选按声明节点或词法环境身份匹配写入方与接收者。
- 触发：

  ```lua
  t = {}
  do
      local t = {}
      t.hidden = 1
  end
  t.
  ```

- 实测（修复前）：光标放在末尾的点后返回 `hidden`，属于另一个局部表；预期无字段候选。
- 已实施：写入目标或接收者有局部声明时按声明节点比较；双方都无局部声明时还要求环境身份相同。解析失败的尾随字段没有绑定记录，接收者按位置可见局部解析，仍解析不到时按根环境处理。
- 验收：`test/feature/completion-vm.lua` 新增用例中上例不补 `hidden`，`local _ENV` 下的同名全局不串候选；同一全局表（`debug`）与同一局部声明的字段仍可补。

### CR-017 普通注释内返回代码补全

- [x] 已修复：`script/feature/completion.lua` 的默认代码 provider 在 `param.inComment` 时直接返回。
- 触发：

  ```lua
  local visible = 1; -- comment
  ```

- 实测（修复前）：光标位于注释内返回 `visible` 及插入该变量的 `textEdit`；预期普通注释不应插入代码候选。
- 已实施：只让默认代码 provider 尊重注释上下文，注释与 LuaCats 由各自的 provider 负责，不受影响。
- 验收：`test/feature/completion-vm.lua` 新增用例覆盖普通注释内的变量与字段触发均无候选；可执行代码中的空行仍补可见局部。

### CR-012 全局表的字段写入丢掉初始化表的其他字段

- [x] 已修复：`script/vm/field.lua` 的字段写入树先并入该读取点可见的全局绑定初值。
- 触发：`X = { a = 1 }; X.b = 2; return X.a`。预期 `1`；实测（修复前）VM 完成求值但返回 `nil`。
- 影响：检测到字段写入后改用字段写入树，不再求全局绑定的初始化值；对同一对象新增字段会抹掉未被覆盖的已有字段。
- 已实施：按 `global:<name>` 的声明找出读取点可见的最近绑定，求初值并展开为树的叶；只应用晚于该绑定的字段写入，嵌套路径命中叶节点时先展开该值；初值的字段无法确定时报告求值未完成。
- 验收：新增 `b` 后 `a` 仍为 `1`、`b` 为 `2`；覆盖 `a` 时读到末次写入；重绑 `X` 后旧表字段不再可见。

### CR-013 逆向 `goto` 后的字段覆盖按源码位置选错

- [x] 已修复：`script/vm/flow-read.lua` 的读点写入记录补充流点距离 `rank`；`script/vm/field.lua` 的确定写入按执行顺序取末次。
- 触发：`local t = { x = 0 }; goto later; ::earlier:: t.x = 1; do return t.x end; ::later:: t.x = 8; goto earlier`。
- 预期 `1`，仓库宿主执行该 Lua 代码也得到 `1`；实测（修复前）VM 返回 `8`。
- 已实施：读点写入按到读点的流点距离排序，确定写入选出距离最近的一次，不再用源码偏移替代执行顺序；条件写入与闭包写入仍按源码位置保守取舍。
- 验收：`test/vm/narrowing.lua` 新增逆向 `goto` 用例得到 `1`；原分支合并、无关语句与顺序覆盖回归保持通过。

### CR-014 返回推断把不可达语句当作可执行，并误判函数可正常结束

- [x] 已修复：`script/vm/flow.lua` 为每个函数登记入口可达的返回点与是否可正常退出；`script/vm/signature.lua` 只按该结果收集值包。
- 触发一：`local function f() do return 8 end; ::done:: end; return f()`。预期 `8`，实测（修复前）`8 | nil`。
- 触发二：`local function f() goto done; do return 8 end; ::done:: return 9 end; return f()`。预期 `9`，实测（修复前）`8 | 9`。
- 已实施：块构建补正常退出的汇合点，`analyzeBlock` 按可达流点记录返回语句；删除 `exitsBlock` 的末语句判断；`noReturn` 调用后的语句同样按不可达处理。
- 验收：`test/vm/coder.lua` 三个用例分别为 `8`、`8`、`9`；原有可正常退出的 `8 | nil` 用例保持通过。

## 历史意见

`CR-001` 至 `CR-004` 的原验收用例已复核通过。`CR-004` 的字段读点机制曾有新反例，分别追踪为 `CR-006` 至 `CR-008`，已在修复轮关闭。`CR-005` 至 `CR-009` 均已修复并补回归，固定目标的相关套件通过。`CR-010` 已定案为保留函数体返回推断，禁止反推形参与返回的类型参数关系。

## 阻塞

### CR-005 泛型形参展开递归别名时栈溢出

- [x] 已修复：`script/vm/signature-alias.lua` 在签名推断中记录当前展开路径；`script/vm/signature-inference.lua` 增加 `aliasPath`。
- 触发：声明 `---@alias Loop<T> Loop<T>` 和 `---@type fun<T>(x: Loop<T>): T`，然后求值 `f(1)`。
- 预期：不可展开的别名报告求值未完成，不抛异常；普通 `Wrap<T> = { value: T }` 的调用推断不受影响。
- 实测：源码无解析错误，VM 求值抛出 `stack overflow`；普通 `Wrap<T>` 对照返回 `1`。签名反推不走普通别名展开的判环路径；每次递归重建作用域，未跟踪当前展开路径上的别名声明。
- 已实施：展开别名前检查路径是否已包含该声明，重入直接返回未完成；退出展开时清理。验收：`test/vm/evaluation.lua` 新增直接环 `Loop<T> = Loop<T>` 与互相引用环两个未完成用例，`Wrap<T> = { value: T }` 返回 `[1]` 的嵌套对照保持通过。

## 应修

### CR-006 流图按前驱距离排序，可能漏掉可达覆盖写入

- [x] 已修复：`script/vm/field.lua` 的读点求值改为按写入结束位置选出末次确定写入，不再按收集顺序截断；`script/vm/flow-read.lua` 只负责收集可达写入与条件标记。
- 触发：`t.x = 1; if flag then t.x = 8; local a = 1; local b = 1; local c = 1; local d = 1 end; return t.x`，其中 `t` 已初始化为普通表。
- 预期：`8 | 1`；插入无关语句不改变末次写入。实测：有这些语句时静态结果为 `1`，移除后才得到 `8 | 1`。
- 影响：较旧的必经写入可能先被广度遍历找到，消费者随即截断，漏掉在另一条路径上最后执行的写入。
- 已实施：读点遍历全部可达写入，用写入 `finish` 选出唯一的末次确定写入；更早的确定写入被覆盖，条件写入仅在其更晚时保留，没有确定写入时才并入表初值。验收：`test/vm/narrowing.lua` 的有无无关语句两例均为 `8 | 1`，互斥分支与 `goto` 回归保持通过。

### CR-007 未知语法键的写入事件丢弃字段写入记录

- [x] 已修复：`script/vm/flow.lua` 的 `addFieldWrite` 在键未知时同时登记清空收窄事实和字段写入记录。
- 触发：`local k = 'x'; local t = { x = 0 }; t.x = 1; t[k] = 8; return t.x`。
- 预期：`8`。实测：`1`；移除 `t.x = 1` 后得到 `8`。
- 影响：`fieldKey` 不能静态读取变量键时只产生 `clear-fields`，不保留绑定阶段已登记的写入。存在其他已记录写入时，读点改走流图且同作用域不再回退，动态键写入消失。
- 已实施：键未知时先保留 `clear-fields` 清空收窄事实，再保留 `field-write` 事件；字段求值按写入目标重新求键。验收：`test/vm/narrowing.lua` 的变量键单独写入与混合字面量键写入两例均为 `8`。

### CR-008 安全字段缺少读事件，读取互斥分支的写入

- [x] 已修复：`script/vm/flow.lua` 的 `evaluateChainFlow` 在安全检查成功后的非空路径为 `safe-field` 登记读事件。
- 触发：`local t = { x = 0 }; if flag then t.x = 8 else return t?.x end`（启用 `?.`）。
- 预期：`0`。实测：`8 | 0`；改成 `t.x` 得到 `0`。
- 影响：`readFieldWrites` 接受 `safe-field`，但 `evaluateChainFlow` 只给 `field` 登记读事件，安全字段回退到源码位置取写入。
- 已实施：可空接收者仍分流到跳过出口，非空路径与普通字段一样登记读事件。验收：`test/vm/narrowing.lua` 新增互斥分支中的安全读用例得到 `0`；可空接收者的跳过路径由既有用例覆盖。

### CR-009 函数体返回推断丢失值包的槽位和缺值分支

- [x] 已修复：`script/vm/signature.lua` 的 `inferFunctionReturns` 按 Lua 值包聚合返回位置。
- 触发与实测：函数返回 `nil, 8, nil, 9`，调用端四槽得到 `8, 9, nil, nil`；`return f()` 转发 `f` 的 `8, 9`，调用端得到 `8, nil`；`if flag then return 8 end` 的未命中分支未计入，结果只有 `8`。
- 预期：保留显式 `nil` 的槽位、末尾调用的返回值包，以及可正常退出路径的缺值。否则调用方的解包和可空判断会得到错误结果。
- 已实施：显式 `nil` 按位置保留槽位；末尾调用展开返回值包；函数体可能正常结束时追加空值包，让每个返回槽并入 `nil`；各槽按并集给出值与类型。验收：`test/vm/coder.lua` 三个新用例分别为 `nil, 8, nil, 9`、`8, 9`、`8 | nil`。

### CR-001 同一调用实参规则由泛型签名和重载各实现一次

- [x] 原验收已验证关闭：`script/vm/signature.lua`、`script/vm/signature-overload.lua`。
- 触发：声明 `fun<T>(arg: T): T['item']`，先执行 `local t = {}; t.item = 8`，再求值 `lookup(t)`；分别用 `---@type` 和 `---@overload` 声明同一签名。
- 预期：签名分派不改变实参或它在读点上的形状，两者都返回 `8`。
- 实测：修复前普通泛型返回 `8`，重载返回 `nil`。
- 已实施：实参形成收敛为 `ls.vm.evaluateCallArguments`，返回 `VM.CallArguments`（实参、表字面量标记、表值来源节点）；`signature.lua` 的泛型路径与 `signature-overload.lua` 的重载路径都消费同一结果，`evaluateSignatureCall` 改为接收该结构，删除重复的实参构造与 `recordTableValue`。无泛型且未提供实参时仍不构造实参，保留惰性路径。
- 验收：`test/vm/evaluation.lua` 中 `T['item']` 的 `---@type`、`---@overload` 两个用例均返回 `8`；`box?:identity()` 等可选调用保持原值。

### CR-003 自引用类型可以求值，但展示时栈溢出

- [x] 原验收已验证关闭：`script/vm/value.lua`。
- 触发：对 `fun<T>(arg: T): T['item']` 传入 `local t = {}; t.item = t`，求值后调用 `ls.vm.viewValue`。
- 预期：已有自引用支持不应使展示失败；递归字段应有限展示。
- 实测：修复前展示报 `stack overflow`。
- 已实施：展示改为内部递归函数，按当前路径记录已展示的表，重入时展示该值的类型名；同一子值在无环结构中重复出现仍正常展开。
- 验收：`test/vm/evaluation.lua` 新增自引用用例，展示为 `{ item: table }`，非循环字段展示不变。

### CR-004 字段写入可跨互斥分支影响读取

- [x] 原验收已验证关闭：`script/vm/flow.lua`、`script/vm/flow-read.lua`、`script/vm/field.lua`、`script/vm/ast.lua`。
- 触发：`t.item` 初始为 `1`，`if flag then t.item = 8 else return t.item end`。
- 预期：`else` 读点不可能经过写入，结果只有 `1`。
- 实测：修复前返回 `8 | 1`；另一个精度损失是函数中只要有 `goto`，标签后确定执行的顺序写入也被降级为条件写入。
- 已实施：字段写入记录按目标节点索引后挂到流点事件上；`analyzeBlock` 按前驱可达性收集每个字段读点的可见写入，并用「所有路径都已执行」的必定写入分析区分确定写入与条件写入；`field.lua` 对进入流图的读点使用该结果，闭包外层写入仍按作用域与源码位置保守取舍。
- 验收：`test/vm/narrowing.lua` 新增互斥分支与 `goto` 用例，分别得到 `1` 和 `8`；`test/vm/evaluation.lua` 中循环体提前返回的写入不再影响循环后的读取（`100 | 300` → `100`），该期望同步更新。

## 建议

### CR-002 流图构建与读点记录依赖调用方维护两套状态约定

- [x] 原验收已验证关闭：`script/vm/flow.lua`、`script/vm/flow-read.lua`。
- 触发：增加一种表达式求值路径，或处理同一表达式中调用前后的固定字段读取。
- 预期：读点是否可用字段事实由该读点与副作用的相对顺序决定；普通链和安全链共享读点与调用事件的记录规则。
- 实测：修复前 `box.uri == mutate()` 和 `mutate() == box.uri` 的字段读都得到 `string | nil`。
- 已实施：流点只保留按求值顺序登记的事件流（读取、调用、局部写入、字段写入、清空字段），删除 `reads`、`calls`、`outerCall` 三套并列状态；读点事实、比较限制和赋值来源统一按事件序号判断，跨边失效看整点事件。构建期共享状态（AST、图、字段与比较表、类型表）收敛为 `VM.FlowBuild`，递归函数不再逐个转发，安全链只保留当前流点与跳过出口。
- 验收：`test/vm/narrowing.lua` 新增读写顺序用例（前者 `string`、后者 `string | nil`）与 `f?()` 跳过调用用例（两者均为 `string`）。

## 已定案

### CR-010 函数体返回推断的边界（已定案）

- [x] 已定案（2026-12-02 用户确认）：返回值需要推断。原「不读取函数体」口径的真实目的是防止把未标注形参与其返回过度关联，例如不得把 `local function f(x, y) return y, x end` 推断为 `fun<A, B>(x: A, y: B): (B, A)`。签名构造期允许按函数体 `return` 位置推断返回值，未标注形参仍读作 `any`，只推断返回位置的值与类型，不建立形参到返回的类型参数关系。
- 已同步：`openspec/changes/rewrite-ast-vm/design.md` 原则 5 与签名段、`openspec/changes/rewrite-ast-vm/tasks.md` 3.2b 与 7.2k；`CR-009` 按保留函数体推断处理。
- 验收：未注解 `identity` 返回 `any`；`local function f(x, y) return y, x end` 返回 `any, any`；无注解常量与多返回按 `return` 位置推断；显式返回注解优先。
