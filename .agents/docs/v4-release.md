# LuaLS 4.0.0 发布清单

[使用与迁移手册](../../doc/v4/README.md) · [English](../../doc/v4/README.en.md) · [编辑器功能核对](v4-feature-review.md) · [类型系统](../../doc/v4/type-system.md) · [配置](../../doc/v4/configuration.md) · [元编程](../../doc/v4/metaprogramming.md) · [审查意见](code-review-tasks.md#2026-12-17-发布路径续审) · [审阅台账](code-review-log.md#2026-12-17-发布路径续审)

2026-12-17 首轮检查 `a9552ed8d`，2026-12-18 服务端功能复核至 `1f0e0f028`，扩展命令至 `872caec`。当前结果和待决定事项见[最新交接](v4-handoff-2026-12-18.md)，V3 兼容范围见[分支差异](v4-v3-delta.md)。

## 预览与默认分支安排

- 扩展和服务端共用版本号。`4.0.0` 起的 `4.0.x` 用于预览，正式版从 `4.1.0` 开始。预览阶段向 Visual Studio Marketplace 预发布通道和扩展仓库的 GitHub Pre-release 提供相同的各平台 VSIX。GitHub Latest 和 Open VSX 保留正式版。服务端推送代码，不打版本标签、不发布 GitHub Release。
- [x] 两个仓库的默认分支已切到 `main`，保留 `master` 维护 V3。服务端保留 `4.0.0` 供已有手册链接访问，扩展从 `codex/v4-release` 原生改名并更新工作流和文档。切换时服务端 `main` 受保护，扩展 `main` 沿用原分支设置，未启用分支保护。
- [x] [扩展 `a7c5ab2` 五平台构建](https://github.com/LuaLS/vscode-lua/actions/runs/50764184190)通过，锁定服务端 `ea9916fe0`。打包时生成 80 项窗口设置、英中各 124 条译文、两份目录 Schema 和 38 条语义着色映射。解包后重新生成并比对，缺项或不一致时停止发布。
- [x] [`v4.0.0-preview` 标签任务](https://github.com/LuaLS/vscode-lua/actions/runs/50765146815)发布到 [Marketplace](https://marketplace.visualstudio.com/items?itemName=sumneko.lua)。首次从该任务提取五个 VSIX 发布到[扩展 GitHub Pre-release](https://github.com/LuaLS/vscode-lua/releases/tag/v4.0.0-preview)。逐个平台下载两个渠道的包，核对 SHA-256 一致，版本均为 `4.0.0` 且带有预发布标记。GitHub Latest 与 Open VSX 仍为 `3.19.4`。扩展 `235300b` 已接入后续预览标签自动发布到 GitHub 的步骤。
- [x] [`v4.0.1-preview` 标签任务](https://github.com/LuaLS/vscode-lua/actions/runs/51078381658)使用扩展 `486a784` 和服务端 `415f2442b`。Windows x64、Linux x64 / ARM64、macOS Intel 通过包内测试并发布。从两个渠道下载四对 VSIX，逐一验证 SHA-256 相同、预发布标记正确、服务端版本与两份更新日志一致。GitHub 未能为 macOS ARM64 分配运行器，本次未发布该平台。标签推送后已在主分支恢复五个平台。
- [x] 从下一个标签开始，预览版与正式版均由[扩展工作流](https://github.com/LuaLS/vscode-lua/blob/main/.github/workflows/build.yml)按平台独立构建、验包和发布。各平台共用一个 GitHub Release。一个平台排队或失败不阻塞其他平台，允许短时间存在版本差异。重跑失败的平台，无需重推标签。操作见[扩展发布手册](https://github.com/LuaLS/vscode-lua/blob/main/package/README.md)。

## 新闻和手册

- 新闻 Issue 使用[中文稿](../../doc/v4/announcement.md)或[英文稿](../../doc/v4/announcement.en.md)。首行用作标题，其余内容作为正文。两份草稿用作者口吻介绍亮点，列出从 3.19.4 升级的破坏性变更和预览限制。作者署名玩笑只放在新闻中。
- 正式手册供用户、编辑器和 CLI 引用。入口保持 `doc/v4/README.md` 和 `doc/v4/README.en.md`。配置、类型系统、元编程各有中英文专页。发布 Issue 时引用手册链接，不将手册正文一并粘贴。
- [x] 按 `3.19.4` 核对两份新闻和两份迁移手册中的 5 个移除键、28 组诊断映射、48 个标准库声明名和 10 个旧环境变量。检查 10 篇文档的仓库链接、章节锚点与双语代码一致性。20 段 JSON 均通过 V4 生成的两份 Schema。
- [x] 用本地 `4.0.0-dev` 从手册和新闻提取示例验证。LSP 复核 16 个悬浮类型和预期的只读写入、普通表传参两条诊断。CLI 复核 `shape`、第三方库 11.3 与 11.4、虚拟工作区与共享源码。对照库路径，环境变量和工作区占位符未展开，改为 `../sdk` 可加载。另复现旧 `@module`、`@source` 和多返回函数类型的迁移差异。
- [ ] 发布前同步中英文新闻和手册中的迁移项。复查预览限制、配置差异、诊断兼容表、标准库声明和第三方库入口。先确认目标分支上的链接可访问，再由作者发布新闻。

## P0 发布前核对

- [x] 合并前按语义压缩 245 个提交。解析与 VM、编辑器与多工作区、类型与标准库、性能四个快照与压缩前逐一对应。清理和改名另提交，保留原分支。
- [x] 清除 15 个失效的子模块引用和未使用的 JSON 子模块，保留内置 JSON 实现的许可。核对递归子模块、Windows x64 构建、单独组包及 CLI 和 LSP 启动。`script/debugger.lua` 由整个 `script` 目录带入包。
- [x] **版本来源**。仓库根 [VERSION](../../VERSION) 保存服务端版本。CLI、初始化响应和日志共同读取该文件。CI 检查标签和宿主输出，将文件带入构建产物与发布包。[变更日志](../../changelog.md)只记录历史。
- [ ] **每次发布**。在待发布提交中把 `VERSION` 写成目标版本，例如 `4.0.0`，再给该提交打同名或带 `v` 前缀的标签。检查解压后 `luals --version`、`serverInfo.version` 和日志版本一致。开发期使用带 `-dev` 的版本，正式标签不能匹配开发版。
- [x] [旧版服务端 CI](https://github.com/LuaLS/lua-language-server/actions/runs/50075398724) 在 `8db559016` 六项构建均通过，但没有核对二进制架构。`8a94f7ccf` 将两个 macOS 构建分配到对应原生机器，并对六平台增加宿主架构校验。本机 x64 正例和两个错标反例通过，[`ea9916fe0` 六平台 CI](https://github.com/LuaLS/lua-language-server/actions/runs/50762754308)通过。
- [x] **扩展架构修正**。[旧流水线](https://github.com/LuaLS/vscode-lua/actions/runs/50081796619) 的 Intel Mac 包内为 ARM64。`0cc3fba` 使用原生机器并在组包前校验架构。[新流水线](https://github.com/LuaLS/vscode-lua/actions/runs/50092171296) 的五个平台均通过。重新下载 Intel VSIX，CRC 通过，Mach-O 头的 CPU 类型为 `0x01000007`。
- [ ] **包和客户端**。上述扩展 CI 固定服务端 `8db559016`。本机 Windows x64 已验证新功能包的 343 个 Lua 文件、客户端脚本、双语配置与 Schema、解压启动、补全和导出。预览版发布验证见上文。正式发布前另核对标签归档、独立源码包、自定义路径、覆盖安装和回退。
- [x] **命令行**。CR-030 至 CR-033 已修复。配置生成支持通用选项前置，非法套接字编号正常返回用法错误，双语兼容说明及帮助链接已核对。
- [ ] **数据与编辑安全**。续审打开、修改、关闭、删除、取消、重载和工作区移除时的快照版本。继续检查两路诊断发布顺序。共享重命名等待期间的文档平移、关闭重开和参与工作区增减已通过协议回归。结合 `test/lsp/stdio-restoration.mjs` 与相关模块测试核对。
- [ ] **发布说明**。在干净目录验证两条咒语、双语手册各章节和新闻中的链接。正式 Release 置顶迁移表，列出可执行名、旧配置脚本、插件、诊断和标准库类型名的变化。发布说明同时提供上一稳定版的回退入口。未对外发布。

## P1 预览体验与兼容性

- [x] 首轮比对本地 `3.19.4`、V4 兼容表、模板、进程测试和 4.0.0 代码。已把 [28 个诊断 ID 的映射](../../doc/v4/README.md#普通诊断-id-对照)与旧版设置缺口列入迁移表。用户文档的 6 份 JSON 示例已通过生成的 Schema，5 个 Lua 示例经新宿主检查，第三方版本 11.3 与 11.4 的对照结果符合预期。
- [ ] 审查客户端配置、目录继承和失效。核对运行中增删子项目、嵌套目录、忽略文件及模块搜索路径，验证关闭项目后旧声明和监听都撤回。CR-033 的设置文案和生成入口已验证。
- [ ] 审查类型与诊断。先核对普通表和类、显式读写字段、泛型、旧抑制码与版本信息，再看签名推断和元编程。结合真实项目误报核对，区分兼容性调整和实现缺陷。
- [x] [编辑器首轮核对](v4-feature-review.md)覆盖 49 个注册方法和 10 条声明命令，另核对扩展入口。按决定保留重载 FFI 命令。两个旧 LSP 命令均返回 `-32602`。扩展导出已改用 CLI，FFI 入口按决定保留。
- [ ] 审查编辑器请求。核对补全、悬浮、跳转、引用、重命名的结果一致性，再审查原生冷数据、并发任务取消与内存释放。已有性能实验只作证据，本清单不重新启动性能实验。
- [ ] 核对 CLI 报告及导出文档的下游脚本。CR-032 的帮助已修正，扩展连接方式见 CR-041。兼容项和临时缺口在发布前复核，避免把预览限制写成永久规则。

### Addon 联调

[后续方案](v4-design.md#addon-与库路径)已确定由 LuaLS 管理 Addon，暂缓实施。下表记录当前预览版的联调情况。

现行[分工](../../openspec/specs/configuration-inheritance/spec.md#requirement-addon-通过库路径挂载)由扩展管理安装与启用，服务端按普通库目录加载声明。[旧版 Addon 指南](https://luals.github.io/wiki/addons/)中内置库、自动检测和插件部分不能照搬。已按扩展调用参数复现[库配置在刷新后失效](v4-feature-review.md#扩展和-addon)。未操作实际安装服务或用户的 Addon 数据。

| 环节 | 目前证据 | 下一次验收 |
| --- | --- | --- |
| 路径 | [路径用例](../../test/project/addons.lua)覆盖两个根、移除根、旧存储路径与特殊字符。[挂载实现](../../script/scope/load.lua)依次检查 `addonsPath`、`Lua.addonRepositoryPath` 和 `storagePath` 兼容路径 | 真实扩展分别验证本地和远程工作区，根目录须能由服务端进程访问。多项目不得串目录 |
| 启用 | [stdio 用例](../../test/lsp/stdio-restoration.mjs)中，初始化传入根目录，库路径中的 `${addons}` 展开后能跳转 | 从安装完成到显式启用，核对扩展写入的库目录及附加配置。启用单个项目不改变另一个项目 |
| 首次缺目录 | [构建根列表](../../script/scope/load.lua#L644)跳过缺失目录。库在项目外且当时不存在时，没有对应的根监听 | 先打开带挂载配置的项目再安装，确认客户端触发配置重载或提供明确的重载操作。核对首次跳转和补全 |
| 更新和卸载 | 现有声明跳转断言未覆盖完整管理生命周期 | 同路径升级、目录整体替换、停用和卸载后分别验证定义、补全、诊断撤回。保留用户手写的同名配置及其他库 |
| 版本和脚本 | `runtime.libraryVersions` 只控制版本诊断，旧插件在 V4 不执行 | 对纯声明、附带设置、依赖插件三类包给出不同说明。插件依赖需显式提示，避免安装成功却宣称全部能力可用 |

### AI 配置和迁移入口

- [x] [中文](../../doc/v4/README.md#咒语)和[英文](../../doc/v4/README.en.md#spells)文档开头分别提供配置环境、从 V3 迁移两个可复制提示。预览期目标地址为 `https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.md`。分支推送后验证该网址及相对链接，正式发布时使用稳定的版本地址。
- [x] **扩展**。`lua.copyV4Prompt` 提供配置和迁移两条咒语。按语言选择指南，多根先选项目，显示路径和完整预览。模拟选择器和剪贴板的双语、取消和空工作区测试通过，未操作用户剪贴板。

```text
请帮我配置 LuaLS V4 环境，请参考 [文档网址]，工作区为 [本机地址]，有问题请问我。
```

```text
请帮我从 LuaLS V3 迁移到 V4，请参考 [文档网址]，工作区为 [本机地址]，有问题请问我。
```

- [x] **CLI**。已从远端仓库验证中英文文档路径。`luals --help` 离线显示完整网址，`test/tools/cli.mjs` 校验提示、链接、版本和退出码。

## P2 Wiki 与官网

短期以仓库 `doc/v4/` 为可发布正文，保持用户指南与版本代码一同审查。开发规格和内部记录不直接搬到官网。

1. [官网首页](https://luals.github.io/)保留 V3 稳定版入口，预览期优先从仓库 README、发布说明和扩展引导到 V4。待用户决定后再改站点。
2. [配置页](https://luals.github.io/wiki/configuration/)的编辑链接指向 [LuaLS.github.io 的 MDX 源文件](https://github.com/LuaLS/LuaLS.github.io/edit/main/src/content/wiki/configuration.mdx)。页面还提供[站点贡献说明](https://github.com/LuaLS/LuaLS.github.io/blob/main/docs/CONTRIBUTING.md)。后续先按该说明核实本地预览、构建和发布权限。此次只核对公开页面入口，未操作站点仓库。
3. 建立版本导航和旧链接去向。优先迁移安装、命令行、配置、类型与注解、诊断、Addon、插件和文档导出页面。保留 V3 读者入口，中文与英文同步核对。
4. 从同一配置模板和诊断兼容表生成参考资料，示例随当前版宿主和 Schema 验证。切换链接前检查站内搜索、锚点、复制提示中的网址和新旧程序名。旧语义着色截图已移除，出现明确需求后再按当时实现制作。
