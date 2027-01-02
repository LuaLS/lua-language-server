# 命令行与后台会话

[文档目录](README.md) · [配置指南](configuration.md) · [English](cli.en.md) · [命令与参数速查](#命令与参数速查)

## 快速开始

在项目根目录打开终端，运行下面的命令就可以检查整个项目。

```sh
luals check .
```

`.` 代表当前目录。下面的例子都假设你可以直接运行 `luals`。如果你下载的是独立的服务端，也可以把 `luals` 换成可执行文件的完整路径。

| 想做什么 | 常用命令 |
| --- | --- |
| [进入交互模式](#交互模式) | 在终端运行 `luals` |
| [检查已保存的代码](#检查磁盘上的项目) | `luals check .` |
| [连续查询同一个项目](#复用工作区) | `luals open .` |
| [查看光标处的补全](#查询补全) | `luals completion main.lua 2 14` |
| [检查编辑器中的项目（含未保存的修改）](#选择窗口与版本) | `luals status` · `luals diagnostic --session 3` |
| [在后台运行诊断](#自动化与长任务) | `luals diagnostic . --async` |
| [安装声明包](#管理声明包) | `luals addon install bee` |
| [从编辑器启动 LuaLS](#lsp-连接) | 通过管道运行 `luals` |
| [查看帮助和版本](#帮助版本和连接) | `luals help` · `luals version` |

## 交互模式

在终端直接运行 `luals`，就可以在 `>` 后面连续输入命令。每条命令都可以省略开头的 `luals`。

```text
> open .
> status
> diagnostic .
> close .
> exit
```

用 `help` 查看命令。路径里有空格时，用引号括起来，比如 `open "my project"`。

💡 `exit` 只退出交互模式。已经打开的[后台会话](#复用工作区)可以继续使用，空闲一段时间后会自动退出。

## 检查磁盘上的项目

`check` 读取磁盘上已保存的文件，检查完成后退出。默认报告错误和警告。

```sh
luals check . --check-level Error           # 只报告错误
luals check . --json                        # 把 JSON 结果写到标准输出
luals check . --check-out-path report.json  # 把诊断报告保存到文件
```

在 CI 里，可以用退出码判断检查结果。

| 退出码 | 含义 |
| --- | --- |
| `0` | 检查通过 |
| `1` | 有诊断达到指定级别 |
| `2` | 命令执行失败 |

💡 想在命令行里使用自己的[本地配置](configuration.md#从一份目录配置开始)，可以加上 `--config-path`。项目里的配置优先。

```sh
luals check . --config-path settings.json
```

## 复用工作区

想连续查询同一个项目，可以用 `open` 打开一个后台会话。LuaLS 会保留项目索引，后续查询可以直接复用。

比如，项目里的 `main.lua` 有两行代码。

```lua
local player = { score = 100 }
print(player.score)
```

在第 2 行，`score` 从第 14 列开始。命令里的行号和列号都从 1 开始。

```sh
luals open .                    # 打开当前项目
luals hover main.lua 2 14       # 查看类型和文档，显示 (field) player.score: 100
luals definition main.lua 2 14  # 定义在第 1 行第 18 列
luals references main.lua 2 14  # 列出第 1 行的定义和第 2 行的引用
luals diagnostic main.lua       # 检查这个文件
luals diagnostic .              # 检查整个项目
```

`open` 返回时，LuaLS 可能还在建立索引。你可以直接运行下一条命令，查询会等索引准备好。

💡 `diagnostic` 查询的是会话里的代码。即使查出了问题，只要命令执行成功，退出码就是 `0`。需要根据诊断结果决定 CI 是否通过时，用 [`check`](#检查磁盘上的项目)。

## 查询补全

继续用上面的 `main.lua`。第 2 行第 14 列正好在 `player.` 后面。

```sh
luals completion main.lua 2 14  # 补全列表里有 score
```

用 `--input` 可以临时输入一段文本，再用 `--item` 查看某个补全项的详情。假设第 3 行是空行，下面两条命令会在行首临时输入 `player.`。

```sh
luals completion main.lua 3 1 --input "player."               # 列出 player 的字段
luals completion main.lua 3 1 --input "player." --item score  # (field) player.score: 100
```

💡 `--input` 只对这次查询生效。磁盘上的文件和编辑器里的内容都会保持原样。

## 选择窗口与版本

每个编辑器窗口都有自己的会话。用 `status` 查看会话编号、服务端版本和项目路径，再用 `--session` 选中要查询的窗口。

比如，你在编辑器里修改了 `score`，想在保存前查看它的类型。假设这个窗口的会话编号是 3。

```sh
luals status
luals hover main.lua 2 14 --session 3  # 使用窗口中最新的代码
luals diagnostic --session 3           # 检查这个窗口里的所有工作区
```

按路径查询时，LuaLS 优先选择版本和协议都匹配的会话，其中命令行会话优先。多个窗口都符合条件时，用 `--session` 指定一个。查询由选中的服务端执行。

### 新建独立会话

默认情况下，重复运行 `open` 会复用已有会话。想单独检查磁盘上的代码，或试用另一份配置，可以用 `--new-session`。

```sh
luals open . --new-session --config settings.json
```

每个独立会话都会保留一份索引。命令行会话默认空闲 600 秒后退出，可以在创建时用 `--livetime` 调整。查看状态不会延长空闲时限。

## 自动化与长任务

脚本可以用 `--json` 一次读取完整结果，也可以用 `--jsonl` 边检查边读取进度和诊断。

```sh
luals diagnostic . --json   # 输出一个 JSON 对象
luals diagnostic . --jsonl  # 每行输出一个 JSON 事件
```

| 事件 | 内容 |
| --- | --- |
| `progress` | 当前进度 |
| `diagnostic` | 诊断信息 |
| `done` | 检查完成 |
| `error` | 执行失败的原因 |

### 稍后获取结果

加上 `--async`，命令会立即返回任务编号。假设这次的任务编号是 42。

```sh
luals diagnostic . --async --json  # 提交任务
luals status --task 42 --json      # 查看进度
luals result 42 --json             # 运行中返回 running，完成后返回报告
```

💡 `--session` 选的是窗口或后台会话，`--task` 选的是一次诊断任务。每个会话同时执行一个命令行诊断任务，保留最近 8 个已完成任务的结果。请在关闭会话前取回结果。

## 内存统计

用 `luals status --json` 查看每个会话的 `memory`。同一个窗口里的多个工作区共用一个进程，内存按会话统计，单位为字节。

| 字段 | 含义 |
| --- | --- |
| `threads` | 各个 Lua 虚拟机的堆大小 |
| `luaBytes` | `threads` 中各项的总和 |
| `residentBytes` | 进程占用的常驻内存，在 Windows 上是工作集 |
| `privateBytes` | Windows 进程的私有提交量 |

💡 进程的内存统计已经包含 Lua 堆。各线程的采样时间可能不同，平台无法提供的字段会省略。

## 关闭

命令行会话会在空闲后自动退出。想提前释放内存，可以按路径或编号关闭会话。

```sh
luals close .            # 关闭管理当前目录的命令行会话
luals close --session 3  # 关闭编号为 3 的命令行会话
```

⚠️ `luals kill` 会立即停止当前用户会话目录里的所有命令行会话，可能中断正在执行的查询。只想停止其中一个时，加上 `--session` 指定编号。编辑器窗口由编辑器自己管理。

## 管理声明包

声明包（Addon）告诉 LuaLS 一个库提供了哪些 API，方便你查看补全、悬浮说明和诊断。

⚠️ 运行程序用到的 Lua 模块和原生依赖需要另外安装。

### 安装声明包

比如，项目用到了 `bee`，可以在项目根目录运行下面的命令。

```sh
luals addon search bee   # 在本机索引中搜索 bee
luals addon install bee  # 安装声明包，在当前项目中启用它
luals addon list         # 查看项目使用的声明包、依赖和来源
```

`install bee` 会把 `bee` 写进项目配置的 [`workspace.addons`](configuration.md#addon)，并自动安装它的直接依赖。

把项目配置提交到版本库后，队友和 CI 只要运行下面这条命令，就能补齐缺少的包，保留已有版本和项目配置。

```sh
luals addon install
```

💡 如果编辑器已经打开了项目，补装或更新声明包后可以重新加载项目，让 LuaLS 读到新文件。

### 选择项目

LuaLS 从当前目录向上查找 `.luarc.json` 或 `.luarc.jsonc`。首次安装时，如果还没有配置文件，就在当前目录创建一份。

使用[虚拟工作区](configuration.md#服务端和客户端一起开发)时，LuaLS 会选中包含当前目录的最内层项目。也可以从工作区根目录指定要配置的子项目。

```sh
luals addon install bee --project ./client  # 只在客户端启用 bee
```

### 选择来源和安装位置

默认情况下，项目共用本机安装的声明包。你也可以引用本地目录，或把声明包复制到项目里。

#### 引用本地声明包

团队自己维护的声明包，可以用 `--from` 直接引用。比如，`TeamSDK` 和项目是同级目录，包里有 `config.json` 和 `library/`。

```sh
luals addon install TeamSDK --from ../TeamSDK
```

💡 命令里的相对路径从终端当前目录算起。写入配置时，LuaLS 会把它换算成相对于配置文件的路径。

#### 把声明包放进项目

想把声明文件和项目代码一起提交，可以用 `--path` 把包复制到新目录或空目录。

```sh
luals addon install bee --path ./libs/bee
```

也可以把 `--from` 和 `--path` 一起用。下面的命令会把 `TeamSDK` 复制到项目里，之后项目使用这份副本。

```sh
luals addon install TeamSDK --from ../TeamSDK --path ./libs/TeamSDK
```

`--path` 只复制指定的包。直接依赖可以各自选择来源。

### 项目选项

有些声明包提供了可选功能。比如，`TeamSDK` 用 `globals` 控制是否提供全局变量声明。

```sh
luals addon option TeamSDK                  # 列出所有选项
luals addon option TeamSDK globals          # 查看当前值
luals addon option TeamSDK globals true     # 在本项目中启用
luals addon option TeamSDK globals --reset  # 恢复包的默认值
```

安装时也可以直接设置选项。要设置多项，重复使用 `--option` 即可。

```sh
luals addon install TeamSDK --from ../TeamSDK --option globals=true
```

### 更新与离线使用

```sh
luals addon refresh     # 只刷新本机的声明包索引
luals addon update bee  # 更新 bee 的共享副本
luals addon update      # 更新当前项目使用的所有共享包
```

安装时，LuaLS 会先找本机已有的兼容版本，再找全量版 LuaLS 随附的声明包，最后从 [LLS-Addons Releases](https://github.com/LuaLS/LLS-Addons/releases) 下载。兼容性取决于 LuaLS 的版本。在线下载需要系统提供 `curl`。

离线环境可以使用[服务端发布页](https://github.com/LuaLS/lua-language-server/releases)上的全量版（`-full.zip` 或 `-full.tar.gz`），也可以[引用本地声明包](#引用本地声明包)。

```sh
luals addon install --offline  # 从本机补齐缺少的包和依赖
luals addon update --offline   # 用随附的新版声明包更新共享副本
```

💡 通过 `--from` 引用的目录和通过 `--path` 创建的副本由你自己维护。

### 停用声明包

```sh
luals addon uninstall bee
```

这条命令会从当前项目的 `workspace.addons` 里移除 `bee`，保留文件、路径和选项。如果其他声明包依赖它，LuaLS 仍会加载它。

## LSP 连接

编辑器通过管道启动 `luals` 时，LuaLS 会直接等待 LSP 请求。

从编辑器启动 LuaLS 时，根据客户端支持的连接方式选择一条命令。

| 启动命令 | 连接方式 |
| --- | --- |
| `luals` | 通过标准输入读取请求，通过标准输出写回响应 |
| `luals --socket=5000` | 编辑器先监听 `127.0.0.1:5000`，LuaLS 主动连接 |
| `luals --listen-local=42` | LuaLS 在 `<日志目录>/unix/42` 监听，等待编辑器连接 |

`--listen-local` 后面的数字用作套接字文件名。用 `--log-path` 可以指定日志目录。

💡 在 WSL 里使用 `--listen-local` 时，可以把日志目录放在支持 Unix 域套接字的 Linux 文件系统上。

## 命令与参数速查

[帮助、版本和连接](#帮助版本和连接) · [检查磁盘目录](#检查磁盘目录) · [项目参数](#项目参数) · [声明包命令](#声明包命令) · [会话编号与输出格式](#会话编号与输出格式) · [打开和查看会话](#打开和查看会话) · [按位置和符号查询](#按位置和符号查询) · [诊断与异步结果](#诊断与异步结果) · [结束命令行会话](#结束命令行会话) · [文档导出、语法树与开发工具](#文档导出语法树与开发工具)

命令行中尖括号表示需要替换的值，方括号表示可选部分。不要输入括号本身。相对路径从调用命令的当前目录解析，带空格的路径请加引号。带值的选项可写成 `--name value` 或 `--name=value`。开关单独写，省略即关闭。

### 帮助、版本和连接

从编辑器通过管道运行 `luals` 使用标准输入输出。两种套接字模式只能选一种，示例见 [LSP 连接](#lsp-连接)。

| 写法 | 用途与可用值 | 省略时 |
| --- | --- | --- |
| `help` 或 `--help` | 显示命令与启动参数，无需其他参数。 | 不显示帮助 |
| `version` 或 `--version` | 显示当前可执行文件对应的版本。查运行中窗口的版本用 `status`。 | 不显示版本 |
| `--socket <port>` | 主动连接 `127.0.0.1`，端口为 1 到 65535 的整数。 | 不主动连接 |
| `--listen-local <id>` | 在日志目录的 `unix/` 下监听，正整数编号作为文件名。 | 不创建监听套接字 |

### 检查磁盘目录

`luals check <directory> [--json]` 和 `luals --check=<directory>` 共用检查规则。子命令中目录必须紧跟 `check`。两种写法都可用下方的[项目参数](#项目参数)，但只有子命令支持 `--json`。

| 写法 | 用途与可用值 | 省略时 |
| --- | --- | --- |
| `<directory>` | 要从磁盘加载的已有项目目录。检查当前目录请写 `.`。 | 必填 |
| `--check-level <level>` | 报告指定级别及更严重的诊断。从高到低为 `Error`、`Warning`、`Information`、`Hint`。 | `Warning` |
| `--json` | 将 `files`、`count` 和按 URI 分组的 `diagnostics` 作为一个 JSON 对象写入标准输出。 | 输出文本或按下列选项写报告 |
| `--check-format <format>` | `pretty` 输出可读文本，`json` 将按 URI 分组的诊断写入文件。 | 文本模式。指定报告路径时只打印摘要 |
| `--check-out-path <file>` | 指定 JSON 报告文件。即使省略 `--check-format` 也会写文件。 | 仅 `--check-format json` 写入日志目录下的 `check.json` |
| `--quiet` | 隐藏文本诊断和摘要。仍写出要求的 JSON，退出码不变。 | 显示正常输出 |

需要同时保存文件和获取汇总数据时，可以组合两种输出。下面的命令只统计错误，在当前目录写入报告，同时向标准输出发送 JSON。

```sh
luals check . --check-level Error --check-out-path report.json --json
```

### 项目参数

这些选项适用于 `check`、`--check`、`--doc` 和 `--doc-update`。启动 LSP 也可以指定配置、日志、声明目录和语言。会话子命令使用所选服务的设置，新建会话用 `open --config`。

| 写法 | 用途与可用值 | 省略时 |
| --- | --- | --- |
| `--config-path <file>` | 用已有配置文件提供基础设置。`check` 子命令也接受 `--config <file>`。 | 不另指定基础文件，仍加载项目配置 |
| `--log-path <dir>` | 日志目录，也是默认的检查报告目录。 | 服务端根目录下的 `log/` |
| `--log-level <level>` | 最低日志级别。由低到高为 `verb`、`trace`、`debug`、`info`、`warn`、`error`、`fatal`。 | `debug` |
| `--meta-path <dir>` | 指定生成标准库声明的根目录。 | 服务端根目录下的 `meta/` |
| `--locale <language>` | 诊断和命令行提示语言。支持 `en-us`、`zh-cn`、`zh-tw`、`ja-jp`、`es-419`、`pt-br`。 | `auto`，LSP 跟随客户端，终端提示依次读取 `LC_ALL`、`LC_MESSAGES`、`LANG`，缺省为英文 |
| `--num-threads <n>` | 正整数，指定解析工作线程数。 | 一次性项目命令使用 2 个线程 |
| `--mem-limit <GB>` | 正数，限制项目命令和测试的 Lua 堆，不代表进程总内存。 | `10` |

### 声明包命令

下面的命令都以 `luals addon` 开头。完整示例见[管理声明包](#管理声明包)。

| 写法 | 用途 |
| --- | --- |
| `search [text]` | 搜索本机索引，省略关键词时列出全部包。 |
| `list [--json]` | 查看项目使用的包和直接依赖。JSON 结果还包含目录、项目和选项信息。 |
| `install [name]` | 在项目中启用指定的包。省略包名时补齐当前项目缺少的包。 |
| `install <name> --from <directory>` | [引用本地声明包](#引用本地声明包)。 |
| `install <name> --path <directory>` | 将声明包复制到指定目录，可与 `--from` 一起使用。 |
| `install <name> --option <key>=<value>` | 设置项目选项，可以重复使用。 |
| `option <name> [key [value]]` | 列出选项、查看或修改某一项。 |
| `option <name> <key> --reset` | 恢复包的默认值。要保存文本 `--reset`，用 `--value=--reset`。空字符串写成 `--value=`。 |
| `uninstall <name>` | 在当前项目停用指定的包。 |
| `update [name]` | 更新指定的共享包或当前项目使用的全部共享包。 |
| `refresh` | 刷新官方索引。 |
| `--offline` | 安装或更新时只使用本地资源。 |
| `--project <directory>` | 指定目标项目。编辑器还可以配合 `--workspace <root>` 限定工作区。 |

### 会话编号与输出格式

以下会话命令都支持 `--json`，默认输出可读文本。`--session <id>` 使用 `status` 列出的正整数会话编号。`status`、`diagnostic`、`close` 和 `kill` 也接受带引号的 `'#3'` 作为整个目标，不能再重复传 `--session`。表中的 `…` 代表该命令的位置参数。会话命令执行成功返回 `0`，失败返回 `2`。

### 打开和查看会话

`open` 始终需要一个路径。重复打开时，显式给出的配置文件或空闲时限必须与已有会话一致。要换配置，使用 `--new-session`。

| 写法 | 用途与可用值 | 省略时 |
| --- | --- | --- |
| `open <path>` | 索引已有目录或文件。路径匹配时优先复用会话。 | 路径必填 |
| `open … --livetime <seconds>` | 空闲退出时限，单位为秒，取正整数。 | 新会话为 `600`，复用时沿用原值 |
| `open … --config <file>` | 已有的基础配置文件路径。 | 按项目配置加载，复用时保留原配置 |
| `open … --new-session` | 即使已有会话也单独建立索引。与 `--session` 互斥。 | 优先复用 |
| `open … --session <id>` | 只复用管理该路径的指定会话。 | 按路径选择 |
| `status [path]` | 按文件或目录过滤，显示版本、工作区、内存和进度。 | 列出所有可发现的会话 |
| `status --session <id>` | 只查看指定会话，可配合路径或任务筛选。 | 不过滤会话编号 |
| `status --task <id>` | 传入 `diagnostic --async` 返回的正整数任务编号，查看进度。 | 不按任务筛选 |

### 按位置和符号查询

前四条命令都需要三个位置参数。`<file>` 是已有且已索引的文件，`<line>` 是行号，`<character>` 是行内光标位置。行和列都是从 1 开始的正整数。列按会话编码计数，制表符占一个位置。命令行会话使用 UTF-16，`😀` 占两个位置。JSON 结果中的 LSP 范围从 0 开始，诊断范围使用 UTF-16。

| 写法 | 用途与可用值 | 省略时 |
| --- | --- | --- |
| `hover <file> <line> <character>` | 查看光标处的类型和文档。 | 三个参数必填 |
| `definition <file> <line> <character>` | 返回定义位置。 | 三个参数必填 |
| `references <file> <line> <character>` | 查找引用，包含声明位置。 | 三个参数必填 |
| `completion <file> <line> <character>` | 列出光标处的补全候选。 | 三个参数必填 |
| `completion … --input <text>` | 临时插入非空文本并在末尾查询。以 `--` 开头时用 `--input=…`。 | 查询原文 |
| `completion … --item <name>` | 用非空完整标签或函数名获取匹配项详情。 | 列出候选摘要 |
| `symbols [query]` | 按名称搜索工作区符号，支持点分路径。完整名称匹配优先，最多返回 1,000 项。 | 空查询最多返回 200 项 |
| `--session <id>` | 上述五条命令都可指定会话，文件须属于该会话。 | 按文件选择，`symbols` 按当前目录选择 |

### 诊断与异步结果

会话编号指向服务进程，任务编号指向一次异步诊断。两者可能恰好相同。用 `status --task` 查进度，用 `result` 取结果。

| 写法 | 用途与可用值 | 省略时 |
| --- | --- | --- |
| `diagnostic [path]` | 检查文件或目录。未被管理的目录可自动打开，单文件需要已有会话。 | 必须提供会话编号，检查整个会话 |
| `diagnostic … --session <id>` | 限定到一个会话，可同时指定该会话内的路径。 | 提供路径或 `'#id'` |
| `diagnostic … --async` | 立即返回任务编号，可与 `--json` 同用。 | 等待诊断完成 |
| `diagnostic … --jsonl` | 逐行输出 JSON 事件。与 `--async`、`--json` 互斥。 | 文本或 `--json` |
| `result <task>` | 传入正整数任务编号。未完成时返回 `running`，完成后返回报告。可加 `--json`，不接受 `--session`。 | 任务编号必填 |

### 结束命令行会话

两条命令都可能中断尚未完成的查询。编辑器会话需在编辑器内关闭。测试时可用环境变量 `LUALS_SESSION_DIR` 指定独立的私有短目录，所有参与的进程都要使用同一目录。

| 写法 | 用途与可用值 | 省略时 |
| --- | --- | --- |
| `close [path] [--session <id>]` | 按文件或目录选择一个会话，也可直接指定编号。两者同时给出时必须匹配。 | 路径和编号至少提供一个 |
| `kill [--session <id>]` | 立即停止指定的命令行会话，不接受文件路径。 | 停止该会话目录内的所有命令行会话 |

### 文档导出、语法树与开发工具

以下命令分别运行，最后一条测试命令需要在 LuaLS 源码仓库根目录执行。导出文档和生成配置时，已有同名输出可能被更新。试用时建议选择空目录。

| 写法 | 用途与可用值 | 省略时 |
| --- | --- | --- |
| `--doc <directory>` | 从已有项目目录导出声明和字段，生成 `doc.json` 和 `doc.md`。 | 项目目录必填 |
| `--doc-out-path <dir>` | 为 `--doc` 指定输出目录，缺失时创建。 | 当前目录 |
| `--doc-filter <命名空间>` | 只导出与指定名称相同或以它加点号开头的章节。例如 `App` 包含 `App.Tools`，不包含 `Apple`。 | `--doc` 导出全部章节，`--doc-update` 沿用上次筛选。 |
| `--doc-update[=<dir>]` | 从输出目录的 `doc.json` 读取原项目路径，在该目录重新生成两份文档。 | 在当前目录查找 `doc.json` |
| `--visualize <file>` | 读取 Lua 源文件，将语法树以 Graphviz DOT 写到标准输出。 | 文件必填 |
| `--lua-ver <version>` | 为 `--visualize` 选择语法，可用 `Lua 5.1` 至 `Lua 5.5` 或 `LuaJIT`。 | `Lua 5.5` |
| `--build-config[=<dir>]` | 生成扩展配置、六种语言的界面译文和目录配置 Schema。可加 `--help` 查看用法。 | 当前目录下的 `tmp/config/` |
| `--test[=<suite>]` | 在源码仓库运行测试。可传套件名或子套件名，如 `lsp.progress`。用 `--mem-limit` 指定 Lua 堆上限。 | 运行所有已启用套件 |

`doc.json` 的类成员在来源明确时用 `className` 表示声明它的类。比如 `Child` 继承了 `Parent.save`，成员的 `className` 就是 `Parent`。子类重写后变为 `Child`。全局变量定义、全局字段写入和有唯一声明来源的类成员用布尔值 `deprecated` 表示是否带有 `@deprecated` 标记。无法确定的信息会省略。

如果导出的函数带有 [`@tag`](types/metaprogramming.md) 标记，定义或字段的 `tags` 数组按源码顺序保留每个标记，包括同名标记。例如，`---@tag API.Warns Check the path` 会导出 `{"name":"API.Warns","text":"Check the path"}`。没有参数时 `text` 为空字符串。继承的方法沿用原声明的标记。没有标记或无法确定唯一声明时省略 `tags`。

```sh
luals --doc . --doc-out-path out/api
luals --doc-update=out/api
luals --doc . --doc-filter App.Tools --doc-out-path out/tools
luals --doc-update=out/tools
luals --visualize src/main.lua --lua-ver "Lua 5.4" > tree.dot
luals --build-config=out/settings
luals --test=lsp.progress
```
