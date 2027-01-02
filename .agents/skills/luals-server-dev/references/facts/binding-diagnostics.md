# 事实台账：绑定阶段诊断

## 二进制内容与诊断清除

- 断言：含零字节的模拟资源和两种字节码使用空快照，无声明、单词和诊断。源码切换到二进制时清除旧声明，按客户端原文应用增量编辑恢复源码，关闭后重新使用磁盘内容。
- 反例：合法标识符前缀、非 ASCII 文本、字符串或注释中的零字节、孤立的非零异常字符不会阻断后续源码诊断。
- 证据：`test/feature/binary.lua`、`test/lsp/stdio-restoration.mjs`。

## 文件初始环境与闭包

- 断言：`runtime.environment` 指向可见类时，裸名和显式环境字段的错误实参均报告 `type-param-mismatch`，封闭类缺失字段报告 `undefined-env-child`。类型名不可见时在文件开头报告一条 `cats-undefined-name`。
- 反例：同名局部环境遮蔽配置，重新赋值后不再按旧签名检查。嵌套函数捕获稳定环境后，配置别名与显式声明的类均保留参数检查。
- 断言：配置的类或记录别名、显式局部环境、环境形参和已重绑到有类型表的隐式环境中，裸名赋值和显式字段赋值采用同一写入约束。写只读字段时定位到裸名，给必填字符串写入空值时定位到值。两个新建全局提示均跳过已声明字段。
- 反例：只匹配宽泛索引的名字、重绑或遮蔽为普通空表后的同名写入仍按配置接受新建全局检查。闭包捕获的初始环境后来被重绑，不能用初始类型断定写入错误。
- 证据：`test/feature/environment.lua`、`test/config/init.lua`。

## 固定字符串键的补全和定义跳转

- 断言：外部读取私有或受保护的固定字符串键、写入私有键以及读取匹配私有命名模式的键时，报告 `invisible`。子类方法读取父类私有键也报告。
- 反例：本类方法可以访问这些成员，子类方法可访问受保护成员，显式公开的固定键即使命中私有命名模式也不报告。构造式和点号补全只显示当前位置可见的字段。
- 证据：`test/feature/diagnostic/member-names.lua`、`test/feature/completion-key.lua`。
- 代码：`script/vm/declarations.lua`、`script/vm/class-field.lua`、`script/vm/member-access.lua`、`script/vm/constructor-fields.lua`。

## 类前的弃用标记不传给首个字段

- 断言：类前与字段前各有一个弃用标记时，类变量读取及被标记字段的读写均报告，未标记的首字段不报告。
- 反例：类与后续变量间有空行，或同组内出现后一个未标记的类时，不把类标记传给新变量。跨文件撤回和恢复字段标记，只有该字段的读取随之变化。
- 证据：`test/feature/diagnostic/deprecated-meta.lua`。
- 代码：`script/feature/diagnostic/providers/deprecated.lua`。

## Lua 5.5 显式全局声明的类型与环境

- `test/feature/global-declaration.lua` 中，带前置常量属性的两个全局名分别取整数与字符串类型，两个错误初值各自报告一次。无初值的声明保留显式类型。通配声明无多余值诊断，多出一个真实初值时仍报告一次。
- 同一套件核对类字段、函数输入与返回、表内回调、后续覆写和多返回值。局部或隐式环境重绑后，裸名与环境表字段读回相同的写入。跨文件改类型、撤回和恢复时悬浮、定义与未定义诊断随之更新，私有名在外部始终没有定义。

## 按实际变参位置保留别名查询和模块路径功能

- 断言：同一个变参加载器通过 `Lua.RequireName` 以两个不同模块名加载相同文件时，`different-requires` 标出两个实参，全量和按文件检查一致。方法和回调转发保留实际位置。
- 反例：`Lua.ModName` 仅提供路径编辑能力，不参与加载记录。空变参、普通数组、无关类型及被遮蔽的同名声明不按元素或外层别名命中。
- 测试：`test/feature/diagnostic/different-requires.lua`、`test/feature/metaprogram.lua`、`test/feature/definition/init.lua`。

## 已弃用模块的声明与使用（2026-12-26）

- 断言：声明文件内，给本文件已弃用的局部或全局模块定义静态成员、直接返回模块时，根名称不报 `deprecated`。
- 反例：动态下标赋值、函数体内读取、传参、建立别名和调用方法仍报告。普通文件的成员定义和导出仍按读取处理。
- 实测：Skynet、Penlight、Garry's Mod 和 smbx2-lunalua 共减少 67 条。Skynet 的两处实参和 luvit 的一处弃用字段读取仍报告。
- 证据：`test/feature/diagnostic-vm.lua`、`test/feature/diagnostic/deprecated-meta.lua`。
- 代码：`script/feature/diagnostic/providers/deprecated.lua`。

## 循环和条件分支错用关键字（2026-12-22）

- 断言：`while` 和两种 `for` 错用 `then`，或 `if`、`elseif` 错用 `do` 时，只在错误关键字上报告预期项。保留块体、局部变量与后续返回语句。
- 反例：其他缺失分隔符不消费下一个记号。真正缺失的 `end` 仍单独报告。
- 证据：`test/parser/snapshot-grammar.lua`、`test/feature/diagnostic-vm.lua`、`test/tools/locale.lua`。
- 代码：`script/parser/init.lua`、`script/feature/diagnostic/syntax-messages.lua`。

## 未打开文件的默认警告（2026-12-21）

- 断言：默认启用的内置警告覆盖未打开的工作区源码。磁盘文件未被客户端打开时，传入错误类型的参数仍由拉取诊断报告 `type-param-mismatch`，定位到实参。
- 反例：显式将该规则设为 `Opened` 时，同一文件不报。`unused-local` 默认仍是 `Hint` 和 `Opened`，三条缺少文档的规则仍为 `None`。`check` 会对所有项目源码应用 `Opened` 规则。
- 证据：`test/config/compatibility.lua` 和 `test/feature/diagnostic/pull.lua`。ZL1 双工作区以 Lua 5.4 分别检查 245 和 53 个文件，最后的 148 和 17 条警告与 Insiders 面板按路径、行列、诊断码和等级逐项一致。若 CLI 沿用 Lua 5.5，旧版 `collectgarbage` 参数会额外触发 5 条警告。
- 性能：固定同一份 Lua 5.4 输入副本，串行运行 `--test project.snapshot --mem-limit=2`，各三轮取中位数。客户端诊断墙钟 6.877 → 8.448 秒，云端 0.677 → 0.811 秒。诊断后执行完整回收，Lua 堆分别为 56.00 → 55.53 MiB 和 13.42 → 14.32 MiB。性能副本早于最后一个 UI 事件字段收窄，包含一条额外警告。此处不含加载时间，也不代表进程峰值。
- 代码：`script/feature/diagnostic/define.lua`、`script/feature/diagnostic/init.lua` 和 `script/cli/project.lua`。
- 状态：成立。

## 单文件诊断需要全局模块引用（2026-12-20）

- 断言：工作区诊断延迟为负时仍按需判断模块名冲突。在支持共享列的多线程大工程里，加载结束释放原生传输批次。只查一个文件时，若缺少大量模块引用，可将未打开文件交给临时线程收集引用和依赖。仅在文件版本、会话、快照及语义状态仍一致时接收。未产生模块引用的目标不启动此扫描。
- 反例：先在主线程展开每个带参数调用的文件再逐一求值，会让单份报告占用整个工作区的中间图。只认直接函数名会漏掉间接调用。单文件在准备期间遇到新的工作区分派时，两边各启动一批会重复求值。
- 证据：`test/feature/diagnostic/parallel.lua` 同时检查排队取消、两个读取共用一组线程、临时线程没有生成其他文件的完整诊断、随后变更模块名及由工作区接手。实测见[单文件回放](../../../../docs/v4-parallel-diagnostics-20261219.md#关闭自动工作区诊断)。
- 代码：`script/scope/{scope,graph-batch}.lua`、`script/feature/diagnostic/{parallel,worker,shared-input}.lua`、`script/feature/diagnostic/providers/different-requires.lua`。

## 连续输入与工作区检查（2026-12-19）

- 断言：未发布的连续修改在每一步都保留相同长度的未变前缀与后缀、确认为同一编辑行时，可以用首尾两版重新检验局部性。有效输入视图恢复原文时，文档版本前进，已发布树、绑定和语义代次保持不变。旧的解析请求仍须作废。
- 断言：同代同配置的定时事件可以等待已登记代次检查的工作区任务完成，结束时复核是否仍有过期报告。显式刷新、取消及代次变化分别走原有路径。上一代如果尚未汇总所有文件，仍可传递版本有效的候选和上次交付的冲突表。只在当前清单完整、文件报告身份与修订仍匹配时重新选择候选。
- 反例：只看长度会把另一成员误认为原文。只检查最后一次编辑会漏掉被闭包捕获的旧名称。吞掉检查中的定时事件会遗漏已过期文件，直接重启会打断等待首诊的客户端。用中间代的清单完整性代替每份候选的有效性，会导致多次输入后大量文件重新求值。
- 证据：`test/lsp/completion.lua`、`test/lsp/diagnostic-edit.lua`、`test/feature/diagnostic/{push,pull,different-requires}.lua`，另见[连续编辑实测](../../../../docs/v4-parallel-diagnostics-20261219.md#恢复原文与定时检查)。
- 代码：`script/scope/document.lua`、`script/vm/{vm,diagnostic-edit}.lua`、`script/feature/diagnostic/scope.lua`、`script/feature/diagnostic/providers/different-requires.lua`。

## 局部编辑与诊断修订（2026-12-19）

- 断言：同一配置、会话、已发布前一版本的单次编辑，若两端都是可验证的普通注释或无引用的简单局部读取，可只刷新本文件报告。仍须保留旧的模块和类型依赖，供其他文件的旧报告继续使用。
- 反例：只看文本会把长字符串内形似语句的内容或捕获后续全局写入的局部声明当成独立读点。连续两次修改中，只检查第二次会漏掉第一次的导出变化。撤销时旧版本已不属于当前文档，必须从已发布绑定取旧图。
- 证据：`test/lsp/diagnostic-edit.lua` 对照编辑与撤销、闭包、赋值、类型引用、注解归属、跳转、语法错误、上游变化与未发布编辑。实测见[局部编辑与诊断修订](../../../../docs/v4-parallel-diagnostics-20261219.md#局部编辑与诊断修订)。
- 2026-12-20：同一判定适用于函数体与嵌套块。检查实际所属函数的跳转和当前块内的前置注解。匿名回调、分支、同名参数、闭包捕获和 repeat 条件的反例均由同一套件覆盖。另用[双文件回放](../../../../docs/v4-parallel-diagnostics-20261219.md#函数体内的局部读取)核对调用方的报告。
- 代码：`script/scope/document.lua` 记录范围，`script/vm/vm.lua` 核对发布状态，`script/vm/diagnostic-edit.lua` 验证语法树与绑定，`script/vm/dependencies.lua` 只调整诊断修订与依赖的释放时机。

## 多个诊断线程与过期报告（2026-12-19）

- 断言：一个未打开的工作区文件可以由后台检查，即使前台已经查询过它的绑定。过期报告可供刷新期间读取，新的后台结果必须通过旧报告身份、快照、会话、配置和诊断修订校验。模块引用在各分区汇总后才发布。
- 反例：仅在第一轮保留并行输入，DM44 改动后整批检查回到主线程，一次补全等待 630 ms。编辑打断第一批检查时保留旧批次也不可靠，第二次准备可能遇到尚未发布的新快照。按当前快照重新分派可立即撤销上一次传输。原生压缩列的迭代器不枚举表上的局部覆盖，重打包时必须单独合并。
- 证据：`test/feature/diagnostic/parallel.lua` 的 `module-split-late`、`module-split-preview`、`module-split-cancel`、`module-split-retry` 检查跨分区冲突、局部接管、撤销、重试和旧报告保护。`test/vm/graph-transfer.lua` 检查原批次释放后再次传输、独立只读引用的生存期和覆盖值。`diagnostic-type-roots` 用标准库返回值的别名和工作区同名类核对类型根，同时要求全文件检查不能漏报真正未知的字段。
- 代码：`script/feature/diagnostic/parallel.lua`、`script/feature/diagnostic/shared-input.lua`、`script/feature/diagnostic/threads.lua`、`script/parser/shared-snapshot.lua`、`make/graph-column.cpp`。主线程和诊断线程都在加载快照前调用 `script/scope/load.lua` 的 `Scope:bindTypeRoots`。测量见[并行语义诊断与交互回放](../../../../docs/v4-parallel-diagnostics-20261219.md)。

## 工作区模块引用报告复用（2026-12-19）

- 断言：仅移交仍使用同一批模块引用的旧报告。保留通过规则开关、行内抑制和去重的候选。补齐少量缺失的引用清单后，只有目标冲突状态改变的报告需要重新筛选。旧报告身份、打开状态、文档版本、语义修订、元编程和配置必须匹配。
- 反例：一份无外部使用者的文件增加普通读取，也曾让另外 990 个模块使用者重新执行所有规则。只比较全局冲突集合能加速普通编辑，却仍会在一个目标出现新别名时重跑无关规则。检测到前台已有引用扫描便放弃复用，撤销耗时可从约 50 毫秒退回近 6 秒。
- 证据：`test/feature/diagnostic/different-requires.lua` 中的 `MissingModuleProbe` 检查跨多代出现、保留、解除冲突、行内禁用、普通诊断顺序和无关报告身份。`test/feature/diagnostic/parallel.lua` 的 `recheckModules` 同步改动字段写入，必须重新取得普通语义报告并拒绝被前台替换的结果。
- 代码：`script/feature/diagnostic/providers/different-requires.lua`、`script/feature/diagnostic/batch.lua`、`script/feature/diagnostic/file.lua`。

## 已知字段的诊断查询（2026-12-19）

- 断言：检查具名字段时先查字段状态，只有结果是缺失才求完整接收者并检查是否适用该规则。保留原有对不确定状态、普通表方法和写入目标的处理。
- 反例：预先求整个共享表的值，会为不相关的字段构造流图。DM44 在切换文件后仍检查上一个文件中的字段，查询一次触发 15 份流图，包含一份 31,685 节点的文件。
- 证据：`test/feature/diagnostic-vm.lua` 中的 `SharedFields.ready`。原版触发了另一份文件的流分析，新版检查完已知字段后另一份文件的流图仍未就绪。
- 代码：`script/feature/diagnostic/providers/undefined-field.lua`、`script/vm/field.lua`。

## 单文件模块补查与工作区分派（2026-12-19）

- 断言：单文件检查和工作区首诊都在等待同一批流图时，建图完成不代表文件分工已经确定。共享批次在等待建图前登记分派任务，辅助扫描启动或分派退出时解除等待。提前取消分派不会取消仍有效的单文件请求。
- 反例：在压缩列上直接筛选调用点，减少了扫描期间的让出。未协调分派的试验版在一万文件回放中出现 61.69 秒的分派间隔、227 次超时警告，单文件完整报告耗时 79.58 秒。只验证候选和报告内容未发现这个问题。
- 证据：`test/feature/diagnostic/parallel.lua` 的 `module-dispatch` 与 `module-dispatch-cancel` 固定单文件先醒、工作区仍等待的次序。两者都收到一条模块冲突且没有泄露 `moduleTarget`。`test/feature/diagnostic/different-requires.lua` 检查没有匹配和末次匹配之后的长尾仍计入让出预算。
- 代码：`script/feature/diagnostic/batch.lua`、`script/feature/diagnostic/providers/different-requires.lua` 和 `script/metaprogram/typed-calls.lua`。实测见[首诊分派和压缩列筛选](../../../../docs/v4-first-diagnostics-20261219.md)。

## 工作区诊断旧编号的读取（2026-12-19）

- 断言：同一文档先传过期编号，再用转义文件名传当前编号，只返回一次 `unchanged`。缺失的同一文件也只收到一份空的 `full` 报告。
- 反例：已有文档命中缓存时仍可能传入不同的 URI 表示，直接按字符串比较会把一个文件误当成两个。取消读取 512 个旧编号后，已发布的报告仍能按原编号复用。
- 证据：`test/feature/diagnostic/pull.lua` 的 `checkWorkspace` 在任务第一次让出时取消，再次拉取并核对两份报告。
- 代码：`script/language-server/capability/language-features/diagnostic.lua` 在构建本次请求的编号表时处理 URI。

## 单文件与工作区同时补查模块引用（2026-12-19）

- 断言：入口文件先等全局引用，工作区随后将另一份文件交给辅助线程。两边以不同名称加载同一模块时，入口收到一条 `different-requires`，同名时没有冲突。单文件报告均不包含内部字段 `moduleTarget`。没有单文件请求等待的批次不提前交付引用。
- 反例：交付前取消工作区任务、交付后由客户端接管辅助文件，入口仍可得到完整的冲突报告。在恢复入口前把另一文件改为同名加载，会终止旧请求，新的查询没有冲突。
- 证据：`test/feature/diagnostic/parallel.lua` 的 `module-preview`、`module-preview-same`、`module-preview-cancel`、`module-preview-opened`、`module-preview-changed`。固定在单文件任务已等待共享图、首诊尚未启动的时点，使用任务控制执行顺序。
- 代码：`script/feature/diagnostic/parallel.lua` 检查辅助文件的快照、会话和版本。`script/feature/diagnostic/providers/different-requires.lua` 将提前核对的引用用于当前代的冲突判断，完整报告另行验收。

## 转发回调的形参来源（2026-12-19）

- 断言：按类型识别转发实参时，约束在回调的声明文件求值，参数位置取自外层调用。自定义转发函数传入普通函数和方法时，`callsWithType` 分别读到第 2 和第 3 个实参。同为字符串的另一别名未命中。
- 反例：只有入口文件参与本轮检查时，补查另一文件中的转发调用曾少报一处 `different-requires`。直接传入受 `Lua.RequireName` 约束的回调时，从包装函数自身查泛型也会漏报。把方法接收者当成路径会漏掉第二个转发实参。
- 证据：`test/feature/diagnostic/different-requires.lua` 对照先检查两个文件与只检查入口、泛型、方法和字面量重载。`test/feature/metaprogram.lua` 对照实参序号与字面量。只查找路径的 `Lua.ModName` 未产生冲突。
- 代码：`script/vm/signature-forward.lua` 按调用形式排列原声明的形参，`script/metaprogram/typed-calls.lua` 和 `script/feature/helper.lua` 从同一来源获取约束。

## LuaJIT 扩展常量（2026-12-18）

- 断言：扩展常量及常量函数的写入报告 `syntax-set-const`。内层局部声明、函数名、参数和循环变量与可见扩展常量同名时报告 `syntax-declare-const`，关联位置指向该常量。
- 反例：离开常量所在块后同名声明合法。标准 Lua 的局部只读属性不禁止内层同名声明。
- 证据：`test/feature/diagnostic-vm.lua` 的 LuaJIT 常量赋值及重声明范围，`test/vm/evaluation.lua` 的常量与函数读取。
- 代码：`script/parser/init.lua`、`script/vm/binding-diagnostics.lua` 和 `script/feature/diagnostic/providers/binding.lua`。

## 复合赋值读写同一目标（2026-12-18）

- 断言：启用相应非标准符号后，局部变量的复合赋值读取旧值再写回。已知为表的接收者通过安全字段或安全下标写入后，后续字段读取能取得新值。左侧可跳转原声明，后续读点取得新值。更新右侧后，悬浮结果也更新。
- 反例：常量目标仍报告 `syntax-set-const`。内层同名局部变量不会修改外层。修复前左侧报告 `undefined-global` 且后续读点仍是初值。
- 证据：`test/vm/evaluation.lua` 的连续写入、自引用、字段、下标、右移和调用返回值，`test/feature/diagnostic-vm.lua` 的绑定与常量写入，`test/lsp/stdio-restoration.mjs` 的定义及编辑后悬浮。
- 代码：`script/vm/ast.lua`、`script/vm/flow.lua`、`script/vm/expression.lua` 和 `script/vm/binding-diagnostics.lua`。

## 重复方法的关联抑制（2026-12-17）

- 断言：重复定义同一个方法时，对任意一处应用 `disable-next-line`，关联的另一处不再单独报告 `duplicate-set-field`。
- 反例：同一张表的另一个方法未被抑制，仍报告两处。原始样例在修复前只抑制了第二处。
- 证据：`test/feature/diagnostic-vm.lua` 的连续点号和冒号定义，`script/feature/diagnostic/providers/duplicate-set-field.lua` 和 `script/feature/diagnostic/init.lua`。

## 未使用的函数与变参的淡化范围（2026-12-16）

- 断言：`unused-function` 从 `local` 覆盖到配对的 `end`，不含后续语句。`unused-vararg` 覆盖完整变参声明，包含 Lua 5.5 的可选名称。两条诊断的范围重叠时，LSP 仍分别发送 `Unnecessary` 标签。
- 反例：函数本身被使用、变参只被赋值时，变参诊断不会覆盖函数体。
- 证据：`test/feature/diagnostic-vm.lua` 的完整声明范围与命名变参用例，`test/lsp/stdio-restoration.mjs` 的单文件推送用例。
- 代码：`script/feature/diagnostic/providers/unused-function.lua` 和 `script/feature/diagnostic/providers/unused-vararg.lua`。
- 状态：成立。

## CLI 检查的文件状态和等级（2026-12-16）

- 断言：项目检查对匹配的源码应用 `Opened` 规则，按最终诊断等级过滤。默认 Warning 会过滤 `unused-local`，传入 `--check-level=Hint` 时能看到该提示。语法错误在 Error 下保留。JSON 坐标与 LSP 的 UTF-16 范围一致。
- 反例：被排除目录中的语法错误和关闭诊断的路径规则内的未定义全局名均不报告。前次报告非空但提高等级后不再有匹配项，结果必须覆盖为空对象。
- 证据：`test/tools/cli.mjs` 的独立进程回归，含共享目录、中文与 emoji 列号。当前工作区运行 `--check=. --check-format=json --check-out-path=tmp/cli-self-check.json --mem-limit=2` 返回 0，默认阈值未报告诊断。
- 代码：`script/cli/project.lua`、`script/cli/check.lua`、`script/feature/diagnostic/init.lua`。
- 状态：已满足。

## 元编程慢执行诊断（2026-12-15）

- 断言：单次初始化或回调的协程运行时间超过 500,000 μs 时报告 `slow-metaprogram`，默认等级为 Information。每个入口的每个阶段只报告一次峰值及超限次数。普通回调的范围覆盖正文首个非空行，初始化覆盖块头名称。别名声明后有空行和缩进时，修复前范围为空，修复后选中第一行正文内容。
- 反例：A 运行 2 ms、恢复 B 运行 10 ms、A 再运行 3 ms 时，A 的 wall 为 15 ms，运行时间为 5 ms。单次运行正好 500 ms、仅 wall 超限或连续 7 次各运行 120.784 ms 均不报告。单次运行 500.001 ms 时报告。取消挂起的回调不计次。
- 展示：模拟三次执行累计运行 63 ms、含等待合计 153 ms，中文 CodeLens 分别显示 CPU 耗时 63 ms 和真实时间 153 ms。查看未执行的别名显示零次，未创建执行入口。移动同一别名保留次数，修改正文或更名后归零。
- 证据：`test/vm/clock.lua`、`test/feature/metaprogram.lua`、`test/feature/meta-resources.lua`、`test/lsp/capability.lua`、`test/lsp/stdio-completion.mjs`、`test/lsp/stdio-restoration.mjs`。
- 代码：`script/tools/await.lua` 通知切出的协程与切入的协程，`script/metaprogram/performance.lua` 统一累计单调时钟的微秒差值并生成 CodeLens 和诊断。
- 状态：成立。Windows x64 定向测试及两组 stdio 回归通过。

## 元编程诊断和资源查询（2026-12-15）

- 断言：同一诊断 ID 的候选按稳定顺序选取。运行期报错丢弃本次提交，不切换到备用实现。移除所选声明后剩余实现才接管。声明无效期间仍可解析抑制注解的名称。
- 反例：相同的字符串底层类型不能替代形参的别名身份。只查找模块的参数不计入多名称加载。缺参保留下标，显式传入 nil 还保留实参节点。
- 证据：`test/feature/metaprogram.lua`、`test/feature/meta-calls.lua`、`test/feature/meta-format.lua`、`test/feature/diagnostic/different-requires.lua`。资源测试见 `test/feature/meta-resources.lua` 和 `test/lsp/stdio-restoration.mjs`。
- 代码：`script/metaprogram/registry.lua` 收集声明，`script/metaprogram/providers.lua` 缓冲本次结果，`script/metaprogram/resources.lua` 记录类型求值依赖。
- 状态：成立。已验证仅修改外部资源时，透明别名的悬浮类型随之更新。

## 解析错误的范围过滤（2026-12-14）

- 断言：同范围和完全被上一条保留范围包含的解析错误仅显示首条。连续跳过的错误不改变比较基准。绑定错误仍独立输出。
- 证据：`test/feature/diagnostic/pull.lua` 中半写的括号表达式在 AST 中保留两条错误，语法快报与完整诊断均只显示 `miss-exp`。`test/feature/diagnostic/push.lua` 中五个范围在过滤后保留首条、部分重叠和分离的三条。
- 代码：`script/feature/diagnostic/providers/syntax.lua` 的 `collect` 按解析顺序过滤，保留原始错误列表。
- 状态：成立，定向和全量测试通过。

## 类表导出时的必填字段（2026-12-12）

- 断言：主块直接导出局部类表或其具名字段时，按可达的实际值检查必填字段。允许初始化期间暂缺。可选、允许空值、条件写入、未知调用和重绑新表不报。元文件跳过，字典索引签名不要求每个键存在。
- 证据：`test/feature/diagnostic-vm.lua` 的 Exported 覆盖精确范围、显式空值只报一次、别名、补写和放行场景。
- 代码：`script/feature/diagnostic/providers/missing-fields.lua` 遍历主块返回点，`script/vm/field.lua` 的 getMissingExportFields 查询实际字段状态。
- 状态：成立，全量测试通过。

## 跨文件弃用与工作区诊断范围（2026-12-12）

- 断言：字段定义由来源 URI 和该快照的节点号共同定位。当前快照中同号节点的弃用标记不能污染外部字段。声明替换后下一轮立即按新快照匹配。
- 证据：`test/feature/diagnostic-vm.lua` 的 LocalRecord 和 OtherRecord 在修复前误报一次，修复后依次为 0、1、0，且命中外部字段读取位置。`test/feature/diagnostic/push.lua` 覆盖重复 URI、扫描与文档重叠、取消及换代。
- 代码：`script/feature/diagnostic/providers/deprecated.lua` 按快照索引声明；`script/feature/diagnostic/scope.lua` 对 URI 求并集后排序。块作用域和显式全局声明按文件诊断复用。
- 状态：成立，定向及全量测试通过。

## 工作区诊断中的模块候选复用（2026-12-12）

- 断言：同一模块的候选可共享。排除当前文件和按距离排序必须逐调用方执行。文件集、快照代次或搜索配置变化后，旧命中和空结果均失效。
- 证据：`test/project/require-path.lua` 覆盖增删、不同调用文件及严格模式切换；`test/feature/definition/init.lua` 覆盖首次未找到后发布模块、增加同名候选及移除候选；`test/project/snapshot.lua` 验证完整扫描。
- 代码：`script/scope/require-path.lua` 的 collectCandidates、pathCache 和 searchFiles。参考 v3 的 workspace/require-path.lua 中 findUrisByRequireName，按 v4 的配置指纹和快照代次失效。
- 状态：成立。仅依赖 invalidateVisiblePaths 会在直接发布新快照时复用旧空结果，已有跳转定义回归可检出。

## F14 绑定错误与语义诊断独立输出（2026-12-12）

- 断言：六类绑定错误保持编译错误级别和同文件关联位置；只接受显式点名禁用。语义报告按码与起点保留首条，不覆盖同范围的绑定错误。
- 证据：`test/feature/diagnostic-vm.lua`、`test/feature/diagnostic/pull.lua`、`test/feature/diagnostic/push.lua` 覆盖绑定规则、禁用、UTF-8/16、冷热缓存及同范围三条报告。跳转找不到标签时标记标签名，不包含跳转关键字。
- 代码：`script/feature/diagnostic/providers/binding.lua` 消费当前图，`script/feature/diagnostic/init.lua` 先过滤后去重。下方未接入说明为历史状态。
- 状态：成立。换代时挂起的工作区和文件任务取消，未发布贡献和定时器清空；触发换代的任务自身也不再继续。无报告的块扫描同样可以让出和取消。

## F13 局部环境重绑的多路径注解

- 断言：局部环境各可达赋值来源均有类型注解、且声明及实际环境均明确缺少裸名时，报告 `undefined-env-child`；任一路径无注解或实际有字段时保守跳过。
- 证据：`test/feature/diagnostic-vm.lua` 的局部环境双分支、初始声明与分支重绑、无注解路径和已有字段反例；修复前双分支未报告。
- 代码：`script/vm/ast.lua` 保留赋值目标的注解来源；`script/feature/diagnostic/providers/undefined-global.lua` 按可达来源检查声明，再查询实际环境字段。
- 状态：成立（2026-12-08）；全部启用测试通过，目标工程语义诊断基线不可测。

## F12 cast 目标按环境字段声明而非值判断

- 断言：`unknown-cast-variable` 对局部重绑环境的裸名及字段链根名，存在可见声明时不报告，即使构造键或写入的值为 `nil`；完全缺失时精确报告根名，不能借用共享环境的同名全局。未知环境保守跳过。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖构造键、裸名与显式环境写入、局部别名、类型字段、动态键、条件写入、重绑和快照替换；修复前值为 `nil` 的已声明字段误报。
- 代码：`script/vm/field.lua` 结合 VM 类型声明、表字段来源和可达写入查询声明状态；`script/feature/diagnostic/providers/unknown-cast-variable.lua` 按环境身份消费状态。
- 状态：成立（2026-12-08）；目标工程语义诊断入口未恢复，基线不可测。

2026-12-11 补充：局部绑定和 `_ENV` 无需查询全局环境即可跳过 `unknown-cast-variable`。原有回归通过；当前项目中该 provider 的 0.802 秒慢项不再超过 0.1 秒日志阈值。

## F11 重绑环境字段读写及未定义诊断

- 断言：绑定 `@type` 或 `@class` 的局部重绑环境中，声明和实际读点均明确缺少裸名字段时报告 `undefined-env-child`；已写入、条件写入、元表可能提供字段、宽索引、无注解及禁用该诊断时不报告。读点早于写入仍报告；重绑后旧环境写入不进入新环境。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖注解记录、类、字段写入顺序、元表、索引、分支、共享环境别名重绑与诊断禁用；`test/vm/evaluation.lua` 覆盖裸字段写入、环境重绑、别名隔离和分支合流。
- 代码：`script/vm/ast.lua` 记录环境绑定与裸字段写入，`script/vm/flow.lua` 和 `script/vm/flow-read.lua` 记录读点来源；`script/vm/semantic.lua` 与 `script/vm/field.lua` 求值字段；`script/feature/diagnostic/providers/undefined-global.lua` 消费共享环境身份和字段缺失状态。
- 边界：隐式全局 `_ENV` 的重绑及更复杂的对象身份与元表仍需逐项验收；目标工程语义诊断入口尚未恢复，基线不可测。
- 状态：部分成立（2026-12-08）；本轮覆盖局部环境绑定。

## F10 真实标准库声明参与未定义全局检查

- 断言：从真实 scope meta 根读取并发布生成的 `basic.lua` 后，标准库 `print` 不报告 `undefined-global`；未声明的全局调用仍报告该诊断。
- 证据：`test/feature/diagnostic/deprecated-meta.lua`；不以手写标准库声明代替生成文件。
- 代码：`script/scope/load.lua` 构建 meta 根，`script/feature/diagnostic/providers/undefined-global.lua` 查询 VM 全局声明索引。
- 状态：成立（2026-12-08）；目标工程语义诊断入口尚未恢复，基线不可测。

## F1 `LOCAL_LIMIT` 在绑定阶段按活跃局部槽位检查

- 断言：一个函数中同时活跃的局部绑定超过 200 个时，VM.Graph 记录首次超限的绑定节点；参数、局部声明、局部函数和循环变量槽位均计入，同一词法函数的子块退出后释放局部槽位。Lua 5.4 及更新版本的泛型循环比 Lua 5.1 多一个隐藏槽位。
- 证据：`test/vm/binding-diagnostics.lua`（200/201 边界、参数、块作用域复用、局部函数、数值循环及 Lua 5.1/5.4 泛型循环）；用例同时断言 AST `errors` 为空。
- 代码：`script/parser/init.lua` 将解析版本保存在快照；`script/vm/ast.lua` 在构建绑定图时填充 `bindingDiagnostics`，错误码为 `LOCAL_LIMIT`，`node` 指向触发超限的名字节点。
- 状态：成立（2026-12-01）。绑定阶段诊断尚未接入 `Feature.Diagnostic`；源码范围转换及旧标签/跳转/显式全局/常量写入诊断归属仍待后续验收。

## F2 标签、常量写入与 Lua 5.5 全局声明在绑定阶段记录

- 断言：标签仅在跳转目标不可见时报告错误；跨过局部声明的跳转只在该局部于标签之后仍被读取或写入时报告 `JUMP_LOCAL_SCOPE`，闭包中的后续引用也计入。局部常量、Lua 5.5 数值循环控制变量及泛型循环的第一个变量不可重赋值；泛型循环的后续变量可写。Lua 5.5 显式全局常量的后续写入记录 `SET_CONST`，初始化不算重赋值。显式名字优先于通配声明；显式 `global *` 在内层具名全局声明中仍可见，而隐式通配全局在所在词法作用域出现全局声明后失效。
- 证据：`test/vm/binding-diagnostics.lua`（标签可见性、局部后续读写及闭包引用、常量写入、全局遮蔽/通配/词法作用域、Lua 5.5 编译器对照）；用例同时断言 AST `errors` 与 VM.Graph 诊断。
- 代码：`script/vm/binding-diagnostics.lua` 收集绑定诊断及局部引用；`script/vm/ast.lua` 在绑定图构建完成后挂接诊断；`script/vm/init.lua` 加载收集模块。
- 状态：成立（本轮验证）。绑定阶段诊断尚未接入 `Feature.Diagnostic`，VM.Graph 节点范围之外的端到端诊断行为未验收。

## F3 快照块结构与显式全局声明按词法块链解析

- 断言：直接持有语句的容器只有快照根（`chunk`）、`block` 与 `do` 节点；`if`/循环/函数体各自带独立 `block`。函数体块与根是标签解析的边界，`goto` 只能解析到同一词法函数内、自身块链上的同名标签，内层块同名标签优先。块链跨越函数边界继续向外，因此外层 `global`/`global function` 声明对闭包内引用可见；声明仅在其后可见，通配 `global *` 不把具体名字视为已声明。
- 证据：`test/feature/diagnostic-vm.lua`（`unused-label` 未用标签/被引用标签、`redefined-local` 的 do 块与嵌套块、`unknown-cast-variable` 的未定义与已声明对照，以及 Lua 5.5 `global x` 声明后的 cast）。
- 代码：`script/feature/diagnostic/block-scope.lua` 提供块列表、外层块与边界；`unused-label`、`unknown-cast-variable` 消费。
- 状态：成立（2026-12-03）。

## F4 声明与赋值的值序列按目标数比较，`<close>` 属性挂在名字节点首位

- 断言：`local`/`global`/`assign` 的目标节点从首个子节点起按数量链式排列，值节点随后继续链式排列；值序列末尾是调用或 `...` 时可展开，目标多于值时不报告缺值。`local x <close>` 的属性节点是名字节点的第一个子节点，kind 为 `attribute`，`data` 为属性名（`close`/`const`），因此判断 `<close>` 不能看名字的 `next`。
- 证据：`test/feature/diagnostic-vm.lua`（`unbalanced-assignments` 的调用展开与多目标、`redundant-value`、`close-non-object` 与 `unused-local` 的 `<close>` 跳过）。
- 代码：`script/feature/diagnostic/assignment.lua` 拆分目标与值并判断可展开；`close-non-object`、`unused-local` 读取 `attribute` 子节点。
- 状态：成立（2026-12-03）。

## 未声明的宿主全局名（2026-12-24）

- 基线 `bc78f3aca`。在 `test/feature/diagnostic-vm.lua` 中，三个无声明全局名分别直接读取、配置白名单、配置正则白名单并传给字符串形参。改前有三条类型不匹配和一条未定义全局名，改后仅未列入白名单的名字报告 `undefined-global`。明确写入 `nil` 的名字仍报告参数类型不匹配。
- `test/vm/evaluation.lua`、`test/vm/global-preference.lua` 和 `test/feature/hover.lua` 验证默认环境、共享别名、跨文件声明撤回和悬浮。普通表的同名字段和私有环境的同名写入不定义宿主全局。未初始化的局部变量、空私有环境中的读取和有后续直接赋值的顶层提前读取仍得到 `nil`。
- 代码：`script/vm/environment-field.lua`、`script/feature/diagnostic/providers/undefined-global.lua`。状态：成立。

## F5 未定义全局读取使用快照绑定和共享环境写入

- 断言：默认共享环境中，未定义全局名的读取报告 `undefined-global`；有无类型注解的全局赋值、全局函数与跨文件声明的自定义全局函数均不报告，赋值为 `nil` 仍算已定义。局部同名赋值和局部 `_ENV` 中的写入即使进入同名索引候选，也不能替默认环境定义该名字。前一用例的声明撤销后，不再抑制下一用例的告警。
- 证据：`test/feature/diagnostic-vm.lua`（新增 15 条回归，含旧 `undefined-global` 五条用例的自定义全局等价对照；所有原 `print` 调用改用单独夹具文件声明的 `Consume`）。
- 代码：`script/feature/diagnostic/providers/undefined-global.lua` 复用 `global-scope.lua`，用绑定图的 `globalWrites` / `globalFieldWritesByNode` 验证索引候选；跳过写点、局部绑定、`_ENV` 以及由 `unknown-cast-variable` 负责的注解目标。支持 `globals` / `globalsRegex` 白名单与通用诊断禁用。
- 边界：本轮只检查 `graph.environments[node] == true` 的默认共享环境读取；重绑环境值中的缺名不在本轮验收内。标准库/meta 声明识别与真实 LSP 调度仍待独立集成验证，不要求裸 feature harness 加载标准库。
- 状态：成立（2026-12-03）。新增首条回归在注册前失败，迁移后诊断套件与全量测试通过；外部语义诊断入口未恢复，基线不可测。

2026-12-10 补充：跨快照读取能识别另一文件共享环境中的声明；另一文件局部 `_ENV` 中的同名赋值不抑制该诊断。证据：`test/feature/diagnostic-vm.lua` 的跨快照环境隔离回归。

## F6 共享环境的直接别名写入提供值与定义来源

- 断言：经默认环境的普通全局引用及两级局部别名写入，其他快照的裸全局名和显式字段读取均取得该值并跳回同一处写入；撤销环境引用的声明快照后不保留旧结果。局部遮蔽、环境重绑和读点存在不同对象的分支不归入共享环境。普通类的 `@class` 绑定字段赋值提供值和来源，`@type` 绑定字段写入不贡献给其他实例。
- 证据：`test/vm/evaluation.lua`、`test/feature/definition/special.lua`。
- 状态：成立（2026-12-04）。有限的直接别名链，不包含调用副作用、`__index` 来源与 `inject-field`；标准库声明用显式快照夹具验证，未验收 LSP 真实工作区标准库装载。

## F7 `global-element` 对同名未声明全局的每次赋值分别报告

- 断言：同一未声明全局名在两条独立赋值中分别产生 `global-element`，诊断范围各精确覆盖目标名称。
- 证据：`test/feature/diagnostic-vm.lua`（`REPEATED` 两次赋值及两个精确标记位置）。
- 代码：`script/feature/diagnostic/providers/global-element.lua` 遍历每条赋值并逐个检查目标；历史实现的去重条件检查 `reported[name] == true`，但实际只将该值设为 `false`，不会抑制后续同名报告。
- 状态：成立（2026-12-05）。新回归通过；无需改生产逻辑。

## F8 `duplicate-doc-field` 只报告相同函数类型签名

- 断言：同一注解组、同名的 LuaDoc 函数字段，仅在函数类型结构相同时报告 `duplicate-doc-field`；形参名不参与比较，任何签名结构不同的函数作为重载不报告。非函数字段仍按同名重复规则报告。
- 证据：`test/feature/diagnostic-vm.lua`（参数或返回类型不同的签名排除、形参名不同的相同签名精确正例，以及普通字段和索引字段重复）。
- 代码：`script/feature/diagnostic/providers/duplicate-doc-field.lua` 对函数类型 AST 结构比较节点 kind/data，并忽略形参名；其它字段仍复用原有重复判定。
- 状态：成立（2026-12-05）。新回归和诊断套件通过；旧单例完整迁入后清理。

## F9 类字段与字段方法可标记弃用

- 断言：紧邻类字段声明的 `---@deprecated` 只标记该字段，后续字段不继承弃用；读取或写入该字段或其函数类型字段方法时报告 `deprecated`，范围覆盖字段名；独立 `---@field` 不属于类时不提供弃用声明来源。
- 证据：`test/feature/diagnostic-vm.lua` 的弃用字段正反例及字段方法正例；`test/feature/diagnostic/deprecated-meta.lua` 验证真实 scope meta root 中只对弃用字段报告。
- 代码：`script/feature/diagnostic/providers/deprecated.lua` 收集 `cat-field` 键节点并通过 `VM:getFieldDefinitions` 与读写点字段来源匹配；跨快照声明复用 `collectDeprecated`，保持字段级弃用范围；字段赋值目标不计入普通写点排除集合。
- 状态：成立（2026-12-06）；`feature.diagnostic-vm` 与 `feature.diagnostic.deprecated-meta` 定向测试通过，真实 scope meta root 的字段范围已验收。

## 跨文档关联位置和协议刷新（2026-12-13）

- 同一字节偏移在不同文档中的行列不能共享。关联目标位于第二行的中文和非 BMP 字符之后时，UTF-8 列为 10，UTF-16 列为 4。目标已不存在则略过。
- 修改全局声明后，在 OnSave 模式下，消费文件的旧诊断保留到保存后清空。OnChange 会按配置延迟重算。关闭临时文件发送空报告。仅声明 pull 的客户端不接收 publishDiagnostics。
- 证据见 `test/lsp/related.lua`、`test/lsp/stdio-restoration.mjs`、`test/feature/diagnostic/pull.lua`。

## 推断缺口与 ID 迁移（2026-12-14）

- `test/feature/diagnostic-vm.lua` 覆盖未标注形参、回调上下文、显式 any、局部初始化失败和直接别名转发。默认关闭，旧配置、抑制和等级使用 no-unknown 仍生效，显式新键优先。
- `test/feature/completion-vm.lua` 验证诊断名称补全写入 cannot-infer-type。

## 转发调用的异步回调约束（2026-12-27）

- `test/feature/diagnostic/forwarded-async.lua` 在目标保存、同步限制、直接调用回调三种情况下同时核对 `await-in-sync`、`not-yieldable`、行内提示和签名头。点调用与冒号调用、嵌套转发、同名形参、重载顺序和可空泛型回调分别验证。
- 相同测试在内置 Lua 5.1 声明下，对传给 `pcall` 和 `xpcall` 的异步目标及异步错误处理函数均报告 `not-yieldable`。Lua 5.2 至 5.5 及 LuaJIT 声明下，异步目标在同步调用者内触发两处 `await-in-sync`，异步错误处理函数仍触发 `not-yieldable`。

## 异步回调传播（2026-12-14）

- `test/parser/snapshot.lua` 和 `test/feature/diagnostic-vm.lua` 分别验证属性与尾注、传播形参的名字与位置、内联类型、方法、受保护调用、递归包装函数和行内提示开关。显式传播契约优先于直接调用推断，存储回调不传播。
- `script/feature/async.lua` 共用调用签名与实参判断。只有行内提示可以继续沿普通调用链查找。重写标准库函数时应保留原签名，见 `script/tools/mem-guard.lua` 的两个协程包装。
- `test/lsp/stdio-restoration.mjs` 验证标准行内提示以 paddingRight 留白，扩展接口沿用 V3 的类别 0 和文本尾空格。

## 共享声明和诊断边界（2026-12-18）

- `test/feature/diagnostic-vm.lua` 中，经共享环境别名写入的固定键可供裸名使用，别名指向普通表后不再贡献共享声明。预留空键、自身回退读取、其他表同名键和拼写错误分别验证。
- 同一套件覆盖重复占位名、负数起点的数值循环和函数末尾的诊断指令。`test/vm/evaluation.lua` 保留显式删除非空字段后的缺失状态。

## 声明文件与全局函数说明（2026-12-18）

- `test/feature/diagnostic-vm.lua` 中，显式 `@meta` 跳过未用函数与未用变参，普通局部仍报告未使用，给数字形参传布尔值仍报告实参不匹配。普通文件的空函数保留两条未使用提示。
- 同一文件反复切换宿主回调声明。裸名称、共享环境、绑定到共享环境的别名都可使另一文件的同名全局免于小写及新建全局提示。局部同名、私有环境、普通成员写入、移除标记和撤回文件均不能维持豁免。拼写相近的另一个全局始终报告。
- 无参无返回值全局函数前紧贴的三横线说明消除整体缺文档提示。空行、行尾文字和单独的未知注解没有这种效果。只有说明文字时，缺少的形参和返回注解仍各自报告。

## 未使用局部变量名排除（2026-12-21）

- [诊断用例](../../../../../test/feature/diagnostic-vm.lua)中，`ll_*` 与 `reserved` 排除 `ll_1`、`ll_2` 和 `reserved`。五个未使用的局部变量只剩 `xx` 和 `ll` 两处提示。没有下划线的 `ll` 不匹配 `ll_*`。

## 局部函数名称排除与软关键字

- `test_*` 排除了未使用的局部函数 `test_case`，未匹配的 `other` 仍有覆盖整个声明的 `unused-function`。证据见 `test/feature/diagnostic-vm.lua`。
- `continue` 与赋值或调用之间的 Lua 长注释和扩展块注释不再使同名变量变成循环控制语句。`test/parser/snapshot.lua` 的六个注释只各记录一次，两个循环仍各保留一条控制语句。

## 跨文件全局名的弃用标记

- 证据：`test/feature/diagnostic/deprecated-meta.lua` 中来自全局、字段、局部表、直接构造和函数声明的五个旧名均命中，撤回标记后全部消失，重新添加后恢复。
- 反例：同名局部变量、私有环境、新的整名赋值和混合来源不报警。`test/feature/diagnostic-vm.lua` 中仅补充方法不撤销模块的标记。

## 共享环境别名的具名字段

- 断言：绑定共享环境的公开类可在另一文件声明字段。裸名、显式环境访问与别名读取共用声明的类型和定义，函数实参照常检查，已有直接全局写入优先。
- 反例：绑定私有环境或普通表的类不贡献裸名。非公开字段不对外提供，字符串索引不会让任意拼写都成为已定义的名称。删除声明后类型和定义都撤回。
- 证据：`test/feature/environment.lua` 覆盖 #2714、可选性、补全、写入前后、作用域和撤回。标准库回放中三种入口的 `player_min` 都指向同一条字段声明，实际赋值后的补全详情也随之改变。

## 弃用标记的行尾说明（2027-01-02）

- 断言：局部函数、跨文件全局、类字段和方法命中弃用诊断时显示该标记的说明，类的说明不覆盖字段或方法。多个全局来源说明相同则仅显示一次，修改或清空说明后下次诊断立即更新。
- 反例：不写说明或可见来源的说明不一致时只有原提示，未弃用来源仍可使整名全局读取免于报告。标签与位置不变，中文和百分号按原文显示。
- 证据：`test/feature/diagnostic/deprecated-meta.lua`。
- 代码：`script/feature/diagnostic/providers/deprecated.lua`。

## 双斜杠整除与行注释（#3504）

- 断言：在同一份 LuaJIT 文档里，负七整除二只开扩展总开关时悬浮为 `-4` 且报告 `syntax-unsupported-version-symbol`，加入 `floor_division` 后仍为 `-4` 且不再报版本错误。
- 反例：单开 `//` 或同时开启两项时，除数被当作行注释，悬浮为 `-7`。Lua 5.1 单开 `floor_division` 不会放行左移和整除复合赋值。
- 证据：`test/parser/luajit-extensions.lua`、`test/tools/configuration.lua`、`test/lsp/stdio-restoration.mjs` 的 `luajit-extensions` 会话。
- 代码：`script/parser/expression.lua`、`script/config/template.lua`。

## LuaJIT 生成代码的行号指令（#3508）

- 在 4.0.11-preview 使用 LuaJIT 扩展开关，连续分号和数字分隔符已能解析。第二行的行号指令仍报告语法错误。开启扩展后，[解析用例](../../../../../test/parser/luajit-extensions.lua)验证行首、转义、连续指令、行号越界和普通取长度的边界。参照 [LuaJIT 行号指令](https://github.com/LuaJIT/LuaJIT/issues/1475#issuecomment-4769582883)。
- [LSP 回放](../../../../../test/lsp/stdio-restoration.mjs)验证开启及关闭开关、单独配置、真实行列和格式化保护。块名只供运行时使用，指令不改变当前文档身份，也不更改源位置。

## 赋值语句之间的多余逗号

- 证据：#2564 的两条字段赋值在 4.0.11-preview 将后一条的左值当成前一条的多余返回值，产生三种诊断。修复后只有逗号处的 `syntax-unexpected-comma`。后一字段读到第二个字符串，定义定位到该字段。
- 反例：两个合法跨行值含有相等比较时没有错误。局部声明后紧接对该变量的写入，恢复后的作用域仍是局部。连续两处错误后调用未定义函数，仍单独报告未定义全局。同行的歧义表达式保留原结果。
- 测试：`test/parser/snapshot.lua`、`test/feature/diagnostic-vm.lua`。实现见 `script/parser/expression.lua`、`script/parser/init.lua`。

## 监听刷新与会话诊断（2027-01-02）

- 证据：同一会话里的两个文件分别引用同一模块的短名和带 `.init` 的名字。切换第二处引用后立刻诊断，旧版在 14 次检查中有 8 次报告诊断期间文档变化。等待监听读取的版本发布后，同一回放的 14 次结果均与当前磁盘正文一致。改成相同名字时两处 `different-requires` 一起消失，改回后一起恢复。
- 反例：客户端已经打开并编辑文件时，磁盘重读仅更新服务端正文，客户端快照和正文保持不变。
- 测试：`test/project/ignore.lua`、`test/tools/session.mjs`。实现见 `script/scope/load.lua`、`script/scope/scope.lua`。

## 上值数量限制

- 断言：每个闭包按独立的词法绑定计数。Lua 5.1 和 LuaJIT 容许 60 个上值，Lua 5.2 至 5.5 容许 255 个。写入、内层闭包通过中间函数捕获、内层读取外部方法的隐式接收者都计入。超限时在首次超出的引用报告一次 `syntax-upvalue-limit`。
- 反例：重复引用、局部遮蔽、兄弟函数分别捕获、5.1 全局访问、可能在编译期折叠的常量均不重复或额外占用上值。5.2 起的全局读写捕获外部环境，同一个函数中自己声明的环境不算。不能把普通表、关闭变量或由调用产生的值当作可内联常量。
- 证据：`test/vm/upvalue-limit.lua` 在 60/61、255/256 两侧回放，Lua 5.5 用宿主 `load` 只编译相同源码，核对是否因上值超限而失败。`test/feature/diagnostic-vm.lua` 验证 5.1、LuaJIT 和 5.2 的诊断差异、范围、级别和消息。
