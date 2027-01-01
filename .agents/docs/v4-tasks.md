# V4 任务清单

按主题维护尚未完成或仍需验收的工作。勾选只表示对应验收已完成。设计讨论、备忘和暂缓项不自动授权实施。行为约定见[主规格](../../openspec/specs/)，跨模块约定见[V4 设计](./v4-design.md)。

最初从[重构任务记录](../../openspec/changes/rewrite-ast-vm/tasks.md)整理。原有 135 个未勾选项中，6.4 和 6.4d 已标明不做，保留在[原记录](../../openspec/changes/rewrite-ast-vm/tasks.md#6-早期分批接入记录)。已完成的迁移证据、测试清单及性能记录也留在原处。

## 可调用表的构造推断

- [x] 修复接住 `setmetatable` 返回值后表类型整体变成 `any` 的问题。对照 `4116fc99b` 可复现。原样返回键的 `__index` 保留读取键的类型，原表字段和 `__call` 仍可用。见[回放记录](../skills/luals-server-dev/references/facts/type-check.md#返回键的索引函数)。

## 自研 Lua 格式化器备忘（2027-01-01）

- [ ] 暂缓实施，保留当前 C++ 格式化器。后续评估用 Lua 复用 V4 解析器、语法快照和[现有 LSP 入口](../../script/language-server/capability/language-features/formatting.lua)。候选方案是仅在格式化时生成词法单元序列，根据语法节点决定间隙中的空白，不常驻额外数据，不依赖 VM 推断。
- [ ] 首轮可先做缩进、空格和基本对齐，保留原始换行、扩展符号拼写、字符串、注释和 LuaCats 内容。用服务端源码和专门用例验证七种可选链、双斜杠注释与整除、格式化禁用区、语义不变、重复格式化无差异、耗时与峰值内存。通过后再评估自动断行、选区、回车、`.editorconfig` 和已有配置兼容，完整替换尚未决定。此前粗估完整实现约 2,700～4,500 行 Lua，测试另计。
- 对照 [#3448](https://github.com/LuaLS/lua-language-server/pull/3448) 与 [C++ 上游 #231](https://github.com/CppCXY/EmmyLuaCodeStyle/issues/231)。Windows x64 下，481 个服务端脚本中，C++ `fdbaa0f` 有 442 个返回可重新编译的结果，Rust `0.25.1` 和 `b7ecdb6` 均为 268 个。共同的 268 个文件预热后整批格式化五次，中位耗时依次约为 139、223、217 毫秒。能编译不代表语义等价。

## 符号搜索备忘（2027-01-01）

- [x] 补齐[符号收集](../../script/feature/outline.lua)中的静态路径、别名和枚举。原先只能按末段找到的 `N.ping` 和 `N.nested.field` 可按完整路径搜索。文件符号和工作区符号使用相同的选择范围。见[回放记录](../skills/luals-server-dev/references/facts/view.md#符号搜索和目录过滤2027-01-01)。
- [x] 限制[工作区符号搜索](../../script/language-server/capability/language-features/outline.lua)的结果数量。空查询最多 200 项，非空最多 1,000 项，完整名称匹配优先。协议测试覆盖取消、重新查询、编辑后失效和包含 1,051 项的完整文件大纲。

## 工作区扫描备忘（2027-01-01）

- [x] 恢复 [`workspace.library` 路径展开](../../doc/configuration.md#库路径)。`${env:NAME}`、`$NAME`、`~`、`${workspaceFolder}`、`${workspaceFolder:name}` 均可用。配置、挂载和协议测试覆盖拆分项目、命名库、路径继承、变量缺失与多根工作区动态变更。
  - V3.19.4 的 `script/workspace/workspace.lua` 先调用 `files.normalize`，再拼相对路径。`script/files.lua` 展开花括号占位符，`util.expandPath` 处理开头的 `~` 和以 `$` 开头的路径里的 `$NAME`。未定义的 `${env:NAME}` 保留原文，未定义的 `$NAME` 会变成空串，需要防止意外挂载根目录。
  - V3 的 `${workspaceFolder}` 取客户端的 `rootUri`，带名字时按工作区文件夹名查找。V4 [拆分工作区](../../script/language-server/language-server.lua#L220)后，客户端根与子项目根可能不同，子项目名也可能与工作区名不同。
  - 修复前 V4 的[配置合并](../../script/config/config.lua#L358)会先将 `~/sdk` 解析成相对路径，保留以 `$` 开头的路径。[库挂载](../../script/scope/load.lua#L594)只专门展开 `${addons}`。现已在拼接配置目录前[展开变量](../../script/config/library-path.lua)，保留 `${addons}` 的原有限制。

- [x] [`workspace.ignoreDir` 默认值](../../script/config/template.lua#L333)保留 `.vscode` 并加入 `CVS`。扫描器固定排除 `.git`、`.svn`、`.hg`，默认列表不再重复列出。已验证不依赖编辑器配置的根目录与嵌套目录扫描、相似名称和自定义列表。

## 形参推测备忘（2027-01-01）

- [ ] 评估从[包装函数直接转发的实参](../../script/vm/signature-context.lua#L52)反推可选形参类型。未标注形参直接传给唯一确定的可选形参时，考虑在悬浮和补全中提示 `T?~`，包括目标参数写了默认值的情况。显式注解与已有确定证据优先。重绑、歧义和无法确定的泛型不猜，验证开关推测和查询顺序均不改变诊断。

## 诊断、VM 与推测（2026-12-31）

- [x] 建立[跨文件诊断一致性回归](../../test/feature/diagnostic/consistency.lua)，对照全新加载、编辑和撤销、缓存重置、查询顺序与诊断线程。
- [x] [拆分流分析和基础求值](./v4-design.md#流分析和读点求值的边界)，保留接口，全量及 stdio 补全通过。固定 758 份报告的双线程 LSP 回放中，14 份生成标准库内容一致，排除生成目录差异后文件清单和全部诊断含 56 条提示一致。首对墙钟 38.39 → 56.66 秒，换序复测两对为 47.34 → 45.22 和 39.81 → 35.55 秒，峰值工作集 393～401 MiB。负载变化明显，未据此认定加速。
- [x] [大型成员补全和工作区监听](./v4-design.md#大型成员补全和工作区监听)。相同 DM44 客户端源码、双线程启动参数及请求，9 轮中位数，6,272 项列表 174.5 → 142.2 ms，244、75、2 项前缀分别从 63.7、69.8、80.4 ms 降到 6.4、3.7、2.7 ms。支持共享编辑范围时整表 2,501,199 → 1,672,502 字节。还原协议默认值后候选、详情和两次各 1,185 份诊断报告一致。未输入前缀的整表仍有超过 100 ms 的请求。
- [x] 复查首诊中和编辑后的响应。上述回放首诊中整表请求 343.7 → 142.7 ms，编辑后的 75 项请求 60.2 → 3.9 ms。含未完成调用和全局写入的文件触发整批检查，首诊 88.12 → 81.88 秒，重查 84.76 → 73.08 秒，进程峰值 486 → 476 MiB。另测语法完整、未被引用的局部前缀编辑，工作区报告 264 ms 返回。DM44 含本地计算别名，诊断按现有约定回到主线程。磁盘原件首诊 69.15 秒，峰值 428 MiB，空闲 287 MiB。单次首诊受机器负载影响，不作为稳定提速比例。
- [x] 服务端当前源码双线程 stdio 自举 771 份报告，36.87 秒，峰值 403 MiB，空闲 89 MiB，无非提示诊断。未调整批次大小或加入联合类型别名标记，重复测量未能证明值得增加内存或维护成本。
- [x] [跨文件实例、回调与记录追加](./v4-design.md#只有部分信息可用时的编辑器推测)。DM44 两端、ZL1 两端和 utility 以同一批 43,854 次悬浮请求回放。DM44 客户端有 28 个文件的 472 个位置发生变化，其中 364 个位置原为 `any`。命令注册、事件参数和排序记录均已核对。没有新退回 `any` 的位置。新旧版本 2,045 份诊断报告中的非空结果完全一致，只有 85 条提示。
- [x] 最终推测版本双线程 stdio 自举 773 份报告，29.11 秒，峰值 402 MiB，空闲 90 MiB，只有 57 条提示。全量测试、stdio 补全和 25 项规格通过。另用改动前的 758 份固定输入换序对照，文件清单和全部诊断一致，首诊分别为 28.64 → 31.17 和 28.07 → 31.72 秒。这两对中旧服务的启动目录与被检查目录重合。把旧服务原样复制到独立目录，保持文件顺序和线程数一致后，旧版和新版的两组对照分别为 31.89 → 31.72 和 29.20 → 29.23 秒，峰值 392～393 MiB。原差距在同等目录布局下未复现。
- [x] [实例首屏悬浮](./v4-design.md#大型类悬浮和补全详情复用本次预览的继承顺序)。以 DM44 服务端 `CSCharacterAttribute.lua` 第 143 行的 `ItemManager` 为例，双线程启动，优化前后各三次交错测量，以下为中位数。直接作为第一条悬浮请求时 1,158 → 277 ms，紧接着九次各轮中位数约 2～3 ms。按工程回放顺序排在第 83 条时 519 → 2.95 ms，前 100 条请求累计 1,221 → 671 ms。单点结果不代表工程平均耗时。
- [x] 延长同一序列至 126 条，包含 `ServerAttributeSource.lua` 第 44 行首次直接读取 `ConfigManager.AttributePackConfig`。前 126 条中位数 1,364 → 1,341 ms，配置读取本身 3 → 729 ms。此前预览 `ApplyItemEffect` 会间接访问该配置，部分开销延后。采样见整文件流分析，临时只查全局和局部类的绑定仍会在字段写入与收窄检查时建图，该试改未采用。
- [x] 五个工程复测全部 43,854 个位置，首屏优化前后的悬浮结果和 2,045 份工作区报告中的诊断逐项相同。悬浮请求累计 177.64 → 179.44 秒，P99 为 17.45 → 17.08 ms，超过 100 ms 的请求 25 → 23 次。单轮总耗时没有显示整体提速。
- [x] 悬浮优化后的双线程 stdio 自举 31.23 秒，峰值 402 MiB，空闲 88 MiB。773 份报告中的 57 条提示与优化前逐项相同。全量测试、事实台账、stdio 补全和 25 项规格通过。
- 维护观察（本轮压缩前）：最近 70 笔涉及 `script/vm` 的提交中，`ast.lua` 与 `environment-field.lua` 同时改动 10 次，其中 5 次还涉及 `class-initializer.lua`。本次实例补写字段的问题需要同时核对共享环境写入、读点可见的根对象和工厂结果。后续确认先按函数延迟流分析，再统一全局对象的来源判断。
- [x] [大文件按读点准备流分析](./v4-design.md#大文件按读点准备流分析)。[回归](../../test/vm/flow-lazy.lua)覆盖闭包创建点、同组写入、数组、编辑和签名变化、后台让出与图移交。116 份带函数的大文件中 77 份采用分组，逆序请求 4,725 次，按相同字段遍历顺序比较流事实，与完整分析一致。
- [x] 延续上述 DM44 服务端双线程序列，重构前后各九次交替冷启动。第 123 次请求的配置读取中位数 724.65 → 159.16 ms，范围 485–873 → 32–180 ms。前 126 次请求合计中位数 1,320 → 820 ms，所有返回内容一致。
- [x] 五个工程 43,854 次悬浮和 2,045 份报告逐项一致。单轮累计 179.44 → 176.54 秒，P99 为 17.08 → 17.30 ms，超过 100 ms 的请求 23 → 29 次。服务端一次请求等待 606 ms，悬浮处理 4 ms，前一诊断协程 602 ms 未让出。复跑服务端的最长请求为 194 ms，未复现该停顿，整批吞吐量没有明确改善。
- [x] 双线程自举 776 份报告，32.55 秒，峰值 407 MiB，空闲 89 MiB。57 条提示逐项相同。全量测试、事实台账、stdio 补全和 25 项规格通过。
- [x] [统一全局对象的写入来源和绑定选择](./v4-design.md#全局对象的写入来源和绑定选择)。[回归](../../test/vm/global-source.lua)覆盖共享环境别名、根表替换、逆序查询、同名普通表和跨文件撤回。保持已有 VM 接口，五个工程 43,854 次悬浮和 2,045 份报告与前一阶段逐项一致。
- [x] 第二阶段双线程自举 779 份报告，30.57 秒，峰值 425 MiB，空闲 88 MiB，没有需要处理的诊断。与两阶段前的固定样本相比，758 份报告含 56 条提示一致，31.19 → 31.07 秒，峰值 393 → 390 MiB。全量测试、事实台账、stdio 补全和 25 项规格通过。
- [x] 第二阶段五工程单轮累计 176.54 → 193.86 秒，其中 DM44 客户端 119.46 → 137.84 秒。客户端独立换序复测 29,383 次，按重构前后列出为 126.60 → 123.97 秒，P99 为 18.66 → 17.55 ms，峰值 511 → 493 MiB。未观察到稳定的性能差异。
- [x] [内联回调中的固定字段判空](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#scenario-内联回调中的固定字段判空)。普通回调沿用外层非空证据时只推测空值。显式延迟、回调内重新判空和已知改写分别验证，切换另一文件的延迟属性后同时复查按需分析和完整图。
- [x] [可选记录字段的空值分支](../skills/luals-server-dev/references/facts/narrowing.md#可选记录字段的空值分支2026-12-31)。固定 758 份报告分开回放，单改回调没有新增诊断，仅修可选字段时多出 15 条。逐项核实七个 VM 文件的节点编号、快照和缓存契约，保留原诊断规则。
- [x] 五个工程双线程复测 43,854 次悬浮。DM44 服务端的一处回调变量补上推测空值并保留成员预览，另有 1,286 次补出类预览，其他返回内容不变。2,045 份诊断报告的 85 条提示逐项一致。
- [x] DM44 服务端仅切换推测空值实例的类预览，11,965 次悬浮两轮换序复测。按关闭和开启列出，累计 49.44 → 49.39 秒、48.14 → 49.96 秒。补出预览的 397 次请求每轮合计增加 0.64、0.65 秒，整体 P99 均在 18 ms 以内。
- [x] 两次重构前与本轮完成后各五次交替冷启动，DM44 服务端配置读取中位数 722.40 → 172.80 ms，前 126 次悬浮合计中位数 1,409 → 864 ms，所有返回内容一致。双线程自举 779 份报告，27.30 秒，峰值 420 MiB，空闲 90 MiB，原有 57 条提示逐项相同。
- [x] [恢复已打开的标准库声明](../../openspec/specs/workspace-context/spec.md#scenario-启动时恢复已打开的标准库声明)。自举窗口重启时保留 `package.lua` 标签页，779 份诊断完成后，面板从 2,647 条警告降到 0，只剩 57 条提示。[回归](../../test/project/ignore.lua)覆盖源模板隔离和切换版本。

## 4.0.0 发布

- [x] 2026-12-23 发布 [4.0.2 预览版](https://github.com/LuaLS/vscode-lua/releases/tag/v4.0.2-preview)。服务端 `288c1a18c`，扩展 `65994e6`。[五个平台](https://github.com/LuaLS/vscode-lua/actions/runs/51340420010)均独立发布，已检查 GitHub 的五份附件和市场下载包中的版本、平台及预发布标记。服务端未打标签。
- [x] 服务端 `changelog.md` 是唯一来源，扩展 `npm run sync` 同步工作树副本，打包直接生成两份日志，CI 解包后分别校验。4.0.0 预览版开头用被动语态，省略重写者，写作 `LuaLS has been rewritten.`。

- [x] 默认启用的内置警告检查未打开的工作区源码。保留显式范围、提示和默认关闭项，说明旧分组兼容与通配符。已对照双工作区的编辑器面板和同版本 CLI，并复测首轮诊断开销。
- [ ] ZL1 这轮警告核对结束后，再用当时的 LuaLS 复测 `utility`。对照 Insiders 的工作区诊断、CLI 磁盘检查和迭代器悬浮。2026-12-23 在 `c7a83f718` 上复测，Insiders 完成 87 项，问题面板无 Information 及以上诊断，CLI 检查 74 个文件无诊断。`sortPairs` 的两个返回槽归迭代器，优先队列的 `pairs` 也不再把分数列为外层第二个返回值。
- [x] ZL1 树节点的访问器表可按未改写的局部类声明悬浮并跳转。透明模块导出的同类原型、实例均可赋值，改为无关类时仍有诊断。
- [x] 核对 [ZL1 的 Python 容器](diagnostic-history.md#zl1-的-python-容器)与普通 Lua 表之间的服务器回调上下文。24 个请求的 `context` 统一声明为 `py.Table`，17 条警告消失。
- [ ] 继续核对 `py.Dict` 与 Lua 表边界的其余 7 条警告，分别涉及启动参数、事件、触发器和请求头。
- [ ] 继续复核 [ZL1 同文件成员恢复后的诊断](diagnostic-history.md#同文件内的类工厂成员)。对照组差异包括 `game/lobby/bob.lua` 第 232、235、236 行读取的回调字段（分别在第 300、316 行写入）及 `tools/log.lua` 第 135 行时钟调用的判空。
- [x] 保留模块导出时的显式类身份及条件写入表的已知字段。已验证方法与嵌套字段跳转、仅修改被导入文件后的更新，以及 [ZL1 原工作区对照](diagnostic-history.md#模块导入对照2026-12-23)。
- [x] 复查云端基类方法接收者。[统一类型身份后](./diagnostic-history.md#原型与实例共用类型身份)遗留的 `game.lua` 第 48 行已通过，同名事件重载保留基类接收者约定。
- [x] 同一显式 `@meta` 文件的全局函数和字段函数按重载匹配。云端 `RegisterEvent` 的 10 个定义保留，`_roomloaded` 回调在声明和读取处均为宿主实测的 `userdata`。
- [x] [识别二进制内容](v4-design.md#识别二进制内容)。覆盖两类字节码、带控制字节的资源、字符串和注释、工作区符号隔离、编辑器切换及诊断清除。
- [x] [按路径指定文件的初始环境](v4-design.md#按路径指定文件的初始环境)。覆盖通配路径、显式环境优先、闭包、重绑、补全、签名、诊断、跳转与 FiveM 两种清单的使用方回放。
- [x] [按字段名解包表](v4-design.md#按字段名解包表)。覆盖局部声明、已有目标、单次求值、补全、跳转、诊断、着色、改名保护与 FiveM 使用方回放。
- [x] [可选链的运行时语义](v4-design.md#可选链的运行时语义)。覆盖两种短路模式、连续后缀与括号、普通索引、方法签名、多返回值和 FiveM 配置回放。
- [x] [不可索引的接收者与不确定的类表别名](v4-design.md#不可索引的接收者与不确定的类表别名)。核对普通和可选访问、受保护的读点、基础类型扩展、共享环境按需查询、类方法提示及本仓自举。
- [x] [方括号内的字符串键补全与数字键导航](v4-meta-audit.md#方括号内的字符串键补全与数字键导航)。核对引号、前缀与转义、嵌套构造式、固定数字键的悬浮与声明及动态下标反例。
- [x] [泛型实参和重载保留静态索引](../../openspec/specs/luacats-function-signatures/spec.md#scenario-泛型实参和重载保留静态索引)。复验稀疏数字键、布尔键、嵌套子表、捕获写入和不匹配的重载。
- [x] [同键字典递归检查值类型](../../openspec/specs/array-index-cast/spec.md#requirement-同键字典递归检查值类型)。覆盖字典数组、键别名、联合键、混合字段和三种类型不匹配诊断。
- [x] [交集中的唯一裸泛型先接收实参](../../openspec/specs/luacats-function-signatures/spec.md#scenario-交集中的唯一裸泛型先接收实参)。核对左右顺序、独立绑定、显式约束、静态索引、调用点错误和不确定输入。
- [x] [合并返回包前解析固定槽中的空类型别名](../../openspec/specs/ast-snapshot/spec.md#scenario-固定返回槽中的别名确定为-never)。核对嵌套调用、递归别名、变参尾槽和所有候选均不返回的情况。
- [x] [嵌套字典与数组的泛型实参](../../openspec/specs/luacats-function-signatures/spec.md#scenario-泛型字典与数组互相嵌套)。覆盖两个方向、直接传表、局部表、读点写入、显式类型和不确定来源。
- [x] [从实参类的唯一公开索引推断字典泛型](../../openspec/specs/luacats-function-signatures/spec.md#requirement-从实参类的唯一公开索引推断字典泛型)。核对表父类型、显式字段索引、跨层绑定、冲突回退和父类重发。
- [x] [继承数组的类保留成员和数组元素类型](v4-meta-audit.md#继承数组的类保留成员和数组元素类型)。验证直接、别名与泛型继承，核对 bee.lua 的启动选项、显式索引优先级、动态读写和删除元素。
- [x] [固定字符串键的补全和定义跳转](v4-meta-audit.md#固定字符串键的补全和定义跳转)。核对点号与表构造式补全、键名转义、嵌套声明定位、可选字段、混合索引和可见性。
- [x] [同路径构造函数改用类上的调用重载](v4-meta-audit.md#同路径构造函数改用类上的调用重载)。保留显式 `@meta` 文件的重绑规则，在三包临时副本中核对 64 个构造路径和 553 个实例成员，记录可调用类表和独立工厂两种写法。
- [x] [类前的弃用标记不传给首个字段](../../openspec/specs/diagnostic-configuration/spec.md#scenario-类前的弃用标记不传给首个字段)。复核类与字段同时标记、空行分隔、跨文件使用和撤回字段标记。
- [x] [大型类悬浮和补全详情复用本次预览的继承顺序](v4-meta-audit.md#大型类悬浮和补全详情复用本次预览的继承顺序)。逐字段完整求值，复核继承覆盖、不同泛型实例和父类更新后的预览结果。
- [x] [可选调用在执行分支使用已知签名](../../openspec/specs/luacats-function-signatures/spec.md#scenario-可选调用在执行分支使用已知签名)。覆盖签名、悬浮、参数名、实参诊断、回调输入和短路结果，保留未判空的普通调用与多目标限制。
- [x] [函数签名按槽容忍已确认的泛型实参数量错误](../../openspec/specs/luacats-function-signatures/spec.md#scenario-函数签名按槽容忍已确认的泛型实参数量错误)。保留其余参数、返回值、有效重载和数量诊断，覆盖未闭合注解、嵌套回调、跨文件默认值变化和撤销编辑。
- [x] [泛型类型索引和记录形参按目标键读取实参](../../openspec/specs/ast-snapshot/spec.md#scenario-泛型类型索引和记录形参按目标键读取实参)。覆盖动态键相交性、稀疏键、重载筛选和多个类型槽之间的隔离。
- [x] [共享全局表的同值常量](../../openspec/specs/ast-snapshot/spec.md#scenario-共享全局表的同值常量)。核对枚举反查、布尔假值、跨文件跳转、别名、动态冲突和增量撤回。
- [x] [大文件的遍历写入预算](../../openspec/specs/dynamic-key-read/spec.md#scenario-大文件中遍历字典或独立局部表)按作用域和独立表来源排除无关写入，验证别名、条件覆盖、跨文件撤回与超限回退。
- [x] [排除无关签名写入后的字段真值](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#scenario-排除未命中的签名写入后保留字段真值) 已覆盖循环前后读取、只判空、动态写入和分支改写。
- [x] [同名方法的共同返回类](../../openspec/specs/luacats-function-signatures/spec.md#scenario-同名方法的共同返回类) 已覆盖宽泛接收者、显式类与宽泛分支合流、参数冲突、候选变化、补全、跳转与引用边界。
- [x] [实例悬浮按层级取值](../../openspec/specs/snapshot-hover/spec.md) 在显示上限外只核对成员可见性，覆盖私有成员、收起、展开和无限预览。
- [x] [按服务端版本隔离标准库](../../openspec/specs/localization/spec.md) 不同版本共用生成根目录时分别保留自己的声明，同一版本和配置仍复用。
- [x] [循环计数与数组读取](../../openspec/specs/snapshot-local-nil-narrowing/spec.md) 恢复闭合整数循环的下标和元素类型，在长度约束内排除空表兜底，保留可空元素和失效边界。
- [x] [通过局部别名登记实例记录](../../openspec/specs/dynamic-key-read/spec.md#scenario-通过局部别名登记实例字典)：覆盖同文件与跨文件读取、追加、条件字段、来源冲突、补全、跳转、遍历和撤回。
- [x] [工厂接收原类表时保留实例身份](../../openspec/specs/ast-snapshot/spec.md#scenario-类表原值与调用签名相交)（2026-12-30）。覆盖交集顺序、默认构造、重载、透明别名、返回联合、签名帮助、补全与跳转。
- [x] [按整数循环变量写入局部空表后推测元素](../../openspec/specs/ast-snapshot/spec.md#scenario-按整数循环变量写入局部空表后推测元素)（2026-12-30）。覆盖排序回调、字典传参、泛型遍历、字段补全与跳转，保留显式类型和可变实参边界。
- [x] [通过共享全局表的静态字段取得自定义加载的模块](../../openspec/specs/ast-snapshot/spec.md#scenario-通过共享全局表的静态字段取得自定义加载的模块)（2026-12-30）。覆盖跨文件公开函数、回调、局部别名、定义跳转、来源变化、父表改写和不同使用文件之间的隔离。
- [x] [宽泛接收者的未决成员初始化局部变量](../../openspec/specs/luacats-function-signatures/spec.md#scenario-宽泛接收者的未决成员初始化局部变量)（2026-12-30）。覆盖调用及字段调用、别名写入、声明竞争、递归、分支收窄和同名方法返回冲突。
- [x] [同键初始化后的缓存记录推测](../../openspec/specs/ast-snapshot/spec.md#scenario-同键初始化后的缓存记录推测)（2026-12-30）。覆盖默认值、父表初始化、局部绑定、读点隔离、跨文件编辑、补全、跳转和冲突写入。
- [x] [从接收者上已声明的字段推测形参](../../openspec/specs/luacats-function-signatures/spec.md#scenario-从接收者上已声明的字段推测形参)（2026-12-30）。覆盖父类声明、别名、子类覆盖、同级字段、跨文件更新、跳转、补全和实参诊断隔离。
- [x] [数字键与构造点的写入筛选](../../openspec/specs/vm-field-lookup/spec.md#scenario-数字键与构造点的写入筛选)（2026-12-30）。核对数字与同文字符串键、混合键域、嵌套旧表、签名写入和无关接收者求值。
- [x] [跨文件子表默认值](../../openspec/specs/vm-field-lookup/spec.md#scenario-多个文件分别为同一全局表的不同子表补默认值)（2026-12-30）。核对子表原值和写入、父表缓存、共同祖先、补全、定义、编辑及撤回。同步核对[字面量联合与基础类型派生类的显式转换](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#scenario-联合成员与基础类型派生类)。
- [x] [自动推测不改变诊断](../../openspec/specs/luacats-function-signatures/spec.md#scenario-自动推测不改变诊断)（2026-12-30）。覆盖诊断与编辑器先后查询、模块导出、协程交错与取消、缓存释放、编辑与撤回。
- [x] [局部表方法编辑与模块冲突](../../openspec/specs/workspace-context/spec.md#scenario-局部表方法编辑与模块冲突)（2026-12-30）。覆盖继承与间接导入、冲突出现和撤回、未知接收者回退。隔离全局签名写入与相容工厂的查询结果，缩减局部函数和共享表的重复求值。
- [x] [文件报告先展示已确定的结果](../../openspec/specs/workspace-context/spec.md#scenario-文件报告先展示已确定的结果)（2026-12-30）。核对错误出现和撤回、冲突候选隔离、同文件已确认冲突、跨文件补报、行内抑制和取消。
- [x] [诊断与编辑器的缓存生命周期](../../openspec/specs/luacats-function-signatures/spec.md#scenario-诊断与编辑器的缓存生命周期)（2026-12-30）。统一求值缓存的选择与清理，验证协程交错、嵌套求值、假值短路、增量保留、内存回收和资源失效通知顺序。
- [x] [按表身份枚举写入和按路径读取共享成员](../../openspec/specs/vm-field-lookup/spec.md#scenario-按表身份枚举写入和按路径读取共享成员)（2026-12-30）。覆盖读点前缀、未确认的接收者、别名、父表展开、定义位置、冲突与来源撤回。
- [x] [重复的局部字面量比较与短路可达性](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#scenario-重复的局部字面量比较与短路可达性)（2026-12-30）。验证前序比较、分支限制、数组追加、循环回边、清空重绑、动态键别名和多批次实参。
- [x] [统一实参分支和转发来源](v4-design.md#同一调用中的实参和重载查询)，拆分重载匹配与编辑器回退、泛型绑定与参数检查，验证[同一调用的查询顺序](../../openspec/specs/luacats-function-signatures/spec.md#scenario-回调筛选与完整调用检查相互独立)。
- [x] [统一字段查询的接收者和返回表来源](../../openspec/specs/vm-field-lookup/spec.md#scenario-嵌套子表与转发工厂的返回来源)（2026-12-30）。核对跨文件两层工厂和调用方各自的写入、查询顺序、清缓存和重发来源文件，保持 VM 对外接口。
- [x] [递归填充的类字段不受查询顺序影响](../../openspec/specs/vm-field-lookup/spec.md#scenario-递归填充的类字段不受查询顺序影响)（2026-12-30）。验证局部别名、回调数组、跨文件共享表、签名预热、协程交错和取消。
- [x] [共享全局表函数的跨文件重写](../../openspec/specs/ast-snapshot/spec.md#scenario-共享全局表函数的跨文件重写)。覆盖标准库包装、稳定别名、嵌套字段、逐实现重载、定义去重和撤回写入。
- [x] 验证[无注解重写的相容签名](../../openspec/specs/luacats-function-signatures/spec.md#scenario-无注解重写沿用相容的显式签名)与[多处写入同一公开类的实例](../../openspec/specs/ast-snapshot/spec.md#scenario-多处写入同一公开类的实例)。覆盖未知返回、明确冲突、共同类实参、定义保留和局部同名类。
- [x] [显式元数据函数与内置库同路径时的来源选择](../../openspec/specs/luacats-named-type-merging/spec.md#scenario-显式元数据函数与内置库同路径时的来源选择)。核对工作区与声明库、稳定别名、类契约、重载边界、来源撤销和跨文件导航。
- [x] [类表函数字段的跨实例引用与重命名](../../openspec/specs/ast-snapshot/spec.md#scenario-类表函数字段的跨实例引用与重命名)。覆盖直接函数赋值、带引号的构造器键、继承覆盖、仅写入的冲突和大包改名开销。
- [x] [子类构造器键遮挡父类写入](../../openspec/specs/class-fields/spec.md#scenario-子类构造器键遮挡父类写入)。核对多层继承、字符串下标、补全与导航、同层后续赋值、索引和增量撤销。
- [x] [回退表达式中的真值类型守卫](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#scenario-回退表达式中的真值类型守卫)。核对完整和缺项重载、布尔包装、整数与浮点覆盖、差集、闭包与 LuaJIT。
- [x] [按方法实现集合查找跨实例引用与重命名](../../openspec/specs/ast-snapshot/spec.md#scenario-按方法实现集合查找跨实例引用与重命名)。覆盖稳定别名、继承与覆盖、重载注解、快照替换、歧义拒绝、跨工作区选择及大包候选查询开销。
- [x] [同一公开类的多处方法实现与字段引用过滤](../../openspec/specs/ast-snapshot/spec.md#scenario-同一公开类的多处方法实现与字段引用过滤)。覆盖同层多来源、局部原表继承、普通共享表的作用范围和包含声明开关。
- [x] [局部类表挂接的子表和方法](../../openspec/specs/class-fields/spec.md#scenario-局部类表挂接的子表和方法)。核对两种挂接顺序、静态覆盖、模块继承、跨文件共享表的读写与导航。
- [x] [字段实现只定位实际写入](../../openspec/specs/ast-snapshot/spec.md#scenario-字段实现只定位实际写入)。引用与实现按绑定、环境和完整路径区分同名字段，固定字符串键重命名只替换内容。
- [x] [跨文件共享公开类的工厂与同名默认值](../../openspec/specs/ast-snapshot/spec.md#scenario-跨文件共享公开类的工厂与同名默认值)。允许相容工厂、同路径补默认值和无注解表与公开类共存，保留各处定义与冲突边界。
- [x] [全局名从静态字段取得类实例](../../openspec/specs/class-fields/spec.md#scenario-全局名从静态字段取得类实例)。给全局名追加方法时保留来源类和已有字段，按声明检查写入，具名方法优先于宽泛索引。
- [x] [宽泛全局表按原路径补默认值](../../openspec/specs/vm-field-lookup/spec.md#scenario-宽泛全局表按原路径补默认值)。共享表及固定子表保留实际选中的初始化项和方法，覆盖、重绑及未知键按读点处理。
- [x] [行内记录省略字段类型](../../openspec/specs/luacats-basic-semantics/spec.md#requirement-行内记录省略字段类型)。具名字段和索引省略值类型时保留 `unknown`、可选性、其他字段及重载，冒号后缺类型仍报告。
- [x] [逻辑非和比较的确定结果](../../openspec/specs/eval-context/spec.md#scenario-逻辑非和比较的确定结果)。复测语法残缺、循环别名、递归调用、依赖更新、精确真假和无返回值路径，核对 Penlight 原配置字段与调用方诊断。
- [x] [只有注解的空声明桩](../../openspec/specs/diagnostic-configuration/spec.md#scenario-只有注解的空声明桩)。复测普通文件、元文件、嵌套声明和尾部注解的报告位置。
- [x] [模块别名与宽泛子表的成员来源](../../openspec/specs/vm-field-lookup/spec.md#scenario-模块别名与宽泛子表的成员来源)。复测不完整模块的直接导出和别名、宽泛子表的读写、跨文件工厂、同一原表的多条返回路径、重绑、显式契约和重新发布。
- [x] [局部表长写入序列的数字和布尔下标](../../openspec/specs/eval-context/spec.md#scenario-局部表长写入序列的数字和布尔下标)。按读点复用历史索引，复测别名、动态覆盖、同键不同接收者、清缓存、诊断差异和大表性能。
- [x] [全局表模块导出的未完成成员](../../openspec/specs/vm-field-lookup/spec.md#scenario-全局表模块导出的未完成成员)。验证全局表及子表的独立成员、跨文件追加、查询缓存隔离和错误注解修正后的更新。
- [x] [静态全局数据表的嵌套写入检查](../../openspec/specs/eval-context/spec.md#scenario-静态全局数据表的嵌套写入检查)。复用固定路径索引，验证普通脚本、声明文件、类表、数字和布尔下标、重绑及冲突，逐条对照赋值错误并检查大表回收后内存。
- [x] [模块表的固定下标和定义位置](../../openspec/specs/vm-field-lookup/spec.md#scenario-模块表的固定下标和定义位置)。覆盖连续位置、数值和布尔混合键、极大稀疏下标、全局类子表、删除与重写、声明优先、部分值和模块结果失效。验收重复读取的耗时和回收后内存。
- [x] [全局类表别名与宽泛表的子字段](../../openspec/specs/vm-field-lookup/spec.md#scenario-全局类表别名与宽泛表的子字段)。用同一静态路径比较原名和一、两层局部别名，验证显式字段、字面量、后续成员、本地改写、补全、定义与缓存失效。
- [x] [模块导出的静态类子表优先于宽泛索引](../../openspec/specs/class-fields/spec.md#scenario-模块导出的静态类子表优先于宽泛索引)。核对局部和全局模块、普通实例、继承、精确键、别名或动态覆盖，验证补全、定义、声明、参数检查与编辑后的刷新。
- [x] [类表的固定数字键与布尔键](../../openspec/specs/class-fields/spec.md#scenario-类表的固定数字键与布尔键)。核对显式字段与索引、零下标、负数、布尔值、位置项、泛型继承、换表及重新发布后的定义和错误位置。
- [x] [直接返回子表时的对象身份和写入](../../openspec/specs/vm-field-lookup/spec.md#scenario-直接返回子表时的对象身份和写入)。验证静态路径、重绑、外部共享、联合候选、多个返回槽的求值顺序、闭包调用接收者及连续编辑后的跨文件查询。
- [x] [嵌套表字段的分支覆盖](../../openspec/specs/vm-field-lookup/spec.md#scenario-嵌套表字段的分支覆盖)。核对覆盖、绕行、删除、别名换表、长分支独立读点和多出口，实参、赋值检查与泛型推断共用读点。
- [x] [受约束泛型从回调形参确定子类](../../openspec/specs/luacats-function-signatures/spec.md#scenario-受约束泛型从回调形参确定子类)。直接回调和记录字段使用同一规则，核对多处声明、受约束的泛型父类、联合分支顺序、接收者、独立输入及错误返回值。
- [x] [局部记录的字段推断与实参检查](../../openspec/specs/luacats-function-signatures/spec.md#scenario-局部记录的字段推断与实参检查)。核对创建后写入、别名与删除、分支、嵌套、工厂调用、重载选择及不确定写入。
- [x] [泛型类表按调用推断类型实参](../../openspec/specs/luacats-function-signatures/spec.md#scenario-泛型类表按调用推断类型实参)。核对不同实参、缺省和显式空值、类参数与签名参数同名、继承与跨文件约束、显式实例和修改声明后的重求值。
- [x] [类表自身的调用重载](../../openspec/specs/luacats-function-signatures/spec.md#scenario-直接调用绑定类的表)。核对局部、全局和子表、后续初始化、继承、别名、重新赋值、参数检查和签名帮助。
- [x] [全局表导出成员的定义和子表类声明](../../openspec/specs/vm-field-lookup/spec.md#scenario-全局表导出成员的定义和子表类声明)。核对全局表及别名、跨文件追加、静态下标、末次覆盖、类继承、方法可见时机、重新发布和大表内存。
- [x] [表构造式中部分具名字段无法求值](../../openspec/specs/vm-field-lookup/spec.md#scenario-表构造式中部分具名字段无法求值)。核对局部表、模块方法、子表别名、后续覆盖与删除、泛型调用和跨文件刷新。
- [x] [嵌套子表与转发工厂的返回来源](../../openspec/specs/vm-field-lookup/spec.md#scenario-嵌套子表与转发工厂的返回来源)。核对固定子表、循环引用、局部调用、不同返回槽、跨文件导航、增量复用和重复分支的查询开销。
- [x] 验证[返回从数组选出的推断记录](../../openspec/specs/vm-field-lookup/spec.md#scenario-返回从数组选出的推断记录)，核对可空结果、同名字段、实例身份、补全与定义位置。
- [x] [工厂返回表的成员与每次调用的独立写入](../../openspec/specs/vm-field-lookup/spec.md#scenario-工厂返回表的成员与每次调用的独立写入)。核对返回点与读点的可达写入、跨文件方法、分支合流、共享表和增量更新。
- [x] [条件赋值合流时按来源保留真假判断](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#scenario-条件赋值合流时按来源保留真假判断)。核对入口值、分支回写、循环回边、推测空值和标记失效。
- [x] [宽泛表声明的已知成员与返回值](../../openspec/specs/vm-field-lookup/spec.md#scenario-宽泛表声明的已知成员与返回值)。复核 [ao 的模块返回与成员签名](v4-meta-audit.md#宽泛表声明的已知成员与返回值)。
- [x] [全局工厂初始化的类与继承字段比较](../../openspec/specs/class-fields/spec.md#scenario-全局工厂初始化的类与继承字段比较)。复查[工厂成员与 Umbrella 的未导出对象](v4-meta-audit.md#全局工厂初始化的类与继承字段比较)。
- [x] [嵌套表构造式的字段补全与定义跳转](../../openspec/specs/vm-field-lookup/spec.md#scenario-嵌套表构造式的字段补全与定义跳转)。核对[8 组声明与未完成输入](v4-meta-audit.md#嵌套表构造式的字段补全与定义跳转)。
- [x] [Lua 5.5 显式全局声明的类型与环境](../../openspec/specs/ast-snapshot/spec.md#scenario-lua-55-显式全局声明的类型与环境)。核对[多变量、通配声明和环境隔离](v4-meta-audit.md#lua-55-显式全局声明的类型与环境)。
- [x] [从外层声明推断表内回调形参](../../openspec/specs/luacats-function-signatures/spec.md#scenario-从外层声明推断表内回调形参)。核对[构造式、泛型和跨文件刷新](v4-meta-audit.md#从外层声明推断表内回调形参)。
- [x] [包装调用和变参中的候选说明与回调输入](../../openspec/specs/ast-snapshot/spec.md#scenario-包装调用和变参中的候选说明与回调输入)。核对[续行标记和显式展开](v4-meta-audit.md#包装调用和变参中的候选说明与回调输入)。
- [x] [按实际变参位置保留别名查询和模块路径功能](../../openspec/specs/ast-snapshot/spec.md#scenario-按实际变参位置保留别名查询和模块路径功能)。核对[模块路径、转发调用与长变参](v4-meta-audit.md#按实际变参位置保留别名查询和模块路径功能)。
- [x] [合并指向同一字段的类型错误](../../openspec/specs/diagnostic-configuration/spec.md#scenario-合并指向同一字段的类型错误)。核对[构造式诊断位置和大型联合](v4-meta-audit.md#合并指向同一字段的类型错误)。
- [x] [缺少泛型声明时保留签名和重载](../../openspec/specs/luacats-basic-semantics/spec.md#scenario-缺少泛型声明时保留签名和重载)。核对[Umbrella 局部依赖、名称诊断和跨文件更新](v4-meta-audit.md#缺少泛型声明时保留签名和重载)。
- [x] [内联变参的单项类型和显式展开](../../openspec/specs/luacats-function-signatures/spec.md#scenario-内联变参的单项类型和显式展开)。核对[递归函数别名、泛型元组和转发](v4-meta-audit.md#内联变参的单项类型和显式展开)。
- [x] [关联实参的重载和转发检查](../../openspec/specs/luacats-function-signatures/spec.md#scenario-关联实参的重载和转发检查)。核对[调用位置、形参提示及多层转发](v4-meta-audit.md#关联实参的重载和转发检查)。
- [x] [变参与泛型类实参的独立检查](../../openspec/specs/luacats-function-signatures/spec.md#scenario-变参与泛型类实参的独立检查)。核对[两种参数顺序和不定长尾部](v4-meta-audit.md#变参与泛型类实参的独立检查)，验证诊断位置及返回类型。
- [x] [变参位置的回调输入](../../openspec/specs/luacats-function-signatures/spec.md#scenario-变参位置的回调输入)。核对 [CC:Tweaked 和 Luvit 的回调参数](v4-meta-audit.md#变参位置的回调输入)及多处使用的反例。
- [x] [普通变参的完整类型与泛型约束](../../openspec/specs/luacats-function-signatures/spec.md#scenario-普通变参的完整类型与泛型约束)。复测 [781 条变参注解及 Luvit 等库的调用](v4-meta-audit.md#普通变参的完整类型与泛型约束)。
- [x] [转发调用的异步回调约束](../../openspec/specs/luacats-function-signatures/spec.md#scenario-转发调用的异步回调约束)。复测 [Luvit 的 756 次调用](v4-meta-audit.md#转发调用的异步回调约束)和六种运行时声明。
- [x] [多次使用的原样返回回调](../../openspec/specs/luacats-function-signatures/spec.md#scenario-多次使用的原样返回回调)。复测 [Penlight 的 62 个调用及 120 个赋值](v4-meta-audit.md#多次使用的原样返回回调)。
- [x] [复合参数类型的行尾说明](../../openspec/specs/snapshot-hover/spec.md#scenario-复合参数类型的行尾说明)。已核对 [325 行声明](v4-meta-audit.md#复合参数类型的行尾说明)。
- [x] [转发调用的签名帮助](../../openspec/specs/snapshot-hover/spec.md#scenario-转发调用的签名帮助)。已复测 [369 个转发位置](v4-meta-audit.md#转发调用的签名帮助)。
- [x] [转发调用中的泛型类实参和重载检查](../../openspec/specs/luacats-function-signatures/spec.md#scenario-转发调用中的泛型类实参和重载检查)。已复测 [Umbrella 的 10 种包装方式](v4-meta-audit.md#转发调用中的泛型类实参和重载检查)和跨文件更新。
- [x] 降低含大量继承重载的方法补全开销，按当前筛选复用确定的类比较，保留不同泛型实例的差异。见[复测](v4-meta-audit.md#继承重载的补全开销)。
- [x] 优先比较重载中相同位置的同一签名，保留未决泛型和覆盖检查。见[保护调用诊断耗时对照](v4-meta-audit.md#同一重载集合的相容性检查)。
- [x] [转发实参中的回调和补全](../../openspec/specs/luacats-function-signatures/spec.md#scenario-转发实参中的回调和补全)。已核对[保护调用及多层转发中的内层重载](v4-meta-audit.md#转发实参中的回调和补全)。
- [x] [转发继承的函数字段](../../openspec/specs/luacats-function-signatures/spec.md#scenario-转发继承的函数字段)。已核对[事件方法包装后的回调和错误位置](v4-meta-audit.md#转发继承的函数字段)。
- [x] [泛型类实参的独立检查](../../openspec/specs/luacats-function-signatures/spec.md#scenario-泛型类实参的独立检查)。已核对[Umbrella 的比较器和数值转换回调](v4-meta-audit.md#泛型类实参的独立检查)。
- [x] [重载函数字段的导航](../../openspec/specs/luacats-named-type-merging/spec.md#scenario-重载函数字段的导航)。已核对[三个包的声明、定义和实现位置](v4-meta-audit.md#重载函数字段的导航)。
- [x] [继承事件与混合索引记录](../../openspec/specs/luacats-named-type-merging/spec.md#scenario-继承事件与混合索引记录)。已核对[三个包的 481 个事件和错误实参](v4-meta-audit.md#继承事件与混合索引记录)。
- [x] [显式重载的泛型类接收者](../../openspec/specs/luacats-function-signatures/spec.md#scenario-显式重载的泛型类接收者)。已核对[HC 的三种参数数量和四包调用样本](v4-meta-audit.md#显式重载的泛型类接收者)。
- [x] [未填实参的泛型签名帮助](../../openspec/specs/snapshot-hover/spec.md#scenario-未填实参的泛型签名帮助)。已核对[类实参与方法泛型同时出现的重载](v4-meta-audit.md#未填实参的泛型签名帮助)。
- [x] [复合形参的签名展示](../../openspec/specs/snapshot-hover/spec.md#scenario-复合形参的签名展示)。已核对[Umbrella 泛型类的 337 处声明](v4-meta-audit.md#复合形参的签名展示)。
- [x] [具名方法与宽泛索引](../../openspec/specs/class-fields/spec.md#scenario-具名方法优先于宽泛索引)。已核对[稳定版 Umbrella 的 754 个类和其余显式字段冲突](v4-meta-audit.md#具名方法与宽泛索引)。
- [x] [显式接收者与方法重载](../../openspec/specs/luacats-function-signatures/spec.md#scenario-将带有接收者注解的方法作为函数调用)。已复测[六包的点号、冒号、方法别名与包装调用](v4-meta-audit.md#显式接收者与方法重载)。
- [x] [父类缺失时保留本类方法](../../openspec/specs/class-fields/spec.md#scenario-父类缺失时仍能查询当前类直接声明的方法)。已复测 [Umbrella 部分依赖](v4-meta-audit.md#父类缺失时保留本类方法)及父类补齐、撤回后的结果。
- [x] [从普通形参中的泛型类提取类型实参](../../openspec/specs/luacats-function-signatures/spec.md#scenario-普通形参引用泛型类)。已复测 [Umbrella 的集合构造与读写](v4-meta-audit.md#泛型类作为普通实参)及父类变更后的推断。
- [x] [包装后仍按实际输入选择回调签名](../../openspec/specs/luacats-function-signatures/spec.md#scenario-返回的函数保留参数与返回值的对应关系)。已对照 [`coroutine.wrap` 与自定义包装器](v4-meta-audit.md#包装后调用泛型函数和重载)的泛型、重载与接收者。
- [x] [按已知输入实例化泛型回调](../../openspec/specs/luacats-function-signatures/spec.md#scenario-泛型函数或重载作为回调实参)。通过 [Penlight 的迭代器与状态实参](v4-meta-audit.md#泛型迭代器与状态实参)核对多返回值、重载和回调依赖。
- [x] [保留转发回调的参数与返回约束](../../openspec/specs/luacats-function-signatures/spec.md#requirement-从回调签名推断转发参数包)。通过[声明与显式转发包对照](v4-meta-audit.md#回调转发和泛型参数包)核对重载选择、回调与普通值分支、形参和返回槽。
- [x] [优先按更具体的联合分支推断泛型](../../openspec/specs/luacats-function-signatures/spec.md#scenario-回调或普通值作为同一泛型的来源)。已核对不同分支顺序、可选泛型与别名，并用 [Penlight 的生成函数和迭代器](v4-meta-audit.md#泛型分支与迭代器)复测回调和循环变量。
- [x] [显式元数据文件可扩展同一个函数的重载](../../openspec/specs/luacats-function-signatures/spec.md#requirement-跨文件扩展元数据重载)。跨文件按共享静态路径和主签名逐组核对，Garry’s Mod 与 DarkRP 共同提供 408 个事件候选。
- [x] Lua 5.3 至 5.5 的 `ipairs` 支持有整数索引的 `userdata` 类，已在 ZL1 云端验证 `PlayerGuids` 的循环元素为 `integer`。
- [ ] 其他共用库警告按宿主枚举、列表与字典、回调改写、缓存初始化顺序分类，待确认运行时约定。
- [ ] 对照可空表的直接断言和显式判非空断言。复查 Lua 5.1 保护调用在已知单返回回调下读取多余槽位的类型，和未知长度回调分开验证。

- [x] `Lua.hint.paramName` 默认使用 `Literal`。已核对[字面量与非字面量实参](../../test/feature/partial-signature.lua)、显式 `All` 与 `Disable`，以及服务端、VS Code 扩展和中英文配置 Schema 的默认值。
- [x] 预览发布后调整默认值。工作区默认使用 Lua 5.5，启用 CodeLens 和行内提示，关闭注解回车续行。缺少文档的三项诊断默认关闭，显式旧分组仍有效。服务端、扩展与目录 Schema 同步验证。
- [x] 状态栏隐藏文档数和语法树数。修复工作线程让出时覆盖已完成计数、文件数与百分比分开发送的问题。DM44 客户端 1169 个文件实测，改前最长通知间隔 3360 ms，改后两次分别为 948 ms 和 764 ms，计数和百分比一致，收尾发出 100%。

- [x] 完成[分叉后 V3 重要变更首轮核对](v4-v3-delta.md)，已区分实测、静态核对和设计取舍。
- [x] 按 V3 恢复 `runtime.enableLuaJITExtensions` 和单项扩展语法，更新[中英文配置指南](../../doc/configuration.md#luajit-扩展语法)与迁移表。解析、CLI 和编辑中切换开关的结果见[复测](v4-v3-delta.md#luajit-扩展语法复测)。
- [x] 完成[V3 第二轮核对](v4-v3-delta.md#2026-12-18-第二轮核对)。修复未标注形参推断及悬浮、补全中的非法 UTF-8。泛型字符串数组的正反例均符合 V3 原断言。
- [x] 修复[枚举声明名悬浮和元组签名提示](v4-v3-delta.md#枚举和元组复测)。枚举继续使用联合类型，未展开的元组只占一个参数位置。
- [x] [泛型容器的接收者](../../openspec/specs/luacats-function-signatures/spec.md#scenario-显式接收者引用泛型类的实参)按实例绑定方法参数和返回值。复测递归父类的成员访问，以及[局部数组传参](../../openspec/specs/ast-snapshot/spec.md#scenario-局部数组按传参读点反推)的固定下标、闭包改写和未知调用。
- [x] [显式接收者参与泛型推断](v4-v3-delta.md#泛型接收者复测)。父类和子类的内联回调、唯一读点的命名回调、返回值和签名提示已复测，涵盖点号和冒号调用。
- [x] 恢复 [`workspace.dofileRoots` 有序搜索和项目根目录回退](../../openspec/specs/workspace-context/spec.md#requirement-文件加载路径按调用方项目工作区解析)。通过 `Lua.FilePath` 和 `Lua.FileReturn<T>` 支持标准库和自定义加载函数。已验证外部目录、拆分项目和配置生成。
- [x] 恢复[文档注释中的符号链接](../../openspec/specs/snapshot-hover/spec.md#requirement-文档注释中的-lua-符号链接)。[文件路径和符号链接复测](v4-v3-delta.md#文件路径和符号链接复测)覆盖跨文件类成员、悬浮文案、注释内 F12 和补全替换范围。
- [x] [未注解表迭代推断](v4-v3-delta.md#未注解表的迭代推断)已复测。小表保留字符串键名，标量值按基础类型合并。
- [x] 定位并优化[连续字段写入后的只读循环](diagnostic-history.md#连续写入后的只读循环)。重复建图时曾观察到约 2 GiB 进程工作集。拆分建图和求值后确认通用分析逐点复制写入集合。共享顺序写入后，一万次赋值接只读循环单次建图约 78 毫秒。字段写入预算和循环变量的类型推断规则独立。
- [x] [泛型运算符复测](v4-v3-delta.md#泛型运算符复测)。类内同类操作数简写已恢复，保留可空调用和普通注解的实参数量检查。
- [x] [泛型类型实参数量诊断](../../openspec/specs/luacats-function-signatures/spec.md#requirement-注解检查泛型类型实参数量)覆盖类、别名、内置索引表和默认参数，跨文件更新后刷新引用处警告。
- [x] 泛型别名支持约束、默认值、同名筛选、字面量补全及 `cats-type-argument-mismatch`。核对内置工具输入和禁用运行时库后的补全。
- [x] 反向类型比较对开放类型保留开放语义，覆盖 `any` 排除普通具体类型、`nil` 和真值的场景。

- [x] 在仓库维护[中文](../../doc/README.md)和[英文](../../doc/README.en.md)正式手册。迁移对照、[配置](../../doc/configuration.md)、[类型系统](../../doc/types/README.md)和[元编程](../../doc/types/metaprogramming.md)分开维护。移除已过时的着色图表。
- [x] 首次预览发布前，曾分别准备中英文新闻稿，介绍虚拟工作区、类型系统、元编程和破坏性变更。原稿保留在 Git 历史中。
- [x] [编辑器功能核对](v4-feature-review.md)已复测函数说明、成员补全、新注解着色、导出文档和编辑后诊断。保留重载 FFI 入口并记录风险，见[审查清单](code-review-tasks.md)。
- [x] 已将中英文指南接入 CLI 帮助，并在扩展里提供预览后复制的两条咒语。
- [x] [包装后的匿名函数签名](../../test/feature/hover/flow.lua)覆盖局部别名、嵌套包装、字段、普通回调和重绑。[调用与返回检查](../../test/feature/diagnostic/class-return.lua)验证显式类型生效。
- [x] 实施[显式签名提供的形参上下文](v4-design.md#显式签名提供的形参上下文)。[VM 回归](../../test/vm/function-context.lua)覆盖内联和命名回调、可选基类方法、可独立选定的回调重载、显式 `any` 和跨文件更新。[协议回归](../../test/lsp/stdio-restoration.mjs)验证切换事件名及改变查询顺序后的悬浮、补全、定义和诊断。
- [x] 首版重载实现只对未标注形参按位置合并类型。已验证字面量联合、显式注解优先、[调用处拒绝交叉组合](../../test/feature/diagnostic/signature-pack.lua)及独立的重载返回类型。
- [x] [合并主签名与重载的形参类型](../../openspec/specs/luacats-function-signatures/spec.md#requirement-重载实现的形参按位置取联合类型)。[实现读点](../../test/vm/function-context.lua)覆盖泛型约束、接收者、缺参和分支收窄。[调用诊断](../../test/feature/diagnostic/signature-pack.lua)保留错误参数和交叉组合检查。移除 `bindGC` 的两条手动转换，已复核实际读点。无重载时仍直接查询原签名，不构建重载联合。
- [x] [恢复 V3 的 TCP 连接方向](v4-design.md#事件等待与文件监听)，本地监听单列为 `--listen-local`。用[套接字测试](../../test/lsp/socket.mjs)核对 TCP 连接、本地监听、分段收发及断连。扩展客户端库联调见 [CR-041](code-review-tasks.md#cr-041-手动指定套接字时客户端与服务端分别监听)。
- [ ] 按[发布清单](v4-release.md)验收最终代码的跨平台包、覆盖安装与回退。保留 Wiki 和官网的 V3 入口。

## 文档与注解诊断备忘

### 手册

- [x] [参数候选](../../doc/types/function.md#参数补全)支持按声明预选和追加未输入的标志。[标准库测试](../../test/feature/stdlib.lua)覆盖 Lua 5.1 至 5.5 和 LuaJIT 的读取格式，[补全测试](../../test/feature/completion-vm.lua)与 [LSP 测试](../../test/lsp/completion.lua)核对重载、排序、预选和编辑范围。
- [x] 在[类型系统手册](../../doc/types/README.md#联合类型)和[英文版](../../doc/type-system.en.md#unions-and-intersections)用参赛记录说明联合类型与交叉类型。已用 `check` 验证四种字段组合和删去分数后的诊断。
- [x] 在 [CLI 手册](../../doc/cli.md#命令与参数速查)和[英文版](../../doc/cli.en.md#command-and-argument-reference)按命令列出位置参数和选项的用途、是否必填、可用值及省略行为。已对照 `--help` 和会话命令检查覆盖范围，CLI、配置生成及会话测试通过。
- [x] 在[配置手册](../../doc/configuration.md#配置项速查)和[英文版](../../doc/configuration.en.md#settings-reference)按用途列出全部配置项，标明旧设置的兼容行为。已对照 `--build-config` 生成的两份 Schema 核对 99 项的键名、默认值和枚举。
- [x] 中英文[手册](../../doc/README.md)移至 `doc/`，去掉版本目录。同步 README、CLI 帮助、扩展配置与迁移提示和更新日志。旧版 CLI 和扩展仍可使用 `4.0.0` 分支中的原手册。
- [x] 移除两份预览版公告草稿，更新[发布清单](v4-release.md#发布说明和手册)和[文档地图](README.md)。
- [x] [续行候选说明](../../doc/types/function.md#给候选项加说明)覆盖首行参数说明、独立说明行、行末文字和单行反引号代码。通过[解析快照](../../test/parser/cats.lua)、[参数补全](../../test/feature/completion-vm.lua)及[调用检查](../../test/feature/diagnostic-vm.lua)验证。

### 注解诊断

- [x] [类型名诊断](../../test/feature/diagnostic-vm.lua)覆盖同组泛型前向引用、不同声明间的作用域隔离，以及字段、回调和基类实参中的未定义名。见[声明包复测](v4-meta-audit.md#表字段声明与泛型作用域)。
- [x] 按 [LuaCats 命名](v4-design.md#v4-命名与长期兼容)将 17 个内置注解诊断改为 `cats-`。仅保留 [V3 的 13 个精确 ID](../../script/config/compatibility.lua) 和旧分组，不为预览版的 ID 和通配符增加映射。见[兼容测试](../../test/feature/diagnostic/compatibility.lua)和[配置测试](../../test/config/compatibility.lua)。

## 不依赖 IDE 的后台查询服务

- [x] 完成 [Windows 与 Linux 空闲内存回收实验](./v4-idle-trim.md)。对比系统堆回收、主线程小对象池重排及两者组合，核对编辑后的页数、延长空闲与首次补全。实验后已在 Windows、使用 glibc 的 Linux 和 macOS 启用系统堆回收，保留原有小对象池分配顺序。[空闲回收测试](../../test/lsp/idle-gc.lua)覆盖触发时机、调用失败和旧宿主兼容。

- [x] [会话内存统计](v4-design.md#会话内存统计)覆盖所有常驻线程和临时诊断线程。状态栏、日志和 CLI 采用相同的 Lua 堆合计，进程指标单列。[会话测试](../../test/tools/session.mjs)核对逐线程求和，[诊断测试](../../test/feature/diagnostic/parallel.lua)覆盖完成与取消后的清理。
- [x] 状态栏中的 Lua 内存和进程常驻内存按整数 MiB 显示，保留原始统计精度。
- [x] [局部类表直接导出](../../openspec/specs/ast-snapshot/spec.md#scenario-稳定局部类表直接导出为共享全局变量)后，跨文件调用、悬浮和补全保留原类成员，追加其他字段不影响方法。
- [x] [全局类表](../../openspec/specs/ast-snapshot/spec.md#scenario-全局表跨文件保留绑定的类)在跨文件引用、重复入口和嵌套字段中保留类型。直接绑定类声明的目标免于小写全局诊断。
- [x] [跨文件嵌套写入](../../openspec/specs/ast-snapshot/spec.md#scenario-全局类的嵌套成员)保留模块导出的类及同级方法，覆盖工厂初始化、替换与撤回、不同导出路径和非空返回值收窄。
- [x] [其他表的写入与已知字段](../../openspec/specs/vm-field-lookup/spec.md#scenario-其他表的写入与已知字段)按接收者来源判断写入，已覆盖动态键、同名键、已知别名和分支合流。ZL1 两端的 `M.getConfig` 方法与调用结果均恢复类型。
- [x] [ZL1 新增警告分类](./diagnostic-history.md#zl1-表身份修复后的-14-条新增警告)已核对共享文件 8 条与其他文件 6 条，单文件对照已完成。
- [x] 同步 ZL1 两端的类配置参数和列缓存注解，完整工作区复查只移除预期的 8 条警告。
- [x] 云端计时器已直接遍历摘下的队列，复查云端 0 条警告。另记嵌套推进后外层会写回较早的虚拟时刻。
- [x] 为客户端界面模块的 `M.comp_id` 声明字符串映射，复查仅消除预制体的参数警告。
- [x] [固定列表的迭代推断](../../openspec/specs/luacats-function-signatures/spec.md#scenario-固定列表按值去重)保留最多 32 个不同字面量。ZL1 属性编辑器无需补注解。
- [x] [闭包只读遍历固定列表](../../openspec/specs/luacats-function-signatures/spec.md#scenario-闭包只读遍历外层的固定列表)保留字面量联合。[回归](../../test/feature/captured-list.lua)覆盖不同迭代器、声明变化、别名、重绑、写入和真实的非法实参。
- [x] ZL1 计时器统计保留直接遍历，局部抑制私有字段警告并说明开销，未改可见性规则。
- [x] ZL1 触发器报告按实际返回值推断。事件引用允许注册前缺少 ID，最后一次注销时检查 ID。
- [x] [存入外部容器的局部表](../../openspec/specs/vm-field-lookup/spec.md#requirement-存入外部容器的局部表)允许外部补充字段。ZL1 连接请求的两处取消标记读取已复查。
- [x] [回调读取同次调用传入的空表](../../openspec/specs/luacats-function-signatures/spec.md#scenario-回调读取同次调用传入的空表)复用签名写入检查，已复查 ZL1 服务器时间和随机池请求。
- [x] [自举项目的表与调用契约](./diagnostic-history.md#自举项目的表与调用契约)已处理 22 条测试警告和 12 条源码警告，重启后复查通过。
- [x] [求值链的异步契约](../../openspec/specs/eval-context/spec.md#requirement-可挂起的语义求值)已覆盖元编程别名、VM、功能回调和测试。保留内部类型名的查询仍可同步调用。
- [x] [跨文件全局声明](../../openspec/specs/ast-snapshot/spec.md#scenario-跨文件全局声明的类型优先级)优先采用明确的类型。项目模块加载函数仅声明返回 `unknown` 时保留标准库的 `Lua.Module<T>` 签名。同文件的覆盖仍按读点生效，VM 不按函数名分派。
- [x] 按规则和源码位置[复核客户端全量诊断](diagnostic-history.md#2026-12-18-客户端全量诊断复核)。修复共享环境声明、嵌套普通表连续写入、类接收者、注解尾注和可证明的读点误报。复测时间与内存。
- [x] [继承的同名函数字段共同提供重载](../../openspec/specs/luacats-named-type-merging/spec.md#requirement-继承的同名函数字段共同提供重载)。专用事件命中后保留子类的回调约束，其他事件使用父类签名。
- [x] 对照 V3 3.19.4 核对 [meta 文件的诊断豁免](../../openspec/specs/diagnostic-configuration/spec.md#requirement-声明文件中的宿主约定)。恢复未用函数、未用变参与跨文件宿主全局约定的两条豁免，保留普通 Lua 空函数的检查。
- [x] [闭包判空后读取外层稍后写入的字段](../../openspec/specs/ast-snapshot/spec.md#scenario-闭包判空后读取外层稍后写入的字段)只放宽字段存在性检查，保留读点求值和未保护的提前读取检查。
- [x] 核对[跨文件导出类](../../openspec/specs/ast-snapshot/spec.md#scenario-跨文件导出类与无注解调用同时写入)与全局声明的优先级，保留定义来源。在 DM44 验证函数头悬浮范围、[补全列表与候选详情](../../openspec/specs/snapshot-hover/spec.md#requirement-补全列表与候选详情)、连续输入及签名提示。
- [ ] 继续评估生命周期和实例级写入。实例在其他文件初始化时不能污染整个类。除符合前置声明规则的局部变量外，回调表转存后不能默认回调从未提前执行。明确继承初始化器的项目约定后再考虑扩展推断。

- [x] 以 `luals` 命令行为 AI 和无 IDE 工作流提供后台工作区查询。保留无参数启动 LSP 的入口，通过初始化响应提示 `luals help`，避免把提示文字写进协议流。后台增删工作区，短命令退出后仍能复用已加载的索引。见[命令手册](../../doc/cli.md)和[隔离集成测试](../../test/tools/session.mjs)。
- [x] 验证[打开工作区默认复用会话](../../openspec/specs/command-line/spec.md#requirement-打开工作区默认复用会话)。覆盖编辑器已打开、并发首次打开、加载中重试、相对与绝对路径指向同一目标、目录检查代为打开及显式新建。核对返回编号、实例数和索引启动次数。
- [x] 核对命令草案及错误提示。`open` 打开文件或目录，可传闲置时限和配置。`status` 查看全部或指定工作区的空闲时间、索引和全局诊断进度。后台检查目录时可先打开工作区，检查无归属的文件时提示先 `open`。`hover` 按文件、行和字符位置查询，未打开时返回错误。文件须已加载，坐标按会话字符编码从 1 开始。
- [x] 实施[独立检查与会话诊断](../../openspec/specs/command-line/spec.md#requirement-独立检查和会话诊断分别调用)。核对数字目录、前导零、`./#1`、带引号的 `'#1'` 及 `--session 1`，保留旧检查脚本的输出及退出码。
- [x] 验证默认终端进度、重定向、单份 JSON、[逐行事件与异步诊断](../../openspec/specs/command-line/spec.md#requirement-会话诊断支持流式输出和异步任务)。覆盖无诊断、进度刷新、命令退出后继续执行、按任务编号取结果、任务失败和结果释放。
- 2026-12-18 本机 PowerShell 7.7 模拟 12 秒命令，当前 Codex 命令工具约 10 秒时返回部分进度，下一批同时包含标准错误进度和标准输出 JSON。Windows 宿主的 `bee.windows.isatty` 在管道下对标准输出与标准错误均返回假，在伪终端下均返回真，两次对标准输入均返回真。其他平台待验证。
- [x] 评估按工作区空闲时间自动释放资源。区分客户端断开和工作区闲置，考虑加载中、仍有查询在执行、其他客户端仍在使用以及释放后再次访问的情况。默认 600 秒，查看状态不续期。

- [x] [CLI 补全与模拟输入](../../doc/cli.md#查询补全)支持指定会话、输出 JSON、筛选详情和跨文件成员，验证不污染真实文档或编辑器补全批次。
- [x] 接入[后台长连接及会话查询](v4-design.md#后台会话与命令行查询)。验收连续请求复用连接、`status` 展示存活会话和客户端名称、递增编号不复用、按编号指定及仅给路径时优先无客户端管理的会话。覆盖同名客户端、未提供名称和会话已退出。
- [x] [后台检查前主动刷新](../../openspec/specs/command-line/spec.md#requirement-后台检查前主动处理文件监听事件)。验证两次周期轮询之间修改文件并立即检查，包括异步加载和解析尚未结束的情况。
- [x] 不同配置或不同客户端保持独立索引，查询编辑器缓冲区会标记未保存内容。先按服务端版本和本地协议筛选，优先命中命令行实例，同级冲突需明确指定编号。
- [x] 三窗口混合版本、协议不兼容、按编号读取未保存文档、只关闭命令行后台和无需等待空闲的 `kill`。

2026-12-18 本机 Windows x64 启动对照（服务端 `1a8a09a23`）。复用 `test/lsp/stdio-restoration.mjs` 的小型工作区与同一常驻 stdio 会话，串行请求同一位置的悬浮并验证返回值。Node 轮换四条路径的顺序，各预热 5 次后测 60 次。转发由 `bin/luals.exe -e` 在匿名管道上逐行往返请求和响应，Node 负责调用真实 LSP。新进程计时包含退出。单位为毫秒。

| 路径 | 中位数 | P95 |
| --- | ---: | ---: |
| 直接请求 | 0.319 | 0.479 |
| 复用常驻转发进程 | 0.357 | 0.595 |
| 每次新起极简转发进程 | 23.973 | 26.637 |
| 每次新起并加载 `luals` 与 `cli` 模块 | 33.199 | 37.708 |

该对照只衡量当前宿主的进程开销和管道转发，未实现后台服务，不含新建工作区、后台连接协商和磁盘同步。单独从 Node 串行启动 `--help` 50 次的中位数为 52.79 毫秒，不能直接当作未来命令的固定耗时。

## LuaLS 语义着色

[语义着色规格](../../openspec/specs/semantic-tokens/spec.md)明确了分类和开关边界。[复核记录](v4-feature-review.md#语义着色复核)保留实施前后的差异与性能对照。

- [x] 参照 V3 恢复函数值、符号身份、注解和关键字着色，覆盖元编程块与别名体，保留 V4 的声明和修改标记。
- [x] 恢复行注解的 V3 着色边界。在 UTF-8 和 UTF-16 下核对 `@` 与标签名共享 `keyword.documentation`，截去 `@` 的范围不返回残缺标签。
- [x] 从项目跳转到工作区外的内置 `tools.lua`，验证 `Is` 定义行的全文和范围标记一致，着色总开关与三个分项沿用所属工作区设置。
- [x] 验证内置 `Slice` 和自定义别名中的类型参数引用、宿主注入的 `lua`、同名形参遮蔽、事件分段与块外全局变量着色。
- [x] 对依赖类型的语义着色使用 [VM 完整推断](v4-design.md#语义着色与补全的求值复用)。对比开启与关闭语义着色时的首次成员补全，分别覆盖已有接收者后输入点号或冒号、新输入名称、编辑导致快照失效和着色期间立即补全，核对候选一致性、响应延迟和内存开销。

## Lua 语法着色

LuaLS 作者最萌小汐维护的独立扩展 `lua-grammar` 位于 `D:\github\vscode-lua-grammar`。TextMate 规则在其 `syntaxes` 子模块 [lua.tmbundle](https://github.com/LuaLS/lua.tmbundle) 的 `lua.tmLanguage.json`，构建生成 `Syntaxes/Lua.plist`。VS Code 和 GitHub 使用这套语法，LuaLS 的 VS Code 扩展不直接加载它。

- [x] 在语法子模块从 `master` 的 `b295d83` 建立本地分支 `luals-v4-preview`，未设置上游。预览规则只提交到该分支，不更新外层扩展的子模块指针。
- [x] 核对修改前的分词。VS Code 1.151.1 和 Insiders 1.152.0 的内置规则均来自 `b295d83`。用 Insiders 的 `vscode-textmate` 9.4.1 处理 [24 份内置模板](../../meta/template)，29 个元编程块均正常闭合。25 个 `alias` 被当作调用或变量，3 个诊断名按普通表达式拆分。[手册](../../doc/types/metaprogramming.md#读取字段与元组槽位)中 `CallbackArgs` 和 `MethodArgs` 的泛型约束使下一行的 `return` 和 `local` 被当作函数名。
- [x] 语法子模块 `41f3f34` 区分六类元编程声明、类型签名和 Lua 正文。块内行注释遇到外层匹配的结束符时截止，同一行的后续代码恢复普通 Lua 着色。已覆盖不同层级的括号、普通长注释、长字符串和旧注解。
- [x] `c879f75` 补齐类、枚举、别名、字段和参数修饰符、`@narrow`、类型运算符、泛型默认值与版本条件。保留带连字符的旧类型名。用空格分隔的减号按差集着色。`dcb4823` 使构建脚本通过 TypeScript 6.0.3 检查。
- [x] 在子模块执行 `npm run build` 和 `npm test`，10 组测试通过。对照 `b295d83` 核对服务端源码、内置模板和手册示例共 405 个文件、104,042 行。JSON 与 plist 分词一致，29 个内置元编程块均识别声明并正确闭合，未见普通 Lua 行变化或新增跨行串色。用 Insiders 的 TextMate 引擎单独加载 Dark+、Light+、2026 Dark 和 2026 Light 主题，核对关键字、修饰符、字段名和类型的颜色。LuaLS 的语义着色另见[语义着色复核](v4-feature-review.md#语义着色复核)。
- [ ] 下游采用新语法后，复核 VS Code 关闭语义着色时的编辑器显示和 GitHub 页面渲染。预览分支未发布。

## 语义进度

[2026-12-15 语义盘点](./v4-semantics-2026-12-15.md)按 `ffcbbcdf6` 核对实现、测试和待决定事项。共享名字、宿主 API 和跨块类型检查已接入，见[本轮试用记录](./v4-trial-2026-12-15.md)。下文复合任务未勾选时，先看相邻的已覆盖部分，避免把同一能力从头实现。

## 编辑器试用验收

- [x] 修复[工厂返回值和局部别名的方法补全](v4-feature-review.md#另行核对的成员补全)。按读点找回同一张表经其他名字追加的字段和方法。覆盖点号、冒号、快照刷新与重新绑定。

- [x] 修复 Windows 重启后 VS Code Insiders 同时恢复多个窗口时 LuaLS 初始化失败。2026-12-25 19:18:35 的输出显示，[启动日志初始化](../../script/master.lua#L38)在[打开日志文件](../../script/tools/log.lua#L116)时遇到 `log/service.log: Permission denied`，服务进程以代码 1 退出。检查多个进程同时打开同一日志是否会冲突，核对 V4 客户端的重试行为。用户回忆 V3 也偶发失败，但稍后能自动重试成功。验收时确认各窗口无需手动重启即可恢复语言服务，持续失败时保留可定位的错误信息。
  2026-12-25 在 Windows x64 上用移植上游追加修复后的宿主复测。8 个进程共验证 512 对套接字和 512 次通道唤醒，预置的同名文件全部保留。另做 3 轮四进程共用临时目录和日志目录的 stdio 测试，12 个进程均成功初始化、返回各自文档的悬浮并正常退出。2026-12-31 用户确认多次验证多窗口恢复均正常。
- [x] 首诊和重新诊断按活动文件、其余打开文件、其余文件安排，正在处理或已分派的工作继续。切换后只调整待处理部分。已用[推送测试](../../test/feature/diagnostic/push.lua)核对首次发布时切换文件、编辑后再次发布和未打开大文件的顺序，用[并行测试](../../test/feature/diagnostic/parallel.lua)核对线程回收与版本失效。
- [x] 默认记录关键操作和每分钟状态。独立看护线程在心跳或步骤停滞时写出现场，主日志和看护日志各保留两卷。已用[看护测试](../../test/tools/watchdog.lua)、[日志测试](../../test/tools/workspace-log.lua)和真实 stdio 进程核对停滞、恢复、取消、线程归属、滚动及多窗口隔离。
- [x] 悬浮、补全、签名、定义等跳转和独立打开文件诊断延迟 0.5 秒显示可取消进度。沿用进度配置，工作区诊断期间不额外创建单文件进度。见[进度测试](../../test/lsp/progress.lua)。
- [x] 保留协程返回后的 100 毫秒警告。已有计步点在 500 毫秒后记录栈，同一时间片内至少间隔 5 秒。诊断预算与慢栈共用一次时钟读取。无计步点时由独立线程记录最后现场。见[看护测试](../../test/tools/watchdog.lua)和[设计记录](./v4-design.md#诊断和交互)。

- [x] ZL1 的两个根按正反顺序加载时共用完整的 Lua 5.4 声明，捕获变量在循环内累加不再中断诊断。见[双根工作区复测](./diagnostic-history.md#zl1-双根工作区复测2026-12-23)。
- [x] 区分局部变量的声明、定义和实现。[协议测试](../../test/lsp/navigation.lua)覆盖闭包捕获、同名遮蔽、形参和赋值点，[实现测试](../../test/feature/implementation/local.lua)覆盖前向声明、显式初值、多返回值和变参。
- [x] [绑定图按列压缩与诊断分批清理](./v4-dm44-cold-graphs.md#正式接入验收)覆盖旧宿主回退、写入身份、活跃求值、已打开文件和重复报告。DM44 同目录对照空闲工作集从源码的 35.58 倍降到 23.58 倍，主线程堆从 26.55 倍降到 14.50 倍。
- [x] [快照整数列与大型声明文件](../skills/luals-server-dev/references/facts/eval-context.md#快照整数列与大型声明文件2026-12-17)覆盖跨线程读写、注解归属、空函数流分析、业务侧编辑与同名类型合并。DM44 客户端空闲回收后主线程堆由源码的 31.69 倍降至 29.54 倍。
- [x] [客户端分支写入内存验收](../skills/luals-server-dev/references/facts/eval-context.md#分支字段写入与客户端内存2026-12-17)覆盖宿主 C 接口、旧宿主回退及增量重建。DM44 客户端空闲 GC 后的主线程 Lua 堆中位数由源码的 63.24 倍降至 35.41 倍。并行测试期间的耗时不作验收依据。
- [x] [LSP 空闲回收](../skills/luals-server-dev/references/facts/eval-context.md#lsp-空闲回收2026-12-17)覆盖全量诊断、空闲等待、增长门槛和多工作区合并。实测主线程堆下降，进程工作集变化很小，诊断报告可复用。
- [x] [双工作区内存验收](../skills/luals-server-dev/references/facts/eval-context.md#顺序字段写入与双工作区内存2026-12-17)覆盖同进程下两个工作区的两种加载顺序。首次完整诊断后工作集约 248 MiB，峰值低于 265 MiB，满足约 550 MB 的目标。持续编辑的内存变化需另测。
- [x] [Hover](../../script/feature/hover/providers.lua) 在展示时按名称排列记录、嵌套记录和合并后的类字段。普通表继续按键类型和键值排列。逆序声明、可选字段、继承、方法和混合键见[悬浮测试](../../test/feature/hover.lua)。
- [x] [悬浮预览](../../test/lsp/hover.lua)按文档读取总开关、字面量预览和字段数量。默认 20，验证 20、21、0、-1、继承去重、连续展开和收起。传入 `level` 的请求返回 `maxLevel`，省略时不增加响应字段。
- [x] [普通表的部分字段预览](../../openspec/specs/snapshot-hover/spec.md#requirement-普通表的部分字段预览)。覆盖动态键、条件写入、稀疏数字键、覆盖与清空、嵌套和递归，核对 utility 的类注册语句及悬浮前后的严格求值。
- [x] [联合类型与别名](../../openspec/specs/snapshot-hover/spec.md)默认显示 10 个非空成员，验证字符串与空值、数组元素、参数及返回值。`hover.enumsLimit` 兼容映射到 `hover.maxTypes`。废弃 `hover.expandAlias`，覆盖透明别名、注解引用与展开后的记录。
- [x] [联合类型预览](../../test/lsp/hover.lua)按当前层级的显示文本去重，验证可空字段、单项上限及展开后字段不同的表。
- [x] 补齐真值断言对一级固定字段和字面量下标的收窄。验证调用副作用、重绑、动态写入和 utility 的 `doctor.lua` 三个读点，见[实测记录](../skills/luals-server-dev/references/facts/narrowing.md#一级固定字段的真值断言2026-12-22)。
- [x] 恢复[补全形参与源码](../../test/feature/completion-vm.lua)、[数组下标和分号提示](../../test/feature/partial-signature.lua)以及[局部变量名排除](../../test/feature/diagnostic-vm.lua)。已核对[设置生成](../../test/tools/configuration-cli.mjs)和[双语说明](../../doc/configuration.md#悬浮补全和提示)。
- [x] 扩展 V4 清单、英中译文和目录 Schema 已用 `npm run sync` 生成。Insiders 实测[首屏数量和剩余数](../skills/luals-server-dev/references/facts/view.md#悬浮层级与补全预览2026-12-21)。扩展以第 1 级开始请求，按 `level < maxLevel` 判断能否增加详情。
- [x] [补全类型与详情](../skills/luals-server-dev/references/facts/view.md#补全详情与单词回退2026-12-21)。DM44 实测全局 `y3` 显示 `Y3`，不再把其他文件的局部名和参数当作全局候选。点号后的 76 项均有类型。选中后按悬浮规则展示签名、类字段和文档。
- [x] [透明模块别名](../../test/feature/definition/init.lua)在补全中按悬浮规则展开，模块找不到时保留别名及实参。DM44 的 `config`、`const` 显示 `Config`、`y3.Const`，两项详情均与 Hover 一致。
- [x] [签名帮助区分字面量重载](../../openspec/specs/snapshot-hover/spec.md#scenario-签名帮助区分字面量重载)。核对事件名、数字和布尔字面量、宽类型兜底、活动签名及后续参数的 UTF-16 高亮范围。
- [x] [未闭合调用与重载说明](../../openspec/specs/snapshot-hover/spec.md#scenario-未闭合调用的逗号后请求参数提示)。[签名回归](../../test/feature/partial-signature.lua)核对隐式接收者、实参数量、多行调用、符号链接和参数说明。[stdio 回归](../../test/lsp/stdio-restoration.mjs)核对声明编辑后活动签名和高亮。
- [x] [合并类的函数列表与延迟详情](../../openspec/specs/snapshot-hover/spec.md#scenario-合并类的函数列表与延迟详情)。[VM 回归](../../test/vm/cache.lua)比较逐字段查询与批量索引，覆盖局部遮蔽、继承及写入撤回。[协议回归](../../test/lsp/completion.lua)核对片段、跨快照详情与声明移除。 新增同文件初始化前后、全局重赋值、继承同名字段和调用片段开关的回归。保留全量成员缓存，见 [DM44 对照](../skills/luals-server-dev/references/facts/view.md)。
- [x] [事件重载的补全去重](../../openspec/specs/snapshot-hover/spec.md#scenario-事件重载仅字面量不同)。覆盖形参名显示开关、三种片段模式、不同参数列表和事件字面量补全。
- [x] [元编程生成的实例方法](../skills/luals-server-dev/references/facts/view.md#元编程生成的实例方法2026-12-23)。验证函数别名的点号和冒号补全、调用片段、延迟详情及类后备实例的字段隔离。
- [x] [切换补全候选](../../openspec/specs/snapshot-hover/spec.md#scenario-在同一列表内切换候选)时跨快照重查成员、局部名和全局函数。核对空闲发布后选回原项、声明撤回和编辑范围。
- [x] [全局名首批补全详情](../../openspec/specs/snapshot-hover/spec.md#scenario-客户端在输入全局名时沿用第一批候选)。覆盖快照在列表生成前、继续输入前和继续输入后发布，以及声明更新、撤回和文件关闭。
- [x] [类字段预览中的透明别名](../skills/luals-server-dev/references/facts/view.md#类字段预览中的透明别名2026-12-21)。DM44 悬浮、逐级展开和补全详情均显示 `Ability`、`AES`、`Config`。核对未解析模块、普通别名和递归记录。
- [x] [透明别名无法展开](../../openspec/specs/snapshot-hover/spec.md#scenario-透明别名无法展开)时统一显示 `any`。覆盖自定义别名、联合成员、缺失模块和无导出模块，验证类型跳转及补上返回值后的恢复。
- [x] [单词回退](../../test/lsp/completion.lua)覆盖语义候选优先、连续输入、工作区其他文档的单词更新、仅当前文件和彻底禁用。现有 `Enable` 按 `Fallback` 处理。
- [ ] 实机点击加减按钮核对展示。Operator 的悬浮查询不接收详情层级，独立协议用例已覆盖展开、收起和全部展示。
- [ ] 暂缓[补全自动导入](./v4-design.md#补全自动导入)。重新评估时对照连续输入点号、同名模块和误接受候选的场景，核对能否避免意外插入导入语句和打断输入。
- [ ] [共享全局表自检](../skills/luals-server-dev/references/facts/eval-context.md#共享全局表的写入收集耗时2026-12-16)已恢复到约 19.6 秒。继续排查首次调用求值触发类工厂候选检查和跨文件流分析时的长时间片。单独复核更深静态路径的推断范围及诊断变化，避免与性能改动混在一起。

- [x] 诊断与元编程扫描直接使用 `ls.await.step(interval)`。验证逐步调用、批量跨阈值、余数、独立计数和挂起时取消，见[调度测试](../../test/tools/task.lua)。

- [x] 共享表的固定字段独立求值，恢复跨文件调用返回值和参数诊断。悬浮与签名帮助只在借用静态声明时显示行尾 `-- unresolved`，见[缓存测试](../../test/vm/cache.lua)与[签名测试](../../test/feature/partial-signature.lua)。

- [x] 元编程块在[独立快照](../../script/parser/meta-snapshot.lua)中按 Lua 5.5 分块绑定。验证共享调用的前向引用、跨文件多返回签名、参数和返回值错误、已声明参数的字段补全及定义位置。类型错误不妨碍执行，见[块内编辑测试](../../test/feature/meta-editor.lua)。
- [x] 共享函数、常量共用可见性选择。显式宿主表、共享函数的能力依赖、过期提交接口、相邻块诊断抑制和错误路径撤回已有[运行回归](../../test/feature/metaprogram.lua)。[stdio](../../test/lsp/stdio-restoration.mjs)覆盖推送和拉取两种模式下清除一项、清除全部、普通诊断保留和重新触发。
- [x] [未声明类型的引用](../../test/feature/references/init.lua)与[名称、模块依赖失效](../../test/vm/cache.lua)覆盖缺失、声明增删、私有绑定、同名泛型、传递及循环依赖、本 Root 与库之间的别名选择。裸全局引用不要求所有候选文件都完成流分析。
- [x] [严格度与封闭记录测试](../../test/feature/diagnostic/closed-table.lua)覆盖记录额外键、显式删除、已保存表值、传参和返回，验证切换数字检查不会改变悬浮，弱联合与弱空值分开控制。
- [x] [配置兼容](../../test/config/compatibility.lua)与[诊断兼容](../../test/feature/diagnostic/compatibility.lua)验证同层新名优先、跨层继承和历史 ID 的抑制。未确认的配置改名继续留在盘点表。
- [x] [后台诊断](../../test/feature/diagnostic/push.lua)覆盖代次变化后补完未检查的文件、按保存事件刷新依赖、空诊断携带新版本、无关编辑复用结果。完整测量见[本轮试用记录](./v4-trial-2026-12-15.md)。

## 线程通信

- [x] [主循环等待线程消息](v4-design.md#事件等待与文件监听)，底层文件监听每秒轮询一次。验证长时间空闲后的首个请求、两次检查间的线程回复、短定时器和持续输入期间的磁盘变更。区分主线程等待与允许空闲回收的条件。

- [x] bee.lua 上游计划移除 `bee.epoll` 接口，已把 [worker 等待请求的逻辑](../../script/async/worker-init.lua#L71)迁到 `bee.async`。升级依赖前核对通道唤醒方式，验证空闲等待、连续请求、通知和错误回传，保持现有线程分工和请求协议。

## 本轮实现与实验

2026-12-16 的[联调与并行化评估](./v4-trial-2026-12-16.md)记录本批结果。参数组与返回组的基本行为已经接入，保留未完成的大规模组合测试和实际多线程对照项。

2026-12-15 在 Windows x64 本机执行。这里记录已落地的行为和实际测量。下文包含多项验收条件的任务保留未覆盖部分，不以单个用例代替整条验收。

- [x] [类与泛型](../../test/vm/type-compatibility.lua)覆盖基础类型多层继承、同级 ID、泛型标记、读写方向、递归类型和跨文件替换父类。[构造与赋值](../../test/feature/diagnostic-vm.lua)区分已有表、嵌套字面量、透传的新表和只读字段。构造方法内首次赋值也检查只读。
- [x] [部分实参未知的泛型调用](../../test/vm/evaluation.lua)保留独立绑定，覆盖重载、变长尾部、缓存重试和[签名展示](../../test/feature/partial-signature.lua)。
- [x] [重新赋值后的读取](../../test/vm/narrowing.lua)覆盖形参归一化、泛型约束、多返回槽和分支合流，保留原声明对后续写入的约束。
- [x] [简单泛型和唯一读点](../../test/vm/function-context.lua)覆盖多返回、稳定局部转发、不同分支、重赋值、显式注解、唯一回调和使用位置增减。跨函数动态写入的表保留宽泛的表类型。
- [x] [旧式变长返回值](../../test/vm/signature-pack.lua)保留固定前缀，兼容 V3 的后置省略号，悬浮和返回检查沿用 V4 规则。
- [x] [内联函数返回值](../../test/parser/cats.lua)兼容无括号多返回，保留外层具名参数、变参和表字段。[调用验证](../../test/vm/signature-pack.lua)覆盖映射值和工厂返回的迭代器。
- [x] [唯一索引读点](../../openspec/specs/luacats-function-signatures/spec.md#requirement-从唯一索引读点推断回调键类型)补足内联回调的键形参。[工厂回归](../../test/vm/function-context.lua)覆盖重载、显式注解、写入和跨文件撤回。[标准库回归](../../test/feature/hover/stdlib.lua)核对空表回退、已有字段、悬浮和参数检查。
- [x] [配置](../../test/config/init.lua)覆盖继承、清空、路径规则、数组去重、逐项移除、映射清除、内置库禁用和弃用。[模块路径](../../test/project/require-path.lua)在严格和宽松模式核对模板优先与排除自身。
- [x] [独立 stdio 会话](../../test/lsp/stdio-restoration.mjs)覆盖 server、client 分别使用 Lua 5.5 和 5.4、共享文件切换后跳转与推送诊断变化、共享声明三处合并修改、全局名的三个范围和取消。命令为 `lua.workspaceContexts` 和 `lua.selectWorkspace`。此仓库只提供服务端命令。
- [x] [泛型别名返回原表](../../openspec/specs/vm-field-lookup/spec.md#scenario-泛型别名返回未注解的原表)后允许追加方法，核对闭包、别名、重绑、补全和显式记录的反例。
- [x] [匿名类型及回退](../../test/vm/type-value.lua)覆盖可选字段、递归、冻结后拒绝改写、原表优先、保留 false、原始读取、类表自引用和独立元表。[写入](../../test/vm/signature-writes.lua)覆盖实参别名、条件流、重绑、静态全局键、声明撤销和局部遮蔽。
- [x] [时钟](../../test/vm/clock.lua)在主线程和工作线程加载原生模块。20 万次读取含循环平均约 0.12 μs CPU、0.05 μs wall。最小非零步长分别为 15,625 μs 和 1 μs。分段累计、暂停排除、单次超限、峰值和次数已验证。[别名计时](../../test/vm/type-value.lua)覆盖清空缓存保留统计和替换快照撤回统计。

### 对照测量

以下是单机观察值，不作为固定的回归阈值。比较时使用同一 Windows 宿主，在独立进程中加载对照提交的脚本和当前脚本。微秒级计时使用单调时钟。

| 场景 | 对照 | 本轮 |
| --- | --- | --- |
| 普通类、继承类、工厂原型重复字段求值，500 次平均 | `6473c1a5b` 为 1.35、1.32、1.28 μs | 1.38、1.36、1.31 μs |
| 同一顺序的成员补全，500 次平均 | 17.47、32.02、66.21 μs | 17.68、33.02、66.15 μs |
| 递归泛型比较，500 次平均 | 未对实参去重约 3.74 ms | 按声明和实参识别递归约 0.20 ms |
| 160 次无关调用，32 次字段读取，建图 | `07406d96b` 为 16.65 ms | 无注解 17.02 ms，其中一次改为签名写入 16.96 ms |
| 同一张表写入 160 次，再经别名读取 160 次 | 初版建图 2020 ms，回收后增量约 105 MiB | 顺序路径共享写入记录后建图 34.20 ms，回收后增量约 1.73 MiB |
| 同一输入重新解析、发布并取字段补全，3 次平均 | `07406d96b` 为 37.94 ms，不追踪签名写入 | 38.69 ms，包含写入追踪 |
| 160 个真实全局写入，前缀补全 | 首次 0.99 ms | 同一快照重复 5 次平均 0.33 ms |

递归和嵌套泛型保留方向检查。普通继承、只读泛型、嵌套泛型、递归泛型的首次比较约 41、150、427、233 μs，重复比较约 15、118、399、204 μs。写入实验保留按对象身份追踪和跨文件候选验证。顺序路径优化要求可证明所有来路执行了相同的有序写入，无法证明时仍使用完整流分析。没有按标准库函数名分派。

### 整仓验收

2026-12-15 在 Windows x64 的 server 根目录，用仓库宿主运行 `--test project.snapshot --test-project=<server 绝对路径> --mem-limit=2 --loglevel=verb`。两次都加载 21 个标准库文件和 16 个配置库文件，语法错误均为零。标准库和配置库无诊断。

| 项目 | 修改前 | `fcd6dbd8e` |
| --- | ---: | ---: |
| 项目文件 | 400 | 408 |
| 加载墙钟 | 2.835 s | 1.851 s |
| 按需完整诊断墙钟 | 16.115 s | 17.159 s |
| 诊断后 Lua 堆（GC 后） | 127.41 MiB | 148.60 MiB |
| 项目 Hint | 97 | 101 |
| 项目其他级别 | 0 | 0 |

文件集和宿主编译选项有变化。新宿主在当前构建进程使用 MSVC `/GL-` 绕过本机中间文件生成失败，未改第三方库及全局环境。两次扫描只用于判断总体成本，无法从中分离单个功能的耗时。完整诊断约增加 1.04 s，Lua 堆约增加 21.19 MiB。

- [x] 仓库宿主全量套件、`tools.facts`、`test/lsp/stdio-restoration.mjs`、`test/lsp/stdio-completion.mjs` 和 21 份 OpenSpec 主规格严格校验通过。
- [x] VS Code 同工作区重启 LuaLS 后，面板复查有 52 条非 Hint，按文件、级别、诊断 ID 和消息与修改前比对无新增。面板与命令行结果分别记录。服务日志出现协程长时间未让出警告，启动过程中最长一次约 5.6 s，未用面板短暂清空作为扫描完成的判据。
- [ ] 完成 Linux 与 macOS 的原生时钟验收，进展见[各平台验收](#各平台验收)。核对不同配置、客户端实际打开状态和诊断调度对面板结果的影响。继续检查大文件冷启动期间的前台请求延迟和内存增长。
- [x] [共享重命名等待期间的版本复核](../../test/lsp/stdio-restoration.mjs)。空白平移、同版本重开、增减参与工作区均拒绝过期编辑，重试使用新位置和完整范围。
- [x] [无效配置清理](v4-config-usage.md#隐藏无效设置2026-12-21)。七项只读兼容，三项暂缓。扩展设置与英中 Schema 已同步，旧键仍可加载。
- [ ] 继续覆盖工作区与外部库磁盘编码冲突、目录在线拆分和合并、复杂循环与分支的调用写入性能。下方多条件任务保留未完成的验收。

### 冷启动时的前台请求

2026-12-15 在 Windows x64 上用同一份 server 工作区和同一个仓库宿主测量。每种实现、每个场景各开三个独立 stdio 会话。交替预加载 `8d766fc86` 和本轮的 [signature-writes.lua](../../script/vm/signature-writes.lua)，其余输入相同。打开目标文件，等动态注册补全后请求 `inlayHint`，25 ms 后发出 `foldingRange`，各自从发出计时。收到两份响应后立即重复一次。开启异步、参数名和参数类型提示，关闭赋值类型提示。

下表单位为毫秒，取三次中位数，箭头左侧为改动前。36 份提示响应按场景逐项一致，折叠区间数量一致。

| 请求范围 | 提示数 | 首次提示 | 首次折叠 | 重复提示 | 重复折叠 |
| --- | ---: | ---: | ---: | ---: | ---: |
| `main.lua` 全文 | 14 | 680 → 163 | 664 → 146 | 11 → 14 | 3 → 6 |
| `script/vm/ast.lua` 前 120 行 | 10 | 179 → 123 | 151 → 96 | 9 → 9 | 26 → 23 |
| `script/vm/ast.lua` 全文 | 646 | 1125 → 596 | 150 → 95 | 108 → 102 | 20 → 23 |

- [x] 单独查询 `main.lua` 第 17 行时，查找共享全局名 `table` 曾触发 `test/vm/evaluation.lua` 约 313 ms 的建图。该调用的接收者不符合签名写入条件，且调用在函数体内。现在先[筛选静态候选](./v4-design.md#调用写入的跨文件全局声明)，[回归](../../test/vm/signature-writes.lua)覆盖无关调用不建流图、别名变更及签名增删。
- [x] 另用 `project.snapshot` 和 `--mem-limit=2` 各扫描一次相同输入，409 个项目文件、21 个标准库文件和 16 个配置库文件均无语法错误。逐文件比对 100 条 Hint 的位置及消息一致。完整诊断 16.356 → 16.328 s，诊断后 GC 的 Lua 堆 149.11 → 149.09 MiB。
- [ ] 单独等待全文提示后的 446 个 URI 发布诊断，状态栏约每秒上报的堆读数最高为 174 → 193 MiB，末次为 168 → 165 MiB。采样未固定 GC 时机，不能据此判断峰值或持续增长。本机未复现此前约 5.6 s 的连续占用。继续核对后台长时间片和多次编辑后的内存变化。

## 早期验收与性能基线

### 自举诊断线程数

- [ ] 2026-12-29 确认，后续调优暂缓单线程路径，以双线程为对照，固定自举源码与 LSP 请求，比较首诊墙钟和进程峰值工作集，并单列空闲回收后的工作集。当前默认线程数保持不变。

### Lua 5.5 宿主加速

- [x] 将 Windows 宿主改名为 `bin/luals.exe`，其他平台使用 `bin/luals`。同步构建、调试、测试和发布入口，移除失效的子模块引用和旧版配置文档生成脚本。
- [x] 在 Windows 和 Linux x64 上对照普通构建与[加速构建](./v4-design.md#lua-55-宿主加速)，验证遍历、调试钩子、元编程中断和全量 LuaLS 测试。按本仓库 CI 命令运行默认构建，两个平台的 bee.lua 测试均无失败。
- [x] 用 Windows x64 的独立 PGO 脚本跑通 VM 训练、重新链接和全量测试，保持默认可执行文件独立。
- [x] [三种宿主的九轮实测](../skills/luals-server-dev/references/facts/eval-context.md#lua-55-宿主加速2026-12-17)覆盖首次完整诊断、重复拉取、空闲回收以及独立源码副本上的悬浮、编辑和撤销。
- [ ] 在 macOS x64 实机或 CI 上验证通用补丁。平台测试已覆盖从 ARM64 主机构建 x64 时的架构选择。

Linux x64 在 WSL 的 GCC 13.3 上验证。bee.lua 的 Unix socket 和文件监听测试使用 Linux 默认临时目录，Windows 挂载盘不能满足这两项测试。普通版和加速版均在上游 `ltm.c` 的 `getnumargs` 收到 GCC 的 `-Wmaybe-uninitialized` 警告。未修改这段上游代码。

### 语义并行与内存

- [x] 完成[原生分析、并行求值和内存预算调研](./v4-native-architecture-20261219.md)。以任务管理器可见的 LuaLS 进程内存为准，日常尽量控制在 1,000 MiB 和平均每个项目文件 1 MiB 以内，繁重阶段放宽至两倍。日常补全目标约 100 ms，尽量不超过 200 ms，冷启动首个补全单列。固定查询不应随无关文件数等比变慢。调研基线的万份方法密集文件超预算。
- [x] 完成[万份文件内存归属、首诊和唤醒复测](./v4-memory-20261219.md)。调整 Windows x64 小对象池、主线程增量回收和注解列的压缩门槛，分派时按每份本地流图检查让出。最终回放空闲 989 MiB、峰值 1,859 MiB，唤醒后最高 1,022 MiB。百文件样本空闲约 42 MiB。诊断、悬浮和补全内容与基线一致。
- [x] [常驻内存、重查峰值与 CPU 对照](./v4-memory-20261220.md)。跨线程复用不可变列，缩短临时求值对象的存活时间，空闲压缩未打开的工作区文件。核对调试器接管、空闲期间交互、连续编辑和还原后的工作集及完整报告。
- [x] 分解[冷启动单文件完整诊断的等待和模块核对](./v4-first-diagnostics-20261219.md)。共享建图结束后协调分派，避免主线程抢先重建待移交的流图。绑定、流分析和模块调用查询按节点种类筛选压缩列。保留四个解析线程的默认值。
- [x] [并行语义诊断与交互回放](./v4-parallel-diagnostics-20261219.md)。大型共享工作区按节点数分配临时检查线程，按需读取压缩列和声明。首诊中途编辑立即撤销旧批次，后续按过期工作量重新分派。少量修改按最新引用冲突重新筛选诊断候选。覆盖多根排队取消、跨批次只读列、模块冲突预览、前台接管、加错与撤销。
- [x] [隔离单行局部编辑对其他文件诊断的影响](./v4-parallel-diagnostics-20261219.md#局部编辑与诊断修订)。覆盖普通注释、顶层与[函数内的独立读取](./v4-parallel-diagnostics-20261219.md#函数体内的局部读取)、遮蔽、闭包、注解、未发布的连续修改、撤销和后续上游变化。
- [x] [复用连续输入时的成员列表](./v4-parallel-diagnostics-20261219.md#连续输入的成员列表)。支持读取已有字段名时的退格、替换和恢复。对照立即返回详情与按需解析，核对候选、替换范围、文档、解析结果和悬浮。覆盖其他文档变更和写入目标的失效。
- [x] [合并同一行的连续编辑与工作区事件](./v4-parallel-diagnostics-20261219.md#恢复原文与定时检查)。覆盖原文恢复、语法快报撤回、解析迟到、显式取消与刷新、代次失效、过期报告和跳过未完成的模块清单。
- [x] [关闭自动工作区诊断时按需收集模块引用](./v4-parallel-diagnostics-20261219.md#关闭自动工作区诊断)。覆盖不含模块的单文件、实际模块名冲突、合并并发读取、取消排队、重查修改的来源和紧接着发来的工作区请求。
- [x] [固定六处访问点连续编辑 20 轮](./v4-parallel-diagnostics-20261219.md#重复编辑与唤醒)，对照候选、详情、悬浮、报告和五次唤醒前的工作集。
- [ ] 继续跟踪高负载时两处 189 个候选的输入延迟、长期轮换文件和多根工作区唤醒后的工作集，按实测缺口评估只读列迁移和磁盘后备。

- [x] 调研用 `ltask` 替换现有多线程模型的可行性。调研时除 `ltask` 本身外，也参考 [actboy168/bee.net](https://github.com/actboy168/bee.net)。以子线程生成 AST 快照、主线程按需求值的现状为基线，比较任务调度、跨线程数据传输的开销和迁移成本。
- [x] 独立调研语义分析能否拆分到多个线程。分别评估不同 Scope 之间、同一 Scope 内按文件并行绑定或求值的可行性，关注跨文件依赖、缓存失效和结果与串行执行的一致性，对比响应延迟与峰值内存的影响因素。
- [x] 完成[跨项目语义并行实验](./v4-trial-2026-12-16.md#跨项目语义并行实验)。独立工程在相同合成输入下比较串行、bee.thread 和 ltask 的响应、传输量、进程 CPU 和峰值工作集，核对共享字段撤回与恢复后的结果。
- [x] 以[同一项目内的语义并行实验](./v4-trial-2026-12-16.md#同一项目内的语义并行实验)核对单 VM 并行收集声明，以及 1、2、4 份项目副本按文件分摊诊断的耗时、内存和结果一致性。
- [x] 完成[只读快照与绑定列共享对照](./v4-trial-2026-12-16.md#同一项目共享只读快照与词法绑定)。同一输入下核对批量诊断、连续编辑、分代 GC 下的进程峰值、回收后内存及跨版本读者释放。
- [x] 完成[同一项目按文件并行计算流图](./v4-trial-2026-12-16.md#同一项目按文件并行计算流图)的实验。核对前台按需求值与后台图的发布顺序、签名写入及别名变化、过期图拒收、单次编辑与首次扫描的开销。
- [x] 同一 Scope 的并行研究优先解决未注解函数的签名推断。完成[签名盲测](./v4-trial-2026-12-16.md#未注解函数的签名盲测)，对照直接调用、函数体转交和保留形参注解的返回值推断，记录条件调用的反例。
- [x] [断言包装与字段返回的后台推断实验](./v4-trial-2026-12-16.md#断言包装与字段返回的后台推断)核对省略消息、调用后收窄、同名遮蔽、不同调用点泛型实例及批量发布成本。当时仅用于独立实验。
- [x] 在主线程按需推断未注解函数的直接字段返回、断言包装、一致调用参数及首句转发参数。后台复用当前 VM 分段预热。用 [V4 与 V3 双项目盲测](./v4-trial-2026-12-16.md#主线程签名推断与文件大小倍率)核对随机隐藏一半签名后的恢复情况、查询顺序、耗时与内存相对输入文件大小的倍率。
- [x] 返回表的局部声明与读取预览保留返回点的可达写入。已核对动态键、固定键、多个出口、调用方覆盖及构造处的空表。
- [x] 无显式返回契约的函数按稳定形参与字面量的比较筛选返回路径。覆盖递归建表、多返回值、自然结束、未知实参、方法接收者及形参改写，核对 utility 的悬浮和诊断。
- [x] [按单个形参的真假筛选返回值](./v4-design.md#按单个形参的真假筛选返回值)。覆盖提前返回、自然结束、短路兜底、实参原样返回、改写和多返回值，复查 DM44 坐标复制调用。
- [x] 完成 [C 层共享快照与绑定图实验](./v4-shared-storage.md)，对照共享存储、按需恢复、前台补全和后台退出时解除映射。正式服务未接入。
- [x] 在正式 LSP 接入[共享列、双 VM 首诊、前台调度和辅助线程回收](./v4-parallel-diagnostics.md)。核对拉取报告、跨文件依赖、版本提示、打开会话、撤销、普通构建和加速构建。
- [x] 评估[跨 VM 求值缓存与只读共享](./v4-eval-sharing.md)。区分已完成结果与未完成求值，测量重叠时段、可回收堆、只读声明索引和多来源短路顺序。仅限独立实验。
- [x] 验证[原生只读表与分布式求值](./v4-native-sharing.md)。独立宿主对照直接共享声明索引、由定义所属 VM 计算全局写入、双向循环处理及类字段检查。正式实现不变。
- [x] 将[来源索引与单次字段扫描](./v4-request-parallel.md#补全)接入补全，验证文件替换与移除、同名绑定、隐式接收者、重绑环境、缓存失效和维护开销。暂缓为单个请求增加常驻语义 VM。
- [x] 完成[同一工作区的调度与撤销对照](./v4-scheduling.md)。固定到达节奏，比较 bee.thread 和 ltask，核对安全点撤销、同一 VM 复查、全量指纹和退出辅助线程后的工作集。仅限独立实验。
- [x] 评估[单个请求内的并行求值](./v4-request-parallel.md)。由 A 发出独立子查询，B、C 同时求值，A 汇总。核对分支重叠、循环依赖、撤销后丢弃和合并成本，对照双 VM 分工、单 VM 来源索引和单次扫描。正式服务未接入。
- [x] 以 DM44 验证[按文件拉取和淘汰](./v4-ltask-diagnostics.md#以文件为单位拉取和淘汰)，对照文件服务、共享只读数据、淘汰时机和补全延迟。正式服务未接入。
- [x] 完成[同一工作区的 ltask 分片实验](./v4-ltask-diagnostics.md)。在 DM44 客户端对照集中求值、独立分片、前台优先调度与退出后台服务。实验仅覆盖固定输入，正式服务沿用现有线程模型。
- [x] [工作区并行建图正式接入](./v4-dm44-cold-graphs.md#同一工作区并行建图验收)。复用解析线程和现有请求通道，压缩列通过原生批次移交。完成 DM44 工作区、标准库、异步文件加载、前后台并发、请求取消、协程唤醒、跨工作区及重载验证。
- [ ] 性能采集备忘。若 Lua 钩子的额外开销影响判断或热点难以定位，试验由 Lua 引擎向 Tracy 提供 Lua 调用栈，用火焰图定位未手动标记的路径。用同一负载对比关闭采样、Lua 钩子和引擎侧采样的开销。

- [x] 3.2d 参数和返回注解已接入[普通函数签名](../../script/vm/signature.lua)。当前套件覆盖[类与别名](../../test/vm/evaluation.lua)、[继承与泛型](../../test/vm/type-compatibility.lua#L565)、[泛型默认值](../../test/vm/generic-defaults.lua)、[重载选择](../../test/vm/evaluation.lua#L1011)和[标准库声明](../../test/vm/type-value.lua#L1379)。具体边界按下文各主题验收。
- [ ] 4.4 当前项目统一文件范围、配置及诊断覆盖后验收性能：同步索引与 v3 约 5.93 秒相当；异步索引低于约 2.965 秒，全工作区诊断低于 28.755 秒。项目快照测试的逐节点求值不替代诊断验收。

## 早期迁移记录待核对

旧记录中同时出现了阶段完成说明和未勾选条目。以现行测试及[迁移证据](../../openspec/changes/rewrite-ast-vm/tasks.md#7-旧测试迁移已完成)为准，不重复迁移已覆盖的用例。

- [x] [LuaJIT 的类型标签与收窄](../../openspec/specs/snapshot-builtin-types/spec.md#scenario-luajit-的类型标签用于比较和收窄)已覆盖普通标签、FFI 对象、虚数和带后缀的 64 位整数。长整数字面量在 VM 中按 `cdata` 求值。
- [ ] JIT 整数缺口：parser 对超界 uint64（`18446744073709551615ULL`）仍给出 `-1`。单独核对 cdata 表键按对象身份哈希时的行为，包括 `t[1LL]` 与 `t[1]`。
- [x] 6.2 旧版基础值、字段、相容性、组合类型、泛型与调用的活动断言已迁移或按确认范围对账。[基础求值](../../test/vm/evaluation.lua#L5589)对幂运算同时断言结果值和浮点类型。数字的规范化显示由类型展示测试负责。
- [x] 6.3 旧版控制流、收窄和读点断言已迁移或对账。当前入口为[流分析](../../test/vm/flow.lua)和[收窄](../../test/vm/narrowing.lua)。元编程单独验收。
- [ ] 对齐[不正常返回的规格记录](./v4-semantics-2026-12-15.md#规格与当前实现的差异)。稳定局部调用已采用固定返回槽的 `never`。三份规格仍提及旧标记。单独核对未注解包装函数的推断范围。
- [ ] 7.4c-ENUM 枚举补全。已覆盖的调用、字段、泛型、编辑范围与标准库用例见[早期记录](../../openspec/changes/rewrite-ast-vm/tasks.md#7-旧测试迁移已完成)。逐项核对其余标准库与上下文用例。`table<string, V>` 已知初始化键按 `Field` 分类，保留 `completion-vm.lua` 的回归预期。
- [ ] 7.4g 诊断迁移。按[恢复清单](./lsp-restoration-tasklist.md)对照仍未覆盖的诊断，单独核对重绑环境中的缺名、真实标准库集成和文件、作用域的 LSP 调度。已迁入的 provider 和旧入口限制见[早期记录](../../openspec/changes/rewrite-ast-vm/tasks.md#7-旧测试迁移已完成)。
- [x] 7.4g-ENV-CHILD 已由[环境诊断](../../script/feature/diagnostic/providers/undefined-global.lua#L93)实现。[现行用例](../../test/feature/diagnostic-vm.lua#L8017)覆盖注解、环境重绑、别名、元表、分支、局部遮蔽、恢复共享环境和禁用规则。显式绑定类型的私有环境只在确认缺字段时报告，身份不明时不按共享全局表处理。
- [x] [宿主全局名的缺省类型](../skills/luals-server-dev/references/facts/binding-diagnostics.md#未声明的宿主全局名2026-12-24)使用 `any`，保留未定义全局名诊断，覆盖白名单、显式空值、私有环境和撤回声明。
- [x] [共享环境中裸全局名的判空收窄](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#requirement-共享环境中裸全局名的判空收窄)已接入悬浮和诊断。普通调用保留非空结论，已知写入、环境切换和独立函数入口不沿用旧结论。见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md#裸全局名的判空收窄2026-12-24)。
- [ ] 补测环境重绑后的多路径与跨文件引用，核对 `undefined-env-child` 和 `undefined-global` 的归属与撤回。

## 命令行工具

- [x] [配置生成](../../tools/README.md)支持 `--build-config`、`--build-config=<目录>` 和 `--build-config <目录>`。命令只读取随包提供的配置模板和译文，合并目标目录已有的扩展配置，完成后直接退出。保留原脚本入口，见[进程测试](../../test/tools/configuration-cli.mjs)。
- [x] 恢复 `--help`、`--version`、`--check`、`--doc`、`--doc-update` 和 `--visualize`，保留 `--test`。新选项以横线分词，旧下划线拼写与 `--checklevel` 仍可使用。见[主规格](../../openspec/specs/command-line/spec.md)和[进程测试](../../test/tools/cli.mjs)。
- [x] `--check` 复用项目加载、快照和诊断，覆盖拆分目录、共享源码、忽略规则、仅打开时检查的诊断、等级过滤、UTF-16 坐标、空报告、静默模式和 CI 退出码。V4 的 `--num-threads` 指定快照解析线程数，语义诊断仍在主线程执行。V3 内部的 `--check-worker` 和 `--thread-id` 分片入口未迁移。
- [x] `--doc` 从 V4 的全局声明、类、别名及成员生成 `doc.json` 和 `doc.md`。验证 `--doc-out-path` 和 `--doc-update` 回读项目路径。新版不加载旧的自定义导出脚本。
- [x] `--visualize` 用新快照生成 DOT，验证 `--lua-ver`、文件路径、节点和父子边。
- [x] 服务端版本统一读取根目录 [VERSION](../../VERSION)，同步 CLI、LSP、启动日志和[发布流程](../../.github/workflows/build.yml)。发版时检查标签、宿主输出及打包清单，见[发布清单](v4-release.md)。
- [x] 已确认文档导出以 V4 的声明与类型信息为准，保留 `luals.config.DOC` 更新入口。取消对照 V3 文档消费者逐字段验收的任务。

历史对照基线为本仓库的 `fa2c77884:script/cli/init.lua` 和 `688e8c889:main.lua`。

## LSP 与配置

- [x] LSP 和后台会话共用[原生 JSON 编码](../../script/transport/encode.lua)。[协议编码回归](../../test/tools/transport-json.lua)覆盖空对象、空数组、空值、控制字符、数值和回退路径。[DM44 实测](../skills/luals-server-dev/references/facts/view.md)分别记录编码耗时和完整请求耗时。
- [ ] 按[类型检查严格度与推断](./v4-design.md#类型检查严格度与推断)核对诊断开关。用未知具体值的数字传给整数形参，切换和撤销严格度设置，验证相应诊断更新。对照[相容性和子类型断言](../../test/vm/type-compatibility.lua#L31)，核对重载选择、泛型实参、返回类型、收窄、悬浮与补全不变。交换查询顺序，比较复用缓存和全新分析。
- [x] 按[稳定推断统一启用](./v4-design.md#稳定推断统一启用)废弃 `Lua.type.inferParamType`。[兼容回归](../../test/feature/diagnostic/compatibility.lua#L198)覆盖省略、关闭和开启时的唯一直接调用、回调参数、原样返回和显式 `any`。[配置生成](../../test/tools/configuration.lua#L73)核对扩展和目录配置的废弃标记。
- [x] 确认[内核管理推断预算](./v4-design.md#内核管理推断预算)，废弃 `type.maxUnionVariants` 和 `type.inferTableSize` 两个公开配置，保留旧键输入兼容。
- [x] [预算验收](../../openspec/specs/eval-context/spec.md#requirement-内核统一管理联合类型比较与数组推断预算)已完成。[规模对照](./v4-config-usage.md#性能与内存复核)记录耗时与内存。[预算回归](../../test/vm/budget.lua)覆盖末尾匹配、决定性证据、超限和固定下标查询顺序。
- [x] [旧类型配置盘点](./v4-config-usage.md#间接生效和部分生效)已区分诊断严格度、固定启用的参数推断和未读取的结构检查、计算预算选项。结构检查开关的去留另行评估。
- [ ] LSP-32 在现有 stdio 夹具上继续覆盖保存、断连、取消和编码矩阵。其余进度见[恢复清单](./lsp-restoration-tasklist.md)。
- [ ] 恢复工作最后评估 `codestyle-check`、`name-style-check`、`spell-check` 的第三方库接入和结果转发，暂不实现。
- [ ] 评估跨函数和跨文件推断缺口的来源去重成本。
- [ ] 实施[按诊断 ID 继承](../../openspec/specs/diagnostic-configuration/spec.md)。在同一工作区内验证父子目录对不同 ID 的设置同时生效、同一 ID 就近覆盖、移除覆盖后恢复继承，核对兄弟目录互不影响。分别覆盖诊断启用条件和等级。
- [ ] 实施[根配置拆分工作区](./v4-design.md#根配置拆分工作区)。用 VS Code 打开整个项目，根配置将 `workspace.folders` 设为 `["./server", "./client"]`。验证两个项目独立分析，根目录没有兜底工作区，双方挂载的 `shared/` 仍可切换编辑上下文。重复列出 `"./server/"` 时只创建一个服务端工作区。
- [ ] 验证[嵌套工作区的文件归属](./v4-design.md#嵌套工作区的文件归属)。将 `workspace.folders` 设为 `[".", "./tools"]` 并交换顺序。分别查询两边的全局名、类型和模块，确认主项目自动排除 `tools/`，仍能看到 `tools-extra/`。对照[嵌套目录的符号查询](../../test/lsp/stdio-restoration.mjs#L499)，同时检查各自的语义结果。
- [ ] 在 `tools/` 内新增、修改和删除 Lua 文件，验证父工作区不会重新收录。增加或移除 `./tools` 工作区后，按新配置核对已打开文件的归属与旧声明撤回。显式挂载 `tools/lib/` 时对照[库目录归属](../../test/project/ignore.lua#L161)，验证父项目只通过库看到该目录，直接编辑仍归工具工作区。检查配置继承和跨目录资源读取不受影响。
- [ ] 验证位于所有已列目录之外且未挂载的 `tools/` 不参与项目扫描。直接打开 `tools/build.lua` 时检查单文件模式，不自动扫描同目录文件。显式补上 `tools/` 后验证其作为第三个工作区独立分析。
- [ ] 实施[配置项的作用范围](./v4-design.md#配置项的作用范围)。在普通子目录配置、目录规则和文件规则中同时修改 `runtime.version` 和 `diagnostics.enable`，验证只应用诊断设置。将 `tools/` 加入再移出 `workspace.folders`，确认同一条 `[./tools]` 规则只在它是工作区时能改版本，始终不能修改挂载列表。
- [ ] 让两个工作区分别以 Lua 5.4 和 Lua 5.5 挂载同一份共享源码和依赖库，在两处挂载目录设置不同版本，检查各工作区的普通源码、共享源码和库文件均沿用本工作区版本。切换其中一个工作区的版本，核对解析、版本诊断和标准库中 [`table.create`](../../meta/template/table.lua#L16) 的可见性同步更新，另一工作区不受影响。
- [ ] 验证[拆分后的配置继承](../../openspec/specs/configuration-inheritance/spec.md#requirement-拆分后的子工作区继承项目根目录的普通设置)。让 `server/` 覆盖 Lua 版本、调整一条诊断等级并追加禁用项，检查 `client/` 仍沿用项目根配置。修改根配置后分别核对两边的继承项和覆盖项，移除服务端覆盖后验证恢复继承。分别覆盖 JSON 和 JSONC。
- [ ] 验证[拆分后的库路径继承](./v4-design.md#拆分后的库路径继承)。根目录和子工作区都写 `"./lib"` 时保留两个目录。根目录的 `"./shared"` 与服务端的 `"../shared"` 只挂载一次。服务端用 `"- ../shared"` 移除后客户端仍挂载，撤销移除后恢复继承。
- [ ] 验证库列表中的 `...`、`- ...` 和显式增删指令。检查展开顺序和去重，确保继承的路径不会按子工作区目录重新解析。保留[工作区根与库根去重用例](../../test/project/ignore.lua#L161)。
- [ ] 验证根配置的 `[./server]` 可直接设置服务端的 Lua 版本，优先于 `server/.luarc.json` 的普通设置。换成 `[./server/]` 后结果不变，`client/` 和 `server-tools/` 不受影响。移除规则后恢复目录配置。仅保留路径规则时，未列出的目录不会因此成为工作区。
- [ ] 实施[目录间的数组配置继承](./v4-design.md#目录间的数组配置继承)。用父子目录各自禁用一项诊断的场景验证默认继承、显式屏蔽和撤销屏蔽，核对下级及兄弟目录的结果。覆盖依赖原先整表覆盖的迁移场景，保留 `runtime.nonstandardSymbol` 中 `+=`、`-=` 和 `!` 等合法值。
- [ ] 按[数组继承语法](../../openspec/specs/configuration-inheritance/spec.md)验证默认追加、`...` 指定位置、`- ...` 屏蔽、带空格的显式增删以及空数组。验证 `+ ...` 和 `+ - x` 生成的字面量在下级目录不会再次解释。用 `runtime.path` 检查展开顺序，用 `runtime.nonstandardSymbol` 对照 `-=` 与 `- -=`。确认配置校验不会提前滤掉指令。
- [ ] 实施[模块搜索顺序](./v4-design.md#模块搜索顺序)。扩展[模块路径测试](../../test/project/require-path.lua)，在严格和宽松模式下用 `lib/?.lua` 与 `?.lua` 验证较近文件不能越过较早命中的模板。交换模板顺序、文件加载顺序和调用位置，覆盖同一文件命中多个模板时的去重与模板对应关系。
- [ ] 验证同一模板内距离优先、等距时按 URI 排序。交替从不同目录查询并命中缓存，核对排除调用文件自身、具名 `@meta` 优先、模板变更后的顺序，以及模块返回类型、定义跳转首项和悬浮路径的一致性。
- [ ] 验证本层重复、跨层重复和显式展开上层数组时的去重。对照普通值和 `"+ xxx"` 指令，检查已有值不会重复加入或改变位置。
- [x] 按[配置来源与默认值](./v4-design.md#配置来源与默认值)核对客户端、启动配置、父子目录和默认值。[配置测试](../../test/config/init.lua)覆盖路径规则、显式空值、挂载和撤销。[模块搜索测试](../../test/project/require-path.lua)验证客户端路径不会抢在目录模板之前。[stdio 用例](../../test/lsp/stdio-restoration.mjs)覆盖目录中的 `runtime.unicodeName` 覆盖启动值。Insiders 在原配置下优先解析 `script/tools/locale.lua`。
- [ ] 在配置值校验前处理目录映射中的 `null`。覆盖保留、删除、恢复继承和下级重设，验证其他键不受影响。区分缺失、显式 `false` 和屏蔽继承后得到的空数组。以配置文件为输入验证 JSON 和 JSONC 两种入口。
- [ ] 验证[按路径指定配置](./v4-design.md#按路径指定配置)。用项目配置覆盖第三方库自带的普通目录设置，核对单文件、子目录、同名文件和名称前缀相同的兄弟目录。移除规则后恢复库自身设置。检查映射和数组继承，保留根节点专属设置的限制。
- [ ] 验证[路径规则重叠](./v4-design.md#按路径指定配置)时先按声明目录从内向外合并，同一份配置按目标从父目录到子目录再到文件合并。覆盖外层目录规则与内层精确文件规则冲突，以及项目自己为单个文件开例外。交换键的书写顺序，核对同一结果和未冲突项的保留。
- [ ] 验证[外部库的配置继承](./v4-design.md#外部库的配置继承)。对照只复制库文件、复制整个目录和挂载外部库。检查工作区根配置、库内逐层覆盖和项目路径规则的优先级。排除库根之外的祖先配置，保留未挂载路径的查询限制。
- [ ] 扩展[多工作区共享库夹具](../../test/lsp/stdio-restoration.mjs#L566)。保持共享文件的磁盘编码一致，让两个工作区使用不同的根配置。修改其中一方的配置或撤销挂载，核对另一方的结果不变。修改或删除库自身的配置后，各工作区分别对照全新加载的结果。热更新范围与配置兼容计划另行评估。
- [ ] 验证[共享源码的磁盘编码](./v4-design.md#共享源码的磁盘编码)。让两个工作区分别指定 `utf16le` 和 `utf8`，交换首次加载与磁盘变更时的读取完成顺序，核对两边始终共用最先注册一方解码的文本。切换编辑上下文不改变编码，打开文件后共用客户端文本，关闭后恢复磁盘文本。撤销首个工作区的挂载后检查剩余工作区使用自己的编码。
- [ ] 实施[共享源码与依赖库](./v4-design.md#共享源码与依赖库)。用根配置将 `./shared` 和 `./thirdparty` 分别列入 `workspace.shared` 和 `workspace.library`。验证 `server`、`client` 各自挂载两个独立 Root，分别分析同一份源码，没有额外项目工作区。
- [ ] 从共享声明、服务端引用和客户端引用分别发起 `prepareRename` 和 `rename`。验证两边绑定到同一声明的引用都更新，共享位置只生成一次编辑，其他同名符号不变。切换编辑上下文后对照同一目标的编辑集合。
- [ ] 验证[共享引用的重命名范围选择](../../openspec/specs/workspace-context/spec.md#requirement-共享引用指向不同声明时由用户选择重命名范围)。让两端分别将 `PlayerId` 声明为 `integer` 和 `string`，在 `shared` 中引用它。扩展 [stdio 夹具](../../test/lsp/stdio-restoration.mjs#L105)，分别选择「只改server」「server与shared」「全部」，核对每次返回的文件和位置、共享位置去重、未选范围与无关同名符号保持不变。从 `client` 发起时对调两端。两边引用同一声明时不弹出范围选择。
- [ ] 验证关闭提示、未收到有效选择和等待期间相关快照失效时均不返回编辑。所选范围无法完整生成时不自动改用较小范围。从共享位置发起时，能合并则验证两端声明和引用都更新，无法合并时提示手动处理。
- [ ] 分别覆盖仅另一工作区存在新名称冲突、需要修改依赖库、生成编辑期间另一工作区的快照失效。核对不返回部分或过期编辑。保留从 `workspace.library` 直接发起重命名被拒绝的回归。
- [ ] 验证[共享文件的工作区切换](./v4-design.md#共享文件的工作区切换)。两个工作区分别声明不同的 `Game` 成员，分别用共享源码和依赖库覆盖同一文件被两边挂载的情形。检查默认选择、查看和切换入口、无需编辑即可来回切换，以及悬浮、补全和诊断与当前选择一致。切换时让旧请求延迟完成，分别验证推送和拉取诊断不会残留旧结果。
- [ ] 编辑共享库后验证两边 VM 都收到新文本。分别查询两个项目内的调用方，检查各自推断不受编辑上下文切换影响。撤销所选工作区的挂载后验证剩余工作区仍可用。保留项目文件直接归属优先的回归。
- [ ] 实施[项目标准库的可用性](./v4-design.md#项目标准库的可用性)。扩展[配置测试](../../test/config/init.lua#L21)，保留 `default`、`enable`、`disable` 和 `jit.util`、`table.new` 等已有库名，验证整库和单个函数都能设为 `disable` 或 `deprecated`。覆盖拆分后的工作区继承与覆盖，普通目录和文件不能更改本工作区的标准库。
- [ ] 禁用 `debug` 和 `os.execute`，核对内置补全、悬浮和跳转不再提供相应声明，`os.clock` 仍可用。添加再撤销项目自己的同名函数，验证签名和定义跟随项目声明。将 `os.exit` 设为弃用，核对补全、签名、文档、`never` 返回类型与[弃用诊断](../../test/feature/diagnostic/deprecated-meta.lua)。对照整库弃用与禁用，检查元编程沙盒的开放范围不受影响。
- [ ] 扩展[标准库生成测试](../../test/config/init.lua#L219)。相同 Lua 版本、语言和编码下，让服务端禁用 `os.execute`，客户端保留默认声明。交换加载顺序、切换共享文件的编辑工作区，再修改和撤销服务端限制，核对各自的结果与全新加载一致，缓存及生成文件互不覆盖。
- [x] 从[配置模板](../../script/config/template.lua)生成 VS Code 设置、中英文说明与目录配置 Schema。用[生成测试](../../test/tools/configuration.lua)核对合并、作用域及默认值，用[多根 stdio 测试](../../test/lsp/stdio-restoration.mjs)核对 VS Code 请求省略目录地址。
- [x] 对照 [#1404](https://github.com/LuaLS/lua-language-server/issues/1404) 完成[服务端配置命名盘点](./v4-config-names.md)。已区分改名候选、功能变化和废弃项，候选名待确认。
- [ ] 按[V4 命名与长期兼容](./v4-design.md#v4-命名与长期兼容)继续盘点诊断 ID 和语法错误码。结合客户端配置声明，整理最终确认改名的项目及新旧对照。
- [ ] 配置项和普通诊断 ID 每次改名同步更新兼容映射。核对启动配置、客户端配置、目录配置及刷新，覆盖只写旧名、只写当前名称、新旧键同层并存和跨层继承。核对再次改名后最早的名称仍然可用。
- [ ] 对照[旧 ID 配置与抑制](../../test/feature/diagnostic-vm.lua#L8749)和[当前 ID 补全](../../test/feature/completion-vm.lua#L6502)，逐项验证普通诊断的旧输入有效，快速修复、文档和 LSP 输出使用当前名称。语法错误只需验证当前错误码的配置和抑制，保留面向外部工具的改名说明。

- [x] 完成 [V4 配置使用盘点](./v4-config-usage.md)。覆盖 95 个 LuaLS 键与 4 个编辑器通用键，核对服务端读取、旧组兼容、生成清单和目录配置 Schema。客户端使用情况需在扩展侧另行核对。
- [x] 确认[公开配置的取舍](./v4-design.md#公开配置的取舍)。有合理统一行为时优先减少开关，隐藏已废弃的设置并保留旧配置兼容读取。
- [x] 按[废弃配置的验收条件](../../openspec/specs/configuration-inheritance/spec.md#requirement-精简公开设置并兼容已废弃的配置)统一生成。[清单与双语 Schema](../../test/tools/configuration.lua)、[输入来源](../../test/config/compatibility.lua)和[旧值语义](../../test/feature/diagnostic/compatibility.lua)通过回归。
- [x] 确认保留[自动预加载限制](./v4-design.md#自动预加载限制)。文件数量与单文件大小的默认值分别为 5000 和 500 KB，客户端主动打开文件不受这两项限制。
- [x] [项目扫描](../../script/scope/preload.lua)接入两个上限。[目录回归](../../test/project/preload.lua)核对枚举与读取顺序、临界值、库目录和显式全量检查。[stdio 回归](../../test/lsp/stdio-restoration.mjs)验证超限文件主动打开和关闭、大小变化、模块路径与配置重载。
- [x] 预览版按[现有分工](./v4-design.md#当前预览版)由扩展管理安装，客户端提供 Addon 根目录，服务端按普通依赖库加载。
- [x] 在[八包迁移副本](v4-addon-maintenance.md#同名构造函数和模块成员的首批迁移)复查不可索引的构造入口，补全[全局别名的跨文件调用](v4-meta-audit.md#跨文件的别名)并验证静态方法与实例方法。声明补丁尚未合入来源仓或发布。
- [ ] 按[声明包维护分工](v4-design.md#addon-声明包的维护分工)，LuaLS 团队先统一维护全部 Addon。按[统一维护清单](v4-addon-maintenance.md)逐包适配、验收并保留[上游来源](v4-addon-audit.md)和[复测结果](v4-meta-audit.md)，后续逐步交还社区。
- [x] 支持[挂载方配置库的类型可见性](../../openspec/specs/configuration-inheritance/spec.md#requirement-挂载方配置库的类型可见性)。核对同一库在独立项目中的绑定、补全和跳转，复查跨库类扩展和同名别名。`workspace.library` 同时支持路径数组和表，回归数组继承与移除。表以库名为键，验证路径简写、项目的 `workspace.imports`、库条目的 `imports` 和省略与空列表的区别。由项目逐库指定直接依赖，不继承项目自身的导入列表，不读取库内配置来增删依赖。验证依赖名称不传递、互相引用和返回类型身份。
- [x] 支持[显式导入文件局部类型](../../openspec/specs/luacats-named-type-merging/spec.md#requirement-文件局部类型允许显式导入)，无需单独的 `export` 标记。先写来源，支持逐项和命名空间导入。验证来源确定后的类型名补全、点号补全、原声明绑定和其他文件的隔离。区分库名、模块名、库名加库内相对路径，验证同名文件的补全和跳转。局部类型只允许从选定文件按名导入，支持改名，星号和命名空间排除局部名称。星号只对导入文件生效。回归见 `test/project/type-import.lua`、`test/feature/type-import.lua` 和 `test/lsp/stdio-restoration.mjs`。
- [x] [首批八包](v4-addon-maintenance.md#八包的宿主类型与旧注解迁移)的迁移副本独立诊断归零。验收局部宿主类型的跨文件导入、同名隔离、废弃接口和枚举的[正反例](v4-meta-audit.md#八包宿主类型的使用方回放)。补丁尚未合入来源仓或发布。
- [x] 完成[91 包的 V4 迁移副本](v4-addon-maintenance.md#91-包的-v4-迁移副本)。按包核对来源、应用、独立诊断和[使用方回放](v4-meta-audit.md#91-包的使用方回放)，保留 LuaPlayerYT 的换源记录。
- [x] 在锁定来源上[复验全部 91 包](v4-meta-audit.md#91-包的正反例复验)，保留逐包使用方正反例，核对 6,869 个文件、1,200 个悬浮类型和 322 条预期诊断，另查原有 API 与 X4 的 FFI 入口。回放限于语言服务。
- [x] 按 [LuaFileSystem 1.9.0](v4-addon-maintenance.md#luafilesystem-的属性与目录对象) 复查属性、目录对象、文件句柄及 Penlight 转发。重载调用按[唯一匹配的写入签名](../../openspec/specs/luacats-function-signatures/spec.md#scenario-重载调用只应用唯一匹配签名的字段写入)更新传入的结果表。
- [ ] 对照实际宿主核对[缺失成员和历史接口](v4-addon-maintenance.md#宿主类型和历史接口)，复核许可并将生成文件的修改同步到对应生成源。旧插件增强能力另议。
- [x] [LuaLS 统一管理 Addon](./v4-design.md#addon-与库路径)的 CLI 与项目加载已接入。管理范围限于声明包。验收未安装实际库时的补全与跳转，并确认运行时依赖和模块搜索路径保持不变。接入 `workspace.addons` 和按包区分来源的配置层。验收无编辑器按项目补装、缺包提示、刷新与重启、虚拟工作区隔离、停用后保留用户及其他包的同名设置。
  - 2026-12-29 验收见[实现记录](v4-design.md#addon-cli-实现与交付边界)、[命令测试](../../test/tools/addon.mjs)、[stdio 测试](../../test/tools/addon-lsp.mjs)和[配置层测试](../../test/project/addon-manager.lua)。线上成功路径使用本地多批官方格式附件回放，实际公开发布另列。
- [ ] 按[声明包交付方式](../../openspec/specs/configuration-inheritance/spec.md#scenario-只安装或更新一个包)随 LuaLS 提供目录索引，按需下载、缓存及独立更新单包，另发自带全部兼容声明的全量离线版 LuaLS。核对项目只记录包名和选项、多项目复用、断网安装和启用范围。分发前逐包复核许可。
- [x] [官方声明包独立发布](../../openspec/specs/configuration-inheritance/spec.md#scenario-独立发布官方声明包)。在 LLS-Addons 的 GitHub Releases 提供完整索引和逐包成品。核对每个索引条目的批次和对应附件、迁移后的声明、配套配置及许可文件，排除回放配置。验证只改 LuaLS 维护的声明也能识别更新，无变化的包免下载。
  - 首批已按[逐包许可核对](v4-addon-licenses.md)发布 [22 包](https://github.com/LuaLS/LLS-Addons/releases/tag/v4-addons-1)，其余 69 包暂缓。23 个附件已匿名下载并逐字节复核。当时本机 Windows CLI 默认在线刷新及更新受证书吊销检查影响，4.0.8 已处理，见[验收记录](v4-release.md#首批声明包验收)。
  - 2026-12-29 [第二批](v4-release.md#第二批声明包验收)新增 22 个 LuaLS 维护的包，首批 22 包保持原修订，共 44 包可用。其余 47 项暂缓。4.0.8 已通过真实网络刷新、安装和更新验证。[CLI 回归](../../test/tools/addon.mjs)另验证只调整声明时产生新修订、无变化时不下载 ZIP。
- [x] [按本机索引安装](../../openspec/specs/command-line/spec.md#scenario-安装沿用本机目录索引)。模拟本机索引落后于线上、已有本机副本、只缺一个依赖和本机未知的新包。打开项目和安装不刷新目录，缺包从索引所指批次取成品，不访问原始上游或拉取全部声明。
- [x] [刷新目录与更新包](../../openspec/specs/command-line/spec.md#scenario-独立刷新本机声明包目录)。验证 `refresh` 在项目外和拆分根目录都只刷新索引。允许联网且官方源可用时，`update` 先刷新索引再检查点名包或当前项目使用的受管包。覆盖共享副本更新、其他项目独有包不变、用户维护的目录不改写。
- [x] [历史兼容版本](../../openspec/specs/configuration-inheritance/spec.md#scenario-官方索引保留各包的历史兼容版本)。同一索引下用两版 LuaLS 验证各包独立选取最新兼容修订、全新机器能取得较早批次的包、完全不兼容时提示、不同修订在本机并存、交替更新不互相覆盖。项目运行时版本和库 API 版本不影响选择。
- [x] [本机共享副本自动清理](./v4-design.md#addon-本机共享副本的清理)。验证同兼容范围的新修订可取代旧修订，缩窄兼容范围时保留旧版所需副本。索引刷新、未完成安装、更新失败、卸载、长期未用均不触发误删。多进程验证最后一位使用者退出前保留文件，后续清理重新核对，不与新使用者竞争。保护全量版随附文件及自管目录，首版不提供手动删除共享安装的命令。
- [x] [无在线源时使用本地目录](../../openspec/specs/command-line/spec.md#scenario-在无法访问官方在线源时使用本地包)。首版不提供镜像或自定义在线源。验证主包及依赖均已在本地就绪时，`--from` 直接引用和配合 `--path` 复制均不请求官方目录或附件。
- [ ] [全量离线版 LuaLS](./v4-design.md#全量离线版-luals-的使用)。按[发布清单](v4-release.md#声明包接入后的发行物)验收扩展市场只发轻量版、GitHub Release 提供对应平台的全量离线版。构建时按目标 LuaLS 版本为每个可用官方包选取当时最新的兼容修订，每包只带一份。验收完整发行物自带服务器、配套索引和声明，用户无需另取归档。只从当前安装目录发现随附内容。换工作目录和放置同名文件不影响选择。打开只提示，安装先查已解压副本，再按需解压随附声明，最后才下载。保留 `--from`、`path` 和独立依赖来源。 本地 Windows 全量版已通过离线验收。公开发行渠道和其他平台待验证。
- [x] [断网安装和更新](../../openspec/specs/command-line/spec.md#scenario-安装和更新时显式禁止联网)。用三个兼容修订验证安装不升级、主动更新优先在线、连接失败使用全量版随附声明、不降级。对点名与按项目两种形式分别验证 `--offline` 无网络请求。核对[缺包提示](../../openspec/specs/command-line/spec.md#scenario-禁止联网且本地缺少所需声明时提示全量离线版-luals)包含包名、直接依赖关系、对应平台的全量离线版 LuaLS 和重试指引，区分全量版本身未收录及自管路径错误。
- [x] [选择目标项目](../../openspec/specs/command-line/spec.md#scenario-从项目子目录执行声明包命令)。验收普通项目向上查找、拆分项目选所属子项目、嵌套时取最内层、`--project` 覆盖自动识别、子项目配置按需创建、原有 JSONC 的注释和无关设置保留。核对安装、查看和修改选项、卸载、更新及补装使用同一目标。
- [x] [拆分根目录选择目标](../../openspec/specs/command-line/spec.md#scenario-在不属于子项目的拆分根目录运行安装)。在自身未列为项目的拆分根目录，验收无包名补装和修改项目配置都要求 `--project`，缺少目标时不写配置和包文件。CI 分别为客户端和服务端补装，核对两份清单的启用范围。
- [x] [命令行路径换算](../../openspec/specs/command-line/spec.md#scenario-命令参数相对当前目录配置路径相对配置文件)。从子目录运行，验证 `--project`、`--from`、`--path` 都相对调用目录解析。核对写回的路径相对目标配置文件，切换工作目录后重新加载仍指向同一份声明。
- [x] [安装和卸载](../../openspec/specs/configuration-inheritance/spec.md#scenario-带包名的安装和卸载同步修改项目清单)使用 `luals addon install <包名>` 和 `luals addon uninstall <包名>` 维护项目清单。无包名的 `install` 只补缺少的本机包。验证[点名安装](../../openspec/specs/command-line/spec.md#scenario-安装时指定路径和功能选项)单独或同时指定 `--path` 和 `--option`、重复安装和按清单补装。通过实际命令行验证[多选项安装](../../openspec/specs/command-line/spec.md#scenario-安装时一次设置多个选项)保留每个选项及字符串中的等号和前导零，任一无效时配置不变。卸载保留 `path`、`features` 和所有包文件，验证停用后不加载、仍被依赖时保持启用、再次安装沿用配置。
- [x] [逐包选择来源](../../openspec/specs/configuration-inheritance/spec.md#scenario-同一项目逐包选择声明来源)。`workspace.addons` 存显式包名，`workspace.addonOptions` 按包名保存 `path` 和 `features`。混用本机共享包、项目副本和未收录的团队库，验证缺失路径不回退、只加载已启用的包、不重复扫描、[换目录检出后的离线跳转](../../openspec/specs/configuration-inheritance/spec.md#scenario-在另一台机器上离线使用项目声明)和多项目隔离。更新和卸载不写用户维护的目录。
- [x] [区分安装来源和目的地](../../openspec/specs/command-line/spec.md#scenario-安装来源和目的地分开指定)。默认从 LuaLS 的包目录取得，`--from` 单独使用时直接引用团队包，带 `--path` 时将所选来源的声明放入指定目录。验收四种组合、显式来源缺失不回退、引用跟随原目录变化、复制后能脱离来源使用。
- [x] [指定安装位置](../../openspec/specs/command-line/spec.md#scenario-将本机声明包安装到指定目录)。验证多版本并存时复制当前项目使用的修订、目录布局、显式启用、保留原有选项、[保护目的地已有内容](../../openspec/specs/command-line/spec.md#scenario-安装目标不会自动成为来源)、失败时配置不变及后续由用户维护。列出直接依赖并按各自来源补装，不随主包复制依赖或修改依赖的配置。
- [x] [自动补齐直接声明依赖](../../openspec/specs/configuration-inheritance/spec.md#scenario-安装并加载直接声明依赖)。只把显式包写进项目清单，记录依赖来源，验证只缺依赖的补装、重复启用、共享依赖、最后一个来源撤回和显式保留。
- [x] [Addon 可选功能](v4-design.md#addon-可选功能已确认cli-优先)先接入独立 CLI，再接编辑器。用 [`option`](../../openspec/specs/command-line/spec.md#scenario-查看与修改当前项目的声明包选项) 列举、查看、设置，用 `--reset` 恢复默认。位置参数和 `--value=` 都按声明解析，验证空字符串、前导零、布尔同名文本和字面量 `--reset`。`features` 覆盖直接依赖，重置选项时保留 `path`。验收布尔、枚举、字符串和数字的类型检查、默认值、附加声明目录和分析设置。只核对类型、枚举候选和目标设置已有规则。无效输入不落盘，手工配置错误只回退对应选项。字符串与数字仅映射到预先声明的设置，布尔和枚举可选择预置目录。用同一份 Penlight 在两个项目分别验证全局声明的启停、恢复默认、局部导入和独立环境，复查项目配置优先级及其他来源的保留。
- [x] 验证[声明包搜索和预览](../../openspec/specs/command-line/spec.md#scenario-浏览和检索声明包)，覆盖连续滚动、选择非空父目录并自动追加包名、同名目录冲突、安装选项、兼容更新和[清理空清单](../../openspec/specs/configuration-inheritance/spec.md#scenario-清理空声明包清单并继承根配置)，保留工作区根继承。
- [x] [VS Code 声明包管理器](v4-design.md#vs-code-声明包管理器)复用服务端清单与选项，保留旧库路径。用 [CLI 用例](../../test/tools/addon.mjs)验证项目边界、配置预览和修订，用 [stdio 用例](../../test/tools/addon-lsp.mjs)验证首次补装、共享修订切换及项目隔离。扩展侧用 `client/test/addon-manager.test.cjs` 联调编译后的 Webview 和 CLI。
- [ ] 在实际远程工作区复核声明包面板的安装位置、配置跳转和共享修订重载。
- [x] 接入 [Addon 路径](../../openspec/specs/configuration-inheritance/spec.md#requirement-addon-通过库路径挂载)。[路径测试](../../test/project/addons.lua)覆盖不同客户端的根目录、旧版路径和特殊字符，stdio 会话验证库声明跳转。
- [ ] 第三方库识别备忘。关键词匹配暂维持未启用，避免仅因同名标识符提示应用配置。后续单独评估文件名识别、旧配置的兼容范围及[工作区信任](#第三方库配置的工作区信任)。

### 标准库 meta 备忘

- [x] 将已有类型上的查询与变换迁到 [Node 和 Field](../../script/vm/custom-node.lua)，保留旧上下文函数。迁移内置模板和中英文示例，验证[变参切片、空值、缓存和兼容入口](../../test/vm/custom-node.lua)及[补全与悬浮](../../test/feature/meta-editor.lua)。
- [x] 在六套运行时的[生成标准库](../../test/feature/stdlib.lua)验证 `select` 和两种 `unpack` 的[位置切片](../../openspec/specs/luacats-function-signatures/spec.md#requirement-标准库按位置截取返回值)，覆盖空区间、负下标、中间空值、打包后改写与关联收窄，复查[真实悬浮](../../test/feature/hover/stdlib.lua)。
- [x] 在[标准库模板](../../meta/template/string.lua)按 Lua 模式串推断迭代、匹配、查找和替换回调，验证六种运行时、动态回退、纯文本查找和多返回值判空。已[盘点其余标准库的元编程机会](v4-stdlib-metaprogramming.md)。
- [x] 在模式扫描中识别[纯数字捕获](../../openspec/specs/luacats-function-signatures/spec.md#scenario-非空十进制数字捕获)。验证六种运行时、跨捕获判空、字符串方法、数字转换、格式化参数和 DM44 的两处上限读取。
- [x] 通过[受限的字面量计算](v4-stdlib-metaprogramming.md#文本进制转换与调试库)推断文本长度、字节与码点元组、非法编码位置和小整数转换。核对命名泛型返回槽、六种运行时的重载及悬浮。
- [x] 完善 `debug.getlocal`、`debug.traceback` 和 `math.type` 的重载，验证栈帧、函数、可选线程、非文本消息和[数字守卫](../../test/vm/narrowing.lua)。
- [x] 在[调试库模板](../../meta/template/debug.lua)落实[栈帧查询和字段规则](../../openspec/specs/luacats-function-signatures/spec.md#requirement-调试信息查询按栈层级区分可空结果)。核对六种运行时、版本切换、补全、跳转及判空后的字段读取，已[复查 LuaLS 与 DM44 固定副本](diagnostic-history.md#2026-12-19-调试信息的字段和栈帧判空)。
- [x] [格式化标签的实参检查](../../openspec/specs/luacats-function-signatures/spec.md#requirement-按格式化标签检查实参转换)覆盖六种运行时、方法和别名、自定义标签、转义、动态格式、联合、变参和尾调用。用[格式化回归](../../test/feature/meta-format.lua)区分未完成和明确为空的返回位置。
- [x] 落实 [`string.pack` 的运行时兼容检查](../../openspec/specs/luacats-function-signatures/spec.md#requirement-二进制打包检查遵循目标-lua-的转换规则)。覆盖 Lua 5.3 至 5.5 的合法转换、缺参与多余实参、整数范围、定长字符串补齐、内嵌零字节、对齐选项和动态格式回退。
- [x] 由服务端提供[文件完整返回值查询](../../openspec/specs/luacats-named-type-merging/spec.md#scenario-文件加载器复用完整返回值查询)，供 `dofile`、`loadfile` 和自定义加载器复用。验证加载失败时的关联判空、中间空值、无返回与未知返回的区别、仅修改第二项后的失效、循环依赖、工作区隔离和旧首值接口兼容。
- [x] 在 [I/O 模板](../../meta/template/io.lua)落实[读取结果与错误分支](../../openspec/specs/luacats-function-signatures/spec.md#requirement-文件读取保留格式结果和底层错误分支)。核对六种运行时的格式和迭代器差异，更新整文件读取的非空预期，覆盖部分读取、错误码与第三个数字重叠、关联判空及迭代器关闭值。复查 LuaLS 和 DM44 中直接使用整文件读取结果的调用。

- [x] 按[基础表类型与泛型索引表的分工](../../openspec/specs/luacats-named-type-merging/spec.md#scenario-基础表类型与泛型索引表分别解析)，在 [tools.lua](../../meta/template/tools.lua) 声明只接受两个必填参数的 `table<K, V>`。保留内核裸 `table`。对照关闭运行时库、类型实参数量、索引读写、类相容、泛型反推、迭代器、悬浮及声明跳转，比较迁移前后的求值耗时和内存。
- [x] 确认[工具类型的公开名称](./v4-design.md#工具类型的公开名称)。保留字段回退的名称 `WithFallback`，通过 `Lua.` 前缀与用户的短名称区分。差集沿用减号。
- [x] 将 [basic](../../meta/template/basic.lua)、[debug](../../meta/template/debug.lua) 和 [builtin](../../meta/template/builtin.lua) 模板中的工具类型及引用迁为 `Lua.WithFallback`、`Lua.RawMember`、`Lua.Constructor`。核对普通注解、重载、补全、悬浮、定义跳转和[构造签名](../../test/feature/constructor.lua)，覆盖项目自定义短名与同名二级类型的隔离。
- [x] 提供全局工具类型 `Partial`、`Required`、`Readonly`、`Pick`、`Omit`。复用 [Partial 的元编程测试](../../test/vm/type-value.lua#L321)，逐项核对字段类型、定义来源和输入类型保持不变。

- [x] [标准库生成器](../../script/scope/meta-builder.lua)按生效语言生成目录、正文、行尾说明与链接。原先目录名中的 `auto` 改为 `zh-cn` 或 `en-us`。中英文自动选择、显式语言、模式隔离和 LuaJIT 缓冲区文档见[配置测试](../../test/config/init.lua)。
- [x] 确认[基础类型与标准库声明的分工](./v4-design.md#基础类型与标准库声明)。VM 直接提供基础类型与类型关系，meta 继续提供扩展成员和普通函数签名。
- [x] 清理 [builtin 模板](../../meta/template/builtin.lua)中重复的基础类型声明。逐项核对 [VM 类型表](../../script/vm/value.lua)、布尔字面量、泛型表索引及 [debug 库](../../meta/template/debug.lua)使用的 `lightuserdata`，迁移后验证无 meta 的补全、注解和相容性检查，以及加载与撤回扩展时的成员和定义位置。
- [x] 确认[标准库专属类型](./v4-design.md#标准库专属类型的公开名称)统一使用 `Lua.` 前缀，基础类型、通用全局工具类型及运行时名称保持不变。
- [ ] 若 V3 标准库旧类型名的迁移反馈增多，再评估是否提供兼容别名。当前按[类型对照表](../../doc/migration.md#标准库类型对照)迁移。
- [x] 直接在变量或字段上使用 `Lua.Module<T>` 时，按[注解文件位置](../../openspec/specs/ast-snapshot/spec.md#scenario-直接在注解中查询模块返回值)解析模块。已核对[同名模块、更新和跳转](../../test/feature/definition/init.lua)及[声明迁移](v4-meta-audit.md#模块返回值复测)。
- [x] 按库迁移 [meta 模板](../../meta/template)中的库表类型、专属类和别名，核对旧名称的使用与兼容性。检查 `Lua.StringLib` 的两种访问路径、[项目扩展与撤回](../../test/project/type-visibility.lua#L132)、库禁用，以及 `Lua.ModName` 和 `Lua.Module<T>` 的编辑器查询、签名与返回值。
- [x] 按公开名称合并为[全局工具](../../meta/template/tools.lua)和[`Lua.` 前缀工具](../../meta/template/tools-lua.lua)两个文件。检查禁用标准库时的声明归属、跳转位置及 CodeLens。
- [x] 将基础库、调试库、文件读写和 UTF-8 的元编程移入[`Lua.` 工具模板](../../meta/template/tools-lua.lua)。验证禁用全部运行时库仍能求值，版本切换更新字段和跳转。
- [x] 别名上下文统一为 `lua`，不再注入 `c`。同步运行时、编辑提示和中英文示例，覆盖同名共享函数。
- [x] 别名求值段直接引用类型参数。保留 `lua.args` 按名称及序号访问，迁移两份内置工具模板，验证默认参数、名称冲突、局部遮蔽和生成文件中的补全、悬浮与跳转。
- [x] 将[字符串工具](../../meta/template/tools-lua.lua#L135)移出 `string` 库。在 Lua 5.1 禁用所有运行时库后验证解包类型、工具声明来源与同名文件信任边界。
- [x] 确认[公共工具类型独立加载](./v4-design.md#工具类型的公开名称)，与 `Lua.runtime.builtin` 的库开关无关。
- [x] 从 [basic](../../meta/template/basic.lua)、[builtin](../../meta/template/builtin.lua) 和 [package](../../meta/template/package.lua) 中拆出公共工具类型。核对声明来源、内置元编程的信任边界、工作区配置刷新和[禁用库后的交互及推断](../../openspec/specs/configuration-inheritance/spec.md#scenario-禁用模块库后自定义加载函数仍可使用模块工具类型)。单独核对旧 `builtin` 配置项和同文件内 `missing-local-export-doc` 的兼容性。
- [x] 确认[基础类型的成员回退不传递类型身份](../../openspec/specs/snapshot-builtin-types/spec.md#requirement-基础类型的成员回退不传递类型身份)。
- [x] 将字符串对库表成员的访问接入通用字段回退。验证字符串与库表分别扩展、覆盖和撤回时的读取、补全及跳转，拒绝把字符串当作 `Lua.StringLib` 传参或赋值。回归普通类继承基础类型及 `integer` 与 `number` 的相容性。
- [x] 完成[标准库跨版本实测](./v4-stdlib-2026-12-16.md)。核对六个运行时的成员、调用结果和 GC 兼容选项，在隔离进程验证重载模板与候选选择。正式模板仍待接入。
- [x] 落实[标准库成员的版本提示](./v4-design.md#标准库成员的版本提示)。[六版测试](../../test/feature/stdlib.lua)核对默认补全，[引用测试](../../test/feature/diagnostic/version.lua)区分显式禁用、别名、同名声明及共享文件的工作区。未提供改写工作区版本的快速修复。
- [x] 标准库版本不符使用 `version-mismatch`。验证新旧版本的回退、存在性判断、受保护的调用和分支外的直接调用，保留对未知名称及第三方库的检查。
- [x] 支持[第三方库版本](./v4-design.md#第三方库版本)。工作区通过 `Lua.runtime.libraryVersions` 选定版本，检查数值比较、未配置的库、同名声明、跨文件方法、配置切换、撤销注解和两种配置产物。
- [x] 实现[调用重载的字面量优先级](./v4-design.md#调用重载的字面量优先级)，核对合法兜底、错误恢复、参数数量和类型诊断、签名帮助、枚举补全及真实标准库的 `select` 变参计数。
- [x] 将[模式切换签名](./v4-design.md#垃圾收集模式切换签名)接入[正式模板](../../meta/template/basic.lua)。已复测 5.4 可选调参、5.5 单参数模式、独立调参、模式返回值、缺参与多余实参。
- [x] 按库复用共同声明，生成时区分成员可用性和签名，参数包和重载描述保护调用，元编程处理解包格式。完成[六版成员与函数补测](./v4-stdlib-2026-12-16.md#正式接入与补测)及 LuaJIT 独立模块的解析回归。

### 翻译资源

- [x] 恢复六种资源语言，覆盖语言服务、标准库、配置生成、CLI 常用提示与扩展界面，检查语言别名和英文回退。
- [x] [补译流程](../../.github/workflows/locale.yml)通过隔离仓库回放，支持母语 PR 预览、合并后补译、人工修订保护和独立补译 PR。
- [x] 已开启 LuaLS 组织和服务端仓库的 Actions 创建及批准 PR 权限，保留默认令牌只读。逐一回读现有 14 个仓库，仅服务端开启。补译 PR 通过校验后自动压缩合并，不提交批准意见。
- [ ] 在主分支部署后用真实翻译 PR 验证默认令牌的创建、更新与压缩合并流程。新建仓库时复查是否继承组织开关。

现有翻译语法糖由 [`script/luals.lua`](../../script/luals.lua) 注册字符串的 `__bnot` 元方法。对字符串使用一元 `~` 会调用 [`ls.locale.get`](../../script/tools/locale.lua)，依次查询当前语言、英文及原文。[meta 生成器](../../script/scope/meta-builder.lua)的 `DES` 和 `DESTAIL` 通过同一个查询接口显式指定生成器创建时选定的语言。

- [x] [扁平翻译表](../../script/tools/locale.lua)与[整理工具](../../tools/locale.lua)支持完整字符串键、英文回退、旧格式导入和多行模板往返。[语言测试](../../test/tools/locale.lua)与中文客户端 stdio 测试通过。
- [x] [语言测试](../../test/tools/locale.lua)直接检查所有已注册语法诊断的中英文完整键、Lua 5.1 至 5.5 和 LuaJIT 的网页与编辑器文档链接模板，以及翻译中具名参数重排。

### 主动打开被忽略文件与独立文件展示

- [x] 确认[独立文件的配置与归属](./v4-design.md#主动打开被忽略文件)。被忽略文件继承工作区对该路径的有效设置，语义按文件隔离，所有单文件 Scope 统一归入“独立文件”分类。
- [x] 验证被忽略文件沿用工作区版本、非标准语法、标准库开关和路径诊断规则，公共工具可用，项目源码、`library` 和 `shared` 的声明不可见。
- [x] 核对 [VS Code 状态栏报告](../../script/language-server/status.lua#L9)中混合打开被忽略文件、未挂载文件和工作区外文件时只有一个“独立文件”分类。逐个关闭或变更文件归属，确认普通工作区列表不受影响，最后一个独立文件离开后分类消失。
- [x] 按[单文件隔离方案](./v4-design.md#主动打开被忽略文件)，同时打开同一忽略目录中的两个文件，各自声明不同的全局变量和类型。核对各自的悬浮、补全和跳转可用，项目和另一文件都看不到这些声明。编辑其中一个文件再复查，关闭它后核对独立 Scope 已释放，另一文件仍可查询。
- [x] 区分文件归属与[忽略文件的诊断设置](../../test/feature/diagnostic-vm.lua#L349)。核对打开期间[忽略规则变化](../../test/lsp/stdio-restoration.mjs#L530)时的归属和声明撤回，避免旧快照重新进入项目。

### 诊断取舍备忘

- [x] 已恢复 `do` 和 `then` 混用时的定向语法提示。`while`、两类 `for`、`if`、`elseif` 均保留块体和后续语句，错误范围只覆盖错写的关键字。见[语法快照测试](../../test/parser/snapshot-grammar.lua)。
- [x] [移除 `redundant-return`](../../openspec/specs/diagnostic-configuration/spec.md#requirement-移除冗余空返回提示并标明失效的抑制注解)。旧配置继续接受该名称，抑制注解通过 `unknown-diag-code` 提示该诊断已移除，诊断补全及生成的配置不再推荐它。保留必需返回值、额外返回值和隐式返回检查。

### 诊断前缀与 glob 配置

- [x] 确认[按用途命名并使用 glob 批量配置](../../openspec/specs/diagnostic-configuration/spec.md#requirement-语义诊断按-id-前缀和-glob-批量配置)。移除独立分组机制，旧组配置通过兼容层读取。
- [x] 盘点[内置诊断与原有组成员](../../script/feature/diagnostic/define.lua)，整理分类前缀、逐项改名和兼容映射。迁移元编程诊断与内置模板，核对不声明 `group` 的自定义诊断、按前缀和后缀匹配以及热更新。
- [x] 确认[诊断映射先按配置来源、同层再按匹配精度选择](../../openspec/specs/diagnostic-configuration/spec.md#requirement-目录间的诊断映射按诊断-id-继承)。高优先级层的 glob 可覆盖低优先级层的精确 ID。
- [x] 确认[同层 glob 的取舍](../../openspec/specs/diagnostic-configuration/spec.md#scenario-同层等精度-glob-使用固定顺序)。保留对象形式，非通配符字符多的优先，数量相同时按固定顺序选择。
- [x] 在 `severity` 和 `neededFileStatus` 支持 glob，分别验证子目录和外层项目路径规则的批量覆盖、同层精确 ID 优先、重叠模式交换键顺序后结果一致、`null` 重置及移除覆盖后恢复继承。迁移 `groupSeverity`、`groupFileStatus` 的旧输入并核对 `Fallback` 和 `!`。同步设置补全、生成器、配置文档和变更说明。

- [x] 确认编译期错误的 `syntax-` 前缀和[按 ID 批量抑制的规则](../../openspec/specs/diagnostic-configuration/spec.md#requirement-配置和抑制注解按诊断-id-匹配-glob)。显式 `*` 包含编译期错误，无参数禁用保留编译期错误。
- [x] [按来源区分语法诊断级别](../../openspec/specs/diagnostic-configuration/spec.md#requirement-按来源区分语法诊断级别)。核对注解内嵌表达式、快速诊断与完整诊断、换行指令和 `@cast` 匿名表类型。
- [x] 更新[解析错误码转换](../../script/feature/diagnostic/providers/syntax.lua)和[绑定错误](../../script/feature/diagnostic/providers/binding.lua)，同步校验、补全、快速修复、LSP 和 CLI 对外名称。语法错误码无需兼容旧名。
- [x] 在[配置禁用列表](../../script/feature/diagnostic/init.lua#L110)与[源码抑制注解](../../script/parser/cats.lua#L621)支持 glob。核对普通诊断历史 ID 与当前 ID 的匹配，以及[单行、下一行和区间抑制](../../script/feature/diagnostic/disable.lua#L16)与精确 ID 混用时的恢复行为。覆盖 `unused-*`、`syntax-*` 和 `*`。

## 类与普通表的相容性

- [x] [局部类作为共享字段默认值](../../openspec/specs/ast-snapshot/spec.md#scenario-全局类的嵌套成员)保留跨文件追加字段，覆盖已有值、重绑、不同路径和撤回。
- [x] [调用表达式的成员补全](../../openspec/specs/snapshot-hover/spec.md#scenario-调用表达式的成员补全)按首个返回值取成员，排除签名内部字段。
- [x] [共享表补默认值后的跨文件成员](../../openspec/specs/ast-snapshot/spec.md#scenario-全局类的嵌套成员)保留显式类声明，允许在已有普通记录上继续补写子字段。覆盖方法签名、可选字段、路径隔离和冲突撤回。
- [x] [固定路径字段的默认值初始化](../../openspec/specs/vm-field-lookup/spec.md#requirement-固定路径字段的默认值初始化)扩展到多层字段。覆盖等价下标、不同根、不同中间键、拼写错误和动态键，复查 DM44 服务端。
- [x] [函数读取稍后定义的共享全局表方法](../../openspec/specs/ast-snapshot/spec.md#scenario-函数读取稍后定义的共享全局表方法)恢复签名和参数检查，覆盖点号、冒号、跨文件冲突撤回、遮蔽及顶层提前读取。
- [x] [嵌套闭包引用稍后定义的模块方法](../../openspec/specs/vm-field-lookup/spec.md#scenario-嵌套闭包引用稍后定义的模块方法)按所属方法的最早调用或传出位置判断。覆盖多层闭包、签名检查、同名遮蔽和提前调用，复查 DM44 服务端。
- [x] [同步内联回调读取已判空的捕获变量](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#scenario-同步内联回调读取已判空的捕获变量)核对所有重赋值。覆盖多写入者、可空工厂、清空、延迟执行和嵌套闭包，复查 DM44 服务端。
- [x] [闭包写入外层变量后的字段判空](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#scenario-闭包写入外层变量后的字段判空)按当前函数的读写和调用顺序生效。覆盖短路、提前返回、重绑、字段写入和嵌套闭包，复查 DM44 服务端。
- [x] [隐式方法接收者](../../openspec/specs/vm-field-lookup/spec.md#scenario-局部变量上定义冒号方法)采用定义处类型。覆盖外层延迟初始化、重绑、闭包、显式注解和方法内单独改写参数，复查 DM44 服务端。
- [x] [动态键写入的接收者来源](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#scenario-动态键写入另一张表)同时覆盖判空和赋值。验证无关表、已知别名、分支、子表、循环与追踪上限，并对照 [DM44 服务端诊断和内存](../skills/luals-server-dev/references/facts/narrowing.md#动态下标写入与局部接收者来源2026-12-25)。
- [x] [多继承字段](../../test/vm/class-order.lua)优先采用派生类声明。已核对字段类型、定义、补全、传参、撤回与 DM44 的诊断开销。

- [x] [局部表分步构造](../../test/feature/diagnostic/class-return.lua)覆盖首次登记、重复登记、显式 `shape`、固定数字键、覆盖写入、闭包、别名、重新赋值和泛型冲突。结合[容器写入](../../test/feature/diagnostic/closed-table.lua)核对宽限范围。
- [x] [分支内整表传参](../../openspec/specs/class-fields/spec.md#scenario-两个分支补齐不同的实参字段)按实参读点收集字段，核对写入前、互斥分支、括号实参及合流后的悬浮与参数检查。

- [x] 验证[短路表达式保留左侧唯一的派生类](../../openspec/specs/class-fields/spec.md#scenario-短路表达式保留左侧唯一的派生类)。核对暂存后的类型、同级类检查、字面量和显式常量、多个候选类及不同短路运算符。
- [x] 验证[字符串字面量构造派生类](../../openspec/specs/class-fields/spec.md#scenario-字符串字面量构造字符串派生类)。覆盖显式常量、空字符串兜底、整数和字符串重载，以及普通变量、拼接、同级类反例。
- [x] [整数字面量构造派生类](../../openspec/specs/class-fields/spec.md#scenario-整数字面量直接构造整数派生类)与[表构造式的错误定位](../../openspec/specs/diagnostic-configuration/spec.md#requirement-表构造式的类型不匹配定位到字段值)已覆盖重载筛选、赋值、传参和返回值。另行验证[显式局部常量](../../openspec/specs/class-fields/spec.md#scenario-显式局部常量保留整数字面量的构造能力)的直接初值和闭包读取，对照普通整数变量、计算结果、同级类和多个候选指向不同字段的情况。已验证[短路表达式中的整数兜底](../../openspec/specs/class-fields/spec.md#scenario-整数派生类接受短路表达式中的整数兜底)，包括左侧恒真且两侧值相同的反例。
- [x] [跨文件终止调用](../../test/vm/narrowing.lua)可排除同组失败返回。[悬浮与签名帮助](../../test/feature/hover.lua)保留每组候选，单值分支省略展开标记；[函数体检查](../../test/feature/diagnostic-vm.lua)按位置处理。
- [x] [标准库定义悬浮](../../test/lsp/stdio-completion.mjs)已覆盖从调用点跳转到工作区外生成的声明文件，沿用工作区的悬浮配置。
- [x] [元素类型为 never 时没有数组写入](../../openspec/specs/luacats-function-signatures/spec.md#scenario-元素类型为-never-时没有数组写入)。核对空来源、真实写入、同一调用的其他字段、后续泛型和迭代器，以及只读诊断。
- [x] [初始非空的局部数组](../../openspec/specs/luacats-function-signatures/spec.md#requirement-初始非空的局部数组合并可达写入)支持直接追加和签名写入。核对写入前后下标、分支、清空、闭包、迭代、返回类型检查和增量撤回。
- [x] [追加数组删除元素](../../openspec/specs/luacats-function-signatures/spec.md#scenario-删除元素保留追加推断)保留元素类型，核对循环下标、固定下标、签名追加、参数错误定位和删除后的非空性。
- [x] [普通表与类的赋值相容性](../../openspec/specs/class-fields/spec.md#requirement-类与普通表按目标类型检查相容性)默认按字段检查。验证 `Lua.type.strictClassCheck`、分步填充、协议目标、无关类、原生对象和严格子类型。
- [x] [工厂返回与数字下标](../../test/feature/diagnostic/class-return.lua)验证普通表和 `shape` 来源的返回宽限、嵌套字段与无关类的限制、泛型继承、联合、多返回值、局部表和元表回退。固定数字下标检查必填、可选、类型冲突和错误位置。
- [x] [相容性测试](../../test/vm/type-compatibility.lua#L627)已区分普通表传给 `shape` 和非 `shape` 目标、同级派生类以及子类收紧写入权限。[构造检查](../../test/feature/diagnostic-vm.lua#L9227)覆盖嵌套新表、已有表和透传。
- [ ] 用字段完全相同的 `Player`、`Item` 和 `shape` 类 `HasId` 交换方向。按[目标类型](./v4-design.md#类与普通表的相容性)核对赋值、传参和返回值，包括同类、直接和间接继承、无关类以及子类收紧写入权限。
- [ ] 对照普通表和 `shape` 类作为来源或目标的结果。验证已有普通表即使字段齐全也不能传给非 `shape` 类。目标按字段检查时，覆盖满足要求、缺少必填字段、字段类型错误和显式读写方向不相容。核对移除目标的 `shape` 后结果及时更新。
- [ ] 对照[已有表](../../test/vm/type-compatibility.lua#L316)和[构造宽限](../../openspec/specs/class-fields/spec.md#requirement-构造类实例时允许暂缺字段)补齐空表、部分字段、全部字段和无同名字段的组合，验证其他位置不会复用构造宽限。

### 普通表显式限制额外写入

- [ ] 按[显式限制额外写入](./v4-design.md#普通表显式限制额外写入)验证普通记录的 `never` 兜底索引。对照添加与撤销索引签名前后的诊断，覆盖可选字段首次赋值、具名字段写错类型、额外键的点号与固定字符串下标写入，回归普通开放表和 `exact` 类。
- [ ] 对照[整表相容性](../../openspec/specs/class-fields/spec.md#scenario-传入已经包含额外字段的表)测试直接构造、局部变量和跨文件传递。已有额外字段时，分别核对赋值、传参和返回值诊断。移除额外字段或撤销目标的兜底索引后，验证三处诊断均撤回。
- [ ] 验证[开放形参转发](../../openspec/specs/class-fields/spec.md#scenario-来源的额外字段是否存在尚不确定)。来源仅声明目标要求的整数字段 `timeout` 时，赋值、传参和返回均通过。分别给来源增加明确的 `debug` 字段、把 `timeout` 改为字符串，核对两种不相容情形及还原后的诊断撤回。
- [ ] 单独核对动态键、写入 `nil` 和缺失字段读取的边界，见[原始备忘](./design-notes.md#已知未决)。

### 基础类型沿继承链传递

- [x] [类型守卫](../../test/vm/type-guard.lua)和[构造检查](../../test/feature/diagnostic/class-return.lua)覆盖默认表类、显式继承表、原生类及其子类。[标准库](../../test/feature/stdlib.lua)覆盖六个运行时的文件句柄和 LuaJIT 的原生对象。
- [x] [类型相容测试](../../test/vm/type-compatibility.lua#L627)已验证 `PlayerId` 向 `EntityId`、`integer`、`number` 的单向相容，拒绝表和同级 ID 互传。跨文件更换、撤销和恢复中间父类时会更新基础类型，覆盖数字运算和字符串父类。
- [x] [派生类型收窄](../../test/vm/narrowing.lua#L2294)验证从联合中排除字符串后保留 `PlayerId` 的类身份。
- [ ] 对照[直接继承和多层继承](./v4-design.md#基础类型沿继承链传递)，核对普通整数与同级 ID 误传的诊断、整数别名互传、字符串派生类的操作数检查和收窄后的悬浮。

### 泛型实参与类身份

- [x] [类型参数比较](../../test/vm/type-compatibility.lua#L627)覆盖未用于字段的标记、`shape` 对照、固定实参、间接转发、递归成员和嵌套实参。
- [ ] 分别在赋值、传参和返回值位置交替使用两个标记的句柄，核对[不同实参](./v4-design.md#泛型实参与类身份)的双向诊断和相同实参通过。更改 `shape` 的实际字段要求后再核对结果。
- [ ] 在同一 VM 内更换[泛型父类映射](../../script/vm/generic.lua)，交换不同实例化结果的查询顺序，核对递归比较的缓存与重新加载一致。
- [x] [代入实参后的成员比较](./v4-design.md#泛型实参与类身份)已用 [canCast 双向断言](../../test/vm/type-compatibility.lua#L632)验证读取器接受派生类结果，写入器接受更宽的输入类型，反向均不相容。覆盖函数形参及返回值中的类型参数。
- [ ] 按[读写方向规格](../../openspec/specs/class-fields/spec.md#L50)补齐读取器和写入器的正反向传参。检查调用处的类型不匹配诊断及位置，不要求用户标注方向。
- [x] [方向检查对照测量](#对照测量)已记录继承、嵌套与递归泛型的首次和重复比较成本。按声明和实参复用递归比较结果，保留方向检查，无需放宽为双向传递。

## 类名字符串与类实例

- [x] 已移除[同名字符串的相容特例](./v4-design.md#类名字符串与类实例)。[空类用例](../../test/feature/diagnostic-vm.lua#L5008)在字符串实参处断言 `param-type-mismatch`。
- [ ] 直接对照 `canCast` 和 `isSubtype`，覆盖非空类、局部变量读出的同名字符串、赋值和返回值检查。
- [ ] 验证传入实际的类实例、向显式接受字符串的联合类型传入类名字符串时均不误报。回归反引号泛型和[类工厂](../../test/vm/class-factory.lua#L9)。验证按名称推断的返回类型与工厂登记的类名保持不变。

## 类工厂返回的原型与实例

- [x] [按类型参数登记类和父类](../../openspec/specs/luacats-named-type-merging/spec.md#scenario-按类型参数登记类和父类)。覆盖独立调用、跨文件函数别名、同名父类合并、类型可见性、继承成员补全与跳转，以及签名变化后的撤回。
- [x] [完整构造参数由指定方法提供](../../openspec/specs/ast-snapshot/spec.md#scenario-继承回调不扩展指定方法的构造参数)。登记父类不追加构造参数。
- [x] [提取形参元组](../../openspec/specs/metaprogram/spec.md#scenario-提取形参并在另一个签名中展开)，包含隐式接收者。通过[元组切片](../../openspec/specs/metaprogram/spec.md#scenario-截取元组并保留形参信息)从第二项起向继承回调单向传递形参类型。覆盖接收者、可选参数、变参、重载、同一类声明中的递归依赖和编辑后的重新推断。

- [x] [工厂默认父类](../../test/vm/class-factory.lua)覆盖同名声明合并、显式优先、局部遮蔽及撤回。[编辑器测试](../../test/feature/class-factory.lua)核对受保护字段、补全和导航，[构造签名](../../test/vm/callable-instance.lua)分别核对有无初始化方法的类。

- [x] [原型与实例的类型比较](../../test/vm/class-factory.lua)覆盖双向赋值、交换联合分支、派生类接收者和同名类的跨文件导出。点号和冒号调用使用同一套[回调推断](../../test/vm/function-context.lua)。
- [x] [类工厂](../../test/vm/class-factory.lua#L65)已断言原型标记和实例字段隔离，覆盖工厂别名、显式同名类、局部类及撤回。[跨文件实例](../../test/feature/class-factory.lua)覆盖通过模块转发工厂后的字段悬浮、补全和来源。
- [ ] 按[原型与实例的区别](./v4-design.md#类工厂返回的原型与实例)对照首个返回槽、其余返回槽、未标记的普通函数及单独的 `@class`。
- [ ] 扩展[类工厂交互测试](../../test/feature/class-factory.lua#L1)。原型和实例均可访问原型方法和默认值，只有实例可见隐式 `self` 写入的字段和实例 getter 属性。覆盖读取、悬浮、补全、定义和未定义字段诊断。验证局部别名和跨文件导出不丢失原型身份。
- [ ] 在同一查询中对照同名原型与实例，交换查询顺序，覆盖联合去重、泛型传递和递归比较。把字段从实例移到原型再撤销，核对增量结果与重新加载一致。
- [ ] 在相同工程和请求序列下，对比改动前后的首次与重复字段查询、成员补全耗时和内存占用。分别覆盖普通类、类工厂和有继承的类，核对是否重复遍历写入或复制整套成员。

备忘见[普通函数返回原型](./v4-design.md#普通函数返回原型的备忘)。复核 DM44 的工厂传参后，暂不引入 `Prototype<T>`。保留既有原型与实例的区分，`class.get` 等查询函数沿用现有注解。

## 按命名约定补充成员可见性

- [x] 确认在性能开销可接受时保留[按名称判断可见性](./v4-design.md#按命名约定补充成员可见性)的四个配置项。
- [x] [命名规则性能复核](./v4-config-usage.md#性能与内存复核)对照无配置、单前缀、多个 glob 和 Lua 模式下的登记、首次与重复补全、诊断及内存。
- [x] [成员权限回归](../../test/feature/diagnostic/member-names.lua)覆盖显式可见性优先、继承、字段读写、方法、多规则优先级和共享快照隔离。stdio 会话验证修改与撤销规则。

## 类字段的读写类型

- [x] [表构造式字段上的类型声明](../../test/vm/table-annotations.lua)覆盖原表、实例、跨文件读取和重新发布。[诊断用例](../../test/feature/diagnostic-vm.lua)覆盖初始化、写入、模块导出和函数字段。
- [x] [方向与继承](../../test/feature/diagnostic-vm.lua#L9187)已覆盖写字符串后读整数、错误写入、互补声明不判重、子类私有写入及只覆盖读取时保留父类写入。
- [ ] 按[分别声明读写类型](./v4-design.md#类字段的读写类型)增加允许整数和字符串两种写入的属性，核对立即读取和别名读取都得到整数，写入布尔值报错。检查右侧期望类型、补全与悬浮。
- [ ] 验证同一属性的读写声明交换顺序后结果一致，成员补全只列一次，[重复字段诊断](../../test/feature/diagnostic-vm.lua#L864)不会将互补声明判为冲突。保留普通同名字段的判重、[可见性组合](../../test/feature/diagnostic-vm.lua#L8776)和[以 `get` 为字段名](../../test/vm/evaluation.lua#L984)的既有行为。
- [ ] 对照 [Class 库](../../script/class.lua#L744)验证[读写分别继承](../../openspec/specs/class-fields/spec.md#requirement-类字段的读取和写入声明分别继承)。覆盖父类仅声明读取类型、子类补写，父类可读写、子类只覆盖读取，以及子类以普通字段同时覆盖两个方向。分别核对读取和赋值的类型、悬浮、补全与跳转来源。
- [ ] 让子类只覆盖写入并设为私有，验证外部可以读取继承的公开字段，赋值不能回退到父类的公开写入声明。检查类内合法写入和外部访问诊断。撤销子类写入声明后恢复父类写入，读取结果不变。
- [x] [只读字段](../../test/feature/diagnostic-vm.lua#L9256)允许构造式按声明类型初始化，错误类型会报告。点号后写、固定字符串下标写、构造函数和普通方法中首次写入均有不相容断言。
- [ ] 对照子类仅声明读取类型、显式只读和私有写入三种情况。核对父类公开写入声明是否仍可用、类内外赋值诊断及读取补全。验证 `readonly` 与 `protected` 组合时仍遵守读取权限，仅移除 `readonly` 后按子类的普通字段检查写入，移除整条子类声明后恢复父类的写入声明。

## 类的纯声明与字段存储

- [ ] 验证[类的纯声明](./v4-design.md#类的纯声明与字段存储)可包含必填的普通字段、只读字段和读写属性。检查仅有注解、类系统定义类但未在类表上初始化实例字段两种情况。两者均无需补写字段或访问器实现。
- [ ] 扩展[模块导出缺字段用例](../../test/feature/diagnostic-vm.lua#L68)。导出实例原表或其具名字段时，单独读取、单独写入和成对声明的属性均不要求同名存储。核对可读属性的类型不因缺键增加 `nil`，混合缺失时仅报告能证明缺失的必填普通字段和只读字段。

## 类字段的读写相容性

- [ ] 在赋值、传参和返回值检查中落实[显式属性的方向检查](./v4-design.md#类字段的读写相容性)。验证子类将普通字段改为只读后不能作为可写的父类传入，普通可写字段可以满足同类型的只读要求。覆盖缺少读取方向、缺少写入方向和由父类补齐另一方向。
- [x] 以两个 `shape` 类分别固定写入和读取类型，用 `integer` 与 `integer|string` 验证读取协变、写入逆变及反向不相容。只检查目标要求的方向。
- [ ] 回归双方都是普通字段的容器和泛型类，以及构造时缺字段与同名字段类型错误的诊断分工。进一步收紧普通字段规则前，先在实际项目中核对误报。

## 简单泛型与唯一使用位置

- [x] 验证[赋给字段的匿名函数](../../openspec/specs/luacats-function-signatures/spec.md#scenario-赋给字段的匿名函数沿用字段声明的参数)按位置推断形参。覆盖工厂返回值、可选字段、显式注解、歧义和跨文件撤回，并复查 ZL1 两处 `on_event` 悬浮。
- [x] 验证[挂到类字段后继续填充的局部表](./v4-design.md#挂到类字段后继续填充的局部表)。检查外部脚本写入、嵌套补全、局部读点、显式注解、重绑与撤回写入。
- [x] 验证[只读形参与空表传参](../../openspec/specs/luacats-function-signatures/spec.md#requirement-只读参数与局部空表的字段读取)。覆盖只读变参、重载、循环与分支、跨文件撤回、标准库和 utility 递归调用。
- [x] 验证只读形参的直接写入、别名、重绑定、方法、变参、重载及 `@writes`。默认隐藏只读和延迟属性，展开悬浮再显示。
- [x] 验证[模块闭包中的外部回调](./v4-design.md#模块闭包中的外部回调)。覆盖未注解的导出表、加载期读取、同名遮蔽、已知写入和外部通过 `require` 写入回调与读取缺失字段。
- [x] 将[接收者推测](./v4-design.md#推测类型与可空性)扩展到用户类。验证单方法唯一匹配、多方法消歧、继承、跨文件可见性、查询顺序和声明撤回，覆盖 32 个写入点的边界。验证悬浮、补全和参数提示，保留显式注解的检查。
- [x] 验证[可空对象的成员提示](../../openspec/specs/vm-field-lookup/spec.md#scenario-可空对象在判空前保留公开成员提示)。[回归](../../test/feature/speculative-nullable.lua)覆盖记录、继承、私有成员、判空、可选链、定义修改和诊断隔离，并验证推测键和容器的泛型候选传递。
- [x] 验证[直接调用回调](../../openspec/specs/luacats-function-signatures/spec.md#scenario-从回调的唯一直接调用推测类实参)与配置表联合的推测。[回归](../../test/feature/speculative-callback-call.lua)覆盖闭包、冒号方法、局部类、跨文件撤回、显式注解、冲突和诊断缓存隔离。
- [x] 验证[实例列表的函数写入](../../openspec/specs/dynamic-key-read/spec.md#scenario-从数组写入签名推测实例列表)。[回归](../../test/feature/instance-call-array.lua)覆盖标准库和自定义写入、重载换位、构造期与跨方法调用、非正整数下标、闭包、冲突和声明撤回。
- [x] 验证[分组列表推测](../../openspec/specs/dynamic-key-read/spec.md#scenario-从实例字典中的分组追加推测列表元素)。[回归](../../test/feature/instance-bucket.lua)覆盖直接追加、别名写回、双层遍历、排序回调、记录字段、跨文件跳转、改写和撤回。
- [x] 验证[遍历未定字段得到的键](../../openspec/specs/dynamic-key-read/spec.md#scenario-用遍历未定字段得到的键查表)。[用例](../../test/feature/speculative-index.lua)覆盖自定义和内置迭代器、判空、键类型约束、重绑、声明撤回与诊断隔离。

- [x] 验证[循环累加与拼接提示](../../openspec/specs/ast-snapshot/spec.md#scenario-局部循环的累加累乘和拼接提示)。[求值](../../test/vm/integer-counter.lua)覆盖整数证明、回边、操作数、类型冲突和覆盖写入。[功能](../../test/feature/integer-counter.lua)核对返回提示、派生运算及悬浮前后诊断一致。
- [x] 验证[未定下标的元素提示](../../openspec/specs/dynamic-key-read/spec.md#scenario-用未标注事件的字段查表)。[回归](../../test/feature/speculative-index.lua)覆盖数组、字典、稳定局部键、声明更新、跳转、补全、重命名边界和诊断隔离。
- [x] 验证[空表兜底的泛型提示](../../openspec/specs/luacats-function-signatures/spec.md#scenario-从带空表兜底的容器推测泛型实参)。[回归](../../test/feature/empty-default.lua)覆盖实参、回调、循环、键值、可空元素、修改撤回和两种诊断顺序。
- [x] 验证[实例数组推测](../../openspec/specs/dynamic-key-read/spec.md#scenario-从实例字段的末尾追加推测数组)。[回归](../../test/feature/instance-array.lua)覆盖构造期与其他方法的末尾追加、跨文件别名、混写、泛型遍历、偏移下标、声明优先和撤回。
- [x] 验证[按名称登记的实例推测](../../openspec/specs/luacats-function-signatures/spec.md#scenario-按名称登记的实例由字面量键和公开方法共同确认)。[回归](../../test/feature/speculative-registry.lua)覆盖工厂与继承、跨文件可见性、稳定局部变量、短路判空、冲突写入、导航、重命名和声明撤回。
- [x] 验证[链式调用推测](../../openspec/specs/luacats-function-signatures/spec.md#scenario-从紧随调用的方法推测首个返回值)。[回归](../../test/feature/speculative-chain.lua)覆盖同名竞争、撤回、泛型、空值与假值、返回槽隔离、导航和诊断。
- [x] 验证[回调形参推测](../../openspec/specs/luacats-function-signatures/spec.md#scenario-从回调用法与成员调用的实参位置推测形参)。[用例](../../test/feature/speculative-member.lua)覆盖表字段、表实参、返回回调、同名方法消歧、判型保护、显式签名、冲突和诊断隔离。
- [x] 验证[外层对象推测](../../openspec/specs/luacats-function-signatures/spec.md#scenario-从公开字段的方法调用推测外层对象)。[回归](../../test/feature/speculative-member.lua)覆盖字段与方法组合、私有成员、别名写入、独立读取、候选上限和跨文件声明变化。
- [x] 验证[实例字典的推测键值](../../openspec/specs/dynamic-key-read/spec.md#scenario-推测实例字典的键值对)和[容器悬浮](../../openspec/specs/snapshot-hover/spec.md#scenario-预览动态登记的实例字典)。[实例测试](../../test/feature/instance-index.lua)覆盖跨文件别名、联合键、部分记录、读点、泛型输入、成员跳转和回退，[标准库测试](../../test/feature/stdlib.lua)覆盖直接遍历和别名遍历。
- [x] 验证[局部变量的字段与方法组合](../../openspec/specs/luacats-function-signatures/spec.md#scenario-局部变量的公开字段与方法组合)。[用途回归](../../test/feature/speculative-member.lua)覆盖继承、同名冲突、保护、别名写入、显式标注与增量更新，[线程测试](../../test/vm/worker.lua)核对跨线程推测和压缩节点对。
- [x] 验证[稳定局部动态键的判空](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#requirement-同一稳定局部表和局部键的下标判空)。[回归](../../test/feature/dynamic-index-guard.lua)覆盖真值、只排除空值、缓存返回、合流、循环、遮蔽、闭包、调用顺序、写入失效和编辑撤回。
- [x] 验证[推测方法和字段参与条件判断](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#scenario-推测方法和推测字段参与分支判断)。[回归](../../test/feature/diagnostic/speculative.lua)覆盖重载筛选、相反分支、未知字段、标签冲突、独立守卫和真实错误。
- [x] 验证[稳定局部变量的接收者推测](../../openspec/specs/luacats-function-signatures/spec.md#scenario-稳定局部变量根据直接方法调用推测接收者)。覆盖迭代变量、多返回、闭包、同名遮蔽、重赋值、声明撤回、显式转换、分支收窄和字段写入，核对悬浮、补全、跳转和诊断。
- [x] 验证[模块加载结果推测](../../openspec/specs/ast-snapshot/spec.md#scenario-通过自定义函数取得模块的稳定局部变量)。覆盖导出修改、同名冲突、别名调用、子表动态写入、回调形参、序列展开和判假分支。
- [x] 验证[按字面量键调用工厂表](../../openspec/specs/ast-snapshot/spec.md#scenario-通过字面量键调用工厂表)。覆盖直调与缺值填充、局部表与类字段、不同键的独立结果、补全与定义跳转、显式声明、动态改写和跨文件撤回。
- [x] 验证[回调与实参用途的形参推测](../../openspec/specs/luacats-function-signatures/spec.md#scenario-从回调用法与成员调用的实参位置推测形参)，覆盖外层宽泛回调、显式类型、点号与冒号对齐、跨文件失效和冲突回退。
- [x] 验证[推测表的索引和序列展开](../../openspec/specs/luacats-function-signatures/spec.md#scenario-推测返回表的索引与解包)。[回归](../../test/feature/diagnostic/speculative.lua)覆盖分支返回、别名写入、调用隔离、泛型字段、切片及独立的实参错误。
- [x] 验证[实例字段的方法推测](../../openspec/specs/luacats-function-signatures/spec.md#scenario-按隐式接收者上的固定字段推测方法所属类)。覆盖宽泛初始化、未决调用、递归、闭包、遮蔽、判型、重写、继承覆盖、声明可见性和增删同名方法。
- [x] 验证[直接函数实参的形参注解](../../openspec/specs/luacats-function-signatures/spec.md#scenario-直接函数实参的独立形参注解)。覆盖未标注位置、显式 `any`、行内记录、变参、泛型、嵌套回调、返回检查和包装函数。
- [x] 实现并验证[推测类型与可空性](./v4-design.md#推测类型与可空性)。验证 `string?~` 等价于 `string | nil~`，区别于 `string~?` 和 `(string?)~`。覆盖闭包前置声明、跨方法实例字段的推测空值及悬浮展示，验证 `nil~` 单例复用、基础类型查询、与普通 `nil` 的双向合流、判空、真假分支和显式写入 `nil`。确保缓存与元编程能区分推测空值、确定空值和缺失结果。对照未注解接收者的方法参数提示、回调形参及连续调用结果的推测传播、同名方法和显式注解。核对查询顺序、推测撤回、普通类型查询耗时和内存。
- [x] 对照 3.2b 的旧预期，验证原样返回、交换顺序、重复返回同一形参和可证明的局部转发。覆盖独立调用、显式注解、重赋值、不同分支来源和正常退出时缺值。验证读取字段不会自动生成泛型约束。
- [x] [唯一读点](../../test/vm/function-context.lua#L43)已验证唯一直接调用、局部回调、增加第二处使用再撤销。展示签名不会改写通用签名。[函数声明悬浮](../../test/feature/hover.lua#L591)已展示具体参数和返回类型。
- [ ] 对照唯一直接调用、内联回调与局部回调，补齐显式 `any`、同名遮蔽、重绑、转存、多处使用、歧义和循环依赖。
- [ ] 按设计中的 `identity` 示例，验证函数名称在声明处和唯一读点的悬浮均展示具体的参数和返回类型，形参悬浮、字段补全及诊断使用一致的类型。增加第二处使用，检查声明处恢复通用签名、各调用处按各自实参展示。撤销第二处使用，交换查询顺序并与全新分析对照，确认未完成结果不会污染缓存。运行 VM、悬浮、补全、诊断定向测试与全量测试。

## 泛型函数体的返回值检查

- [x] 按[显式约束检查泛型返回值](../../openspec/specs/luacats-function-signatures/spec.md)。在[诊断测试](../../test/feature/diagnostic-vm.lua)验证闭包包装、表复制、违反约束的反例和调用点类型保留。
- [x] 复查 DM44 的缓存包装函数与对象回收函数。缓存包装和成功返回对象的四处警告已撤回，两个无约束泛型的空返回也不再报告。对象失效时显式返回 nil 的两条警告保留。

## 固定字段作为重载调用的检查对象

- [x] 通过[单实参重载调用检查固定字段](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#scenario-单实参重载调用检查固定字段)的 VM 和诊断回归。覆盖同一接收者短路、比较两侧互换、点号与固定下标、分支合流、未知调用、字段写入和闭包边界。

## 闭包写入与非空事实

- [x] 按[普通调用后保留捕获变量的非空性](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#scenario-普通调用后保留捕获变量的非空性)核对跨语句、同一表达式、循环和终止分支。覆盖普通调用、可见的重置函数、回调参数、可空工厂和布尔值改变。用 utility 的压缩键映射复核悬浮和诊断。

## 闭包继承局部转换

- [x] 按[闭包创建点规则](../../openspec/specs/ast-snapshot/spec.md#scenario-闭包继承创建点的局部转换和收窄)继承稳定局部的转换及收窄。覆盖嵌套闭包、分支、同名遮蔽、内层覆盖和创建后重绑。复核 DM44 `MercSystem.lua` 的两处闭包悬浮和判空诊断。

## 闭包引用前置声明的局部函数

- [x] 按[前置声明规则](../../openspec/specs/ast-snapshot/spec.md#scenario-闭包引用前置声明的局部函数)处理局部回调转存和提前注册。复查 DM44 原始 `serialization.lua` 的 13 个回调内读点和 3 个辅助函数内读点，16 条警告均不再出现，无需项目改序或补注解。对照提前调用、提前传出、迭代器立即调用、条件定义及显式清空，核对悬浮与诊断。

- [x] 实现[前置声明的执行顺序提示](../../openspec/specs/diagnostic-configuration/spec.md#requirement-提示闭包读取依赖的初始化顺序)。在 DM44 中打开 `serialization.lua` 验证 `decode` 的 16 个读点共用一条声明处 Hint。验证关闭文件、抑制提示、普通互相递归和可证明赋值顺序的对照，不改变读点类型。
- [x] 将规则推广到唯一赋值的非函数局部变量。用 DM44 的 `timer` 和 `unsubscribe` 核对悬浮及提示，保留实际赋值结果的可空性。
- [x] 接入[单行和文件级诊断快速修复](../../openspec/specs/diagnostic-configuration/spec.md#requirement-通过快速修复抑制诊断)，通过真实 LSP 请求验证编辑、同名去重、已有单行抑制、语法诊断和修改后的悬浮。

## 数组非空收窄与取队首

- [x] 实现[非空事实](../../openspec/specs/snapshot-local-nil-narrowing/spec.md)与[泛型数组首项返回值](../../openspec/specs/luacats-function-signatures/spec.md)。[数组回归](../../test/vm/nonempty-array.lua)覆盖局部、固定字段、循环、早退、合流、可空元素、连续移除、别名写入、同类型实参、元组与用户泛型函数。[诊断回归](../../test/feature/diagnostic-vm.lua)核对未判长也可传参，数组元素仍须相容。
- [x] 保留独立局部布尔标记的[非空事实](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#scenario-通过局部布尔标记判断数组非空)，用于连续数组首项与直接实参。[回归](../../test/vm/nonempty-array.lua)覆盖取走首项、重绑、别名改写、明确的可空元素和其他下标。[诊断测试](../../test/feature/diagnostic/nil-field.lua)覆盖合流与改写。
- [x] [复查 DM44](diagnostic-history.md#2026-12-18-dm44-非空数组与取队首)。10 处直接取队首中 7 处消除 24 条警告，另 3 处有调用、回调或等待，保留 6 条。两个编号分配器的 3 条间接警告一并消除。已对比全量诊断耗时与内存。

## 签名声明的字段写入

- [x] 改用显式类型描述字段和元素写入。迁移标准库的 `rawset`、`table.insert` 和测试夹具。[语法回归](../../test/parser/cats.lua)覆盖旧写法与缺失类型，[签名回归](../../test/vm/signature-writes.lua)覆盖联合键、可选字段、计算方法名、单参数填充和复合元素。
- [x] [跨闭包追加](../../test/feature/hover/flow.lua)覆盖直接追加、签名插入、多个写入者、空表重置和混合写入。[增量回归](../../test/vm/worker.lua)覆盖编辑后撤回与恢复。
- [x] [局部空表的元素推断](../../test/feature/hover/flow.lua)覆盖循环、分支、声明预览、混合写入与显式类型。[签名写入](../../test/vm/signature-writes.lua)覆盖插入值、重载换位、遮蔽与跨文件撤回。[非空性](../../test/vm/nonempty-array.lua)单独验证。
- [x] [对象身份与写入](../../test/vm/signature-writes.lua#L37)已覆盖忽略返回值、调用前建立的别名、固定字段、写入前的读点、另一个对象、调用后重绑、覆盖及单分支合流。
- [ ] 按[对象身份](./v4-design.md#签名声明的字段写入)对照直接赋值，核对原变量和别名在调用前后的字段类型、补全和悬浮。检查无关字段及结构相同的其他表。
- [ ] 分别在调用前后重绑别名或原变量，覆盖单分支调用、调用后再次覆盖字段以及多个形参指向同一张表的情况。按普通字段写入规则核对各读点，保留判空收窄不跨别名传播的回归。
- [ ] 先查别名再查原变量，交换查询顺序。跨文件添加、修改和撤销签名中的写入声明，确认复用缓存与全新分析一致，未完成的签名查询不能被当作已确认无写入。
- [ ] 与引入该能力前的版本对照，分别测量未使用写入注解的项目、少量初始化调用和同一张表反复传参并经别名读取的场景。分别增加无关调用和字段读取次数，检查重复签名求值、诊断耗时、连续编辑时的补全延迟及 GC 后 Lua 堆。若实测表明对象身份追踪成本无法控制，再退回仅更新直接传入的变量，同步调整规格和别名验收预期。

## 调用写入的跨文件全局声明

- [x] [跨文件写入](../../test/vm/signature-writes.lua#L98)已覆盖静态键、非键参数、函数内调用、别名增删、局部遮蔽、私有环境、定义与补全。无关的静态候选不会触发完整流图，见[冷启动对照](#冷启动时的前台请求)。
- [ ] 按[静态候选与按需验证](./v4-design.md#调用写入的跨文件全局声明)对照 [rawset](../../test/feature/definition/special.lua#L99) 和自定义函数。反序发布读写文件，分别先查读取方、写入方和全局补全，核对类型、定义、补全和 `undefined-global` 一致。
- [ ] 对照共享全局表的别名、局部遮蔽的 `_G`、重绑到私有表的 `_ENV`、同名普通函数和字符串位于非键实参的调用。验证未命中、尚未完成的验证及动态键不会贡献全局声明。修改或撤销写入签名、键名和写入文件，再恢复它们，核对缓存结果与全新分析一致。
- [ ] 分别增加无关字符串实参、同名候选和真实全局写入，对照启用跨文件候选前后的索引耗时、内存、候选验证次数、首次与重复全局补全延迟。若成本无法控制，评估退回文件内分析或对原始表操作单独处理，按最终采用的范围同步规格和回归预期。

## 元编程集成与调度

- [ ] 暂缓[自定义别名的泛型反推](v4-design.md#元编程别名反推备忘)。出现正向元编程难以表达的实际用例时再评估 `@infer`。

- [x] 确认[元编程 API 的兼容策略](./v4-design.md#元编程-api-的兼容策略)，V4 正式发布初期暂不承诺向后兼容。
- [ ] V4 上线并运行一段时间后，结合第三方库的使用反馈，复评开始提供大版本内兼容保证的时机，明确受保证的公开接口与实验性接口。

- [ ] 继续验证下列未勾选项目的完整条件。优先检查块内类型诊断、等待中的旧求值、真实调试器以及受限和受信任客户端渲染。未引入节点依赖图。

## 补全候选与输入响应

- [x] DM44 的 `y3.game:event` 空实参补全优先返回事件名和局部名。两个新进程首次协议往返均为 26 ms，Insiders 请求在左括号后得到 222 项，进入引号后得到 218 项。输入全局名前缀后可重新查询并取得详情。
- [x] 无参调用的左括号补全。光标位于调用的第一个实参位置时，若补全由输入左括号自动触发，且已确定该函数不接受任何实参，则返回空候选列表。单独验证手动补全、有可选参数或可变参数、存在能接收实参的重载及签名未确定的情形，避免误拦截。
  - 2026-12-31 修复前在隔离工作区回放 LSP。无参函数、显式无参签名及无额外实参的冒号方法，输入左括号与手动请求各得 67 项。已配对和缺少右括号均可复现。可选参数和有参重载仍能列出枚举。[触发测试](../../test/feature/completion-trigger.lua)和协议复测确认四处自动请求均降至 0 项，手动仍有 67 项。点号调用仍能填写接收者。
- [x] 循环头只缺 `do` 时，即使只输入了 `d`，也只提供 `do` 相关补全，排除 `debug`、`dofile` 和其他名称。先按泛型 `for` 的完整迭代表达式复现，并核对数值 `for` 和 `while`，仍能继续输入表达式的位置不误拦截。
  - 修复前在同一工作区中，两类 `for` 和 `while` 只缺 `do` 时输入 `d` 均返回 8 项，正在输入表达式也返回同样的候选。泛型循环输入完整 `do` 后，连续编辑和同步后查询都混入无关名称。[连续编辑测试](../../test/lsp/completion.lua)和真实 stdio 回放确认输入 `d` 与 `do` 均只剩一个默认候选。表达式内的名称仍可用。
- [x] 核对并恢复 V3 的 `do .. end` 关键字片段。对照 `3.19.4` 的 `script/core/completion/keyword.lua` 和 `test/completion/common.lua`，覆盖只输入 `d`、已输入 `do`、块缩进、已有 `end` 及 `Lua.completion.keywordSnippet` 的三种模式。
  - 已确认 V3 覆盖完整关键字和循环头的前缀。V4 原先只处理 `then` 和 `function` 的完整拼写。[关键字提供器](../../script/feature/completion/keyword.lua)已恢复独立块和循环头的片段。[片段测试](../../test/feature/completion-vm.lua)覆盖嵌套缩进和已有的 `end`。
- [ ] 在 Insiders 复查按键到候选实际可见的延迟，分别测左括号、引号和自动配对，区分客户端触发、服务端排队和绘制。`GameAPI` 无前缀补全约 6259 项，协议往返中位数仍为 137～144 ms，保留为大列表场景。
- [x] 验证长补全能在让出点处理客户端取消。DM44 实际 stdio 请求交错发送全局补全、悬浮和定义，未取消时分别响应，按 ID 取消时只中断对应补全。`test/lsp/completion.lua` 回归连续编辑及跨文件更新时的过期结果过滤。

## 元编程环境与作用域

- [ ] 落实[按源文件解析](./v4-design.md#元编程按源文件解析)。对照普通 Lua 文件与独立 meta 文件，优先直接解析原文。验证同一文件的多个块在元编程 Scope 内只发布一份 AST，普通项目 AST 仍独立。同文件前向引用私有函数，两个块使用同名局部变量，检查定义分别指向原文中的块头和各自声明。
- [ ] 在第一个块引入再修复语法错误，保持长注释边界完整。核对错误范围、旧贡献撤回与恢复、相邻块的诊断及注册。再在块前插入普通代码，核对悬浮、跳转和诊断位置随之移动。

- [x] [块内编辑](../../test/feature/meta-editor.lua)已验证局部变量与项目名字隔离、参数标签、共享函数和常量跳转，以及不同事件的成员提示。
- [x] [跨块类型检查](./v4-semantics-2026-12-15.md#3-元编程块内的类型检查)的共享签名、同文件类型声明、实参和多返回值、宿主提交参数及原文件定位已接通。更细的兼容组合按下列条目核对。

- [ ] 验证普通文件内的元编程注释块和只含元编程块的 meta 文件采用同一语法。单独的元编程 Scope 提供 API 类型和编辑支持，验证跨区域位置映射、错误反馈和名称隔离。
- [ ] 在同一源文件的普通代码和元编程函数体内分别使用 Lua 5.5 命名变参。将项目版本在 Lua 5.1、LuaJIT 和 Lua 5.5 之间切换，验证只有普通代码的版本诊断随项目配置变化。元编程块始终按 Lua 5.5 解析，块内补全、悬浮和类型检查保持一致。
- [ ] 用 `meta/template/format.lua` 的 `invalid-format` 正文对照定制宿主的编译结果。验证项目未开启可选链时，元编程块内宿主已支持的可选链仍能正常解析，普通项目代码不因此放宽语法检查。
- [ ] 在元编程块内使用普通 `@class`、`@alias` 和 `@enum`，从同文件及跨文件的共享函数签名和正文引用。覆盖前向引用、文件私有类型、Root 优先级和声明撤回，核对类型检查、补全、悬浮及跳转到原文件的位置。验证项目同名类型与块内局部变量保持隔离。
- [ ] 用不同层级的 Lua 长括号构造嵌套，覆盖普通注册块、共享声明和 Custom Alias 事件段中出现的内层块。验证内层块不提供类型、共享名字或入口，不执行且不递归分析。对照普通类型别名、含块头示例的字符串和相邻的顶层元编程块，验证它们不受影响。
- [x] [沙盒全局名与抑制](../../test/feature/meta-editor.lua)验证项目禁用不屏蔽块内缺失的全局函数，抑制只在当前块内生效。
- [ ] 同文件相邻两个元编程块分别检查相同诊断 ID。首块中的 `disable` 不影响下一块及外层代码，块内的 `enable` 也不能恢复外层已关闭的诊断。
- [ ] 让元编程规则通过 `push` 在项目代码的两个位置提交同一 ID 的诊断。只在其中一处添加抑制注解，验证另一处仍报告。修改规则实现块内的抑制注解不改变这两处的过滤结果。
- [ ] 对照沙盒实际提供的全局函数和标准库成员，核对元编程 Scope 中的补全、悬浮、定义和诊断。以 `string.format` 与 `math.random` 分别验证开放和未开放的成员。向模板增加清单外成员，验证它不会自动进入沙盒或元编程标准库声明，普通项目的标准库不受影响。
- [ ] 在元编程 Scope 中加载宿主随附的格式串规则。让用户回调向两个占位符只传一个值，验证 `invalid-format` 指向原始文件中缺参的占位符，补齐后撤回。对照用户嵌套块、标有 `@meta` 的项目文件和外部库，验证它们不能自行向元编程 Scope 注册规则。加载内置规则时不递归创建 Scope。
- [ ] 通过注册块声明 provider。以现有 `Module`、`ModName` 等 Custom Alias 为对照，验证通用接口可以表达求值、悬浮、定义跳转和补全，原有写法保持兼容。
- [ ] 分别注册 `@@@hover` 和 `@@@definition`，在未绑定 Custom Alias 的位置验证悬浮说明和定义跳转。在同时命中内置、Custom Alias 和独立入口的位置验证结果合并，撤回其中一个入口后其余贡献仍然生效。
- [ ] 验证 `@@@hover` 和 `@@@definition` 块头缺少名称时报错，跨入口类型同名时默认均启用，开关和耗时统计相互独立。关闭内置字符串长度统计后仍展示模块说明和数字信息。单独关闭 `ModName` 悬浮后，模块定义跳转、补全和其他 Alias 的悬浮仍正常工作。
- [ ] 分别为悬浮和定义跳转注册同类同名的两个实现，验证两处声明均收到警告，交换加载顺序后仍只执行同一个实现并使用其注册选项。验证回调异常时不切换实现，撤回选中声明后剩余实现生效、警告清除。另一类同名入口和同类不同名入口不受影响。
- [ ] 分别在有语义节点的标识符、普通注释和空白处发起悬浮与定义跳转请求。验证没有类型或 `@tag` 匹配时对应入口仍能拿到当前文档和光标位置，有节点时可访问节点，无节点时可按注释内容提供结果或在空白处返回空结果。
- [ ] 在 SQL 字符串的表名上合并覆盖整个字符串、仅覆盖表名和未指定范围的三条悬浮内容。验证三条内容均展示，最终只高亮表名。全部省略范围时，分别验证标识符使用节点范围，普通注释中无悬浮节点时使用光标处的零长度范围。

## 共享函数与常量

- [ ] 验证[类型错误不阻止注册和执行](./v4-design.md#元编程类型检查与执行)。让共享函数声明返回整数、正文返回字符串。检查实现处的类型诊断和调用处的整数类型，同时验证新注册与热更新的入口均取得实际字符串。修复后检查诊断撤回。另用语法错误、初始化失败及运行期异常对照各自的处理范围。
- [x] [注册与重新加载](../../test/feature/metaprogram.lua#L174)已覆盖常量选项复用、同类声明冲突、私有作用域及声明撤回。
- [x] [共享名字](../../script/metaprogram/registry.lua)在注册、执行、悬浮、定义和补全时使用相同选择规则。同层跨种类冲突与私有遮蔽已回归。

- [ ] 验证 `@@@function` 声明按语法预收集，调用者可直接按名调用。覆盖同文件前向引用、跨文件相互调用和交换加载顺序。验证收集时不执行函数体、已标注形参在函数体内的补全与调用处的参数检查，以及不同入口块嵌套调用同一共享函数时各自的缓存隔离。
- [ ] 对照普通 Lua 函数，验证未声明返回类型的共享函数按函数体推断零个、一个和多个返回值。显式声明后，核对可选类型、多返回值的次序及前向引用和跨文件调用处的悬浮与类型检查。
- [ ] 让共享函数的实现分别返回不相容的类型、缺少必需的返回值和多余的返回值。按普通函数规则检查诊断及其在原文件中的位置，验证调用方仍使用完整的声明签名。修复实现后诊断撤回，移除返回类型声明后恢复推断。
- [ ] 验证 `@@@const` 块内的普通赋值、类型注解和局部中间变量。覆盖顺序引用成功、前向引用失败、同文件和跨文件的其他常量块不可见、不能调用共享函数。共享函数和 provider 可直接读取导出的常量，不能读取块内局部变量。
- [ ] 验证 `@@@function(local)` 和 `@@@const(local)` 允许同文件前向引用，块内局部变量不导出，文件私有常量仍不能被其他常量块用于初始化。覆盖两个文件各自声明同名私有函数和常量、私有声明遮蔽全局以及删除后恢复全局查找。
- [ ] 验证共享函数和常量按本 Root 优先、其他可见 Root 回退的规则解析。核对内置库隔离以及补全、跳转和实际求值的一致性。跨文件调用共享函数时，让定义文件与调用文件提供同名私有助手和常量，验证函数体使用定义文件中的声明，嵌套调用仍使用调用入口的缓存。
- [ ] 验证同一可见层中重复的常量和共享函数在各声明处报告警告，使用稳定排序的首项。覆盖不同文件名、不同目录下同名文件和同文件多个声明，交换加载及重载顺序后求值、调用与跳转结果一致。不同文件的私有同名声明、正常遮蔽和跨优先级覆盖不报警。
- [ ] 让文件私有常量遮蔽同名全局共享函数，验证注册实参和正文均选中常量。交换两者的可见性后，正文选中函数，静态实参在引用处报错，不回退到全局常量。撤回私有函数后注册恢复。
- [ ] 同一可见层内声明同名共享函数与常量，验证两处均收到重复声明警告。交换加载顺序后仍按稳定顺序选择同一声明，补全、悬浮、定义跳转及求值结果一致。同名的注册块不参与冲突。
- [ ] 让多个诊断块共用一张选项表，再添加同级同名常量。验证注册仍可用，引用处不因重名报告未定义。分别删除选中和未选中的声明，核对剩余值、相关注册更新及重复定义警告清除。所有可用声明均消失时才按缺失依赖处理。
- [ ] 验证普通请求复用常量求值结果。编辑一块后仅该常量块重新求值，成功时整批替换，失败或删除时撤回该块全部常量，不发布中间结果。
- [ ] 评估元编程常量表的 GC 开销。以现有分代 GC 为基线，对比纯数字数组、字符串键表和嵌套表在小回收与大回收中的扫描成本，验证热重载后旧数据可回收，再决定是否引入运行时只读标记。
- [ ] 验证同文件和跨文件代码块的局部变量、可写环境与缓存隔离。交换块的顺序不改变可见函数，撤回一个声明不影响无关声明。

## 注册、入口和缓存

- [ ] 验证[缓存闭包与请求专属接口](./v4-design.md#缓存闭包与请求专属接口)。在同一快照连续调用同一入口，分别经环境和局部变量捕获首次调用的 `push`。第二次调用旧接口时检查报错位置，确认新旧结果列表都没有收到误投。另核对正常返回、异常退出和取消后持有的旧接口都已失效。
- [ ] 复用接收提交函数为参数的闭包，每次传入当前 `push`。验证让出再恢复后仍可提交且结果只归本次调用。对照纯计算闭包和缓存的只读语义对象，确认请求结束不会提前使快照内仍可用的值失效。
- [x] [显式宿主访问](../../script/metaprogram/runtime.lua)与同名共享声明的优先级已统一。共享函数不继承入口提交函数。
- [x] [缓存回归](../../test/feature/metaprogram.lua#L96)检查清空缓存保留根表身份。[等待与取消](../../test/feature/meta-resources.lua#L110)检查入口互斥、取消后等待者继续和缓存清理。

- [ ] 验证具名块的类型、属性、静态名称和参数位置。诊断 ID 含连字符时保留完整名称和源码范围，不能用表达式生成 ID。未初始化时即可补全抑制注解中的 ID、跳转到声明和检查重复声明。覆盖改名和删除。
- [ ] 验证无参数时下一行进入正文，单个选项表可带或省略圆括号，常量及多个参数使用圆括号。覆盖多行参数、嵌套表、字符串和注释中的右花括号或右圆括号，以及缺失闭合符号的定位。
- [ ] 验证注册块省略 `provider.`，按静态名称字符串、显式实参、正文回调的顺序匹配宿主注册签名。核对选项表补全，以及不同入口正文中环境名称的补全和 `push` 的参数检查。共享函数与入口同名时不会改写注册行为。
- [ ] 验证名称后的显式实参支持字面量、表构造、基本运算及可见常量，拒绝函数调用和引用运行期的输入、查询接口、`push` 或 `cache`。覆盖常量声明在注册块之后和跨文件加载顺序互换，验证回调正文仍可调用共享函数。
- [ ] 用两个诊断块引用同一常量选项表，另设无关注册块。验证修改选项后仅相关入口更新，删除常量或常量求值失败时撤回依赖它的入口，修复常量后无需编辑诊断块即可恢复，且不会重复注册。
- [ ] 验证每个注册块只生成一个入口，初始化及重载时只注册，相关请求才执行正文，连续请求不重复注册。裸标记、通用初始化块及未知块头均不执行。
- [ ] 验证同一入口的多次调用在同一语义快照内可复用缓存。悬浮和补全块使用相同的键时互不干扰。快照更新后任一入口首次读取均不能命中旧结果。
- [ ] 验证调试器附加、修改或清除调试钩子时 `Interrupt` 仍生效，断点暂停不消耗执行预算。检查内存护栏及未运行元编程代码时的性能。记录无法立即打断的原生调用边界，不要求对抗恶意构造。
- [ ] 验证回调无需 `ctx` 即可使用入口环境中的输入、查询接口和 `push`。覆盖同一入口连续处理不同请求及取消后重新调用，确保输入与结果互不串用。
- [ ] 让同名共享函数通过 `api.callsWithTag` 调用宿主查询。验证裸名调用用户实现，显式访问调用宿主实现，补全、悬浮及定义跳转与运行时一致。验证入口兼容性检查识别包装函数内的宿主依赖，撤回共享声明后裸名恢复宿主解析。
- [ ] 验证共享常量可以遮蔽同名宿主值，显式访问仍取得原值。覆盖共享函数与常量对保留名 `api` 的占用，以及局部变量和形参的正常遮蔽。
- [ ] 验证 `api.` 的补全与入口可用能力一致。共享函数内不提示或注入 `api.push`，显式传入的提交函数仍可使用。通过 `api.workspace` 读取资源时沿用原有跨 Root 和纯文件级限制。
- [ ] 共享函数中补全并直接调用 `callsWithTag`，再由另一共享函数转调。分别从普通语义诊断和悬浮入口调用这两个函数。仅在悬浮入口的两处调用上提示缺少 `callsWithTag`。移除该依赖后，两处提示均撤回。
- [ ] 验证同名形参、局部变量及已检查 API 存在性后才调用的分支不会被误判为必需依赖。调用目标无法静态确定时跳过该项，同一函数中其他明确的宿主 API 依赖仍参与检查。
- [ ] 验证共享函数环境不注入 `push`，未声明时不会提示或解析为入口的提交函数。入口将 `push` 显式传给名为 `emit` 的形参，按普通函数参数验证补全、签名和不兼容实参诊断。两个入口交错调用同一共享函数，暂停与恢复后各自传入的提交函数仍将结果送回原请求。
- [ ] 验证两个请求调用同一元编程入口时，即使第一个请求在构建缓存期间被宿主暂停，第二个请求也不会进入该入口读取半成品。覆盖正常返回、异常和取消后等待者可以继续执行的情况。
- [ ] 覆盖旧回调让出期间发生快照切换的情况。验证新回调看不到过期结果，旧回调不会在恢复后重新写入已清除的条目或覆盖新结果。
- [ ] 验证普通语义快照更新后注册块无需重新注册，快照缓存中的语义对象及派生结果失效。修改类声明后重新统计字段数，核对缓存结果与重新计算一致。闭包持有旧语义对象时旧快照仍可回收。重新加载或撤回代码块后旧注册和旧状态不再参与请求。
- [ ] 验证共享函数被撤回后不再调用旧实现，可选链能处理缺失的函数，修复后可以调用新实现。
- [ ] 区分仅依赖本文件的规则、需要 Scope 语义的单文件报告及跨文件汇总。覆盖 `unused-local` 的词法绑定、外部函数返回数量变化导致调用方 `missing-return-value` 增减。规则、配置和快照变化时验证失效边界。
- [ ] 保留核心语法、编译及内部流分析诊断。评估用公共查询接口迁移 `different-requires`、`undefined-global` 等语义规则，核对宿主与沙盒结果、配置、抑制和耗时。
- [ ] 验证未标记的元编程诊断可跨文件共享入口缓存。检查 A 时读取外部配置并缓存，检查 B 时仅命中缓存。修改配置后，核对两份文件的旧结果均失效且重算结果正确。对显式标记的规则，用相同编辑序列与全量重算对照，验证缩小重算范围后无遗漏。
- [ ] 实现纯文件级诊断标记时，在标记说明中提示禁止读取其他文件。验证只随当前文件版本更新的规则不能通过 `readServerText`、`readDiskBytes`、共享函数或缓存取得其他文件的内容，未标记的规则仍可跨文件读取。

## 诊断与调用查询

文件诊断按文档版本、打开状态、配置、元编程资源代次及[依赖版本](../../script/vm/dependencies.lua)判断。新增或删除文件、尚未精确追踪的写入和用户元编程继续按整代失效。保留[纯文件级读取限制](../../test/feature/meta-resources.lua)的既有验证。

- [x] [实参查询](../../test/feature/meta-calls.lua#L110)已覆盖末位零值与多返回、括号截断、非末位、可变返回个数、开放变参和两个展开值共用调用范围。
- [x] [位置与生命周期](../../test/feature/metaprogram.lua#L287)已检查跨文件主位置不提交，正常结果及跨文件关联位置仍保留，换代后旧节点不可继续使用。

- [ ] 验证[没有声明时的引用查找](../../openspec/specs/eval-context/spec.md#requirement-名称引用和查询依赖不以声明存在为前提)。在工作区诊断前从两个文件的同名未声明类型分别查询，保留所有使用位置，排除同名局部变量、已绑定到私有类型的引用和其他 Scope。定义查询保持为空。覆盖增删引用、移动位置和撤销文件，回归[全局名引用](../../test/feature/references/init.lua)。
- [ ] 按文件去重记录命中与未命中的名称依赖。先查询后新增声明，依次改名、撤销和恢复，复核直接及传递依赖的类型、跳转和诊断。再从已有的外部别名切换到本 Root 新增的同名别名，核对撤回后的回退结果。交换查询顺序并与全新分析对照。
- [ ] 暂缓增量诊断优化。用 [DM44 客户端编辑回放](./v4-dm44-cold-graphs.md#编辑后重新诊断了多少文件)追踪普通注释、局部数值改变时的整批失效。分别覆盖文件自身含字段写入、经其他文件传播触发和无外部影响三个路径。加入导出返回类型改变、同名字段不同接收者、关联诊断位置偏移和元编程读取源码的反例，与全量诊断逐项对照，记录实际重算文件数和新增常驻内存。
- [ ] 暂缓缩小跨文件诊断范围。建立按文件对去重的依赖图，验证跨文件签名修改、传递依赖、循环、移除和新增定义后的诊断与全量重算一致，纯文件级检查不因外部语义变化重跑。对照无依赖记录的基线，测量常驻内存、回收后的 Lua 堆、连续编辑补全延迟、诊断耗时及实际减少的重算量。
- [ ] 验证元编程诊断默认 `None`，注册选项支持 `None`、`Opened`、`Any`，被检查文件的有效配置可以覆盖默认状态。对照只复制库源码和连同子目录配置一起复制的行为。确认关闭时仍能补全和跳转诊断 ID，回调不执行。
- [ ] 验证元编程诊断的主位置仅限当前检查的文件，关联位置可以跨文件。用两个文件分别提供调用和格式串，核对缺参诊断、关联占位符的位置及删除调用后的撤回。直接向其他文件提交主诊断时，两个文件都不能出现这条误投的诊断。
- [ ] 在两条有效诊断之间误用 `push` 提交跨文件主位置，连续调用 `related`。验证仅误投结果被忽略，前后两条结果、各自的关联信息和缓存均保留。多次执行同一误用只在元编程调用处产生一条宿主警告，不递归触发诊断 provider。
- [ ] 验证元编程 Node 默认读取 `each()` 的第一项。值、原文和范围均取自同一候选，缺失信息时不从后续项补取。单一结果只迭代一次，覆盖首项为 `nil` 或 `false`、多个不同值和 `every` 逐项变换后合并的情况。
- [ ] 验证 `asString` 保留实参位置，`literalSource` 显式查询来源。覆盖字符串内容未知、无来源、单一来源和一次赋值中两个分支解码后同值的情况。验证默认读取后仍可用 `each()` 取得各来源，对照 `range`、`codeRange` 和 `literalRange` 检查完整节点、原始字节和转义后的字节定位。
- [ ] 元编程诊断注册、查询与结果提交。验证按形参类型声明查询调用时的参数位置、别名身份和泛型约束。补测外部签名、外部格式串和诊断贡献变化对未编辑调用文件的影响。
- [x] [实参展开](../../test/feature/meta-calls.lua)覆盖显式 `nil`、末位带括号的变参和固定前缀。`argCount` 下限为整数，上限可为正无穷。
- [x] [元编程编辑提示](../../test/feature/meta-editor.lua)在中英文悬浮和补全中说明 `max` 可能是 `math.huge`，不能直接作为循环上限。末尾 `unpack` 数量未知时保留固定前缀，可按需查询有限位置。
- [x] [元编程诊断](../../test/feature/metaprogram.lua)验证末位调用可能返回一个或两个值时，第二个位置可遍历两个分支，第三个位置越界。`arg` 可区分显式 `nil` 与越界。
- [ ] 支持 `@tag` 和按 Tag 查询调用点。验证完整名称区分大小写、跨 Root 同名标记无需声明且互不遮蔽、单函数多个标记、多个 provider 共享标记及没有消费者时不报错。覆盖 `string.format` 与自定义函数共用标记、通过局部变量调用、同名未标记函数不命中，以及跨文件增删标记后的诊断更新。
- [ ] 分别注册格式串的声明诊断和调用诊断。将 `fmt` 误写成 `@tag Lua.Format ftm`，在零次调用和多个跨文件调用时均只在声明处报告一次。修正为 `fmt` 后，撤回声明错误，未编辑的调用文件仅在缺参调用处报告。验证各自的诊断 ID 可以独立禁用和抑制，结果不依赖两者的执行顺序。
- [ ] 核对内置 Tag 统一使用 `Lua.` 前缀，自定义函数可以复用内置 Tag。验证查询 `Lua.Format` 不会命中 `Format` 或 `MyLib.Format`。验证无参数和带参数两种写法，消费者收到的参数原文保留连续空格、制表符、标点、`#`、`@` 和行尾空白。覆盖同一 Tag 在不同函数上携带不同参数的情况。

## 热更新与异常

[运行异常](../../script/metaprogram/faults.lua)按出错定义块及正文行合并，入口调用路径作为相关位置。编译来源使用文件路径，普通入口与 Custom Alias 均校对正文起始行。实际调试器断点和尾调用仍需专项验证。

- [ ] 验证按块热更新。语法错误、初始化失败或删除代码块时立即撤回该块的注册、函数声明或常量。覆盖初始化中途失败、首次编写失败、修复和连续重载，检查不会继续调用旧 provider、发布部分结果或重复注册。
- [ ] 在闭包中保存语义对象，切换快照后再次访问，验证即使旧快照尚未被 GC 回收也会抛出异常。核对报错定位到元编程源码的访问处，本次回调先前提交的结果被丢弃，其他回调正常工作。后续请求使用新对象无需重新注册即可成功。对照有效对象上正常未命中的查询，确认仍按原接口返回。
- [ ] 验证运行期回调异常时丢弃出错回调本次的全部结果。覆盖回调先提交候选再报错、其他回调的结果保留、重复异常合并并定位到元编程源码，以及后续请求无需重新注册即可成功。
- [ ] 通过不同入口在同一源码位置连续抛出不同消息，验证只保留一条主诊断和首条 Lua 错误消息，调用路径分别保留且不重复。撤回首个入口后仍显示首条消息，清除主诊断后再次触发则显示新消息。另在不同源码位置抛出相同消息，验证分别报告。
- [ ] 让同一诊断入口检查两个文件，一个失败、一个成功。交换执行顺序，验证异常及关联路径一致。悬浮报错后换位置、在原位置重试成功、取消请求、清空入口缓存或编辑无关文件使语义快照失效，验证旧异常仍在且旧快照可回收。
- [ ] 让两个入口在同一个共享函数中触发相同异常。仅在块前插入几行时验证主诊断及关联位置随源码移动。修改一个入口后仅撤回经过该入口的路径，删除另一入口后清除主诊断。另行验证修改共享函数会同时撤回经过它的全部路径。
- [x] [两种诊断模式](../../test/lsp/stdio-restoration.mjs)均能清除单项和全部元编程运行时异常，普通诊断保留，再次悬浮会重新报告。多条路径合并及撤销单条路径另见[运行测试](../../test/feature/metaprogram.lua)。
- [ ] 从悬浮和诊断入口跨文件调用同一个会抛出异常的共享函数，经过多层共享函数和普通局部函数。验证出错行只有一条主诊断，关联位置按路径回溯到各入口，重复请求不重复添加路径。验证各帧的文件和行号可跳转，过滤宿主包装帧，覆盖尾调用场景。
- [ ] 在宿主侧核对元编程代码编译后的源码标识与实际行号，覆盖不同目录下的同名文件、同文件多个块、多行块头及 Custom Alias 的各事件段。在文件顶部插入或删除行而保持块正文不变，验证热更新后的调试信息与错误位置仍对齐原文。
- [ ] 在使用原始文件名编译的元编程代码中复查 `Interrupt` 的让出、取消与预算终止，以及 `push` 误用的源码定位。确认同一文件的普通项目代码不被误识别为元编程回调。
- [ ] 让补全先缓存有效结果，再让同一入口在下一次构建候选时抛出异常。验证根表身份不变，半成品和此前有效的条目全部清除，悬浮块的同名缓存不受影响。下一次补全按空缓存重新计算，结果与首次计算一致。
- [ ] 备忘：评估直接调试元编程源码的可行性。对照调试器未附加、附加、断点暂停、单步、继续和分离时的行为，核对源码行号、调度与内存护栏是否相互影响。

## 性能统计与调试

旧版线程 CPU 计时的验证结果保留在[本轮实现与实验](#本轮实现与实验)。2026-12-15 在 Windows x64 和 ia32 按协程运行时间重新验收。

- [时钟与协程](../../test/vm/clock.lua)在主线程和工作线程都能读取整数微秒。两种架构的单调时钟最小非零步长均为 1 μs。受控时钟下，三段 16,667 μs 的运行累计为 50,001 μs，触发一次诊断。恰好 50,000 μs 不触发。
- [注册和诊断](../../test/feature/metaprogram.lua)覆盖常量、注册实参、回调和重新注册。[资源等待](../../test/feature/meta-resources.lua)用可控的异步读盘回调和后台任务验证等待、排队、取消和旧请求晚返回。三次调用的运行总值为 63 ms、均值 21 ms，wall 总值为 153 ms、均值 51 ms，均未触发慢执行诊断。
- [进程内 LSP](../../test/lsp/capability.lua)验证性能与引用计数的开关组合，[stdio](../../test/lsp/stdio-restoration.mjs)验证纯文本与 Markdown 客户端收到分阶段计时。

- [x] 在[调度器](../../script/tools/await.lua)和[计时器](../../script/metaprogram/performance.lua)中按协程对象累计单调时钟的运行区间。同步 CodeLens、慢执行诊断和测试的口径，确保无需读取线程 CPU 时钟。
- [x] 让 A 运行 2 ms 后恢复 B，B 运行 10 ms 并让出，A 再运行 3 ms 后结束。用受控时钟检查 A 的运行时间为 5 ms、wall 为 15 ms。覆盖 B 正常退出、异常退出、同步回调未让出和取消后清理。
- [x] 让注册实参引用常量块的值，再多次触发该入口的回调。核对 CodeLens 中常量块初始化、注册实参求值和回调的次数、协程运行时间与 wall 时间。复用初始化结果时，只有回调统计增长。见[设计](./v4-design.md#元编程性能)。
- [ ] 按现有构建矩阵验证 Windows（ia32、x64）、Linux（x64、arm64）和 macOS（x64、arm64）宿主均能静态链接自研辅助库。核对发布包无需额外分发辅助库动态文件，且无需修改第三方库。
- [ ] 在各平台的可运行宿主上，验证主线程和工作线程都能加载内置辅助模块，通过同一 Lua 接口读取单调时钟，返回整数微秒。交叉编译结果与运行验证分别记录。
- [ ] 验证累计前保留不足一毫秒的时间差。分别记录各平台单调时钟的实际分辨率和读取开销，检查短回调的计时误差。
- [x] 使用默认配置，分别让常量块求值、注册实参求值和运行期回调的单次协程运行时间超过阈值，验证均在对应源码处报告 `Information` 级别的 `slow-metaprogram`。初始化和回调各自未超限时，验证两者耗时相加不会触发诊断。
- [x] 在[计时测试](../../test/vm/clock.lua)验证初始化和回调恰好 500 ms 时不报慢，超过 1 微秒即报告。重复执行 120.784 ms 的回调仍保留统计，等待超过阈值不报慢，中英文提示使用相同阈值。
- [x] 让同一次回调多次让出，每段协程运行时间均低于阈值，合计超过阈值，验证触发慢执行诊断。
- [x] 让同一入口的回调连续三次超限，第二次协程运行时间最长。验证始终只有一条回调慢执行诊断，最终展示第二次的耗时和累计超限 3 次。再执行一次未超限的回调，验证诊断内容保持不变。
- [x] 让同一入口的初始化和回调分别超限，另一个入口也超限。验证各入口、各阶段的诊断及峰值和次数相互独立。撤回或重新注册其中一个入口后，仅清除该入口的记录，再次超限从 1 次开始。
- [x] 让回调等待读盘，期间在同一线程运行其他任务，资源就绪后再排队恢复。验证 wall 时间覆盖整次调用，协程运行时间只累计本次调用实际运行的各段。仅 wall 时间超过阈值时无慢执行诊断。
- [x] 让同一入口多次执行，每次协程运行时间均低于阈值，累计协程运行时间超过阈值。验证不产生慢执行诊断，调用次数正确，两项时间的总值与平均值分别正确，其他入口的统计不受影响。
- [x] 验证工作区外的内置文件和普通文件均可显示元编程统计，未执行时显示零次。覆盖别名移动保留计数、更名或修改正文重置，以及中英文协议标题。
- [x] 在同一文件中放置已有调用记录的元编程入口和普通函数。默认配置下验证入口块头上方的 CodeLens 显示执行次数、CPU 耗时和真实时间的总值与平均值，普通函数显示引用计数。覆盖性能显示开关与 `Lua.codeLens.enable` 的四种组合，验证两类 CodeLens 可独立显示或隐藏。
- [x] 让两个入口分别累积调用记录。编辑普通项目文件使语义快照更新，再单独清空入口缓存。验证两个入口的调用次数、协程运行时间和 wall 时间均在原值上继续累计，两项平均值包含此前的调用。
- [x] 修改其中一个入口的正文使其重新注册，验证只有该入口从零开始统计。让旧调用在新入口注册后返回，验证新统计不受影响。撤回入口后再注册同名入口，验证不继承原统计。

### 各平台验收

2026-12-15 按[构建矩阵](../../.github/workflows/build.yml)核对目标架构。Windows 使用 MSVC 14.51。两个宿主的导入表均无单独的时钟 DLL。[时钟测试](../../test/vm/clock.lua)检查主线程和工作线程预加载 `luals.native`，并从两者读取单调时钟的整数微秒值。

| 目标 | 构建与静态检查 | 运行验证 |
| --- | --- | --- |
| Windows x64、ia32 | 完整宿主已链接，PE 架构与指针宽度相符 | 两种架构的全量 Lua 套件通过 |
| Linux x64、arm64 | 已交叉链接完整 ELF 宿主，符号表有 `luaopen_luals_native` 定义，动态依赖没有单独的时钟库 | 本机没有可用的 Linux 运行环境，待原生复核 |
| macOS x64、arm64 | 时钟和注册模块均生成对应架构的 Mach-O 对象，定义和引用匹配。文件监听模块缺少 SDK 中的 `CoreServices/CoreServices.h` | 完整链接与运行均待 macOS 环境验证 |

交叉检查在 Windows 临时目录中使用仓库的 luamake 规则和 Zig 0.14.1 的 Clang 与 libc++，关闭 LTO，调整了 GNU C++ 链接参数。仅编译 `LuaJIT-Compact.cpp` 时将其头文件的 `-Wextra-tokens` 保留为警告。未修改第三方源码。以上交叉结果不代表原生 CI 通过。

[平台检测](../../make/detect_platform.lua)识别 `uname -m` 返回的 `aarch64`。[回归测试](../../test/tools/platform.lua)模拟平台和架构，确认原生 Linux ARM64 不再跳过测试，跨架构构建仍跳过。

下面是同一台 Windows 机器上的单次测量。时钟读取取 20 万次循环的平均值。空回调通过 `pcall` 执行 1 万次，未切换协程，累计运行时间与 wall 相等。空回调记录值包含计时边界的开销，不作为性能阈值。

| 架构 | 读取含循环 | 空回调平均记录 | 空回调含计时和循环 |
| --- | ---: | ---: | ---: |
| x64 | 0.044 μs | 0.284 μs | 0.512 μs |
| ia32 | 0.059 μs | 0.356 μs | 0.621 μs |

## 元编程读取工作区文件与防止数据外传

- [ ] 验证[拆分后的元编程资源读取](./v4-design.md#拆分后的元编程资源读取)。在 `project/` 和 `server/` 放置同名配置，核对两个接口都以 `server/` 为默认起点，能读取 `../assets/skills.json` 和 `../client/config.json`。确认未挂载的目录没有因此进入服务端项目索引。验证纯文件级诊断及指向客户端工作区外的链接仍受限制。
- [ ] 让 `server/` 和 `client/` 同时读取未被任何项目 Root 扫描的公共资源。覆盖首次读取时缺失、随后创建、修改和删除，检查两个 Scope 分别更新结果。再让仅一方依赖该资源，检查另一方的缓存不受影响。
- [ ] 在同一 Scope 挂载位于客户端工作区外的库 A 和库 B，验证库 A 的两个读取接口都能访问所属客户端工作区与 A 自带的资源。A 的资源已进入共享缓存时，库 B 和工作区中的元编程代码仍不能直接读取该资源。
- [ ] 验证 `Lua.workspace.library` 仅在工作区根节点生效。拆分后，客户端工作区根目录和子工作区根目录可声明挂载。普通子目录、路径规则和外部库内的同名设置不能增加、清除或替换当前工作区的挂载库。
- [ ] 在工作区根目录、入口目录、共享函数定义目录和请求文档目录放置同名资源，核对两个读取接口的默认基准及显式基准。验证从其他文件调用共享函数时，`scriptDir` 跟随定义文件，`document.dir` 跟随请求文档。
- [ ] 以未被 Lua 索引收录的配置文件为基准，解析同目录和上级目录的资源。验证含 `.` 和 `..` 的等价路径共用缓存及监听，越出授权范围的目标不可读取。
- [ ] 对同一份带 BOM 的 UTF-16 文件分别调用 `workspace:readServerText(path)` 和 `workspace:readDiskBytes(path)`。验证文本已解码为 UTF-8 且去除文件头 BOM，磁盘字节与原文件逐字节一致。覆盖未索引的 JSON、含零字节的资源及已索引的 Lua 文件。
- [ ] 验证未保存修改仅影响编辑文本，客户端已同步的文本不会二次转码。外部修改磁盘文件时，原始字节随磁盘更新，编辑文本仍以已同步内容为准。关闭并放弃编辑后，文本读取反映最新磁盘内容。
- [ ] 用可控的延迟读取验证补全等待真实结果。读取完成前其他就绪任务能运行，等待时间不消耗回调执行预算。读取完成后本次补全即可返回相关候选，命中缓存时无需再次等待磁盘。
- [ ] 让后台诊断先发起读取，补全从另一入口请求同一资源。分别取消首个请求和后加入的请求，验证只读一次磁盘，未取消的请求正常取得结果。验证无权读取的入口不能加入等待，缓存失效后旧读取不能满足新请求或回填缓存。
- [ ] 验证客户端文本、服务器文本和临时文件缓存的读取顺序。两个入口先后读取同一未管理资源的文本及原始字节，断言同一 Scope 的当前快照只读一次磁盘，各入口的 `cache` 仍隔离。验证资源未进入 Lua 文档和索引，转由服务器管理后优先使用新的服务器文本。
- [ ] 对已有 Root 监听覆盖的路径，在常规文件筛选前检查临时缓存及仍影响类型的路径。验证未管理的资源、查询过的缺失文件、父目录改名或删除都能触发相应失效。临时缓存和相关 VM 求值结果均失效后撤回临时监听，旧路径的变化不再触发临时资源失效。
- [ ] Lua 语义快照失效时验证临时文件内容缓存与各入口缓存均清空。仅修改一份未参与类型求值的临时资源时验证其他资源仍命中缓存、当前 Scope 的全部入口缓存清空、元编程诊断重新调度、悬浮和定义按需重算，VM 求值缓存和未依赖该资源的其他 Scope 不受影响。覆盖先查询后创建、删除和旧读取晚于失效返回的情况。
- [ ] 先由补全读取技能列表，再由补全触发 Custom Alias 求值，经共享函数读取同一路径。验证命中缓存或加入进行中的读取都会自动标记，后续普通读取不会清除标记。只修改技能列表，验证当前 Scope 的类型、补全和语义诊断更新，未依赖该资源的其他 Scope 不受影响，旧求值不能回填。覆盖两个读取接口和缺失资源后续创建的情况。
- [ ] 在类型求值读取资源后，执行一次保留相关 VM 求值缓存的增量编辑。再修改资源，验证对应监听仍生效，旧类型不再复用。
- [ ] 用工作区内未被 Lua 索引收录的 JSON 和二进制资源验证只读查询。核对实际读取目标，覆盖相对路径越界、符号链接和目录联接指向允许读取范围外的情况。验证新增、修改和删除资源后，依赖内容或文件存在性的缓存不会返回过期结果。
- [ ] 读取接口开放前以及后续输入或输出能力变更时，使用虚构标记数据和模拟客户端复查数据流。覆盖悬浮和补全的 Markdown、定义跳转 URI、诊断、错误日志及遥测。验证本地展示正常，沙盒、宿主和客户端不会借这些输出把读取的数据带到外部。
- [ ] 复查语言服务 Markdown 的链接与媒体策略。覆盖工作区受信任和受限两种状态，区分宿主生成的目标、用户注释和元编程动态生成的内容。保留模块文件跳转、内置文档命令 `extension.lua.doc` 和在线文档。分别核对命令参数、链接的实际目标、外部图片和 HTML，检查点击或渲染时是否可能把工作区数据发送到外部。
- [ ] 验证元编程可直接提供纯文本字符串或使用结构化 Markdown 生成悬浮说明和补全文档。对比直接返回字符串与显式添加同一纯文本片段，覆盖单独输出 Markdown、与富文本合并和输出 `plaintext`。验证反引号、星号和换行的显示一致，合并时不重复转义。对照 `ModName` 的模块文件链接和搜索路径，验证允许的链接保留，普通文本中的 Markdown、HTML 和裸网址不能生成额外链接或媒体。
- [ ] 验证元编程能选择预先声明的 Lua API 和章节完整链接。运行时追加参数、替换路径或锚点、直接输出未声明的 Markdown 链接或自动链接时，不能生成可点击的外部目标。验证模块文件跳转和内置文档命令仍可用。
- [ ] 在受信任和受限工作区中，用模拟客户端渲染元编程生成的悬浮与补全详情。覆盖 Markdown 行内图片、引用式图片和 HTML 图片，断言远程图片请求数为零。将同一静态声明的 URL 分别用作图片和文档链接，验证图片被阻止，文档链接仍可点击，周围文字正常显示。
- [ ] 使用模拟客户端分别检查渲染和点击阶段，覆盖按运行时数据选择不同静态目标、远程图片与 HTML 媒体，复查用户没有点击时的外部请求。

- [x] [元编程宿主声明](./v4-design.md#元编程宿主-api-的声明)覆盖别名各事件、共享函数和诊断、悬浮、定义入口。用 `test/feature/meta-editor.lua` 与 `test/lsp/stdio-restoration.mjs` 核对成员预览、说明、签名帮助、声明跳转、局部遮蔽和别名体实参错误。

## 项目类型名与扩展需求

- [x] 接入 Shared 后扩展[类型可见性测试](../../test/project/type-visibility.lua)，验证[类型别名的跨 Root 查找](./v4-design.md#类型别名的跨-root-查找)。Workspace、Shared 和 Library 同级。核对文件局部和本 Root 优先、本 Root 未命中时联合其他可见用户 Root 的同名别名，全部撤销后回退到 Builtin。交换加载顺序并恢复声明，结果应与全新加载一致。
- [ ] 在[上述 VM 用例](../../test/project/type-visibility.lua#L176)基础上核对编辑器中的两处来源跳转、悬浮与求值一致，保留依赖库重命名保护、同名类扩展及内置库隔离的回归。
- [x] 确认[从回调签名推断转发参数包](../../openspec/specs/luacats-function-signatures/spec.md#requirement-从回调签名推断转发参数包)，并用[转发实参实例化泛型回调和选择重载](../../openspec/specs/luacats-function-signatures/spec.md#requirement-转发实参参与回调的泛型推断和重载选择)。确认 [`pcall` 按回调签名检查转发参数](../../openspec/specs/luacats-function-signatures/spec.md#requirement-pcall-按回调签名检查转发参数)。
- [x] 在[标准库声明](../../meta/template/basic.lua#L162)与通用签名推断中接入[回调参数转发](./v4-design.md#回调参数转发)。对照自定义包装函数，核对参数名、可选形参、变参、错误实参定位及同名函数遮蔽，回归成功和失败的返回值组合与异步传播。
- [x] [回调转发](../../test/vm/signature-pack.lua)已验证唯一局部读点、泛型实参及重载选择。[标准库交互](../../test/feature/definition/builtin-tools.lua)覆盖保护加载模块、补全、跳转和成功分支。后两项保留扩展验收条件。
- [ ] 对照直接调用与 `pcall` 转发给 `require` 的模块名补全、定义跳转和成功分支的模块类型。用自定义包装函数验证同一回调在不同调用点选择不同重载，交换查询顺序并检查嵌套转发时的递归与求值开销。
- [x] 确认[从唯一读点的转发实参推断回调形参](../../openspec/specs/luacats-function-signatures/spec.md#requirement-从唯一读点的转发实参推断回调形参)，仅使用能独立确定的转发关系和实参类型。
- [ ] 在[唯一读点推断](../../script/vm/signature-context.lua)中接入转发实参。对照直接调用、`pcall` 和自定义包装函数，核对函数与形参悬浮、字段补全及成功分支的返回类型。覆盖显式 `any`、错误传参、增减读点和循环依赖，交换查询顺序并与全新分析对照。
- [x] 确认[参数转发不传播回调的收窄效果](../../openspec/specs/luacats-function-signatures/spec.md#requirement-参数转发不传播回调的收窄效果)，暂缓有条件的回调执行注解。
- [x] 对照直接调用断言与通过 `pcall` 转发断言的读点类型，验证保护调用成功时原实参仍可为空，返回值已排除 `nil`。核对包装函数自身的 `@narrow` 仍按声明生效。
- [x] [标准库的成功与失败返回序列](../../openspec/specs/luacats-function-signatures/spec.md#requirement-标准库按成功与失败分别声明返回序列)按分支保留实际项数。覆盖 Lua 5.1 至 5.5 和 LuaJIT，核对加载、文件与进程、协程、调试和扩展模块。
- [x] 确认[保护调用的错误对象](./v4-design.md#保护调用的错误对象)。`pcall` 失败时用 `any`，`xpcall` 取错误处理函数正常返回的首个值的类型。
- [x] 更新[标准库模板](../../meta/template/basic.lua#L162)各版本的失败签名、[测试夹具](../../test/include.lua#L90)及[悬浮预期](../../test/feature/hover.lua#L2061)。核对判断成功标记前后的类型、成功时多返回值的顺序和失败时缺失位置补 `nil`，验证返回记录和额外值的错误处理函数。
- [x] 确认[元编程可根据类型实参生成返回类型包](../../openspec/specs/metaprogram/spec.md#requirement-元编程可根据类型实参生成返回类型包)。
- [x] 确认[签名中的固定元组展开](../../openspec/specs/luacats-function-signatures/spec.md#requirement-固定元组在签名中按位置展开)。用 `...` 将元组展开成固定数量的形参或返回值。
- [x] 确认[形参列表展开固定元组的联合](../../openspec/specs/luacats-function-signatures/spec.md#scenario-形参列表展开固定元组的联合)时按整组匹配，参数提示随已输入的实参筛选候选。
- [ ] 对照显式重载、普通别名和元编程生成的元组联合，验证合法组合、交叉传参的错误位置及输入和修改事件名后的签名提示。多个元组联合同时展开时，测量候选数量、求值耗时与峰值内存。
- [x] 确认[函数体内按形参组合关联收窄](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#requirement-函数体内按形参组合关联收窄)，任一稳定形参的条件都可筛选同组其他形参的类型。
- [ ] 对照元组联合展开和各形参独立声明联合类型的写法，核对函数体内的悬浮、补全和诊断。覆盖双向筛选、真假判断、字面量比较、提前返回与合流，验证重赋值、闭包写入和 `@cast` 使原有关联失效。
- [x] 确认[数组只允许在签名列表末尾展开](../../openspec/specs/luacats-function-signatures/spec.md#requirement-数组只允许在签名列表末尾展开)，元素类型决定变长尾部的类型。
- [x] 确认[同一次调用的多个返回值按真假和字面量比较关联收窄](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#requirement-同一次调用的多个返回值按条件关联收窄)。已有[重载回归](../../test/vm/narrowing.lua#L1827)覆盖缺失位置补 `nil`、真假分支、合流、重赋值、闭包写入及 `@cast` 覆盖。
- [x] 确认[无返回注解的函数保留可达返回值组合](../../openspec/specs/luacats-function-signatures/spec.md#requirement-无返回注解的函数保留可达返回值组合)，与重载、元组联合共用关联收窄。
- [ ] 在 [inferReturns](../../script/vm/signature.lua#L2061) 中保留不同返回语句和末尾转发调用的候选组合。验证状态码与结果的对应关系、缺少返回值的路径、显式返回契约优先及多次调用复用签名。对比分支较多和多层转发时的候选数量、耗时及内存。
- [x] 将关联收窄从真假条件扩展到字符串、数字、布尔值和 `nil` 的相等与不等比较。验证比较两侧互换、用后一个返回值判断前一个、提前返回，以及宽泛候选仍可匹配时保留已有的判空结果。回归重赋值、闭包写入与 `@cast` 失效。
- [x] [展开元组联合](../../openspec/specs/luacats-function-signatures/spec.md#scenario-返回值列表展开固定元组的联合)时为每个元组保留一组候选，复用[现有关联收窄](./v4-design.md#多返回值的关联收窄)。对照普通别名和元编程别名，验证直接转发、局部变量分支读点、合流与写入失效，核对同一函数的两次调用互不影响。
- [x] 采用[关联变量重新传参或返回时保留组合](../../openspec/specs/luacats-function-signatures/spec.md#requirement-关联变量重新传参或返回时保留组合)的规则，独立来源不做笛卡尔积展开。
- [ ] 对照直接转发、拆为局部变量后传参和返回关联形参，验证分支筛选、位置交换、缺值补 `nil`、写入失效和两次独立调用。增加独立来源与候选数，对比候选数量、耗时和峰值内存。
- [x] 确认[打包再完整解包保留返回值组合](../../openspec/specs/luacats-function-signatures/spec.md#requirement-打包再完整解包保留返回值组合)，标准库和自定义函数遵循同一规则。
- [ ] 对照直接转发、`table.pack` 后完整解包和自定义打包解包函数，核对成功与失败分支的类型、显式 `nil`、不同长度的候选及解包前的字段覆盖。增加返回分支数和反复打包解包的层数，对比候选组合数量、求值耗时、峰值内存与 GC 后保留的内存。
- [ ] 验证形参和返回值的数组末尾展开，覆盖零个和多个元素、固定前缀、别名与泛型代入后才确定为数组的情形。对照同一非末尾位置拒绝数组、允许固定元组，回归 `table.unpack` 的现有推断。
- [x] 验证普通别名和元编程别名的元组在形参、返回值列表中展开或保持单值的差异。覆盖显式 `nil`、固定前后项、形参数量检查，以及现有[泛型包与数组约束](../../test/vm/evaluation.lua#L4997)的回归。
- [x] 在[签名实例化](../../script/vm/signature.lua)中接入[元编程生成的返回类型包](./v4-design.md#元编程生成返回类型包)。验证同一签名在不同字面量实参下返回值的数量、顺序和类型，核对多变量赋值、调用处悬浮及交换查询顺序后的结果。回归已有泛型包转发。
- [ ] 按[匿名类型设计](./v4-design.md#元编程构造匿名类型)支持直接创建字段和嵌套表。用没有预先声明的 `User` 和 `Order` 验证同名 `id` 的读取、悬浮和补全，交换查询顺序，确认两者不进入项目类型名索引。保留从现有字段构造可选记录时的定义来源。
- [ ] 对照每次重新构造和缓存根表两种写法。让同一入口在后续调用中直接复用子记录作为数组元素，验证字段类型一致。修改生成字段所依赖的资源后，确认旧缓存失效，重新构造的结果与全新分析一致。
- [ ] 构造子节点数组指向自身的记录和两个相互引用的记录。验证 VM 能冻结整个递归结构，沿引用链读取字段仍得到对应类型，类型比较和悬浮展示不会无限递归。
- [ ] 在返回前保留根节点和共享子节点的引用。返回后通过原引用和入口缓存尝试修改，验证写入被拒绝。新建类型并复用未变的子节点，交替查询新旧结果，核对旧字段和已有求值缓存保持不变。
- [ ] 给项目自定义的泛型别名传入不同的字符串字面量类型，从同一份 JSON 中读取字段定义，验证各实例只得到对应字段。交换跨文件类型名查询和实例求值的顺序，确认资源中的名称不会成为项目声明。添加显式 meta 别名后验证可直接跨文件使用，撤销别名后再次求值不能恢复该声明。保留 `@declareclass` 的字面量候选与动态名称对照。
- [x] 配置模板已移除 `Lua.runtime.special`。[测试加载器](../../test.lua#L62)用 `ModName` 表达模块名交互。[自定义加载函数](../../test/feature/definition/init.lua#L490)覆盖声明模块返回类型和仅声明模块名两种方式。
- [ ] 按[自定义函数的调用行为](./v4-design.md#自定义函数的调用行为)核对文档及配置补全。保留、修改或移除旧配置，比较签名、跳转、返回类型和断言收窄。
- [x] [匿名类型](../../test/vm/type-value.lua#L1310)已验证递归、共享节点、复用与冻结后拒绝改写。[字段回退](../../test/vm/type-value.lua#L1350)已覆盖原表优先、假值、可选字段、原型成员和 [setmetatable 的实例身份](../../test/vm/type-value.lua#L1479)。
- [ ] 按[字段回退类型](./v4-design.md#元编程构造字段回退类型)对照标准库和自定义函数，比较表值与函数形式的 `__index`，核对显式交集不变、调用不会向实参回写后备字段。
- [ ] 按[字段回退规则](../../openspec/specs/vm-field-lookup/spec.md#requirement-普通读取按原表优先的顺序查找字段)验证同名字段类型冲突、`false`、确定缺失、可空字段和未完成查询。核对类型相容、悬浮、补全去重及[定义位置](../../test/feature/definition/special.lua#L221)。覆盖自引用元表和循环回退，检查查询终止及交换查询顺序后的结果。
- [x] [分开保存元表与字段回退来源](./v4-design.md#元表与普通字段回退分开建模)。[查询与运算](../../test/vm/metatable.lua)区分真实元表、保护值、原始读取和运算元方法。元表自身不授予普通赋值的类身份。[实例身份](../../test/vm/type-value.lua)和[索引回调键](../../test/feature/hover/stdlib.lua)沿用已有规则。
- [x] [实例推断测试](../../test/vm/type-value.lua)验证[通过 `setmetatable` 推断实例类型](./v4-design.md#通过-setmetatable-推断实例类型)。类表自引用和独立元表指向同一类表都能满足非 `shape` 类要求，原实参保持原类型。字段相同的普通后备表不能提供类身份。已覆盖工厂原型、构造重载和别名写入。
- [ ] 对照[显式声明返回类型的工厂](../../script/tools/priority-queue.lua#L71)验证调用方取得声明的实例类型。
- [x] [原始读取](../../test/vm/type-value.lua#L1394)已验证 `rawget` 保留假值，仅存在于后备表的字段返回空值。[签名写入](../../test/vm/signature-writes.lua#L160)已验证忽略 `rawset` 的返回值后，别名的字段补全和读取会更新。
- [x] [原始读取](../../test/vm/type-value.lua)覆盖可空字段、联合分支、宽泛表和未完成查询。补入或撤回依赖后重新判断，未完成不算缺失。
- [x] [签名写入](../../test/vm/signature-writes.lua)覆盖忽略 `rawset` 返回值、跳过 `__newindex`、别名与工厂实例隔离、条件写入和清空字段。[悬浮与补全](../../test/feature/hover/stdlib.lua)验证不同查询顺序。未模拟任意 `__newindex` 函数。共享全局名的查找与跳转见[跨文件验收](#调用写入的跨文件全局声明)。
- [ ] 在不依赖 `OnTransformAst` 的条件下，按[扩展设计](./v4-design.md#扩展范围)核对类工厂、参数注解和字符串决定回调参数字段的用例。区分元编程和 meta 声明已覆盖的能力与仍缺少的能力，验证手写注解的优先级及跳转、重命名的源码位置。

## 第三方库配置的工作区信任

- [ ] 插件端对照 `08941a0`，将 `Lua.workspace.userThirdParty` 加入 `capabilities.untrustedWorkspaces.restrictedConfigurations`，验证打包后的清单。
- [ ] 恢复第三方库配置时独立核对客户端信任状态。对照 v3 的 `test/tclient/tests/library-trust.lua`，受限模式只用内置 JSON，跳过外部目录及 Lua 配置。初次加载和配置刷新都不能弹窗或自动应用外部设置。验证显式授权、拒绝、非布尔授权、仅传旧标志以及不管理信任的客户端。

## 已声明字段的实例收窄

- [x] 实现[普通字段的函数内收窄与 narrow 属性](../../openspec/specs/class-fields/spec.md#requirement-按实例收窄字段的读取类型)。用同类不同实例、连续更换子类、跨文件多处赋值、来源撤回和访问器转换验证读写边界。核对悬浮、补全、诊断与 DM44 的计算和内存成本。

## 普通表字段的可选与可空写法

- [x] 统一[可选和可空字段](../../openspec/specs/class-fields/spec.md#requirement-普通表字段的可选与可空写法等价)在赋值、传参、返回和缺失字段检查中的行为。覆盖直接构造和已有表，核对其他必填字段与非空错误类型仍报告。复查 DM44 中 ElkReporter 的调用。

## 公开结构的来源成员

- [x] 实现[公开结构的来源成员检查](../../openspec/specs/class-fields/spec.md#requirement-公开结构按来源的公开成员检查)。验证冒号方法、推断字段、可选字段类型冲突、非公开成员和分方向的访问权限。复查 DM44 中 EvilsoulPopupUI 的传参，区分同一行另一个可空实参的诊断。

## 函数签名不匹配的诊断信息

- [x] 对照 DM44 的 mover.lua 第 196 行。检查可空回调字段的赋值诊断能否展开两边的参数签名，明确指出原回调接收移动器和单位，新回调接收单位 ID。保留现有类型检查。

## 赋值诊断的位置

- [x] [赋值错误的范围](../../openspec/specs/diagnostic-configuration/spec.md#requirement-赋值诊断定位到出错的值或键)按出错原因选择右值、禁止的键或只读字段。保留构造式的内层错误路径，覆盖多个赋值目标与别名诊断码。
- [x] [记录字段比较展开别名](../../openspec/specs/class-fields/spec.md#requirement-记录字段按别名展开后的类型比较)。对照内联声明、别名和已有表，验证带 `never` 兜底的嵌套记录、可选字段、联合别名、访问器和递归泛型。

## 动态字符串与字面量重载

- [x] 按[字面量重载的严格检查规则](../../openspec/specs/luacats-function-signatures/spec.md#scenario-仅有字符串字面量重载时严格检查动态名称)改善无匹配时的提示。DM44 的 y3/util/object.lua 第 63 行传入普通 string，y3/meta/event.lua 为 Game.event 声明了 218 个字面量重载。保留不匹配警告，避免提示只有“游戏-初始化”可用。覆盖已知字面量、拼错的字面量、动态字符串以及显式通用重载。

## DM44 悬浮展示

- [x] 修复计时器说明文字被放大加粗的问题。截图为 `y3.ltimer`，复现于 game2/ts_lib/manager/ApiManager2.lua 第 199 行。另在 game2/ts_lib/lualib_extend/bezier_trajectory.lua 第 252 行核对了 `y3.timer`。Markdown 悬浮在说明段落后紧接一行 `---`，导致末段被解释成二级标题。分隔段落时留出空行，验证多行说明、单行“玩家”、代码块与纯文本响应。
- [x] 排查 `LOCAL_PLAYER` 实例的悬浮内容。ApiManager2.lua 第 198 行实测类型为 Player，出现两条带参数的类调用签名、三条重复的无参签名，类预览还列出 LOCAL_PLAYER 自身。对照 global_main.lua 第 34 行的赋值与 y3/object/runtime_object/player.lua 的类重载，核对实例、原型、继承重载及字段来源，保留真正可调用的实例签名。

## 断言中的类型守卫与回调的非空契约

- [x] 覆盖带真值断言的局部函数和标准库声明、字面量比较、布尔守卫、字段写入和重绑。验证联合别名差集保留未排除的成员。utility 的序列化测试在 Insiders 中从 8 条警告降至 0 条。

## 命名类的断言收窄

- [x] 核对现有 `@narrow` 对命名类的正常返回收窄。独立 LSP 用例中，Summon 继承 Unit，稳定局部函数的形参 u 声明为 Unit，并用 `@narrow u Summon` 约束实参。直接调用后读取实参，原类型为 Unit、Summon 或 any 时悬浮均为 never。检查命名类型解析与交集计算，避免错误的 never 掩盖后续诊断。此项只涉及已有断言语义。

## 条件赋值与悬浮

- [x] [单次条件赋值](v4-design.md#条件赋值与关联悬浮)支持在真值路径反推稳定局部变量。验证提前返回、分支合流、重复写入、闭包改写、循环重入及编辑撤回。双向悬浮在 utility 的 `doctor.lua` 实测。
- [x] 赋值目标展示新值，覆盖形参、局部变量、交换赋值、左侧下标读取、多返回值和缺位补空。

## 调用结果与参数的关联收窄

- [x] 对照[三种声明与方法判断](v4-design.md#从调用结果反推实参类型待评估)重新评估 `type`、`type2`、`type3`。核对直接调用、稳定局部保存结果、别名展开、空值与字符串标签的区别、LuaJIT 的 `cdata`、比较补全及重绑失效。复核标准库选型前保留现有声明。
- [x] 保留 [Unit.is 的泛型索引演示](v4-design.md#泛型索引演示候选)，供类型系统文档或发布演示选用。展示不同接收者得到的布尔字面量集合。若用于 `class.isInstanceOf`，先验证反引号泛型、继承、空值、未知类名与动态字符串，确保所有合法调用都返回布尔类型。
- [x] 验证现有声明能否同时覆盖 `getType`、带标签参数的 `is` 和布尔方法 `IsSummon`。覆盖冒号与显式传入接收者、联合与开放基类、单向保证、宽返回重载、动态标签和未命中调用。核对已有命名类交集问题，记录大型重载集及映射的耗时、内存。暂未决定新增语法。
- [x] 回到 DM44 的 `MonsterActor.lua` 第 10、20 行，分别核对 `IsSummon` 之后的技能 ID 和 `IsMercSummon` 之后的配置 ID。区分直接方法判断和包装函数的效果，不能因技能 ID 不符排除召唤物。

- [x] 接入[保存调用结果后的类型守卫](v4-design.md#保存调用结果后的类型守卫)和双向悬浮。覆盖自定义分类函数、标签自身的收窄、标签比较方向、提前返回、重绑与编辑撤回，并在 utility 的 `doctor.lua` 验证。

[隔离原型的结果](v4-guard-20261219.md)覆盖以上调研。后续接入了[直接调用的字面量重载反推](v4-design.md#字面量重载的基础类型守卫2026-12-19)。保留标准库重载。大型签名集的构造优化仍留在预研范围。

- [x] [单参数守卫和类联合](../../test/vm/type-guard.lua)使用同一套布尔索引映射。三个签名判断函数采用 `Is`，移除 81 处强转，分别验证单签名和重载集合。
- [x] [局部变量成对赋值](v4-design.md#局部变量成对赋值2026-12-25)验证循环退出、提前返回、多重赋值、嵌套闭包、右侧可空和假值，以及分支、重写和循环内重新声明的反例。
- [x] [实例表对外开放](v4-design.md#实例表对外开放2026-12-25)覆盖直接和局部挂接、跨文件索引、显式约束、读点覆盖清空、撤回与缓存释放。
- [x] [从实例表的动态写入推测元素类型](v4-design.md#从实例表的动态写入推测元素类型2026-12-29)覆盖回调捕获、跨方法写入、多个类型合流、键与绑定隔离、清空、撤回、补全、悬浮、跳转和显式类型的诊断对照。
- [x] [真值键的动态索引](v4-design.md#真值键的动态索引2026-12-25)已核对同键读写、固定假值键和嵌套表迭代，DM44 的 `FindAbility` 保留可空技能类型。
- [x] [跨方法写入与固定下标读取](v4-design.md#跨方法写入与固定下标读取2026-12-25)覆盖整数和字符串下标、不同接收者、可空声明、清空、覆盖与编辑撤回。
- [x] [闭包用形参读取外层空表](v4-design.md#闭包用形参读取外层空表2026-12-25)覆盖唯一直接调用、条件初始化、显式空值、不同键、不可达写入、别名清空和编辑撤回。
- [x] [局部包装函数的单向守卫](v4-design.md#局部包装函数的单向守卫2026-12-25)覆盖附加条件、原参数绑定、递归、重绑、反向查询和编辑撤回。验证调用方只有在成功分支能访问子类字段。
- [x] [模块常量与全局类表的成员](v4-design.md#模块常量与全局类表的成员2026-12-25)覆盖固定键、提前调用、动态键、整表传出和根表与子字段赋值检查。
- [x] [返回对象的非空字段](v4-design.md#返回对象的非空字段2026-12-25)覆盖共同返回路径、不同调用、别名更新、可变参数、跨文件撤回，以及类与记录求交后的字段补全、赋值与继承。
- [x] [按类名和标签判断对象类型](v4-design.md#固定标签和类名的双向守卫2026-12-23)。全局 `Is` 和类库 `isInstanceOf` 使用同一套泛型索引反推。已核对单向与双向保证、反引号默认值、空键、跨文件别名撤回、子类、动态标签及两端工程诊断。

- [x] 单独修正调研中复现的[类型索引空键](../../openspec/specs/ast-snapshot/spec.md#scenario-类型索引保留显式的空类型键)正向求值，保留运行时表的查找规则。
- [x] [正向判断与显式注解冲突时收窄为 never](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#scenario-正向类型判断与输入注解冲突)。[类型守卫回归](../../test/vm/type-guard.lua)对照反引号泛型、普通形参、局部、字段、联合类型和分支合流。
- [x] [宽泛表赋给普通类](../../test/feature/diagnostic/class-return.lua)覆盖未注解参数、`any` 经表判断、显式 `table`、无关类和结构已知的表。[类型比较](../../test/vm/type-compatibility.lua)区分相容性与严格子类型。
- [x] [反引号模板与固定分支组成联合](../../openspec/specs/ast-snapshot/spec.md#scenario-联合形参中的类型名模板)。按 utility 早期 `M.new` 签名验证类或构造函数返回值，并覆盖传表、字面量、已知字符串变量、模板前缀、类型诊断与成员跳转。

## 方法内的实例缓存和条件判断

- [x] [重复调用时读取实例缓存](../../openspec/specs/ast-snapshot/spec.md#scenario-同一方法先读取再填充实例缓存)。覆盖读前重建、清空、不同对象、键类型和显式可空声明。
- [x] [局部条件变量重新赋值](v4-design.md#局部条件变量重新赋值2026-12-25)按真假分支分别验证写入，覆盖条件保护、错误赋真、循环回边、重复赋值、编辑撤回和回溯上限。
- [x] [局部条件变量的关联收窄](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#requirement-局部条件变量保留初始化时的判空事实)。核对组合条件、判断前后重赋值、闭包和循环回边。见[可空缓存的对照](../skills/luals-server-dev/references/facts/eval-context.md#同一方法先读后写实例缓存)。

## 普通表的稳定局部键

- [x] 按[稳定局部键规则](../../openspec/specs/ast-snapshot/spec.md#scenario-同一稳定局部变量作为普通表的键)修复[函数签名与类实例键的读取](../skills/luals-server-dev/references/facts/narrowing.md#函数签名与类实例作为动态键2026-12-19)。覆盖重复写入、清空、遮蔽、重绑、闭包写入、分支绕过和不同键可能相同的情况。复核 DM44 的 NPBehave/tools/util.lua 第 22 行，区分缓存值丢失和回调声明的相容性。对比固定键与大量动态写入的耗时和内存。

## 显式表类型的写入诊断

- [x] 补齐[数组、字典和普通记录的写入检查](../skills/luals-server-dev/references/facts/type-check.md#显式表类型的写入检查2026-12-19)。针对有明确声明且键能确定命中约束的写入，复用赋值相容性检查。覆盖固定和动态键、类字段里的容器、直接表构造和已有表，避免把推断出的普通表初值当成永久写入约束。核对只读、访问器和 `never` 兜底的既有行为，比较项目诊断数量、耗时和内存。
- [x] 验证[数组与字典的删除规则](../../openspec/specs/class-fields/spec.md#requirement-显式表类型的元素写入与删除)。三项连续数组从头依次写入 `nil`，每一步都不报警。覆盖单独删除中间项、直接清空末项、倒序循环删除、动态下标、可空元素和整数键字典。检查删除后旧的非空事实失效，写入非空错误类型仍报警。复查 `script/class.lua` 的初始化调用列表和 DM44 的 y3/tools/gc.lua。

## 一层固定字段和下标的判空诊断

- [x] 按[判空范围](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#requirement-判空诊断覆盖一层固定字段和下标)补齐[连续访问漏报](../skills/luals-server-dev/references/facts/type-check.md#连续访问中的可空接收者2026-12-19)。核对直接访问与局部中转、隐式 self、固定字符串及数字下标、可空函数调用、判空与失效、可选链及未完成求值。多层字段、动态键和调用结果暂不扩大检查。复扫 DM44 清理副本，按来源检查新增警告，对比诊断耗时和内存。
- [x] 验证[字段值未决时保留接收者](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#scenario-已找到但尚未求出值的字段不排除接收者)，覆盖计数器递归写入、其他标签、可空字段和增量更新。
- [x] [普通调用后保留固定字段非空性](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#scenario-普通调用后连续读取字段)。覆盖同一表达式、显式传入接收者、字段补值、可选调用、写入签名、闭包重绑和稳定局部函数的直接写入。单独验证子类与字面量的失效，复查 DM44 控件的连续读取。
- [x] 复查 [DM44 固定字段和回调](../skills/luals-server-dev/references/facts/narrowing.md#dm44-固定字段和回调的判空复核2026-12-19)中同一函数内的 15 处判空。核实真实写入签名，区分父表和子项写入，覆盖分支补值、循环入口和回边。同步回调的 9 处见下一项。
- [x] 支持[延迟回调形参](../../openspec/specs/luacats-function-signatures/spec.md#requirement-延迟执行属性绑定到形参)和默认内联回调的字段判空，保留异步传播约定。核对块注解、函数类型、两种方法调用、可选调用、重载与悬浮签名。复扫 DM44 固定副本的 9 处回调。
- [x] 将[一级固定字段收窄](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#scenario-全局表的一级固定字段)扩展到默认环境的全局表。内联回调也可沿用调用前的非空赋值。核对整表替换、环境重绑、延迟形参和 DM44 拖拽回调的两个独立字段。
- [x] 支持[读取来源声明](../../openspec/specs/luacats-function-signatures/spec.md#requirement-签名声明首个返回值的字段来源)。为 `rawget` 声明 `@reads`，验证同名遮蔽、别名、补值、连续判断、撤回声明和 DM44 自定义事件。
- [x] 将 `@reads` 迁移到[方括号写法](../../openspec/specs/luacats-function-signatures/spec.md#scenario-以泛型或字面量指定读取键)。同步解析器、签名绑定、标准库 `rawget`、文档和测试。验证形参键、同名固定字符串键和找不到形参的情况。
- [x] 统一读取和写入的键类型，读取从形参键迁移到泛型键，单键写入兼容记录形式。同步标准库和四个独立声明基础库的 Addon。见[键类型测试](../../test/vm/signature-keys.lua)。
- [x] 未写 `@return` 时，从 `@reads` 推断一个返回值。[签名测试](../../test/vm/signature-writes.lua)覆盖调用读点、后备字段和显式返回优先，[悬浮与签名帮助](../../test/feature/partial-signature.lua)验证连续调用独立。
- [x] 核对 DM44 计时器与排行榜回调。闭包补值跨调用时核实所有重赋值来源，表构造器的非空性独立于成员求值。覆盖清空、可空工厂、未知值和第二返回槽。
- [x] 核对[子类对可选方法的实现](../skills/luals-server-dev/references/facts/type-check.md#子类实现基类可选方法2026-12-19)。区分方法本身与其返回值的可空性，验证条件定义、主动清空、跨文件撤回及基类读点。
- [x] [类字段直接清空只影响当前读点](../../openspec/specs/ast-snapshot/spec.md#scenario-类字段直接清空只影响当前读点)。替代早先限定同方法无条件覆盖的规则。检查实例隔离、跨文件读取、条件清空、重新赋值、可空返回值和显式可空声明。

- [x] [不可达语句中的判空](../skills/luals-server-dev/references/facts/narrowing.md#不可达语句中的判空2026-12-19)与置灰共用控制流结果。独立检查嵌套函数体和标签跳转，验证关闭置灰时的结果。
- [x] [不可达语句的运行时语义诊断](../skills/luals-server-dev/references/facts/narrowing.md#不可达语句的运行时语义诊断2026-12-24)在推送前按语句过滤，覆盖单文件和工作区诊断，保留语法及注解检查。

## DM44 判空与构造签名待讨论（2026-12-19）

下面是固定副本的行号和未决问题，不代表要放宽诊断。各组按实际诊断位置统计。

- [x] [未声明实例字段](v4-design.md#未声明实例字段的局部可空性2026-12-19)的可空写入保留局部检查，其他方法默认按初始化成功读取。`UIBase.lua` 第 11、13 行的 `m_rootUI` 在 51 个文件中的 363 条判空已消失。`CBaseUnit.lua` 第 43 行显式声明 `_cfg` 可空，故 `MonsterActor.lua` 的 56 条与 `NpcActor.lua` 的 2 条继续检查。
- [x] [私有方法的字段判空](v4-design.md#私有方法的字段判空2026-12-19)维持现状。`y3/game/core_object_event.lua` 的 `event` 补齐字段后调用 `core_subscribe`，第 97 行仍按第 5 行的显式可空声明检查。
- [x] [接收者基础类型守卫](v4-design.md#字面量重载的基础类型守卫2026-12-19)。只在内存文档中为 `IsHero` 添加字面量重载后，`CBaseUnit.lua` 第 1144 行的 `self` 收窄为英雄，补全提供子类方法，`GetFirstCounterAttackTarget` 的判空消失。撤回重载后恢复。
- [x] 2026-12-24 接入[形参写入规则](v4-design.md#按形参区分字段补充与收窄失效2026-12-24)。复查变参、重载、跨文件签名切换和 DM44 队列。
- [x] 2026-12-19 的[队列长度判断](v4-design.md#队列长度判断在普通调用后失效2026-12-19)当时维持现状，普通调用后需要重新证明非空，不增加 `@pure`。`AchievementBroadcastUI.lua`、`sync.lua`、`game.lua` 共保留 6 条判空警告。
- [x] [构造签名按目标方法转发](v4-design.md#构造签名以转发的目标方法为准2026-12-19)。`y3/演示/第三方/行为树.lua` 第 27、30、36 行的三条多余参数来自 `Sequence` 与 `Selector` 的单参数 `__init` 声明，归为项目问题。保留诊断，不修改项目。
- [x] [拖拽字段分别判空](v4-design.md#独立声明的可空字段分别判空2026-12-19)。`CBaseUIComponent.lua` 第 89、102 行只检查了第一个拖拽字段，保留第二个字段的两条参数警告。不引入字段关联注解。
- [x] 弹窗回调沿用[既有回调规则](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#scenario-内联回调中的固定字段判空)。`CUIConfirmWindow.lua` 第 245、253 行保存未标 `(deferred)` 的回调，四处访问按默认规则沿用外层判空，延迟执行时可能漏报。
- [x] [匿名记录的必填字段](../../openspec/specs/class-fields/spec.md#scenario-字典的值为匿名记录)维持严格检查。`MallMgr.lua` 中向字典写入空表的 6 条赋值警告保留。货币变更回调只在特定分支写入 `scores`，也不保证补齐 `owned`。
- [x] [实例字段的原型默认值](v4-design.md#实例字段的原型默认值2026-12-19)。`y3/tools/log.lua` 第 135 行读取可空选项覆盖的时钟时回退到原型。验证清空、覆盖、多返回值、跨文件撤回、显式可空声明和初始化提示。
- [x] [覆盖前保存原型方法](v4-design.md#覆盖前保存原型方法2026-12-19)。核对 DM44 粒子工厂的旧方法和包装后调用的悬浮与跳转。覆盖同文件连续写入、跨文件更新、延迟读取及显式签名复用。

## 大工作区首诊与交互

- [x] 在同一份 DM44 副本上[复测诊断、补全与内存](v4-perf-20261219.md)。保留打开文档的独立刷新。核对并行任务的版本、撤回、关闭和内存上报。
- [x] 汇总工作区的模块引用，再发布相关诊断。覆盖普通与别名调用、禁用检查的文件、辅助线程、单文件复查、CLI 和持续会话。
- [x] [预研一万文件工作区](v4-10k-20261219.md)。覆盖三种文件密度、多个在途请求、只读 VM、按需恢复、磁盘损坏及改版失效。记录计算和内存取舍，未启用跨进程持久缓存。
- [x] [空闲回收时请求补全](v4-perf-20261219.md#空闲回收时请求补全)。在压缩和 Lua 回收两个阶段让出执行机会，验证任务到达、同一毫秒补调、关闭、再次空闲及无系统堆接口的情况。
- [x] [单文件请求与首诊并行补查模块引用](../../openspec/specs/workspace-context/spec.md#scenario-打开的文件已在补查模块引用)。核对回调转发、同名与别名加载、取消、编辑和前台接手。辅助线程回收策略同时对照 DM44 与一万文件样本。
- [x] [工作区报告重拉](v4-10k-20261219.md#工作区报告重拉)分批读取旧结果编号，验证等价 URI、删除、取消与重试。
- [ ] 性能研究由另一位 Agent 独立接手，功能侧不再推进性能实验。见[性能交接](v4-perf-handoff-2026-12-19.md)和[复杂对象首次补全超过 100 毫秒的复现](v4-perf-20261219.md#打开文档后的首次补全)。提前建图仅为原型。若以后重启冷数据试验，优先保留高频依赖并设置恢复预算。
- [ ] 暂缓针对现有多线程调度的排查。VM 架构调整时复核[类工厂未完成与字段缓存](../skills/luals-server-dev/references/facts/classes.md#类工厂未完成与字段缓存2026-12-19)。在同一诊断线程内改变文件求值顺序，并对照串行与并行结果，确认 different-requires.lua 的 diagnosticRevision 均能找到。

## 服务启动的线程通道

- [x] [区分同名通道与通知事件未建成](../../openspec/specs/workspace-context/spec.md#scenario-通知事件未建成时有限重试)。覆盖日志、文件和标准输入输出工作线程及辅助诊断的创建路径。真实重名时保留已有消息，模拟临时失败、其他错误和重试上限。
