# Addon 功能盘点

核对版本为 LuaLS 4.0.4 预览版。服务端 `ff66d715e`，VS Code 扩展 `f97fa5a`，管理器页面 `6aa04e4`。本文记录现状和待验证的边界，后续设计见 [Addon 与库路径](v4-design.md#addon-与库路径)。

## 用户得到什么

游戏引擎或框架可以把自己的 API 声明、说明文字和推荐设置打成一个 Addon。项目挂载声明后，LuaLS 就能拿这些信息做补全、悬浮、跳转、签名提示和诊断。程序运行时仍由引擎或框架提供实际 API。用户已有声明目录时，可以直接用 [`workspace.library`](../../doc/configuration.md#addon) 挂载。

假设一个 VS Code 窗口同时打开客户端和服务端两个文件夹，只有客户端需要引擎 API。在命令面板运行 **Lua: 打开插件管理器...**，搜索包名，点 **Enable** 并只选客户端。管理器会下载声明并请求把它加入客户端的库列表。此时两个文件夹共用同一份下载，服务端项目无需加载这套 API。以后想让客户端也停止使用，选 **Disable** 即可。**Uninstall** 还会清理本地包文件。

## 管理器有哪些操作

| 操作 | 4.0.4 的行为 |
| --- | --- |
| 打开管理器 | 扩展注册 `lua.addon_manager.open`。打开时初始化日志，按需启动语言服务，检查 Git，准备目录仓库并显示管理页面。关闭管理器开关会跳过命令注册。 |
| 浏览与搜索 | 卡片显示名称、说明、大小和可选的 Has Plugin 标记。按显示名或包 ID 模糊搜索，可组合筛选 Installed 和 Enabled。某个根已启用就能通过 Enabled 筛选。 |
| 刷新 | 从 Git 更新目录仓库，重新读取本地包信息。列表分批送到页面。刷新目录与更新单个包是两个操作。 |
| Enable | 没有单独的 Install 按钮。启用时初始化并更新包的 Git 子模块，再添加声明目录并应用包设置。单根直接操作，多根可勾选尚未启用的文件夹。 |
| Disable | 从选中的已启用文件夹移除库路径，尝试撤回包设置。保留下载。多根窗口可同时出现 Enable 和 Disable。 |
| Update | 检测到更新时显示。按目录仓库记录的子模块提交更新包。 |
| 切换版本 | 已安装且有可选标签时显示下拉框。选择标签会检出相应版本，Latest 走子模块更新。版本切换作用于这份本地下载，没有按项目锁定。 |
| Uninstall | 尝试在当前窗口的所有根中停用该包，再删除包的本地模块内容。不会遍历其他窗口或未打开的项目。 |
| 查看与反馈 | 可打开本地包目录、GitHub 目录、管理器日志和反馈入口。页脚显示界面及扩展版本。部分错误会提供报告入口，用户选择后复制日志并打开问题页面。 |

源码入口有[注册与启动](https://github.com/LuaLS/vscode-lua/blob/f97fa5a576bb77a1c3771f3cb53c09acb02a1734/client/src/addon_manager/registration.ts#L18)、[搜索和筛选](https://github.com/LuaLS/vscode-lua-webvue/blob/6aa04e480aa4b77c3c26c01e951339ba2b104848/src/views/Addons.vue)、[卡片按钮](https://github.com/LuaLS/vscode-lua-webvue/blob/6aa04e480aa4b77c3c26c01e951339ba2b104848/src/components/Addon.vue)、[页面命令](https://github.com/LuaLS/vscode-lua/blob/f97fa5a576bb77a1c3771f3cb53c09acb02a1734/client/src/addon_manager/commands/index.ts)、[日志与反馈](https://github.com/LuaLS/vscode-lua/blob/f97fa5a576bb77a1c3771f3cb53c09acb02a1734/client/src/addon_manager/services/logging.service.ts#L37)。

## 从仓库到项目

默认使用 [LuaLS/LLS-Addons](https://github.com/LuaLS/LLS-Addons) 的 `main` 分支。管理器先取得包目录仓库，再按需要取出各包的子模块。[目录服务](https://github.com/LuaLS/vscode-lua/blob/f97fa5a576bb77a1c3771f3cb53c09acb02a1734/client/src/addon_manager/services/addonManager.service.ts)和[包模型](https://github.com/LuaLS/vscode-lua/blob/f97fa5a576bb77a1c3771f3cb53c09acb02a1734/client/src/addon_manager/models/addon.ts#L46)使用以下布局，`demo` 是示意包名。

```text
addonManager/
└─ addons/                    ← 默认的 ${addons} 根
   └─ demo/
      ├─ info.json            ← 卡片信息，未安装时也能读取
      └─ module/              ← 单个包的 Git 子模块
         ├─ config.json       ← settings 提供附加配置
         └─ library/          ← 交给 LuaLS 的声明目录
```

三个状态分别判断，不能互相替代。

- **目录可见**。管理器从 `addons/` 枚举并读取各包的 `info.json`。
- **已安装**。[包模型](https://github.com/LuaLS/vscode-lua/blob/f97fa5a576bb77a1c3771f3cb53c09acb02a1734/client/src/addon_manager/models/addon.ts#L183)检查 `module/` 是否存在且非空。这个判断不验证文件是否完整。
- **已启用**。管理器通过 `lua.getConfig` 读取各根的 `Lua.workspace.library`，按路径匹配判断，未单独保存启用清单。显示已启用不能证明文件仍在磁盘上。

按上面的布局，已经下载好包且希望在项目中持久挂载声明时，可在 `.luarc.json` 中写入以下路径。

```json
{
    "workspace.library": ["${addons}/demo/module/library"]
}
```

这只挂载声明。它不会安装缺失的包，也不会自动读取 `config.json` 的附加设置。自行整理的库可以采用其他目录布局。

### 哪个设置影响什么

| 设置 | 使用方与作用 |
| --- | --- |
| `Lua.addonManager.enable` | 扩展是否注册管理器，默认开启。 |
| `Lua.addonManager.repositoryPath` | 管理器克隆的 Git 仓库地址。 |
| `Lua.addonManager.repositoryBranch` | 管理器检出的目录仓库分支。与单个包的 Git 标签分开。 |
| `Lua.addonRepositoryPath` | 服务端解析 `${addons}` 时可用的本地根目录，来自启动配置或客户端。项目配置不能指定此根。 |
| `Lua.workspace.library` | 当前项目实际挂载的声明目录。 |
| `Lua.runtime.libraryVersions` | API 版本诊断使用的版本信息，不控制 Git 下载或版本切换。 |

[服务端查找根目录](../../script/scope/load.lua#L578)时，依次尝试初始化选项 `addonsPath`、`Lua.addonRepositoryPath`、初始化选项 `storagePath` 下的 `addonManager/addons`。没有可用根时跳过。默认情况下，扩展使用全局存储，向服务端[传入全局存储路径](https://github.com/LuaLS/vscode-lua/blob/f97fa5a576bb77a1c3771f3cb53c09acb02a1734/client/src/languageserver.ts#L231)。

## 已复现的问题和代码里的风险

**已经复现**。启用状态可能在设置刷新后消失。[扩展](https://github.com/LuaLS/vscode-lua/blob/f97fa5a576bb77a1c3771f3cb53c09acb02a1734/client/src/languageserver.ts#L524)通过 `lua.setConfig` 提交变更。[服务端](../../script/language-server/capability/language-features/actions.lua#L15)只把变更写到会话内的客户端设置。[重新取配置](../../script/config/config.lua#L159)时会重建这张表。此前用真实服务进程验证，临时挂载后可以跳转，刷新还原原始设置后库路径和跳转同时消失。见[复现记录](v4-feature-review.md#扩展和-addon)。

以下为代码核对结果，尚未用真实下载和多窗口操作逐项复现。

| 场景 | 需要注意的行为 |
| --- | --- |
| 设置撤回 | [设置服务](https://github.com/LuaLS/vscode-lua/blob/f97fa5a576bb77a1c3771f3cb53c09acb02a1734/client/src/addon_manager/services/settings.service.ts#L32)对数组逐项追加，对对象逐键写入，对普通值直接设置。停用时按值过滤数组、按键删除对象，未记录设置来源，也没有恢复普通值的分支。用户或另一包的同值设置可能受影响。 |
| 对象清空或部分启用 | 最后一个对象属性撤回后扩展传入 `undefined`，V4 拒绝缺值的变更。库路径和附加配置分两次提交，后一次失败时前一次可能仍生效。 |
| 换源与更新 | 有工作区存储时，自定义仓库或分支会让管理器改用工作区存储。服务端默认仍收到全局存储路径。更新检测仍引用 `main` 和 `origin/main`，卡片链接仍指向默认仓库。 |
| 版本与卸载 | [启用](https://github.com/LuaLS/vscode-lua/blob/f97fa5a576bb77a1c3771f3cb53c09acb02a1734/client/src/addon_manager/models/addon.ts#L207)和 Latest 都执行子模块更新，手动检出的标签可能被切回。默认下载由多个项目共享，[卸载](https://github.com/LuaLS/vscode-lua/blob/f97fa5a576bb77a1c3771f3cb53c09acb02a1734/client/src/addon_manager/models/addon.ts#L327)只处理当前窗口的根，其他项目可能留下失效路径。 |

## 和 V3、后续设计的区别

- [V3 的第三方库识别](https://github.com/LuaLS/lua-language-server/blob/3118a3da0a6758930aa8586552dec61b4129132e/script/library.lua#L486)可以按关键词或文件名触发询问或应用配置。V4 不再执行这套扫描。管理器的 Has Plugin 标记来自包信息，V4 [不运行旧的 `plugin.lua`](../../doc/README.md#插件和第三方库)。
- [已确认的后续设计](../../openspec/specs/configuration-inheritance/spec.md#requirement-luals-统一管理-addon)由 LuaLS 提供独立命令，编辑器保留界面。项目用 `workspace.addons` 声明启用哪些包，缺包只提示，用户明确安装时才下载。按包记录配置来源，刷新时重建，停用时只撤回对应包，显式项目配置优先。首版不做依赖求解和版本锁定。4.0.4 尚未实现这套管理命令或项目设置。

## 核对范围

核对了五个平台的 4.0.4 VSIX 中的管理器界面资源和配置清单。运行了[项目路径测试](../../test/project/addons.lua)和[真实进程的声明跳转测试](../../test/lsp/stdio-restoration.mjs#L327)。本次没有访问用户安装目录、操作真实 Addon、修改 VS Code 设置或发布内容。
