# V4 设计

从这里查阅当前架构和已确认的取舍。可验收行为按能力直接维护在[主规格](../../openspec/specs/)，实际完成情况见[任务清单](./v4-tasks.md)与对应测试。新决定在这里或相关专题文档中补充，旧提案、迁移记录和备选方案留在[重构设计原文](../../openspec/changes/rewrite-ast-vm/design.md)。

## 试用阶段的实现范围

2026-12-15 的[本轮试用记录](./v4-trial-2026-12-15.md)记录可复现的编辑路径和成本。元编程语义环境按项目按需创建，采用独立 VM 和按原文件发布的快照。项目语义与块内类型分开，宿主输入和共享名字由独立环境提供。静态能力检查只沿可以绑定的直接调用传播，动态目标和可选调用保留给运行期。

文件诊断复用和 VM 求值复用分别判断。名称引用候选、动态名称读取与模块依赖可用于判断旧诊断是否有效。无法证明隔离的情况保留整代失效。启动扫描因发布新版本中断后补查尚无结果的文件，保存模式下已检查的依赖文件等保存再刷新。支持版本号的推送客户端即使连续两版均无诊断，也能取得新版本的空报告。

## 语法快照与求值

类型系统以日常编辑体验为目标，不追求完全自洽。为控制响应延迟、计算和内存开销，可以接受部分场景下推断精度降低。具体取舍结合实测收益和受影响的用例判断。

子线程生成[可序列化的 AST 快照](../../openspec/specs/ast-snapshot/spec.md)。主线程一次发布当前文件快照和声明索引贡献。位置、结构和解析配置必须属于同一版本。词法绑定和流图按文件复用，语义查询按需执行。

[求值上下文](../../openspec/specs/eval-context/spec.md)隔离不同请求的递归状态。文件替换只更新受影响的绑定图和声明贡献。简单末尾局部读取和独立文件编辑在能证明安全时可保留未受影响的求值缓存，其余情况整代失效。未完成的返回集合不得污染[调用结果](../../openspec/specs/return-invalidation/spec.md)。

局部读点的值由可达写入决定，显式声明仍约束可赋的类型。分支合流只保留能到达读点的结果。字段查询区分命中、未命中和无法判定。模块入口见[模块地图](../skills/luals-server-dev/references/module-map.md)，实测反例见[事实台账](../skills/luals-server-dev/references/facts/)。

## 类型别名的跨 Root 查找

在同一 Scope 内，Workspace、Shared 和 Library 都是[同级的用户 Root](../../openspec/specs/luacats-named-type-merging/spec.md#requirement-跨-root-查找别名时各用户-root-同级)。文件局部类型优先。查找全局别名时，先查引用文件所属的 Root。本 Root 有同名别名时，只联合本 Root 的声明。否则联合其他可见用户 Root 的同名别名。用户 Root 均未命中时才回退到内置库。

例如 `shared/` 和 `thirdparty/` 分别将 `PlayerId` 声明为 `integer` 和 `string`。两者内部各自使用自己的声明。没有声明 `PlayerId` 的 `server/` 和另一个依赖库都会得到 `integer | string`。新增同名声明可能扩大联合类型，项目源码不会遮蔽其他 Root 中同级的候选。

接入 Shared 时沿用 [VM:getTypeDeclarations](../../script/vm/type-visibility.lua#L121) 的选择规则。类与别名同名时的判定、跨 Root 类扩展和泛型别名的参数匹配规则保持不变。

## 类型检查严格度与推断

[检查严格度只影响诊断](../../openspec/specs/diagnostic-configuration/spec.md#requirement-类型检查严格度只影响诊断)。VM 对同一组类型使用固定的相容性和子类型规则。[canCast 与 isSubtype](../../script/vm/type.lua#L1270)各自保留原有职责。诊断层根据被检查位置的有效配置决定是否报告，不把宽松或严格的报告策略传给普通求值。

[重载筛选](../../script/vm/signature-overload.lua)与[泛型约束](../../script/vm/signature.lua)也会使用类型比较。若把诊断设置带入这些比较，调整一处警告就可能改变返回类型和后续补全。仅改变检查严格度时，相关诊断需要重新判断，语义结果应可复用。

这项约定不决定[旧类型配置](../../script/config/template.lua#L415)的保留、默认值或迁移方案。推断能力见下文。计算预算，以及改变可见声明的 Lua 版本和内置库设置另行处理。

### 稳定推断统一启用

满足既定条件的推断能力统一启用，避免同一份源码因工作区开关而具有不同的推断结果。[参数推断](../../openspec/specs/luacats-function-signatures/spec.md#requirement-稳定的参数推断统一启用)沿用[简单泛型和唯一读点](#函数签名与唯一读点)的条件。需要保持宽泛类型的形参可显式标注 `any`。旧配置 `Lua.type.inferParamType` 按废弃项处理，已有取值不改变推断。计算预算由内核统一管理。

### 内核管理推断预算

[联合类型比较与数组推断](../../openspec/specs/eval-context/spec.md#requirement-内核统一管理联合类型比较与数组推断预算)的预算由内核根据实际性能数据调整。按[废弃配置兼容规则](../../openspec/specs/configuration-inheritance/spec.md#scenario-旧推断预算只保留输入兼容)接收 `Lua.type.maxUnionVariants` 和 `Lua.type.inferTableSize`，旧值不再控制计算量。

V3 在比较联合类型时可以只检查前若干个分支。若唯一匹配的分支恰好排在后面，就可能误报。V4 在证据足够时仍可提前结束，[比较](../../script/vm/type.lua#L898)未得出结论时保留不确定状态。数组的动态下标需要汇总可能的元素类型，预算不足时放宽结果。可以直接定位的固定下标仍按具体位置求值，避免先前的动态查询降低精度。

依据[规模实测](./v4-config-usage.md#性能与内存复核)，一次顶层比较最多递归检查 4,096 个联合分支，嵌套比较共用计数。动态下标汇总表中数值键时采用 512 项上限。超限时分别返回不确定或未完成，固定下标先走直接读取。这两个数字是可随测量结果调整的内核常量。

## 类与普通表的相容性

赋值、传参和返回值检查由[目标类型决定相容规则](../../openspec/specs/class-fields/spec.md#requirement-类与普通表按目标类型检查相容性)。普通表在相容性上等同于 `shape` 类。

- 目标是普通表类型或 `shape` 类时，按目标要求的字段检查。来源可以是普通表、普通类实例或其他 `shape` 类实例。
- 目标是非 `shape` 类时，已有值必须是该类或其子类的实例。无继承关系的类和已有的普通表即使字段完全一致也不能传入。来源上的 `shape` 不放宽目标的要求。
- 两种检查都遵守[显式读写属性的方向约束](#类字段的读写相容性)。`exact` 对新增字段的限制独立生效。

例如，`Player` 和 `Item` 都有整数字段 `id`，但没有继承关系。两者都能传给只要求该字段的 `shape` 类 `HasId`，彼此不能互换。仅知道一个值满足 `HasId`，也不能把它当成 `Player`。

对于以表为实例的类，[构造实例](../../openspec/specs/class-fields/spec.md#requirement-构造类实例时允许暂缺字段)时可以直接用表构造式初始化。构造时仍检查已提供字段的类型，允许暂缺字段。例如，在形参位置直接提供表构造式时，按形参类型构造。先把相同内容存成普通表，再传入该位置时，按已有值检查。[现有比较逻辑](../../script/vm/type.lua#L1016)对空表和部分同名字段的宽限不能用于普通值传递。

### 普通表显式限制额外写入

普通表默认开放。需要[限制额外写入](../../openspec/specs/class-fields/spec.md#requirement-普通表可用-never-索引签名限制额外写入)时，复用已有索引签名和空类型 `never`。旧版 `688e8c889` 的 `Node.Viewer.Options` 在可选字段之后使用了这种兜底声明。普通记录类型也可直接表达这项约束。

```lua
---@type { timeout?: integer, [any]: never }
local options = {}
options.timeout = 10
options.timout = 10
```

具名字段优先，已声明的可选字段即使尚未初始化也可以按声明首次写入。示例中只有拼错的键落到兜底索引。判断依据是声明允许哪些键，初始化时已经存在的键不能代替这一判断。类的 `exact` 规则独立保留。

兜底索引也约束[整表相容性](../../openspec/specs/class-fields/spec.md#scenario-传入已经包含额外字段的表)。赋值、传参和返回时，目标已声明的具名字段按各自的类型检查，其余能确定存在的键再检查目标的兜底索引。这样，提前构造配置表再传入也能发现拼错的字段。该限制由目标类型声明，普通开放表的规则保持不变。

[来源可能还有其他字段](../../openspec/specs/class-fields/spec.md#scenario-来源的额外字段是否存在尚不确定)时，只有能确定存在被禁止的额外字段才据此判为不相容。来源无需声明同样的兜底索引，也无需沿调用链证明字段集合完整。这样可以避免普通表经形参转发时仅因信息有限产生误报。目标已声明字段的必填性和类型仍按原有规则检查。

### 基础类型与标准库声明

[基础类型及其关系](../../openspec/specs/snapshot-builtin-types/spec.md#requirement-基础类型独立于标准库声明)由 VM 统一提供。类型注解、类型名补全和相容性检查都要能在没有标准库 meta 的环境中工作。删除 [builtin 模板](../../meta/template/builtin.lua)里仅用于重复定义基础类型的旧声明，避免要求两处同步维护同一规则。

标准库和用户可以通过声明为基础类型补充成员和运算。扩展的来源和可见性仍随实际加载的声明变化。普通库函数的行为继续由签名、注解或元编程表达。

VM 内置的基础类型单独处理[成员回退与类型身份](../../openspec/specs/snapshot-builtin-types/spec.md#requirement-基础类型的成员回退不传递类型身份)。例如，字符串通过通用字段回退复用 `Lua.StringLib` 的成员，但接受库表的形参不能因此接受字符串。回退关系由声明提供，VM 不按库名分派。反向的情形仍按普通继承处理，例如用户类派生自 `integer` 时保留整数的类型关系。

### 基础类型沿继承链传递

类可以直接或间接继承基础类型。派生类保留自己的类型身份，类型相容、运算和收窄都要识别[继承得到的基础类型](../../openspec/specs/class-fields/spec.md#requirement-基础类型沿继承链传递)。

```lua
---@class EntityId: integer
---@class PlayerId: EntityId
---@class ItemId: EntityId
```

`PlayerId` 可以用于要求 `EntityId`、`integer` 或 `number` 的位置。它仍是整数值，不会因使用 `@class` 声明就变成表。已有的普通整数不能自动作为 `PlayerId` 使用，`PlayerId` 和 `ItemId` 也不能互换。若改用普通 `@alias` 给整数取名，仍沿用别名展开规则。

例如，在 `PlayerId | string` 中排除字符串后，剩下的类型是 `PlayerId`。[类身份与继承](../../script/vm/class-identity.lua)为比较和运算提供继承得到的基础类型。[重载收窄](../../test/vm/narrowing.lua)保留符合条件的原始成员。

### 泛型实参与类身份

目标是非 `shape` 泛型类时，[类型实参参与类身份判断](../../openspec/specs/class-fields/spec.md#requirement-泛型实参参与非-shape-类的身份判断)，即使对应的类型参数没有出现在任何字段中。比较子类与泛型父类时，先按继承声明求出父类的实际类型参数。

```lua
---@class Handle<Kind>
---@field id integer
```

`Handle<'player'>` 和 `Handle<'item'>` 都只存储整数 `id`，但两者不能互换。若目标是 `shape` 类，仍按代入类型实参后的字段要求检查。未影响字段的类型实参不会单独导致不相容。

[泛型参数的相容方向由类型系统处理](../../openspec/specs/class-fields/spec.md#requirement-泛型参数的相容方向由类型系统处理)。LuaCats 不提供 `in`、`out` 等方向标注。用户只需按现有方式声明类型参数、字段和函数签名。

首轮尝试代入类型实参后直接比较成员，复用[字段读写规则](#类字段的读写相容性)和[函数签名比较](../../script/vm/signature-overload.lua#L617)。例如，`Dog` 继承 `Animal`。只负责读取的 `Reader<Dog>` 可以用在要求 `Reader<Animal>` 的位置。只负责写入的 `Writer<Animal>` 能接受任何动物，所以可以用在要求 `Writer<Dog>` 的位置。反向传递均应报告类型不匹配。

如果判断某个泛型参数的相容方向过于复杂或计算开销过高，可以放弃该项方向检查，允许双向传递。这项退让只涉及方向判断。类身份、互不相容的句柄标记以及直接读写字段时的检查仍然有效。

## 类名字符串与类实例

取消[同名字符串直接通过类类型检查的特例](../../script/vm/type.lua#L1016)。赋值、传参和返回值检查统一按[字符串本身的类型](../../openspec/specs/luacats-named-type-merging/spec.md#requirement-字符串不因内容与类名相同而满足实例类型)判断。即使 `Player` 没有声明字段，要求 `Player` 实例的形参也不能接收字符串 `'Player'`。允许传入字符串的接口应在签名中明确表达。

[反引号泛型](../../openspec/specs/ast-snapshot/spec.md#scenario-反引号泛型形参从字符串读值绑定类型名)仍以字符串为形参类型，按名称推断对应的类型参数。`@declareclass` 仍按工厂签名登记类名。两者都不依赖同名字符串与实例相容。

## 类工厂返回的原型与实例

[类工厂](../../script/class.lua#L127)通过 `@declareclass` 标明用于声明类名的形参。调用命中该签名并确定类名时，首个返回值代表[该类的原型](../../openspec/specs/class-fields/spec.md#requirement-类工厂的原型与实例分别查询成员)，其他返回槽仍按签名求值。单独使用 `@class` 的现有语义不变。

```lua
local Player = Class 'Player'
Player.maxHp = 100

function Player:__init()
    self.hp = self.maxHp
end
```

原型和实例都能访问 `maxHp` 和 `__init`。方法体内的隐式 `self` 代表实例，写入的 `hp` 只属于实例。实例的 getter 也不在原型上提供同名属性。成员查询、补全和定义跳转都要保留这个区别。经局部别名或模块导出传递原型时，仍按原型查询。

[工厂调用求值](../../script/vm/signature.lua)在首个返回槽标记原型。[成员查询](../../script/vm/class-field.lua)区分原型与实例写入，[类型比较](../../script/vm/type.lua)分开记录这两种身份。性能对照见[验收记录](./v4-tasks.md#本轮实现与实验)。

### 普通函数返回原型的备忘

[`class.get`](../../script/class.lua#L393) 按名称取回已注册的类，找不到时返回 `nil`。它不声明新类。现有的 `T?` 返回注解足以支持取出基类方法并传入当前实例调用，但补全可能多列出仅属于实例的字段。

这类用法较少，暂缓为普通函数增加专门的原型返回类型。后续如有实际需求，再评估 `Prototype<T>` 等表达方式。

## 类字段的读写类型

类可以为同一字段分别声明[读取类型和写入类型](../../openspec/specs/class-fields/spec.md#requirement-类字段可分别声明读取类型和写入类型)。例如，超时设置 `timeout` 接受整数毫秒数或带单位的字符串，读取时始终返回整数毫秒数。赋值检查和赋值右侧的补全使用写入类型。读取表达式及其悬浮使用读取类型，即使上一次赋入的是字符串也一样。

同一字段的一条读取声明和一条写入声明共同描述一个属性。普通字段仍可用一条声明表示同一读写类型。[写入目标查询](../../script/vm/field.lua)按赋值方向解析字段。分别用 `@field (get)` 和 `@field (set)` 声明读取和写入类型。

类字段的[读取和写入声明分别继承](../../openspec/specs/class-fields/spec.md#requirement-类字段的读取和写入声明分别继承)，与 [Class 库](../../script/class.lua#L744) 分别继承 getter 和 setter 的行为一致。子类只声明其中一个方向且未明确禁止另一方向时，另一个方向继续按既有继承顺序查找。普通字段同时提供两个方向。例如父类声明 `name` 的读取类型，子类只补充写入类型，子类实例即可读写 `name`。

每个方向独立确定类型、可见性和定义来源。先按该方向查找声明，再检查访问权限。沿用[成员访问检查](../../script/vm/class-field.lua#L659)，子类有私有写入声明时，外部赋值不能绕过它去使用父类的公开写入声明。这不影响继承公开的读取声明。

## 按命名约定补充成员可见性

项目可能已有统一的成员命名约定。在性能开销可接受的前提下，保留[按名称设置可见性](../../openspec/specs/class-fields/spec.md#requirement-按项目命名约定补充成员可见性)的四个配置项。以 V3 的 `script/vm/visible.lua` 为兼容参照，先看声明的显式权限，再按声明处的配置匹配。旧版在多个模式命中时依次优先采用 `private`、`protected`、`package`。

通过[性能复核](./v4-config-usage.md#性能与内存复核)后，保留这四项配置。[匹配器](../../script/vm/member-names.lua)随有效配置失效，每组规则缓存最多 2,048 个名称，未配置时跳过匹配。[声明登记](../../script/vm/ast.lua)同时更新受限名称索引，将隐式权限存入所属 VM 的文件记录。仅指定读写方向或只读时仍可按名称补充权限。[类字段索引](../../script/vm/class-field.lua)对有隐式权限的文件以该记录为缓存键，其余文件沿用语法快照。共享 AST 不携带项目配置。

## 类的只读字段

`readonly` 是可以与可见性组合的[字段属性](../../openspec/specs/class-fields/spec.md#requirement-只读字段只允许在表构造式中初始化)。表构造式可以按声明类型提供初值。表构造完成后，对该字段的赋值都应报告诊断，包括在构造函数或本类方法中的第一次赋值。

```lua
---@class Player
---@field (readonly) id integer
local player = { id = 1 }
player.id = 2
```

示例中只有最后一行违反只读限制。子类只声明读取类型时仍可继承父类的写入声明，显式标记 `readonly` 则阻止沿继承链查找该字段的写入声明。需要在类内修改、对外只读的属性可以使用公开读取和私有写入。

## 类的纯声明与字段存储

类可以只用注解声明。即使声明了必填字段，也无需在注解下方绑定表、逐项赋值或提供访问器实现。使用类系统定义类时，类表也无需预先存放实例字段。

显式的 `get`、`set` 描述[实例的访问能力](../../openspec/specs/class-fields/spec.md#requirement-类允许纯声明且访问属性不要求原表存储)。例如，`List` 的 `count` 可以在读取时根据 `items` 计算。即使原表没有 `count` 这个键，读取类型仍是声明的 `integer`，无需将它标为可选。

[模块导出检查](../../script/vm/field.lua#L1683)沿用现有时机。对实际导出的实例，普通字段和 `readonly` 字段仍按原有必填规则检查。显式读取、写入或两者兼有的属性不要求原表存储同名键，`missing-fields` 无需证明访问器已经实现。

## 类字段的读写相容性

赋值、传参和返回值检查中，实际提供的值是来源，期望类型是目标。比较同名字段时，任一侧的有效声明显式区分读取、写入或标记了 `readonly`，就按[目标要求的方向](../../openspec/specs/class-fields/spec.md#requirement-显式读写属性按访问方向检查相容性)检查。各方向沿用分别继承后的结果。另一侧若为普通字段，读写均使用该字段的类型。

- 目标要求可读时，来源必须可读，来源的读取类型须能赋给目标的读取类型（协变）。
- 目标要求可写时，来源必须可写，目标允许写入的每种值都须能写入来源（逆变）。

例如，`Player` 的 `id` 是可读写的整数，`Guest` 继承 `Player` 并将 `id` 声明为只读。把 `Guest` 传给要求 `Player` 的形参会允许函数改写 `id`，因此应报告类型不匹配。若目标是只要求读取整数的 `shape` 类，普通的可读写整数字段就能满足该要求。

首轮比较两个普通字段时，字段值按各自类型的相容规则检查，不额外要求反向相容。容器和泛型类不统一改为不变。后续根据实际项目的误报情况评估是否收紧。

## 扫描时协作让出

[Await](../../script/tools/await.lua) 的 `step` 直接返回独立计步闭包，诊断与元编程共用。循环中默认消耗一步，批量处理可传入本次步数。跨过多个间隔时只让出一轮并保留余数。按时间控制的重查询继续使用各自的时间检查。[Task](../../script/tools/task.lua) 负责取消和任务生命周期，主动让出复用间隔为 1 的计步器。

## 共享全局表成员

同一代内按根名、写入文件和可见写入的截止位置复用[写入路径与冲突信息](../../script/vm/environment-field.lua)。先确认各文件内部覆盖和外部同路径冲突，再求需要的初始化值。未完成的值不进入完整值缓存。稳定的顶层局部函数导出可以直接读取函数声明，存在重赋值、类型转换、显式类型或条件写入时仍按读点求值。

[固定成员查询](../../script/vm/environment-field.lua)区分完整表和按字段名读取的结果。按键读取时只展开该键的写入及其后代，跨文件方法按根名另建来源索引，避免把方法声明算作全局变量重绑。先确定各文件读点前可见的写入，再按路径深度合并。当前文件的覆盖优先，外部同路径冲突保留不确定性。局部遮蔽、重绑环境和动态键仍按实际绑定求值。

若目标仍未确定，悬浮和签名帮助可以借用唯一静态函数声明，在签名首行末尾加 `-- unresolved`。展示信息不写入求值缓存。实测见[共享表成员](../skills/luals-server-dev/references/facts/eval-context.md#共享全局表的未完成字段影响其他成员2026-12-16)。

## 函数签名与唯一读点

VM 只根据签名执行调用推断。库函数、自定义函数和可替换的标准库符号走同一条声明绑定路径。签名无法表达新行为时先讨论通用能力。显式签名、形参和返回注解优先。

[简单泛型和唯一读点](../../openspec/specs/luacats-function-signatures/spec.md)的直接调用、显式回调签名及使用位置增减见[回归用例](../../test/vm/function-context.lua)。函数定义能证明某个返回槽在所有可达路径上都返回同一形参的传入值时，签名保留该类型关系。每次调用独立实例化。局部函数的唯一直接调用或唯一回调使用位置可以独立提供函数体内的形参类型。

```lua
local function identity(x)
    print(x.id)
    return x
end

identity { id = 1 }
```

唯一读点下，函数名和形参悬浮都展示带 `id` 的表，成员补全也提供该字段。再增加一个使用位置，函数定义处恢复通用签名，撤回仅由第一次调用推断的形参信息。悬浮不能改写通用签名。从字段操作生成一般泛型约束和高阶回调联合求解仍暂缓。

### 主线程上的未注解函数推断

V4 保留主线程推断未注解函数签名的方案，暂不为这项工作增加语义子线程。V4 和 V3 原样输入的全程耗时中位数分别增加约 1.0% 和 0.6%，完整回收后两组 Lua 堆都只多约 0.21 MiB。前台查询和后台协程可以直接复用同一份语义缓存。

[主规格](../../openspec/specs/luacats-function-signatures/spec.md#requirement-未注解局部函数保留可验证的返回关系)只扩展几种证据明确的情况。绑定时给直接返回字段或断言结果的局部函数保存节点位置。求值时才核实被调对象的重载和收窄声明。字段类型随每次调用的实参解析，断言只描述正常返回，不推导所有失败路径都不可达。实现和反例见[函数体关系](../../script/vm/signature-body.lua)和[回归测试](../../test/vm/signature-body.lua)。

[形参上下文](../../script/vm/signature-context.lua)按文件延迟索引。多个直接读点按位置取完全一致的简单类型。没有局部读点的函数可参考首句中直接接收实参的显式声明。两者都不下发新的实参检查要求，也不反复求解调用图。显式注解、已有泛型关系和唯一读点保留各自的用途。

前台直接查询当前 VM。后台在工作区诊断刷新单个文件后，若没有等待中的诊断报告，才对已有流图中未缓存的未注解函数分段预热。协程让出后重新核对 VM 代次、快照和绑定图。无需复制项目、发布额外快照或跨线程传输语义值。成本与命中范围见[双项目盲测](./v4-trial-2026-12-16.md#主线程签名推断与文件大小倍率)。

## 签名声明的字段写入

先试行[按表对象身份追踪写入](../../openspec/specs/luacats-function-signatures/spec.md#requirement-签名声明的字段写入按表对象身份生效)。函数签名可显式声明正常返回时会向某个实参写入哪些字段及其类型。VM 在调用点按普通字段赋值规则处理这些写入，即使调用方忽略返回值也生效。试验语法为 `@writes 表形参 键 值`。键和值优先引用同名形参，其他键名表示固定字段，其他值按类型表达式解析。可以重复声明。实现见[签名写入](../../script/vm/signature-writes.lua)。

```lua
---@writes t id integer
---@writes t name string
local function init(t) end

---@writes t k v
local function put(t, k, v) end
```

假设 `init` 的签名声明向第一个实参写入整数类型的 `id` 和字符串类型的 `name`。

```lua
local t = { active = true }
local alias = t
init(t)
```

调用正常返回后，`t` 和 `alias` 都能读到新增字段，`active` 保持原值。写入只影响调用时传入的那张表。同一类型的其他表不受影响。后续重绑、条件执行和再次赋值沿用普通字段写入的规则。[判空事实](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#requirement-固定字段读点应用非空事实)仍依附于原来的局部绑定。

这项能力只消费实际绑定的签名，无需为此展开被调函数体或允许元编程修改 VM 状态。可参考[已有调用写入分析](../../script/vm/flow-call-writes.lua#L203)，按需核对相关调用，复用[字段写入的可达性分析](../../script/vm/flow-read.lua#L996)。避免每次读取字段都重新解析所有调用。只有完整的查询结果才能缓存，包括确认签名未声明写入的结果。

先按[验收清单](./v4-tasks.md#签名声明的字段写入)对照实测开销。若追踪对象身份的成本无法控制，再退回只更新直接传入的变量，其他别名不获得该次调用提供的字段信息。

## 调用写入的跨文件全局声明

当[签名声明的字段写入](#签名声明的字段写入)以实参提供键名时，先试行[静态收集候选、按需验证](../../openspec/specs/luacats-function-signatures/spec.md#requirement-调用写入的全局名按静态候选跨文件查找)。例如同一项目 Scope 的两个文件都已发布，先查询 `main.lua` 也应能找到 `init.lua` 中的写入。

```lua
-- init.lua
rawset(_G, 'Game', { id = 1 })

-- main.lua
return Game.id
```

参考类工厂的[候选收集](../../script/vm/ast.lua#L445)和[签名验证](../../script/vm/class-factory.lua#L70)，索引阶段按调用中的字符串字面量记录候选。查询 `Game` 时，核对实际签名是否把该实参用作写入键，再确认目标表确为当前 Scope 的[共享全局环境](../../script/vm/ast.lua#L2356)。只有通过验证的写入才按普通全局赋值规则参与跨文件查询和补全。动态计算的键名不因先求值写入方而进入全局索引。

命中字符串索引只说明调用中出现了同值实参。首次查询尚未完成流分析的文件时，先按写入签名检查键的位置、接收者节点和所需实参，再用词法绑定排除函数内部的写入和名称确定不匹配的调用。候选筛选与流事件构建共用实参和名称规则。无法排除的别名仍进入完整流分析，按读点核对可达性、实际签名和环境对象。已有完整流图时直接查调用写入事件。

验证结果随快照更新，未完成的验证不能缓存为未命中。实施时重点测量候选规模和[全局补全](../../script/vm/vm.lua#L391)的验证开销。若实测成本不可控，可将通用调用写入限制在文件内流分析，跨文件使用显式赋值或 meta 声明。也可单独为 `rawset`、`rawget` 保留专门处理，具体识别方式未定。[`Lua.runtime.special`](#自定义函数的调用行为) 仍按废弃处理。

## 扩展范围

类型名通过源码或 meta 文件[静态注册](../../openspec/specs/luacats-named-type-merging/spec.md)。类工厂预收集字面量候选并验证实际签名。动态类型根据类型参数和资源内容按需构造，不在求值时注册名称。

扩展需求优先通过声明、meta 文件和[沙盒元编程](../../openspec/specs/metaprogram/spec.md)解决。独立 Plugin、解析前文本转换、写入 AST 以及从配置加载自定义服务端代码均暂缓。深度定制可以自行 fork。分词器改动仍是[待评估备忘](../../openspec/changes/rewrite-ast-vm/design.md#分词器直接识别字符串和注释备忘待评估)。

### Plugin 解析前文本转换（暂缓）

更正[早期备忘](../../openspec/changes/rewrite-ast-vm/design.md#plugin-解析前文本转换暂缓)中的钩子位置。若以后恢复 `OnSetText`，转换只作用于各 Scope 的 [Document](../../script/scope/document.lua#L72) 供解析器使用的分析文本。[File](../../script/file/file.lua#L39) 仍提供原文，打开时取 `clientText`，否则取 `serverText`。转换结果不写回这两份文本、编辑器或磁盘。

同一文件可以由[不同 Scope 的文档](../../script/scope/scope.lua#L312)分别分析。转换后的文本和双向位置映射随各自的文档版本保存，避免一个工作区的转换影响另一个工作区。客户端增量编辑始终基于原文，诊断、跳转和编辑范围映射回原文。

## 自定义函数的调用行为

V4 废弃 `Lua.runtime.special`。调用行为由[实际绑定的函数签名](../../openspec/specs/luacats-function-signatures/spec.md#requirement-自定义调用行为由实际绑定的声明提供)提供。用户可以在源码或 meta 文件中声明需要的行为，必要时复用元编程。旧配置不再赋予同名函数特殊行为，也不自动生成等效声明。

例如，[仓库配置](../../.luarc.json)曾将 [`test.require`](../../test.lua#L63) 映射为 `require`。该函数按过滤条件运行测试，不返回所加载的模块。迁移时只需修改形参注解。

```lua
---@param modname Lua.ModName
```

[`Lua.ModName`](../../meta/template/package.lua#L7) 提供模块名补全、悬浮和定义跳转。真正返回模块的加载函数可以另外用泛型和 `Lua.Module<T>` 声明返回类型。自定义断言可以通过[收窄注解](../../meta/template/basic.lua#L10)表达正常返回后的事实。

## 元编程构造匿名类型

元编程可以自由创建匿名表、记录、字段和数组，再把它们嵌套成完整的类型。表中的键只属于该层结构。下面沿用旧版 V4 的写法说明[目标行为](../../openspec/specs/metaprogram/spec.md)，`c.table` 与 `c.field` 可直接构造匿名结构，`c.record` 也能接收新建字段。

```lua
return c.table {
    User  = c.table { id = c.type 'integer' },
    Order = c.table { id = c.type 'string' },
}
```

`User` 和 `Order` 在这里都是字段名。若项目需要直接按类型名引用其中一项，仍通过源码或 meta 文件静态声明。

构造期间，作者可以给自己新建的类型补充字段，形成自引用或相互引用。例如，树节点的子节点数组可以直接引用正在构造的节点类型。

```lua
local node = c.table()
node:addField(c.field('children', c.array(node)))
return node
```

元编程把类型作为求值结果交给 VM 时，根节点及其可达的类型节点一并冻结。通过其他引用访问同一节点时也只能读取。需要修改结构时新建类型，可以复用未变化的只读子节点。这样，已参与求值的类型及其缓存结果不会因后续修改而改变。

作者可以每次重新构造，也可以在同一入口的 `cache` 中保存根节点，按需复用整棵结构或其中的子节点。复用遵守快照失效规则。无需为生成的字段分配独立的符号 ID，节点复用本身也不提供引用查找或重命名所需的源码绑定。

## 标准库专属类型的公开名称

[标准库专属类型](../../openspec/specs/luacats-named-type-merging/spec.md#scenario-标准库专属类型使用-lua-前缀)统一使用 `Lua.` 前缀，覆盖库表、库专属的类和别名。该约定只作用于类型名称，运行时库表仍使用原名。基础类型和通用全局工具类型保留短名称。

例如，`string` 在类型位置指字符串值，在表达式位置可以指标准库表，库表的类型名为 `Lua.StringLib`。字符串值通过标准库提供的 `__index` 查到库表成员。成员可见性与调用参数分别判断，冒号调用时仍需将接收者计入实参。[用户扩展测试](../../test/project/type-visibility.lua#L132)中的 `trim` 和 `extra` 是测试声明，用于区分扩展的归属。

## 工具类型的公开名称

[工具类型按用途公开](../../openspec/specs/luacats-named-type-merging/spec.md#scenario-工具类型按用途公开)。联合、交集和差集已有原生语法，不再增设同义工具类型。差集按 [VM 的子类型判断](../../script/vm/annotation.lua#L308)移除确定匹配的成员，保留不能确定的成员。

高频、跨场景使用的工具类型直接放在全局，包括 `Partial`、`Required`、`Readonly`、`Pick` 和 `Omit`。专门用途的工具类型使用 `Lua.` 前缀，包括 `Lua.WithFallback`、`Lua.RawMember` 和 `Lua.Constructor`。这样用户自定义的短名称仍可独立使用，也减少日后迁移公开名称的成本。

公开名称与实现方式分开。优先复用元编程，类型引用沿用已有的声明可见性和来源隔离规则。

[公共工具类型独立加载](../../openspec/specs/luacats-named-type-merging/spec.md#scenario-公共工具类型独立加载)。名称前缀不决定加载条件。全局的 `Partial` 和带前缀的 `Lua.WithFallback`、`Lua.RawMember`、`Lua.Constructor`、`Lua.ModName`、`Lua.Module` 等工具都可由用户声明复用。工作区禁用某个运行时库时，仍然提供这些工具，库表和仅属于该库的声明则跟随库配置。这样禁用 `package` 的宿主仍可为自定义加载函数提供模块查询，`debug` 的声明也无需依赖 `basic` 提供字段回退。

## 回调参数转发

使用[两个泛型包](../../openspec/specs/luacats-function-signatures/spec.md#requirement-从回调签名推断转发参数包)表示参数与返回值。以下只展示 `pcall` 成功分支的转发关系，省略异步标记。

```lua
---@overload fun<...P, ...R>(f: fun(...P): (...R), ...P): (true, ...R)
```

从 `f` 的形参推断 `P`，在外层形参列表的末尾展开，供参数提示和检查使用。把本次调用得到的返回值包 `R` 展开在成功标记之后。两个包的名称均由声明者选择，自定义包装函数也可使用同样的写法。

当 `f` 是泛型函数或有多个重载时，[转发实参决定本次回调的返回类型](../../openspec/specs/luacats-function-signatures/spec.md#requirement-转发实参参与回调的泛型推断和重载选择)。签名明确转发关系后，按转发顺序取得实参，复用[普通调用的重载选择和签名实例化](../../script/vm/signature-overload.lua#L1449)，再把结果用于外层签名。推断沿这个方向进行，无需在包装函数和回调之间反复求解。保留调用文件和各实参的源码位置，使 `pcall` 转发给 `require` 的模块名沿用直接调用时的解析上下文。

[标准库 `pcall`](../../meta/template/basic.lua#L162) 已用泛型包传递成功时的返回值。对[转发给回调的实参](../../openspec/specs/luacats-function-signatures/spec.md#requirement-pcall-按回调签名检查转发参数)，回调签名提供期望类型，后续实参按位置接受检查。若把传错的实参也合并进回调的形参要求，原本应报告的不匹配就会消失。转发关系由签名表达，VM 沿用通用调用规则。

[从唯一读点的转发实参推断回调形参](../../openspec/specs/luacats-function-signatures/spec.md#requirement-从唯一读点的转发实参推断回调形参)时，先从包装函数的签名确定哪一个实参传给哪一个形参。对未标注的形参，沿用[唯一读点](#函数签名与唯一读点)的规则，直接查询对应的实参表达式。

```lua
local function handle(data)
    return data.id
end

local ok, id = pcall(handle, { id = 1 })
```

这里无需先求出 `handle` 的返回类型，就能从表构造式确定 `data` 的类型，进而推断成功分支的 `id`。如果实参类型又依赖正在推断的形参，就放弃这次反推。这样既能为函数体提供补全，也能避免为求出形参类型而反复实例化整个调用。

[参数转发不传播回调的收窄效果](../../openspec/specs/luacats-function-signatures/spec.md#requirement-参数转发不传播回调的收窄效果)。参数和返回值的类型关系无法证明回调何时执行，例如定时器可以先保存回调和实参。`pcall` 的成功和失败分支都按返回值组合收窄，成功标记不会把回调的收窄效果传给原实参。要让回调的 `@narrow` 影响原实参，还需描述回调正常返回的条件并追踪实参在此期间的写入，暂缓这项扩展。

### 保护调用的错误对象

[保护调用的失败结果](../../openspec/specs/luacats-function-signatures/spec.md#requirement-保护调用区分成功结果与错误对象)由标准库签名描述。Lua 允许抛出表等非字符串值，`pcall` 用 `any` 表示错误对象，避免沿调用链追踪可能抛出的值。`xpcall` 有显式的错误处理函数，可以从它的首个返回值取得更具体的类型。通过[多返回值的关联收窄](#多返回值的关联收窄)区分成功与失败，使成功分支保留被保护函数的返回类型。

## 调用重载的字面量优先级

[普通重载选择](../../openspec/specs/luacats-function-signatures/spec.md#requirement-调用重载优先匹配确定的字面量)先验证整次调用。一个参数的字面量签名不应挤掉能合法接收两个实参的宽签名。多个候选都合法时，先从左到右用确定字面量区分候选，再按数量距离和类型精确度消歧。普通的 `integer` 与 `number` 重载仍遵循原规则，无需提前对更多候选两两比较。

没有完整匹配时，[字面量筛选](../../script/vm/signature-literal.lua)从全部候选恢复。前面确定的模式优先于后面碰巧与其他模式相符的选项。未命中任何字面量时保留原有回退。严格匹配不启用错误恢复。补全当前末位实参时，暂不要求后续形参已经填完。

[参数检查](../../script/feature/diagnostic/signature-info.lua)在文件的单轮诊断中按调用点复用筛选结果，避免缺参、多参和类型检查各自求值。遇到多组可能的实参序列时保留原有组合检查。其他诊断仍能取得完整调用声明。

## 元编程生成返回类型包

[别名求值环境](../../script/vm/annotation.lua)提供 `c.literal(node)` 读取可确定的字符串、数字和布尔字面量，`c.tuple(nodes)` 按节点顺序构造元组。空值使用包装节点占位。标准库的 [Lua.UnpackResults](../../meta/template/string.lua) 按格式生成结果与下一读取位置。格式未知时保留变长结果。格式选项见 [Lua 5.5 手册](https://www.lua.org/manual/5.5/manual.html#6.5.2)。

[固定元组展开](../../openspec/specs/luacats-function-signatures/spec.md#requirement-固定元组在签名中按位置展开)由签名中的 `...` 指定。元编程别名可以直接生成元组，普通类型位置保留元组本身，展开时才把各元素依次放进形参或返回值列表。元组长度已知，因此展开后仍能确定后续固定项的位置。例如，`string.unpack` 可把解码结果展开在前，把下一个读取位置保留在末尾。

[形参列表展开固定元组的联合](../../openspec/specs/luacats-function-signatures/spec.md#scenario-形参列表展开固定元组的联合)时，每个元组提供一组完整的形参。以事件通知为例，事件名决定第二个参数的类型。

```lua
---@alias EventArgs ['login', integer] | ['chat', string]
---@type fun(...EventArgs)
local emit

emit('login', 123)
emit('login', 'hello') -- 第二个参数应为整数
```

逐个位置合并类型会丢失事件名和参数之间的对应关系。调用检查和签名提示复用[重载选择](../../script/vm/signature-overload.lua#L1155)，根据已输入的实参筛选整组候选。元编程生成的事件声明也能使用这一规则。

[函数体内按形参组合关联收窄](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#requirement-函数体内按形参组合关联收窄)时，候选来自函数签名。以上面的 `EventArgs` 为例，接收方可以通过事件名确定数据类型。

```lua
---@type fun(...EventArgs)
local function handle(event, data)
    if event == 'chat' then
        print(data:upper())
    end
end
```

只有签名提供多组形参时才需要跟踪关联。每个形参按位置对应各组的同一项，分支内复用[多返回值的关联收窄](#多返回值的关联收窄)筛选候选。这样在 `chat` 分支中能取得字符串成员，也无需为普通签名中的独立联合类型枚举组合。

[数组展开](../../openspec/specs/luacats-function-signatures/spec.md#requirement-数组只允许在签名列表末尾展开)只能放在形参或返回值列表末尾。数组长度未知，展开后无法为后续项确定位置。末尾展开可沿用[数组约束泛型的处理](../../script/vm/signature.lua#L1741)，保留固定前缀，用元素类型描述变长尾部。例如，`string.unpack` 的解码结果只有在长度已知时才能展开在固定的读取位置之前。

[元编程返回类型包](../../openspec/specs/metaprogram/spec.md#requirement-元编程可根据类型实参生成返回类型包)让声明根据类型实参决定一次调用返回多少个值以及各自的类型。例如，二进制解码函数可根据格式字面量计算解码结果。格式规则由元编程声明提供，签名在调用处代入类型实参，再将展开结果交给现有的多返回值处理流程。生成一个带多个返回值的函数签名和为当前调用生成多个返回值是两种操作，已有的 `c.signature` 负责前者。

### 多返回值的关联收窄

展开元组联合时，每个元组形成一组完整的候选返回值。先逐个位置求联合会丢掉成功标记和结果之间的对应关系。[返回包合并](../../script/vm/signature-overload.lua#L1349)已为重载保留候选组合，[流分析](../../script/vm/flow.lua#L1192)按同一次调用的稳定局部绑定记录真假条件。元组联合复用这条路径，按[关联收窄规则](../../openspec/specs/snapshot-local-nil-narrowing/spec.md#requirement-同一次调用的多个返回值按条件关联收窄)在读点筛选候选，沿用原有的写入失效和分支合流规则。

[关联变量重新传参或返回时保留组合](../../openspec/specs/luacats-function-signatures/spec.md#requirement-关联变量重新传参或返回时保留组合)。例如，接收和发送函数都使用前面的 `EventArgs`，增加中间变量后仍然只会传入两组合法的事件。

```lua
local event, data = receive()
emit(event, data)
```

利用[绑定图记录的调用与返回位置](../../script/vm/ast.lua#L969)或签名提供的形参组合，按本次传参或返回的顺序取出各候选中的值。保留当前分支的筛选结果和实际传出的值数，包括局部赋值时补入的 `nil`。不同来源各自保留类型信息，避免枚举它们之间的笛卡尔积。

[打包再完整解包保留返回值组合](../../openspec/specs/luacats-function-signatures/spec.md#requirement-打包再完整解包保留返回值组合)。例如，`loadUser` 正常返回 `User` 时，下面的成功分支仍能补全用户字段。

```lua
local result = table.pack(pcall(loadUser))
local ok, user = table.unpack(result, 1, result.n)
if ok then
    print(user.name)
end
```

[泛型包绑定](../../script/vm/signature.lua#L1330)已按候选分别构造元组。打包时用元组联合表示各组结果，完整解包时复用元组联合展开，避免按位置合并后再组合出不存在的结果。关联来自读点上仍然有效的元组类型，表被修改后沿用字段写入的失效规则。自定义函数可用同样的签名表达这一关系。

没有显式返回契约时，[签名推断](../../script/vm/signature.lua#L2061)按可达的 `return` 收集结果。签名在保留逐位置联合类型的同时，保存[各条路径的返回值组合](../../openspec/specs/luacats-function-signatures/spec.md#requirement-无返回注解的函数保留可达返回值组合)。末尾调用展开时也要保留原有候选。调用点复用推断出的签名，无需为每次调用重新分析函数体。

字面量比较也可以筛选同一次调用的候选组合。沿用[字面量比较](../../script/vm/flow-comparison.lua#L200)的相容判断，分别处理 `nil` 和 `false`。例如，状态码等于 `'ok'` 时，声明为任意字符串的候选仍然可能命中。筛选结果与读点已有的约束共同生效，避免[旧版间接收窄覆盖判空结果](./diagnostic-history.md#L466)的问题。

## 元编程构造字段回退类型

标准库和用户的原型继承函数都可以通过[元编程](../../openspec/specs/metaprogram/spec.md#requirement-元编程可构造字段回退类型)指定原表类型和后备类型。标准库在 `setmetatable` 的返回类型中表达 `__index` 提供的成员。VM 按类型提供[通用字段查询](../../openspec/specs/vm-field-lookup/spec.md#requirement-普通读取按原表优先的顺序查找字段)，不按函数名称分派。`c.fallback` 组合两层类型，`c.raw` 取得原表。对应的公开工具类型为 `Lua.WithFallback` 和 `Lua.RawMember`。

```lua
local t = setmetatable({ x = false }, { __index = { x = 'default', y = 1 } })
```

普通读取 `x` 得到原表的 `false`，读取 `y` 得到后备表的 `1`。原表缺少该键或值为 `nil` 时，普通读取才沿该路径继续查后备类型。尚未确定字段是否存在时，不能把它当作缺失。

`rawget` 跳过 `__index`，只查原表。精确推断这一行为属于可选能力，允许沿用[现有签名](../../meta/template/basic.lua#L195)的 `any`。若能直接复用已有能力，示例中原始读取 `x` 和 `y` 应分别得到 `false` 和 `nil`。

[标准库签名](../../meta/template/basic.lua)已改用字段回退。[记录交集](../../script/vm/annotation.lua#L94)会对同名字段求交并合并来源。新的回退类型保留两层各自的字段和定义位置，供读取、补全和跳转使用。[普通交集](../../openspec/specs/ast-snapshot/spec.md#scenario-注解记录交集)和用户已有的显式交集签名维持原义。此次只调整返回类型的表达，沿用不向第一个实参或其别名回写元表成员的约定。

### 通过 setmetatable 推断实例类型

推荐用工厂函数创建实例，并在返回签名中声明实例类型，例如[优先队列的工厂函数](../../script/tools/priority-queue.lua#L71)。`setmetatable` 提供辅助推断。标准库通过元编程取得表形式的 `__index`，能确定它指向某个类的类表时，给[返回值赋予该类的实例身份](../../openspec/specs/metaprogram/spec.md#requirement-通过-__index-指向的类表推断实例身份)。

```lua
---@class Player
local Player = {}
Player.__index = Player

local a = setmetatable({}, Player)
local b = setmetatable({}, { __index = Player })
```

`a` 和 `b` 都可以传给要求 `Player` 实例的形参。两者都以原表字段为先。仅想借用 `Player` 的默认字段时，这条规则也会推断出 `Player` 身份，接受这种近似。若 `__index` 只是字段相同的普通表，仍按[普通表的相容规则](#类与普通表的相容性)处理。

## 元编程环境

普通项目和元编程采用独立的 Scope。元编程按 Lua 5.5 和沙盒可用的标准库检查。共享函数和常量按词法作用域、可见共享声明、宿主 API 的顺序查找，显式 `api` 只提供当前入口允许的能力。诊断、悬浮和定义入口独立注册。入口之间不共享可变的用户缓存。

同一个入口同时只运行一次，后台语义诊断让位于前台交互请求。语义快照变化清空入口缓存，注册周期独立于普通源码版本。异常记录、性能统计和语义缓存的清理条件各自独立。详细背景见[元编程设计原文](../../openspec/changes/rewrite-ast-vm/design.md#统一元编程环境2026-12-15首轮实现)。

### 元编程 API 的兼容策略

V4 正式发布初期，元编程 API 暂不承诺向后兼容。接口可根据实际使用反馈调整，第三方库随源码分发的元编程代码可能需要适配新版 LuaLS。[配置名和诊断 ID 的兼容规则](#v4-命名与长期兼容)保持不变。

正式上线并运行一段时间后，根据第三方库的使用情况评估何时开始按 LuaLS 大版本提供兼容保证。切换后，除明确标记为实验性的接口外，届时公开的元编程 API 在后续 4.x 版本中保持向后兼容，已废弃的接口仍可使用。切换时间尚未确定。

### 元编程按源文件解析

每个项目 Scope 对应一个元编程 Scope。同一源文件的所有元编程块在其中[共用一份元编程 AST](../../openspec/specs/metaprogram/spec.md#requirement-同一源文件的元编程块共用一份语法快照)，沿用原文件的 URI、Root 和源码位置。普通项目 AST 独立保留。这样文件私有类型、共享函数和常量可以直接按原文件判断可见性，同文件前向引用也能复用声明索引。

块头和正文能直接解析时，优先按原文解析，复用已有的 LuaCats 签名和 Lua 语句解析能力。各块正文保留独立的词法边界，分析时无需先拼接为带包装函数的 Lua 源码。按文件发布快照，按块控制诊断抑制、注册、热更新和错误恢复。块边界完整时，一个块内的语法错误不影响其他独立块。运行期编译与静态分析分开处理。

### 元编程类型检查与执行

[静态类型错误不阻止注册和执行](../../openspec/specs/metaprogram/spec.md#requirement-元编程类型错误不阻止注册和执行)。类型诊断为作者提供反馈，避免推断误报导致入口失效。共享函数显式声明返回类型时，调用处按声明检查，运行时传递函数实际返回的值。类型错误不触发旧版本回退。编译、初始化和回调各自的失败处理保持不变。

### 缓存闭包与请求专属接口

[缓存闭包沿用 Lua 的词法绑定](../../openspec/specs/metaprogram/spec.md#requirement-缓存闭包保留原有词法环境)。闭包通过原有的 `_ENV` 查找名字，或通过局部变量持有接口。再次调用时，宿主不会动态改绑这些引用。需要跨请求复用提交逻辑时，让闭包通过形参接收当前调用的 `push`。

入口调用结束或取消时，其请求专属接口失效。继续调用旧接口要在使用处报错，避免向已经交付的结果列表写入，也避免将旧提交转送给新请求。协程让出和恢复属于同一次调用。只读语义对象仍按所属快照判断有效性，普通 Lua 数据和闭包仍可在同一快照内复用。

## 元编程性能

初始化和运行期回调分别统计次数、协程运行时间和端到端耗时（wall）。CodeLens 展示次数、总值和平均值，`Lua.codeLens.metaprogram` 默认开启。慢执行诊断只看单次调用累计的协程运行时间，暂用 50 ms 阈值。

两项时间都使用[自研辅助模块](../../make/native.cpp)提供的单调时钟，按整数微秒累计。协程运行时间只累计当前协程从开始或恢复到让出或结束的各段。wall 从入口开始计到结束，包括等待资源、排队和其他协程运行的时间。未让出期间发生的同步阻塞和系统抢占会计入这两项，因此协程运行时间不能当作操作系统的 CPU 用时。

[计时器](../../script/metaprogram/performance.lua)用协程对象作弱键保存入口栈。[调度器](../../script/tools/await.lua)在 A 恢复 B 前结算 A 的各层入口，再恢复 B 的计时。B 让出、返回或异常退出时按相反顺序切回 A。同步回调直接返回且没有切换协程时，原时间段连续计算。关闭挂起协程时，未完成的计时帧随栈释放，不增加调用次数。

统计保存在注册入口上。普通文件更新与清空缓存保留累计值，旧调用返回时只更新原入口。初始化慢执行诊断标记块头，普通回调标记正文首行。此前线程 CPU 时钟的 Windows 实测数据保留在[历史验收记录](./v4-tasks.md#本轮实现与实验)，现行验收见[性能统计与调试](./v4-tasks.md#性能统计与调试)。

## 翻译资源

[标准库生成器](../../script/scope/meta-builder.lua)创建时解析资源语言，自动模式沿用客户端语言，显式启动选项优先。说明、行尾提示、链接、缓存键与输出目录共用该语言。命令行、网页和原生文档使用不同的链接模式。LuaJIT 缓冲区的说明保留代码示例，跳过标准 Lua 手册链接。

[翻译文件](../../openspec/specs/localization/spec.md)直接返回扁平的 Lua 表。键名中的点号便于按主题排列。分组标题和具体条目可以共用前缀，各自持有独立译文。

```lua
return {
    ['config.runtime'] = '运行环境',
    ['config.runtime.path'] = '查找 Lua 模块时使用的路径模板。',
}
```

短提示和多行说明都用字符串表示。各语言可以按自己的语序组织整条消息。批量维护译文时，可按完整键对照不同语言，检查漏译和占位符差异。

## V4 命名与长期兼容

V4 统一整理[配置名](../../openspec/specs/configuration-inheritance/spec.md#requirement-配置项改名后长期兼容旧名)、[诊断 ID 和语法错误码](../../openspec/specs/diagnostic-configuration/spec.md#requirement-普通诊断-id-与语法错误码的改名兼容规则)。仅对确有必要的项目改名。配置项和普通诊断改名时同步维护兼容映射，后续再次改名也要能从原名解析到当前名称。

普通诊断的已有配置和源码抑制注解可继续使用旧名。考虑到单独抑制语法错误的需求较少，语法错误码改名时无需为禁用配置和源码抑制注解维护旧码映射。补全、快速修复、日常文档和 LSP 输出使用当前名称。迁移说明列出新旧对照，方便按诊断代码筛选结果的 CI 和其他客户端更新匹配规则。兼容旧输入不改变已经确认的功能废弃决定。

[编译期错误](../../openspec/specs/diagnostic-configuration/spec.md#requirement-编译期错误使用统一前缀)统一在对外错误码上添加 `syntax-`。解析阶段使用完整名称，绑定阶段把内部常量转为小写连字符形式。这样[诊断抑制](../../openspec/specs/diagnostic-configuration/spec.md#requirement-配置和抑制注解按诊断-id-匹配-glob)只需要匹配同一套 ID。配置和源码注解都能用 `syntax-*` 选中编译期错误，用 `*` 选中全部诊断。无参数禁用注解保留原有行为，继续报告编译期错误。

[语义诊断按用途组织 ID](../../openspec/specs/diagnostic-configuration/spec.md#requirement-语义诊断按-id-前缀和-glob-批量配置)，例如 `unused-*`、`type-*`、`doc-*`。禁用列表、诊断等级和文件生效范围使用同一套 ID 匹配规则，源码抑制也能复用这些模式。元编程作者通过名称前缀组织自己的诊断，取消独立的 `group` 声明机制。

旧 `groupSeverity` 和 `groupFileStatus` 仅用于兼容输入。转换时需要保留旧分组与成员的对应关系，再解析普通诊断的改名映射。例如原来的 `unused` 组还包括 `empty-block`、`trailing-space` 和 `unreachable-code`，直接把组名拼成 `unused-*` 会遗漏这些设置。

[移除冗余空返回提示](../../openspec/specs/diagnostic-configuration/spec.md#requirement-移除冗余空返回提示并标明失效的抑制注解)。函数末尾写明空返回可以表达意图。签名要求返回值时，提示删除返回语句还可能误导用户。保留返回值数量和自然落尾检查。已移除的 `redundant-return` 单独登记在[兼容表](../../script/config/compatibility.lua)中，不映射到 `redundant-return-value` 或其他活动诊断。旧配置可以保留。源码抑制注解引用已移除且当前无定义的名称时，使用 `unknown-diag-code` 提示该诊断已移除，方便用户清理无效注解。仍有兼容映射的旧名称继续生效。

[现有诊断映射](../../script/feature/diagnostic/define.lua#L27)中的两组名称可作为回归基线。

| 历史 ID | 当前 ID |
| --- | --- |
| `no-unknown` | `cannot-infer-type` |
| `code-after-break` | `unreachable-code` |

## 一次性命令行任务

[CLI](../../openspec/specs/command-line/spec.md) 沿用双横线选项，复合名称统一以横线分词，历史下划线拼写继续输入兼容。[命令行入口](../../script/cli/init.lua)识别一次性命令并返回退出码，由 `main.lua` 统一退出。未匹配时返回 `nil`，继续原有测试或语言服务启动流程。

工作区检查与文档导出共用[一次性加载入口](../../script/cli/project.lua)，每个项目独立建立 Scope，加载标准库及依赖后只访问项目与共享源码。执行期间不开启文件监听和 LSP。检查沿用 V3 对目标文件执行 `Opened` 规则的行为，通过当前 Scope 传递检查范围，避免发送模拟打开事件引起编辑器后台任务或忽略文件泄露。

诊断按最终级别筛选，共享文件在每个项目上下文分别检查，内容相同的诊断合并。V4 通过 `--num-threads` 调整快照解析线程池，主线程复用每个项目的 VM。文档导出使用 V4 的绑定索引和类型查询，保留可供更新命令定位源码的 `luals.config` 信息。旧版命令行拼写仍可使用，导出格式无需复刻 V3 的内部节点结构，也无需加载旧版自定义导出脚本。可视化直接遍历快照节点和父子边。

## 公开配置的取舍

V4 优先为用户需要主动选择的行为提供设置。已有合理统一行为时，优先采用该行为，避免为每个实现细节增加开关。[配置使用盘点](./v4-config-usage.md)用于查找待核对项。没有服务端读取点的设置还可能由客户端使用，或属于尚未迁移的功能，不能据此直接废弃。

[隐藏已废弃设置](../../openspec/specs/configuration-inheritance/spec.md#requirement-精简公开设置并兼容已废弃的配置)时保留旧配置的读取路径。仅改名的设置仍映射到当前名称。旧诊断分组仍按兼容规则生效，已统一启用的[参数推断](#稳定推断统一启用)则接受并忽略旧开关。生成扩展清单与目录配置 Schema 时分别检查设置页可见性和旧配置兼容性。

## 配置来源与默认值

VS Code 以整个窗口为客户端配置边界。扩展的 Lua 设置使用 [`window` 作用域](https://code.visualstudio.com/api/references/contribution-points#contributes.configuration)，保留用户与远程默认值，工作区可覆盖，多根窗口不再为每个文件夹单独覆盖。服务端向 VS Code 请求设置时省略 `scopeUri`。其他 LSP 客户端仍可按原有方式提供目录配置。项目与目录差异统一写在 `.luarc.json` 或 `.luarc.jsonc`，使它们与项目一起迁移。扩展清单和目录配置 Schema 由[同一工具](../../tools/README.md)从服务端模板生成，根配置专用的 `workspace.folders` 只进入目录配置 Schema。

目录配置最贴近该目录中代码的实际运行环境，因此 `.luarc.json` 或 `.luarc.jsonc` 在各自生效范围内优先级最高。普通目录设置之间，同一标量以离目标文件最近的有效设置为准。匹配目标文件的路径规则优先于普通目录设置。

1. 先合并客户端配置和启动参数指定的配置，冲突时启动配置优先。此步按配置项整体覆盖，数组不拼接，映射不逐项合并。
2. 以合并结果为基础，从客户端工作区根目录到目标文件所在目录依次应用普通目录设置。各层按[配置继承规则](../../openspec/specs/configuration-inheritance/spec.md)处理。映射中未写的键沿用上层值，显式 `null` 删除对应键，不再向更低优先级来源查找。更深的目录仍可重新设置该键。
3. 从目标文件所在目录向客户端工作区根目录逐层应用匹配的[路径规则](#按路径指定配置)。每份配置内先合并范围较大的规则，再合并更具体的规则。
4. 合并结束后只给缺失项补默认值。保留显式 `false` 和合并得到的空数组。诊断等级没有匹配的配置值时，使用规则声明的默认等级。

**兼容性变化。** V3 `3.19.4` 与此前的 [Config:get](../../script/config/config.lua) 优先采用 `--configpath` 中已有的配置项，见 [LSP-03 历史验收](./lsp-restoration-tasklist.md#2026-12-13-恢复验收)。新规则允许目录配置覆盖启动配置。[stdio 用例](../../test/lsp/stdio-restoration.mjs#L274)中启动配置将 `runtime.unicodeName` 设为 `true`，目录配置设为 `false`，现在验证结果为 `false`。

## 配置项的作用范围

每个配置项声明允许在哪些位置设置。合并每一层前，先按配置来源和目标范围逐项判断。超出范围的设置不参与合并，保留已继承的值。同一配置块中的其他有效项照常参与合并。通过这一步后，标量、映射和数组仍按原有结构规则合并。

`Lua.runtime.version` 只按项目工作区确定。客户端与启动配置提供基础值，客户端工作区根配置可以为各项目指定共同版本。拆分后，子工作区可在自己的根配置中覆盖版本，也可由客户端工作区根配置用[精确指向该工作区目录的路径规则](#根配置拆分工作区)指定。`[./tools]` 只有在 `tools/` 是已声明的工作区时才能修改版本。普通子目录、单个文件、共享源码和依赖库都沿用所属项目工作区的版本。

[配置查询](../../script/config/config.lua)限定版本的作用范围。同一个项目 Scope 的普通 Lua 文件、版本诊断和[标准库生成](../../script/scope/load.lua)使用同一版本。元编程块仍按 Lua 5.5 解析。

## 项目标准库的可用性

普通项目通过 [`Lua.runtime.builtin`](../../openspec/specs/configuration-inheritance/spec.md#requirement-项目工作区可按库或函数禁用或弃用内置声明) 描述宿主提供的标准库。它与 `Lua.runtime.version` 的[作用范围](#配置项的作用范围)相同。即便 Lua 版本相同，服务端和客户端也可以提供不同的标准库。该配置只影响语言服务生成的内置声明，不改变实际运行环境或元编程沙盒的权限。

```json
{
    "runtime.builtin": {
        "debug": "disable",
        "os.execute": "disable",
        "os.exit": "deprecated"
    }
}
```

整库和单个函数都支持以下两种限制。

- `disable` 省略对应的内置声明。示例中不提供 `debug` 库和 `os.execute` 的内置补全、签名或定义，`os.clock` 仍可用。项目自行声明同名函数时，按项目声明正常解析。
- `deprecated` 保留内置声明、签名、文档和类型推断，使用处沿用[弃用诊断](../../script/feature/diagnostic/providers/deprecated.lua)。示例中 [`os.exit`](../../meta/template/os.lua#L60) 仍保留 `never` 返回类型。

[配置模板](../../script/config/template.lua)保留已有键值，扩展函数名和 `deprecated`，并在[生成标准库](../../script/scope/load.lua#L501)时应用工作区的有效配置。生成内容不同的工作区不能共用同一份[缓存和生成目录](../../script/scope/meta-builder.lua#L34)。VM 继续根据可见声明求值。

### 标准库成员的版本提示

[保留适用版本](../../openspec/specs/configuration-inheritance/spec.md#requirement-保留标准库成员的版本信息)便于解释为什么当前版本没有某个成员。默认补全和类型求值仍使用当前工作区的可见声明。引用未解析且能确认属于标准库时，才参考[跨版本信息](./v4-stdlib-2026-12-16.md#成员可用性)。同名局部变量、项目补充的实现或宿主禁用的成员不能仅凭名字判为版本不符。

工作区版本会影响所有文件的语法和标准库。单处引用不足以判断项目要更换运行时，暂不恢复由这类提示直接改写 `Lua.runtime.version` 的快速修复。

标准库在[生成阶段](../../script/scope/meta-builder.lua)按显式运行时集合筛选，同一库的共同部分保留在一份模板中。LuaJIT 独立匹配，允许同一成员在不连续的版本中出现。库和成员开关先于默认集合生效。生成目录分别保存可见文件清单和缺失成员的适用版本，模块专用声明不作为缺失的全局名。签名、重载和参数包表达调用行为，格式串决定的返回序列沿用元编程。

### 第三方库版本

[工作区选用的版本](../../openspec/specs/configuration-inheritance/spec.md#requirement-工作区声明第三方库版本)由项目在 `.luarc.json` 中声明。VS Code 使用带 `Lua.` 前缀的同名设置。

```json
{
    "runtime.libraryVersions": {
        "love": "11.4",
        "myEngine": "2.3.1"
    }
}
```

库作者在目标声明上写明库名和条件。

```lua
---@version love >=11.4
function love.render() end
```

库名按原样匹配。支持精确版本及 `=`、`==`、`<`、`<=`、`>`、`>=` 单个比较。版本逐段比较，因此 `11.10` 高于 `11.4`，而 `11.4.0` 和 `11.4` 相等。暂不解释预发布标签、通配符或复合范围。库未配置、版本无法比较或定义不唯一时不提示。

第三方库声明保留在当前作用域。VM 索引带库名的版本注解，[诊断](../../script/feature/diagnostic/providers/version-mismatch.lua)按定义位置匹配声明，读取当前工作区配置。只缓存快照上的条件，切换工作区或修改版本不复用匹配结果。内置模板中的运行时列表不参加这一检查。

### 垃圾收集模式切换签名

[跨版本实测](./v4-stdlib-2026-12-16.md#collectgarbage)确认，Lua 5.5 能执行旧式调用，但额外实参不会改变设置。为避免签名帮助误导用户，[模式切换重载](../../openspec/specs/luacats-function-signatures/spec.md#requirement-标准库按版本声明垃圾收集模式切换参数)只声明模式名，调参由 `param` 表达。Lua 5.4 的调参实参仍有效，保留在各模式的重载中。

## Addon 与库路径

[Addon 复用外部库挂载](../../openspec/specs/configuration-inheritance/spec.md#requirement-addon-通过库路径挂载)。VS Code 扩展负责发现可安装的包、安装和管理。客户端向语言服务提供当前环境下的 Addon 根目录。项目将库目录写入 `workspace.library`，使用 `${addons}` 引用该根目录。不同开发者可以共用项目配置。

```json
{
    "workspace.library": ["${addons}/love2d/library"],
    "runtime.libraryVersions": { "love": "11.5" }
}
```

示例中的子目录取决于 Addon 的实际布局。挂载目录和选用 API 版本分别生效。服务端按普通依赖库加载声明与元编程代码，沿用工作区的可见性和信任规则。版本配置只用于声明检查，不负责选择或下载安装包。无需引入包清单、依赖求解或新的 `workspace.addons` 配置。

服务端在库路径开头展开 `${addons}`。优先使用初始化选项 `addonsPath`，其次读取启动配置、客户端设置中的 `Lua.addonRepositoryPath`，最后兼容初始化选项 `storagePath` 下的 `addonManager/addons`。没有可用根目录时跳过该项。后缀按文件系统路径处理，拒绝父目录跳转。

## 外部库的配置继承

通过 `Lua.workspace.library` 挂载的工作区外部目录，在[配置继承](../../openspec/specs/configuration-inheritance/spec.md#requirement-外部库继承挂载它的工作区根配置)时视为工作区根目录的直接子目录。库仍有自己的 Root。普通设置先取工作区根配置，再从库根目录到目标文件所在目录逐层应用 `.luarc.json` 或 `.luarc.jsonc`。不沿库的磁盘路径向库根之外查找配置。库内设置只影响库内对应范围，不能改变工作区的挂载列表。

例如，项目挂载 `../shared` 时，`shared/utils.lua` 使用挂载项目的 Lua 版本。库作者可以在 `shared/.luarc.json` 中补充 `diagnostics.globals`，但不能为库单独指定 Lua 版本。匹配该文件的[路径规则](#按路径指定配置)仍按从内向外的顺序应用，挂载项目的路径规则优先于库内规则。

同一个外部库被多个工作区挂载时，各工作区独立计算该库文件的有效配置。当前[目录扫描](../../script/scope/load.lua#L78)会读取库内配置，但 [Config:get](../../script/config/config.lua#L185) 仍会按工作区路径过滤查询。实施时需要区分已挂载的 Root 和[未挂载的外部路径](../../test/config/init.lua#L55)。

## 共享源码与依赖库

用户共同维护的源码目录通过 [`workspace.shared`](../../openspec/specs/workspace-context/spec.md#requirement-显式区分共享源码与依赖库) 挂载，第三方依赖通过 `workspace.library` 挂载。两者在各自的项目 Scope 中都有独立的 Root，使用该项目的语义环境。共享源码可以参与跨工作区重命名。依赖库即使位于客户端工作区内，也保留原有的重命名限制。

各工作区的引用指向[同一处共享声明](../../openspec/specs/workspace-context/spec.md#requirement-共享源码的重命名覆盖各工作区中指向同一声明的引用)时，从声明或任一引用发起重命名，结果一致。各工作区的 VM 分别查找该声明的引用并检查冲突。合并编辑时，同一文件的同一位置只改一次，无关的同名符号保持不变。任一工作区发现命名冲突或需要修改依赖库时，整次重命名失败，不返回部分编辑。

当同一处共享引用在各工作区指向不同声明时，从其中一端发起重命名需要[选择修改范围](../../openspec/specs/workspace-context/spec.md#requirement-共享引用指向不同声明时由用户选择重命名范围)。例如 `server/types.lua` 和 `client/types.lua` 分别声明 `PlayerId`，`shared/utils.lua` 的同一处注解在两端各自引用本端的声明。从 `server` 发起改名时，提示用户前两种选择可能使哪一端的共享引用失效。

| 选项 | 修改范围 | 对共享引用的影响 |
| --- | --- | --- |
| 只改server | `server` 内的声明和引用 | `shared` 保留旧名，服务端可能找不到原声明 |
| server与shared | `server` 内的声明和引用，以及 `shared` 中的相关引用 | `shared` 使用新名，客户端可能找不到对应声明 |
| 全部 | 两端各自的声明和引用，以及 `shared` 中的相关引用 | 两端同步改名，共享位置只改一次 |

从 `client` 发起时对调两端名称。可复用[模块路径更新的确认交互](../../script/language-server/capability/workspace/did-rename-files.lua#L42)。关闭提示或未取得明确选择时取消操作。返回编辑前重新检查参与工作区的快照。若无法完整生成所选范围的编辑，提示手动处理，不自动缩小范围。

从共享引用本身发起时，若能核对完整范围，可以一起修改两端的声明、各自的引用和共享位置。切换编辑上下文不改变联合修改的范围。

[重命名入口](../../script/language-server/capability/language-features/rename.lua)从各工作区独立查询共享位置的定义和引用，核对声明集合和快照后按源码位置合并编辑。[编辑位置检查](../../script/feature/rename.lua)允许项目与共享源码，继续保护依赖库。

## 共享文件的工作区切换

当同一文件通过 `workspace.shared` 或 `workspace.library` 被多个工作区挂载，且没有直接所属的项目工作区时，用户可以选择[编辑该文件所用的工作区](../../openspec/specs/workspace-context/spec.md)。默认沿用 [Scope 查找顺序](../../script/scope/scope.lua#L481)，选用最先注册的匹配工作区。客户端可通过状态栏等入口显示当前选择并提供切换。文件直接属于工作区时，仍按现有的工作区归属规则处理。

例如，`server` 和 `client` 都挂载 `shared/`，分别为 `Game` 声明不同的成员。直接编辑 `shared/utils.lua` 时，切换到 `client` 后，悬浮、补全和诊断一起使用客户端的配置和语义。切换不要求修改或重新打开文件。切换前发出的请求即使稍后完成，也不能覆盖当前结果。

每个工作区继续使用自己的 VM 分析项目内对库的引用。[共享文件的编辑](../../script/scope/scope.lua#L560)仍传给所有使用该文件的工作区。用户切换编辑上下文不会改变其他工作区的配置、挂载关系或语义结果。

## 共享源码的磁盘编码

同一 URI 的源码由各工作区共用一份 `serverText`。当 `Lua.runtime.fileEncoding` 冲突时，在当前使用该文件的工作区中，[由最先注册的工作区决定磁盘编码](../../openspec/specs/workspace-context/spec.md#requirement-共享源码按最先注册的工作区配置解码)。异步读取的完成顺序和编辑上下文切换都不影响选择。各工作区仍按自己的 Lua 版本和语法配置解析这份文本。

文件打开时，各工作区沿用 [File:getText](../../script/file/file.lua#L39) 返回的客户端文本。关闭后恢复共用的磁盘文本。当前[首次加载](../../script/scope/load.lua#L214)和[文件刷新](../../script/scope/load.lua#L410)分别按发起读取的工作区配置解码，再写入同一份 `serverText`。实施时两条路径需要使用相同的编码选择规则。

## 按路径指定配置

把第三方库复制到项目中时，可以在项目自己的 `.luarc.json` 或 `.luarc.jsonc` 中为指定文件或目录配置诊断，无需改动库源码或库自带的配置。方括号内的路径相对于声明规则的配置文件所在目录解析。

```json
{
    "[./thirdparty/]": { "diagnostics.enable": false },
    "[./thirdparty/lib.lua]": { "diagnostics.enable": true }
}
```

目录规则匹配该目录及其子目录中的文件。目标为目录时，`[./server]` 和 `[./server/]` 等效，均不匹配 `server-tools/`。文件规则只匹配指定文件。匹配规则中符合[作用范围](#配置项的作用范围)的设置参与[结构合并](../../openspec/specs/configuration-inheritance/spec.md#requirement-重叠的路径规则按声明目录和目标范围依次合并)。优先级分两步确定。

1. 不同配置文件之间，外层项目的路径规则优先。即使 `thirdparty/.luarc.json` 为 `[./other.lua]` 单独启用诊断，项目的 `[./thirdparty/]` 仍会关闭该文件的诊断。
2. 同一份配置中，目标范围越小，优先级越高。先应用父目录规则，再应用子目录规则，最后应用精确文件规则。示例中 `thirdparty/lib.lua` 重新启用诊断，交换两个键的书写顺序不影响结果。

路径规则未涉及的设置继续保留。`Lua.workspace.library` 只能写在工作区根节点的普通设置中，即使路径规则精确指向工作区目录，也不能改变挂载列表。

## 目录间的诊断配置继承

[诊断配置](../../openspec/specs/diagnostic-configuration/spec.md)先看配置来源，同层再看匹配精度。`Lua.diagnostics.neededFileStatus` 和 `Lua.diagnostics.severity` 分别按诊断 ID 选择优先级最高的匹配层。普通目录设置就近优先，[路径规则](#按路径指定配置)仍由外层项目优先。同一层内，精确 ID 优先于 glob。这样子目录可以用 `unused-*` 批量覆盖父目录给 `unused-local` 单设的等级，也可以在本层为它另开例外。

等级和生效范围保留对象形式。同层有多个 glob 匹配时，优先选非通配符字符更多的模式，数量相同则由实现按固定顺序选择。无需推断模式间的包含关系，也无需用户排列规则。需要明确结果时可在同层写出精确 ID。

客户端与启动配置仍按[配置来源与默认值](#配置来源与默认值)先做整项覆盖。后续合并要保留匹配项所属的配置层。仅凭 [Config:get](../../script/config/config.lua) 逐键合并后的映射，无法区分精确 ID 来自父目录还是与 glob 同层。禁用列表继续按[数组规则](#目录间的数组配置继承)继承。

## 目录间的数组配置继承

可按目录配置的数组遵循统一的[继承语法](../../openspec/specs/configuration-inheritance/spec.md)，合并时只看数据结构。诊断禁用列表、模块搜索路径和非标准符号使用同一套操作。默认先继承上层的有效数组，再加入本层条目。显式写出 `"..."` 可以指定继承内容的位置。

| 数组元素 | 含义 |
| --- | --- |
| `"xxx"` | 加入普通值 |
| `"+ xxx"` | 按字面量加入 `"xxx"`，例如 `"+ ..."` 加入字符串 `"..."` |
| `"- xxx"` | 移除值 `"xxx"` |
| `"..."` | 在此处展开上层的有效数组 |
| `"- ..."` | 屏蔽上层数组，只使用本层内容 |

合并结果中每个值只保留一份。普通添加、显式添加和展开上层数组都按出现顺序处理。已存在的值再次添加时，保留原位置。

增删指令中的正负号后必须紧跟一个空格。例如，上层已启用 `!=` 时，以下配置将它移除，同时加入 `+=` 和 `-=`。

```json
{
    "runtime.nonstandardSymbol": ["+=", "-=", "- !="]
}
```

[数组合并](../../script/config/config.lua)默认继承上层，原先依赖整体覆盖的项目可以显式屏蔽继承。`Lua.workspace.library` 只在[有权声明挂载的根目录](#拆分后的库路径继承)之间使用这套数组规则。

## 模块搜索顺序

普通模块按调用文件的有效 `runtime.path` [依次匹配搜索模板](../../openspec/specs/ast-snapshot/spec.md#scenario-模块查找优先遵循搜索模板顺序)。先按模板在数组中的顺序排列候选，同一模板内优先选择距调用文件目录较近的文件，距离相同时按文件 URI 升序排列。`runtime.pathStrict` 只影响哪些文件能匹配模板。排除调用文件自身后，同一文件命中多个模板时只保留最先命中的模板。

例如项目同时有 `config.lua` 和 `lib/config.lua`，有效搜索路径为 `["lib/?.lua", "?.lua"]`。从 `main.lua` 和 `lib/main.lua` 查询 `config` 时，`lib/config.lua` 都排在第一位。若同一模板匹配多个文件，调用位置仍可能影响它们的先后顺序。

[Scope:searchFiles](../../script/scope/require-path.lua)按模板顺序排序，只在同一个模板内比较距离。[模块返回值查询](../../script/scope/scope.lua#L90)取第一项，[模块名的定义跳转和悬浮](../../script/feature/helper.lua#L612)沿用同一顺序和匹配模板。保留具名 `@meta` 模块的查找规则。

## 根配置拆分工作区

在 VS Code 中打开整个 `project/` 时，可以在根目录的 `.luarc.json` 或 `.luarc.jsonc` 中用 [`workspace.folders`](../../openspec/specs/workspace-context/spec.md#requirement-拆分后只创建显式列出的项目工作区) 列出目录路径。每个目录对应一个项目工作区，以规范化的目录 URI 标识。重复列出同一目录只创建一个工作区。客户端工作区负责组织这些工作区，根目录不会自动成为兜底工作区。

```json
{
    "workspace.folders": ["./server", "./client"],
    "workspace.shared": ["./shared"],
    "workspace.library": ["./thirdparty"],
    "runtime.version": "Lua 5.4",
    "[./server]": { "runtime.version": "LuaJIT" }
}
```

`workspace.folders` 只列目录。符合[作用范围](#配置项的作用范围)的设置可以写在根配置的[路径规则](#按路径指定配置)中，也可以写在各自的目录配置中。示例中 `server/` 使用 LuaJIT，`client/` 继承 Lua 5.4。路径规则只调整匹配范围内的设置，不创建工作区。

拆分后，各子工作区仍[继承项目根目录的普通设置](../../openspec/specs/configuration-inheritance/spec.md#requirement-拆分后的子工作区继承项目根目录的普通设置)。从 `project/.luarc.json` 或 `project/.luarc.jsonc` 开始，沿各自的目录逐层合并。子工作区可以覆盖标量、调整映射或增删数组项，兄弟工作区的设置互不影响。

示例中两个工作区分别分析[共享源码与依赖库](#共享源码与依赖库)。`shared/` 和 `thirdparty/` 都不会单独创建工作区。直接打开两者中的文件时，可以[切换工作区](#共享文件的工作区切换)。`tools/` 在两个工作区目录之外且未被挂载，因此不参与项目扫描。直接打开 `tools/build.lua` 时沿用[单文件模式](../../script/language-server/capability/document-synchronization/did-open-text-document.lua)。要将 `tools/` 作为独立项目分析，需显式将它加入工作区列表。

[语言服务](../../script/language-server/language-server.lua)为客户端工作区解析根配置，给每个配置工作区建立独立 Scope。层次如下。

```text
客户端工作区 project/
├── 配置的工作区 server/
│   ├── 项目 Scope（可包含多个 Root）
│   └── 元编程 Scope
└── 配置的工作区 client/
    ├── 项目 Scope（可包含多个 Root）
    └── 元编程 Scope
```

## 嵌套工作区的文件归属

`workspace.folders` 可以同时列出父目录和子目录。例如 `[".", "./tools"]` 显式将项目根目录和 `tools/` 分成两个工作区。[父工作区自动排除嵌套工作区](../../openspec/specs/workspace-context/spec.md#requirement-父工作区自动排除嵌套工作区)，无需再配置 `workspace.ignoreDir`。普通项目文件归包含它的最内层工作区，与列表顺序无关。主项目仍分析 `src/` 和 `tools-extra/`，不会从 `tools/` 自动引入全局变量、类型声明或模块。

父工作区可通过 `workspace.shared` 挂载子工作区内共同维护的源码，也可通过 `workspace.library` 挂载依赖库。直接编辑挂载范围内的文件仍优先使用所属子工作区。自动排除只影响项目文件归属，沿用原有的[配置继承](#配置来源与默认值)和[元编程资源读取范围](#拆分后的元编程资源读取)。

当前 [Scope:findRoot](../../script/scope/scope.lua#L399) 在同一 Scope 内选择路径最具体的 Root，[扫描](../../script/scope/load.lua#L186)和[文件监听](../../script/scope/load.lua#L304)据此区分项目文件与库文件。拆分后，两个项目分属不同 Scope，扫描和文件变更也要遵守同一条工作区边界。

## 自动预加载限制

[文件数与单文件大小限制](../../openspec/specs/workspace-context/spec.md#requirement-自动预加载保留文件数量和单文件大小限制)分别控制服务端主动扫描大量源码和单个大文件的成本。保留这两项设置及现有默认值。相同项目和配置在达到上限时应选中相同的一组文件，避免扫描顺序改变可见声明。[加载流程](../../script/scope/load.lua#L206)先收集候选再并发读取，可以按稳定顺序选择候选，避免用异步任务完成顺序分配名额。

客户端主动打开文件表示用户需要编辑该文件，不受自动预加载上限阻挡。仅因超限而跳过的文件不因此被标为忽略文件。命中忽略规则的文件仍按[独立作用域规则](#主动打开被忽略文件)处理。

[扫描实现](../../script/scope/preload.lua)按挂载顺序让项目和共享源码共用名额，各根内按 URI 排序。沿用 V3 的十进制 KB 和边界，磁盘字节数达到上限即跳过，不占文件名额。内置库、外部依赖库和显式 CLI 全量检查不受限。仅因超限跳过的文件主动打开时暂时加入模块路径，关闭后撤销。

## 主动打开被忽略文件

工作区忽略的文件可能是与项目无关的脚本。过去在打开期间临时把它们纳入项目 VM，会让项目看到这些脚本中的全局变量和类型声明。

被忽略且没有其他有效项目归属的文件沿用[单文件模式](#根配置拆分工作区)。客户端发送 `textDocument/didOpen` 时，每个文件各自使用独立的 Scope 和 VM，保留文件内的编辑查询。打开和编辑都不把该文件发布到忽略它的工作区 VM。同时打开的多个被忽略文件也互不共享声明，关闭时分别释放。

[配置继承与语义隔离](../../openspec/specs/workspace-context/spec.md#requirement-主动打开被忽略文件时隔离语义并继承配置)分别处理。按文件路径读取工作区的有效设置，保留 Lua 版本、非标准语法、标准库配置、诊断设置和专门为该路径编写的规则。保留被忽略的身份以判断 `Lua.diagnostics.ignoredFiles`。提供相应标准库和公共工具类型，不扫描项目源码，也不继承项目的共享源码和依赖库挂载。

[VS Code 状态栏](../../script/language-server/status.lua#L9)的工作区列表把所有单文件 Scope 汇总到一个“独立文件”分类，包括主动打开的被忽略文件、工作区外文件和拆分后没有被任何项目接纳的文件。各文件仍独立解析配置和管理生命周期。

实施时需一起核对[打开文档](../../script/language-server/capability/document-synchronization/did-open-text-document.lua#L11)、[文件归属](../../script/scope/scope.lua#L278)和[文档变更](../../script/scope/scope.lua#L620)。当前路径归属判断未检查忽略规则，变更也会刷新已经持有该文档的 Scope。

## 拆分后的库路径继承

各子工作区继承客户端工作区根目录的 `Lua.workspace.library`。子工作区根目录可以用[数组继承语法](#目录间的数组配置继承)调整自己的挂载列表。普通子目录、路径规则和库内配置不能修改挂载列表。

[库的相对路径](../../openspec/specs/configuration-inheritance/spec.md#requirement-子工作区继承库列表并按声明目录解析路径)以声明该项的配置文件所在目录为基准。增删和去重比较规范化后的路径。例如 `project/.luarc.json` 声明 `"./shared"`，`server/.luarc.json` 声明 `"- ../shared"` 时，仅 `server/` 移除 `project/shared/`，`client/` 仍然挂载该库。两层都写 `"./lib"` 时，服务端会挂载 `project/lib/` 和 `project/server/lib/`。

[Config](../../script/config/config.lua)先识别数组指令，再根据各层声明目录解析相对挂载路径。展开上层数组时直接复用已解析的路径。客户端设置和启动配置使用客户端工作区作为基准。

## 拆分后的元编程资源读取

拆分后，`readServerText` 和 `readDiskBytes` 的普通相对路径仍从当前子工作区根目录解析。[读取范围](../../openspec/specs/metaprogram/spec.md#requirement-拆分后的元编程以所属客户端工作区为读取边界)覆盖所属客户端工作区。以 `project/server/` 为例，`config.json` 指向服务端自己的配置，`../assets/skills.json` 和 `../client/config.json` 也可读取。读取这些文件不要求挂载对应目录，也不会扩大服务端的 Lua 扫描或索引范围。

客户端工作区之外，外部库中的元编程仍能读取自身定义所在 Root 的资源。共享函数沿用定义位置和入口限制，纯文件级诊断仍禁止跨文件读取。缓存命中时也要检查实际目标。

[资源读取](../../script/metaprogram/resources.lua)用 `scope.uri` 解析普通相对路径，用 `scope.clientRoot` 检查访问范围。公共资源可以位于所有子工作区的扫描范围之外，变更时仍应让每个依赖它的 Scope 分别更新缓存和相关结果。

## 名称引用与增量失效

跨文件依赖按文件对去重，并[记录名称查询的反向依赖](../../openspec/specs/eval-context/spec.md#requirement-名称引用和查询依赖不以声明存在为前提)。文件 A 查询类型名 `Player` 时，即使没有声明，也知道 A 依赖这个名字。后来 B 声明它时，原先没有从 A 到 B 的文件依赖，名称索引仍能找到 A。已经命中的查询同样要保留名称依赖，因为新增声明可能遮蔽旧目标或改变同级合并结果。

引用位置和查询依赖可以复用按名称组织的候选，但两者的粒度不同。

- 查找引用需要当前快照中的每个使用位置，无需先运行诊断或找到定义。沿用[共享全局名的做法](../../script/vm/ast.lua#L1827)，按名字筛选后再核对绑定。类型名、值名以及不同 Scope 的同名引用各自解析，不能仅凭拼写相同合并。
- 增量失效只需知道哪些文件依赖该名称。同一文件的多处引用只贡献一次名称依赖。跨文件查询可能由求值间接发起，已查到的引用位置不能代替完整的文件依赖。声明新增、改名、撤销或可见性变化后，按受影响的名称找到候选文件，再沿反向文件依赖传播。无法证明安全时沿用保守失效范围。

发布、替换和撤销文件时同步更新其引用贡献。移除最后一处直接引用时，先撤回对应位置。只有该文件也不再通过其他查询依赖这个名字时，才移除它的名称依赖，保留其他文件的贡献。区分仅有引用位置变化和可见声明集合变化，避免把移动读点当作新增声明。具体缓存和调度方式仍按实测成本评估。

## 诊断和交互

诊断先核对源代码和注解，再按[诊断流程](./diagnostic-workflow.md)定位。语法错误快速报告，语义诊断使用后台优先级。推送与拉取复用同一份结果。LSP 只负责协议、坐标和客户端能力，语义功能复用 VM 查询。

- [LSP 恢复清单](./lsp-restoration-tasklist.md)跟踪交互功能、协议边界和待恢复能力。
- [诊断边界原文](../../openspec/changes/rewrite-ast-vm/design.md#诊断边界)保留各诊断、运算符、异步回调和成员可见性的详细约定。
- [增量分析原文](../../openspec/changes/rewrite-ast-vm/design.md#减少编辑后的重复计算)记录连续输入、缓存复用和性能验证的设计依据。
