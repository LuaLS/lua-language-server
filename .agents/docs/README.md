# 文档地图

本文档列出本仓库的维护入口与文档归属，帮助区分当前规则、活动设计、历史记录和第三方资料。

## 当前协作入口

- [4.0.0 发布清单](v4-release.md)汇总发布审查、Addon 联调、AI 配置与迁移入口及后续官网维护。
- [编辑器功能核对](v4-feature-review.md)记录协议、扩展命令和 Addon 重载的实测结果。
- [V3 分支差异核对](v4-v3-delta.md)按历史用例区分已覆盖行为、兼容缺口和有意变化。
- [2026-12-19 性能交接](v4-perf-handoff-2026-12-19.md)供独立研究性能的 Agent 接手，含本地基线、DM44 与万文件复现命令、验收口径和历史实验索引。
- [原生分析、并行求值和内存预算](./v4-native-architecture-20261219.md)记录私有工作集、同一项目扩充前后的补全对照、跨线程循环依赖和冷数据落盘的取舍。
- [首诊与空闲内存实验](./v4-memory-20261219.md)记录万份方法密集文件的内存归属、分项对照、真实项目回放和预算余量。
- [内存与 CPU 对照](./v4-memory-20261220.md)记录 Windows 调试器下的小对象池、诊断线程的临时图、空闲压缩和连续编辑复查。
- [首诊分派和压缩列筛选](./v4-first-diagnostics-20261219.md)记录单文件等待的分段计时、并行分派顺序和原生迭代器对照。
- [并行语义诊断与交互回放](./v4-parallel-diagnostics-20261219.md)记录只读快照复用、首诊中途编辑、后续大批失效和临时线程的内存代价。
- [2026-12-19 功能交接](v4-handoff-2026-12-19.md)汇总已接入的语义、DM44 剩余警告和两项隔离预研。
- [2026-12-18 交接](v4-handoff-2026-12-18.md)汇总预览包、实际体验和四项待讨论事项。

- [协作指南](../../AGENTS.md)：当前项目状态、开发流程、代码约定与验证要求。
- [诊断工作流程](./diagnostic-workflow.md)：当前问题面板诊断处理步骤；文件中明确标为历史的外部扫描流程仅供查阅。
- [标准库跨版本实测（2026-12-16）](./v4-stdlib-2026-12-16.md)对照 Lua 5.1 至 5.5、LuaJIT 和 V4 的成员、签名及 GC 兼容行为。
- [V4 联调与并行化评估（2026-12-16）](./v4-trial-2026-12-16.md)记录类型包、标准库、独立文件、诊断和线程调研。
- [Windows 与 Linux 空闲内存回收实验](./v4-idle-trim.md)记录系统堆回收的收益、唤醒后补全延迟及小对象池重排的反例。
- [工作区并行首诊验收](./v4-parallel-diagnostics.md)记录正式 LSP 的共享列、辅助线程、端到端工作集和首诊期间的补全响应。
- [工作区诊断与补全复测](./v4-perf-20261219.md)记录 DM44 的对照、补全尾延迟、内存倍率及不同入口的边界。
- [一万文件工作区实验](./v4-10k-20261219.md)对照并行请求、按需展开、磁盘缓存和空闲卸载。
- [从返回值推断实参类型](./v4-guard-20261219.md)比较已有签名、解析线程预处理和语义线程反推。
- [跨 VM 求值缓存与只读共享](./v4-eval-sharing.md)记录首诊中的缓存重叠、声明索引对照及多来源求值次序的影响。
- [原生只读表和按定义归属求值](./v4-native-sharing.md)记录跨 Lua 状态直接访问、双向依赖、循环退出和类字段状态缓存的对照。
- [C 层共享快照与绑定图实验](./v4-shared-storage.md)记录只读列、字段写入列表、前台响应和后台退出后的工作集。
- [单个请求内的并行求值](./v4-request-parallel.md)对照同一补全或诊断在多个线程上的分工、来源索引和单 VM 批量查询。
- [同一工作区的调度、排队和取消](./v4-scheduling.md)对照 bee.thread、ltask 和可退出的辅助线程，记录全量诊断、前台等待和停止计算的成本。
- [同一工作区内的 ltask 语义分片与补全调度](./v4-ltask-diagnostics.md)记录同一语义代下的分片求值、批量查询、工作集与前台排队对照。
- [DM44 客户端绑定图压缩与增量诊断评估](./v4-dm44-cold-graphs.md)记录分批清理和按列压缩的接入验收，以及编辑后的重新诊断范围。
- [DM44 客户端大型 meta 与符号索引实验](./v4-dm44-meta-cache.md)对照声明预编译、按需恢复、空闲释放和工作区符号缓存。
- [V4 语义盘点（2026-12-15）](./v4-semantics-2026-12-15.md)按实现差异、现行断言、待验收条件和设计取舍整理语义进度。
- [V4 配置使用情况（2026-12-17）](./v4-config-usage.md)按服务端实际读取、兼容层和未接入项核对配置模板、生成清单与目录配置 Schema。
- [V4 配置命名盘点（2026-12-15）](./v4-config-names.md)对照 #1404、服务端模板和实际引用，区分改名建议与行为变化。
- [V4 阶段交接（2026-12-15 晚）](./v4-handoff-2026-12-15.md)保留当时的实现与实验记录。后续协程计时已在 [V4 任务清单](./v4-tasks.md#性能统计与调试)更新。
- [V4 元编程交接（当日早期记录）](./v4-metaprogram-handoff.md)保留自举和元编程首轮实现的背景。
- [工作区诊断交接](./workspace-diagnostic-handoff.md)：当前实测基线、复现命令、已落地修复和待分诊入口。
- [luals-server-dev](../skills/luals-server-dev/SKILL.md)：server 代码、测试入口和模块参考。
- [LSP 恢复 Tasklist](./lsp-restoration-tasklist.md)：对照 v3 的协议链路、功能缺口、依赖和验收条件。

## 架构与事实

- [V4 设计](./v4-design.md)记录现行架构、已确认的设计取舍和各专题的详细依据。
- [V4 任务清单](./v4-tasks.md)追踪实施与验收。早期迁移的完成证据见[历史对账记录](../../openspec/changes/rewrite-ast-vm/tasks.md#7-旧测试迁移已完成)。
- [模块地图](../skills/luals-server-dev/references/module-map.md)：模块职责及数据流。
- [架构说明](../skills/luals-server-dev/references/architecture.md)：子系统边界与请求链路。
- [事实台账目录](../skills/luals-server-dev/references/facts)：VM、类型与诊断的实测事实。
- [诊断实践纪要](./diagnostic-history.md)：诊断工作时间线；具体事实以台账为准。
- [代码审查台账](./code-review-log.md)与[审查任务](./code-review-tasks.md)：本地 review 记录。

## 历史参考

- [迁移交接](./archive/migration-handoff.md)与[迁移阻碍报告](./archive/migration-blockers.md)：已完成的旧测试迁移期间的交接、对账证据和历史差异，不作为当前待办。
- [设计备忘](./design-notes.md)：尚需保留的设计背景与历史决定。
- [历史内存记录](./ast-coder-vm-memory.md)：旧实现及重构期间的测量记录。

## 规格维护

- [主规格](../../openspec/specs/)按能力组织。直接在对应的 `spec.md` 中维护用途、要求和验收场景。新增能力时在同一目录结构中建立主规格，格式约定见[配置](../../openspec/config.yaml)。
- 用 `openspec list --specs` 列出主规格，修改后运行 `openspec validate --specs --strict --no-interactive`。规格描述约定的行为，实施进度看任务清单，验证结果看测试与事实台账。
- [历史变更](../../openspec/changes/)包含旧提案、增量规格、设计、任务和归档。保留原文供追溯，未勾选的历史任务不代表当前计划。日常工作不再维护这套流程，也不自动调用 `openspec-*` 技能。
- 仓库内各 OpenSpec 技能的 `agents/openai.yaml` 关闭了隐式调用。只校验规格无需运行 `openspec update`。若要更新仓库技能，先使用支持预览的目标版本执行 `openspec update --dry-run`。1.13.1 不支持预览。2.4.1 在本仓库的预览会删除六份调用策略并新增 `openspec` 路由技能，更新时须核对并保留手动调用限制。

## 用户文档与仓库说明

- [V4 使用与迁移手册](../../doc/v4/README.md)与[英文版](../../doc/v4/README.en.md)供使用者和编辑器集成方查阅。分章说明[配置与虚拟工作区](../../doc/v4/configuration.md)、[类型系统](../../doc/v4/type-system.md)和[元编程](../../doc/v4/metaprogramming.md)。
- 4.0.0 新闻 Issue 草稿单独维护[中文](../../doc/v4/announcement.md)和[英文](../../doc/v4/announcement.en.md)。发布前按[发布清单](v4-release.md)核对。

- [README](../../README.md)：上游项目介绍和通用功能概览。
- [变更日志](../../changelog.md)保留历史版本记录。
- [配置生成工具](../../tools/README.md)说明如何从当前模板生成编辑器设置和目录配置 Schema。

## 维护边界

- 分别维护主规格、设计和任务，只在实测结果变化时更新对应事实。
- OpenSpec 历史变更、带日期的交接记录和诊断历史按其记录时点保留，不把历史陈述改写成现状。
- `3rd/` 下的说明由各依赖上游维护，不在本仓库文档整理中改写。
- 历史外部扫描命令和旧诊断工具已退役；现行测量入口见[诊断工作流程](./diagnostic-workflow.md)，不替代 VS Code「问题」面板。
