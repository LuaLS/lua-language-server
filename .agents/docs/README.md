# 文档地图

本文档列出本仓库的维护入口与文档归属，帮助区分当前规则、活动设计、历史记录和第三方资料。

## 当前协作入口

- [协作指南](../../AGENTS.md)：当前项目状态、开发流程、代码约定与验证要求。
- [诊断工作流程](./diagnostic-workflow.md)：当前问题面板诊断处理步骤；文件中明确标为历史的外部扫描流程仅供查阅。
- [工作区诊断交接](./workspace-diagnostic-handoff.md)：当前实测基线、复现命令、已落地修复和待分诊入口。
- [luals-server-dev](../skills/luals-server-dev/SKILL.md)：server 代码、测试入口和模块参考。
- [迁移阻碍台账](./migration-blockers.md)：待解决的迁移差异。
- [迁移交接](./migration-handoff.md)：最近迁移阶段的交接及历史阶段记录。
- [LSP 恢复 Tasklist](./lsp-restoration-tasklist.md)：对照 v3 的协议链路、功能缺口、依赖和验收条件。

## 架构与事实

- [重构设计](../../openspec/changes/rewrite-ast-vm/design.md)：新 AST/VM 语义及已确认的实现决策。
- [模块地图](../skills/luals-server-dev/references/module-map.md)：模块职责及数据流。
- [架构说明](../skills/luals-server-dev/references/architecture.md)：子系统边界与请求链路。
- [事实台账目录](../skills/luals-server-dev/references/facts)：VM、类型与诊断的实测事实。
- [诊断实践纪要](./diagnostic-history.md)：诊断工作时间线；具体事实以台账为准。
- [设计备忘](./design-notes.md)：尚需保留的设计背景与历史决定。
- [历史内存记录](./ast-coder-vm-memory.md)：旧实现及重构期间的测量记录。
- [代码审查台账](./code-review-log.md)与[审查任务](./code-review-tasks.md)：本地 review 记录。

## OpenSpec

- [OpenSpec 配置](../../openspec/config.yaml)：新变更的提案、任务和归档规则。
- `openspec/changes/`：活动变更及其 proposal、design、tasks、delta specs；具体状态以各变更任务清单为准。
- `openspec/specs/`：已同步的主规格。
- `openspec/changes/archive/`：已归档变更。归档内容保留当时的目标、方案与验证状态，不作为当前实现入口。

## 用户文档与仓库说明

- [README](../../README.md)：上游项目介绍和通用功能概览。
- [变更日志](../../changelog.md)、[发布检查清单](../../RELEASE-CHECKLIST.md)与[主题令牌说明](../../theme-tokens.md)：发布及仓库级说明。
- `doc/`：各语言的用户配置文档。
- [VM 设计说明](../../script/vm/design.md)：VM 模块设计背景。

## 维护边界

- 先更新当前协作指南、活动 OpenSpec 和当前流程文档；只在事实变化时更新对应事实或历史记录。
- 已归档 OpenSpec、带日期的交接记录和诊断历史按其记录时点保留，不把历史陈述改写成现状。
- `3rd/` 下的说明由各依赖上游维护，不在本仓库文档整理中改写。
- 外部目标工程扫描和旧诊断工具已退出当前流程；不得从历史文档复制旧命令作为当前验收步骤。
