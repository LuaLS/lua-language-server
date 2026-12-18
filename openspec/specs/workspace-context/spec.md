# 工作区划分、共享源码与依赖库

## Purpose

用户可以在编辑器中打开整个项目，指定需要独立分析的目录。多个工作区可以共同使用项目源码和依赖库，各自独立分析文件和调用方。用户可以切换编辑时的运行环境，并在重命名共享声明时一并更新各项目的引用。

## Requirements

### Requirement: 拆分后只创建显式列出的项目工作区

客户端工作区根目录的 `.luarc.json` 或 `.luarc.jsonc` SHALL 支持通过 `workspace.folders` 字符串数组列出项目目录。相对路径 SHALL 以声明该列表的配置文件所在目录为基准。拆分后，语言服务 SHALL 只为列出的目录创建项目工作区，SHALL NOT 自动为剩余文件创建兜底工作区。各工作区 SHALL 独立分析自己的项目和挂载的库。

#### Scenario: 同一目录只对应一个项目工作区
- **GIVEN** `project/.luarc.json` 将 `workspace.folders` 设为 `["./server", "./client", "./server/"]`，并用 `[./tools]` 指定目录设置
- **WHEN** 语言服务按规范化的目录 URI 确定工作区
- **THEN** 语言服务 SHALL 只创建一个 `project/server/` 工作区和一个 `project/client/` 工作区
- **AND** `[./tools]` 路径规则 SHALL NOT 创建 `project/tools/` 工作区

#### Scenario: 两个项目挂载同一份共享库
- **GIVEN** 客户端打开 `project/`，根配置只列出 `server/` 和 `client/`，两者均挂载 `shared/`
- **WHEN** 语言服务加载项目
- **THEN** 语言服务 SHALL 只创建 `server/` 和 `client/` 两个项目工作区
- **AND** 直接打开 `shared/utils.lua` 时，用户 SHALL 能在这两个工作区之间切换编辑上下文

#### Scenario: 直接打开未列出目录中的文件
- **GIVEN** `tools/` 在所有列出的工作区目录之外，也没有被任何工作区挂载
- **WHEN** 语言服务加载拆分后的项目
- **THEN** 项目扫描 SHALL NOT 包含 `tools/`
- **WHEN** 用户直接打开 `tools/build.lua`
- **THEN** 语言服务 SHALL 以单文件模式处理该文件，SHALL NOT 因此扫描整个 `tools/`

#### Scenario: 显式补充工作区
- **GIVEN** 用户在原有 `server/` 和 `client/` 之外将 `tools/` 加入工作区列表
- **WHEN** 语言服务按新配置加载项目
- **THEN** 语言服务 SHALL 将 `tools/` 作为第三个独立工作区进行项目分析

### Requirement: 文件加载路径按调用方项目工作区解析

语言服务 SHALL 支持通过 `workspace.dofileRoots` 有序配置文件搜索目录，允许挂载项目以外的库目录。相对路径的搜索 SHALL 先按列表顺序查找，再查调用方当前项目工作区的根目录。文件路径补全、悬浮、跳转和返回类型推断 SHALL 使用同一搜索顺序。

#### Scenario: 文件搜索目录优先于项目根目录
- **GIVEN** 配置的两个目录和项目根目录都有 `config/game.lua`
- **WHEN** 通过文件加载函数查询该相对路径
- **THEN** 第一个配置目录中的文件 SHALL 排在首位，返回类型推断 SHALL 使用首个匹配文件

#### Scenario: 拆分工作区后在各自根目录查找
- **GIVEN** 客户端目录已拆分为 `server` 和 `client` 两个项目，配置的搜索目录中没有匹配文件
- **WHEN** 两个项目分别使用相同的相对路径加载文件
- **THEN** 各项目 SHALL 分别在自己的项目根目录中查找，SHALL NOT 自动回退到客户端目录或另一个项目

### Requirement: 自动预加载保留文件数量和单文件大小限制

语言服务 SHALL 保留 `Lua.workspace.maxPreload` 和 `Lua.workspace.preloadFileSize`，默认值分别为 5000 个文件和 500 KB。两项限制 SHALL 只约束服务端自主扫描时的预加载。客户端主动打开文件时，语言服务 SHALL NOT 仅因达到预加载上限而拒绝分析该文件。

#### Scenario: 超出文件数上限时稳定选择文件
- **GIVEN** 同一项目的文件、挂载和有效配置保持不变，符合预加载条件的文件数超过 `workspace.maxPreload`
- **WHEN** 重复扫描，目录枚举顺序或并发读取和解析的完成顺序不同
- **THEN** 自动预加载的文件集合 SHALL 保持一致，且数量 SHALL NOT 超过配置上限

#### Scenario: 客户端主动打开未被预加载的文件
- **GIVEN** 一个普通项目文件因超过单文件大小限制或文件数已达上限而未被预加载
- **WHEN** 客户端发送该文件的 `textDocument/didOpen`
- **THEN** 语言服务 SHALL 按正常打开流程处理该文件，用户无须提高预加载上限

### Requirement: 主动打开被忽略文件时隔离语义并继承配置

工作区 SHALL NOT 因为客户端打开或编辑其忽略的文件而将文件发布到该工作区的 VM。没有其他有效项目归属的被忽略文件 SHALL 按文件创建独立 Scope 和 VM，沿用忽略它的工作区对该文件生效的配置，包括路径规则。独立 Scope SHALL 加载相应的标准库和公共工具类型，SHALL NOT 扫描项目源码或挂载该工作区的 `workspace.library` 和 `workspace.shared`。

#### Scenario: 同时打开同一忽略目录下的两个文件
- **GIVEN** 工作区忽略 `vendor/`，其中 `a.lua` 和 `b.lua` 分别定义不同的全局变量和类型
- **WHEN** 客户端依次打开这两个文件并编辑其中一个
- **THEN** 每个文件 SHALL 支持自身的悬浮、补全和定义跳转，项目和另一个独立文件 SHALL 看不到该文件贡献的声明
- **AND** 关闭其中一个文件后 SHALL 释放其单文件 Scope，另一个文件的查询 SHALL 继续可用

#### Scenario: 保留工作区专门为忽略文件设置的规则
- **GIVEN** 工作区指定 Lua 版本、非标准语法和 `diagnostics.ignoredFiles`，并通过路径规则调整被忽略文件的诊断
- **WHEN** 用户打开该文件
- **THEN** 独立 Scope SHALL 使用该路径的有效语法和诊断配置，仍按被忽略文件判断诊断是否启用
- **AND** 这些配置 SHALL NOT 使项目、共享源码或依赖库的声明进入该文件的 VM

### Requirement: 会话汇总所有线程的 Lua 堆

状态栏、状态日志和命令行会话状态 SHALL 使用相同的 Lua 堆统计口径，合计当前主 Lua VM 和全部存活工作线程最近上报的 Lua 堆。进程常驻内存 SHALL 在平台支持时单列，SHALL NOT 与 Lua 堆相加。

#### Scenario: 常驻工作线程
- **WHEN** 后台建立线程、完成请求或处理无需回包的通知
- **THEN** 线程 SHALL 上报当前 Lua 堆大小，成功和失败的任务都应更新。统计消息 SHALL NOT 改变原有请求的返回值和等待计数

#### Scenario: 临时诊断线程
- **WHEN** 一次性诊断线程正在工作
- **THEN** 它 SHALL 在工作期间更新内存值，线程退出、取消后完成回收或服务关闭时 SHALL 移除该线程的读数

#### Scenario: 默认展示内存
- **WHEN** 用户悬浮 VS Code 状态栏或查看 `luals status` 的默认文本
- **THEN** Lua 内存 SHALL 只显示合计值，不拆分主线程和工作线程。进程常驻内存仍单独显示
- **AND** VS Code 状态栏提示 SHALL 把两项内存分别舍入到整数 MiB。原始字节数以及命令行、日志的精度 SHALL 保持不变

#### Scenario: 查询会话内存
- **WHEN** 查看 `luals status --json`
- **THEN** 每个支持内存上报的会话 SHALL 单独返回 `memory.luaBytes` 和 `memory.threads`，前者等于后者各项字节数之和。一次查询 SHALL NOT 要求所有工作线程停止工作、唤醒阻塞读取或强制垃圾回收

### Requirement: 状态栏按名称显示内置库和随附库

工作区悬浮列表 SHALL 用目录名展示生成的标准库，用库名展示 LuaLS 安装目录下的依赖库。项目根目录和外部库 SHALL 保留完整路径。简化名称 SHALL 仅影响展示。

#### Scenario: 同时挂载内置库和外部库
- **WHEN** 工作区包含内置标准库、LuaLS 目录下的 `3rd/bee.lua/meta` 和外部依赖库
- **THEN** 标准库 SHALL 显示生成目录名，随附库 SHALL 显示 `bee.lua`，外部库 SHALL 显示完整路径

### Requirement: VS Code 状态栏汇总独立文件

状态栏启用时，VS Code 工作区列表 SHALL 将所有单文件 Scope 合并展示在一个“独立文件”分类中。分组 SHALL 仅影响展示，SHALL NOT 合并不同文件的配置、Scope 或 VM。

#### Scenario: 被忽略文件与工作区外文件同时打开
- **WHEN** 同时打开一个被忽略文件和一个不属于任何工作区的文件
- **THEN** 状态栏 SHALL 只显示一个“独立文件”分类，普通项目 SHALL 仍分别列出
- **WHEN** 逐个关闭这些独立文件
- **THEN** 只要还有独立文件，分类 SHALL 保留，最后一个独立文件关闭后 SHALL 不再显示该分类

### Requirement: 父工作区自动排除嵌套工作区

同一份 `workspace.folders` 列出的目录存在嵌套关系时，项目文件 SHALL 归属于包含它的最内层工作区，与列表顺序无关。父工作区 SHALL 在项目扫描和后续文件变更处理中自动排除嵌套工作区的目录。该规则 SHALL 保留显式库挂载、目录配置继承和元编程的客户端工作区读取范围。

#### Scenario: 主项目和工具项目分别分析
- **GIVEN** 项目将 `workspace.folders` 设为 `[".", "./tools"]`，未配置忽略规则或库，`tools/build.lua` 定义工具专用的全局名和类型
- **WHEN** 分别从主项目和工具项目查询这些声明及工具模块
- **THEN** 工具项目 SHALL 能找到它们，主项目 SHALL NOT 收录这些声明或将工具模块纳入模块搜索
- **AND** `tools-extra/` 下的普通源码 SHALL 仍归主项目，交换列表顺序后归属 SHALL 保持不变

#### Scenario: 嵌套目录内出现新文件
- **GIVEN** 主项目已排除独立工作区 `tools/`，未挂载其中的库
- **WHEN** 在 `tools/` 下创建目录并新增或修改 Lua 文件
- **THEN** 工具项目 SHALL 更新对应声明，父工作区 SHALL NOT 将这些文件加入自己的项目索引

#### Scenario: 父工作区显式挂载嵌套工作区中的库
- **GIVEN** `tools/` 是独立工作区，主项目通过 `workspace.library` 挂载 `./tools/lib`
- **WHEN** 主项目查询 `tools/lib/` 和 `tools/build.lua` 中的声明
- **THEN** 主项目 SHALL 通过库看到 `tools/lib/` 的声明，SHALL NOT 自动收录 `tools/build.lua`
- **AND** 直接编辑 `tools/lib/` 内的文件时，编辑器 SHALL 优先使用 `tools/` 工作区

### Requirement: 显式区分共享源码与依赖库

语言服务 SHALL 将 `workspace.shared` 列出的目录作为项目共同维护的源码，将 `workspace.library` 列出的目录作为依赖库。每个挂载目录 SHALL 在使用它的工作区内作为独立的 Root 参与分析。挂载本身 SHALL NOT 创建新的项目工作区。共享源码 SHALL 支持参与重命名，依赖库 SHALL 保留原有的重命名限制。

#### Scenario: 两个项目共同维护源码并使用第三方依赖
- **GIVEN** 根配置将 `workspace.folders` 设为 `["./server", "./client"]`，`workspace.shared` 设为 `["./shared"]`，`workspace.library` 设为 `["./thirdparty"]`
- **WHEN** 语言服务加载项目
- **THEN** `server` 和 `client` SHALL 分别在自己的语义环境中分析 `shared/` 和 `thirdparty/`，项目工作区 SHALL 只有两个
- **AND** 对可重命名的声明执行 `prepareRename` 时，`shared/` 下的声明 SHALL 可用，`thirdparty/` 下的声明 SHALL 仍被拒绝

### Requirement: 共享源码的重命名覆盖各工作区中指向同一声明的引用

从共享声明或其引用发起重命名时，语言服务 SHALL 在各相关工作区分别核对语义绑定和命名冲突，将指向同一源码声明的编辑合并到一次请求的结果中。相同文件和范围的编辑 SHALL 只出现一次。仅名称相同而绑定不同的引用 SHALL NOT 被修改。

#### Scenario: 从服务端引用发起重命名
- **GIVEN** `shared/types.lua` 声明类型 `PlayerId`，服务端和客户端各有一处引用，客户端另有一个同名的局部变量
- **WHEN** 用户从服务端的类型引用将 `PlayerId` 重命名为 `AccountId`
- **THEN** 返回的编辑 SHALL 包含共享声明和两个项目的类型引用各一次，客户端的局部变量 SHALL 保持不变
- **AND** 从共享声明或客户端的同一类型引用发起相同操作时，编辑集合 SHALL 一致

#### Scenario: 另一工作区的冲突或依赖库保护阻止重命名
- **GIVEN** 共享声明在服务端可以改名，但客户端存在名称冲突，或完成重命名需要改写依赖库
- **WHEN** 用户从服务端请求重命名
- **THEN** 语言服务 SHALL 拒绝该次重命名，SHALL NOT 只返回部分工作区的编辑

### Requirement: 共享引用指向不同声明时由用户选择重命名范围

同一处共享引用在多个工作区指向不同声明时，从其中一个工作区的非共享源码发起重命名，语言服务 SHALL 提示用户选择修改范围，说明局部修改可能影响哪一端的引用。语言服务 SHALL 只返回用户所选范围内的完整编辑。各工作区引用同一份声明时 SHALL NOT 弹出此范围选择。

#### Scenario: 从服务端选择修改范围
- **GIVEN** `server/types.lua` 和 `client/types.lua` 分别声明 `PlayerId`，`shared/utils.lua` 的同一处类型引用在两端分别绑定到各自的声明
- **WHEN** 用户从服务端将 `PlayerId` 改为 `AccountId`
- **THEN** 提示 SHALL 提供「只改server」「server与shared」「全部」三个选项
- **AND** 选择「只改server」时 SHALL 只改服务端的声明及其在服务端的引用，保留共享源码和客户端的旧名
- **AND** 选择「server与shared」时 SHALL 同时修改服务端的声明和引用以及共享源码中的相关引用，保留客户端的旧名
- **AND** 选择「全部」时 SHALL 修改两端各自的声明与引用，共享引用只改一次，无关的同名符号保持不变

#### Scenario: 从客户端发起同样的操作
- **GIVEN** 同一处共享引用在 `server` 和 `client` 中分别指向各自的声明
- **WHEN** 用户从 `client` 发起重命名
- **THEN** 提示 SHALL 提供「只改client」「client与shared」「全部」，前两项 SHALL 保留 `server` 中的声明与引用

#### Scenario: 未确认或无法完成所选范围
- **WHEN** 用户关闭提示、未作有效选择，或等待期间相关快照失效
- **THEN** 语言服务 SHALL NOT 返回编辑
- **AND** 若无法完整生成用户所选范围的编辑，语言服务 SHALL 提示手动处理，SHALL NOT 自动改用较小范围

#### Scenario: 从共享位置发起联合重命名
- **GIVEN** 一处共享引用分别绑定到服务端和客户端的两份声明，两个工作区都能确定各自的声明和引用范围
- **WHEN** 用户从该共享位置发起重命名，语言服务支持本次联合修改
- **THEN** 编辑 SHALL 同时覆盖两端的声明和各自的引用，共享位置 SHALL 只修改一次
- **AND** 无论当前选择哪个工作区查看共享文件，联合修改的范围 SHALL 一致

### Requirement: 用户可切换共享文件的工作区

当同一文件通过 `workspace.shared` 或 `workspace.library` 被多个工作区挂载，且没有直接所属的项目工作区时，编辑器 SHALL 默认选用最先注册的匹配工作区，并允许用户查看和切换当前选择。悬浮、补全和诊断 SHALL 使用同一个选定工作区的有效配置和语义结果。

#### Scenario: 同一全局名称在两个工作区具有不同成员
- **GIVEN** `server` 和 `client` 依次注册并共同挂载 `shared/`，只有 `server` 为 `Game` 声明 `players`，只有 `client` 为它声明 `camera`
- **WHEN** 用户直接打开 `shared/utils.lua` 查询 `Game` 的成员
- **THEN** 默认的悬浮和补全 SHALL 体现 `server` 的声明，提供 `players` 而不混入 `camera`
- **AND** 用户切换到 `client` 后，无需修改或重新打开文件，悬浮和补全 SHALL 改用 `client` 的声明，提供 `camera` 而不混入 `players`

#### Scenario: 切换后不保留上一工作区的诊断
- **GIVEN** 同一文件在 `server` 中有一条诊断，在 `client` 中没有该诊断
- **WHEN** 用户从 `server` 切换到 `client`，文件内容和版本均未变化
- **THEN** 编辑器 SHALL 撤回该诊断，迟到的 `server` 结果 SHALL NOT 覆盖所选工作区的结果
- **AND** 切回 `server` 后 SHALL 重新显示该工作区的诊断

### Requirement: 共享源码按最先注册的工作区配置解码

同一 URI 的源码 SHALL 共用一份磁盘解码文本。若 `runtime.fileEncoding` 设置冲突，语言服务 SHALL 从当前使用该文件的工作区中选出最先注册的工作区，采用该工作区对文件生效的编码。读取完成顺序和编辑上下文切换 SHALL NOT 改变编码选择。

#### Scenario: 两个工作区指定不同的磁盘编码
- **GIVEN** `server` 和 `client` 依次注册，共同挂载 `shared/`，对 `shared/utils.lua` 的有效编码分别为 `utf16le` 和 `utf8`
- **WHEN** 首次加载或文件刷新时，两个工作区的读取以任意顺序完成
- **THEN** 两个工作区 SHALL 共用按 `utf16le` 解码的文本，并分别使用各自的 Lua 版本和语法配置
- **AND** `server` 撤销挂载后，剩余的 `client` SHALL 按 `utf8` 读取该文件

#### Scenario: 切换共享文件的编辑上下文
- **GIVEN** 多个工作区为同一文件指定了不同的磁盘编码
- **WHEN** 用户打开文件、修改内容并切换编辑工作区
- **THEN** 所有使用该文件的工作区 SHALL 直接使用客户端同步的文本，SHALL NOT 再次解码
- **AND** 文件关闭后，各工作区 SHALL 恢复使用按上述规则解码的磁盘文本

### Requirement: 共享文件的编辑同步到各工作区，语义分析保持独立

切换共享文件的编辑上下文 SHALL NOT 改变各工作区的挂载关系或分析环境。所有正在使用该文件的工作区 SHALL 继续接收该文件的文本变更。

#### Scenario: 编辑共享文件后分别查询调用方
- **GIVEN** 两个工作区从同一份库代码推断出的导出类型不同
- **WHEN** 用户选中 `client` 并修改共享文件，随后分别查询两个项目中的调用方
- **THEN** 两个工作区 SHALL 都使用修改后的文本，各自的推断结果 SHALL 与使用本工作区配置独立分析该文本的结果一致

### Requirement: 同一工作区的首次流分析可并行准备

启用工作区诊断时，服务端 MAY 在加载期间让解析线程暂存项目快照，在声明索引发布完成后并行构造文件内词法绑定、控制流与绑定诊断。各线程 SHALL 使用同一代签名写入候选和全局别名摘要。解析线程 SHALL NOT 执行用户元编程或发布诊断。并行准备 SHALL NOT 改变诊断结果、诊断失效范围或语义查询结果。

#### Scenario: 前台先请求尚未完成的文件
- **WHEN** 并行任务仍在建图，前台请求绑定、悬浮、补全或跳转
- **THEN** 前台 SHALL 能按需构造当前图，无需等待全部后台任务
- **AND** 后到结果 SHALL NOT 覆盖前台已建立的绑定或流图

#### Scenario: 同一配置的首诊已在运行
- **WHEN** 工作区就绪事件唤醒了等待中的诊断请求，随后触发加载完成事件
- **THEN** 后者 SHALL 复用当前配置修订号下已启动的工作区刷新，避免重复取消并重启首诊

#### Scenario: 在途结果过期或取消
- **WHEN** 文件快照或位置已替换、语义代次已变化、工作区重载或移除，或所属建图任务取消
- **THEN** 服务端 SHALL 拒绝过期结果，结束相应批次时释放暂存快照与未领取的原生数据
- **AND** 其他工作区的批次和已领取的有效列 SHALL 仍可使用

#### Scenario: 领取压缩列和按需回退
- **WHEN** 主线程接收后台图
- **THEN** 服务端 SHALL 只从所属批次领取压缩列，并保留写入对象键、共享前缀和读取归属的关联。首诊的两个读者 MAY 各自领取同一只读列
- **AND** 缺少宿主支持、仅配置一个解析线程或未获得完整结果时，服务端 SHALL 沿用按需建图

### Requirement: 首次工作区诊断可使用一次性辅助 VM

服务端 MAY 在工作区首诊中按文件分工。辅助 VM SHALL 复用当前工作区的配置、内置库版本信息、已发布声明及同代只读输入。每个文件的跨文件查询 SHALL 由同一 VM 完成。主线程 SHALL 保有诊断发布权，接收结果时合并诊断失效所需的查询依赖。

#### Scenario: 分工与本地回退
- **WHEN** 项目已完成并行建图并有足够的未打开文件可供分配
- **THEN** 主线程 MAY 将部分未打开且尚无本地刷新或缓存结果的工作区文件交给一次性辅助线程，同时继续本地诊断与前台查询
- **AND** 项目含需要执行的自定义元编程、工作区要求降低诊断速率、辅助输入不完整或辅助计算失败时 SHALL 沿用本地诊断

#### Scenario: 只接受当前版本的完整报告
- **WHEN** 辅助线程返回文件结果
- **THEN** 服务端 SHALL 核对配置、语义代次、元编程代次、文件诊断版本、快照身份、文档版本、打开会话及在途刷新
- **AND** 过期或缺失的结果 SHALL NOT 覆盖本地结果。仍需刷新时 SHALL 复用本地刷新入口

#### Scenario: 共享列与取消
- **WHEN** 工作区撤销首诊、重载、移除或结束辅助计算
- **THEN** 服务端 SHALL 撤销批次的后续读取并回收临时线程。已取得的共享列 SHALL 在其读者释放前保持有效
- **AND** 前台请求和取消 SHALL 可在后台诊断的安全点获得调度，无需等到当前文件的全部规则完成

### Requirement: 补全按可能贡献字段的来源筛选写入

全量枚举共享类字段时，服务端 MAY 通过直接全局接收者和隐式方法接收者的绑定筛选文件。筛选 SHALL 保留声明文件与尚未建图的可能来源，并按完整字段查询规则核对归属。

#### Scenario: 更新或撤销字段来源
- **WHEN** 文件被替换或移除，或同名局部变量和重绑环境改变写入的接收者
- **THEN** 后续补全 SHALL 仅返回当前声明可见的写入，保留隐式方法接收者提供的合法字段
- **AND** 同一补全请求内各字段 MAY 共用一次初始化表达式扫描，判断函数时 SHALL 保持各字段原有的写入顺序和求值规则

### Requirement: 工作区诊断分批释放求值缓存并按需恢复绑定图

工作区诊断 SHALL 按实际重新诊断的文件数分批释放可重算的求值结果。支持压缩的宿主 SHALL 在文件诊断完成后按列压缩适合存储的绑定和流分析数据，首次读取时仅恢复所需列。非完整的图、内置库和客户端已打开的文件 SHALL NOT 在此时压缩。压缩和分批回收 SHALL NOT 改变语义结果、查询依赖或诊断失效范围。

#### Scenario: 跨过诊断批次后继续查询已分析的文件
- **GIVEN** 一批文件已完成诊断，有后续文件依赖它们的类型或字段写入
- **WHEN** 工作区释放可重算的求值结果并回收内存
- **THEN** 仍存活的表 SHALL 保留来源，模块观察和语义代次 SHALL 保持有效
- **AND** 后续文件的诊断、悬浮、补全和定义查询 SHALL 与未释放时一致

#### Scenario: 恢复压缩列
- **GIVEN** 已完成流分析的文件含共享的读取归属和以写入对象为键的覆盖集合
- **WHEN** 查询再次访问相关列
- **THEN** 恢复后 SHALL 保持共享归属和写入对象的身份，未访问的列 SHALL 继续保持压缩
- **AND** 宿主缺少原生接口或编码不适用时 SHALL 直接保留普通表

#### Scenario: 复用报告和进行中的求值
- **WHEN** 工作区诊断复用了已有报告
- **THEN** 该文件 SHALL NOT 计入分批释放的文件数
- **AND** VM 有进行中的求值时 SHALL 跳过该 VM 的压缩及缓存释放

### Requirement: 文件监听轮询与线程消息唤醒独立调度

语言服务器 SHALL 每秒轮询一次已启用的底层文件监听器。无可运行工作时，主循环 SHALL 能阻塞等待线程消息或下一项到期工作。文件监听的轮询间隔 SHALL NOT 成为处理请求或线程回复前的固定等待时间。

#### Scenario: 两次文件检查之间收到消息
- **GIVEN** 主循环刚完成文件监听检查，正在等待下一项工作
- **WHEN** 输入线程收到编辑器请求或工作线程发回结果
- **THEN** 消息 SHALL 唤醒主循环，无需等到下一次文件检查
- **AND** 早于下一次文件检查到期的定时任务 SHALL 按自身期限调度

#### Scenario: 连续请求期间仍检查磁盘变更
- **WHEN** 语言服务器持续收到请求且底层监听器中有文件变更
- **THEN** 请求到达 SHALL NOT 重置文件检查期限，主循环 SHALL 在到期后获得调度时处理积累的文件事件

### Requirement: 语言服务器在空闲后合并执行全量垃圾回收

语言服务器完成工作区全量诊断，或编辑期间主线程 Lua 堆显著增长后，SHALL 在所有工作区完成加载、任务全部结束且连续空闲至少 5 秒后对主线程执行一次全量垃圾回收。持续空闲期间 SHALL NOT 周期性重复回收。空闲回收前，服务端 MAY 释放可重算的求值缓存，并重新压缩已恢复的低频绑定图列。回收 SHALL NOT 改变诊断版本、已发布的快照或有效诊断报告。

#### Scenario: 状态栏、状态日志和回收使用相同的空闲时长
- **GIVEN** 工作区正在加载、普通或后台回调仍在排队，或已启动的任务仍在执行或等待
- **WHEN** 语言服务器计算空闲时长
- **THEN** 状态栏、状态日志和回收判断 SHALL 一致使用零秒
- **AND** 上述工作均结束后 SHALL 从最近一次活动结束时开始计时，底层事件循环仍可在等待期间休眠

#### Scenario: 合并多个工作区的诊断完成通知
- **GIVEN** 一个工作区完成了全量诊断，另一个工作区仍在加载或限速等待下一份诊断
- **WHEN** 事件循环暂时没有排队的工作
- **THEN** 语言服务器 SHALL 继续等待所有加载和诊断任务结束
- **AND** 最后一个任务结束后若有新请求，空闲等待 SHALL 从新请求结束后重新计算
- **AND** 连续空闲达到要求后，语言服务器 SHALL 将这些工作区的回收合并为一次

#### Scenario: 空闲全量回收后尝试释放系统堆缓存
- **GIVEN** 宿主在支持系统堆回收的 Windows、使用 glibc 的 Linux 或 macOS 上运行
- **WHEN** 服务端完成一次空闲 Lua 全量回收
- **THEN** 服务端 SHALL 在本次回收后请求一次系统堆回收，SHALL NOT 另设定时任务或在同一次持续空闲中重复请求
- **AND** 系统未归还内存或调用失败时，服务端 SHALL 正常完成本轮空闲回收并继续处理请求

#### Scenario: 宿主不提供系统堆回收
- **GIVEN** 使用旧版宿主，或平台与分配器没有受支持的回收接口
- **WHEN** 服务端完成空闲 Lua 全量回收
- **THEN** 服务端 SHALL 跳过系统堆回收，保持原有的回收基准和空闲检查规则

#### Scenario: 诊断报告全部命中缓存
- **GIVEN** 已完成空闲回收，堆没有显著增长
- **WHEN** 客户端使用上次结果标识重新请求相同的工作区诊断
- **THEN** 语言服务器 SHALL 复用有效报告，SHALL NOT 因本次读取再安排一次全量回收

#### Scenario: 编辑期间堆显著增长
- **GIVEN** 编辑期间主线程 Lua 堆相对于启动或上次主动回收后显著增长
- **WHEN** 没有新的全量诊断，编辑结束且达到空闲条件
- **THEN** 语言服务器 SHALL 主动回收一次，并以回收后的堆大小作为下一次比较的基准
