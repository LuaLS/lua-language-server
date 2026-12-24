# LuaLS V4 配置指南

[迁移手册](README.md) · [类型系统](type-system.md) · [元编程](metaprogramming.md) · [English](configuration.en.md)

## 从一份目录配置开始

在编辑器打开的项目根目录创建 `.luarc.json`。需要注释时使用 `.luarc.jsonc`。同一目录两者都存在时优先读前者。下例使用 Lua 5.4，将外部声明作为依赖加载，只在生成目录里关闭未使用局部变量的提示。

```json
{
  "runtime.version": "Lua 5.4",
  "workspace.library": ["./vendor/api"],
  "[./generated]": {
    "diagnostics.disable": ["unused-local"]
  }
}
```

VS Code 设置使用 `Lua.runtime.version` 等全名，作用于整个窗口。目录配置可以省略 `Lua.` 前缀。建议把项目需要的设置随项目提交，把个人偏好留给编辑器。

## 服务端和客户端一起开发

虚拟工作区将编辑器打开的一个根目录拆成多个独立分析的项目。假设目录含有 `server`、`client`、`shared` 和 `assets`。希望前两者各有独立的全局变量、标准库和类型，同时都能看到业务公共代码。

```json
{
  "workspace.folders": ["./server", "./client"],
  "workspace.shared": ["./shared"],
  "runtime.version": "Lua 5.4",
  "[./server]": {
    "runtime.version": "Lua 5.5"
  }
}
```

- `workspace.folders` 只写在最外层根配置。列出项目后，没有额外的根项目接收 `assets`。清单里有嵌套目录时，父项目自动排除独立子项目。
- `workspace.shared` 挂载要随各项目一起分析的源码。`shared` 在两个项目中分别求值，使用对应项目的 Lua 版本。对外部 API 声明或依赖库使用 `workspace.library`。
- 本例中 `server` 使用 Lua 5.5，`client` 继承 Lua 5.4。普通子目录或文件规则不能单独更改 Lua 版本。可以在 `server/.luarc.json` 中继续调整本项目的其他设置。
- 库和共享源码的挂载列表可以写在最外层根或项目根的普通配置中。相对路径从声明该项的配置文件所在目录起算。继承到子项目后，路径的基准保持不变。

### 目录用途

| 目录 | 适用场景 | 分析方式 |
| --- | --- | --- |
| `workspace.folders` | 同一仓库里的独立项目 | 每个项目独立维护全局名、类型和运行时设置 |
| `workspace.shared` | 多个项目共同开发的源码 | 各项目按自身配置分析，命令行检查包含共享文件 |
| `workspace.library` | 依赖库、SDK、声明文件 | 向项目提供定义和类型，命令行检查不把它当作项目源码 |
| `workspace.dofileRoots` | 按文件名加载脚本 | 按列表顺序搜索，最后回退到当前项目根目录 |

外部库继承挂载它的项目根配置。库内可以用自己的目录配置调整允许的项。加载配置时不会继续向库根之外的磁盘父目录查找。库内配置不能改变项目挂载列表。被忽略的文件在编辑器中打开时单独分析。若希望项目中的其他文件使用其声明，请调整排除规则。

**验证拆分结果**　在 `server` 中定义一个仅服务端使用的全局名。在 `client` 中查看补全，确认没有这个名字。在两个项目中分别跳转到 `shared` 中的同一项定义。若它依赖某个标准库成员，再核对两个项目各自的 Lua 版本。

### 文件搜索目录

在项目根目录或上层工作区的配置文件里设置 `workspace.dofileRoots`。每个相对目录都以声明它的配置文件为准。项目以外的搜索目录会作为库加载。

```json
{
  "workspace.dofileRoots": ["./scripts", "../sdk"]
}
```

对 `config/game.lua`，LuaLS 依次检查 `scripts/config/game.lua`、`../sdk/config/game.lua` 和当前项目的 `config/game.lua`。拆分工作区后，最后一步只查调用方的项目。补全保留首个匹配项，悬浮和跳转按顺序列出匹配文件。

此配置用于 `dofile`、`loadfile` 和[按文件路径加载的自定义函数](type-system.md#按文件路径加载)。它不会修改 Lua 进程的工作目录。`require` 继续按 `runtime.path` 查找模块。

### 库路径

目录配置中的相对路径以声明它的文件所在目录为基准。例如 `project` 和 `sdk` 并列存放，在 `project/.luarc.json` 中这样写。

```json
{
  "workspace.library": ["../sdk"]
}
```

服务端不会在库路径中展开 V3 的 `${workspaceFolder}`、`${workspaceFolder:name}`、`${env:NAME}`、`$NAME` 或 `~`。机器相关的目录可先由启动脚本或编辑器解析为绝对路径。`${addons}` 是专用前缀，解析顺序见 [Addon](#addon)。没有根目录时，服务端不会从本机 VS Code 安装位置猜测 Addon 目录。

## Lua 版本和标准库

在项目根目录指定 Lua 版本。默认使用 Lua 5.5。可以按库或单个函数调整内置声明。

```json
{
  "runtime.version": "Lua 5.4",
  "runtime.builtin": {
    "debug": "disable",
    "os.execute": "disable",
    "os.exit": "deprecated"
  }
}
```

这个项目的内置声明不再提供 `debug` 和 `os.execute`。`os.exit` 保留签名和说明，启用弃用诊断时将在使用处提示。项目仍能提供自己的同名声明。公共工具类型单独加载。以上配置只影响分析，不会限制 Lua 运行时的权限。

### LuaJIT 扩展语法

部分 LuaJIT 分支提供额外语法。如果项目使用了这些扩展，在项目根目录的 `.luarc.json` 中这样写。总开关默认关闭，仅在版本为 `LuaJIT` 时生效。此设置只改变 LuaLS 对源码的分析。

```json
{
  "runtime.version": "LuaJIT",
  "runtime.enableLuaJITExtensions": true
}
```

```lua
const limit = 1_000
local getLimit = obj -> obj?.limit ?? limit
```

只用少数语法时，保持总开关关闭，按需设置 `"runtime.nonstandardSymbol": ["??", "number_underscore"]`。其他 Lua 版本也能这样配置。打开总开关会启用以下各组语法，同时保留单独配置的项目。

- 安全访问和调用使用 `?.`（包含 `?.:`）、`?.[` 和 `?.(`。
- `??` 只在左值为 nil 时取右值。三元表达式用 `ternary` 开启。逻辑运算别名有 `!`、`!=`、`&&` 和 `||`。
- `~>>` 表示算术右移。复合赋值包括 `+=`、`-=`、`*=`、`/=`、`//=`、`%=`、`^=`、`&=`、`|=`、`<<=`、`>>=`、`~>>=`、`..=` 和 `~=`。表达式里的 `~=` 仍表示不等。
- `const`、`continue`、`->` 和 `number_underscore` 分别启用常量声明、跳过当前循环轮次、短函数和数字分隔符。

不带点号的 `?[`、`?(` 和 `?:` 需要单独配置。总开关也不会启用额外的注释语法或反引号字符串。

**语法冲突**　同时启用相互冲突的语法时，行为未定义。这也包括总开关与 `runtime.nonstandardSymbol` 分别启用了冲突语法的情况。遇到冲突时，关闭总开关，按需单独启用。

## 配置顺序

1. 从外到内合并普通目录配置。标量取后值，映射逐键合并，数组按下节合并。映射中的 `null` 可撤销继承项。
2. 应用命中目标的路径规则。**外层文件中的规则优先于内层文件中的规则**。同一份配置内依次应用宽目录、窄目录、精确文件。JSON 键的书写顺序无关。
3. 如果目录配置和路径规则都没设置某一项，LuaLS 依次查找 `--config-path` 指定的 JSON 或 JSONC 文件、客户端设置和内置默认值。找到该项就使用整个值。

例如，编辑器设置了 `runtime.path` 和 `runtime.version`，项目只设置了 `"runtime.path": ["script/?.lua"]`。此时只搜索 `script/?.lua`，Lua 版本仍取自编辑器。项目设置了 `diagnostics.severity` 时，编辑器里同一映射中的其他诊断等级也不会自动补进来。

例如，根配置的 `[./server]` 能覆盖 `server/.luarc.json` 里的普通设置。若要区分单文件，可写 `[./server/legacy.lua]`，其中只放允许按文件改变的选项，例如 `diagnostics.enable`。

## 数组继承

这里的上层只包括之前已生效的目录配置和路径规则。`...` 无法引入启动配置或客户端的列表。需要跨目录共享的条目可以放在共同的父目录配置里。

假设父目录的 `diagnostics.disable` 为 `["unused-local", "unused-function"]`。

| 下层填写的数组 | 生效的禁用列表 |
| --- | --- |
| `[]` | `unused-local`、`unused-function` |
| `["unused-label"]` | `unused-local`、`unused-function`、`unused-label` |
| `["- unused-local"]` | `unused-function` |
| `["unused-label", "..."]` | `unused-label`、`unused-local`、`unused-function` |
| `["- ...", "unused-label"]` | 只有 `unused-label` |
| `["- ..."]` | 空列表 |

`...` 指定继承的位置，`- ...` 屏蔽上层。`+ ` 和 `- ` 后面要有一个空格，分别添加和移除一项。`+ ...` 会添加字面量 `...`。重复项只保留第一次添加的位置。

## 悬浮、补全和提示

- `hover.enable` 控制悬浮开关。`hover.viewString` 控制转义字符串的解码预览，`hover.viewStringMax` 按 UTF-8 字节数限制预览长度。`hover.viewNumber` 控制数字预览。
- `hover.previewFields` 默认预览 20 个字段。设为 `0` 关闭字段预览，设为 `-1` 显示全部字段。
- `hover.maxTypes` 兼容旧名 `hover.enumsLimit`，默认预览联合类型中的 10 个非 `nil` 成员。`nil` 始终保留，不占名额。设为 `-1` 显示全部成员。

悬浮会提示剩余字段或类型的数量。支持详情级别的客户端可逐级展开和收起。透明别名自动展开，普通别名保留名称，展开时在原类型行下方追加底层类型。`hover.expandAlias` 仅兼容读取，不再生效。

`completion.showParams` 控制补全标签是否显示参数。同一函数的重载如果标签和插入内容相同，列表只显示一项。仅事件名不同的重载仍会在输入事件参数时提供各个事件名。隐藏参数时，同名的普通函数候选会合并，插入内容不同的调用片段仍按 `completion.callSnippet` 保留。`completion.displayContext` 指定要追加到补全文档的函数源码行数，默认 `0` 关闭。meta 声明不显示源码。`completion.autoRequire` 暂未生效。

`completion.showWord` 默认为 `Fallback`。普通代码中没有语义候选时，才会根据输入的前缀补全单词。`Enable` 与 `Fallback` 相同，`Disable` 关闭单词补全。`completion.workspaceWord` 默认为 `true`，允许从同一作用域的其他文件取词。设为 `false` 时只使用当前文件。

`language.completeAnnotation` 默认关闭。开启后，在 VS Code 中按回车会续写当前 Lua 注解或文档注释的前缀。这个开关不影响注解候选列表。

`codeLens.enable` 和 `hint.enable` 默认开启。行内提示还可以分别调整以下两项。

- `hint.arrayIndex` 默认 `Auto`，有四个以上隐式元素或混有显式键时显示下标。`Enable` 也显示短数组的下标，`Disable` 关闭。显式键不参与编号。
- `hint.semicolon` 默认 `SameLine`，只提示同一行相邻语句之间缺少的分号。`All` 也提示行末和块末，`Disable` 关闭。

## 诊断

`diagnostics.unusedLocalExclude` 按变量名匹配 glob 模式。例如，`_*` 可让 `unused-local` 忽略以下划线开头的变量名。

```json
{
  "diagnostics.severity": {
    "type-param-mismatch": "Warning"
  },
  "[./vendor]": {
    "diagnostics.disable": ["unused-*"]
  }
}
```

默认启用的内置警告也检查未打开的工作区源码。要让某条规则只检查打开的文件，在 `diagnostics.neededFileStatus` 中将它设为 `Opened`。设为 `None` 可关闭该规则。单独调整严重程度不会改变检查范围。

`doc-missing-local-export`、`doc-missing-global` 和 `doc-incomplete-signature` 默认关闭。旧配置中的 `diagnostics.groupFileStatus` 如果将 `luadoc` 设为 `Any`，会启用这三项检查。可以在同一层的 `diagnostics.neededFileStatus` 中将不需要的检查设为 `None!`，用末尾的 `!` 覆盖旧分组。

`diagnostics.severity` 和 `diagnostics.neededFileStatus` 可以逐个 ID 覆盖。`diagnostics.disable` 和源码抑制注解支持 `*`。普通的无参数抑制不会隐藏编译期错误。确实需要抑制某个语法错误时，写出带 `syntax-` 前缀的 ID。旧名见[迁移表](README.md#普通诊断-id-对照)。

语法诊断中，只有导致 Lua 代码无法编译的问题才是 `Error`。注解写错会报告 `Warning`，诊断 ID 仍以 `syntax-` 开头。

同一层中，精确 ID 优先于通配符。需要启用或禁用单行检查时，可以将抑制注解放到目标行之前。

```lua
---@diagnostic disable-next-line: unused-local
local placeholder = 1
```

## Addon

**已经有声明文件时**，把含有声明的实际目录加入项目配置即可。下面的做法也适用于没有 Addon 管理器的编辑器和 CI。

```json
{
  "workspace.library": ["./vendor/love2d/library"],
  "runtime.libraryVersions": { "love": "11.4" }
}
```

**由编辑器管理安装目录时**，可以把绝对路径留在本机，在项目中只提交相对名称。

```json
{
  "workspace.library": ["${addons}/love2d/library"]
}
```

服务端按下列顺序查找 `${addons}` 的根目录。

1. 客户端初始化时提供的 `initializationOptions.addonsPath`。
2. 启动配置或客户端设置中的 `Lua.addonRepositoryPath`。项目的 `.luarc.json` 不能指定这个根。
3. 客户端提供的 `initializationOptions.storagePath` 下的 `addonManager/addons`。

以上都没有时，该占位路径会被跳过。占位符应放在库路径开头，后缀不能包含父目录段。若第一次加载时目录尚不存在，安装完成后重载项目，再从代码跳转到库声明核对路径。

`runtime.libraryVersions` 只参与版本检查，不会下载库或启用 Addon。服务端不按关键词扫描候选包，也不执行旧插件。Addon 附带的项目设置需要由编辑器或项目配置显式应用。

预览版中，客户端刷新设置可能撤销临时启用的 Addon。需要持久使用时，将声明目录写入项目配置。V3 的 `plugin.lua` 不会运行。迁移办法见[插件和第三方库](README.md#插件和第三方库)。

## 生成设置和 Schema

在空目录执行 `luals --build-config`，输出在 `tmp/config/`。其中 `luarc.schema.json` 和 `luarc.zh-cn.schema.json` 可用于校验目录配置。更新现有扩展清单前请阅读[工具说明](../../tools/README.md)。Schema 为兼容旧项目会接受部分已经停用的设置，具体变化见[迁移表](README.md)。

设置页和目录配置补全只推荐当前可用的选项。旧项目里的 `type.checkTableShape`、`runtime.meta`、`runtime.plugin`、`runtime.pluginArgs`、`workspace.checkThirdParty`、`workspace.userThirdParty` 和 `docScriptPath` 仍可读取，Schema 会标明已废弃。`completion.autoRequire`、`spell.dict` 和 `nameStyle.config` 在预览版中暂不生效，保留这些设置不会启用相关功能。
