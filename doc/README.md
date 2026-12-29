# LuaLS V4 使用与迁移手册

[English](README.en.md) · [配置与虚拟工作区](configuration.md) · [类型系统](type-system.md) · [元编程](metaprogramming.md) · [命令行](cli.md)

本手册适用于 LuaLS 4.0.0 预览版。迁移对照以 3.19.4 为基准。首次使用可从[项目配置](configuration.md#从一份目录配置开始)开始。已有项目建议按下列顺序升级。

## 咒语

```text
请帮我配置当前项目的 LuaLS V4，参考 https://github.com/LuaLS/lua-language-server/blob/main/doc/README.md ，配好后试一下补全和跳转。有问题请问我。
```

```text
请帮我把当前项目从 LuaLS V3 迁到 V4，参考 https://github.com/LuaLS/lua-language-server/blob/main/doc/README.md ，先备份配置，改完对比一下诊断。有问题请问我。
```

## 迁移步骤

1. 保存现有的编辑器设置、启动脚本、目录配置和自定义声明。保留一份 [3.19.4](https://github.com/LuaLS/lua-language-server/releases/tag/3.19.4) 及其检查报告，便于对照或回退。
2. 将 V4 解压到单独的目录。更新启动路径，执行 `luals --version` 核对版本。使用自带服务端的扩展时，先检查是否另设了 `Lua.misc.executablePath`。
3. 确认工作区边界、Lua 版本和库目录。按[配置变更](#配置变更)迁移旧键。启动脚本或 CI 使用了环境变量时，改用[命令行参数](#命令行与集成)。
4. 从一个实际调用点检查模块补全、悬浮和定义跳转。确认目标文件与 Lua 版本正确后，再按[类型和声明](#类型和声明)调整注解。
5. 保存文件，以同一项目目录和诊断级别运行两版检查。按[诊断名对照](#普通诊断-id-对照)统一名称，再比较文件、位置和消息。核对[预览版限制](#预览版限制)，避免将缺失的检查计为已修复问题。

## 启动与工作区

| 项目 | 4.0.0 行为 |
| --- | --- |
| 可执行文件 | `lua-language-server` 改为 `luals`。Windows 使用 `bin/luals.exe`，Linux 和 macOS 使用 `bin/luals`。发布包名称及 LSP 的 `serverInfo.name` 保持不变 |
| 启动配置 | `--config-path` 读取 JSON 或 JSONC。V3 使用 Lua 脚本时，先将返回的配置表转换为静态配置。依赖运行环境的值可在启动前生成 |
| VS Code | `Lua.*` 设置按窗口生效。目录差异放到 `.luarc.json` 或 `.luarc.jsonc`。同一目录内优先使用前者 |
| 合并顺序 | 先合并普通目录配置，再应用路径规则。路径规则以外层配置文件为优先。项目未设置的项依次取启动配置、客户端设置、内置默认值。列表和映射只在目录配置之间合并 |
| 数组 | 默认继承、追加并去重。`[]` 保留上层，`["- ..."]` 清空，`["- unused-local"]` 移除单项。参见[数组继承](configuration.md#数组继承) |
| 虚拟工作区 | `workspace.folders` 列出项目后，只分析清单中的项目及其挂载目录。`runtime.version` 按工作区设置。共享业务代码使用 `workspace.shared`，依赖库使用 `workspace.library` |
| 被忽略的文件 | 主动打开时独立分析。其全局变量和类型不会进入项目。需要项目引用的文件应调整排除规则或显式挂载 |

**库路径迁移**　`workspace.library` 中的 `${workspaceFolder}`、`${workspaceFolder:name}`、`${env:NAME}`、`$NAME` 和 `~` 不再由服务端展开。改用[相对路径或已解析的绝对路径](configuration.md#库路径)。`${addons}` 需要显式根目录或客户端存储位置，服务端不再猜测本机 VS Code 的存储路径。

## 配置变更

下表省略 `Lua.` 前缀。目录配置能通过 Schema 校验，并不保证旧行为仍会执行。

使用 LuaJIT 扩展语法的项目可以保留原有的 `runtime.version` 和 `runtime.enableLuaJITExtensions`。也可以[逐项启用扩展语法](configuration.md#luajit-扩展语法)。

`workspace.dofileRoots` 可以保留。LuaLS 先按配置的[文件搜索目录](configuration.md#文件搜索目录)查找，再查当前项目根目录。文档注释里的[符号链接](type-system.md#文档中的符号链接)支持补全、悬浮链接和 F12 跳转。

### 已移除的配置项

| V3 配置 | 迁移方式 |
| --- | --- |
| `runtime.special` | 函数行为随声明绑定。用 [`Lua.ModName` 和 `Lua.Module<T>`](type-system.md#给自己的加载函数加注解) 描述模块名与加载结果 |
| `completion.requireFunction` | 自动导入生成 `require`。自定义加载函数需手动调整调用名 |
| `completion.maxSuggestCount` | 新的候选收集不使用 V3 上限，无对应配置 |

### 仍可读取的旧配置

| V3 配置 | 4.0.0 行为 |
| --- | --- |
| `diagnostics.groupSeverity`、`diagnostics.groupFileStatus` | 旧组配置从 VS Code 设置页移除，目录配置仍可读取。改用 `diagnostics.severity`、`diagnostics.neededFileStatus`，按 ID 或通配符配置 |
| `type.inferParamType` | 可确定的参数类型统一推断，显式 `@param` 优先 |
| `type.maxUnionVariants`、`type.inferTableSize` | 推断上限由引擎管理，旧值不再影响结果 |
| `type.checkTableShape` | 普通表默认按字段匹配类。需要类身份检查时启用 `type.strictClassCheck` |
| `runtime.plugin`、`runtime.pluginArgs` | 不加载 V3 插件。参见[插件和第三方库](#插件和第三方库) |
| `workspace.checkThirdParty`、`workspace.userThirdParty` | 不再按关键词检测库。通过 `workspace.library` 显式挂载 |
| `addonRepositoryPath` | 仅客户端或启动配置可指定 Addon 根目录。见 [Addon](configuration.md#addon) |
| `runtime.meta` | 生成器决定标准库子目录名。`--meta-path` 可设置生成根目录 |
| `docScriptPath` | 不执行旧导出脚本。可在 `--doc` 结束后处理其输出 |
| `completion.showWord`、`completion.workspaceWord` | `Fallback`（默认）和 `Enable` 只在没有语义候选时补全单词。`Disable` 关闭单词补全。`workspaceWord` 默认为 `true`，设为 `false` 时只从当前文件取词 |

## 类型和声明

- **类与表**。普通表和 `shape` 默认可以按字段匹配以表为实例的类。启用 `type.strictClassCheck` 后，已有值需要相应的类身份。普通类之间始终检查继承和泛型实参。表示协议时使用 [`shape`](type-system.md#类和普通表)。同名类声明会合并，迁移时应修改原声明。
- **函数类型**。在 `@type` 等可包含多个类型的位置，用括号标明一个函数的多个返回项。下例中 `count` 的类型为 `integer`。省略括号后，第二项可能被解析为另一个变量的类型。
- **重载和版本**。字面量匹配影响重载选择，参数数量相同的调用可能选择不同签名。标准库签名按版本区分。先核对 `runtime.version`，再检查选项和实参。第三方库使用 [`runtime.libraryVersions`](type-system.md#给第三方库标明版本)。

```lua
---@type fun(): (string, integer)
local readPair = function() return 'name', 1 end
local name, count = readPair()
print(name, count)
```

### 模块和跳转

具名 `@meta` 声明优先于同名路径。它只使用声明中的模块名。普通模块先按 `runtime.path` 中的模板顺序查找，同模板内再比较距离。详见[模块声明](type-system.md#模块声明)。

迁移 V3 的 `@module` 变量注解时，可直接用 [`Lua.Module<T>`](type-system.md#给自己的加载函数加注解) 标明导出类型。加载函数能返回模块时，在其签名中关联参数与结果。`@source` 指向外部源码时，跳转可能停在 Lua 声明。

### 标准库类型对照

仅修改注解中指向旧标准库声明的名称。不要批量替换运行时代码的全局变量、模块名或项目自有类型。下表用于定位对应声明，部分字段、继承关系和参数范围也有变化。

| V3 注解名 | V4 注解名 |
| --- | --- |
| `_G` | `Lua.Global` |
| `stringlib` | `Lua.StringLib` |
| `tablelib` | `Lua.TableLib` |
| `mathlib` | `Lua.MathLib` |
| `coroutinelib` | `Lua.CoroutineLib` |
| `debuglib` | `Lua.DebugLib` |
| `iolib` | `Lua.IoLib` |
| `oslib` | `Lua.OsLib` |
| `packagelib` | `Lua.PackageLib` |
| `utf8lib` | `Lua.Utf8Lib` |
| `bit32lib` | `Lua.Bit32Lib` |
| `bitlib` | `Lua.BitLib` |
| `type` | `Lua.Type` |
| `metatable` | `Lua.Metatable` |
| `loadmode` | `Lua.LoadMode` |
| `debuginfo` | `Lua.DebugInfo` |
| `hookmask` | `Lua.HookMask` |
| `infowhat` | `Lua.InfoWhat` |
| `file*` | `Lua.File` |
| `filetype` | `Lua.FileType` |
| `openmode` | `Lua.OpenMode` |
| `popenmode` | `Lua.PopenMode` |
| `readmode` | `Lua.ReadMode` |
| `seekwhence` | `Lua.SeekWhence` |
| `vbuf` | `Lua.VBuf` |
| `osdate` | `Lua.OsDate` |
| `osdateparam` | `Lua.OsDateParam` |
| `localecategory` | `Lua.LocaleCategory` |
| `exitcode` | `Lua.ExitCode` |
| `jitlib` | `Lua.JitLib` |
| `jit.funcinfo.c` | `Lua.JitCFuncInfo` |
| `jit.funcinfo.lua` | `Lua.JitLuaFuncInfo` |
| `jit.snap` | `Lua.JitSnap` |
| `jit.traceinfo` | `Lua.JitTraceInfo` |
| `Proto` | `Lua.JitProto` |
| `Trace` | `Lua.JitTrace` |
| `string.buffer` | `Lua.StringBuffer` |
| `string.buffer.data` | `Lua.StringBufferData` |
| `string.buffer.serialization.opts` | `Lua.StringBufferOptions` |
| `ffilib` | `Lua.FfiLib` |
| `ffi.ct*` | `Lua.FfiType` |
| `ffi.ctype*` | `Lua.FfiCType` |
| `ffi.cdecl*` | `Lua.FfiCDecl` |
| `ffi.cdata*` | `Lua.FfiCData` |
| `ffi.cb*` | `Lua.FfiCallback` |
| `ffi.namespace*` | `Lua.FfiNamespace` |
| `ffi.VLA*` | `Lua.FfiVLA` |
| `ffi.VLS*` | `Lua.FfiVLS` |

基础类型由引擎直接提供，`string`、`table`、`integer` 等沿用原名。字符串仍可使用 `Lua.StringLib` 提供的方法。`Partial`、`Required`、`Readonly`、`Pick`、`Omit` 单独加载。检查项目是否已声明同名类型。完整定义见[标准库模板](../meta/template)、[全局工具](../meta/template/tools.lua)和[`Lua.` 前缀工具](../meta/template/tools-lua.lua)。

## 诊断

语法错误使用 `syntax-` 前缀，例如 `syntax-expected-end`。旧码没有兼容映射。无参数抑制不隐藏编译期错误。需要抑制时使用当前的具体 ID。

`redundant-return` 已移除。删除对应的配置或抑制项，避免触发 `unknown-diag-code`。检查多余返回**值**的 `redundant-return-value` 仍保留，现名为 `type-redundant-return-value`。

### 排查工作区诊断卡住

在 LuaLS 输出里找到 `Log path`，重启前保留该主日志和同目录下的 `<主日志名>.watch`。如有 `.1` 后缀的上一卷也一并保留。先在看护日志里找 `NO PROGRESS`，对照时间、线程编号、文件和 `stage`，再看主日志中最近的 `LuaLS Status`。正在等待的文件可能和后台实际检查的文件不同。日志可能包含本机路径，分享前请检查。

默认每个工作区实例的主日志最多保留两卷各 8 MiB，看护日志最多保留两卷各 2 MiB。指定日志文件或把日志级别调至 `warn` 及以上会关闭独立看护。

## 普通诊断 ID 对照

配置和源码抑制注解兼容以下旧 ID。新配置、LSP 结果和检查报告使用新 ID。`code-after-break` 已合入 `unreachable-code`，统计时应合并。按组配置见[诊断设置](configuration.md#诊断)。

**从 V4 预览版升级**时，请把配置、源码抑制和 CI 筛选中的内置注解诊断前缀从 `doc-` 改为 `cats-`。例如把 `doc-undefined-name` 改为 `cats-undefined-name`，把 `doc-*` 改为 `cats-*`。下表中的 V3 原名仍可用于配置和抑制，包括 `doc-field-no-class`。自定义诊断无需改名。

| 旧 ID | 新 ID |
| --- | --- |
| `assign-type-mismatch` | `type-assign-mismatch` |
| `param-type-mismatch` | `type-param-mismatch` |
| `return-type-mismatch` | `type-return-mismatch` |
| `cast-type-mismatch` | `type-cast-mismatch` |
| `cast-local-type` | `type-cast-local` |
| `undefined-field` | `type-undefined-field` |
| `need-check-nil` | `type-need-check-nil` |
| `inject-field` | `type-inject-field` |
| `missing-fields` | `type-missing-fields` |
| `missing-return-value` | `type-missing-return-value` |
| `redundant-return-value` | `type-redundant-return-value` |
| `duplicate-doc-param` | `cats-duplicate-param` |
| `duplicate-doc-field` | `cats-duplicate-field` |
| `duplicate-doc-alias` | `cats-duplicate-alias` |
| `undefined-doc-name` | `cats-undefined-name` |
| `undefined-doc-class` | `cats-undefined-class` |
| `undefined-doc-param` | `cats-undefined-param` |
| `doc-field-no-class` | `cats-field-no-class` |
| `circle-doc-class` | `cats-circle-class` |
| `incomplete-signature-doc` | `cats-incomplete-signature` |
| `missing-global-doc` | `cats-missing-global` |
| `unknown-cast-variable` | `cats-unknown-cast-variable` |
| `unknown-operator` | `cats-unknown-operator` |
| `invalid-format` | `type-invalid-format` |
| `missing-local-export-doc` | `cats-missing-local-export` |
| `no-unknown` | `cannot-infer-type` |
| `code-after-break` | `unreachable-code` |

[服务端兼容映射](../script/config/compatibility.lua)

## 插件和第三方库

V4 暂不执行 V3 Plugin 和 Addon 中的 `plugin.lua`。旧信任设置不再生效。旧插件改写的是语言服务分析的文档内容，磁盘文件不变。`OnSetText`、`OnTransformAst`、`ResolveRequire` 等钩子均不可用。

- 第三方 API 可以用 `@meta` 声明，目录通过 `workspace.library` 加载。发布包不再包含 `meta/3rd`。将 `${3rd}` 换成实际路径，或配置 [`${addons}`](configuration.md#addon)。
- 按参数计算类型、定制模块跳转等需求参见[元编程](metaprogramming.md)。元编程在受限环境中运行，无法直接替换文档或改写 AST。
- 需要现有机制无法表达的行为时，请[提交最小示例](https://github.com/LuaLS/lua-language-server/issues/new)，说明原插件提供的行为和预期结果。

## 命令行与集成

以下命令在项目根目录运行。假设 `luals` 已加入搜索路径。也可将其换成解压后的可执行文件路径。

```sh
luals --version
luals --check=. --check-level=Warning --check-format=json --check-out-path=check-v4.json
luals --doc=. --doc-out-path=docs-v4
```

- `--check` 检查工作区和共享源码。JSON 按文件 URI 分组，位置使用 UTF-16。退出码 `0` 表示没有达到所选级别的诊断，`1` 表示有诊断，`2` 表示参数、项目或报告错误。
- 选项统一采用横线。`--configpath`、`--checklevel`、`--check_format` 等旧写法仍可使用。`--check_worker` 和 `--thread_id`（包括横线写法 `--check-worker` 和 `--thread-id`） 已移除。`--num-threads` 设置解析线程数。
- `--doc` 将已保存的声明导出到 `doc.json` 和 `doc.md`。检查下游使用的字段和链接。`--doc-update` 可从 `doc.json` 读取项目路径。`--visualize` 输出 Graphviz DOT，新语法树的节点和标签不同。
- 服务端不再接收 `lua.exportDocument`、`lua.reloadFFIMeta` 两条命令。V4 扩展使用 CLI 导出文档。LSP 默认使用 stdio。`--socket=<port>` 与 V3 一样连接编辑器的本机 TCP 端口。早期 V4 预览中使用本地套接字的客户端请改用 [`--listen-local=<id>`](cli.md#lsp-连接)。
- 自行打包时，在安装根目录包含 `VERSION`，并核对 `--version` 和 LSP 的 `serverInfo.version`。

V3 的 `LLS_*` 环境变量不再读取。改为显式传参。`LLS_FORCE_ACCEPT_WORKSPACE` 和 `--force-accept-workspace` 不再控制是否接受工作区，没有对应选项。

| V3 环境变量 | V4 启动参数 |
| --- | --- |
| `LLS_CHECK_LEVEL` | `--check-level` |
| `LLS_CHECK_PATH` | `--check` |
| `LLS_CONFIG_PATH` | `--config-path` |
| `LLS_DOC_OUT_PATH` | `--doc-out-path` |
| `LLS_DOC_PATH` | `--doc` |
| `LLS_LOCALE` | `--locale` |
| `LLS_LOG_LEVEL` | `--log-level` |
| `LLS_LOG_PATH` | `--log-path` |
| `LLS_META_PATH` | `--meta-path` |

## 预览版限制

| 范围 | 影响和处理方式 |
| --- | --- |
| 悬浮 | `hover.expandAlias` 仅兼容读取，不再生效。别名展开和预览上限见[悬浮设置](configuration.md#悬浮补全和提示) |
| 补全 | `completion.autoRequire` 暂未生效 |
| 排除规则 | 排除项目文件请用 `workspace.ignoreDir`，不要依赖编辑器的 `files.exclude` |
| 其他检查 | `spell-check`、`name-style-check`、`codestyle-check` 尚未执行。`spell.dict`、`nameStyle.config` 不会恢复它们。依赖这些检查的 CI 应保留原检查步骤 |
| 类型推断 | [有明确签名的回调和重写方法](type-system.md#形参推断)可以推断形参。重载无法确定或缺少泛型实参时仍可能得到 `any`，可显式标注 |
| 扩展 | 扩展临时启用的 Addon 在刷新后可能失效。可用 [`luals addon install`](cli.md#管理声明包) 将选择保存到项目，也可以手填声明目录。重载 FFI 入口仍在，但服务端不支持该命令 |
| 本地化 | 当前提供英语和简体中文。日语、繁体中文、拉美西班牙语和巴西葡萄牙语尚未迁移 |
