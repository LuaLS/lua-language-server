# 模块分工

## Parser
- `script/parser/init.lua`：Lua 解析入口，构造带节点和错误范围的 AST 快照。
- `script/parser/lexer.lua`、`script/parser/expression.lua`：分词、字面量和表达式解析。
- `script/parser/cats.lua`：LuaCats 解析；`script/parser/guide.lua`：访问快照节点与位置。
- `script/parser/worker.lua`：子线程解析入口。绑定阶段的诊断在 VM 中生成，不属于解析错误。

适用场景：
- 新语法支持。
- LuaCats 注解语法。
- parser 错误恢复、name/token 规则调整。

## 旧 Node Runtime（历史参考）
- `script/node/init.lua`：加载所有 node kind 和 runtime helper。
- 代表性节点包括 alias、class、union、intersection、function、variable、field、narrow、ternary。

旧实现的约定（不适用于当前 VM）：
- 新 node 模块必须在 `script/node/init.lua` 注册。
- 优先使用公开 Node API，如 `findValue`、`each`、variable child accessors。
- runtime 已有类型信息时，不要在 feature 层重复扫描原始 LuaDoc 文本。

## VM

- `script/vm/init.lua`：声明 `ls.vm` 并统一加载 VM 的实现。
- `script/vm/vm.lua`：声明主类 `VM`，通过 `ls.vm.create()` 创建实例；管理 AST 快照发布、声明索引和缓存生命周期。
- `script/vm/declaration-archive.lua`、`script/feature/diagnostic/shared-input.lua`：封装大工作区的双向声明索引。按名字存储时使用当前批次的文件编号，目录顺序变化时按 URI 转换。
- `script/vm/declarations.lua`、`script/vm/member-names.lua`：共用声明收集与成员权限规则。共享批次在解析线程收集，主 VM 核对规则后发布。
- `script/parser/shared-snapshot.lua`、`make/graph-column.cpp`、`make/cold-data.cpp`：在批次间共享只读快照和列，按需恢复压缩内容。按文件大小调度用 `nodeCount`，避免为排序展开整份快照。
- `script/vm/graph-cache.lua`、`script/language-server/idle.lua` 负责限制空闲保留的绑定图以及归档关闭文件的正文和快照。活跃求值及被依赖的图有独立的保护条件。
- `script/vm/ast.lua`、`script/vm/semantic.lua`、`script/vm/flow.lua`、`script/vm/type.lua`：分别负责 AST 绑定、求值、流收窄和抽象类型。
- `script/vm/graph.lua` 区分词法绑定、按读点准备流分析和完整图。`flow-plan.lua` 判定函数分组与回退条件，`test/vm/flow-lazy.lua` 测试与完整分析的一致性。
- `script/vm/flow.lua` 组织块分析和可达性查询。`flow-build.lua` 连接分支与跳转，`flow-event.lua` 记录有序读写及调用影响，`flow-subject.lua` 确定可跟踪的对象。
- `global-source.lua` 收集读点可见的共享写入、定位根对象并核对来源是否唯一。`global-binding.lua` 解析环境别名、共享引用和类绑定。`test/vm/global-source.lua` 覆盖对象替换、逆序读取和跨文件更新。
- `flow-facts.lua` 传播路径事实并记录有效的读点条件，`flow-mask.lua` 定义共用位标记。`flow-cast.lua` 传播类型转换，`flow-closure.lua` 处理闭包创建点，`flow-terminal.lua` 复核终止调用，`flow-narrow.lua` 按既有事实筛选成员。
- `script/vm/flow-read.lua` 沿可达前驱收集局部与字段写入，只消费已有流图与事件。
- `script/vm/semantic.lua` 保留节点分派和求值入口。`semantic-local.lua` 求局部绑定、初始化值与可达赋值的类型，`semantic-narrow.lua` 对读点应用比较、断言和转换，`semantic-module.lua` 处理文件与模块的返回值。
- `script/vm/speculative.lua` 维护推测标记和返回包。`speculative-use.lua` 按词法绑定收集方法、字段和实参用途，`speculative-candidates.lua` 按调用方的可见范围查询候选类。`speculative-method-result.lua` 只在方法签名和实参一致时提取共同返回类。
- `script/vm/call-arguments.lua` 负责实参求值、分支、上下文位置和转发截取。`argument-effects.lua` 按匹配的签名判断写入、可变性和延迟回调。`signature-forward.lua` 绑定转发形参并投影内层签名。
- `script/vm/signature-context.lua` 按调用点恢复回调形参。只在单签名且缺失实参不参与泛型绑定时，才用其他实参提供推测。
- `script/vm/array-builder.lua` 合并读点可达的追加元素。`instance-record.lua` 按需索引局部记录的写入、别名和传参位置，实际写入能力由 `argument-effects.lua` 核对。
- `script/vm/signature-overload.lua` 识别可调用值并查询参数候选。`signature-compatibility.lua` 检查签名和返回序列的兼容性。`overload-match.lua` 匹配和比较重载，`overload-selection.lua` 处理接收者、严格要求和编辑时的回退，`overload-call.lua` 执行候选求值与结果合并。
- `script/vm/signature.lua` 定义签名身份、类型节点查询和展示。`signature-declaration.lua` 构建声明，`signature-function.lua` 分析函数实现。`signature-binding.lua` 收集泛型输入，`signature-instance.lua` 实例化并求值，`signature-check.lua` 按参数选择诊断证据。
- `script/vm/field.lua` 负责按读点求值和检查写入。`VM:getFieldStatus` 独立于求值完成状态返回 `found`、`missing` 或 `unknown`。
- `script/vm/field-receiver.lua` 统一确定接收者的绑定、类、导航回退和返回表来源。`field-key.lua` 求出键，处理联合、动态键、静态路径和按键限制的查询。
- `script/vm/raw-field.lua` 按原表身份筛选写入并求出字段值与定义，沿返回链访问每个返回点。`instance-field.lua` 处理实例、捕获和跨方法写入。`table-fields.lua` 用同一批读点规则处理表预览、迭代、实参和模块导出。
- `script/vm/field-type.lua` 负责记录、数组、元组、索引、写入期望类型和类字段展示。`field-navigation.lua` 处理定义与实现来源。`field-completion.lua` 收集候选并按权限过滤。

- `script/vm/class-factory.lua` 按实际函数签名确认类名候选。`script/vm/type-visibility.lua` 统一处理 Root 优先级、局部声明和类扩展。
- `script/vm/class-field.lua`：按快照索引类声明，处理继承、泛型实参、可见性和重载。查找来源可选声明、写入或默认顺序。字段记录单独保存可选性与定义来源。
- `script/vm/environment-field.lua`：共享环境写入树、环境字段和环境类型转换。`script/vm/field-key.lua` 负责动态键分类与匹配。
- `script/vm/table-argument.lua`：调用点的表实参补全和字段定义。公开入口由 `script/vm/init.lua` 加载。

## 导航和诊断共享的数据

- `script/feature/navigation.lua`：引用与实现共享的节点种类、表构造所属声明、当前位置与目标范围。初始表归属查绑定图的 declaredInitializers。
- `script/feature/references.lua`、`script/language-server/reference-locations.lua` 负责按文件收集引用和分段转换位置。跨文件查询同时核对输入版本与语义代次，引用和代码镜头共用过期检查。
- `script/feature/write-targets.lua`：按不可变 AST 弱缓存赋值、函数、局部函数和 cast 目标。导航同步读取，诊断分段构建，发布前取消不会留下半成品。
- `script/feature/diagnostic/block-scope.lua`、`global-scope.lua`：块和全局声明只在同一份文件诊断参数内复用。跨文件定义的节点号必须回到所属快照查询。

## 旧 VM 与 Coder（历史参考）
- `script/vm/init.lua`：加载 VM 核心模块。
- `script/vm/virtual_file.lua`：文件级语义容器。
- `script/vm/coder/`：按 AST kind 注册 provider，用 `getKey`/`makeVarKey` 定位节点或变量；`addDisposer` 与正向登记配对，文件重编译时清除旧贡献。

旧实现的调试与查询约定：
- 先用 `vm:getNode(source)` / `vm:getVariable(source)` 走已有源码节点映射。要调试生成逻辑，查看 `coder.code` 或失败时的 `tmp/LAST_CODE`，不要在 feature 层解析中间代码。
- `Variable:getChild` / `getChilds` 查询字段变量，`get` 查询值字段，`getExpect` 查询预期字段。区分 `getExpectValue`、`getGuessValue` 与 `value`，不要另做一套变量或字段索引。
- `addAssign` / `eachAssign` 管理共享赋值记录；`shadow(value)` 共享 master 的声明与赋值记录，也可有自己的 `assignValue`。它不是跨分支状态快照。
- 参数与返回位置优先复用 `Node.FCall`、`Node.List` 和 `select`；不要把多返回当成普通数组再猜边界。

## 旧 Variable 与类型绑定关系（历史参考）

`Node.Variable` 上有两个关键集合，在 feature 层经常需要用来判断变量的绑定来源：

| 字段 | 含义 | 对应 LuaCats 注解 | coder 调用 |
|---|---|---|---|
| `variable.types` | 变量被 `---@type X` 标注 | `catstatetype` | `var:addType(type_node)` |
| `variable.classes` | 变量是 `---@class X` 的声明者 | `catstateclass` | `var:addClass(class_node)` |

### 从 source 找到 variable

```lua
local variable = vm:getVariable(source)
```

`vm:getVariable(source)` 委托 `virtual_file:getVariable(source)`。先按 provider 契约取得 VM 和 source，例如 definition 用 `param.vm`，completion 用 `param.scope.vm`，两者都可从 `param.sources[1]` 取首个候选。

- `source` 是 `LuaParser.Node.Base`（如 `local`、`var`、`fieldid`、`catid` 等）。
- 返回 `Node.Variable?`，找不到时为 `nil`。
- **注意 shadow variable**：全局赋值 `t = {}` 中的 `var` 节点是 shadow，`addType`/`addClass` 等操作会被转发到 `masterVariable`。直接读 `variable.types` 可能为 nil，需用 `variable.masterVariable or variable` 拿到存储实际状态的节点。

### 常见判断模式

```lua
-- 判断 local/var 变量是否通过 @type 显式标注（而不是类的定义者）
local variable = vm:getVariable(source)
if variable then
    local effective = variable:getMasterVariable()
    local isTypeRef = effective.types ~= nil
end
```

- `effective.types ~= nil`：变量通过 `---@type X` 持有类型，属于类型使用者。
- `effective.classes ~= nil`（且无 types）：变量是 `---@class X` 的声明变量，属于类的定义者。
- `source.kind == 'catid'`：光标直接位于 `---@type <?A?>` 中的类型名，也是类型使用者。

### 相关文件
- `script/node/variable.lua`：`Node.Variable` 定义，含 `types`、`classes`、`addType`、`addClass`。
- `script/vm/coder/state.lua`：`tryBindCat()`，在编译 local/var 时将 catgroup 中的 `catstatetype`/`catstateclass` 绑定到变量。
- `script/vm/vm.lua` + `script/vm/virtual_file.lua`：`getVariable(source)` 实现。

## Language Features
- `script/feature/`：高层语言特性。
- `script/feature/hover.lua`：悬浮选点、provider 注册与 Markdown 渲染；内置查询在 `script/feature/hover/providers.lua`。
- `script/feature/completion.lua`：补全查询入口、provider 注册及代码候选，按原优先级顺序加载内置 provider。
- `script/feature/completion/comment.lua`：注释区域标记、LuaDoc 标签、类型、`@cast` 目标和参数名。
- `script/feature/completion/string.lua`：根据赋值、字段与调用上下文补全字符串枚举。
- `script/feature/completion/metadata.lua`：从候选的语义值与来源汇总说明和文档。
- `script/feature/helper.lua` 的 `providers()` 已提供优先级及查询控制；按具体 feature 的公开注册入口扩展，不另建分发表。
- `script/feature/text-scanner.lua`：为 completion 做光标上下文扫描。

适用场景：
- completion 路由与 provider 行为。
- definition、hover、reference 等 feature 逻辑。
- 位于快照 AST 和 VM 之上的特性层 helper。

## Language Server
- `script/language-server/language-server.lua`：生命周期、transport loop、request resolution。
- `script/language-server/language-client.lua`：client capability 处理。
- `script/language-server/task.lua`：请求级 Task 与取消（`ls.task`）。
- `script/language-server/progress.lua`：VSCode 进度条（`ls.progress`）。
- 用 `ls.capability.register` 接入协议方法，用 `document:makeLSPConverter(server.positionEncoding)` 做请求坐标转换；跨文件用 scope converter，不手算 UTF 偏移。
- 服务端主动请求和通知复用 `language-client.lua` 的 `request`、`awaitRequest`、`notify`。
- 详细的 Task / Await / Progress 语义见 [task-await-progress](./task-await-progress.md)。

适用场景：
- request lifecycle。
- capability negotiation。
- transport 相关行为。

## Scope、文件与异步

- `ls.scope.find` / `findDocument` 查询归属；`waitReady` 等待加载和索引。配置用 `scope.config:get(uri, key)`，复用目录、客户端与默认配置解析。
- LSP 文档同步复用 `ls.file.applyClientChanges`，由 file 层处理版本、增量文本和变更事件，document 监听事件更新缓存。工作区词候选由 `scope.wordIndex:match(prefix)` 提供。
- 任务取消由 `Task` 处理，扫描循环用 `ls.await.step(interval)` 创建计步闭包。需要移到 worker 的工作复用 `ls.async.create`、`request`、`awaitRequest` 和 worker 入口的 `resolve(method, params)`，只传可序列化普通数据。

## Tests
- `test.lua`：测试启动与 filter 支持。
- `test/parser/`：parser 覆盖。
- `test/vm/`：VM 绑定、类型、求值、流分析和缓存回归；`test/vm/coder.lua` 是现行套件中的迁移回归文件，不依赖旧 Coder。
- `test/feature/`：面向最终行为的 feature 测试。
- `test/feature/init.lua`：活动 feature 套件的注册及 `TEST_FRAME` 等夹具；现行补全入口为 `feature.completion-vm`、`feature.completion-postfix`。
- `test/lsp/`：直接调用注册 handler 的进程内协议回归。

适用场景：
- 让测试尽量贴近你实际修改的子系统。
- 复用活动套件的 `TEST_FRAME` 等 helper，而不是手写零散断言。
