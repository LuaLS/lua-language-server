# 命令行与后台查询

## Purpose

定义帮助、版本、项目检查、Addon 声明包管理、文档与语法树导出的调用方式，以及后台查询的会话选择和文件刷新。配置生成见[配置继承](../configuration-inheritance/spec.md)。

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

`open` SHALL 接受单个文件或目录，支持 `--config` 指定配置文件和 `--livetime` 指定正整数空闲秒数，默认 600 秒。查询 SHALL 复用所属会话中的文档与配置。通过管道无参数启动时 SHALL 通过初始化响应提示 `luals help`，标准输出仅用于协议。

#### Scenario: 在终端直接启动
- **WHEN** 无参数启动且标准输入、标准输出和标准错误都连接到终端
- **THEN** LuaLS SHALL 进入交互模式，显示版本和帮助提示，逐行接受省略 `luals` 前缀的 CLI 命令，支持用引号包裹含空格的参数
- **AND** 命令执行失败或输入错误后 SHALL 继续接受命令，输入 `exit` 或到达输入流末尾时退出交互模式并保留后台会话
- **AND** 带参数启动或任一标准流被重定向时 SHALL 沿用原有 CLI 或 LSP 启动流程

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
- **AND** 对于刷新后由磁盘正文生效的文件，后台 SHALL 在开始检查前等待对应版本的解析快照发布。存在未保存的客户端正文时，检查 SHALL 继续使用客户端版本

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

### Requirement: 命令行管理项目声明包

`luals addon` SHALL 在没有编辑器的环境中独立管理项目声明包。包的来源、启用与撤回遵循[项目的 Addon 配置](../configuration-inheritance/spec.md#requirement-luals-统一管理-addon)。

#### Scenario: 搜索本机目录和查看项目来源
- **WHEN** 用户在项目内外执行 `luals addon search` 或 `luals addon search penlight`
- **THEN** 命令 SHALL 从本机有效目录列出全部或匹配名称的声明包及其兼容修订，不访问网络、不改写项目
- **WHEN** 用户执行 `luals addon list`
- **THEN** 命令 SHALL 列出当前项目的显式包和直接依赖，标明依赖来源、实际选中的共享修订或自管路径。缺失的包 SHALL 给出具体原因，不自动下载或启用未选择的包

#### Scenario: 编辑器查询声明包和项目配置
- **WHEN** 编辑器执行 `luals addon list --json`
- **THEN** 标准输出 SHALL 为一个 `format` 为 1 的 JSON 对象，包含项目候选、当前项目和配置文件路径、当前配置的两个声明包字段、包列表与警告。包列表 SHALL 合并本机目录、共享安装、项目清单、直接依赖及配置的自管包，标明来源、兼容修订、已装修订、依赖和选项的默认值、显式值及生效值
- **AND** 查询 SHALL 保留缺失包和原因，不联网、不解压、不写项目配置。未带 `--json` 的命令保持原文本行为
- **WHEN** 编辑器以工作区根目录同时作为 `--workspace` 和 `--project`，而该目录只配置子项目
- **THEN** 结果 SHALL 仅列出该根内的候选项目，不默认写入根目录。后续操作 SHALL 使用相同的 `--workspace` 和选定的 `--project`，按工作区根配置验证归属，忽略子项目的再次拆分并拒绝非项目目录

#### Scenario: VS Code 管理项目声明包
- **WHEN** 用户从命令面板或 Lua 文件右键菜单打开 `lua.addon_manager.open`
- **THEN** 扩展 SHALL 优先定位当前文件所在的最内层项目，无法确定且有多个候选时要求选择。界面支持按名称搜索，按当前项目或已安装筛选，查看直接依赖和引用方，预览声明包配置
- **WHEN** 用户启用、停用、补齐、更新、刷新目录或修改选项
- **THEN** 扩展 SHALL 调用 LuaLS 声明包命令并重新读取实际结果，不依赖 Git，不覆盖未保存的项目配置。停用保留包文件和选项，仍被引用的依赖保持加载
- **AND** 已运行的语言服务器 SHALL 在获知共享包补齐或切换修订后，重载引用不同修订或缺少该共享包的项目。自管同名包不受共享更新影响

#### Scenario: 浏览和检索声明包
- **WHEN** 在 VS Code 管理器中浏览或搜索包
- **THEN** 列表 SHALL 纵向连续滚动，支持按名称、描述、标签和已索引的 API 名查找，跳转依赖时定位所选项。仅在本机共享包的最新兼容修订高于已装修订时标记可更新，显示当前修订与目标修订并允许筛选
- **AND** 本机索引中的补充资料 SHALL 与适用修订的归档摘要一致，不得套用到同名自管包。CLI 搜索同样支持描述、标签和已索引的 API 名

#### Scenario: 预览启停与安装位置
- **WHEN** 选择一个包或编辑选项
- **THEN** 管理器 SHALL 可切换查看当前配置和操作后的声明包配置。只读快照通过 `afterToggle` 给出启停后的本层清单，空清单表示删除该配置。对父级已指定的选项，恢复默认时预览与写入均使用空值撤销继承
- **WHEN** 用户通过安装按钮的下拉菜单选择项目根目录或其子目录作为安装父目录
- **THEN** 管理器 SHALL 自动追加一层包名，在确认前显示最终子目录和选项。例如为 Penlight 选择已有其他包的 `libs` 目录时，预览中的 `path` 为 `./libs/penlight`。取消选择不写配置或复制文件
- **AND** 只有确认安装时才将最终子目录传给 `--path`。CLI SHALL 继续将该参数视为完整目标路径。父目录可以非空，目标子目录必须不存在或为空，已有文件不得覆盖。常规安装继续使用本机共享副本，已有自管路径的包继续沿用该路径
- **AND** 对已知选项 SHALL 显示当前值和默认值，首次安装可一并设置，已启用的包在用户确认后保存修改

#### Scenario: 从项目子目录执行声明包命令
- **GIVEN** 普通项目使用 `game/.luarc.jsonc`，下级目录没有其他项目配置
- **WHEN** 用户在 `game/src/ui` 执行 `luals addon install penlight`
- **THEN** 命令 SHALL 从当前目录向上查找项目配置，在 `game/.luarc.jsonc` 中启用 Penlight，不在子目录或同目录另建一份配置
- **AND** 同一目录的配置选择 SHALL 与语言服务一致，优先 `.luarc.json`，缺少时使用 `.luarc.jsonc`。修改时 SHALL 保留与本次操作无关的配置和注释

#### Scenario: 拆分项目中只修改所属子项目
- **GIVEN** `game/.luarc.json` 通过 `workspace.folders` 列出 `client` 和 `server`，客户端尚无自己的配置文件
- **WHEN** 用户在 `game/client/src` 执行 `luals addon install penlight`
- **THEN** 命令 SHALL 识别所属项目为 `game/client`，在 `game/client/.luarc.json` 中启用 Penlight，不改根配置或服务端配置
- **AND** 多个列出的项目嵌套时 SHALL 遵循[最内层项目归属规则](../workspace-context/spec.md#requirement-父工作区自动排除嵌套工作区)，不受列表顺序影响

#### Scenario: 在不属于子项目的拆分根目录运行安装
- **GIVEN** `game/.luarc.json` 只列出 `client` 和 `server` 两个项目，`game` 自身不属于任何一个项目
- **WHEN** 用户在 `game` 执行 `luals addon install` 或 `luals addon install penlight`，未指定 `--project`
- **THEN** 两种命令 SHALL 都提示使用 `--project` 选择目标并以非零状态退出，不安装或复制文件，不改动项目配置，不自动遍历全部子项目
- **AND** 在该目录执行卸载或修改包选项时也 SHALL 要求显式选择项目
- **WHEN** 用户分别执行 `luals addon install --project ./client` 和 `luals addon install --project ./server`
- **THEN** 每次 SHALL 只按指定项目的有效清单补齐本机缺包，保留各项目的配置和用户维护的目录

#### Scenario: 显式指定目标项目
- **GIVEN** `game` 拆分为客户端和服务端
- **WHEN** 用户在 `game` 执行 `luals addon install penlight --project ./client`
- **THEN** 命令 SHALL 优先使用显式指定的项目目录。安装、卸载、查看和调整选项、更新及按清单补装 SHALL 对同一目标项目生效

#### Scenario: 命令参数相对当前目录，配置路径相对配置文件
- **GIVEN** 用户位于 `game/client/src`，目标项目为 `game/client`
- **WHEN** 执行 `luals addon install penlight --path ./libs/penlight`
- **THEN** 命令 SHALL 将声明包放入 `game/client/src/libs/penlight`，在客户端配置中将 `path` 保存为相对路径 `./src/libs/penlight` 或其等价形式
- **WHEN** 用户从同一位置执行 `luals addon install TeamSDK --project .. --from ../../TeamSDK`
- **THEN** 命令 SHALL 为 `game/client` 引用 `game/TeamSDK`，写入相对于客户端配置目录的 `../TeamSDK`
- **AND** `--project`、`--from` 和 `--path` 的相对参数 SHALL 全部从调用时的工作目录解析。自动识别或显式选择项目 SHALL NOT 改变这些参数的起点

#### Scenario: 点名安装和按清单补装
- **WHEN** 用户执行 `luals addon install penlight`
- **THEN** 命令 SHALL 按[各包的来源](../configuration-inheritance/spec.md#scenario-同一项目逐包选择声明来源)加载 Penlight 和直接声明依赖，补齐本机缺包并将 Penlight 记入当前项目的显式清单
- **WHEN** 其他开发者在相同项目中执行 `luals addon install`
- **THEN** 命令 SHALL 只补齐本机缺包，不更新已有副本、写入用户指定的包目录或改写项目清单

#### Scenario: 默认安装先复用已解压副本，再查随附声明，最后下载
- **GIVEN** 命令未通过 `--from` 指定来源，项目也没有需要沿用的用户维护路径
- **WHEN** 用户点名安装或按项目清单补装
- **THEN** 对每个所需的受管包，命令 SHALL 优先复用已经解压的兼容副本。缺少时再查找[当前 LuaLS 随附的声明](../configuration-inheritance/spec.md#scenario-全量离线版-luals-自带适配本版本的全部声明包)，按需解压构建时选定的修订。两处都没有兼容副本且允许联网时才按本机索引下载
- **AND** 直接依赖 SHALL 分别按自己的来源处理。指定 `--path` 时，点名包的取得顺序不变，独立副本仍放入用户指定的目录
- **AND** 用户显式指定的 `--from` 和配置中沿用的 `path` SHALL 继续使用对应的本地目录，路径缺失不得触发对同名官方包的替代安装

#### Scenario: 安装沿用本机目录索引
- **GIVEN** 允许联网，已解压副本和当前 LuaLS 随附的内容都不能提供兼容的 Penlight，当前本机索引指向包含旧版 Penlight 的官方发布批次，线上已有新批次
- **WHEN** 用户执行 `luals addon install penlight` 或按项目清单补装
- **THEN** 命令 SHALL 按本机索引从[对应发布批次](../configuration-inheritance/spec.md#scenario-独立发布官方声明包)取得缺少的包。没有已获取的索引时使用 LuaLS 随附的索引
- **AND** 安装 SHALL NOT 自动刷新索引、改从最新批次下载同名包或升级已安装且兼容的副本
- **WHEN** 用户打开项目、刷新项目配置或本机索引中查不到所需的新包
- **THEN** LuaLS SHALL NOT 自动请求最新目录。允许联网但查不到默认来源的包时 SHALL 提示可先执行 `luals addon refresh`，不影响 `--from` 直接指定的来源

#### Scenario: 在无法访问官方在线源时使用本地包
- **GIVEN** 用户已将 TeamSDK 的完整声明包放在本地，所需直接依赖均可在本地取得
- **WHEN** 用户执行 `luals addon install TeamSDK --from ../TeamSDK`
- **THEN** 命令 SHALL 直接按本地包目录处理，无需请求官方索引或下载同名附件。带 `--path` 时仍可从该目录复制一份独立副本
- **AND** 首版 SHALL NOT 提供自定义在线源或镜像切换。`--from` 用于指定本地声明包目录，不接收远程仓库或下载地址
- **AND** 该包的直接依赖 SHALL 仍按各自的来源处理，不根据主包的 `--from` 自动推导或更改依赖来源

#### Scenario: 安装来源和目的地分开指定
- **WHEN** 用户点名安装新包，没有指定 `--from`
- **THEN** 命令 SHALL 默认从 LuaLS 的包目录取得该包，优先复用本机已有的兼容副本，缺少时按[当前 LuaLS 的兼容要求](../configuration-inheritance/spec.md#scenario-官方索引保留各包的历史兼容版本)取得。未指定 `--path` 时使用本机共享副本
- **AND** `--from` SHALL 指定声明包来源，`--path` SHALL 指定放置独立副本的目的地。两者均可与 `--option` 组合使用
- **AND** 重新启用已配置路径的包或仅调整选项时，未传入 `--from` 和 `--path` SHALL 沿用该项目保留的来源

#### Scenario: 直接引用团队维护的声明包
- **GIVEN** `../TeamSDK` 包含团队维护的完整声明包，LuaLS 的包目录中没有该包
- **WHEN** 用户执行 `luals addon install TeamSDK --from ../TeamSDK`
- **THEN** 命令 SHALL 显式启用 TeamSDK，将引用目录记入 `workspace.addonOptions.TeamSDK.path`，无需复制包文件或另行安装本机副本
- **AND** 多个项目 SHALL 能共用该目录，更新其中的声明后各项目可以直接使用变更，无需重新安装
- **AND** 显式指定的来源无效时，命令 SHALL 指明来源并保留原配置，SHALL NOT 改从 LuaLS 的包目录取得同名包

#### Scenario: 从团队库复制独立副本
- **GIVEN** `../TeamSDK` 是已有声明包，项目内没有 `./libs/TeamSDK`
- **WHEN** 用户执行 `luals addon install TeamSDK --from ../TeamSDK --path ./libs/TeamSDK`
- **THEN** 命令 SHALL 从指定来源复制完整声明包到目的地。成功后显式启用并将目的地记为 `workspace.addonOptions.TeamSDK.path`，保留原目录及其文件
- **AND** 项目 SHALL 只使用目的地的文件，不要求保留来源目录或持续同步来源的修改

#### Scenario: 安装时指定路径和功能选项
- **GIVEN** 项目中还没有 `./libs/penlight`，本机尚未安装 Penlight
- **WHEN** 用户执行 `luals addon install penlight --path ./libs/penlight --option globals=true`
- **THEN** 命令 SHALL 取得 Penlight 的完整声明包，按包清单校验选项，将其展开到指定目录。包清单位于 `./libs/penlight/config.json`，声明文件可直接纳入版本管理
- **AND** 安装成功后 SHALL 将 `penlight` 加入 `workspace.addons`，在 `workspace.addonOptions.penlight` 中保存 `path` 和布尔值 `features.globals`。此后该目录遵循[用户维护的路径规则](../configuration-inheritance/spec.md#scenario-用户维护指定路径的包)
- **AND** 未指定的选项 SHALL 保留，重复安装不重复添加包名。安装失败 SHALL NOT 改变项目配置

#### Scenario: 安装目标不会自动成为来源
- **GIVEN** `./libs/penlight` 内已有文件，即使该目录包含有效的声明包
- **WHEN** 用户指定 `--path ./libs/penlight` 作为安装目的地
- **THEN** 命令 SHALL NOT 覆盖已有文件或仅因目的地存在声明包就将它当成本次安装的来源
- **AND** 无法放入完整声明包时 SHALL 指出冲突目录，保留原文件和项目配置

#### Scenario: 将本机声明包安装到指定目录
- **GIVEN** 项目正在使用本机共享的 Penlight，已配置部分 `features`，目标目录尚不存在
- **WHEN** 用户执行 `luals addon install penlight --path ./libs/penlight`
- **THEN** 命令 SHALL 将本机共享目录中该项目当前使用的兼容修订完整复制到指定目录，不升级版本，保留本机副本及该项目的功能选项
- **AND** 命令 SHALL 在复制成功后切换该包的 `path`，其他项目继续使用原来源。此前仅作为依赖启用的包被点名安装时 SHALL 成为显式选择

#### Scenario: 指定安装路径只针对点名的包
- **GIVEN** Penlight 直接依赖 LuaFileSystem
- **WHEN** 用户执行 `luals addon install penlight --path ./libs/penlight`
- **THEN** 命令 SHALL 只将 Penlight 放到指定目录并列出其直接依赖 LuaFileSystem，依赖仍按[各自的来源安装和加载](../configuration-inheritance/spec.md#scenario-安装并加载直接声明依赖)
- **AND** 命令 SHALL NOT 将依赖一起复制到项目、改写依赖的路径和选项或仅因依赖关系把它加入显式清单

#### Scenario: 安装时一次设置多个选项
- **GIVEN** `../TeamSDK` 的包清单将 `label` 和 `prefix` 声明为字符串
- **WHEN** 用户执行 `luals addon install TeamSDK --from ../TeamSDK --option label=map=main --option prefix=001`
- **THEN** 每个 `--option` SHALL 在第一个等号处分隔选项名和值，按[选项声明](#scenario-按声明类型解析-addon-选项值)分别保存字符串 `map=main` 和 `001`，将 `path` 指向 `../TeamSDK`
- **AND** 任一选项无效时，命令 SHALL 指出包、选项和原因，保持项目原有的启用清单、路径和所有选项不变

#### Scenario: 卸载声明包
- **WHEN** 用户执行 `luals addon uninstall penlight`
- **THEN** 命令 SHALL 移除当前项目对 Penlight 的显式选择，保留该包的 `path` 和 `features`，按[启用来源](../configuration-inheritance/spec.md#scenario-卸载时保留显式启用和多个包共用的依赖)保留仍需启用的依赖，不删除本机或用户维护的包文件

#### Scenario: 卸载与共享副本的自动清理分开
- **WHEN** 用户移除项目最后一个显式启用的包，或项目不再依赖某一包
- **THEN** 命令 SHALL 保留本机安装，使其他项目仍可离线使用。首版不提供手动删除本机共享安装的命令
- **AND** 更新后的旧修订只按[完整替代条件](../configuration-inheritance/spec.md#scenario-自动淘汰已被完全替代的本机修订)和[跨进程使用状态](../configuration-inheritance/spec.md#scenario-旧修订仍被其他进程使用)自动淘汰

#### Scenario: 独立刷新本机声明包目录
- **GIVEN** 用户处于项目外，或位于未选择子项目的拆分根目录
- **WHEN** 用户执行 `luals addon refresh`
- **THEN** 命令 SHALL 从官方发布渠道刷新本机索引，无需指定 `--project`，SHALL NOT 下载包附件、安装或更新已安装的声明包、修改项目配置
- **AND** 后续使用默认来源的安装 SHALL 按刷新后的索引补齐缺包，已有副本仍然保留

#### Scenario: 点名更新和按项目更新
- **GIVEN** 当前项目使用 LuaLS 管理的 Penlight 和 LuaSocket，另一个项目独有的包也已安装，命令允许联网且官方在线源可用
- **WHEN** 用户执行 `luals addon update penlight`
- **THEN** 命令 SHALL 刷新本机目录并仅检查点名包的更新，其他包保持原样
- **WHEN** 用户执行 `luals addon update`
- **THEN** 命令 SHALL 刷新本机目录并检查当前项目使用的受管包，SHALL NOT 仅因其他包也已在本机安装就更新它们
- **AND** 两种命令 SHALL 只取得所需的变更包，保留项目启用清单和选项。更新本机共享副本后，复用该副本的其他项目也会使用更新的声明，[需要其他兼容修订的 LuaLS](../configuration-inheritance/spec.md#scenario-两版-luals-共用本机安装目录) 仍可使用原有副本

#### Scenario: 主动更新优先在线，连接失败时使用随附声明
- **GIVEN** 本机已有兼容修订 1，当前全量离线版 LuaLS 自带修订 2，官方在线源提供修订 3，三者都兼容且依次更新
- **WHEN** 用户执行 `luals addon install penlight`
- **THEN** 命令 SHALL 复用修订 1，不为检查更新而联网
- **WHEN** 用户允许联网，执行 `luals addon update penlight` 或按项目更新
- **THEN** 命令 SHALL 优先在线刷新索引并取得修订 3。官方在线源无法连接时 SHALL 改用随附的修订 2，不要求用户重复执行
- **AND** 随附内容没有更高且兼容的修订时 SHALL 保留已有副本，SHALL NOT 将其降级为较早的声明

#### Scenario: 安装和更新时显式禁止联网
- **WHEN** 用户为 `luals addon install` 或 `luals addon update` 指定 `--offline`，无论是否点名包
- **THEN** 命令 SHALL 跳过在线目录刷新和下载，禁止为主包或任何直接依赖发起网络请求。使用全量版的随附声明无需此参数
- **AND** 安装 SHALL 复用已解压的兼容副本或从当前 LuaLS 的随附内容补齐。更新 SHALL 使用随附内容中较新的兼容修订，并保留已有的相同或较新副本
- **AND** 必需的声明或直接依赖在本地没有兼容副本时，命令 SHALL 指明缺失的包并以非零状态退出，不得改用在线来源

#### Scenario: 禁止联网且本地缺少所需声明时提示全量离线版 LuaLS
- **GIVEN** 用户使用轻量版 LuaLS，本机缺少 Penlight 的直接依赖 LuaFileSystem
- **WHEN** 用户执行 `luals addon install penlight --offline`
- **THEN** 命令 SHALL 指出缺少 `luafilesystem` 以及它是 `penlight` 的直接依赖，提示获取适用于当前平台的全量离线版 LuaLS 并用它重试。下载指引 SHALL 指向[扩展仓库的 GitHub Release](https://github.com/LuaLS/vscode-lua/releases)中包含服务器的完整发行物，SHALL NOT 要求另取或手动放置声明归档
- **AND** 缺少主包时 SHALL 同样给出提示。当前已是全量离线版但不包含该包时 SHALL 指出该版本未提供所需声明，避免引导用户重复安装同一版本
- **AND** 命令 SHALL NOT 建议在线刷新索引、发起网络请求或自动打开浏览器
- **AND** 显式 `--from` 或项目自管 `path` 不可用时 SHALL 指出对应本地目录，不得改用随附的同名声明

#### Scenario: 下载内容损坏时保留现有安装
- **GIVEN** 本机已有可用修订或项目已有有效配置
- **WHEN** 取得的索引不符合声明包格式，或待安装附件与索引记录不符、无法完整解压、包含越界路径
- **THEN** 对应操作 SHALL 失败并报告原因，不用无效索引替换本机索引，不发布不完整的安装，不删除原有可用修订，不向目标目录外写入包内容
- **AND** 安装失败 SHALL 保留原有项目选择和选项

#### Scenario: 更新保留用户维护的声明
- **GIVEN** 项目同时使用本机共享包和指定了 `path` 的声明包
- **WHEN** 用户执行 `luals addon update` 或点名更新指定了 `path` 的包
- **THEN** 命令 SHALL 只更新由 LuaLS 管理的本机包。用户维护的目录 SHALL 保持原样

#### Scenario: 查看与修改当前项目的声明包选项
- **WHEN** 用户执行 `luals addon option penlight` 或 `luals addon option penlight globals`
- **THEN** 前者 SHALL 列出该包的选项，后者 SHALL 只展示指定选项。输出 SHALL 区分类型、默认值、显式设置和生效值
- **WHEN** 用户执行 `luals addon option penlight globals true` 或 `luals addon option penlight globals --reset`
- **THEN** 前者 SHALL 将布尔选项设为开启，后者 SHALL 清除该选项的显式值以恢复默认。两者 SHALL 只改变[当前项目的选项](../configuration-inheritance/spec.md#scenario-包清单与项目选项分别保存)，无需重新安装

#### Scenario: 按声明类型解析 Addon 选项值
- **GIVEN** 包声明了字符串、布尔、数字和枚举选项
- **WHEN** 用户通过位置参数或 `--value=` 提供一个值
- **THEN** 两种形式 SHALL 按选项声明使用相同的转换规则。字符串保留程序收到的原文，布尔值识别 `true` 和 `false`，数字按数值转换，枚举按候选的类型和取值校验
- **AND** 对字符串选项，`true` 和 `001` SHALL 分别保留为文本 `true` 和 `001`。`--value=--reset` SHALL 保存字符串 `--reset`。`--value=` SHALL 表示显式空字符串
- **AND** CLI SHALL NOT 要求终端将 Lua 字符串的引号作为参数内容传入，也不得执行输入的表达式

### Requirement: 生成和更新项目文档

`--doc` SHALL 导出项目的全局声明和公开类型，生成 `doc.json`、`doc.md`，支持 `--doc-out-path` 指定目录。文档 SHALL 保存原项目路径以供更新。导出格式以 V4 的声明和类型信息为准，不要求兼容 V3 的 `doc.json` 字段结构或自定义导出脚本。

#### Scenario: 按命名空间筛选文档

- **WHEN** 用 `--doc-filter App.Tools` 生成文档
- **THEN** JSON 和 Markdown SHALL 仅导出名称等于 `App.Tools` 或以 `App.Tools.` 开头的全局变量和公开类型章节及其成员，按字面区分大小写。没有匹配章节时 SHALL 保留更新配置
- **AND** `luals.config` SHALL 保存项目路径和选用的命名空间。`--doc-update` 未指定过滤条件时沿用保存值，显式指定时使用并保存新值。首次导出不筛选时输出保持不变
- **AND** 缺少参数值、空白和空的名称段 SHALL 使命令返回参数错误，不覆盖已有文档

#### Scenario: 导出声明来源和弃用标记

- **WHEN** 子类继承父类成员或定义自己的同名方法
- **THEN** `doc.json` 的类成员 SHALL 在归属明确时用 `className` 记录声明类，筛选到子类时仍保留父类来源
- **AND** 全局变量定义、全局字段写入及来源唯一的类成员 SHALL 用布尔值 `deprecated` 记录声明上的 `@deprecated` 标记。普通描述中提到标记不算弃用，多来源合并且无法确定的标记 SHALL 省略

#### Scenario: 导出函数的自定义标记

- **WHEN** 全局函数、全局表的函数写入或来源唯一的类方法绑定了 `@tag`
- **THEN** `doc.json` 的对应定义或字段 SHALL 使用 `tags` 数组按源码顺序导出标记的 `name` 与 `text`，保留重复名称和参数内部空格，无参数时文本为空字符串
- **AND** 继承的方法 SHALL 使用实际声明的标记，子类覆写后只读取新声明。未标记、来源不唯一、普通注释提及标记或单纯转存已有函数时 SHALL 省略 `tags`

#### Scenario: 导出枚举的说明、来源与成员

- **WHEN** 项目用 `@enum` 或 `@enum (key)` 为构造表声明公开枚举
- **THEN** JSON 类型 SHALL 保留别名的联合类型和名称范围，成员放在该类型的 `fields` 下，值枚举显示成员值，键枚举显示键本身
- **AND** JSON 和 Markdown SHALL 保留枚举说明和各成员自己的行尾或紧邻上方说明，不能把前一项的行尾说明算作下一项的说明
- **AND** 全局枚举表的变量声明 SHALL 与类型声明分别保留

#### Scenario: 导出类的运算符声明

- **WHEN** 公开类的注解组含有一个或多个 `@operator` 声明
- **THEN** JSON 类型的 `operators` SHALL 按声明顺序保留每个运算符的名称、源文件、范围、原始注解和显式签名，允许同名重载
- **AND** Markdown SHALL 在所属类下显示这些注解，不得混入相邻类的声明

#### Scenario: 类方法保留可再处理的原始链接
- **WHEN** 项目导出存在唯一可见定义的类方法，方法注释包含 `@see` 或 `lua://` 链接
- **THEN** JSON 字段的 `rawdesc` SHALL 保留原始注释和链接，`desc` 与 Markdown SHALL 保留说明文字中的链接
- **AND** 无注释或有多个不同定义的字段 SHALL NOT 借用相邻声明或任选一个来源的注释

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
