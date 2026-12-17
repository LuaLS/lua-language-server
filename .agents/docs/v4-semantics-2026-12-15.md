# V4 语义盘点（2026-12-15）

本文保留实施前的盘点，以 `ffcbbcdf6` 为基线。后续实作、测量和剩余边界见[本轮试用记录](./v4-trial-2026-12-15.md)。用于安排下一轮语义工作，逐项验收条件保留在 [V4 任务清单](./v4-tasks.md)。[当晚交接](./v4-handoff-2026-12-15.md)之后，协程计时与静态写入候选筛选已落地，见[计时验收](./v4-tasks.md#性能统计与调试)和[冷启动对照](./v4-tasks.md#冷启动时的前台请求)。

**建议先统一元编程的名字查找。** 目前同一个名字在注册实参、运行正文和编辑器中可能指向不同声明。先让三处选择一致，再补跨块类型检查，才能明确一条调用应该检查哪个签名。类、泛型和签名写入已有主路径，优先补下表中的反例。

本文区分现行测试直接断言的行为、读源码确认的差异、尚需验证的组合及待决定的取舍。单条断言只覆盖相应行为。没有复现过的边界不计为故障。以下顺序是排查建议。

## 源码可确认的实现差异

### 1. 共享函数和常量可能选中不同声明

[共享声明的验收要求](./v4-tasks.md#共享函数与常量)规定先按可见范围选择名字，再判断它能否用于当前位置。[注册器](../../script/metaprogram/registry.lua#L140)在求注册实参时只找常量，[正文查找](../../script/metaprogram/registry.lua#L260)先找函数再找常量。[同层冲突](../../script/metaprogram/registry.lua#L243)也按两种声明分开检查。

- 文件私有常量与可见的全局共享函数同名时，正文可能越过私有常量。把可见性反过来，注册实参可能越过私有函数，错误采用全局常量。
- 验收时交换声明种类、文件加载顺序和撤销顺序。注册、执行、补全、悬浮、定义必须选中同一来源。选中的函数不能用于静态实参时，应在引用处报错。同层异种重名的两处声明都要收到警告。

### 2. 宿主名字优先级及显式访问

[元编程环境](./v4-design.md#元编程环境)要求局部绑定优先，其后是共享声明和宿主 API。[运行环境](../../script/metaprogram/runtime.lua#L46)先把宿主值放进环境表，缺键时才查共享声明。[编辑器](../../script/metaprogram/editor.lua#L106)先添加宿主标签，再用共享名字覆盖。运行时和编辑器都缺少按入口提供的显式 `api` 表。

- 用同名的 `callsWithTag` 共享函数验证裸名选择用户实现，显式访问选择宿主实现。撤销用户声明后，裸名恢复宿主绑定。
- 现有共享函数环境已排除 `push`。还需覆盖跨两层共享函数调用时，只有缺少所需能力的入口收到诊断。验证同名局部变量、参数和可选调用不会误报。见[注册与缓存](./v4-tasks.md#注册入口和缓存)。

### 3. 元编程块内的类型检查

[块头解析](../../script/parser/metaprogram.lua#L105)保留参数文本和名称。[编辑上下文](../../script/metaprogram/editor.lua#L81)为每个块单独发布正文，参数和共享函数主要以显示标签加入候选。[编译](../../script/metaprogram/registry.lua#L69)和[诊断入口](../../script/metaprogram/providers.lua#L99)已处理语法、注册、运行错误和规则贡献。尚未接通独立元编程 Scope 下的跨块类型绑定和普通类型诊断。

- [编辑测试](../../test/feature/meta-editor.lua)已覆盖局部变量、形参、共享函数、常量的可见性及部分跳转。还需让共享函数在跨文件调用处保留推断或声明的多返回签名，检查返回类型、数量、实参及 `push` 的类型。
- 以同一文件的普通代码和两个相邻块为对照，核对 Lua 版本、沙盒标准库、同名类型、块内抑制和原文件定位。修复实现后诊断应撤回。详见[环境验收](./v4-tasks.md#元编程环境与作用域)。

### 4. 错误来源和调试位置

[注册块](../../script/metaprogram/registry.lua#L78)和 [Custom Alias](../../script/metaprogram/runtime.lua#L151)仍使用固定的编译来源名。[回调失败](../../script/metaprogram/runtime.lua#L122)从消息中取出行号，再由当前入口换算。[基础测试](../../test/feature/metaprogram.lua)已有错误和缓存清理断言。跨文件共享函数出错时，单凭该行号无法区分定义文件、调用块和同名文件。

先核对跨文件调用的实际报错处、关联位置和旧诊断撤回。原文件断点、调试钩子与执行预算另按[热更新与异常](./v4-tasks.md#热更新与异常)验收。

### 5. 跨文件诊断重算范围

[文件诊断](../../script/feature/diagnostic/file.lua#L82)复用时比较文档版本和 VM 代次，[工作区诊断](../../script/feature/diagnostic/scope.lua#L104)收集 URI 后逐文件检查。[入口缓存](../../script/metaprogram/runtime.lua#L89)已有 `fileOnly` 隔离和[跨文件读取限制](../../script/metaprogram/resources.lua#L135)。[求值缓存](../../script/vm/value-cache.lua#L105)也能保留部分不受影响的结果。这些机制尚未记录跨文件语义查询的反向依赖。

这是缩小重算范围的优化。分别用外部签名改变返回数量、纯本地规则、传递依赖、循环和新增定义等场景对照全量重算。只有结果一致时，才比较少检查的文件数、编辑延迟和 GC 后堆占用。见[原设计](../../openspec/changes/rewrite-ast-vm/design.md#诊断依赖与失效)。

## 已有回归和剩余验收

表中现有断言来自 [VM 套件](../../test/vm/init.lua)、[功能套件](../../test/feature/init.lua)和[项目测试](../../test/project/init.lua)。右侧是还需逐项核对的边界，具体条件沿用任务清单。

| 主题 | 已有实现和断言 | 剩余验收 |
| --- | --- | --- |
| 基础语义与控制流 | [注解与值](../../test/vm/evaluation.lua)、[运算符](../../test/vm/operator.lua)、[流分析](../../test/vm/flow.lua)、[收窄](../../test/vm/narrowing.lua)、[缓存](../../test/vm/cache.lua)均有当前入口。幂运算同时断言值和浮点类型。 | 旧测试迁移已对账。遇到旧例差异时按具体规则复核，保留 LuaJIT 整数和表键的独立限制。 |
| 环境与普通诊断 | [环境诊断](../../script/feature/diagnostic/providers/undefined-global.lua#L93)已按绑定产生 `undefined-env-child`，[测试](../../test/feature/diagnostic-vm.lua#L8017)含重绑与抑制。 | 核对多路径和跨文件引用。其余诊断迁移与枚举补全见 [LSP 清单](./lsp-restoration-tasklist.md)。 |
| 类身份与构造 | [相容性](../../test/vm/type-compatibility.lua#L627)区分普通类与 `shape`。[诊断](../../test/feature/diagnostic-vm.lua#L9227)区分嵌套构造和已有表。[同名字符串](../../test/feature/diagnostic-vm.lua#L5008)传给空类形参会报错。 | 交换赋值、传参和返回位置，撤销 `shape` 后与重载对照。补非空类、局部字符串和允许字符串的联合类型。 |
| 基础类型与泛型 | [相容性断言](../../test/vm/type-compatibility.lua#L565)用 `canCast` 验证同级 ID、读写方向、未用于字段的实参、函数成员、递归、继承转发和跨文件替换父类。[排除字符串](../../test/vm/narrowing.lua#L2294)保留派生类身份。 | 检查赋值、传参和返回值处的诊断及悬浮，交替查询不同实参后重复比较。成员检查成本已有[对照数据](./v4-tasks.md#对照测量)。 |
| 属性与原型 | [读写和只读](../../test/feature/diagnostic-vm.lua#L9187)覆盖互补声明、私有写入、父类写入、构造与方法赋值。[原型](../../test/vm/class-factory.lua#L65)和[跨文件实例](../../test/feature/class-factory.lua)已有查询断言。[导出检查](../../script/vm/field.lua#L1766)跳过访问属性。 | 交换读写声明顺序，核对别名读取、两个方向的跳转、导出时混合缺字段。把实例字段移到原型再撤销，检查联合和查询顺序。 |
| 简单泛型和唯一读点 | [函数上下文](../../test/vm/function-context.lua#L43)覆盖单次使用、增加第二处再撤销、回调和稳定转发。[声明悬浮](../../test/feature/hover.lua#L591)已有具体参数和返回类型。 | 在同一编辑序列交换调用处悬浮、参数悬浮、补全和诊断的查询顺序，与新建 VM 比对。补重绑、转存、歧义和循环依赖。 |
| 签名写入 | [对象写入](../../test/vm/signature-writes.lua#L37)覆盖别名、覆盖、分支和重绑。[跨文件候选](../../test/vm/signature-writes.lua#L98)覆盖无关调用不建流图、声明增删、遮蔽、定义和补全。 | 多个形参指向同一对象、复杂循环、未完成的签名、真实 `__newindex` 及反序发布。对照首次查询的类型、跳转、补全和缺名诊断。 |
| 类型名与标准库 | [跨 Root 查找](../../test/project/type-visibility.lua#L176)检查本地优先、用户别名联合、两处来源和内置回退。[自定义加载函数](../../test/feature/definition/init.lua#L490)通过声明表达行为。 | 复核共享文件切换时的悬浮和跳转、重命名保护、旧配置残留、按工作区禁用或弃用单个函数后的缓存隔离。 |
| 匿名类型与字段回退 | [递归与冻结](../../test/vm/type-value.lua#L1310)和[回退](../../test/vm/type-value.lua#L1350)覆盖共享节点、拒绝改写、原表优先、保留假值、原始读取和实例身份。 | 核对同一资源的不同类型参数、未完成查询与确定缺失、可空字段、两层成员的悬浮、补全去重和定义来源。 |
| 元编程查询与资源 | [实参展开和标签](../../test/feature/meta-calls.lua#L110)、[跨文件关联与过期节点](../../test/feature/metaprogram.lua#L287)、[等待读取及取消](../../test/feature/meta-resources.lua#L59)都有断言。 | 核对显式空值与越界、外部签名变化、旧回调恢复后写缓存，以及资源变化与增量保留求值缓存叠加时的结果。 |

## 规格与当前实现的差异

[快照规格](../../openspec/specs/ast-snapshot/spec.md#L100)、[已确认的范围](../../openspec/changes/rewrite-ast-vm/design.md#L1143)和[签名实现](../../script/vm/signature.lua#L118)都以固定返回槽直接声明的 `never` 判断不正常返回。[收窄测试](../../test/vm/narrowing.lua#L1634)覆盖稳定局部目标、别名、重绑、混合重载、可选返回和变参尾槽。

[不正常返回规格](../../openspec/specs/noreturn/spec.md#L9)、[分支收窄规格](../../openspec/specs/narrowing/spec.md#L128)和[局部判空规格](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#L89)仍引用旧的 `@noreturn`。旧标记已取消，不列为待恢复功能。未注解包装函数的终止推断在[当时的验收范围](../../openspec/changes/rewrite-ast-vm/tasks.md#L60)之外，需与注解迁移分开核对。严格校验通过也不能排除这种跨规格差异。

## 需要选择或暂缓的事项

- **新增定义引起的失效**在盘点后已确定采用[名称查询反向依赖](./v4-design.md#名称引用与增量失效)，包括未命中的查询。无声明时也允许查找引用。具体哪些诊断适合缩小重算范围仍需评估。
- **待评估的成本**包括按来源合并跨函数和跨文件的推断缺口、将内置诊断迁到公共查询接口，以及常量表的 GC 开销。见[诊断与调用查询](./v4-tasks.md#诊断与调用查询)和[共享函数与常量](./v4-tasks.md#共享函数与常量)。
- **已确认暂缓的方向**包括从字段操作生成约束、高阶回调联合求解、普通函数专用原型返回注解、独立插件和 AST 转换。见[函数设计](./v4-design.md#函数签名与唯一读点)、[原型备忘](./v4-design.md#普通函数返回原型的备忘)及[扩展范围](./v4-design.md#扩展范围)。不列入当前语义缺口。

## 复核路径

本次在 Windows 的 server 根目录用仓库宿主执行下列命令。五组定向测试和全量套件通过，21 份主规格通过严格校验。全量日志确认表中引用的 VM、类型可见性、悬浮、类工厂、诊断及元编程套件实际执行。规格校验只检查规格结构。本次没有新增探针，也未复测编辑器实机、其他平台和长期性能。

```powershell
bin\lua-language-server.exe --test vm.type-compatibility --mem-limit=2
bin\lua-language-server.exe --test vm.function-context --mem-limit=2
bin\lua-language-server.exe --test vm.signature-writes --mem-limit=2
bin\lua-language-server.exe --test feature.meta-editor --mem-limit=2
bin\lua-language-server.exe --test tools.facts --mem-limit=2
bin\lua-language-server.exe --test --mem-limit=2
openspec validate --specs --strict --no-interactive
```
