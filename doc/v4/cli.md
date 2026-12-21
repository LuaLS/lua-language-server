# 命令行与后台会话

[English](cli.en.md) · [V4 手册](README.md)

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

## 检查磁盘上的项目

```sh
luals check . --json
```

`check` 一次加载一个目录，结束后退出，不读取编辑器的未保存内容。默认报告错误和警告。退出码 0 表示没有达到指定级别的诊断，1 表示有诊断，2 表示命令执行失败。原来的 `--check=.`、`--check-level`、`--check-format=json` 和 `--check-out-path` 仍然可用。旧式 JSON 报告写入文件，子命令的 `--json` 写入标准输出。

## 复用工作区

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
