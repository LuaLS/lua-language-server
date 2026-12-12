# 项目协作指南

## 当前状态

本仓库在 4.0.0 重构分支，按 [rewrite-ast-vm](openspec/changes/rewrite-ast-vm/design.md) 建设新语义引擎。子线程生成可序列化的 AST 快照，主线程通过 `ls.vm` 按需绑定和求值。快照变化时只更新变更文件的绑定图和声明索引。简单的末尾局部读取和独立文件编辑可保留未受影响的求值缓存，无法证明安全时仍整代失效。

[main.lua](main.lua) 已启动常规 LSP；[script/language-server/init.lua](script/language-server/init.lua) 注册补全、悬浮、跳转和诊断请求，并由 `script/feature/` 消费新 AST 与 VM。绑定阶段诊断已接入 LSP，其他功能仍在迁移。`test.lua` 加载当前启用的基础、快照、VM、项目、文件、配置、LSP 协议和 feature 测试。旧 AST、Coder、Node、tracer 和 VM 的实现说明只用于历史对照，不是当前开发入口。

文档入口与归档边界见[文档地图](.agents/docs/README.md)。

- `test/parser`、`test/coder`、`test/node`、`test/feature` 的旧测试已完成迁移或按确认的范围对账。当前套件从 [test.lua](test.lua) 注册；迁移证据和后续功能待办分别见[重构任务清单](openspec/changes/rewrite-ast-vm/tasks.md)与[文档地图](.agents/docs/README.md)。保留的禁用探针不是活动测试。

## 项目实践

- 设计新语义引擎时，参考本仓库历史基线 `688e8c889` 中相关 Node 类的实现与测试，确认新设计在功能上是否接近。旧实现用于对照行为和理解思路，不要求复刻架构；发现明显的功能差异，先列出旧行为、新方案和影响，与用户讨论确认后再定案或实施。

用户明确要求记住的事项，必须写入当前仓库由 Git 管理的相关文档，不得只存在个人记忆或会话笔记中。
用户确认的设计决策也必须主动记录，不等用户另行提醒。已有 OpenSpec 变更时，优先更新对应设计文档；影响验收时同步任务清单。只记录已确认的决定，不把讨论中的备选方案当作定案，也不把记录决策视为获准改代码。

- 语言核心语义与标准库行为分开处理：保留 Lua 对 `_ENV` 的词法环境规则，用户可以重绑环境值，但不能重定义全局名如何经 `_ENV` 解析。语义引擎禁止写死普通函数或符号的实现，包括可替换的标准库函数。符号按声明解析；调用行为通过注解表达在函数签名上，由通用求值逻辑消费，自定义函数也可声明相同行为。签名表达不够时先讨论通用机制，不添加按名称或固定符号身份分派的特判。
- 编译期错误由编译器当场求出；运行时错误不由 VM 负责处理。
- 只有意外错误才允许抛异常；测试代码和运行时代码遇到参数非法等可预期情况，必须通过正常途径返回 `nil`、`false` 等结果，不得用抛异常表示。
- 按用户指定的方案和范围执行，不自行换方案、加探针或捎带清理。指定方案不可行，或遇到语义、设计冲突时，先说明并请用户决定。讨论中的设计意见不等于授权改代码，等用户明确开工再实施。
- 实现其他功能时若自然覆盖了此前因成本暂缓的功能，应启用并验证该功能，不为维持暂缓状态特意过滤；遇到语义或设计冲突仍先与用户讨论。
- 对外 API 的形式尽量保持不变，包括 `ls.feature.*`、`ls.feature.provider.*` 等供扩展或用户代码调用的接口；确需改动时先说明理由和影响，与用户讨论确认后再实施，不随重构顺手调整对外接口。
- 只操作当前工作区；未获授权，不查看或修改其他仓库，也不做本机全局配置。未经讨论不删除代码，尤其是用户新增或改过的代码；若需要删除，先说明理由和影响并确认。已核对完整迁移的旧测试可直接删除；含未迁移用例或探针的文件继续保留。这个删除限制不适用于 OpenSpec 工件，工件仍按仓库流程维护。
- 与用户对话时，称呼用户为“主人”，句尾加“喵”；技术结论保持直接、准确。
- 向用户提问时一次只问一个问题，并在问题中写清操作、预期结果及各选项的预估成本（改动范围、复杂度与风险，不换算工时）；涉及代码时提供最小示例代码块。实施中若发现成本超出预期，先说明变化并请用户二次确认，再继续。
- 每次调用工具前，先用几个字简短说明这次工具在做什么（如「查 git 状态」「改 AGENTS.md」），不要静默调用。
- 完成一个整模块、整批迁移文件或独立较大的语义/功能阶段并通过相关验证后，自行合并提交本批次改动，不必等用户再次要求（测试迁移按同一子模块整批文件或整份大文件合并，不再按单条或少数用例拆分，或在停下向主人汇报前合并为一次提交）；不纳入无关改动，用户明确要求暂不提交时除外。AI 提交标题使用 `【AI】<type>(<scope>): <中文说明>`。汇报提交给出提交号，不催促推送。修改 PR 描述、回复评论或解决线程前，先给用户审阅。
- 按当前已确认范围一次完成实施与验证，再停下来汇报；不做一点就停下来等下一句「继续」。遇到实质抉择、语义冲突或阻塞时及时沟通，不擅自定案。
- **用户可见的 Lua 示例必须使用带 `lua` 标记的围栏代码块**：解释、设计讨论、澄清问题和阶段汇报都遵守；即使示例只有一行或一个表达式，也不放进行内代码或说明段落。单纯提及标识符可使用行内代码。
- **示例只保留影响结论的信息**：先给最小片段，删除不影响结论的框架代码、业务逻辑和调用，只保留读懂或复现行为所必需的语句、注解和上下文。一行能说明就只给一行。需要对比改前与改后时，只展示决定差异的部分；同一片段就能说明的，不重复贴代码。
  例如，说明短路求值保护字段读取时，只展示这一行，不附带接收者的完整定义：
  ```lua
  if not near or near.type ~= 'string' then return end
  ```
- **先按难度决定是否委派。** 默认按子代理的推理能力弱于主代理来分工。涉及设计取舍、复杂语义或跨模块不变量，由主代理直接处理；确有必要委派时，先给出方案、实现边界、关键反例和验收命令，再派单一子任务。范围清楚、验收简单的任务可委派；必要时给出具体操作步骤。
- **子代理单次调用按 20 步硬上限拆分。** 复杂工作拆成多个可验证的小任务，每次调用只给一个明确目标、限定范围和停点。接近上限就交回已完成项、验证结果、未完成项和下一步所需上下文；下一轮从交接处继续，不重复探索。宁可多跑几轮，也不要把整项工作压在一次调用里。
- 持续采样或挂监控前先告知用户；会自行到期的看护脚本让它正常退出。

## 开发流程

1. 修改解析器、VM 或语言功能前，先读[诊断工作流程](.agents/docs/diagnostic-workflow.md)和 [luals-server-dev](.agents/skills/luals-server-dev/SKILL.md) 及其相关参考资料。引用旧引擎或旧测试入口的段落只作历史参考，以当前源码和测试入口为准。
2. 改收窄或诊断前先读相关[事实台账](.agents/skills/luals-server-dev/references/facts)。先判断源码和注解是否合理，再排查误报。不要用上游 master 的二进制或输出作为判据。台账只记实测事实与反例，轮次摘要写入[诊断实践纪要](.agents/docs/diagnostic-history.md)。
3. 功能变更按 [OpenSpec 配置](openspec/config.yaml)规划、验证和归档；若新引擎尚无目标工程诊断入口，明确记录基线不可测，不拿旧引擎结果替代。
4. 代码改动收尾前，查看当前工作区的 VS Code「问题」面板，按本轮范围核对并尝试修复 Error、Warning 和不带 `Unnecessary` 标签的 Information，再复查；不处理 Hint，不以扫描本仓库替代面板。无法复查或仍有未解决项时如实说明。

## 当前模块与测试入口

- 解析：[init.lua](script/parser/init.lua) 是 Lua 解析入口；[expression.lua](script/parser/expression.lua) 负责表达式，[lexer.lua](script/parser/lexer.lua) 负责分词、注释和字面量扫描，[cats.lua](script/parser/cats.lua) 负责 LuaCats。[guide.lua](script/parser/guide.lua) 负责快照位置访问，[worker.lua](script/parser/worker.lua) 负责子线程解析。线程通道只传字符串、数字、布尔值及由这些值构成的普通表，不传函数、userdata、协程或带元行为的对象。
- VM：[init.lua](script/vm/init.lua) 声明 `ls.vm` 并统一加载模块；[vm.lua](script/vm/vm.lua) 管理发布、声明索引及缓存，[ast.lua](script/vm/ast.lua) 负责绑定，[semantic.lua](script/vm/semantic.lua) 负责基础求值，[field.lua](script/vm/field.lua) 负责字段查找，[flow.lua](script/vm/flow.lua) 负责当前的局部判空收窄，[flow-read.lua](script/vm/flow-read.lua) 负责读点可达的局部与字段写入，[type.lua](script/vm/type.lua) 负责抽象类型。
- 尚未恢复的 LSP 功能见[LSP 恢复待办](.agents/docs/lsp-restoration-tasklist.md)和[重构任务清单](openspec/changes/rewrite-ast-vm/tasks.md)。历史预期仅供对照；若与现行设计冲突，先讨论，不照搬旧行为。语义功能应复用 VM 查询，不自行扫描文本推断语义。
- 新机器执行 [make.bat](make.bat) 所示步骤构建仓库自带的宿主。宿主支持本分支的 Lua 扩展，不用上游发布版替代；只改 Lua 脚本不用重编译，不运行 `PreCompile` 或 `Compile` 任务。
- 在 `server` 根目录运行 `bin\lua-language-server.exe --test <suite>`；不带筛选器会运行当前启用的全部套件。AST、基础语义、流分析分别验收；事实台账引用用 `--test tools.facts` 校验。
- 目录夹具用 `bin\lua-language-server.exe --test project.snapshot --mem-limit=2`。经授权测试其他目录时，传 `--test-project=<实际路径>`，不要并发运行多个扫描进程。目录求值完成数不等于诊断数。
- 临时调试输出只放 `tmp/`。

## 代码约定

- **单个源码文件尽量不超过 1000 行**。按职责拆分，不为凑行数机械切割；快照引擎的 AST 分析、基础语义和流分析分别放在独立模块。同一个 Class 可以在多个文件中声明，由 class 库合并各文件的方法和字段。
- 多条件 `if` 续行的 `and`、`or` 按项目惯例对齐；赋值右侧用 `or`/`and` 链接时，续行的表达式从上一行的右侧表达式起始列对齐。例如：

```lua
local receiverId = param.document:findSnapshotNode(offset, 'read')
               or param.document:findSnapshotNode(offset, 'field')
               or param.document:findSnapshotNode(offset, 'method')
```
- **判空链用可选链**：支持 `?.` `?:` `?(` `?[`，可任意链式——写 `a?.b?.c`、`p?.childs?[i]`、`f?.g()`、`o?:m()`，
  不要写 `a and a.b and a.b.c`。仅 `script/tools/` 例外（该目录不允许可选链）。
  链上需要判空的每一级都带 `?`，不要写成依赖收窄的 `a?.b and a.b.c`。宿主的 `?:` 安全方法调用保留多返回值；宿主能执行扩展语法不代表新 VM 已支持相应推断。
- **字符串格式化用 `%` 形式**：`'{} = {}' % { var, value }`（位置 `{}`、命名 `{name}`、带格式 `{name%q}` / `{%d}`），
  不要用 `('%s = %s'):format(var, value)` 或 `string.format(...)`；多行模板直接用 `[[...{}...]]`。
- 代码必须便于人阅读：让命名、结构和控制流清楚表达意图。普通代码注释默认不写，确有必要须先征得同意；必要的简短测试说明可直接添加。
- 导出供其他调用方使用的接口（包括对外方法）用一句简短中文说明职责，并为所有参数及返回值写类型注解；表达接口契约所需的 LuaDoc（如 `---@async`）可直接添加。
- 有明确结构的数据用 LuaDoc 表达类型：简单且只用一次的结构就地写成 `{ x: integer, y: integer }`；需要复用的简单结构用 `---@alias` 命名；复杂或大型结构用 `---@class` 和 `---@field` 逐项声明。
- 类成员可从赋值、方法定义及其参数/返回注解中推断时，不重复写 `---@field`；尤其不为已有方法实现另写 `---@field method fun(...)`。仅对实现中无法推断的字段补充 `---@field`。
- LuaDoc 的可选标记放在字段或参数名后（如 `---@field key? T`、`---@param key? T`），无名称的 `---@return` 则写在类型后。`__getter` 显式标注 `---@param self 类名`；类注解块和类声明之间不留空行。
- 项目文档与字段名尽量用中文。Lua 方法链同一行写 `obj:method()`，续行写 `: method()`。
- 模块加载顺序由外层入口统一安排；已由入口加载的子系统，不在单个 LSP 贡献里重复 `require`。迁移 LSP 贡献时，协议和坐标转换留在贡献层，语义查询经 `ls.feature`。
- **语句不要以 `(` 开头**：Lua 的 newline-call 规则会把「上一行以函数调用结尾、下一行以 `(` 开头」连成一条链式调用（如 `print(...)` 后跟 `(g)(nil)` 会解析为 `print(...)(g)(nil)`，对 print 的返回值 nil 调用）。必要时在上一行末尾加 `;` 断句。测试用例同样遵守（`tmp/` 下诊断被屏蔽，此类问题不会被静态诊断提示）。
- 配置测试断言行为，不硬编码配置键数量。
- 文本文件（包括 Markdown）统一使用 UTF-8 无 BOM 和 CRLF；非空文件末尾恰好一个 CRLF。用 PowerShell 写文件时显式指定符合要求的编码，不依赖默认值。

## 调试与历史资料

- 类型不明时先用编辑器悬浮辅助核对，并区分扩展提供的结果与当前源码的 VM 行为。问题面板有诊断时先核对代码，仅在怀疑缓存时重启扩展的 LuaLS，再复查。
- 启动新的调试会话前先断开已有会话，用完也要断开。断点设在函数内的可执行语句上，或使用函数断点。
- 旧引擎的行为、内存测量及未决事项见[设计备忘](.agents/docs/design-notes.md)、[历史内存记录](.agents/docs/ast-coder-vm-memory.md)和[诊断实践纪要](.agents/docs/diagnostic-history.md)。[tree-sitter 预研](.agents/skills/luals-server-dev/references/tree-sitter-pre-research.md)暂停。
- review 意见以本仓库本地记录为准：审阅台账在[基线审阅台账](.agents/docs/code-review-log.md)，审查意见与 Tasklist 在[提交者意见与 Tasklist](.agents/docs/code-review-tasks.md)。用户要求读 review 时直接读这两份，不去查 GitHub PR。
