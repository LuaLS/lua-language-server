# 命令行与后台查询

## Purpose

定义帮助、版本、项目检查、文档与语法树导出的调用方式，以及后台查询的会话选择和文件刷新。配置生成见[配置继承](../configuration-inheritance/spec.md)。

## Requirements

### Requirement: 命令行选项和旧拼写

独立命令 SHALL 在完成后退出，不进入 LSP 请求循环。帮助和使用说明 SHALL 使用横线分隔复合选项。已有的下划线拼法 SHALL 继续接受。

#### Scenario: 查看帮助和版本
- **WHEN** 分别执行 `--help` 和 `--version`
- **THEN** 前者 SHALL 列出支持的命令与参数，后者 SHALL 输出服务版本，两者 SHALL 以 0 退出
- **AND** 帮助 SHALL 在命令概要附近提供配置和迁移指南的完整网址，提示 AI 从该指南开始。打印帮助 SHALL NOT 访问网络或启动语言服务

#### Scenario: 套接字参数无效
- **WHEN** `--socket` 缺值或未指定 1 至 65535 的整数端口，`--listen-local` 缺值或未指定正整数编号，或同时指定两种连接方式
- **THEN** 命令 SHALL 提示正确用法并以 2 退出，不发起连接或监听，不打印调用栈

#### Scenario: 原有诊断脚本沿用已有选项
- **WHEN** 使用 `--checklevel`、`--check_format`、`--check_out_path`、`--num_threads`
- **THEN** 结果 SHALL 与使用 `--check-level`、`--check-format`、`--check-out-path`、`--num-threads` 一致

### Requirement: 命令行查询补全和模拟输入

`luals completion <file> <line> <character>` SHALL 按会话编码和从 1 开始的光标位置查询已索引文件。它 SHALL 与 LSP 复用候选生成、简短类型和详情渲染逻辑，支持 `--session` 和 `--json`。

#### Scenario: 查询列表和选中项
- **WHEN** 查询一个存在多个候选的位置
- **THEN** 默认输出 SHALL 列出候选标签和可确定的类型，指定 `--item` 时 SHALL 按完整标签或函数名返回匹配项的可用签名和文档
- **AND** JSON 输出中的 `result` SHALL 为数组，无匹配时 SHALL 为空数组

#### Scenario: 模拟输入成员访问
- **GIVEN** 当前会话的文档中能访问跨文件模块
- **WHEN** 命令带有 `--input`
- **THEN** 服务 SHALL 在光标处临时插入给定文本，保留后续原文，在插入末尾查询补全，并使用当前会话的未保存文本、配置、可见声明和模块查找规则
- **AND** 查询 SHALL NOT 写入文件、改变编辑器缓冲区、发布临时声明或占用客户端的补全批次

### Requirement: LSP 连接方向与传输兼容

直接启动语言服务器 SHALL 默认使用标准输入输出。显式指定的 LSP 传输方式 SHALL NOT 改变后台 CLI 的会话地址或查询协议。

#### Scenario: 连接客户端监听的 TCP 端口
- **GIVEN** 编辑器在本机回环地址监听 TCP 端口
- **WHEN** 以 `luals --socket=<port>` 启动
- **THEN** 服务端 SHALL 主动连接 `127.0.0.1:<port>`，通过同一条连接收发 LSP 消息，不创建同编号的本地监听
- **AND** 客户端拒绝连接或建立连接超时时，服务端 SHALL 向标准错误报告目标地址并以 1 退出，不切换传输方式

#### Scenario: 接收一个本地客户端
- **WHEN** 以 `luals --listen-local=<id>` 启动
- **THEN** 服务端 SHALL 在 `<log-path>/unix/<id>` 监听本地套接字，接入单个客户端后结束监听并清理本次创建的路径
- **AND** 若该路径已存在，服务端 SHALL 保留原文件并报告绑定失败

#### Scenario: 连续消息和断连
- **WHEN** 套接字分批收到报头或正文、一次收到多条消息，或暂时无法写出完整响应
- **THEN** 服务端 SHALL 按字节长度还原消息，按发送顺序续写未完成的响应，等待就绪期间允许事件循环处理其他任务
- **AND** 连接关闭时 SHALL 结束读取并清理会话，不将残缺的正文作为请求处理。完成 `shutdown` 和 `exit` 后 SHALL 以 0 退出

### Requirement: LSP 代理与后台保持长连接

LSP 代理 SHALL 在客户端会话期间复用与后台服务的长连接，SHALL NOT 为每条协议消息启动一次命令行进程。

#### Scenario: 连续编辑与查询
- **WHEN** 同一客户端先发送文档变更，随后请求悬浮
- **THEN** 代理 SHALL 沿同一连接按序转发两条消息，后台 SHALL 在该客户端的会话中处理

### Requirement: 后台查询可指定存活会话

后台 SHALL 为会话分配单调递增且不复用的编号。`luals status` SHALL 列出所有存活会话、各自编号及所管理的工作区。客户端提供名称时 SHALL 展示该名称。后续查询 SHALL 支持按编号指定会话。

#### Scenario: 两个客户端同名
- **GIVEN** 两个存活会话上报相同的客户端名称
- **WHEN** 用户查看状态并按其中一个编号查询
- **THEN** 状态中 SHALL 能通过编号区分二者，查询 SHALL 仅在指定会话中执行

#### Scenario: 指定的会话已退出
- **WHEN** 旧会话退出后新会话打开相同目录，用户仍指定旧编号
- **THEN** 后台 SHALL 报告该编号不可用，SHALL NOT 将请求转交新会话

#### Scenario: 按文件路径查询
- **GIVEN** 一个无客户端管理的会话和一个编辑器会话都认领同一文件
- **WHEN** 用户仅指定文件路径
- **THEN** 后台 SHALL 优先选择无客户端管理的会话

### Requirement: 不同版本并存与查询隔离

各编辑器窗口 SHALL 保留启动时的服务端版本、配置和文档。会话发现 SHALL 展示服务端版本和本地查询协议号。按路径自动选择时 SHALL 只使用与本次 CLI 版本和协议都相同的会话，再按管理方式选择。多个同级候选 SHALL 提示指定编号。

#### Scenario: 三个窗口中只更新一个
- **GIVEN** 两个旧版窗口与一个新版窗口管理同一路径，缓冲区内容不同
- **WHEN** 新版 CLI 查看状态并按路径查询
- **THEN** 支持会话发现的三个窗口 SHALL 分别显示，新版查询 SHALL 命中新版窗口，不重启或改变其他窗口
- **AND** 显式指定旧编号时，协议兼容则由目标窗口查询自己的文档。协议不兼容时 SHALL 拒绝查询，不向其他会话重试

#### Scenario: 只有其他版本管理目标
- **WHEN** 直接按路径查询或普通打开
- **THEN** CLI SHALL 提示显式选择会话或用 `--new-session` 创建独立实例，不暗中另开后台

### Requirement: 命令行会话生命周期

`open` SHALL 接受单个文件或目录，支持 `--config` 指定配置文件和 `--livetime` 指定正整数空闲秒数，默认 600 秒。查询 SHALL 复用所属会话中的文档与配置。默认无参数启动时 SHALL 通过初始化响应提示 `luals help`，标准输出仅用于协议。

#### Scenario: 空闲回收
- **WHEN** 命令行会话已完成加载和请求，持续空闲达到设定时限
- **THEN** 后台 SHALL 释放该会话及任务结果。查看状态 SHALL NOT 延长时限，加载中和查询中 SHALL NOT 触发回收

#### Scenario: 在测试后立即停止后台
- **WHEN** 执行 `luals kill` 或 `luals kill --session 3`
- **THEN** CLI SHALL 请求当前会话目录内所有命令行后台或指定命令行后台立即退出，无需等待空闲时限。没有后台时无参命令 SHALL 成功
- **AND** `close` SHALL 支持按路径或编号关闭一个命令行会话。两条命令 SHALL NOT 终止编辑器会话，指定编辑器编号时 SHALL 返回错误

#### Scenario: 位置查询和编辑器文本
- **WHEN** 查询 `hover`、`definition`、`references` 或 `symbols`
- **THEN** 请求 SHALL 使用指定会话的语言服务，位置按该会话的字符编码从 1 开始。位置查询的文件未加载时 SHALL 提示先打开
- **AND** 使用未保存文档进行位置查询或诊断时，返回结果 SHALL 标识该情况

### Requirement: 打开工作区默认复用会话

`luals open` SHALL 确保目标已打开。已有会话管理该目标时，只有显式传入新建独立实例的选项才允许另开实例。普通 `open` SHALL NOT 因已有会话来自编辑器、仍在加载或有多个候选而创建重复实例。后台命令代为打开工作区时 SHALL 遵守同一规则。

#### Scenario: 对编辑器已打开的工作区重复执行打开命令
- **GIVEN** 唯一匹配的存活会话由编辑器管理
- **WHEN** 命令行多次对同一工作区执行普通 `open`
- **THEN** 每次 SHALL 返回已有会话编号，不重新建立索引

#### Scenario: 并发打开同一个工作区
- **GIVEN** 目标尚未打开
- **WHEN** 多个客户端并发执行普通 `open`，或在首次索引期间再次执行
- **THEN** 后台 SHALL 只创建一个实例，成功的请求 SHALL 返回相同的会话编号

#### Scenario: 显式新建独立实例
- **WHEN** 已有会话管理目标，调用方明确要求另开独立实例
- **THEN** 成功打开后 SHALL 返回新的会话编号，原会话仍可按原编号查询

#### Scenario: 会话编号与数字目录同时存在
- **GIVEN** 会话 1 存活，当前目录中有名为 `1`、`001` 和 `#1` 的子目录
- **WHEN** 调用方在后台命令的工作区目标位置传入 `1`、`001` 或 `./#1`
- **THEN** 命令 SHALL 保留原始路径拼写并按路径查找。路径不存在时 SHALL NOT 将纯数字改作会话编号
- **WHEN** 调用方使用 `--session 1` 或传入完整的目标参数 `#1`
- **THEN** 命令 SHALL 选择会话 1，无需重复指定工作区路径

### Requirement: 后台命令提供可读文本和 JSON 输出

后台查询命令 SHALL 默认输出适合人阅读的文本。指定 `--json` 时，命令 SHALL 将结果作为一个完整的 JSON 值写入标准输出，SHALL NOT 在该值中间或前后混入进度文字、提示或摘要。

#### Scenario: 同一查询供人和程序使用
- **WHEN** 用户分别执行 `luals status` 和 `luals status --json`
- **THEN** 默认输出 SHALL 便于直接查看，带 `--json` 的标准输出 SHALL 能被 JSON 解析器直接读取，包含相同的会话编号及状态信息

#### Scenario: 终端进度与重定向
- **WHEN** 用户在交互式终端以默认文本模式等待耗时诊断
- **THEN** 命令 SHALL 在标准错误上原地更新进度，结束时清除进度行，标准输出保留最终结果
- **WHEN** 标准输出或标准错误被重定向、无法确认终端能力，或用户选择 `--json`
- **THEN** 命令 SHALL 关闭动态进度，两个输出流都不得含进度条或刷新控制符

### Requirement: 独立检查和会话诊断分别调用

`luals check <path>` SHALL 沿用一次性 `--check` 的项目检查语义，从磁盘独立加载并退出。`luals diagnostic` SHALL 在后台会话中按文件、目录或会话执行诊断。

#### Scenario: 编辑器已打开同一项目
- **WHEN** 针对同一目录分别运行 `check` 和 `diagnostic`
- **THEN** `check` SHALL 不依赖后台会话，`diagnostic` SHALL 按会话选择规则复用已打开的项目
- **AND** 旧式 `--check-format=json` 和 `--check-out-path` SHALL 继续支持报告文件

### Requirement: 会话诊断支持流式输出和异步任务

`diagnostic` SHALL 默认等待诊断结束。需要逐条读取时，调用方可选用 `--jsonl`。需要先退出命令行稍后取结果时，调用方可选用 `--async`。

#### Scenario: 按行消费诊断事件
- **WHEN** 调用方执行 `luals diagnostic . --jsonl`
- **THEN** 命令 SHALL 在标准输出逐行写出独立的 JSON 事件并及时刷新。事件类型包括 `progress`、`diagnostic` 和最终的 `done`，不得混入终端进度条
- **AND** 即使没有诊断，正常结束时也 SHALL 输出最终事件

#### Scenario: 短命令提交诊断后退出
- **WHEN** 调用方执行 `luals diagnostic . --async --json`
- **THEN** 后台接收请求后命令 SHALL 输出含任务编号的 JSON 结果并退出，任务继续执行
- **AND** 调用方 SHALL 能用 `luals status --task 42` 查询编号为 42 的任务进度，用 `luals result 42` 读取对应任务完成后的结果

### Requirement: 后台检查前主动处理文件监听事件

通过后台会话执行检查时 SHALL 立即对目标工作区执行一次文件监听更新，不等待下一次周期轮询。

#### Scenario: 两次轮询之间写文件并检查
- **GIVEN** 文件变更已进入目标工作区的监听队列
- **WHEN** 用户在下一次周期轮询前发起后台检查
- **THEN** 后台 SHALL 在检查前取出已到达的事件，并等待影响本次检查的刷新完成

### Requirement: 服务端版本与发布校验

服务端 SHALL 从安装根目录的 `VERSION` 读取一行版本号，保留预发布后缀，SHALL NOT 从变更日志或 Git 元数据推断版本。构建产物和发布包 SHALL 包含该文件。

#### Scenario: 从其他工作目录运行开发版本
- **GIVEN** 安装根的 `VERSION` 为 `4.0.0-dev`，变更日志仍记录旧版本
- **WHEN** 用户从其他工作目录运行 `--version` 或启动语言服务
- **THEN** 命令行输出、初始化响应的 `serverInfo.version` 和启动日志 SHALL 均为 `4.0.0-dev`

#### Scenario: 本地安装缺少版本信息
- **WHEN** `VERSION` 缺失或为空
- **THEN** 服务端 SHALL 使用 `<Unknown>`，不借用其他文件的版本

#### Scenario: 核对发布标签
- **GIVEN** `VERSION` 为 `4.0.0`
- **WHEN** 发布流程收到 Git 标签
- **THEN** 只有 `4.0.0` 和 `v4.0.0` SHALL 通过版本匹配，发布包名 SHALL 使用文件中的 `4.0.0`
- **AND** 版本文件缺失、标签不匹配或宿主报告版本不同，流程 SHALL 在上传产物前失败

### Requirement: 命令行检查项目

`--check` SHALL 应用工作区拆分、目录配置与忽略规则，加载标准库与依赖，检查项目和共享源码。检查 SHALL 包含仅对打开文件启用的规则，并按配置生效后的等级过滤，默认最低级别为 Warning。JSON 文件 SHALL 按 URI 保存带有从零开始的 UTF-16 范围的诊断。

#### Scenario: 自动化检查区分发现问题与执行错误
- **GIVEN** 项目仅有一条 Warning，指定 JSON 输出文件和 `--quiet`
- **WHEN** 使用默认等级检查
- **THEN** 命令 SHALL 写出该条诊断、保持正常输出静默并返回 1
- **WHEN** 提高最低等级到 Error
- **THEN** 命令 SHALL 用空对象替换旧报告并返回 0
- **WHEN** 检查路径、等级或输出路径无效
- **THEN** 命令 SHALL 向标准错误报告原因并返回 2

#### Scenario: 共享文件被多个项目挂载
- **WHEN** 两个项目对共享文件产生相同的诊断
- **THEN** 命令 SHALL 只报告一次，并保留两个上下文各自独有的诊断

### Requirement: 生成和更新项目文档

`--doc` SHALL 导出项目的全局声明和公开类型，生成 `doc.json`、`doc.md`，支持 `--doc-out-path` 指定目录。文档 SHALL 保存原项目路径以供更新。导出格式以 V4 的声明和类型信息为准，不要求兼容 V3 的 `doc.json` 字段结构或自定义导出脚本。

#### Scenario: 重新生成
- **GIVEN** 已用 V4 导出文档，原项目有新的全局声明
- **WHEN** 执行 `--doc-update` 并传入输出目录
- **THEN** 命令 SHALL 从已有 `doc.json` 的 `luals.config` 记录取得项目路径，并更新两份文件

### Requirement: 输出语法树

`--visualize` SHALL 使用当前解析器将文件的语法树以 Graphviz DOT 输出到标准输出，支持 `--lua-ver` 指定 Lua 版本。

#### Scenario: 查看语法树或输入错误
- **WHEN** 指定有效 Lua 文件
- **THEN** 输出 SHALL 包含相应快照节点和父子边
- **WHEN** 缺少路径、文件不可读或版本无效
- **THEN** 命令 SHALL 报告错误并返回非零退出码
