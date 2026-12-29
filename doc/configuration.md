# LuaLS V4 配置指南

[迁移手册](README.md) · [类型系统](type-system.md) · [元编程](metaprogramming.md) · [English](configuration.en.md) · [配置项速查](#配置项速查)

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

### 可选链的短路条件

`runtime.optionalChainMode` 默认是 `"nil"`。在 FiveM 等遇到 `false` 也会停止的环境中，可以这样配置：

```json
{
  "runtime.nonstandardSymbol": ["?.", "?[", "?:", "?("],
  "runtime.optionalChainMode": "falsy"
}
```

模式只决定短路条件。需要的语法仍须单独启用。如果已有扩展符号列表，请把需要的符号追加进去。短路时跳过同一链的剩余操作，保留触发短路的原值。括号会结束这条链。`??` 仍然只在左值为 `nil` 时取右值。

**语法冲突**　同时启用相互冲突的语法时，行为未定义。这也包括总开关与 `runtime.nonstandardSymbol` 分别启用了冲突语法的情况。遇到冲突时，关闭总开关，按需单独启用。

### 按字段名解包表

在 `runtime.nonstandardSymbol` 中加入 `"in"` 可以启用 FiveM 风格的表解包。默认关闭，LuaJIT 扩展总开关不包含此项。普通 `for` 循环无需额外配置。

```lua
local name, score in player
name, score in getPlayer()
```

第一行声明两个局部变量，分别读取 `player` 的 `name` 和 `score` 字段。第二行更新已有变量，调用一次 `getPlayer`，只从它的第一个返回值读取字段。右侧可以是名字、字段、调用或括号表达式。表构造式需要加括号。

右侧写好后，在左侧输入名字即可补全还未取用的字段。在解包处跳转可查看来源字段，在后续读取处跳转可查看局部声明。若要使用不同的变量名，请改为显式字段赋值。仅重命名解包变量会改变读取的键，编辑器会拒绝这种改名。

## 文件的初始环境

有些宿主会给特定脚本传入独立的环境表。把环境类型声明放在项目或已加载的库中，确保目标文件可以看到这个类型。

```lua
---@class Sandbox
---@field publish fun(name: string)
```

在项目的 `.luarc.json` 中按路径指定环境。下例匹配项目根目录和任意子目录中的 `manifest.lua`，并让一个例外文件使用共享全局环境。

```json
{
  "[**/manifest.lua]": { "runtime.environment": "Sandbox" },
  "[tools/manifest.lua]": { "runtime.environment": "" }
}
```

匹配的文件可以直接补全和调用 `publish`。裸名按初始 `_ENV` 的字段解析，未声明的名字不会自动从共享全局环境补入。源码里的局部声明和环境重绑仍按词法作用域生效。配置只影响分析，运行时环境由宿主提供。

路径规则从配置所在目录匹配。`*` 和 `?` 在同一层内分别匹配任意长度和单个字符，`**/` 可以跨零层或多层目录。

## 配置顺序

1. 从外到内合并普通目录配置。标量取后值，映射逐键合并，数组按下节合并。映射中的 `null` 可撤销继承项。
2. 应用命中目标的路径规则。**外层文件中的规则优先于内层文件中的规则**。同一份配置内依次应用通配规则、宽目录、窄目录、精确文件。JSON 键的书写顺序无关。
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

`codeLens.enable` 和 `hint.enable` 默认开启。可以分别调整以下行内提示。

- `hint.paramName` 默认 `Literal`，只在数字、字符串、布尔值、`nil` 和表字面量前显示参数名。`All` 也提示变量、字段和调用等实参，但省略与形参同名的变量。`Disable` 关闭参数名提示。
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

批量匹配 LuaCats 注解诊断请用 `cats-*`。V3 的 `luadoc` 分组仍按原成员生效。

`cats-missing-local-export`、`cats-missing-global` 和 `cats-incomplete-signature` 默认关闭。旧配置中的 `diagnostics.groupFileStatus` 如果将 `luadoc` 设为 `Any`，会启用这三项检查。可以在同一层的 `diagnostics.neededFileStatus` 中将不需要的检查设为 `None!`，用末尾的 `!` 覆盖旧分组。

`diagnostics.severity` 和 `diagnostics.neededFileStatus` 可以逐个 ID 覆盖。`diagnostics.disable` 和源码抑制注解支持 `*`。普通的无参数抑制不会隐藏编译期错误。确实需要抑制某个语法错误时，写出带 `syntax-` 前缀的 ID。旧名见[迁移表](README.md#普通诊断-id-对照)。

语法诊断中，只有导致 Lua 代码无法编译的问题才是 `Error`。注解写错会报告 `Warning`，诊断 ID 仍以 `syntax-` 开头。

同一层中，精确 ID 优先于通配符。需要启用或禁用单行检查时，可以将抑制注解放到目标行之前。

```lua
---@diagnostic disable-next-line: unused-local
local placeholder = 1
```

## 命名库和类型来源

已有的 `workspace.library` 路径数组可以继续使用。需要按库选择类型来源时，在项目的 `.luarc.json` 或 `.luarc.jsonc` 中给目录取名。VS Code 设置页上的 `Lua.workspace.library` 和 `Lua.workspace.imports` 都使用字符串数组。

```json
{
  "workspace.library": {
    "Base": "./libs/base",
    "Game": { "path": "./libs/game", "imports": ["Base"] }
  },
  "workspace.imports": ["Game"]
}
```

- 项目通过 `workspace.imports` 自动获得 Game 的公开类型名。Game 通过自己条目里的 `imports` 获得 Base 的公开类型名。
- 项目调用 Game 的函数时，返回的 Base 对象仍有成员补全。要在项目注解中直接写 Base 的类型名，可以把 Base 加入项目列表，或在需要的文件里[显式导入](type-system.md#导入类型)。
- 每个列表独立生效。省略列表或使用 `["*"]` 时沿用原有的跨目录可见性。使用 `[]` 时只自动保留自身和已启用的内置类型。Base 使用路径简写，等同于省略自己的列表。

项目统一配置各库的直接来源。库之间可以互相引用，依赖不会逐层传递。库内的配置不会为项目增删依赖。上述设置只影响类型名的查找，加载文件的范围仍由挂载配置决定。

## Addon

使用 [`luals addon`](cli.md#管理声明包) 可以只把包名和选项提交到项目。下面的项目使用本机共享的 `bee`，直接引用团队管理的 TeamSDK，并启用该包声明的 `globals` 选项。

```json
{
  "workspace.addons": ["bee", "TeamSDK"],
  "workspace.addonOptions": {
    "TeamSDK": { "path": "../TeamSDK", "features": { "globals": true } }
  }
}
```

`workspace.addons` 只列显式启用的包。直接依赖自动加载，也可以单独设置选项。仅出现在 `workspace.addonOptions` 中的包不会自动启用。路径相对于声明它的配置文件，指向含 `config.json` 的包根。用户维护的目录不会被自动更新或删除。

项目显式配置优先于声明包的设置。手工填写的选项无效时，LuaLS 提示具体选项并单独回退到包默认值。重置子项目从根继承的选项时，命令会写入 `null`，使该项恢复包默认值。旧的手动库路径仍可独立使用。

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

`runtime.libraryVersions` 只参与版本检查，不会下载库或启用 Addon。服务端不按关键词扫描候选包，也不执行旧插件。通过 `workspace.addons` 启用的包会提供清单中的分析设置。只手工挂载库目录时，仍需自行配置这些设置。

预览版中，客户端刷新设置可能撤销临时启用的 Addon。需要持久使用时，将声明目录写入项目配置。V3 的 `plugin.lua` 不会运行。迁移办法见[插件和第三方库](README.md#插件和第三方库)。

## 生成设置和 Schema

在空目录执行 `luals --build-config`，输出在 `tmp/config/`。其中 `luarc.schema.json` 和 `luarc.zh-cn.schema.json` 可用于校验目录配置。更新现有扩展清单前请阅读[工具说明](../tools/README.md)。Schema 为兼容旧项目会接受部分已经停用的设置，具体变化见[迁移表](README.md)。

设置页和目录配置补全只推荐当前可用的选项。旧项目里的 `type.checkTableShape`、`runtime.meta`、`runtime.plugin`、`runtime.pluginArgs`、`workspace.checkThirdParty`、`workspace.userThirdParty` 和 `docScriptPath` 仍可读取，Schema 会标明已废弃。`completion.autoRequire`、`spell.dict` 和 `nameStyle.config` 在预览版中暂不生效，保留这些设置不会启用相关功能。

## 配置项速查

[运行时](#运行时) · [工作区](#工作区) · [诊断与类型检查](#诊断与类型检查) · [补全与签名](#补全与签名) · [悬浮与行内提示](#悬浮与行内提示) · [成员可见性与格式化](#成员可见性与格式化) · [编辑器与扩展](#编辑器与扩展) · [旧设置与待恢复功能](#旧设置与待恢复功能)

下表列出[目录配置 Schema](#生成设置和-schema) 中的全部设置，使用 `.luarc.json` 的短键名。VS Code 设置页只提供其中一部分，键名加 `Lua.` 前缀，例如 `Lua.hint.paramName`。先查项目是否覆盖了默认值，再按[配置顺序](#配置顺序)检查编辑器和目录规则。`[]` 和 `{}` 分别表示空数组和空对象，`""` 表示空字符串。枚举值区分大小写。

### 运行时

`runtime.version`、`runtime.builtin` 和 `runtime.libraryVersions` 按工作区生效，普通子目录或单个文件不能另行设置。

| 键名 | 类型或可选值 | 默认值 | 用途 |
| --- | --- | --- | --- |
| `runtime.builtin` | 对象 | 各库 `default` | 按库或函数指定 `default`、`enable`、`disable` 或 `deprecated`。 |
| `runtime.enableLuaJITExtensions` | 布尔值 | `false` | 当 `runtime.version` 为 `LuaJIT` 时启用扩展语法。也可用 `runtime.nonstandardSymbol` 逐项开启，避免组合相互冲突的语法。 |
| `runtime.fileEncoding` | `utf8`、`ansi`、`utf16le`、`utf16be` | `utf8` | 读取磁盘上 Lua 文件时使用的编码。 |
| `runtime.libraryVersions` | 对象 | `{}` | 当前工作区使用的库版本。将库名映射到以点分隔的版本字符串，例如 `11.4`。未配置的库不进行版本检查。 |
| `runtime.environment` | 字符串 | `""` | 初始 `_ENV` 的类型名。留空使用共享全局环境。 |
| `runtime.optionalChainMode` | 字符串 | `"nil"` | `"nil"` 仅在遇到 `nil` 时短路，`"falsy"` 还会在遇到 `false` 时短路。 |
| `runtime.nonstandardSymbol` | 数组 | `[]` | 启用指定的扩展语法。不要组合互相冲突的语法。 |
| `runtime.path` | 数组 | `["?.lua", "?/init.lua"]` | 按顺序查找模块。`?` 代表模块路径。 |
| `runtime.pathStrict` | 布尔值 | `false` | 只在 `runtime.path` 指定的位置查找模块。关闭后还会搜索子目录。 |
| `runtime.unicodeName` | 布尔值 | `false` | 允许标识符包含 Unicode 字符。 |
| `runtime.version` | `Lua 5.1`、`Lua 5.2`、`Lua 5.3`、`Lua 5.4`、`Lua 5.5`、`LuaJIT` | `Lua 5.5` | 项目工作区使用的 Lua 版本。 |

### 工作区

`workspace.shared`、`workspace.library` 和 `workspace.dofileRoots` 写在最外层根或项目根的普通配置中。相对路径从声明它的配置文件所在目录算起。

| 键名 | 类型或可选值 | 默认值 | 用途 |
| --- | --- | --- | --- |
| `workspace.addons` | 字符串数组 | `[]` | 当前项目显式启用的[声明包](#addon)。 |
| `workspace.addonOptions` | 对象 | `{}` | 按包设置自管目录 `path` 和项目选项 `features`。 |
| `workspace.dofileRoots` | 数组 | `[]` | 依次搜索 `dofile` 和 `loadfile` 的文件，最后搜索项目根。 |
| `workspace.folders` | 数组 | `[]` | 仅最外层根配置可用。非空时只为列出的相对目录创建工作区。 |
| `workspace.ignoreDir` | 数组 | `[".vscode"]` | 扫描时忽略的文件和目录，使用 `.gitignore` 语法。 |
| `workspace.ignoreSubmodules` | 布尔值 | `true` | 扫描时跳过 Git 子模块。 |
| `workspace.imports` | 字符串数组 | `["*"]` | 项目自动导入的公开类型来自哪些[命名库](#命名库和类型来源)。 |
| `workspace.library` | 数组或对象 | `[]` | 外部依赖库目录。相对路径以声明该项的配置文件所在目录为基准。对象形式可以给库命名并指定来源。 |
| `workspace.maxPreload` | 整数 | `5000` | 预加载文件数上限。 |
| `workspace.preloadFileSize` | 整数 | `500` | 预加载单个文件的大小上限，单位为 KB。 |
| `workspace.shared` | 数组 | `[]` | 多个项目共享的源码目录。各项目在自己的上下文中分析这些文件。 |
| `workspace.useGitIgnore` | 布尔值 | `true` | 扫描工作区时遵循 `.gitignore`。 |

### 诊断与类型检查

| 键名 | 类型或可选值 | 默认值 | 用途 |
| --- | --- | --- | --- |
| `diagnostics.disable` | 数组 | `[]` | 要禁用的诊断代码。 |
| `diagnostics.enable` | 布尔值 | `true` | 启用诊断。 |
| `diagnostics.enableScheme` | 数组 | `["file"]` | 允许进行诊断的 URI 协议。 |
| `diagnostics.globals` | 数组 | `[]` | 运行环境提供的全局变量名。 |
| `diagnostics.globalsRegex` | 数组 | `[]` | 用 Lua 字符串模式匹配已定义的全局变量名。 |
| `diagnostics.ignoredFiles` | `Enable`、`Opened`、`Disable` | `Opened` | 被忽略文件的诊断范围。 |
| `diagnostics.libraryFiles` | `Enable`、`Opened`、`Disable` | `Opened` | 库文件的诊断范围。 |
| `diagnostics.neededFileStatus` | 对象 | `{}` | 按诊断 ID 或通配符设置 `Any`、`Opened` 或 `None`。 |
| `diagnostics.severity` | 对象 | `{}` | 按诊断 ID 或通配符设置 `Error`、`Warning`、`Information` 或 `Hint`。 |
| `diagnostics.unusedLocalExclude` | 数组 | `[]` | 不检查是否使用的局部变量名。 |
| `diagnostics.workspaceDelay` | 整数 | `3000` | 工作区诊断的延迟毫秒数。负值关闭自动工作区诊断。 |
| `diagnostics.workspaceEvent` | `OnChange`、`OnSave`、`None` | `OnSave` | 触发工作区诊断的时机。 |
| `diagnostics.workspaceRate` | 整数 | `100` | 按全速诊断的百分比调整文件之间的等待时间。 |
| `type.castNumberToInteger` | 布尔值 | `true` | 允许将数值赋给整数类型。 |
| `type.strictClassCheck` | 布尔值 | `false` | 开启后普通类要求本类或子类身份，保留构造和工厂返回的例外。 |
| `type.weakNilCheck` | 布尔值 | `false` | 放宽对可能为空的值的检查。 |
| `type.weakUnionCheck` | 布尔值 | `false` | 放宽联合类型的兼容性检查。 |

### 补全与签名

调用片段和关键字片段使用相同的三个值。`Disable` 仅提供纯文本，`Both` 同时提供纯文本和片段，`Replace` 仅提供片段。

| 键名 | 类型或可选值 | 默认值 | 用途 |
| --- | --- | --- | --- |
| `completion.callSnippet` | `Disable`、`Both`、`Replace` | `Disable` | 插入函数调用时提供的候选形式。 |
| `completion.displayContext` | 整数 | `0` | 补全详情中预览的函数源码行数。`0` 关闭预览。 |
| `completion.enable` | 布尔值 | `true` | 启用代码补全。 |
| `completion.keywordSnippet` | `Disable`、`Both`、`Replace` | `Replace` | 插入关键字时提供的候选形式。 |
| `completion.postfix` | 字符串 | `@` | 后缀补全的触发字符。 |
| `completion.requireSeparator` | 字符串 | `.` | 模块名各段之间的分隔符。 |
| `completion.showParams` | 布尔值 | `true` | 补全函数时显示参数名。 |
| `completion.showWord` | `Enable`、`Fallback`、`Disable` | `Fallback` | 没有语义候选时补全单词。当前 `Enable` 与 `Fallback` 相同。 |
| `completion.workspaceWord` | 布尔值 | `true` | 补全时包含工作区其他文件中的单词。 |
| `signatureHelp.enable` | 布尔值 | `true` | 输入实参时显示函数签名。 |

### 悬浮与行内提示

| 键名 | 类型或可选值 | 默认值 | 用途 |
| --- | --- | --- | --- |
| `hint.arrayIndex` | `Enable`、`Auto`、`Disable` | `Auto` | 在表构造器中显示隐式数组下标。 |
| `hint.await` | 布尔值 | `true` | 标出异步函数调用。 |
| `hint.awaitPropagate` | 布尔值 | `false` | 向调用者传播异步调用提示。 |
| `hint.enable` | 布尔值 | `true` | 启用行内提示。 |
| `hint.paramName` | `All`、`Literal`、`Disable` | `Literal` | 显示实参对应的形参名。`Literal` 仅提示字面量。 |
| `hint.paramType` | 布尔值 | `true` | 显示推断出的参数类型。 |
| `hint.semicolon` | `All`、`SameLine`、`Disable` | `SameLine` | 在语句间显示虚拟分号。 |
| `hint.setType` | 布尔值 | `false` | 在局部变量声明处显示推断出的类型。 |
| `hover.enable` | 布尔值 | `true` | 启用悬浮提示。 |
| `hover.maxTypes` | 整数 | `10` | 预览的联合类型成员上限，`nil` 不计数。`-1` 显示全部。 |
| `hover.previewFields` | 整数 | `20` | 悬浮提示中最多预览的字段数。设为 `0` 关闭预览，设为 `-1` 显示全部。 |
| `hover.viewNumber` | 布尔值 | `true` | 在悬浮提示中显示十六进制、科学计数法等数值对应的十进制值。 |
| `hover.viewString` | 布尔值 | `true` | 在悬浮提示中预览解码转义序列后的字符串。 |
| `hover.viewStringMax` | 整数 | `1000` | 字符串预览的最大长度，按 UTF-8 字节数计算。 |

### 成员可见性与格式化

| 键名 | 类型或可选值 | 默认值 | 用途 |
| --- | --- | --- | --- |
| `doc.packageName` | 数组 | `[]` | 仅文件内可见成员的字段名模式。 |
| `doc.privateName` | 数组 | `[]` | 私有成员的字段名模式。 |
| `doc.protectedName` | 数组 | `[]` | 受保护成员的字段名模式。 |
| `doc.regengine` | `glob`、`lua` | `glob` | 匹配字段名的模式语法。 |
| `format.defaultConfig` | 对象 | `{}` | 默认格式化选项。 |
| `format.enable` | 布尔值 | `true` | 启用代码格式化。 |
| `typeFormat.config` | 对象 | 见表下 | 输入时自动补全 `end`、表分隔符及格式化当前行，详见表下说明。 |

`typeFormat.config` 默认将 `auto_complete_end`、`auto_complete_table_sep` 和 `format_line` 都设为字符串 `"true"`。

### 编辑器与扩展

| 键名 | 类型或可选值 | 默认值 | 用途 |
| --- | --- | --- | --- |
| `addonManager.enable` | 布尔值 | `true` | 启用扩展库管理器。 |
| `addonManager.repositoryBranch` | 字符串 | `""` | 扩展库管理器使用的 Git 分支。 |
| `addonManager.repositoryPath` | 字符串 | `""` | 扩展库管理器使用的仓库。 |
| `addonRepositoryPath` | 字符串 | `""` | 扩展库仓库路径。 |
| `codeLens.enable` | 布尔值 | `true` | 启用 CodeLens。 |
| `codeLens.metaprogram` | 布尔值 | `true` | 在 CodeLens 中显示元编程的执行次数、CPU 耗时和真实时间。 |
| `language.completeAnnotation` | 布尔值 | `false` | 在 Lua 注解或文档注释中按回车时，自动续写当前行的前缀。 |
| `language.fixIndent` | 布尔值 | `true` | 输入时调整缩进。 |
| `misc.executablePath` | 字符串 | `""` | 语言服务可执行文件路径。 |
| `misc.parameters` | 数组 | `[]` | 客户端启动语言服务时传入的命令行参数。 |
| `semantic.annotation` | 布尔值 | `true` | 高亮注解。 |
| `semantic.enable` | 布尔值 | `true` | 启用语义高亮。 |
| `semantic.keyword` | 布尔值 | `false` | 使用语义标记高亮关键字。 |
| `semantic.variable` | 布尔值 | `true` | 按语义高亮变量。 |
| `window.progressBar` | 布尔值 | `true` | 显示语言服务的任务进度。 |
| `window.statusBar` | 布尔值 | `true` | 在状态栏显示语言服务状态。 |

### 旧设置与待恢复功能

V4 仍读取下表中的诊断分组设置和 `hover.enumsLimit`。其他键用于兼容旧配置，具体行为见各项说明。表中默认值来自兼容 Schema，`—` 表示没有声明默认值。即使默认值为 `true`，标为未恢复的功能也不会启用。

| 键名 | 类型或可选值 | 默认值 | 用途 |
| --- | --- | --- | --- |
| `completion.autoRequire` | 布尔值 | `true` | （尚未恢复）暂不自动导入。输入 `require` 后仍可补全模块路径。 |
| `diagnostics.groupFileStatus` | 对象 | `{}` | 仍支持按组设置检查范围。新项目用 `diagnostics.neededFileStatus`。 |
| `diagnostics.groupSeverity` | 对象 | `{}` | 仍支持按组设置等级。新项目用 `diagnostics.severity`。 |
| `docScriptPath` | 字符串 | `""` | （废弃）V4 不再执行文档脚本。可用 `--doc` 导出 `doc.json` 后自行处理。 |
| `hover.enumsLimit` | 整数 | `10` | （废弃）仍按 `hover.maxTypes` 读取。新配置请使用 `hover.maxTypes`。 |
| `hover.expandAlias` | 布尔值 | `true` | （废弃）悬浮提示中的别名可以按需展开，此开关不再生效。 |
| `nameStyle.config` | 对象 | `{}` | （尚未恢复）暂不检查命名风格，保留的规则不会生效。 |
| `runtime.meta` | 字符串 | `${version} ${language} ${encoding}` | （废弃）V4 自动命名标准库子目录。可用 `--meta-path` 指定生成根目录。 |
| `runtime.plugin` | 字符串或数组 | — | （废弃）V4 不再加载插件。 |
| `runtime.pluginArgs` | 数组或对象 | — | （废弃）V4 不再加载插件，忽略此参数。 |
| `spell.dict` | 数组 | `[]` | （尚未恢复）暂不检查拼写，保留的词典不会生效。 |
| `type.checkTableShape` | 布尔值 | `false` | （废弃）需要按字段匹配时，请使用记录类型或带 `shape` 标记的类。 |
| `type.inferParamType` | 布尔值 | `false` | （废弃）V4 自动推断参数类型，此开关不再生效。 |
| `type.inferTableSize` | 整数 | `10` | （废弃）V4 自动管理表类型的推断预算，忽略此项。 |
| `type.maxUnionVariants` | 整数 | `0` | （废弃）V4 自动管理联合类型的推断预算，忽略此项。 |
| `workspace.checkThirdParty` | 字符串或布尔值 | — | （废弃）V4 不再自动检测第三方库。请通过 `workspace.library` 添加库目录。 |
| `workspace.userThirdParty` | 数组 | `[]` | （废弃）V4 不再扫描第三方配置目录。请通过 `workspace.library` 添加库目录。 |
