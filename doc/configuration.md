# LuaLS V4 配置指南

[文档目录](README.md) · [迁移手册](migration.md) · [English](configuration.en.md) · [配置项速查](#配置项速查)

## 从一份目录配置开始

在项目根目录创建 `.luarc.json`。比如，项目用的是 Lua 5.4，只需要写上这一项。

```json
{
  "runtime.version": "Lua 5.4"
}
```

想在配置里写注释，可以把文件名改成 `.luarc.jsonc`。下面带注释的例子都用这种格式。

你也可以在子目录里放一份配置文件。它会继承上层目录的配置，你只需要写出想调整的部分。具体见[配置覆盖规则](#配置顺序)。

💡 项目配置可以和代码一起提交。像行内提示这样的个人偏好，可以留在本机。

- 使用 VS Code 时，在编辑器设置里给配置名加上 `Lua.` 前缀，比如 `Lua.hint.paramName`。
- 使用其他编辑器时，可以在 LuaLS 的启动参数里加上 `--config-path <本地配置文件路径>`，传入自己的 JSON 或 JSONC 配置文件。

| 想做什么 | 参考 |
| --- | --- |
| 指定 Lua 版本、调整标准库 | [Lua 版本和标准库](#lua-版本和标准库) · [扩展语法](#luajit-扩展语法) · [文件的初始环境](#文件的初始环境) |
| 让 LuaLS 找到项目里的代码 | [查找模块](#查找模块) · [文件搜索目录](#文件搜索目录) · [库路径](#库路径) |
| 在一个仓库里开发多个项目 | [服务端和客户端一起开发](#服务端和客户端一起开发) |
| 使用第三方库 | [命名库和类型来源](#命名库和类型来源) · [声明包](#addon) |
| 给不同目录或文件设置不同规则 | [按路径配置](#按路径配置) · [配置顺序](#配置顺序) · [数组继承](#数组继承) |
| 调整编辑器里的提示 | [诊断](#诊断) · [悬浮、补全和提示](#悬浮补全和提示) |

## Lua 版本和标准库

LuaLS 默认按 Lua 5.5 分析代码。用 `runtime.version` 选择项目使用的版本，用 `runtime.builtin` 调整标准库声明。

比如，游戏引擎只开放了部分标准库，还把 `os.exit` 标记为已弃用。

```jsonc
{
  "runtime.version": "Lua 5.4",
  "runtime.builtin": {
    "debug": "disable",      // 移除整个 debug 库的内置声明
    "os.execute": "disable", // 只移除 os.execute 的内置声明
    "os.exit": "deprecated"  // 保留函数签名，调用时提示已弃用
  }
}
```

⚠️ 这些设置只影响 LuaLS 如何分析代码。运行时能调用哪些函数，由你的程序决定。

### LuaJIT 扩展语法

如果你使用的 LuaJIT 支持扩展语法，可以用一个开关启用下表中的语法。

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

| 语法 | 对应的配置值 |
| --- | --- |
| 常量、跳过本轮循环、短函数、数字分隔符 | `const`、`continue`、`->`、`number_underscore` |
| 生成代码的行号指令（井号必须在行首） | `line_directive` |
| 可选链 | `?.`、`?.:`、`?.[`、`?.(` |
| 空值合并、三元表达式 | `??`、`ternary` |
| 逻辑运算和不等比较 | `!`、`!=`、`&&`、`\|\|` |
| 算术右移 | `~>>` |
| 复合赋值 | `+=`、`-=`、`*=`、`/=`、`//=`、`%=`、`^=`、`&=`、`\|=`、`<<=`、`>>=`、`~>>=`、`..=`、`~=` |

行号指令用于标注生成代码的来源。诊断和跳转仍使用编辑器里实际的文件和行号。内置格式化器暂时会跳过包含这类指令的文件。

```lua
# 123 "input.file"
local value = 1
```

只想启用其中几种语法，可以用 `runtime.nonstandardSymbol` 逐项开启。这个设置适用于所有 Lua 版本。

```json
{
  "runtime.nonstandardSymbol": ["??", "number_underscore"]
}
```

```lua
local limit = config.limit ?? 1_000  -- config.limit 为 nil 时使用 1000
```

💡 在 `runtime.nonstandardSymbol` 里，`?.` 用于访问字段，`?.:` 用于调用方法。两种写法都用时，需要同时填入这两项。开启 LuaJIT 扩展语法后，两项都会自动启用。

### 向下取整除法

Lua 5.3 及以上版本默认支持 `//` 整除。如果使用的 LuaJIT 或旧版 Lua 也支持这个运算符，请单独开启 `floor_division`。`runtime.enableLuaJITExtensions` 不会自动开启它。

```json
{
  "runtime.nonstandardSymbol": ["floor_division"]
}
```

```lua
local n = -7 // 2  -- -4
```

配置值 `"//"` 用于开启行注释。两项同时启用时，行注释优先，示例中的 `n` 会变成 `-7`。

### 可选链的短路条件

用 `runtime.nonstandardSymbol` 开启需要的可选链语法，再用 `runtime.optionalChainMode` 指定遇到什么值时停止访问。

```jsonc
{
  "runtime.nonstandardSymbol": ["?.", "?[", "?:", "?("],
  "runtime.optionalChainMode": "falsy" // 遇到 nil 或 false 都停下来
}
```

```lua
local player = false
local name = player?.name  --> false
```

💡 默认模式 `nil` 只在遇到 `nil` 时停下来。两种模式都会保留让访问停止的那个值。`??` 始终只在左边是 `nil` 时取右边的值。

### 按字段名解包表

在 `runtime.nonstandardSymbol` 中加入 `"in"`，就可以用变量名从表里取出同名字段。

```lua
local name, score in player  -- 相当于 local name, score = player.name, player.score
name, score in getPlayer()   -- 调用一次 getPlayer，用返回的表更新这两个变量
```

💡 先写好右边的表，再在左边输入变量名，LuaLS 会补全还没取出的字段。

## 文件的初始环境

如果程序给某些脚本提供了独立的环境表，可以用 `runtime.environment` 告诉 LuaLS，这些脚本里的全局变量来自哪张表。

比如，每个 `manifest.lua` 都可以直接调用 `publish`。先在项目里声明环境表的类型。

```lua
---@class Sandbox
---@field publish fun(name: string)
```

再用[路径规则](#按路径配置)指定哪些文件使用这个环境。

```jsonc
{
  "[**/manifest.lua]": { "runtime.environment": "Sandbox" },
  "[tools/manifest.lua]": { "runtime.environment": "" } // 这个文件使用项目的全局环境
}
```

```lua
-- game/manifest.lua
publish('game')  -- 输入 pub 时可以补全 publish
```

⚠️ 运行时的环境表需要由你的程序提供。

## 查找模块

LuaLS 按 `runtime.path` 里的顺序查找 `require` 加载的模块。默认使用 `?.lua` 和 `?/init.lua`，其中 `?` 代表模块路径。

比如，项目把模块都放在 `src` 目录里。

```json
{
  "runtime.path": ["src/?.lua", "src/?/init.lua"],
  "runtime.pathStrict": true
}
```

```lua
require('game.player')  -- 先找 src/game/player.lua，再找 src/game/player/init.lua
```

💡 `runtime.pathStrict` 默认关闭，LuaLS 还会在子目录里查找模块。开启后只按配置的路径查找。

### 文件搜索目录

用 `workspace.dofileRoots` 指定 `dofile`、`loadfile` 和[自定义加载函数](types/module.md#按文件路径加载)的搜索目录。

```json
{
  "workspace.dofileRoots": ["./scripts", "../sdk"]
}
```

```lua
dofile('config/game.lua')
-- 1. scripts/config/game.lua
-- 2. ../sdk/config/game.lua
-- 3. config/game.lua（当前项目根目录）
```

同名文件的补全只显示第一项，悬浮和跳转会按顺序列出所有匹配的文件。项目外的搜索目录会作为库加载。

### 库路径

把第三方库或声明文件所在的目录加到 `workspace.library`，就可以在项目里使用它提供的类型和补全。

比如，`project` 和 `sdk` 是同级目录，在 `project/.luarc.json` 中这样写。

```json
{
  "workspace.library": ["../sdk"]
}
```

💡 相对路径从写下这条配置的文件所在目录算起。子项目继承这条配置后，仍然指向同一个 `sdk` 目录。

团队成员把 SDK 安装在不同位置时，可以在各自的电脑上设置环境变量，在项目里共用同一份配置。

```json
{
  "workspace.library": ["${env:GAME_SDK}/lua", "${workspaceFolder}/shared"]
}
```

路径数组和命名库的 `path` 都支持以下写法。

| 写法 | 解析方式 |
| --- | --- |
| `${env:GAME_SDK}/lua` | 读取语言服务器进程的环境变量 `GAME_SDK` |
| `$GAME_SDK/lua` | 路径开头的环境变量简写 |
| `~/sdk` | 当前用户主目录里的 `sdk` |
| `${workspaceFolder}/shared` | 编辑器打开的工作区根目录里的 `shared` |
| `${workspaceFolder:Team SDK}/lua` | 多根工作区中名为 `Team SDK` 的文件夹里的 `lua`，支持编辑器中自定义的名称 |

例如打开 `game`，用 `workspace.folders` 划分出 `client` 和 `server`。在 `client/.luarc.json` 里，`./lib` 指向 `game/client/lib`，`${workspaceFolder}/lib` 指向 `game/lib`。

环境变量不存在、值为空，或指定的工作区名称不存在、重名时，LuaLS 会跳过这一项并在日志中记录警告。其余库继续加载。

## 服务端和客户端一起开发

用 `workspace.folders` 把一个工作区拆成多个独立的项目。这些项目各有自己的全局变量、类型和 Lua 版本。

比如，服务端用 Lua 5.5，客户端用 Lua 5.4，两边共用 `shared` 里的代码。

```text
game/
├── .luarc.json
├── server/
├── client/
└── shared/
```

在最外层的 `game/.luarc.json` 里写上这份配置。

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

在 `server` 中定义的全局变量只在服务端生效。两边都能补全 `shared` 里的函数，LuaLS 会分别按 Lua 5.5 和 Lua 5.4 分析这份代码。

### 目录用途

| 配置项 | 放什么 | LuaLS 如何处理 |
| --- | --- | --- |
| `workspace.folders` | 独立项目 | 只为列出的目录创建项目，嵌套的子项目单独分析 |
| `workspace.shared` | 共同开发的源码 | 跟随各项目一起分析，也参与命令行检查 |
| `workspace.library` | SDK、第三方库、声明文件 | 提供类型和定义，命令行检查时按外部库处理 |
| `workspace.dofileRoots` | 按文件路径加载的脚本 | 按顺序查找，最后查当前项目根目录 |

💡 `workspace.folders` 写在最外层的配置文件里。其他三项既可以写在这里供所有项目使用，也可以写在某个项目的根目录配置里。

## 命名库和类型来源

给库取个名字，就可以用 `workspace.imports` 指定项目自动导入哪些库的公开类型，也可以在单个文件里用 [`@import`](types/module.md#从命名库导入) 导入。

比如，项目使用 `Game`，而 `Game` 又用到了 `Base`。

```jsonc
{
  "workspace.library": {
    "Base": "./libs/base",
    "Game": {
      "path": "./libs/game",
      "imports": ["Base"] // Game 的注解里可以直接写 Base 的类型名
    }
  },
  "workspace.imports": ["Game"] // 项目的注解里可以直接写 Game 的类型名
}
```

如果 `Game` 的函数返回了一个 `Base` 里的对象，你仍然可以补全它的字段和方法。想在项目注解里直接写 `Base` 的类型名，可以把 `Base` 也加到 `workspace.imports` 里。

| 导入列表 | 可以直接使用的类型名 |
| --- | --- |
| 省略或 `["*"]` | 自身、内置类型和所有可见库的公开类型 |
| `["Game"]` | 自身、内置类型和 `Game` 的公开类型 |
| `[]` | 自身和内置类型 |

💡 在库的 `path` 旁边加上 `"ignoreDir": ["/test"]`，就可以只忽略这个库根目录下的 `test`。写成 `"test"` 则会忽略库内各层的同名目录。

忽略规则匹配实际文件名。空格和中文可以直接写，字面方括号要转义。例如，忽略名为 `[example]` 的目录，在 JSON 里写 `"workspace.ignoreDir": ["\\[example\\]/"]`，在 `.gitignore` 里写 `\[example\]/`。

## Addon

声明包（Addon）可以同时提供类型声明和配套的分析设置。用 [`luals addon`](cli.md#管理声明包) 安装声明包后，在 `workspace.addons` 里填入包名即可启用。

```json
{
  "workspace.addons": ["bee"]
}
```

### 指定声明包的位置和选项

比如，团队把 `TeamSDK` 放在项目旁边，并希望启用这个包提供的 `globals` 选项。

```jsonc
{
  "workspace.addons": ["TeamSDK"],
  "workspace.addonOptions": {
    "TeamSDK": {
      "path": "../TeamSDK", // 包含 config.json 的目录
      "features": { "globals": true }
    }
  }
}
```

LuaLS 会自动加载声明包的直接依赖。项目和声明包设置了同一项时，项目的设置优先。

### 直接使用声明文件

已有声明文件时，可以直接配置库路径。用 `runtime.libraryVersions` 告诉 LuaLS 你使用的库版本，方便检查 API 是否适用。

```json
{
  "workspace.library": ["./vendor/love2d/library"],
  "runtime.libraryVersions": { "love": "11.4" }
}
```

如果声明包由编辑器统一管理，可以用 `${addons}` 代替本机的安装目录。

```json
{
  "workspace.library": ["${addons}/love2d/library"]
}
```

LuaLS 按以下顺序查找 `${addons}`，找到后就使用该目录。

1. 客户端提供的 `initializationOptions.addonsPath`。
2. 启动配置或客户端设置里的 `Lua.addonRepositoryPath`。
3. 客户端提供的 `initializationOptions.storagePath` 下的 `addonManager/addons`。

## 按路径配置

把目录或文件名写在方括号里，就可以只对这个路径应用一组设置。路径从配置文件所在的目录算起。

比如，自动生成的代码里有很多未使用的局部变量，你可以只在 `generated` 目录里关闭这条检查。

```json
{
  "[./generated]": {
    "diagnostics.disable": ["unused-local"]
  }
}
```

| 路径规则 | 匹配范围 |
| --- | --- |
| `[./generated]` | `generated` 目录及其子目录 |
| `[./generated/data.lua]` | 只匹配这个文件 |
| `[*.lua]` | 当前目录里的 Lua 文件 |
| `[test?.lua]` | 当前目录里的 `test1.lua`、`testA.lua` 等 |
| `[**/manifest.lua]` | 当前目录及任意子目录里的 `manifest.lua` |

💡 `runtime.version` 按项目生效。想让两个目录使用不同的 Lua 版本，可以把它们设为[独立项目](#服务端和客户端一起开发)。

## 配置顺序

比如，项目根目录的 `.luarc.json` 启用了诊断，`generated/.luarc.json` 关闭了诊断。此时 `generated` 里的文件使用自己的设置。如果根目录还给 `[./generated]` 写了路径规则，路径规则优先。

| 优先级（从高到低） | 配置来源 |
| --- | --- |
| 1 | 匹配的路径规则，外层配置文件优先 |
| 2 | 普通目录配置，离目标文件更近的优先 |
| 3 | 启动参数 `--config-path` 指定的 JSON 或 JSONC 文件 |
| 4 | 编辑器设置 |
| 5 | LuaLS 默认值 |

同一份配置里，精确文件优先于目录，子目录优先于父目录，通配规则排在最后。同一目录里有两份配置时，优先读取 `.luarc.json`。

目录之间合并配置时，对象按键合并，用 `null` 可以撤销继承的键。数组的合并方式见下节。

💡 启动配置和编辑器设置按整个配置项提供默认值。比如，项目写了 `runtime.path`，就使用项目里的路径列表。项目没写 `runtime.version`，仍然可以沿用编辑器设置的 Lua 版本。

## 数组继承

子目录默认会把新条目追加到父目录的数组后面。比如，父目录关闭了两条诊断。

```json
{
  "diagnostics.disable": ["unused-local", "unused-function"]
}
```

| 子目录里的 `diagnostics.disable` | 实际关闭的诊断 |
| --- | --- |
| `[]` | `unused-local`、`unused-function` |
| `["unused-label"]` | `unused-local`、`unused-function`、`unused-label` |
| `["- unused-local"]` | `unused-function` |
| `["unused-label", "..."]` | `unused-label`、`unused-local`、`unused-function` |
| `["- ...", "unused-label"]` | 只有 `unused-label` |
| `["- ..."]` | 空列表 |

用 `...` 指定上层条目的插入位置，用 `- ...` 清空继承的条目。移除单项时，记得在 `-` 后面加一个空格。重复的条目只保留第一次出现的位置。

## 诊断

### 调整诊断级别和检查范围

用 `diagnostics.severity` 设置诊断级别，用 `diagnostics.neededFileStatus` 决定检查哪些文件。

```jsonc
{
  "diagnostics.severity": {
    "type-param-mismatch": "Warning" // 参数类型不匹配时显示警告
  },
  "diagnostics.neededFileStatus": {
    "unused-local": "Opened" // 只检查已打开文件里的未使用局部变量
  }
}
```

检查范围可以选 `Any`（所有文件）、`Opened`（已打开的文件）或 `None`（关闭这条检查）。

### 检查函数文档

如果只想要求公开接口写完整的参数和返回值注解，可以在 `.luarc.json` 中启用这一项。

```json
{
  "diagnostics.neededFileStatus": {
    "cats-missing-public-signature": "Any"
  }
}
```

| 诊断 | 检查范围 |
| --- | --- |
| `cats-missing-public-signature` | 全局函数、全局表方法、模块第一个返回值公开的函数和直接成员 |
| `cats-missing-internal-signature` | 未导出的局部函数、内部表的具名函数，以及标有 `@private`、`@protected` 或 `@package` 的成员 |

两项默认关闭，可以分别启用。只写文字说明时，仍会提示缺少的 `@param` 和 `@return`。无需给 `self` 和 `_` 写参数注解。没有其他参数且不返回值的函数写一句说明即可。直接作为实参传入的匿名回调不在这两项的检查范围内。

如果只想检查已经开始写的签名，可以启用 `cats-incomplete-signature`。如果只需要确认导出函数有文档，可以启用 `cats-missing-local-export`。同一缺项只会提示一次。

### 忽略特定的诊断

```jsonc
{
  "diagnostics.unusedLocalExclude": ["_*"], // 忽略以下划线开头的未使用局部变量和局部函数
  "[./vendor]": {
    "diagnostics.disable": ["unused-*"] // 在 vendor 里关闭所有 unused- 开头的检查
  }
}
```

💡 用 `*` 可以一次匹配多条诊断，比如 `cats-*` 匹配 LuaCats 注解诊断。同一层配置里，完整的诊断名优先于通配符。旧版名称见[诊断 ID 对照](migration.md#普通诊断-id-对照)。

### 用注解控制诊断

用 `@diagnostic` 在代码里临时关闭某项检查。比如，只忽略下一行未使用的局部变量。

```lua
---@diagnostic disable-next-line: unused-local
local placeholder = 1
```

也可以写在行尾，或用 `disable` 和 `enable` 指定一段范围。

```lua
local a = 1 ---@diagnostic disable-line: unused-local

---@diagnostic disable: unused-local
local b = 2
local c = 3
---@diagnostic enable: unused-local
```

`disable` 和 `enable` 都从下一行开始生效。要同时指定多项诊断，用逗号隔开。

## 悬浮、补全和提示

### 悬浮时显示多少内容

比如，想预览更多表字段，同时展开联合类型的全部成员，可以这样设置。

```jsonc
{
  "hover.previewFields": 30, // 最多显示 30 个字段
  "hover.maxTypes": -1       // 显示全部类型
}
```

默认预览 20 个字段和 10 个联合类型成员。`nil` 始终显示，不占名额。两项都可以设为 `-1` 来显示全部内容。

### 补全列表

```jsonc
{
  "completion.showParams": false,  // 函数名后面省略参数
  "completion.displayContext": 3, // 在补全说明里显示 3 行函数源码
  "completion.workspaceWord": false // 单词补全只从当前文件取词
}
```

💡 LuaLS 默认在没有合适的补全项时提供单词补全。想关闭单词补全，可以把 `completion.showWord` 设为 `Disable`。

### 导入模块

在未定义的全局变量上使用快捷修复，可以按文件名或模块返回的类名导入模块。同名模块会分别列出路径，供你选择。

如果想直接从补全列表导入模块，打开 `completion.autoRequire`。只有选中标有模块来源的候选才会插入导入语句。比如，使用 `import` 加载模块的项目可以这样配置。

```json
{
  "completion.autoRequire": true,
  "completion.requireFunction": "import"
}
```

如果 `src/myclass.lua` 返回一个标为 `MyClass` 的局部类表，选中来自 `src.myclass` 的 `MyClass` 候选后，LuaLS 会插入以下语句。

```lua
local MyClass = import("src.myclass")
```

LuaLS 会沿用已有导入语句的引号和括号风格。加载函数设置只控制插入的代码。如果还需要推断自定义加载函数的返回类型，请[给加载函数添加注解](types/module.md#补全模块名)。

### 行内提示

用 `hint.enable` 控制所有行内提示，也可以单独调整某一种提示。

| 提示 | 默认效果 | 其他选项 |
| --- | --- | --- |
| `hint.maxTypeLength` | `-1` 不限长度 | 例如 `32` 将整条类型提示限制在 32 个 Unicode 字符内，超长时以省略号结尾。鼠标悬浮可查看完整类型。设为 0 到 2 时隐藏类型提示 |
| `hint.paramName` | `Literal` 在字面量前显示参数名 | `All` 也提示变量和表达式，省略与形参同名的变量 |
| `hint.arrayIndex` | `Auto` 在有至少 4 个隐式元素或混有显式键时显示下标 | `Enable` 也显示短数组的下标 |
| `hint.semicolon` | `SameLine` 提示同一行中相邻语句间的分号 | `All` 也提示行末和块末的分号 |

这三项都可以用 `Disable` 单独关闭。更多选项见[悬浮与行内提示](#悬浮与行内提示)。

💡 在 VS Code 里开启 `Lua.language.completeAnnotation`，在注解或文档注释里换行时，编辑器会自动补上注释前缀。

## 生成设置和 Schema

在空目录里运行下面的命令，LuaLS 会把设置和 Schema 写到 `tmp/config/`。

```sh
luals --build-config
```

用 `luarc.schema.json` 或中文版的 `luarc.zh-cn.schema.json` 校验目录配置。更新扩展清单的方法见[工具说明](../tools/README.md)，旧版配置的迁移方式见[配置变更](migration.md#配置变更)。

## 配置项速查

[运行时](#运行时) · [工作区](#工作区) · [诊断与类型检查](#诊断与类型检查) · [补全与签名](#补全与签名) · [悬浮与行内提示](#悬浮与行内提示) · [成员可见性与格式化](#成员可见性与格式化) · [编辑器与扩展](#编辑器与扩展) · [旧设置与待恢复功能](#旧设置与待恢复功能)

下表使用 `.luarc.json` 里的配置名。VS Code 设置页只提供其中一部分，搜索时加上 `Lua.` 前缀。`[]` 和 `{}` 分别表示空数组和空对象，`""` 表示空字符串。枚举值区分大小写。

💡 标有 **仅根目录** 的设置不支持普通子目录。你可以把它们写在工作区根目录，也可以写在 [`workspace.folders` 指定的子项目](#服务端和客户端一起开发)根目录。

### 运行时

💡 也可以在最外层配置里用[子项目的路径规则](#服务端和客户端一起开发)指定 Lua 版本、标准库和第三方库版本。

| 键名 | 类型或可选值 | 默认值 | 用途 |
| --- | --- | --- | --- |
| `runtime.builtin` | 对象 | 各库 `default` | **仅根目录**　按库或函数指定 `default`、`enable`、`disable` 或 `deprecated`。 |
| `runtime.enableLuaJITExtensions` | 布尔值 | `false` | 当 `runtime.version` 为 `LuaJIT` 时启用扩展语法。也可用 `runtime.nonstandardSymbol` 逐项开启，避免组合相互冲突的语法。 |
| `runtime.fileEncoding` | `utf8`、`ansi`、`utf16le`、`utf16be` | `utf8` | 读取磁盘上 Lua 文件时使用的编码。 |
| `runtime.libraryVersions` | 对象 | `{}` | **仅根目录**　当前工作区使用的库版本。将库名映射到以点分隔的版本字符串，例如 `11.4`。未配置的库不进行版本检查。 |
| `runtime.environment` | 字符串 | `""` | 初始 `_ENV` 的类型名。留空使用共享全局环境。 |
| `runtime.optionalChainMode` | 字符串 | `"nil"` | `"nil"` 仅在遇到 `nil` 时短路，`"falsy"` 还会在遇到 `false` 时短路。 |
| `runtime.nonstandardSymbol` | 数组 | `[]` | 启用指定的扩展语法。不要组合互相冲突的语法。 |
| `runtime.path` | 数组 | `["?.lua", "?/init.lua"]` | 按顺序查找模块。`?` 代表模块路径。 |
| `runtime.pathStrict` | 布尔值 | `false` | 只在 `runtime.path` 指定的位置查找模块。关闭后还会搜索子目录。 |
| `runtime.unicodeName` | 布尔值 | `false` | 允许标识符包含 Unicode 字符。 |
| `runtime.version` | `Lua 5.1`、`Lua 5.2`、`Lua 5.3`、`Lua 5.4`、`Lua 5.5`、`LuaJIT` | `Lua 5.5` | **仅根目录**　项目工作区使用的 Lua 版本。 |

### 工作区

下表中标有 **仅根目录** 的设置要直接写在配置文件里，不能放进路径规则。相对路径从配置文件所在目录算起。

| 键名 | 类型或可选值 | 默认值 | 用途 |
| --- | --- | --- | --- |
| `workspace.addons` | 字符串数组 | `[]` | **仅根目录**　当前项目显式启用的[声明包](#addon)。 |
| `workspace.addonOptions` | 对象 | `{}` | **仅根目录**　按包设置自管目录 `path` 和项目选项 `features`。 |
| `workspace.dofileRoots` | 数组 | `[]` | **仅根目录**　依次搜索 `dofile` 和 `loadfile` 的文件，最后搜索项目根。 |
| `workspace.folders` | 数组 | `[]` | **仅最外层根目录**　非空时只为列出的相对目录创建工作区。 |
| `workspace.ignoreDir` | 数组 | `[".vscode", "CVS"]` | 扫描时忽略的文件和目录，使用 `.gitignore` 语法。无论如何配置，LuaLS 扫描时都会跳过 `.git`、`.svn`、`.hg` 和 `.DS_Store`。 |
| `workspace.ignoreSubmodules` | 布尔值 | `true` | 扫描时跳过 Git 子模块。 |
| `workspace.imports` | 字符串数组 | `["*"]` | **仅根目录**　项目自动导入的公开类型来自哪些[命名库](#命名库和类型来源)。 |
| `workspace.library` | 数组或对象 | `[]` | **仅根目录**　外部依赖库目录。相对路径以声明该项的配置文件所在目录为基准。对象形式可以给库命名并指定来源。 |
| `workspace.maxPreload` | 整数 | `5000` | 预加载文件数上限。 |
| `workspace.preloadFileSize` | 整数 | `500` | 预加载单个文件的大小上限，单位为 KB。 |
| `workspace.shared` | 数组 | `[]` | **仅根目录**　多个项目共享的源码目录。各项目在自己的上下文中分析这些文件。 |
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
| `diagnostics.unusedLocalExclude` | 数组 | `[]` | 跳过未使用检查的局部变量和局部函数名。 |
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
| `completion.autoRequire` | 布尔值 | `false` | 在补全列表中提供模块导入候选。选中标有模块来源的候选时插入局部导入语句。 |
| `completion.callSnippet` | `Disable`、`Both`、`Replace` | `Disable` | 插入函数调用时提供的候选形式。 |
| `completion.displayContext` | 整数 | `0` | 补全详情中预览的函数源码行数。`0` 关闭预览。 |
| `completion.enable` | 布尔值 | `true` | 启用代码补全。 |
| `completion.keywordSnippet` | `Disable`、`Both`、`Replace` | `Replace` | 插入关键字时提供的候选形式。 |
| `completion.postfix` | 字符串 | `@` | 后缀补全的触发字符。 |
| `completion.requireFunction` | 字符串 | `require` | 快捷修复和补全导入模块时使用的函数名。 |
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
| `hint.maxTypeLength` | 整数 | `-1` | 限制局部变量和形参的行内类型提示长度，包含冒号和空格。 |
| `hint.paramName` | `All`、`Literal`、`Disable` | `Literal` | 显示实参对应的形参名。`Literal` 仅提示字面量。 |
| `hint.paramType` | 布尔值 | `true` | 显示推断出的参数类型。 |
| `hint.semicolon` | `All`、`SameLine`、`Disable` | `SameLine` | 在语句间显示虚拟分号。 |
| `hint.setType` | 布尔值 | `false` | 在局部变量声明处显示推断出的类型。 |
| `hover.enable` | 布尔值 | `true` | 启用悬浮提示。 |
| `hover.maxTypes` | 整数 | `10` | 联合类型及每组字面量候选的首屏上限，`nil` 不计数。可逐级展开，`-1` 显示全部，`0` 隐藏候选列表。 |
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
| `format.defaultConfig` | 对象 | `{}` | 默认格式化选项。整篇、选区和回车格式化都优先使用编辑器发送的缩进方式和宽度。 |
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
| `semantic.enable` | 布尔值 | `true` | 启用语义高亮。💡 如果没有效果，请尝试将 VS Code 的 `editor.semanticHighlighting.enabled` 设为 `true`。 |
| `semantic.keyword` | 布尔值 | `false` | 使用语义标记高亮关键字。 |
| `semantic.variable` | 布尔值 | `true` | 按语义高亮变量。 |
| `window.progressBar` | 布尔值 | `true` | 显示语言服务的任务进度。 |
| `window.statusBar` | 布尔值 | `true` | 在状态栏显示语言服务状态。 |

### 旧设置与待恢复功能

V4 仍读取下表中的诊断分组设置和 `hover.enumsLimit`。其他键用于兼容旧配置，具体行为见各项说明。表中默认值来自兼容 Schema，`—` 表示没有声明默认值。即使默认值为 `true`，标为未恢复的功能也不会启用。

| 键名 | 类型或可选值 | 默认值 | 用途 |
| --- | --- | --- | --- |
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
| `workspace.checkThirdParty` | 字符串或布尔值 | — | （废弃）推荐用 [`luals addon install <包名> --from <目录>`](cli.md#管理声明包) 引用本地声明包。只有声明文件时，用 `workspace.library` 添加目录。 |
| `workspace.userThirdParty` | 数组 | `[]` | （废弃）推荐用 [`luals addon install <包名> --from <目录>`](cli.md#管理声明包) 逐个引用本地声明包。目录指向包含 `config.json` 和 `library/` 的包根目录。 |
