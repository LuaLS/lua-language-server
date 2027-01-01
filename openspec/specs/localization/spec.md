# 多语言翻译资源

## Purpose

每种语言通过相同的字符串键提供译文。翻译人员和自动化工具可以直接对照各语言的条目，独立修改每条消息的完整文本。

## Requirements

### Requirement: 翻译文件返回扁平的 Lua 表

翻译文件 SHALL 返回一张以完整字符串为键、以译文字符串为值的 Lua 表。加载器 SHALL 按完整键查找，点号 SHALL 作为键名的一部分保留。翻译文件 SHALL NOT 依赖向全局变量或预先创建的分组表写入字段来提供译文。

#### Scenario: 分组标题与配置说明共用前缀

- **GIVEN** 一份翻译文件同时提供 `config.runtime` 和 `config.runtime.path` 两个字符串键
- **WHEN** 分别查询这两个键
- **THEN** 前者 SHALL 返回分组标题，后者 SHALL 返回配置说明，两条译文互不覆盖

#### Scenario: 多行译文包含占位符

- **GIVEN** 一条译文是带有换行和参数占位符的字符串
- **WHEN** 加载翻译文件并按键取出该条目的模板
- **THEN** 模板 SHALL 保留完整的多行文本和占位符

### Requirement: 标准库 meta 使用生效语言

生成器 SHALL 使用同一生效语言生成标准库说明、行尾说明和文档链接。输出目录和缓存键 SHALL 包含实际资源语言，SHALL NOT 使用尚未解析的 `auto`。不同 Lua 版本、语言或文档链接模式生成的内容不同，SHALL 分开保存。

#### Scenario: 不同服务端版本共享生成根目录
- **WHEN** 两个不同版本的 LuaLS 使用同一生成根目录，且项目的 Lua 版本、语言、编码、链接模式和内置库开关均相同
- **THEN** 两者 SHALL 使用不同的标准库输出目录，后启动的服务 SHALL NOT 替换先前版本的声明
- **AND** 同一版本和配置的重复生成请求 SHALL 继续复用同一目录与文件清单

#### Scenario: 按文档链接模式区分目录
- **WHEN** 生成相同 Lua 版本、语言、编码和库配置的标准库
- **THEN** 网页链接和客户端原生链接的目录名 SHALL 分别使用 `web` 和 `native` 标记，无链接时 SHALL 省略模式标记
- **AND** 目录名 SHALL NOT 包含翻译资源键

#### Scenario: 两个客户端自动选择不同语言
- **GIVEN** 启动语言为 `auto`，两个客户端分别使用 `zh-CN` 和 `en-US`
- **WHEN** 生成相同 Lua 版本的标准库
- **THEN** 输出目录 SHALL 分别使用 `zh-cn` 和 `en-us`，两个客户端 SHALL 各自看到对应语言的说明，后生成的文件 SHALL NOT 覆盖先前的文件

#### Scenario: 显式指定语言
- **WHEN** 启动参数指定 `zh_CN`，客户端请求英文
- **THEN** 标准库 SHALL 使用 `zh-cn` 的说明、目录和链接模板

### Requirement: 六种资源语言与回退

服务端、命令行和扩展 SHALL 使用 `en-us`、`zh-cn`、`zh-tw`、`ja-jp`、`es-419` 和 `pt-br`。语言标记不区分大小写，接受连字符和下划线。缺少译文时 SHALL 依次尝试英文和原文。

#### Scenario: 客户端提供地区或文字标记

- **WHEN** 客户端传入 `zh-Hant`、`zh-TW`、`zh-HK` 或 `zh-MO`
- **THEN** 服务端 SHALL 选择繁体中文，简体标记和普通 `zh` SHALL 选择简体中文
- **AND** `ja`、`es`、`pt` 及其地区标记 SHALL 分别选择日语、拉美西班牙语和巴西葡萄牙语，未支持的语言 SHALL 使用英文

#### Scenario: 命令行选择语言

- **WHEN** 使用 `--locale` 请求帮助、命令行诊断或声明包帮助
- **THEN** 人类可读的提示 SHALL 采用对应语言，命令行用法、选项名、JSON 字段、诊断码和位置 SHALL 保持稳定
- **AND** 自动模式下终端提示 SHALL 依次查找 `LC_ALL`、`LC_MESSAGES` 和 `LANG`。LSP 自动模式 SHALL 继续跟随客户端

#### Scenario: 测试进度与筛选结果

- **WHEN** 运行测试并通过命令行选项或环境变量选择语言
- **THEN** 测试运行器 SHALL 使用与命令行相同的语言显示筛选器、运行进度、性能摘要、结果和最后处理的文件，保留模块名、路径、错误正文和耗时
- **AND** 测试运行器的显示语言 SHALL NOT 覆盖进程内模拟客户端选择的语言
- **AND** 筛选器没有匹配测试时 SHALL 提示检查套件名并以失败状态退出，SHALL NOT 因无效筛选器输出 Lua 堆栈

### Requirement: 翻译预览与补译 PR 自动合并

贡献者 SHALL 可以只提交自己熟悉的语言。自动化 SHALL 把资源作为静态数据解析，SHALL NOT 执行 PR 中的代码或翻译文件。

#### Scenario: 提交单一语言

- **WHEN** PR 向主分支提交新增或修改的翻译条目
- **THEN** 自动化 SHALL 仅针对变化的键生成有限预览，更新同一条预览评论，不直接改写来源分支
- **AND** 合入主分支后 SHALL 补足缺项，按来源更新仍由机器维护的译文，保留人工译文及已手工修改的机器译文

#### Scenario: 校验和权限限制

- **WHEN** 自动补译完成
- **THEN** 占位符、链接、代码和换行校验失败时 SHALL NOT 发布不完整的翻译提交
- **AND** 校验通过后 SHALL 仅更新翻译分支并尝试创建或复用独立 PR，SHALL NOT 提交批准意见或绕过分支保护
- **AND** 缺少创建 PR 的权限时 SHALL 在任务摘要保留建 PR 的链接

#### Scenario: 校验后自动压缩合并

- **GIVEN** 原贡献已合入 `main`，六种语言的键和占位符一致，补译结果保留受保护的内容，提交只修改本次生成的资源文件
- **WHEN** 本次创建的 PR 或已有的 Actions 机器人 PR 来自本仓库 `automation/locale`，目标为本仓库 `main`，双方提交与本次校验一致，PR 已可合并且不是草稿
- **THEN** 工作流 SHALL 指定已校验的提交号，自动将补译 PR 压缩合并为一个提交，无需人工审核
- **AND** 工作流 SHALL NOT 自动合并原贡献 PR，合并后无待补条目时 SHALL NOT 重复生成 PR

#### Scenario: 校验后 PR 改变或合并受阻

- **WHEN** 检查时发现分支或提交已改变，或 GitHub 拒绝合并、未确认合并成功
- **THEN** 工作流 SHALL 停止并报告失败，SHALL NOT 对新的提交重试合并
