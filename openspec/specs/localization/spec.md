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
