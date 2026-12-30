# 命令行与后台会话

[English](cli.en.md) · [V4 手册](README.md) · [命令与参数速查](#命令与参数速查) · [声明包](#管理声明包)

直接运行 `luals` 会启动使用标准输入输出的 LSP 服务。用 `luals help` 查看命令，用 `luals version` 查看本次调用的服务端版本。

## LSP 连接

只需选择一种连接方式。后台 CLI 会话自动选择自己的通信地址，无需这些参数。

| 启动方式 | 谁先监听 | LuaLS 的行为 |
| --- | --- | --- |
| `luals` | 无需端口 | 从标准输入读请求，向标准输出写响应 |
| `luals --socket=5000` | 编辑器先监听 `127.0.0.1:5000` | 主动连接该 TCP 端口，沿用 V3 的行为 |
| `luals --listen-local=42` | LuaLS 先监听 `<日志目录>/unix/42` | 等待客户端通过本地套接字连接 |

`--socket` 只连接本机回环地址，端口范围为 1 至 65535。请传入客户端实际监听的端口。连接失败或超时会报错退出。`--listen-local` 的正整数是文件名，可用 `--log-path` 指定日志目录。两个参数不能同时传入。

本地监听需要支持 Unix 域套接字的目录。如果 WSL 中的 Windows 挂载盘无法绑定套接字，请把 `--log-path` 指向 Linux 文件系统上的目录。已有同名文件时，换一个编号即可。

## 管理声明包

`luals addon` 只管理编辑器和项目检查使用的 API 声明。运行程序所需的 Lua 模块和原生依赖仍由项目安装。

```sh
luals addon search bee
luals addon install bee
luals addon list
luals addon install
```

`search` 搜索本机索引，省略关键词可列出全部包。点名安装会在项目配置的 [`workspace.addons`](configuration.md#addon) 中启用该包，自动补齐直接依赖。`list` 显示显式选择、依赖来源及实际使用的共享修订或本地路径。队友和 CI 运行不带包名的 `install` 即可补齐缺包，不会升级已有副本或改写项目配置。打开项目时 LuaLS 只提示缺包。补装或更新未改变项目配置时，重新加载项目即可使用新文件。

命令从当前目录向上找 `.luarc.json`，同级缺少时查找 `.luarc.jsonc`。没有配置时在当前目录创建。使用 `workspace.folders` 时选择包含当前目录的最内层项目。如果所在目录不属于任何子项目，请用 `--project ./client` 明确指定目标。所有命令行相对路径都从终端当前目录算起。保存时会换算成相对配置文件的路径。

### 选择来源和安装位置

```sh
luals addon install bee --path ./libs/bee
luals addon install TeamSDK --from ../TeamSDK --option globals=true
luals addon install TeamSDK --from ../TeamSDK --path ./libs/TeamSDK
```

- 默认使用本机共享副本。`--path` 将完整声明包复制到新目录或空目录，适合把声明文本提交到版本库。只复制点名包，直接依赖各自选择来源。
- `--from` 直接引用含 `config.json` 和 `library/` 的本地声明包目录，允许使用官方目录以外的团队库。同时指定 `--path` 时只保留对副本的引用。
- 指定的路径由用户维护。原目录缺失时会报错，不会自动切换来源。`luals addon uninstall bee` 只撤回显式选择，保留文件、路径和选项。其他包仍依赖它时会继续加载。

### 项目选项

示例假定本地 TeamSDK 包声明了布尔选项 `globals`，默认关闭。

```sh
luals addon option TeamSDK
luals addon option TeamSDK globals
luals addon option TeamSDK globals true
luals addon option TeamSDK globals --reset
```

选项只影响当前项目。选项按包声明解析为布尔值、枚举、数字或字符串。`--reset` 恢复包默认值。要保存字面文本 `--reset`，用 `--value=--reset`。`--value=` 表示空字符串。安装时可以重复传入 `--option key=value`，只有第一个等号用来分隔键和值。

### 更新与离线使用

```sh
luals addon refresh
luals addon update bee
luals addon update
luals addon install --offline
luals addon update --offline
```

普通安装先查已解压的兼容副本，再查当前全量版 LuaLS 随附的声明，最后按本机索引从 [LLS-Addons Releases](https://github.com/LuaLS/LLS-Addons/releases) 下载所需单包。在线操作需要系统 `curl` 和对应的已发布附件。Windows 系统 `curl` 返回 `0x80092012` 时，LuaLS 会通过 Windows PowerShell 重试，保持 HTTPS 和证书吊销检查。`refresh` 只刷新索引，不改变已安装的包。

`update` 优先刷新线上目录，点名时只更新该包，省略包名时更新当前项目使用的共享包。无法连接时尝试随附的新版，保留较新的本机副本。更新不会改写用户维护的目录。兼容性依据 LuaLS 版本，独立于项目的 Lua 版本。

`install` 和 `update` 都可加 `--offline` 禁止联网，包括处理依赖时。离线机器可使用[服务端发布页](https://github.com/LuaLS/lua-language-server/releases)中适合当前平台的全量版 LuaLS（`-full.zip` 或 `-full.tar.gz`），或通过 `--from` 引用本地声明包。

## 检查磁盘上的项目

```sh
luals check . --json
```

`check` 一次加载一个目录，结束后退出，不读取编辑器的未保存内容。默认报告错误和警告。退出码 0 表示没有达到指定级别的诊断，1 表示有诊断，2 表示命令执行失败。原来的 `--check=.`、`--check-level`、`--check-format=json` 和 `--check-out-path` 仍然可用。旧式 JSON 报告写入文件，子命令的 `--json` 写入标准输出。

## 复用工作区

下面假设当前目录有 `settings.json`，查询位置在 `src/main.lua` 的第 12 行第 7 列。如果没有单独的配置文件，第一条命令直接用 `luals open .` 即可。

```sh
luals open . --livetime 600 --config settings.json
luals status
luals hover src/main.lua 12 7
luals definition src/main.lua 12 7
luals references src/main.lua 12 7
luals symbols Player
luals diagnostic src/main.lua
luals diagnostic .
```

`open` 接受目录或单个文件。配置文件和空闲时限均可省略。新建的命令行会话默认空闲 600 秒后退出。加载和查询期间不会回收。查看状态不延长时限。命令可以在索引完成前返回，后续查询会等待索引。

重复打开会复用已有会话。要用不同配置或只看磁盘内容，请用 `luals open . --new-session`。每个独立会话都会占用一份索引的内存。诊断目录时会自动打开尚未管理的目录。单个文件必须已有会话管理。查询位置要求文件已经加载。行号和字符位置从 1 开始，按会话的 `encoding` 计数，命令行会话使用 UTF-16。JSON 结果里的 LSP 范围从 0 开始，诊断范围使用 UTF-16。

## 查询补全

`completion` 使用与编辑器相同的补全规则。文件需要已被会话索引。行和列从 1 开始，表示光标位置。默认列出候选名称和可确定的简短类型。

```sh
luals completion src/main.lua 12 7
luals completion src/main.lua 12 1 --input "y3.game."
luals completion src/main.lua 12 1 --input "y3.game." --item clear_table --session 3 --json
```

第二条命令假设第 12 行是空行。`--input` 把文本临时插入光标处，保留后面的原文，在插入内容末尾查询补全。它不会改动磁盘或编辑器里的文本。选中编辑器会话时，查询以该窗口的未保存内容为准。

`--item` 接受完整标签或函数名，返回匹配项的签名和文档。多个重载可以同时匹配。`--json` 的 `result` 是数组，没有匹配时为空数组。

## 选择窗口与版本

```sh
luals status --json
luals status --session 3
luals hover src/main.lua 12 7 --session 3
luals diagnostic '#3'
```

每个窗口保留自己的服务端版本、配置和未保存文档。可以只更新一个窗口。支持本地查询的各版本会话在 `status` 中一起显示，包括编号、客户端名称、服务端版本、协议号、进程号、工作区、空闲秒数和进度。旧版若尚未提供会话接口，CLI 无法发现它。

按路径查询时，先选择与命令行版本和协议一致的会话，优先使用命令行会话。多个同级候选需要指定编号。只有其他版本管理该路径时，请指定 `--session` 或明确新建。选择旧版会话时，查询由旧版执行，协议不兼容则报错。编辑器中的查询可能包含未保存内容，结果会注明。关闭窗口后，旧编号失效。

目录名 `1` 和 `001` 都是路径。以编号作为整个目标时也可写 `'#3'`，引号可避免 PowerShell 将其视为注释。名为 `#3` 的目录写作 `./#3`。

## 内存统计

`luals status --json` 为每个会话返回独立的 `memory` 对象，单位为字节。

- `threads` 按 Lua VM 列出堆大小。主线程 `master` 在查询时读取，常驻线程在启动和处理消息后更新，临时诊断线程在工作期间更新，退出后移除。
- `luaBytes` 是上述各项的和。各线程的采样时刻可能不同。
- `residentBytes` 是进程常驻内存，Windows 下为工作集。`privateBytes` 是 Windows 进程私有提交量。平台无法提供的字段会省略。

进程统计覆盖 Lua 堆、原生分配和其他运行时开销。这几项有重叠，不能相加。一个窗口内的多个工作区共用进程，状态属于整个会话。

## 自动化与长任务

```sh
luals diagnostic . --json
luals diagnostic . --jsonl
luals diagnostic . --async --json
luals status --task 42 --json
luals result 42 --json
```

`--json` 只输出一个 JSON 值。默认文本模式仅在标准输出和标准错误都连接终端时才在标准错误里刷新进度。`--jsonl` 逐行发送 `progress`、`diagnostic` 和最终的 `done` 事件。失败时返回 `error`。会话命令执行成功返回 0，失败返回 2。需要根据诊断数量设置退出码时请用 `check`。

异步命令返回任务编号。示例中的 42 应替换为实际编号。每个会话同时执行一个 CLI 诊断任务，保留最近八个已完成的任务。会话关闭会释放结果。诊断前会先处理已送达的磁盘监听事件。编辑器打开的文件仍以缓冲区为准。

## 关闭

```sh
luals close --session 3
luals kill --session 4
luals kill
```

`close` 也可按路径选择一个命令行会话。`kill` 跳过闲置等待，默认停止当前用户会话目录中的命令行后台，可能中断未完成的查询。两者都不会关闭编辑器窗口。测试时可用环境变量 `LUALS_SESSION_DIR` 指定独立、私有的短目录，所有参与的进程应使用同一目录。

## 命令与参数速查

[帮助、版本和连接](#帮助版本和连接) · [检查磁盘目录](#检查磁盘目录) · [项目参数](#项目参数) · [会话编号与输出格式](#会话编号与输出格式) · [打开和查看会话](#打开和查看会话) · [按位置和符号查询](#按位置和符号查询) · [诊断与异步结果](#诊断与异步结果) · [结束命令行会话](#结束命令行会话) · [文档导出、语法树与开发工具](#文档导出语法树与开发工具)

按任务选择入口。要根据诊断数量决定 CI 是否通过，用 `check`。要查看编辑器里的未保存内容，用 `status` 找到对应窗口，再执行 `diagnostic` 或位置查询。要给没有编辑器的项目建立索引，用 `open`。

命令行中尖括号表示需要替换的值，方括号表示可选部分。不要输入括号本身。相对路径从调用命令的当前目录解析，带空格的路径请加引号。带值的选项可写成 `--name value` 或 `--name=value`。开关单独写，省略即关闭。

### 帮助、版本和连接

直接运行 `luals` 使用标准输入输出。两种套接字模式只能选一种，示例见 [LSP 连接](#lsp-连接)。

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
| `--locale <language>` | 诊断语言。可用 `zh-cn`、`en-us` 或 `auto`。 | `auto`，跟随客户端，无客户端语言时使用英文 |
| `--num-threads <n>` | 正整数，指定解析工作线程数。 | 一次性项目命令使用 2 个线程 |
| `--mem-limit <GB>` | 正数，限制项目命令和测试的 Lua 堆，不代表进程总内存。 | `10` |

### 会话编号与输出格式

以下会话命令都支持 `--json`，默认输出可读文本。`--session <id>` 使用 `status` 列出的正整数会话编号。`status`、`diagnostic`、`close` 和 `kill` 也接受带引号的 `'#3'` 作为整个目标，不能再重复传 `--session`。表中的 `…` 代表该命令的位置参数。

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

前四条命令都需要三个位置参数。`<file>` 是已有且已索引的文件，`<line>` 是行号，`<character>` 是行内光标位置。行和列都是从 1 开始的正整数。列按会话编码计数，制表符占一个位置。在 UTF-16 会话里，`😀` 占两个位置。

| 写法 | 用途与可用值 | 省略时 |
| --- | --- | --- |
| `hover <file> <line> <character>` | 查看光标处的类型和文档。 | 三个参数必填 |
| `definition <file> <line> <character>` | 返回定义位置。 | 三个参数必填 |
| `references <file> <line> <character>` | 查找引用，包含声明位置。 | 三个参数必填 |
| `completion <file> <line> <character>` | 列出光标处的补全候选。 | 三个参数必填 |
| `completion … --input <text>` | 临时插入非空文本并在末尾查询。以 `--` 开头时用 `--input=…`。 | 查询原文 |
| `completion … --item <name>` | 用非空完整标签或函数名获取匹配项详情。 | 列出候选摘要 |
| `symbols [query]` | 按搜索文本查找工作区符号。 | 使用空查询 |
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

两条命令都可能中断尚未完成的查询。编辑器会话需在编辑器内关闭。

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
| `--doc-update[=<dir>]` | 从输出目录的 `doc.json` 读取原项目路径，在该目录重新生成两份文档。 | 在当前目录查找 `doc.json` |
| `--visualize <file>` | 读取 Lua 源文件，将语法树以 Graphviz DOT 写到标准输出。 | 文件必填 |
| `--lua-ver <version>` | 为 `--visualize` 选择语法，可用 `Lua 5.1` 至 `Lua 5.5` 或 `LuaJIT`。 | `Lua 5.5` |
| `--build-config[=<dir>]` | 生成扩展配置、英中译文和两份目录配置 Schema。可加 `--help` 查看用法。 | 当前目录下的 `tmp/config/` |
| `--test[=<suite>]` | 在源码仓库运行测试。可传套件名或子套件名，如 `lsp.progress`。用 `--mem-limit` 指定 Lua 堆上限。 | 运行所有已启用套件 |

```sh
luals --doc . --doc-out-path out/api
luals --doc-update=out/api
luals --visualize src/main.lua --lua-ver "Lua 5.4" > tree.dot
luals --build-config=out/settings
luals --test=lsp.progress
```
