# 一次性命令行任务

## Purpose

定义帮助、版本、项目检查、文档与语法树导出的调用方式。配置生成见[配置继承](../configuration-inheritance/spec.md)。

## Requirements

### Requirement: 命令行选项和旧拼写

独立命令 SHALL 在完成后退出，不进入 LSP 请求循环。帮助和使用说明 SHALL 使用横线分隔复合选项。已有的下划线拼法 SHALL 继续接受。

#### Scenario: 查看帮助和版本
- **WHEN** 分别执行 `--help` 和 `--version`
- **THEN** 前者 SHALL 列出支持的命令与参数，后者 SHALL 输出服务版本，两者 SHALL 以 0 退出
- **AND** 帮助 SHALL 在命令概要附近提供配置和迁移指南的完整网址，提示 AI 从该指南开始。打印帮助 SHALL NOT 访问网络或启动语言服务

#### Scenario: 本地套接字参数无效
- **WHEN** 显式传入的 `--socket` 缺值或不是正整数
- **THEN** 命令 SHALL 提示正确用法并以非零状态退出，不创建监听，不打印调用栈。省略该选项时仍使用标准输入输出

#### Scenario: 原有诊断脚本沿用已有选项
- **WHEN** 使用 `--checklevel`、`--check_format`、`--check_out_path`、`--num_threads`
- **THEN** 结果 SHALL 与使用 `--check-level`、`--check-format`、`--check-out-path`、`--num-threads` 一致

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
