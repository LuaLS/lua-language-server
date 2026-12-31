# 从 LuaLS V3 迁移到 V4

[文档目录](README.md) · [English](migration.en.md) · [配置与虚拟工作区](configuration.md) · [类型系统](types/README.md) · [命令行](cli.md)

## V4 改了什么

下面列出从 LuaLS 3.19.4 升级到 V4 预览版时，可能影响现有项目的变化。

| 涉及的功能 | V4 的变化 |
| --- | --- |
| 服务端名称 | [可执行文件](#切换服务端)从 `lua-language-server` 改名为 `luals` |
| Lua 版本 | 默认按 [Lua 5.5](#指定项目的-lua-版本) 分析代码 |
| 库路径 | [相对路径](#更新库路径)从配置文件所在目录算起 |
| 多个目录里的 `.luarc.json` | [子目录默认继承上层配置](#子目录如何继承配置)，数组里的新条目会追加到末尾 |
| [自动检测第三方库](#自动检测第三方库) | V4 暂不自动识别第三方库，可以手动启用项目用到的声明包 |
| [插件](#迁移插件) | V4 不执行 `plugin.lua`，部分功能可以用注解或元编程实现 |
| `type.checkTableShape` | 普通表默认按字段匹配类，严格检查改用 [`type.strictClassCheck`](#类和普通表) |
| `@module`、`runtime.special` | 用 [`Lua.Module`](#模块和跳转) 标注模块，给[自定义加载函数](#迁移特殊函数)直接加注解 |
| `file*`、`stringlib` 等标准库类型名 | 改成 [`Lua.File`、`Lua.StringLib`](#标准库类型对照) 等带 `Lua.` 前缀的名字 |
| 诊断 ID | 部分[诊断改了名字](#普通诊断-id-对照)，比如 `param-type-mismatch` 改成了 `type-param-mismatch` |
| 启动脚本里的 `LLS_*` 环境变量 | 改用[命令行参数](#环境变量对照) |

[配置项变更](#配置变更) · [标准库类型对照](#标准库类型对照) · [诊断 ID 对照](#普通诊断-id-对照) · [预览版限制](#预览版限制)

## 咒语

想让 AI 帮你迁移项目，可以把下面这句话发给它。具体步骤见 [AI 迁移指南](migration-ai.md)。

```text
请帮我把当前项目从 LuaLS V3 迁到 V4，按 https://github.com/LuaLS/lua-language-server/blob/main/doc/migration-ai.md 操作，先备份配置，改完告诉我哪些诊断有变化。有问题请问我。
```

## 启动与工作区

### 切换服务端

如果你用的是自带 LuaLS 的 VS Code 扩展，检查一下 `Lua.misc.executablePath`。清空这个设置就可以使用扩展自带的版本。

V4 的可执行文件改名为 `luals`。如果你单独安装了服务端，记得更新编辑器或启动脚本里的路径。

| 系统 | V3 | V4 |
| --- | --- | --- |
| Windows | `bin/lua-language-server.exe` | `bin/luals.exe` |
| Linux 和 macOS | `bin/lua-language-server` | `bin/luals` |

```sh
luals --version  # 查看这条命令调用的服务端版本
luals status     # 查看支持会话查询的编辑器窗口及其服务端版本
```

### 指定项目的 Lua 版本

V4 默认使用 Lua 5.5。如果项目用的是 Lua 5.4，可以在项目根目录的 `.luarc.json` 里指定版本。

```json
{
  "runtime.version": "Lua 5.4"
}
```

VS Code 的 `Lua.*` 设置对整个窗口生效。不同项目的设置可以分别写在各自的配置文件里。如果同一个仓库里的服务端和客户端使用不同的 Lua 版本，可以把它们设为[独立项目](configuration.md#服务端和客户端一起开发)。

### 更新库路径

`workspace.library` 支持 `${workspaceFolder}` 和相对路径。比如，配置文件放在工作区根目录时，`${workspaceFolder}/libs` 也可以写成 `./libs`。

```json
{
  "workspace.library": ["./libs"]
}
```

`${workspaceFolder:name}`、`${env:NAME}`、`$NAME` 和 `~` 的用法见[库路径](configuration.md#库路径)。`${addons}` 的用法见[声明包配置](configuration.md#addon)。

💡 多个项目共同开发的源码放进 `workspace.shared`，第三方库和声明文件放进 `workspace.library`。两者都能提供类型和补全。共享源码也会参与项目的命令行检查。

## 配置变更

下表使用 `.luarc.json` 里的配置名。在 VS Code 设置里查找时，加上 `Lua.` 前缀。

### 子目录如何继承配置

子目录默认继承父目录的设置。数组会追加并去重。比如，父目录关闭了 `unused-local` 和 `unused-function`，子目录想重新启用 `unused-local`，可以这样写。

```jsonc
{
  "diagnostics.disable": ["- unused-local"] // 只保留 unused-function
}
```

💡 空数组 `[]` 会保留上层的条目。想清空继承的列表，用 `["- ..."]`。详见[数组继承](configuration.md#数组继承)和[配置顺序](configuration.md#配置顺序)。

### 已移除的配置项

| V3 配置 | 迁移方式 |
| --- | --- |
| `runtime.special` | 给自定义函数加注解，见[迁移特殊函数](#迁移特殊函数) |
| `completion.requireFunction` | 使用自己的加载函数时，直接写函数名，给参数加上[模块名补全](types/module.md#补全模块名) |
| `completion.maxSuggestCount` | 可以删掉，V4 由补全引擎控制候选数量 |

### 仍可读取的旧配置

| V3 配置 | 迁移方式 |
| --- | --- |
| `diagnostics.groupSeverity`、`diagnostics.groupFileStatus` | 改用 `diagnostics.severity` 和 `diagnostics.neededFileStatus`，按[诊断名或通配符](configuration.md#诊断)设置 |
| `type.inferParamType` | LuaLS 会自动[推断形参类型](types/function.md#形参推断)，也可以用 `@param` 指定 |
| `type.maxUnionVariants`、`type.inferTableSize` | 可以删掉，V4 自动管理推断上限 |
| `type.checkTableShape` | 见[类和普通表](#类和普通表)，需要检查类名和继承关系时开启 `type.strictClassCheck` |
| `hover.enumsLimit` | 改用 `hover.maxTypes` |
| `runtime.plugin`、`runtime.pluginArgs` | 见[迁移插件](#迁移插件) |
| `workspace.checkThirdParty`、`workspace.userThirdParty` | 用 [`luals addon install`](#自动检测第三方库) 启用声明包，或直接配置 `workspace.library` |
| `addonRepositoryPath` | 在编辑器或启动配置里指定[声明包根目录](configuration.md#addon) |
| `runtime.meta` | 用 `--meta-path` 指定生成标准库声明的根目录，LuaLS 自动生成子目录名 |
| `docScriptPath` | 在 `--doc` 执行完后，用自己的脚本处理导出的文件 |

原有的 `runtime.enableLuaJITExtensions` 和 `workspace.dofileRoots` 可以继续使用。具体用法见 [LuaJIT 扩展语法](configuration.md#luajit-扩展语法)和[文件搜索目录](configuration.md#文件搜索目录)。

## 自动检测第三方库

V3 可以根据文件名或代码里的关键词识别第三方库，再按 `workspace.checkThirdParty` 的设置询问你是否加载声明，或直接加载。

V4 目前需要手动启用声明包。比如，项目用到了 `bee`，可以在 VS Code 中右键点击 Lua 文件，打开声明包管理器，搜索 `bee` 并在当前项目中启用它。

也可以在项目根目录运行下面的命令。

```sh
luals addon install bee  # 在当前项目里启用 bee 的声明包
```

如果以前用 `workspace.userThirdParty` 指定本地声明包目录，用 `--from` 指向具体的包。比如，`TeamSDK` 里有 `config.json` 和 `library/`。

```sh
luals addon install TeamSDK --from ../TeamSDK
```

💡 [安装声明包](cli.md#管理声明包)后，把项目配置提交到版本库。队友和 CI 运行 `luals addon install` 就可以补齐缺少的包。

如果项目直接引用了 V3 自带的 `meta/3rd`，把 `${3rd}` 开头的路径改成[实际的声明目录](#更新库路径)，也可以使用 [`${addons}`](configuration.md#addon)。

## 迁移插件

V4 预览版不执行 V3 的 `plugin.lua`。可以根据原插件的用途选择迁移方式。

| 原插件的用途 | V4 的写法 |
| --- | --- |
| 给第三方 API 提供类型和补全 | 用 [`@meta`](types/module.md#模块声明) 写声明文件 |
| 让 LuaLS 识别自定义模块加载函数 | [给加载函数加注解](#迁移特殊函数) |
| 根据参数计算类型，自定义补全、悬浮、跳转或诊断 | [元编程](types/metaprogramming.md) |

如果插件依赖 `OnSetText` 或 `OnTransformAst` 改写源码或语法树，目前还没有对应的接口。欢迎[提交最小示例](https://github.com/LuaLS/lua-language-server/issues/new)，说明原插件做了什么，以及你希望 LuaLS 如何理解这段代码。

## 类型和声明

### 类和普通表

V4 默认允许已有的普通表按字段匹配类。如果希望调用者传入指定类或它的子类，可以开启[严格检查](types/class.md#严格检查strictclasscheck)。

```json
{
  "type.strictClassCheck": true
}
```

如果你只关心对象有哪些字段，可以给类加上 [`shape`](types/class.md#按字段匹配shape)，让它像普通表一样按字段匹配。

```lua
---@class (shape) HasId
---@field id integer
```

### 模块和跳转

V3 用 `@module` 指定变量来自哪个模块。V4 可以用 [`Lua.Module`](types/module.md#获取模块的返回类型) 直接取得模块的返回类型。

```lua
-- V3
---@module 'app.clock'
local clock

-- V4
---@type Lua.Module<'app.clock'>
local clock
```

如果模块有单独的声明文件，检查一下 [`@meta` 指定的模块名](types/module.md#模块声明)。同名的声明文件优先于按路径找到的源码文件。

### 迁移特殊函数

如果以前用 `runtime.special` 把 `import` 配成 `require`，现在可以直接[给加载函数加注解](types/module.md#给自己的加载函数加注解)。

如果 `import` 的功能和 `require` 一模一样，可以直接用[见证类型](types/README.md#见证类型)复用它的签名。

```lua
---@type $require
local import
```

也可以用泛型把模块名和返回类型关联起来。

```lua
---@generic T: Lua.ModName
---@param name T
---@return Lua.Module<T>
local function import(name) end

local clock = import('app.clock')  -- 输入模块名时可以补全
```

其他特殊函数可以参考[标准库声明](../meta/template/basic.lua)。

| 行为 | 参考声明 |
| --- | --- |
| 正常返回后收窄某个参数 | `assert` 的 `@narrow` |
| 按参数指定的键写入字段 | `rawset` 的 `@writes` |
| 向列表插入元素 | [`table.insert`](../meta/template/table.lua) 的 `@writes` |
| 读取原始字段或提供后备字段 | `rawget`、`setmetatable` 以及[工具类型](../meta/template/tools-lua.lua) |
| 把参数传入回调并保留多个结果 | `pcall`、`xpcall` 的泛型参数包和返回签名 |

### 标准库类型对照

V4 给标准库里的类型名加上了 `Lua.` 前缀。比如，原来写在注解里的 `file*` 现在叫 `Lua.File`。

```lua
---@param file Lua.File
local function readHeader(file) end
```

💡 只改引用标准库类型的注解。运行时的全局变量、模块名和项目自己声明的类型沿用原名。`string`、`table`、`integer` 等基础类型也沿用原名。

如果你已经使用过 V4 预览版，请按下表替换标准库类型名开头的缩写，其余部分保持不变。旧拼法没有兼容别名。

| 预览版前缀 | 当前前缀 | 示例 |
| --- | --- | --- |
| `Lua.Ffi` | `Lua.FFI` | `Lua.FFICDecl` |
| `Lua.Jit` | `Lua.JIT` | `Lua.JITTraceInfo` |
| `Lua.Utf8` | `Lua.UTF8` | `Lua.UTF8Results` |
| `Lua.Io` | `Lua.IO` | `Lua.IOLib` |
| `Lua.Os` | `Lua.OS` | `Lua.OSDateParam` |
| `Lua.Gc` | `Lua.GC` | `Lua.GCOptions` |

从 V3 升级时，按下面的完整名称替换。

| V3 注解名 | V4 注解名 |
| --- | --- |
| `_G` | `Lua.Global` |
| `stringlib` | `Lua.StringLib` |
| `tablelib` | `Lua.TableLib` |
| `mathlib` | `Lua.MathLib` |
| `coroutinelib` | `Lua.CoroutineLib` |
| `debuglib` | `Lua.DebugLib` |
| `iolib` | `Lua.IOLib` |
| `oslib` | `Lua.OSLib` |
| `packagelib` | `Lua.PackageLib` |
| `utf8lib` | `Lua.UTF8Lib` |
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
| `osdate` | `Lua.OSDate` |
| `osdateparam` | `Lua.OSDateParam` |
| `localecategory` | `Lua.LocaleCategory` |
| `exitcode` | `Lua.ExitCode` |
| `jitlib` | `Lua.JITLib` |
| `jit.funcinfo.c` | `Lua.JITCFuncInfo` |
| `jit.funcinfo.lua` | `Lua.JITLuaFuncInfo` |
| `jit.snap` | `Lua.JITSnap` |
| `jit.traceinfo` | `Lua.JITTraceInfo` |
| `Proto` | `Lua.JITProto` |
| `Trace` | `Lua.JITTrace` |
| `string.buffer` | `Lua.StringBuffer` |
| `string.buffer.data` | `Lua.StringBufferData` |
| `string.buffer.serialization.opts` | `Lua.StringBufferOptions` |
| `ffilib` | `Lua.FFILib` |
| `ffi.ct*` | `Lua.FFIType` |
| `ffi.ctype*` | `Lua.FFICType` |
| `ffi.cdecl*` | `Lua.FFICDecl` |
| `ffi.cdata*` | `Lua.FFICData` |
| `ffi.cb*` | `Lua.FFICallback` |
| `ffi.namespace*` | `Lua.FFINamespace` |
| `ffi.VLA*` | `Lua.FFIVLA` |
| `ffi.VLS*` | `Lua.FFIVLS` |

V4 还提供了 [`Partial`、`Required`、`Readonly`、`Pick` 和 `Omit`](../meta/template/tools.lua) 等工具类型。如果项目也声明了同名类型，可以先对照两边的定义。

## 诊断

V4 在检查报告里使用新的诊断名。比如，参数类型不匹配在 V3 里叫 `param-type-mismatch`，在 V4 里叫 `type-param-mismatch`。如果 CI 按诊断名筛选结果，记得按[对照表](#普通诊断-id-对照)更新筛选条件。

### 为什么升级后多了提示

| 遇到的情况 | 先检查什么 |
| --- | --- |
| 标准库里的类型找不到了 | 对照[标准库类型名](#标准库类型对照)，把旧名改成 V4 的写法 |
| 两个类的字段一样，传参时仍提示类型不匹配 | 检查继承关系和泛型参数。只关心字段时可以用 [`shape`](types/class.md#按字段匹配shape) |
| 能读取字段，写入时却有提示 | 查看字段的[可见性](types/class.md#可见性)、[只读标记](types/class.md#只读字段)和[写入类型](types/class.md#分别指定读写类型) |
| 同一次调用选中了不同的重载 | 检查传入的字面量和[重载签名](types/function.md#重载) |
| 提示某个 API 在当前版本不可用 | 核对 `runtime.version` 和[第三方库版本](types/module.md#给第三方库标明版本) |

### 更新诊断配置

普通诊断的旧名可以继续用在配置和 `@diagnostic` 里。新写的配置建议使用检查报告里的名字。比如，只想在打开的文件里检查参数类型，可以这样写。

```json
{
  "diagnostics.neededFileStatus": {
    "type-param-mismatch": "Opened"
  }
}
```

- 语法诊断使用 `syntax-` 前缀。需要忽略某条语法诊断时，写出完整的新 ID，比如 `syntax-expected-end`。
- `redundant-return` 已移除，可以从配置和注解里删掉。检查多余返回值的 `redundant-return-value` 仍然保留，新名为 `type-redundant-return-value`。
- `code-after-break` 已合并到 `unreachable-code`。统计诊断数量时，把 V3 的这两项加在一起比较。

## 普通诊断 ID 对照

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

更多用法见[诊断设置](configuration.md#诊断)。完整的兼容映射见[服务端源码](../script/config/compatibility.lua)。

## 命令行与集成

### 更新启动脚本

把启动脚本里的 `lua-language-server` 换成 `luals`。如果原来的启动配置是 Lua 脚本，把脚本返回的配置表保存为 JSON 或 JSONC，在编辑器的启动参数里加上 `--config-path settings.json`。依赖环境变量的值可以在启动前生成。

```sh
luals check . --check-out-path report.json     # 保存检查报告
luals --doc=. --doc-out-path=docs-v4           # 导出 doc.json 和 doc.md
```

V3 的 `--check` 写法仍然可用。旧参数 `--configpath`、`--checklevel` 和 `--check_format` 可以分别改成 `--config-path`、`--check-level` 和 `--check-format`。删除内部参数 `--check_worker` 和 `--thread_id`，用 `--num-threads` 设置解析线程数。

💡 CI 可以根据 [`check` 的退出码](cli.md#检查磁盘上的项目)判断检查结果。`0` 表示通过，`1` 表示有诊断达到指定级别，`2` 表示命令执行失败。

### 环境变量对照

V4 用启动参数代替 V3 的 `LLS_*` 环境变量。`LLS_FORCE_ACCEPT_WORKSPACE` 和 `--force-accept-workspace` 可以直接移除。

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

### 编辑器和工具集成

| V3 的用法 | V4 的用法 |
| --- | --- |
| 通过标准输入输出启动语言服务 | 编辑器继续通过管道启动 `luals`。在终端里直接运行会进入[交互模式](cli.md#交互模式) |
| 用 `--socket=<端口>` 连接编辑器 | 保留原参数，由编辑器先监听本机端口。其他方式见 [LSP 连接](cli.md#lsp-连接) |
| 用 `lua.exportDocument` 导出文档 | 改用 [`--doc` 和 `--doc-update`](cli.md#文档导出语法树与开发工具) |
| 用 `--visualize` 导出语法树 | 仍输出 Graphviz DOT，读取结果的工具需要适配新的节点和标签 |

## 预览版限制

| 功能 | 迁移建议 |
| --- | --- |
| 悬浮提示 | `hover.expandAlias` 已停用。别名可以按需展开，预览数量见[悬浮设置](configuration.md#悬浮补全和提示) |
| 自动导入 | `completion.autoRequire` 暂未生效，可以手动写 `require`，再用[模块名补全](types/module.md#补全模块名)选择模块 |
| 排除文件 | 用 `workspace.ignoreDir` 指定[扫描时忽略的文件和目录](configuration.md#工作区)，把需要排除的路径从 `files.exclude` 复制过来 |
| 拼写、命名和代码风格检查 | V4 暂未运行 `spell-check`、`name-style-check` 和 `codestyle-check`。如果 CI 依赖这些检查，保留原来的检查步骤 |
| 重载 FFI 声明 | 服务端暂不支持 `lua.reloadFFIMeta` |
| 界面语言 | 当前提供英文和简体中文 |
