# LuaLS 宿主运行时

## Purpose

规定 LuaLS 宿主根据目标架构和构建模式选择 Lua 5.5 源码补丁的规则，说明如何单独启用 Windows 的 PGO 构建，以及普通版和加速版需要共同保证的遍历、调试与协程中断行为。

## Requirements

### Requirement: 宿主可执行文件名

默认构建与发布包 SHALL 使用相同的宿主文件名。

#### Scenario: 启动语言服务器
- **WHEN** 用户从构建目录或解压后的发布包启动宿主
- **THEN** Windows 的可执行文件 SHALL 为 `bin/luals.exe`
- **AND** Linux 和 macOS 的可执行文件 SHALL 为 `bin/luals`

### Requirement: Windows ARM64 独立发行包

Windows ARM64 构建 SHALL 使用原生 ARM64 宿主，并独立于其他平台验证。

#### Scenario: 使用 MSVC 构建原生 ARM64 宿主
- **WHEN** 构建目标为 `win32-arm64` 或本机默认目标为 Windows ARM64
- **THEN** 构建 SHALL 使用标准的 `setjmp` 与 `longjmp`，跳过当前锁定的 bee.lua 中不完整的 ARM64 快速跳转汇编
- **AND** Windows x64 和 ia32 的快速跳转选择 SHALL 保持不变

#### Scenario: 交付可选 Windows ARM64 包
- **WHEN** 在 Windows ARM64 运行器构建 `win32-arm64`
- **THEN** 仅当宿主自报架构为 `arm64` 且通过版本和运行测试时，才可在发布时上传普通包和全量包
- **AND** 该平台失败 SHALL 发出警告，其他平台仍独立构建和发布

### Requirement: Linux 独立发行包兼容性

服务端 SHALL 在打包前检查 Linux 可执行文件的运行库依赖，并为不同运行库使用独立的附件名。

#### Scenario: 常规 Linux 包
- **WHEN** 构建 `linux-x64` 或 `linux-arm64` 独立发行包
- **THEN** 宿主 SHALL 使用对应架构的 glibc 加载器，所需的 glibc 符号版本 SHALL 不高于 2.17
- **AND** 运行库检查失败 SHALL 阻止该平台上传，并将其标记为构建失败

#### Scenario: Linux 扩展的两个发行包
- **WHEN** 打包 Linux x64 或 ARM64 的轻量版和全量版 VSIX
- **THEN** 两个包内的宿主 SHALL 通过与独立发行包相同的 glibc 2.17 检查，并包含所用运行库的许可文件
- **AND** 任一项失败 SHALL 阻止上传该平台的扩展

#### Scenario: 可选的 musl 包
- **WHEN** 构建 `linux-x64-musl` 或 `linux-arm64-musl` 独立发行包
- **THEN** 宿主 SHALL 静态链接，不依赖动态加载器或共享库
- **AND** 宿主 SHALL 与同架构常规包使用相同的加速补丁选择和原生测试规则
- **AND** 构建与校验通过后 SHALL 为该平台分别发布普通包和全量包

#### Scenario: 可选平台构建失败
- **WHEN** 任一 musl 平台的编译、测试或运行库检查失败
- **THEN** 工作流 SHALL 提示该平台失败并跳过其附件上传
- **AND** 其他平台 SHALL 保持独立构建和发布，常规平台的失败判定 SHALL 保持不变

### Requirement: 按目标架构选择宿主加速

构建系统 SHALL 只在构建目录中的 Lua 源码副本上应用补丁。宿主构建 SHALL 保持仓库锁定的 bee.lua 子模块和现有 Lua API，不要求调用方声明表布局。

#### Scenario: x64 发布构建
- **WHEN** 使用默认发布选项构建 Windows、Linux 或 macOS 的 x64 宿主
- **THEN** 构建 SHALL 应用通用的 Lua 5.5 性能补丁，只有 Windows x64 额外应用内存池补丁
- **AND** 交叉构建 SHALL 依据目标架构选择补丁
- **AND** Windows 内存池 SHALL 只为默认分配器按需提交页面，无法提供空间时回退到原分配器

#### Scenario: 保留普通构建
- **WHEN** 指定 `-noperf`、调试构建或地址消毒器构建，或目标架构不是 x64
- **THEN** 构建 SHALL 跳过两个性能补丁，并保留可选链和元编程中断
- **AND** 在同一构建目录切换选项后 SHALL 按新选项重新生成 Lua 源码

#### Scenario: 单独启用 Windows x64 的 PGO
- **WHEN** 显式执行 Windows x64 的 MSVC 性能剖析引导优化脚本
- **THEN** 脚本 SHALL 用本轮 VM 测试训练，重新链接后运行完整测试，通过后单独输出 `bin/luals-pgo.exe`
- **AND** 脚本 SHALL 保留默认宿主可执行文件，常规构建不依赖训练数据

### Requirement: 保持 Lua 遍历与元编程中断语义

普通构建与加速构建 SHALL 保持一致的遍历结果、调试钩子和协程恢复行为。

#### Scenario: 遍历表时执行用户代码
- **WHEN** 嵌套遍历表、删除当前键、在循环中让出后恢复，或遇到自定义元方法
- **THEN** 遍历 SHALL 使用有效的当前键并尊重元方法
- **AND** 启用调用钩子时 SHALL 仍能观察到原有的迭代器调用

#### Scenario: 直接读取共享快照列
- **WHEN** 普通宿主或加速宿主从共享列读取节点种类、位置、链接和字面量
- **THEN** 读取结果 SHALL 与原快照一致，包括零位置、长文件偏移、缺失值、布尔假值和数字子类型
- **AND** 启用调用调试钩子时 SHALL 保留列索引的元方法调用

#### Scenario: 指令预算与分派方式无关
- **WHEN** 使用跳转表或普通分支分派指令的宿主执行受预算限制的元编程代码
- **THEN** 中断 SHALL 让出零个值，恢复后继续执行待处理指令，预算耗尽时报告原有错误

### Requirement: 协议消息编码

LSP 与后台会话发送协议消息时，宿主的原生 JSON 编码 SHALL 保留消息中的值和容器类型。

#### Scenario: 发送补全列表和详情
- **WHEN** 消息包含连续数组、字符串键对象、布尔值、整数、有限浮点数、字符串和 JSON 空值
- **THEN** 接收方 SHALL 能读出原值，区分空数组、显式空对象和 JSON 空值
- **AND** 字符串中的控制字符和多字节字符 SHALL 能完整还原

#### Scenario: 原生编码不可用
- **WHEN** 宿主缺少原生编码接口，或原生编码无法处理整条消息
- **THEN** 传输层 SHALL 使用原 Lua 编码器处理完整消息，保留稀疏数组的填充规则和既有错误处理
