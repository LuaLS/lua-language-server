# 事实台账：求值上下文与失效时机（`script/node/runtime.lua` / `node.lua`）

格式：断言 / 证据 / 代码 / 状态。

## 同一项目按文件并行计算流图（2026-12-16）

- 断言：本机实验先发布快照，后补同版本流图。首次补全只完成 4 份流分析，另外 55 份仅有绑定。保留已完成的流图、接收其余后台图后，首次扫描没有额外的本地流分析。编辑撤回写入声明时若等待所有受影响文件重算，单次查询明显变慢。
- 证据：[流图发布、编辑与逐项核对](../../../../docs/v4-trial-2026-12-16.md#同一项目按文件并行计算流图)。主对照 18 个进程的响应一致。写入声明和别名撤回、恢复时，主动重算组各处理 309 个文件。重放旧图被拒收。
- 代码：`script/vm/ast.lua` 的 `prepareGraph` 和 `getGraph`、`script/vm/signature-writes.lua` 的 `prepareSignatureWrites` 和 `confirmSignatureWrite`。
- 状态：独立原型，按批次检查版本。单独重建时字段事实和同一结束位置的写入候选可能变序，已测节点的显示类型与就绪状态相同。未覆盖运行中取消。

## 跨版本只读视图（2026-12-16）

- 断言：本机实验中，解析后共享三列 AST 和四列词法绑定时，旧读者在编号撤回及槽位复用后仍读取旧值。双副本和四副本的回收后存活数据均下降，单次查询没有稳定提速。
- 证据：[只读视图实验与复测](../../../../docs/v4-trial-2026-12-16.md#同一项目共享只读快照与词法绑定)。2,593,122 个位置逐格一致，30 个进程响应与原单 VM 摘要一致，四个长序列进程结果相同。
- 代码：`script/vm/ast.lua` 的 `VM.Graph`、`script/vm/vm.lua` 的 `prepareSnapshot` 和 `publishPreparedSnapshot`。
- 状态：限独立实验，正式服务不含共享存储。

## 同一项目的语义副本（2026-12-16）

- 断言：一次全量扫描并连续九次修改互相引用类型的字段后，四个副本即使各只检查 77 至 78 个文件，每个仍保留 327 至 330 份绑定图。单 VM 保留 338 份。
- 证据：[同一项目内的语义并行实验](../../../../docs/v4-trial-2026-12-16.md#同一项目内的语义并行实验)。16 个进程的诊断与选定节点求值摘要一致，16 个使用点均能看到字段撤回和恢复。
- 代码：`script/vm/ast.lua` 的 `collectDeclarations`、`getBindings`、`getGraph` 和 `script/vm/vm.lua` 的 `flushPublications`。
- 状态：仅覆盖同代输入和独立 VM 副本。生产调度保持原状。

## 独立项目的共享声明更新（2026-12-16）

- 断言：合成的两个项目各自持有同名类型。相同共享字段被撤回时，两边的补全都移除该字段，悬浮变为 `any`，每个后台文件产生 8 条缺失字段诊断。字段恢复后诊断清空，私有字段始终只在所属项目出现。
- 证据：[独立实验的输入与测量](../../../../docs/v4-trial-2026-12-16.md#跨项目语义并行实验)。36 个进程共 3,780 项响应。同一项目数量下，串行、bee.thread、ltask 返回的有序结果摘要相同。
- 代码：`script/parser/worker.lua`、`script/vm/vm.lua`、`script/feature/completion.lua`、`script/feature/diagnostic/init.lua`。
- 状态：限同步执行的独立原型。正式 LSP 调度未改动。

## 类型包与自举联调（2026-12-16）

- 断言：连续编辑后的补全、悬浮、定义与最后一次诊断均响应最新版本。多个独立元组联合相乘时有候选预算。
- 证据：两轮 stdio 分别对 475 个文件收到 476 次推送，目标版本均为 7。CLI 检查 437 个文件，零诊断。参数组测试使用 1、3、7、12 组二选一的元组，分别得到 2、8、128、128 个候选。详细负载及观测值见[联调记录](../../../../docs/v4-trial-2026-12-16.md#复测记录)。
- 代码：`script/vm/signature-pack.lua`、`script/vm/signature-overload.lua`、`test/vm/signature-pack.lua`。
- 状态：本机复测通过。该轮 stdio 采用原有调度。

## 类工厂候选与首次补全耗时（2026-12-16）

- 断言：查询字符串字面量对应的类工厂候选时，稳定别名指向的普通函数可以只做词法绑定。函数补上 `@declareclass` 或局部变量被重赋值给类工厂后，仍识别新的类。全局名的直接写入按发布代复用，读点位置、来源歧义和文件撤回仍参与选择。
- 证据：`test/vm/class-factory.lua` 检查普通函数和稳定别名不会触发流分析，并覆盖上述两种变更。`test/vm/cache.lua` 检查字段写入、同文件先后顺序、不同来源冲突与撤回。`test/vm/flow.lua` 检查分支覆盖关系和同一段内不同接收者的重绑定来源。
- 代码：`script/vm/ast.lua`、`script/vm/class-factory.lua` 复用唯一静态函数的查找，不能排除类工厂时保留签名求值。`script/vm/flow-read.lua` 复用同一流点两次写入之间的可达写入，只为需要重绑定信息的读取复制候选。`script/feature/diagnostic/init.lua` 按文件诊断轮次整理节点，`different-requires` 先分段准备有实参调用的文件，再逐个查询签名。
- 对照：Windows 同一宿主、工作区和文件内容，基线进程通过 `package.preload` 加载 `a8fa982af` 的对应模块。每项各起两个新进程，第一轮旧版在前，第二轮新版在前，串行运行。仅单独定位热点时采集 Lua 指令栈，计时轮次不加载采样脚本。
- stdio LSP 在注册完成后打开 `script/language-server/capability/language-features/completion-options.lua`。首次补全从 882.8、955.4 毫秒降至 123.7、132.3 毫秒。每轮再连续编辑六次，改后补全 4.0 至 16.4 毫秒，悬浮和定义断言通过。四次均收到 468 个文件的 469 次诊断推送，编辑文件最终版本为 7。改后日志仍有 122、131 毫秒的连续执行区间。
- CLI 使用 `--check=. --check-format=json --check-out-path=tmp/cli-self-check.json --mem-limit=2`，每次独立输出与日志。431 个文件默认等级均为零条。墙钟从 20.99、24.27 秒降至 18.84、22.28 秒，进程 CPU 时间从 21.72、24.95 秒降至 19.75、22.86 秒。进程峰值工作集从 287、295 MiB 降至 278、281 MiB，最长未让出时间从 801、884 毫秒降至 376、561 毫秒。另加 `--check-level=Hint` 对照，115 条诊断的 JSON 逐字节相同。
- 状态：本仓库首次补全长时间占用明显缩短。两轮样本仅反映本次负载，不能据此估计其他工程或长期驻留内存。CLI 的跨文件首次收集仍有长时间片。

## 共享全局表的写入收集耗时（2026-12-16）

- 断言：同一根名在相同可见范围内重试未完成的求值，可以复用已排序的来源、按层组织的写入和冲突信息。外部同路径冲突不妨碍读取独立字段，当前文件的同路径写入优先。撤回冲突来源后结果更新。
- 证据：`test/vm/cache.lua` 覆盖上述冲突、读点换序、替换快照、未完成的整表和局部函数导出。具有返回注解的稳定函数导出无需为来源文件构建流分析。重赋值、显式类型和 `@cast` 分别保留更新后的函数、声明类型和转换类型。
- 代码：`script/vm/environment-field.lua` 整理写入路径并在求值前识别冲突。`script/vm/field.lua` 在整表构造确定不能完成时停止收集写入，单独查询一个字段时仍按键匹配。
- Windows 本机串行执行 `--check=. --check-format=json --check-out-path=tmp/cli-self-check.json --mem-limit=2`，按轮次隔离日志和输出。修改前两次墙钟 35.15、33.88 秒，修改后 19.54、19.71 秒，均为 431 个文件，默认 Warning 及以上为零。进程峰值工作集改前一次约 270 MiB，改后约 275、272 MiB。最长未让出时间分别从 1242、1218 毫秒降至 735、734 毫秒。自检包含启动与加载，不能代替编辑器请求延迟或 GC 后堆测量。
- 单独采样显示重复整理共享全局表写入是主要开销之一。首次调用的长时间片涉及基础类型的类工厂候选验证、共享成员初始化和跨文件流分析。首个文件下的 `different-requires` 时间包含工作区首次收集。
- 试过：按写入文件分别保留结果的一次自检为 36.32 秒，未采用。沿多级静态路径进一步隔离旁支，可以求出部分先前不完整的方法，但试验版自检出现 259 条诊断，包含试验代码自身问题和新暴露的判空、参数类型等诊断。未逐条定性，未合入这项语义变化。
- 状态：整仓自检耗时已恢复。首轮长时间片仍存在。

## 共享全局表的未完成字段影响其他成员（2026-12-16）

- 修复前：VS Code 中 `main.lua` 第 20 行的 `package.searchpath` 悬浮显示 `[candidate]`。在独立 LSP 会话中只加载 Lua 5.5 标准库和原文 `main.lua` 时无此标记。加入本仓库 `test.lua`、`make/bootstrap.lua`、`tools/locale.lua`、`tools/build-doc.lua` 和 `tools/build-config.lua` 后复现。
- 证据：复用 `test/lsp/stdio-restoration.mjs` 的会话入口，将下列两行分别放在两个文件中，第三个文件查询函数悬浮、调用结果和参数诊断。

```lua
package.path = package.path .. 'a'
package.path = package.path .. 'b'
```

```lua
local result = package.searchpath('vm', '?.lua')
return result, package.searchpath(42, '?.lua')
```

- 两行写入在同一文件时，首个返回值为 `string | nil`，数字实参报告 `param-type-mismatch`。拆分后函数悬浮带候选标记，返回值为 `any`，参数诊断消失。分文件写入两个固定字符串也正常。单独加载 `tools/build-config.lua` 也能复现，临时夹具将其 `root` 改为字符串常量后恢复。
- 反例：只在另一个文件给 `package` 的无关字段赋值为未解析调用的结果，同样触发回退。定义跳转仍指向标准库，签名帮助也带候选标记。将这次写入移到另一张表则恢复。换成用户声明的全局表和带签名的函数也复现。
- 原因：`script/vm/environment-field.lua` 的 `evaluateGlobalFieldTable` 逐项计算可见写入，任一初始化值未完成即返回未完成。跨文件读取还会经过 `script/vm/semantic.lua` 的递归保护。`script/vm/field.lua` 的 `evaluateField` 在接收者未完成时先于成员查询返回。`evaluateForNavigation` 和签名帮助可借用 `script/vm/ast.lua` 的 `getCandidateSignature`，该结果不参与调用求值。
- 修复后：上述独立 LSP 会话中，两种布局均得到 `string | nil`，参数误用均报告 `param-type-mismatch`。加入五个实际源文件时 `package.path` 仍为 `string`，悬浮和签名帮助直接显示 `package.searchpath` 签名。动态键未解析且存在唯一可借用的函数声明时，二者均保留返回列表，首行末尾显示 `-- unresolved`。
- 证据：`test/vm/cache.lua` 覆盖局部遮蔽、读点、冲突、文件替换及跨文件方法。`test/feature/partial-signature.lua` 核对调用结果、参数诊断和展示标记。共享全局表按首个静态字符串键限制写入范围，未确定结果不进入完整值缓存。
- 状态：已修复上述反例。

## 打开被忽略的标准库模板会污染项目全局绑定（2026-12-16）

- 断言：在 `d72016c61` 的 server 工作区，`.luarc.json` 忽略 `/meta` 且关闭被忽略文件的诊断。仅打开 `meta/template/basic.lua` 就会使普通项目文件同时看到模板与生成版标准库的全局函数。关闭它后恢复。
- 证据：Windows x64，VS Code 关闭该标签页后 24 个文件的 52 条 Warning 全部消失。独立 stdio 服务在同一次会话中依次拉取 `workspace/diagnostic`、按磁盘原文发送 `textDocument/didOpen` 后再次拉取、发送 `textDocument/didClose` 后再次拉取。报告的 URI 数为 457、458、457，非 Hint 数为 0、52、0。中间的 52 条与原面板的文件、行、列、诊断码逐项吻合。
- 证据：分别在 `script/feature/diagnostic/providers/different-requires.lua`、`script/runtime/make-env.lua` 和 `script/tools/path-table.lua` 查询 `type`、`assert` 和 `error`。打开期间三者的定义目标同时包含模板和 `meta/Lua 5.5 auto utf-8/basic.lua`，悬浮均为 `any`。打开前和关闭后都只指向生成版，悬浮恢复函数签名。
- 代码：`script/scope/scope.lua` 的 `testUri` 和 `watchFiles` 按路径归属发布打开文件。`script/feature/diagnostic/init.lua` 对忽略文件自身的诊断过滤不能阻止发布。`script/vm/environment-field.lua` 的 `evaluateEnvironmentField` 遇到不同来源的函数对象时无法确定唯一值。
- 状态：已复现，未修复。

## 名称依赖和文件诊断复用（2026-12-15）

- `test/vm/cache.lua` 核对未命中后增删声明、别名回退、传递及循环依赖。`test/feature/diagnostic/push.lua` 对比缓存和重新查询，新增、改名和撤回声明后缺失类型报告分别撤销、恢复、恢复。无关局部编辑保留原结果。
- `script/vm/dependencies.lua` 在替换索引前传播依赖。`script/feature/diagnostic/file.lua` 将文件诊断版本与求值缓存分开判断。新增或删除文件和未完整追踪的副作用仍保守失效。
- `test/feature/references/init.lua` 验证没有声明的类型使用位置、排除同名局部和泛型、默认环境与局部环境隔离。上述回归通过。

## S1 新VM 可独立加载目录并测量求值

- 断言：目录测试不启动 LSP，递归发布 Lua 文件后，再在同一求值上下文内查询快照。默认夹具显式断言跨文件求值结果；外部目录的完成数表示查询覆盖情况，不表示语义正确率。
- 证据：`test/project/snapshot.lua`。`--test project.snapshot --mem-limit=2`：2 个文件、0 条语法错误、3/3 个查询完成，跨文件表达式的返回类型为 `integer`，不再断言具体值 `42`。

- 实测：`--test project.snapshot --test-project=test/vm --mem-limit=2`：6 个文件、30,032 字节，默认解析配置下报告 1 条语法错误，724/1,922 个查询完成；加载/求值 CPU 时间为 0.009/0.003 秒；GC 后 Lua 堆为加载前 0.74、加载后 0.98、求值后 1.06 MiB。Lua 堆不等于进程驻留或峰值内存。
- 代码：`test/project/snapshot.lua`，通过 `script/vm/vm.lua` 发布并查询。
- 状态：成立（2026-11-29；目录测试入口与内置夹具已运行）。

## 语句注解：循环变量的 `---@param`

- 断言：紧贴 `for` 语句的注解组中的 `---@param <name> <type>` 按变量名作用于该 for 的循环变量，读取该变量得到注解类型，优先于迭代器推导。
- 证据：`test/feature/hover.lua`（`for k in` 与 `for k, v in` 两例）。
- 代码：`script/vm/ast.lua` 的 `bindBlock` 收集 `cat-param` 组内条目，`bindFor` 写入 `graph.declaredTypes`。
- 状态：成立；目标工程语义诊断入口未恢复，基线不可测。

## S2 局部读取提供声明类型，不向算术传播常量

- 断言：`local x = 1; return x` 得到 `integer`。对 `x` 后续赋值不改变初始化给出的声明类型。`1 + 1` 折叠为 `2`，`x + 1` 和 `(object.count) + 1` 只得到 `integer`。
- 证据：`test/vm/evaluation.lua`。新增读取回归在修正前得到数字 `1` 而失败；修正后 `--test vm` 和当前启用的全量测试通过。
- 代码：`script/vm/ast.lua` 的局部声明绑定、`script/vm/semantic.lua` 的 `evaluateInitializer` 和 `evaluateOperation`。
- 状态：成立。

## S3 显式类型随发布换代，未完成结果不入缓存

- 断言：单局部的显式 `string` 与 `any` 优先于隐式初始化类型。跨文件别名发布、替换、移除后，读取依次得到新类型或未完成；循环和不可见别名不产生完成态缓存。同名声明结果见 S5。类的直接声明字段不需要初始化表里存在同名字段。
- 证据：`test/vm/evaluation.lua`。显式 `string` 回归在接入前实际为 `integer`；修正后 `--test vm` 和当前启用的全量测试通过。目录夹具仍为 2 个文件、0 条语法错误、3/3 个查询完成，返回类型 `integer`。
- 代码：`script/vm/ast.lua` 的声明绑定、`script/vm/semantic.lua` 的命名类型求值与类字段查询。
- 状态：成立。

## S4 普通函数注解进入共享调用签名

- 断言：固定形参按名称补充基本类型，逆序注解不改变形参顺序；未标注项及默认返回仍为 `any`。多条返回注解保留 `integer, nil, string` 三个位置，不采用函数体或实参的值。跨文件全局函数的返回类型随发布从 `integer` 换为 `string`，删除声明后求值未完成且不缓存。
- 证据：`test/vm/evaluation.lua`、`test/vm/cache.lua`。参数和返回用例在接入前分别失败于默认 `any`；接入后 `--test vm` 和当前启用的全量测试通过。目录夹具维持 2 个文件、0 条语法错误、3/3 个查询完成及 `integer` 返回类型。
- 代码：`script/vm/ast.lua` 的普通函数声明绑定、`script/vm/semantic.lua` 的 `declaredSignature` 与 `applySignature`。
- 状态：成立。

## S5 命名类型合并与普通签名共享求值

- 断言：可见的同名别名求值取联合，若同名类可见则只取类。类的直接字段优先于继承字段，跨文件普通同键按文件名和 URI 顺序取第一项，反转发布次序不改变结果。类贡献换代立即更新后续查询；别名有循环时不缓存部分联合。普通签名按声明文件解析类型，并保留固定返回中的 `nil` 空槽。
- 证据：`test/vm/evaluation.lua`、`test/vm/cache.lua`。新用例分别在接入前失败于同名别名未完成、后续声明字段未完成、签名参数退回 `any`；接入后 `--test vm` 和当前启用的全量测试通过。内置目录仍为 2 个文件、0 条语法错误、3/3 个查询完成，返回类型 `integer`。目标工程语义诊断改前、改后、移除和新增均不可测。
- 代码：`script/vm/ast.lua` 的命名类型声明收集、`script/vm/annotation.lua` 的 `evaluateType`、`script/vm/class-field.lua` 的 `evaluateClassField` 与 `script/vm/signature.lua` 的 `declaredSignature`。
- 状态：成立。

## S6 内置类型经注解、别名和普通签名共享求值

- 断言：`any`、`unknown`、`truly` 和 `never` 经直接注解或别名读取均返回各自的抽象类型；`never` 与已完成的 `nil` 和未完成查询不同。`falsy` 是成员为字面量 `false` 和 `nil` 的联合，同名别名合并不重复其成员。普通签名保留预设名，调用结果保留 `falsy, nil, never` 三个位置，不采用函数体返回值。
- 证据：`test/vm/evaluation.lua`。接入前 `unknown` 求值未完成；接入后 `--test vm` 和当前启用的全量测试通过。独立目录夹具仍为 2 个文件、83 字节、0 条语法错误、3/3 个查询完成，跨文件返回 `integer`。
- 代码：`script/vm/semantic.lua` 的 `basicTypes`、`typeValue`、`evaluateType` 和 `applySignature`。
- 状态：成立。

## S7 求值器的类型警告复查

- 断言：在 VS Code「问题」面板按 `**/script/vm/semantic.lua` 筛选，求值器不再显示这一轮核对的警告。
- 证据：同一筛选改前 41 条，改后无结果；当前启用的全量测试及目录夹具通过。
- 代码：`script/vm/semantic.lua` 的 AST 与绑定图断言、可选节点守卫及类型对象识别。
- 状态：成立。

## S8 VM AST 绑定器的类型警告复查

- 断言：在 VS Code「问题」面板按 `**/script/vm/**` 筛选，不再显示 AST 绑定器的可选节点 ID 和初始化值类型警告。
- 证据：同一筛选改前 25 条，均在绑定器；改后无结果。当前启用的全量测试及目录夹具通过。
- 代码：`script/vm/ast.lua` 的声明扫描、赋值遍历和函数签名绑定。
- 状态：成立。

## S9 已知键命中状态独立于求值完成状态

- 断言：普通表的 `false` 值命中，写入 `nil` 后未命中，未完成的写入使存在性无法判定。类字段有声明即命中，即使其类型未解析；没有声明时，未解析的基类使查询返回无法判定。原求值结果不变。
- 证据：`test/vm/evaluation.lua`。新增断言在接口接入前失败，接入后 `--test vm` 和当前启用的全量测试通过；项目夹具仍为 3/3 个查询完成。
- 代码：`script/vm/field.lua` 的 `VM:getFieldStatus`、普通表写入查找和类字段查找。
- 状态：成立。

## S10 跨文件快照换代反映在悬浮响应

- 断言：依赖文件更新后，不变的请求文件仍使用同一份 AST，悬浮类型随依赖快照更新，UTF-16 范围不变。
- 证据：`test/lsp/hover.lua`。修复前实际返回 `table`；修复后依次返回 `integer`、`boolean`、`string`，当前启用的全量测试通过。用例直接调用协议 handler，不经过消息传输。
- 代码：`script/feature/snapshot.lua` 的抽象类型展示。
- 状态：成立。

## S11 普通表动态键与字段写入

- 断言：普通表按动态整数或字符串键读取已知字段的可能值；顺序写入覆盖同一具体键的旧值，分支、循环和跳转中的不确定写入保留可能值。显式写入的 `nil` 保留，无法确定的别名写入使求值未完成；跨函数调用的写入副作用不在本阶段范围内。
- 证据：`test/vm/evaluation.lua`，覆盖动态键、别名、覆盖、`nil`、循环和 `goto`；`--test vm` 通过。
- 代码：`script/vm/ast.lua` 收集字段写入和读点作用域，`script/vm/field.lua` 合并普通表字段可能值。
- 状态：成立。

## S12 注解记录动态键读取

- 断言：注解记录及其别名以动态字符串、`any` 和 `unknown` 键读取时合并具名字段；可选字段保留 `nil`，无匹配返回 `nil`，联合键分别读取并合并结果。
- 证据：`test/vm/evaluation.lua`。动态字符串键用例在修正前返回 `nil`；修正后 `--test vm` 通过。
- 代码：`script/vm/field.lua` 的记录字段读取，动态匹配复用 `matchesDynamicField`。
- 状态：成立。

## S13 注解记录交集

- 断言：注解记录的交集合并不同名字段，同名字段取类型交集；可选字段参与交集时保留符合两侧约束的 `nil`。别名、联合和嵌套记录沿相同规则处理，无法完成的递归交集返回未完成。
- 证据：`test/vm/evaluation.lua`。修改前 `{ x: 'x' } & { y: 'y' }` 的 `y` 返回 `nil`；修改后 `--test vm` 通过。
- 代码：`script/vm/annotation.lua` 的记录交集合并与递归保护。
- 状态：成立。

## S14 固定元组与注解记录交集

- 断言：固定元组与注解记录的交集同时保留数字槽与具名字段，两侧顺序不影响读取；动态键合并可能命中的值，两种形状均可参与现有泛型反推。涉及组合结果的交集若两侧元组槽不同则保持未完成。
- 证据：`test/vm/evaluation.lua`。修改前 `[1, 'second'] & { n: false }` 的 `n` 返回 `nil`；修改后 `--test vm` 通过。
- 代码：`script/vm/annotation.lua` 合并形状，`script/vm/field.lua` 查询数字槽和具名字段，`script/vm/type.lua` 保留两者的类型身份。
- 状态：成立。

## S15 形参读取取 `---@param` 声明类型

- 断言：函数体内读取带 `---@param` 注解的形参，得到该注解声明的类型；未注解形参读取仍为 `any`（签名条目没有值类型时按 `typeValue` 回退）。
- 证据：`test/vm/coder.lua`。修复前 `---@param u string` 的参数读值 `nil`（`complete=true`）；修复后 `--test vm` 通过。
- 代码：`script/vm/ast.lua` 的 `bindFunction` 记录形参所属函数与序号，`script/vm/signature.lua` 的 `evaluateParameter` 解析函数签名，`script/vm/semantic.lua` 的 `evaluateInitializer` 消费。
- 状态：成立。

## S16 `---@type` 按位置绑定多名 `local`

- 断言：`---@type A, B` 分别绑定 `local x, y` 的第一个和第二个变量；单类型只绑定第一个；注解覆盖右侧推断结果；循环体内首句注解同样生效。
- 证据：`test/vm/coder.lua`。修复前多值 `local` 完全跳过注解（`x` 读值 `nil` 或右侧推断值）；修复后 `--test vm` 通过。
- 代码：`script/vm/ast.lua` 的 `bindBlock` 按名字顺序与类型子节点顺序配对。
- 状态：成立。

## S17 函数体返回推断

- 断言：无 `---@return` 注解时，函数签名按函数体内每个 `return` 的位置求值并取并集（`return 1, 2` → `(1, 2)`；分支两个返回 → `(1 | 3, 2 | 4)`）；已有注解时不推断。推断跳过嵌套函数，递归函数靠 `graph.inferring` 防环；求值不完成时保持默认 `any`。
- 证据：`test/vm/coder.lua`。修复前未注解函数一律返回 `any`。
- 代码：`script/vm/signature.lua` 的 `inferFunctionReturns`（`declaredSignature` 用 `canInferReturns` 标记默认返回），`script/vm/semantic.lua` 的函数值求值路径。
- 状态：成立。

## S18 分支内的全局写入对外可见

- 断言：`do` 块与 `if`/`elseif`/`else` 分支内的全局写入，在之后的读取点都按最近写入求值（各分支各自可见）。
- 证据：`test/vm/coder.lua`。修复前分支内的写入被丢弃（只共享了 `environments`，未共享 `globalWrites`）。
- 代码：`script/vm/ast.lua` 的 `VM.Graph` 子图初始化共享 `globalWrites`。
- 状态：成立。

## S19 泛型 for 的元素类型

- 断言：`for x, y in next do` 与 `for x, y in pairs() do` 的循环变量取迭代函数返回的对应位置（`1`、`2`）；迭代值不是签名时保持未知。循环体内首槽排除停止迭代的 `nil`，保留 `false`；不以此收窄其他槽。
- 证据：`test/vm/coder.lua`（原行为修复前循环变量读值为 `nil`）；`test/vm/evaluation.lua` 断言首槽 `false | nil` 得到 `false`；`test/feature/diagnostic-vm.lua` 断言只报告可空的第二槽。
- 代码：`script/vm/ast.lua` 的 `bindFor` 记录 `loopVariables`（变量→迭代表达式与位置），`script/vm/signature-overload.lua` 的 `evaluateLoopVariable` 求值。
- 状态：成立；首槽修复后无探针项目报告 342 → 339。

## S20 `---@type` 作用于全局赋值目标

- 断言：`---@type fun(): (boolean, number)` 后 `F = xxx`，读取 `F` 得到该签名，`R1, R2 = F()` 按位置得 `boolean`、`number`；泛型函数类型按实参实例化（`fun<T>(x: T): T[]` → `1[]`）。多目标赋值时尾调用按显式右值个数偏移取返回位。
- 证据：`test/vm/coder.lua`。修复前全局赋值目标不绑定声明类型，读取与调用均不完成。
- 代码：`script/vm/ast.lua` 的 `bindBlock`（`declaredTypeKinds` 含 `cat-function`，赋值目标按位置绑定）与 `bindAssignment`（`position - valueCount + 1` 槽位），`script/vm/environment-field.lua` 的 `evaluateEnvironmentField` 优先返回声明类型。
- 状态：成立。

## S21 `---@generic` 声明式签名

- 断言：`---@generic T` 与 `---@param x T` / `---@return T[]` 组成的函数签名可实例化：`F(1)` 得 `1[]`；纯泛型形参按名字绑定，`T[]` 等复合类型延迟到实例化时按绑定求值。
- 证据：`test/vm/coder.lua`。修复前该形状求值不完成（泛型表为空且签名缺 `uri`）。
- 代码：`script/vm/signature.lua` 的 `declaredSignature` 收集 `cat-generic`/`cat-generics` 并按 `generic`/`expression` 构造槽位。
- 状态：成立。

## S22 裸全局引用随跨文件快照更新

- 断言：从默认共享环境的裸名写入或读取处查询，可找到同一 VM 的跨文件读写，包括只读文件；同名局部与独立 `_ENV` 不混入。`includeDeclaration=false` 排除写入。依赖文件发布新快照或撤销后，不再返回旧范围。
- 证据：`test/feature/references/init.lua`。实现前跨文件回归预期 3 处、实际 2 处；实现后引用套件通过。
- 代码：`script/vm/ast.lua` 收集裸名候选并用绑定图核验，`script/feature/references.lua` 从当前快照转换位置。
- 状态：成立；目标工程语义诊断基线不可测。

## S23 Custom Node 联合复用 VM 值语义

- 断言：包装和拆包保留显式 `nil`、`false` 与记录对象身份。联合展平并去重；同型记录保留双方字段来源，不改写输入。
- 证据：`test/vm/type-value.lua`。实现前缺包装入口；实现后 `--test vm.type-value` 通过。
- 代码：`script/vm/union.lua` 的 `Custom.Node` 与 `VM.Union`。
- 扩展运算：交集和差集与注解复用同一套求值。交集得到的显式 `nil` 是完成结果；递归别名导致的未完成结果不转成 `nil` 类型，后续联合和差集也保持未完成。`test/vm/type-value.lua` 覆盖以上区别。
- 状态：成立；尚未接入别名回调，目标工程语义诊断基线不可测。

## S24 Custom 静态声明参与普通别名绑定

- 断言：自定义注释块的静态头登记为普通别名，同名同参量共同入选、不同参量不入选；文件局部别名不跨文件可见，替换或撤销快照使旧贡献失效。绑定不执行求值体。
- 证据：`test/parser/snapshot.lua`、`test/vm/type-value.lua`；解析、类型求值与全量测试通过。
- 代码：`script/parser/init.lua` 提取静态头，`script/parser/cats.lua` 生成别名快照，沿用 `script/vm/annotation.lua` 的匹配入口。
- 状态：成立；尚未执行自定义代码。

## S25 Custom 别名在显式启用的 VM 中按需求值

- 断言：静态别名绑定不执行求值体，启用后同参量普通别名和 Custom 结果合并。求值体只收到包装实参及字面量构造，不继承宿主全局环境；运行失败或返回非扩展节点保持未完成，显式 `nil` 仍可完成。替换快照后可求得新结果。
- 证据：`test/vm/type-value.lua` 覆盖 Union、零参、宿主全局和节点内部字段不可见、默认禁用、非法结果与快照换代。
- 代码：`script/vm/annotation.lua` 的别名展开，`script/vm/union.lua` 的不透明包装，`script/vm/vm.lua` 的显式执行开关。
- 状态：成立；未加入资源限制、模块返回值或编辑器回调，外部语义诊断基线不可测。

## S26 模块返回值按调用文件解析并保留字段位置

- 断言：签名内别名按声明文件绑定，只读模块返回接口按调用文件解析；同名模块不串用。具名字段跳到当前模块快照中的来源，缺字段、过时快照、撤销和循环不返回旧位置。同名普通函数不触发模块查询。
- 证据：`test/feature/definition/init.lua`，定义套件覆盖 `require`、其他函数名、调用方目录、更新前后和循环。
- 代码：`script/vm/annotation.lua` 传入只读接口，`script/vm/signature.lua` 保留调用文件，`script/scope/scope.lua` 复用路径查找，`script/vm/semantic.lua` 查询当前快照。
- 状态：成立；目标工程语义诊断基线不可测。

## S27 标准库 require 默认推断首返回值

- 断言：未打开 Custom 执行开关的 Scope 能通过发布的 `package` 标准库快照推断 `require` 的首返回值。排除唯一匹配的调用文件；存在其他匹配时保留其字段值和定义。模块转发、循环和同名局部函数按各自语义处理。
- 证据：`test/feature/definition/init.lua`。原先默认工作区的跨文件结果预期 1 处、实际 0 处；接入后返回目标字段的精确位置。改写生成文件后不执行其回调，恢复原文后恢复推断；工作区自身的自定义别名也不执行。
- 代码：`meta/template/package.lua` 的标准库签名，`script/scope/scope.lua` 的生成文本核对，`script/vm/semantic.lua` 的模块返回值求值。
- 状态：成立；目标工程语义诊断基线不可测。

## S28 模块名编辑器行为绑定到可信库的别名声明

- 断言：`ModName` 是普通文件局部别名。feature 层按当前快照及别名节点查找回调，不按函数名或别名字符串分派；回调不接收宿主对象，不执行项目脚本。
- 证据：`test/feature/definition/init.lua` 覆盖内置声明、自定义函数、同名局部遮蔽、未注册同名别名、快照替换、调用方路径配置、自身排除及光标前缀替换；外部语义诊断基线不可测。

## S29 Custom 数组构造与逐成员映射

- 断言：Custom 求值体通过显式上下文构造数组。直接构造保留联合元素，逐成员映射才生成数组的联合；显式 `nil`、`false` 不丢失，递归输入或单个映射结果未完成时不返回部分结果。宿主全局和节点内部仍不可见。
- 证据：`test/vm/type-value.lua`。接入前单值数组用例在展开时未完成；接入后专项与当前启用的全量测试通过。
- 代码：`script/vm/annotation.lua` 注入上下文，`script/vm/union.lua` 包装现有数组构造和联合运算。
- 状态：成立；目标工程语义诊断基线不可测。

## S30 Custom 字段变换保留定义来源

- 断言：`Partial<T>` 通过显式上下文把具名记录与类字段变为可选，保留字段值、原定义与继承覆盖选择，不改输入。替换或撤销类快照后不返回旧来源；不支持的形状和未完成字段不会变成空记录。
- 证据：`test/vm/type-value.lua`。接入前记录变换无法完成；接入后专项与当前启用的全量测试通过。
- 代码：`script/vm/field.lua` 枚举具名字段，`script/vm/annotation.lua` 提供不透明字段句柄并构造记录。
- 状态：成立；目标工程语义诊断基线不可测。

## S31 Custom 变换链划定联合分支范围

- 断言：`chain` 开启独立变换链，`every` 拆分联合，`result` 合并并返回普通节点。链内数组逐分支构造，链外数组以整个联合为元素；交集先求交，内外链互不影响，不能返回未收尾的链或部分成功的结果。
- 证据：`test/vm/type-value.lua`。接入前变换链用例未完成；接入后覆盖链内外数组、嵌套、交集、字段来源及未完成传播。
- 代码：`script/vm/union.lua` 的变换链；字段枚举复用 `script/vm/field.lua`。
- 状态：成立；目标工程语义诊断基线不可测。

## S32 模块名跳转返回全部匹配

- 断言：`ModName` 按搜索顺序返回全部候选，排除调用文件；`Module<T>` 仍只取首个候选的返回值，授权不变。
- 证据：`test/feature/definition/init.lua`。新增用例原先只返回一个目标，接入后返回两个，首返回值仍来自首个目标。
- 状态：成立；目标工程语义诊断基线不可测。

## S33 Custom 只读类型查询随快照更新

- 断言：`c.type` 按别名声明文件解析非参数化类型。缺失与显式 `nil` 区分；递归保持未完成，声明发布、替换与撤销后不复用旧结果。
- 证据：`test/vm/type-value.lua`。专项与全量测试通过；目标工程语义诊断基线不可测。

## S34 Custom 值段与定义段独立执行

- 断言：同一别名的值段与定义段独立保存，字符串和注释中的标记不切段。动态值段可直接读取局部 `c`；静态类型照常参与收窄。当前可信快照的定义段按顺序一次返回跳转目标，未授权、失败或无结果时不返回部分目标。
- 证据：`test/parser/snapshot.lua`、`test/vm/type-value.lua`、`test/vm/narrowing.lua`、`test/feature/definition/init.lua`。改前分段快照用例产生解析错误；接入后专项和全量测试通过。目标工程语义诊断基线不可测。

## S35 真值泛型与空返回路径

- 断言：`truly` 约束保留候选的真值部分，不确定的名义类型保持未完成；`never` 与其他类型合并时移除，独立时保留。返回包固定槽含 `never` 的路径不污染其他可能路径；变参尾槽可不存在。
- 证据：`test/vm/type-compatibility.lua`、`test/vm/type-value.lua`、`test/vm/evaluation.lua`、`test/feature/hover.lua`。修复通用重载筛选和表交集后，`test/feature/diagnostic-vm.lua` 的函数式及表式 `__index` 用例通过；目标工程语义诊断基线不可测。
- 状态：成立。

## S36 嵌套回调泛型与记录索引交集

- 断言：回调返回的函数签名可经记录字段反推泛型；记录与单侧索引表交集同时保留具名与索引字段。确定的结构重载优先于裸泛型，不匹配、未知字段及相互竞争的候选分别按对应规则处理。
- 证据：`test/vm/evaluation.lua`、`test/feature/hover.lua`、`test/feature/diagnostic-vm.lua`。目标工程语义诊断基线不可测。
- 状态：成立。

## E1 求值期不失效：入口 lock、静默点批量 flush

- 断言：一次求值（值推导 / 遍历）从进入到结束期间**不生效任何缓存失效**；失效被推迟到该次求值结束
  （最外层 `exitEval` → `unlockCache` 锁归零）后**批量**生效。失效与求值交错会让节点换身份，
  基于身份的环保护随之失效（先例见 `classes.md` F25 的爆栈）。
- 旧引擎证据（Git `e9e6ab8fc`）：`test/node/eval-context.lua`（①嵌套求值共享可见、出栈回外层；②`withEval` 内抛异常后 ctx 栈清空；
  ③求值期内 `flushCache` 被推迟：期间缓存值不变、出栈后失效生效）
- 代码：`script/node/runtime.lua` 的 `enterEval/exitEval/evalContext/withEval`
  （ctx 栈**按协程隔离**：以 `coroutine.running()` 为键的弱键表 —— LS 的 task 会交错，单一栈会弹错协程的 ctx）；
  入口锁与 ctx 同在 `enterEval/exitEval` 里配对；`flushCacheNow` 加 test 断言「`cacheLocked > 0` 不得旁路」
- 落地范围（2026-09-30 收口，**已全覆盖**产出类型求值的入口）：`script/feature/diagnostic/file.lua`
  （按文件诊断的 task body）、`script/language-server/capability/language-features/` 下的
  `hover.lua` / `completion.lua` / `go-to-definition.lua` / `go-to-references.lua` /
  `go-to-implementation.lua`（在求值调用外各包一层，不重排缩进；`---@async` 贴在**调用**上、闭包不换行、
  结果经闭包外 `local` 带出）
- 包装位置断言：SHALL 落在 **capability 调用点**（`enterEval` 的锁与 ctx 栈按 `scope.rt`），
  SHALL NOT 下沉到 `ls.feature.*` 函数内部 —— 那会让测试与内部调用路径也隐含「求值期」语义
  （已落地的 5 处均为调用点包装，保持一致）
- 状态：成立（2026-09-30；全量 `--test` 与目标工程扫描下断言**零命中**）

## E2 per-eval 与 per-traversal 的环保护必须分开

- 断言：求值期的环保护分两类，**不能混**：
  - **per-traversal**（"这一次遍历别绕回同一节点"）：`simplify` / `each` / `every` / `isTableLike` 等
    的局部 `visited`（`ls.util.visited` 9 处、手写 `visited = visited or {}` 13 处、每次新建 8 处）。
    作用域就是"这一次调用"，**由各自内部维护**；接进 ambient ctx 会让同一次求值里第二个独立遍历
    吞掉合法的重复访问（`union:each/every` 的 `visited` 还是公开 API 参数）。
  - **per-eval**（"这一趟求值里这个环已处理过"）：跨节点互递归的那部分，放 ctx：
    身份键（`ctx.visited` / `ctx.inProgress`）与**结构签名键**（`intersection` 的
    `Node.Intersection.EvalState`）。
- 断言（结构键）：`intersection` 的环保护键是 `rawSignature(rawNodes)`，**节点被重建后依然有效**，
  SHALL NOT 换成身份键（身份会随重建失效，是本轮 147k 爆栈的诱因之一）。
- 旧引擎证据（Git `e9e6ab8fc`）：`test/node/eval-context.lua`；`intersection.lua` 的 `evalState`（有 ctx 用 ctx、无 ctx 退回模块级）；
  数字：目标工程 `[Intersection] values cycle detected` 日志数 2 → 2（未增）
- 代码：`script/node/node.lua`（`Node.ResolveContext` 增 `inProgress` / `intersection`）、
  `script/node/intersection.lua`（`Node.Intersection.EvalState` + `evalState`）
- 收编（2026-09-30，`ls.util.simplify` / `ls.util.visited`）：11 处完全同形的 `simplify` 覆盖体
  （`call/fcall/field/index/list/param_of/select/spread/subtract/ternary/variable`）各收敛成一行，
  另 2 处线程式手写守卫（`union:isTableLike`、`variable:hasAssignedField`）换用 `ls.util.visited`；
  两轮净 **-75 行**、目标工程 154（0/0）。**其余手写 `visited` 形态不同/作用域自足，不收编**
  （`class.lua` 按名去重、`completion/string.lua` 别名链、`node.lua` 链式循环、`runtime-helper.lua` 队列、
  `variable.lua` 的局部递归、`union.lua:124` 集合去重）
- 状态：成立（2026-09-30）

## E3 占位只放 ctx，不进缓存（只缓存完成态）

- 断言：同一节点重入时的「未完成态占位」SHALL 放在 `ctx.inProgress`（身份键，生命周期=一次求值期），
  SHALL NOT 写进 getter 缓存字段；占位作为结果返回时 `needCache = false`（只缓存完成态）。
  这样求值中途异常也不会把"半成品"永久留在缓存里。
- 历史证据（旧 tracer 已移除）：`test/node/eval-context.lua` 原即时写回用例；`test/node/tracer.lua` 的收窄/反推用例。
- 代码：`script/node/variable.lua` 的 `M.__getter.value`（唯一把占位写缓存字段的地方，已迁移；
  无 ctx 时退回旧写法保持行为一致）；`rt.PROVISIONAL` 仍作为**类型/识别标记**保留
  （`runtime.lua` 的 preset、`tracer.lua:387/441`、`union.lua:155/163` 的检查不动）
- 状态：成立（2026-09-30）；**未解决**：`Select.value` / `FCall.returns` 这类值节点的"早期结果被缓存"
  仍存在（见 `returns.md` F2 —— 那两条的 stale 值不在 `Variable.value`，本轮未顺带修掉）

## E5 外部诊断批扫必须与真实诊断调用点使用相同求值边界

- 断言：批扫按文件调用 ls.feature.diagnostic 时也需 withEval，避免求值中 currentValue 被 flush；边界放调用点，不下沉 feature。
- 旧引擎证据（Git `e9e6ab8fc`）：test/project/external-diagnostic.lua；test/feature/diagnostic/need-check-nil.lua 首两例（赋值键守卫/无守卫）；目标 main.lua:41，独立 probe string，但无边界批扫读 string | nil，currentValue 为空，重走后 string。
- 代码：批扫调用点 scope.rt:withEval；真实入口 feature/diagnostic/file.lua:refreshNow 既有同形包装。
- 实测：97 → 127 条，位置/code 差分打印移除 3 / 新增 17；main.lua:41、luadoc.lua:1080、library.lua:323 移除。总数与差分不一致尚需核实重复 key；新增中 completion.lua:848 有 func 真值守卫仍报 nil，parser/compile.lua:3411/3417 的 exp 由非 nil 构造或已守卫返回分支保证，属于候选引擎误报，不能归为合理真实新增。
- 新增 global.lua:276 的 name 确可 nil（getfield 分支缺少 setfield 分支既有的 if not name then return end），是合理暴露；vm/tracer.lua:188-194 的 obj 来自必有 base 或 assign，自身注解不含 nil，仍待求值取证。
- **2026-10-10 收口**：重复 key 已核实：原 97 条=65 个位置，新 127 条=79 个位置；8 个 assign-type-mismatch 坐标重复从各 5 条到 7 条，多重集合移除 3 / 新增 33，唯一位置移除 3 / 新增 17。批扫现在打印唯一位置并另列原始条数，不删除明细。
- **锁内语义写入实测**：先缓存 node.value=string | nil，再 setCurrentValue(string)，锁内仍读旧值，test/node/eval-context.lua 首例修复前失败。setCurrentValue 写入后仅清 self.value，普通 flushCache 的依赖级联仍延迟；修复后 string/nil 两次写入可见，普通失效延迟旧测试仍绿。
- 数字：锁定方案 127 → 117（移除 10 / 新增 0）；相对原无锁 97 → 117，唯一位置 65 → 69（移除 4 / 新增 8），剩余 parser 字段族候选误报另列 open。
- 已知反例：global.lua:276 真实 nil 风险在此修法后不再报；最小 `local name; if flag then name='x' end; consume(name)` 也漏报。根因入口为无初值 local 未在 flow 发 NIL（architecture 已记录），不应把这条消失当修复成果；本轮不扩大到初始化语义。
- 状态：成立（调用点与当前值写入已修；剩余字段族、未初始化局部漏报另列 open）

## E4 面板/诊断的缓存陷阱：跨文件改动不会让已缓存文件重算

- 断言：`vfile.diagnostic` 的结果按 `calculated && version == vfile.version` 命中缓存；
  改**别的文件**（如 `node.lua`）不会让已分析过的文件（如 `intersection.lua`）重算
  ⇒ 本仓库问题面板会出现**旧缓存告警**。排查面板时先确认是不是缓存，必要时 touch 该文件触发重算。
- 证据：2026-09-30 实测 —— 修好 `node.lua` 的 `---@field` 后 `intersection.lua` 仍报 `inject-field`，
  touch 该文件后消失；目标工程侧同一现象见[诊断实践纪要](../../../../docs/diagnostic-history.md)第二十四轮（缓存 30 条 vs 重算 63 条）
- 代码：`script/feature/diagnostic/file.lua` 的 `refreshNow`（缓存判断在 task 体内）
- 状态：成立（2026-09-30）

## 静态全局写入的最近来源（2026-12-12）

- 断言：相同 VM 代数内，没有该名候选写入的两个文件可共享各来源末次静态写入的节点。来源文件内部读点可能只能看见前一次写入，甚至看不到写入。通过环境别名的字段写入不能复用这份静态结果。
- 证据：`test/vm/cache.lua` 对比两个调用方、首个写入之前及两次写入之间，继续验证替换、移除和通过局部环境别名重新写入。见 `script/vm/ast.lua` 与 `script/vm/vm.lua`。
