# V4 编辑器功能核对

## 2026-12-18 修复后复测

| 路径 | 结果 |
| --- | --- |
| 真实 VS Code 测试窗口 | `2.lua` 第 8 行的 `print` 从仅有签名变为显示中文说明和手册链接。补全含普通项和片段，签名帮助有说明，定义落在 Lua 5.5 中文 `basic.lua` 第 206 行。第 1 行仍有参数包 `R` 未声明的原始诊断，可对照 `meta/template/basic.lua` 第 8 行。未改用户文件，文件哈希、焦点和光标已核对 |
| 同一窗口打开独立临时文件 | 局部函数签名返回正文和参数说明。重命名预览只有声明与调用两处，未应用。`string.format` 有中文正文和手册链接，补全命中格式化函数。解码注解区间确认属性、泛型及版本条件。第 16 行输入未定义名字产生 `undefined-global`，撤销到原文后清空，关闭临时文件回到测试文档 |
| 服务端进程 | `test/lsp/stdio-restoration.mjs` 覆盖重载说明去重、未注释函数、编辑刷新、过期补全、UTF-8 与 UTF-16 的完整和局部着色、关闭注解着色、复合赋值跳转与修改后求值 |
| 扩展新入口 | `872caec` 复用 CLI 读取已保存的工程和项目配置。使用真实可执行文件、模拟 VS Code 选择器验证多根选择、两种取消、缺失程序与空工作区，路径含空格、中文和 &。模拟剪贴板验收双语配置与迁移咒语。没有将新扩展安装到用户窗口，没有手工点击系统选择框 |
| 最终 Windows 包 | 包内服务端 `1f0e0f028`，版本 `4.0.0-dev`。VSIX SHA-256 为 `184cddc1f1126481894cb6c9297f9882a36fe96fe7b5d769a25c70380c53b613`。CRC 与 343 个 Lua 文件逐个核对通过，包内实际导出两份文档、启动和补全通过 |

已知保留项见[交接](v4-handoff-2026-12-18.md)和[审查任务](code-review-tasks.md)。以下保留首次复现记录。

## 2026-12-17 首轮

2026-12-17，服务端 `8db559016`，扩展 `b2ada76`，Windows x64。问题与验收条件见[CR-034 至 CR-039](code-review-tasks.md#2026-12-17-编辑器功能核对)。本轮只核对现状。

## 先看这几处

| 现象 | 复现范围 | 下一步 |
| --- | --- | --- |
| 悬浮和签名帮助没有说明，部分成员补全也没有 | VS Code 中的 `print` 悬浮，另用本分支服务进程对比局部函数、全局函数和库成员 | 先追声明说明的读取，再查成员候选的来源。CR-034、038 |
| 新注解只有部分名称着色 | 进程返回的语义 token 缺少属性、版本条件等区间 | 对照解析节点、语义 token 及扩展主题映射。CR-035 |
| Addon 刚启用时可跳转，配置刷新后失效 | 临时库加真实服务进程，按扩展发送的参数调用 | 由扩展明确持久化和恢复策略。CR-036 |
| 扩展的导出文档、重载 FFI 命令返回 `-32602` | 从扩展源码还原参数，真实服务进程拒绝两条命令 | 导出可先用 CLI。按已确认决定保留 FFI 入口及当前风险。CR-037、039 |

## 注释与着色

在用户指定的 VS Code 测试工作区查看 `2.lua` 第 8 行的 `print`。悬浮仅有全局名和签名。用本分支宿主加载同一文件复现，跳转指向中文标准库 `basic.lua` 第 206 行，声明上方有中文说明和手册链接。对 `string.format` 的跳转指向 `string.lua` 第 71 行。测试补充的文本只在进程内存中打开，原文件内容前后相同。

最小对照用例可放进一个空项目。

```lua
---Double a value.
---@param value integer # The value
---@return integer
local function double(value) return 2 * value end

local n = double(42)
print(string.format("%d", n))
```

| 查询位置 | 悬浮 | 签名帮助 | 补全后再解析 |
| --- | --- | --- | --- |
| `double` | 有签名，缺说明 | 有标签和参数名，缺说明 | 有原始注释和注解 |
| `print` | 有签名，缺说明 | 有标签和参数名，缺说明 | 有中文原始注释和手册链接 |
| `string.format` | 有签名，缺说明 | 有标签和参数名，缺说明 | 有签名，无 `documentation` |

着色用下例在内存中请求 `textDocument/semanticTokens/range`，按服务端返回的图例还原。类名、字段名、类型名已有部分结果，`shape`、`readonly`、`get`、`set`、注解头和版本条件没有独立区间。另一个重载用例中，泛型参数声明和省略号被归到 `property`。编辑器还可能显示 TextMate 提供的颜色。

```lua
---@class (shape) Request
---@field (readonly) id integer
---@field (get) value string
---@field (set) value integer
---@version sdk >=2.0
local req = {}
```

## 协议与功能

从 `script/language-server/capability` 的注册项统计，49 个方法均已在独立进程中发送。两份 stdio 测试覆盖 47 个，补测状态刷新和进度取消。这里只统计方法名，未按编辑器、项目和参数穷举组合。

| 路径 | 已核对的结果和证据 |
| --- | --- |
| 启动、配置、文件同步 | [生命周期测试](../../test/lsp/stdio-completion.mjs)核对版本、动态注册、打开、连续编辑、关闭、保存和退出。[恢复测试](../../test/lsp/stdio-restoration.mjs)覆盖文件重命名、配置和工作区变动、编码、忽略文件与库撤回 |
| 补全与悬浮 | 补全详情延迟读取、重复解析和编辑后失效，回调片段、模块跳转和首个请求均有断言。签名存在不能证明说明存在，见上表 |
| 导航与编辑 | [协议用例](../../test/lsp/capability.lua#L261)分开断言注解声明和方法实现的位置。进程测试覆盖定义、类型定义、引用、文档高亮、重命名预检和共享工作区选择 |
| 结构、颜色、提示 | 进程测试覆盖文档与工作区符号、折叠、颜色和表示、签名帮助、行内提示及解析、语义着色全文和范围。旧测试对着色主要检查返回数据，未逐个核对新注解 |
| 格式化与操作 | 验证整页、范围和输入时格式化，代码操作与 CodeLens 解析、空白移除、JSON 转表、自动引用和解决动作。未逐项操作编辑器菜单 |
| 诊断与元编程 | 推送、拉取、编辑后刷新、资源变动、纯文本与 Markdown、运行时错误和清除动作有进程测试。未重复大型项目性能实验 |
| 状态、进度与取消 | 收到 `$/status/refresh` 后取得 `$/status/report`。临时项目 120 个文件，给工作区符号查询传入 `workDoneToken`，在收到 `begin` 后发 `window/workDoneProgress/cancel`。收到 `-32800` 和 `end`，随后查询正常。过期 token 也未影响后续请求 |
| 私有请求与命令 | 覆盖 PSI 视图和选区、状态点击、提示与 API 报告。已调用服务端声明的全部 10 条命令，包括配置读写、工作区选择和元编程错误清除。另验证未知命令和两条未声明的旧命令 |

## 诊断名

读取 `3.19.4:script/proto/diagnostic.lua` 实际注册的 62 个名字。对照当前[兼容映射](../../script/config/compatibility.lua)与生成的 Schema，其中 25 个使用改名映射。`code-after-break` 合并进已有的 `unreachable-code`，`redundant-return` 已移除，剩余对应 60 个不同的 V4 名称。V4 Schema 共列出 128 个，其中 61 个以 `syntax-` 开头。

`unnecessary-assert` 在 V3 注册表已被注释。`spell-check`、`name-style-check`、`codestyle-check` 在 V4 仍可配置，但没有检查实现。以上统计只比较名称。每条诊断触发条件和准确率须另验。

## 扩展和 Addon

- 对照扩展清单的 6 个入口。启动与停止核对进程生命周期，PSI 核对协议，Addon 核对下述配置链路，另外两条命令复现错误。未逐个点击安装包内的菜单。
- 初始化传入 `addonsPath`，在其下创建 `demo/library/api.lua`，声明唯一全局名。初始库列表为空，跳转为空。通过 `lua.setConfig` 对 `Lua.workspace.library` 执行 `add`，值为 `${addons}/demo/library`。等待重载完成，`lua.getConfig` 返回该项，跳转命中 `api.lua`。
- 发送 `workspace/didChangeConfiguration`，第二次 `workspace/configuration` 返回原始设置。重载后列表恢复为空，跳转也消失。服务端原本约定只写会话设置，详见 [LSP-21](lsp-restoration-tasklist.md#L39)。尚未验证真实 Addon 安装、更新、卸载和远程环境。
- 按扩展参数分别传入输出 URI 和无参请求，`lua.exportDocument` 与 `lua.reloadFFIMeta` 都返回 `Invalid Lua command or arguments.`。未在用户项目执行生成。V3 相关实现可查 `3.19.4:script/core/command/reloadFFIMeta.lua`。
- 默认 stdio 可用。自定义 `--socket` 已于 2026-12-18 恢复 V3 的 TCP 用法，见 [CR-041 复测](code-review-tasks.md#cr-041-手动指定套接字时客户端与服务端分别监听)。首轮核对时的现象如下。扩展 `client/src/languageserver.ts:188,286` 选择端口传输，服务端当时只监听日志目录下的本地套接字。直接套接字断连测试未覆盖 VS Code 对接。

## 复查入口

在服务端根目录用仓库宿主串行运行以下命令，本轮均通过。额外临时场景的输入与观察结果已列在上面，未合入常规测试。

```powershell
bin\luals.exe --test
node test/tools/cli.mjs
node test/tools/configuration-cli.mjs
node test/lsp/socket.mjs
node test/lsp/stdio-completion.mjs
node test/lsp/stdio-restoration.mjs
```
