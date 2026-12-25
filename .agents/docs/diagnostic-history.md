# 诊断实践纪要

## LuaCats 诊断名称（2026-12-25）

将 17 项内置注解诊断改为 `cats-`。对照本地 `3.19.4` 标签后，仅为其中 13 项保留 V3 名称。配置回归中，旧的 `doc-missing-*` 没有覆盖 `luadoc` 分组，改用 `cats-missing-*` 后恢复预期。保留两种模式的对照，详见[注解台账](../skills/luals-server-dev/references/facts/annotations.md#luacats-诊断前缀和-v3-输入2026-12-25)。

## Y3 局部类默认值与调用结果补全（2026-12-25）

ZL1 和 DM44 客户端的 Y3 均为 `db300e1`。另一个文件给 `NPBehave.Context` 补写两项后，跨文件只读到这两项。恢复稳定局部类后，`Root.lua` 第 35 行的 `Clock` 为 `NPBehave.Clock`。通过 Insiders 会话模拟输入，直接调用 `GetInstance` 和加括号后补全均得到同样的七个成员，函数本身不再暴露签名内部字段。

两个客户端分别完成 259 和 1182 项诊断，各从两条警告降到一条。剩余警告是 `Unit:get_team` 将兜底值 0 转换为 `py.Camp`。手写封装和引擎声明同时使用阵营与阵营编号两种说法，未实测引擎的返回值，保留原注解。

## DM44 服务端登录方法的前向引用（2026-12-25）

Insiders 完成 447 个文件诊断。第 129 行的调用链恢复签名，原有 7 条警告位置和内容不变。LuaLS 自检新识别出两处数字字段名传给字符串参数，区分数字和字符串键后 546 个文件诊断清零。见[类字段台账](../skills/luals-server-dev/references/facts/classes.md#函数内引用稍后定义的全局表方法2026-12-25)和[视图台账](../skills/luals-server-dev/references/facts/view.md#记录中的数字键2026-12-25)。

## DM44 服务端共享表方法签名（2026-12-25）

Insiders 完成 447 个文件诊断，仍为同位置的 7 条警告。`ac.client.current`、`get` 和 `getByPlayerID` 恢复签名，未修改业务代码。`client/client.lua` 第 129 行在初始化之前读取方法，仍显示 `nil`，单独排查。见[类字段台账](../skills/luals-server-dev/references/facts/classes.md#共享表补默认值后的跨文件成员2026-12-25)。

## DM44 服务端嵌套字段补默认值（2026-12-25）

Insiders 完成 447 个文件诊断，警告由 14 条降至 7 条。仅消除 `records`、`cache`、`onDayMap`、`methods`、`ranks`、`historyRanks` 和 `threadTotalYield` 的同路径初始化误报。未修改项目代码。见[类型检查台账](../skills/luals-server-dev/references/facts/type-check.md#多层字段使用自身旧值补默认值2026-12-25)。

## DM44 服务端日切回调（2026-12-25）

`OnLogin` 注册的回调读取了稍后定义的 `OnPlayerDayCycle`。按所属方法判断初始化顺序后，Insiders 完成 447 个文件诊断，警告从 15 条降到 14 条，只有 `MoshenRank.lua` 第 1030 行的误报消失。未修改项目代码。见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md#s17c-首次观察模块表前的前向方法字段)。

## DM44 服务端同步回调中的回执（2026-12-25）

回执在一个闭包中赋值，外层判空后在另一个内联回调中读取。核对所有重赋值后，Insiders 完成 447 个文件诊断，警告从 16 条降到 15 条，只消除 `EquipEvilsoulTransaction.lua` 第 257 行的误报。未修改项目代码。见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md#同步内联回调读取已判空的捕获变量2026-12-25)。

## DM44 服务端魔魂返还回执（2026-12-25）

同一闭包内给外层变量赋值，检查回执字段后立即取下标。Insiders 完成 447 个文件诊断，警告从 18 条降到 16 条，仅消除 `EquipEvilsoulTransaction.lua` 第 154、155 行的误报。未修改项目代码。见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md#闭包写入外层变量后的字段判空2026-12-25)。

## DM44 服务端邮件视图（2026-12-25）

延迟创建邮件视图后立即定义保存方法，隐式接收者曾混入外层变量的初始空值。Insiders 完成 447 个文件诊断，警告从 19 条降到 18 条，只消除第 119 行的误报。未修改项目代码。详见[类字段台账](../skills/luals-server-dev/references/facts/classes.md#冒号方法定义处的接收者2026-12-25)。

## DM44 服务端自动寻宝记录（2026-12-25）

写入事件表曾清除另一张表上已赋值字段的非空性。按接收者来源判断后，Insiders 仅消除 `CSRecordData.lua` 第 1130、1131 行两条警告，未改动项目代码。交替对照中，加载与诊断合计均值接近，单独诊断均值增加 0.60 秒，回收后 Lua 堆相差约 0.01 MiB。见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md#动态下标写入与局部接收者来源2026-12-25)。

## DM44 服务端装备槽与背包（2026-12-25）

装备槽通过两条路径继承同一祖先，字段查找曾跳过存档基类的必填声明。修复后 Insiders 仅少两条传参和一条返回值警告，未修改项目注解。固定副本两轮诊断耗时和回收后的 Lua 堆见[类字段台账](../skills/luals-server-dev/references/facts/classes.md#多继承中的祖先字段与派生类字段2026-12-25)。

## DM44 服务端模块方法与全局表传参（2026-12-25）

补充宿主方法声明后剩 50 条。读取模块常量不再让 `bind` 提前可见，447 个文件中只消除了第 141 行的 `unbind` 误报。另用原始 `CTX` 声明验证，交换子字段写入顺序不再改变根表能传给哪些参数。详见[类字段台账](../skills/luals-server-dev/references/facts/classes.md#普通模块表的方法与全局表的类来源2026-12-25)。

## DM44 服务端返回角色的属性判空（2026-12-25）

`AntiCheatAttrManager.lua` 的 `_GetCurrentCharacter` 已排除没有属性的角色。调用方第 705 行原来仍要求判空。保留原注解，CLI 与 Insiders 扫描 447 个文件都由 52 条降到 51 条，仅消除此处误报。函数体内动态读取仍为 `any`，调用点的属性恢复为 `ServerCharacterAttributes`，快照方法返回字符串到数字的映射。另用副本测试显式交集，核对了相同的字段和方法类型。详见[返回字段](../skills/luals-server-dev/references/facts/returns.md#返回局部对象时保留共同的非空字段2026-12-25)和[类与记录](../skills/luals-server-dev/references/facts/classes.md#类与具名记录的交集2026-12-25)。

## DM44 服务端元表构造后的方法（2026-12-25）

`hook.lua` 把元表设置在未注解的表上，再定义五个方法。去掉元表的写入回调仍能复现，元编程别名直接返回类型参数也能复现。修复后 CLI 和 Insiders 的 447 文件诊断均由 59 条降至 52 条，仅消除该文件五条字段注入和两条未定义字段误报。详见[类字段台账](../skills/luals-server-dev/references/facts/classes.md#泛型别名返回未注解的表2026-12-25)。

## DM44 服务端导出局部类表（2026-12-25）

三个存储模块把局部类表赋给全局变量。改前右侧显示类名，左侧和跨文件引用显示空表，方法读取为 `nil`。改后 447 个文件的 Insiders 问题面板和 CLI 均由 131 条降至 59 条，仅减少席位、记录、膜拜三个模块的 65、2、5 条未定义字段警告。未改业务代码。详见[类字段台账](../skills/luals-server-dev/references/facts/classes.md#局部类表直接导出到全局2026-12-25)。

## DM44 技能查询的动态下标（2026-12-25）

`CBaseUnit.lua` 第 970 行的 `FindAbility` 没有参数或返回值注解。此前，技能编号通过真值检查后，读取内层表时求值未完成。Insiders 重新加载后，循环变量从 `any` 变为 `CBaseAbility`，方法定义和 `Debug.lua` 第 5873 行都从 `unknown?` 变为 `nil | CBaseAbility`。第 5888 行补建并判空后的技能为 `CBaseAbility`。详见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md#真值键访问索引表2026-12-25)。

## DM44 同时保存编号与配置（2026-12-25）

GM.lua 循环内匹配后同时写入 `testSku` 和 `testCfg`，循环外只在编号为假时提前返回。改前配置在四处读取时均带有 `nil`。改后 Insiders 的第 3779、3781、3791、3815 行均显示索引表，最后一处位于两层回调中。详见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md#局部变量成对赋值2026-12-25)。

未改动 DM44 源码。Insiders 全量诊断 1182 个文件，按完整路径、起止行列、级别、代码和消息比对，警告从 42 条降到 38 条，仅移除上述四条判空警告，没有新增。LuaLS 自检 542 个文件，Information 及以上为零。

## DM44 未注解实例表对外扩展（2026-12-25）

Insiders 完成 1182 个文件的诊断，按路径、行列、代码和消息逐条比对，警告从 47 条降到 42 条，没有新增。移除的五条来自 PetFormUI、FollowerAndPetFormUI、FollowerFormUI。CheckBtnGroups 的列表创建后在其他方法追加，GetGroups 返回原表，外部读取按钮时均显示 `any`。此结果表示允许补充元素，不能证明指定下标一定存在。BaseSecure.lua 的 `layer.key` 仍为整数。

第一次把其他方法的任意写入当作元素推断依据时新增 22 条警告，其中包括把本次调用尚未写入的记录用于此前读点。收紧到建表后填充，保留已有的不确定写入处理，并在模块导出时保留未注解类字段的可扩展性后，这批警告均未出现。

GM.lua 第 3762 行原本确定为空的配置项现在保留索引表与推测空值，进入分支后读到表。循环结束后只检查另一局部变量，第 3779、3781、3791、3815 行的四条警告仍在。没有修改 DM44 源码。见[求值台账](../skills/luals-server-dev/references/facts/eval-context.md#未注解的实例表交给外部后允许扩展2026-12-25)。

## DM44 实例表固定下标读取（2026-12-25）

Insiders 完成 1182 个文件的诊断后，警告从 50 条降至 47 条，按位置与消息比对没有新增。BaseSecure.lua 第 59 行移除两条判空警告，`layer` 从空值变为带推测空值的记录。写入表中的 `key` 在读取处仍为整数，`enc` 与 `checksum` 仍为 `any`。单纯对不完整的表求值回退为 `any` 会丢掉已知字段，已用部分字段未知的表构造式覆盖。

AtkBossEventFormUI.lua 第 641 行移除一条参数类型警告。其他方法按索引填充列表，可见项为零时提前返回，未找到选中项时回退到首项。第 637 行 `target` 保留显式空值，第 641 行只带推测空值。本轮未改项目源码。见[求值台账](../skills/luals-server-dev/references/facts/eval-context.md#实例表的跨方法动态写入与固定下标2026-12-25)。

## DM44 重新选择攻击目标（2026-12-25）

对同一批 1168 个文件分别运行改前与改后服务，警告从 52 条降至 51 条，仅移除 `CrystalAssaultAI.lua` 第 195 行的判空警告，慢元编程信息各 1 条。LSP 实测 `target` 为 `CBaseUnit`。将无目标分支临时改为赋真时恢复可空类型和警告，撤销后再次收窄。另在内存中让第 197 行检查 `crystalOrigin`，水晶与坐标分别为 `CrystalActor` 和 `Vector`，第 200 行警告消失。项目文件未改。见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md#局部条件变量重写后的判空2026-12-25)。

## DM44 目标缓存的闭包读取（2026-12-25）

`CrystalAssaultAI.lua` 在外层按地图编号初始化分组，再调用局部函数添加目标。复扫 1168 个文件，警告从 55 条降至 52 条，仅移除第 58、61、63 行的判空警告，另有 1 条信息。主线本次耗时 76.62 秒，峰值工作集 359.86 MiB，改前两轮均值为 77.01 秒和 360.10 MiB。未修改项目源码。详见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md#闭包读取外层同键写入2026-12-25)。

## DM44 召唤物判断的单向收窄（2026-12-25）

`MonsterActor.lua` 的 `IsMercSummon` 先用已有方法判断召唤物，再检查技能编号。调用者提前返回后可直接访问 `m_iConfigId`，失败分支仍可能包含其他召唤物。无需改动项目源码或增加包装函数注解。DM44 客户端复扫 1168 个文件，警告从 56 条降至 55 条，只有第 21 行的未定义字段警告消失，另有 1 条信息。详见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md)。

## DM44 中部分实参未知的泛型调用（2026-12-24）

`buff_1120.lua` 的 `fearData` 含有无法求值的字段。改前传入该表会丢失 `AddNewBuff` 的编号绑定，改后 CLI 悬浮显示编号 `1121`，`fear` 在查询、新建和后续判断处均为 `buff_1121 | nil`。DM44 客户端 1168 个文件仍为 56 条警告和 1 条信息，警告逐项一致。LuaLS 自检曾因完全未知的迭代器输入新增两条诊断，限定为部分实参已知后归零。详见[返回值台账](../skills/luals-server-dev/references/facts/returns.md)。

## DM44 的 Buff 编号归一化（2026-12-24）

`CBaseUnit.lua` 的 `AddNewBuff` 允许不同形式的编号，转换后复用原参数。修复前传入 `CreateBuff` 时仍按完整的泛型约束检查，修复后悬浮为 `integer`。DM44 客户端 1168 个文件复扫，警告由 57 条降到 56 条，只消除了该处误报，另有 1 条信息。详见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md)。

## 初始化假定保留推测空值（2026-12-24）

前置声明的闭包读点和未声明实例字段的跨方法读取曾丢失初始化假定中的空值。现在这两处都保留 `nil~`，判空后仍能看到空值分支。已知执行过早的调用和显式可空字段继续检查。互相引用的两个局部函数没有提前调用时，悬浮仍显示 `function`。详情见[类型检查台账](../skills/luals-server-dev/references/facts/type-check.md)。

## DM44 跨闭包追加与空表重置（2026-12-24）

`commercial_skill_bonus.lua` 的三个闭包分别追加、倒序读取和重置数组。重置前后的两个空表在读点形成联合。只识别单个空表时，第 85、86 行把记录当成了确定的空值。复用同一绑定的追加点并保留记录的可解析字段后，1,168 个文件中的警告从 63 条降到 61 条，仅这两处消失。独立 CLI 会话中，读取结果为 `{ unit: CBaseUnit~, value: integer } | nil~`。最终复扫用时 78.56 秒，峰值工作集 356.12 MiB。未修改项目文件。

## DM44 泛型首项返回值（2026-12-24）

移除专用非空数组重载，改用泛型首项返回类型后，DM44 客户端检查 1,168 个文件，63 条警告与上一轮逐项一致。两次独立检查分别耗时 80.61 秒和 78.76 秒，峰值工作集约为 356 MiB。单次对照仅用于检查明显退化。参见[数组首项回归](../../test/vm/nonempty-array.lua)。

## DM44 形参写入与队列读取（2026-12-24）

`AchievementBroadcastUI.lua:85` 和 `NewSystemUnlockUI.lua:39` 都在长度检查和取队首之间查询界面可见性。普通调用保留非空证明，`mutable` 形参撤销对应实参的证明。成就队列取出的值为 `{ achvId: integer }`。解锁队列从空表开始，写入的事件字段本身是 `any`，取出后仍为 `any`。参见[实测台账](../skills/luals-server-dev/references/facts/type-check.md#形参写入与读点收窄2026-12-24)。

整表反推曾造成总数相同的两份结果。中间版本把跨调用保留的字段真假用于排除接收者类型，导致 `CBaseItem.lua:367` 的方法解析为 `any`，第 377 行多报判空。同时 `BattlePassFormUI.lua:490` 的方法签名丢失，漏掉原有参数警告。限制旧字段事实的使用范围后，前者的 `GetAbsOrigin` 再次返回 `Vector`，后者的 `_SelectTab` 恢复整数参数检查。`beam.lua` 在两个参数之间调用高度转换，不能由此丢掉目标类型的分支判断。面板与 `6c43fa744` 相比从 65 条降至 63 条，只有两处队列判空消失。

独立副本使用同一宿主串行检查 1,168 个文件。基线耗时 79.04 秒、峰值工作集 360.04 MiB，最终版本耗时 80.61 秒、峰值工作集 356.39 MiB。两次各有一条额外的元编程耗时信息。单次测量用于观察开销，不据此判断稳定趋势。

## 局部表在互斥分支中传参（2026-12-24）

DM44 客户端 `ability_4410.lua` 先创建带公共字段的 `moverData`，再在两个分支分别补齐追踪或直线移动参数。旧版仅在存在签名写入等情形下登记整表实参，普通调用可能按源码位置收集写入，导致当前分支必填字段变为可选，另一分支的字段也出现在悬浮里。现在复用实参遍历和当前读点可达写入，见[实参检查台账](../skills/luals-server-dev/references/facts/type-check.md#分支内整表传参2026-12-24)。

同一宿主串行检查原工程的 1,168 个文件。从 `27359c6f1` 到本次修改，警告从 67 条降至 65 条，只消除第 145 和 150 行的参数不匹配。旧版用时 87.21 秒、峰值工作集 360.07 MiB，新版用时 79.43 秒、峰值工作集 356.46 MiB。两次各有一条元编程耗时信息，单次对比仅用于排查明显开销。

## 按形参真假筛选返回值（2026-12-24）

DM44 客户端 `ability_4410.lua` 第 107 行读取飞行物的最后位置。坐标复制函数对真值输入返回向量，对假值返回空值。单个形参的真假关系可以由函数体推断，见[返回值台账](../skills/luals-server-dev/references/facts/returns.md#单个形参的真假与返回值2026-12-24)。

实际调用还受输入来源影响。`LocalEvent.lua` 第 93 行把回调数据声明为 `any`，事件名没有关联 `EventData.EVENT_ABILITY_SPELL_STARTED`。`buff_1122.lua` 的事件回调和处理方法中，目标及坐标都缺少具体类型。`LaunchOrb` 是另一个文件里的方法，局部函数的唯一调用点推断不覆盖这里。单位和物品都提供 `GetAbsOrigin` 和 `Y3`，仅凭方法名也无法选定一个类。第 122、134 行的目标方法不能解析，第 85 行初始化又依赖同一个方法。即使经过第 86 行的判空，求值未完成的坐标在第 87 行仍显示为 `any`。

Insiders 原工程复查仍为 68 条警告。CLI 用相同配置串行检查项目副本和原工程，每次检查 1,168 个文件。仅在副本给 `LaunchOrb` 的 `target` 增加 `CBaseUnit` 注解，警告由 68 条降至 67 条，仅消除上述第 107 行的判空警告。无需为坐标复制函数声明重载。原工程用时 74.04 秒，峰值工作集 361.44 MiB。前一轮同机原工程为 75.78 秒、357.80 MiB，单次测量只用于排查明显回归。

## 全局变量判空后的读取（2026-12-24）

在 `339af07a3` 上，可空的全局函数提前判空后再经过普通调用，悬浮和参数检查仍保留空值。接入判空收窄后，保护分支中的读取排除空值，独立闭包入口仍需检查。DM44 客户端 `integrity.lua` 第 49 行未声明的 `_PACK_DATA_` 在真分支显示为 `truly`。详见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md#裸全局名的判空收窄2026-12-24)。

Insiders 问题面板复查，LuaLS 自检 571 个文件无诊断，DM44 客户端 1,182 个文件的 68 条警告没有变化。另用同一宿主在两份隔离目录串行检查 DM44，CLI 检查 1,168 个文件，68 条警告的内容与位置相同，另有一条元编程耗时信息。第一轮先旧后新，按日志目录创建到输出文件落盘估算约 81 秒和 77 秒。第二轮先新后旧，进程用时分别为 75.78 秒和 77.73 秒，峰值工作集分别为 357.80 MiB 和 358.24 MiB。未见明显额外开销，两轮数据不足以证明提速。

## 宿主提供的全局变量（2026-12-24）

DM44 的打包脚本在生成代码中注入 `_PACK_DATA_`。源码中没有它的声明，`integrity.lua` 已禁用未定义全局名提示，旧版仍在第 49 行报告不能向函数参数传入 `nil`。临时添加可空函数声明时，保护分支后仍为可空函数。撤回该文件并修改共享环境读取后，两个读点悬浮都为 `any`。此次没有改动全局变量的流收窄。

Insiders 全量复查中，DM44 客户端 1,182 个文件的警告由 69 条降至 68 条，只有该行的参数类型警告消失。LuaLS 自检 571 个文件没有诊断。见[宿主全局名台账](../skills/luals-server-dev/references/facts/binding-diagnostics.md#未声明的宿主全局名2026-12-24)。

## 不可达语句的运行时语义诊断（2026-12-24）

`local_player.lua` 的恢复逻辑已提前返回。上值查询的失败分支仍然成立，可空名称只在不可达的调用处免检。运行时读写、调用和返回检查共用语句可达性。关闭置灰、分批推送、同一行标签、独立函数入口和元编程块的结果见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md#不可达语句的运行时语义诊断2026-12-24)。

串行执行 CLI 检查，DM44 客户端 1,168 个文件的警告从 71 条减至 70 条，DM47 客户端 884 个文件从 303 条减至 302 条，ZL1 客户端 245 个文件从 1 条减至 0 条。逐条比对，三处均只移除了第 99 行的参数类型警告。DM44 仍有一条类库元编程耗时提示。LuaLS 自检 541 个文件无诊断。

## 标准库返回组合与类库同步（2026-12-24）

DM44 客户端 `.tools/merge-files.lua` 将加载结果交给断言，再传给函数转储。原声明让成功路径多出一个可能的错误消息。用 `Lua.LoadResult` 分开两组返回值后，断言只向外转发函数。LuaLS 测试库的覆盖率工具动态加载了解析字节码的函数，在前置声明处补上脚本的实际返回契约。自检 540 个文件无诊断。见[返回值台账](../skills/luals-server-dev/references/facts/returns.md#标准库成功与失败的返回项数2026-12-24)。

utility、ZL1 两端、DM47 两端和 DM44 客户端的类库与服务端逐字节一致。DM44 服务端使用另一版实现，未覆盖。DM44 客户端 1,168 个文件的 71 条警告和 DM47 客户端 884 个文件的 303 条警告，各有一处移除和一处新增。两端各自的合并脚本不再误报。上值查询失败返回零项，两个客户端和 ZL1 客户端都在 `local_player.lua` 第 99 行提示名称可能为空。该代码位于已提前返回的恢复逻辑中，未改动。三处的类库文件均无警告。

## 继承回调截取方法形参（2026-12-24）

`ParamsOf` 改为包含方法接收者后，LuaLS 和 DM44 的类库都从第二项起转发初始化方法的形参。DM44 客户端 CLI 复扫 1,168 个文件，71 条警告的位置和内容均未变化，`Class.Resolve` 仍有慢元编程提示。Insiders 重载后核对 `StoreNavTabUI`、`PuzzleTabUI` 和 `NpcInfoUI`，两个父控件参数仍为 `UI`，角色参数仍为 `NpcActor`，预制体名和固定高度保留可空类型。

同机同路径临时副本使用相同宿主串行复测，切换服务端代码和一处继承回调注解。改前、改后均扫描 1,168 个文件，警告逐条相同。`Class.Resolve` 峰值 CPU 时间分别为 362.559、361.144 毫秒，超过 50 毫秒的调用分别为 8、7 次。两次全程用时分别为 142.61、113.82 秒，单轮顺序测试不能区分预热和代码变化的影响。

## 构造签名与继承回调（2026-12-24）

DM44 客户端的 8 个 UI 类只在继承回调中使用了部分参数。补全各自的 `__init` 签名后，9 条多余实参警告消失。两处第二个参数允许省略，分别保留固定高度和预制体名的可选性。CLI 复扫 1,168 个文件，警告从 80 条降至 71 条，其余警告逐条相同。

在继承回调上展开方法的形参后，Insiders 会话可直接查到 UI、角色和可选参数的类型。试验中若对所有普通回调一并加入可选参数的空值，会额外产生 3 条 RPC 判空警告。最终只在展开形参元组时保留相应的输入类型，普通回调沿用既有规则。见[类字段台账](../skills/luals-server-dev/references/facts/classes.md#从初始化方法向继承回调转发参数2026-12-24)。

## 独立调用登记继承（2026-12-24）

在 DM44 客户端副本中移除两个商店 UI 的手写继承声明，保留业务代码中的类工厂和独立继承调用。旧签名下两处 `self.m_rootUI` 均找不到定义。只调整类库的 `@declareclass` 和对应泛型形参后，`StoreNavTabUI` 可重新跳到 `UIBase`，`StoreItemPageUI` 可重新跳到 `StaticUIBase`，悬浮与原有手写声明一致。没有修改实际项目。登记继承不推断初始化回调的额外形参。

真实项目复扫 1,168 个文件，80 条警告位置与内容未变，另有一条元编程耗时提示。使用相同宿主串行执行 CLI 检查，旧版复测 74.7 秒、峰值工作集 345.3 MiB。所有字符串候选都验证签名时为 78.6 秒、388.0 MiB。全部已知工厂的类名位置一致时，先剔除不在该位置的独立调用候选，最终为 80.5 秒、349.9 MiB。保留位置筛选以降低峰值。单机测量仅作趋势参考。

LuaLS 仓库使用新注解后，仍运行旧解析器的 Insiders 会话出现 90 条成员诊断。只重启该仓库的语言服务并等待 570 个文件检查完成后，Information 及以上为零。回归见 `test/vm/class-factory.lua` 和 `test/feature/class-factory.lua`。

## 元编程提示与赋值跳转（2026-12-24）

DM44 客户端 Insiders 实测，`Class.Resolve` 的慢回调提示从声明末尾的空范围移到正文第一行，80 条警告未变。商店页局部变量 `tab` 在赋值目标和后续读取处都能跳到导航页签的类型声明，普通定义仍回到局部声明。见[慢执行诊断](../skills/luals-server-dev/references/facts/binding-diagnostics.md#元编程慢执行诊断2026-12-15)和 `test/lsp/navigation.lua`。

## 局部条件变量的关联收窄（2026-12-24）

DM44 客户端 CLI 同口径检查 1,168 个文件，警告由 82 条降至 80 条，仅移除符文提示的两条判空误报。另有一条元编程耗时提示。单次基线和最终扫描分别耗时 66.66 秒、67.18 秒，进程峰值工作集分别为 348 MiB、350 MiB。详见[局部条件变量与判空](../skills/luals-server-dev/references/facts/narrowing.md#局部条件变量与判空2026-12-24)。

## 同一方法重复访问缓存（2026-12-24）

DM44 客户端 CLI 复扫 1,168 个文件，警告从 85 条降到 82 条，仅去掉两处幻翼缓存和一处装备解封缓存的判空误报。证据与取反条件的对照见[实例缓存](../skills/luals-server-dev/references/facts/eval-context.md#同一方法先读后写实例缓存)。

## 共享全局表和前向类声明（2026-12-24）

同一份 876 个文件的客户端快照在多个文件间反复访问全局表，重复收集、排序写入来源。单独复用写入计划后，工作区诊断从 212.516 秒降到 56.005 秒，1,379 条诊断的完整明细一致。接入前向类声明和数字类型名修复后，在未修改的原工程上复测为 56.356 秒。上述时间不含加载，快照夹具和编辑器使用的诊断范围不同。见[共享环境计划](../skills/luals-server-dev/references/facts/eval-context.md#多文件交替访问共享表2026-12-24)。

## utility 的循环数组读取（2026-12-24）

在 `test/tamper-checker.lua` 第 72 行，循环按下标写入的元素原先与普通空值合并。改为仅对缺少确定写入的下标补入推测空值后，临时副本将读取结果交给局部变量，悬浮显示 `{} | nil~`。明确写入的空值仍参与检查。详见[未注解数组的推测空值](../skills/luals-server-dev/references/facts/type-check.md#未注解数组的推测空值2026-12-24)。

未改 utility 源码或配置。CLI 检查 74 个文件，Information 及以上诊断从 1 条降到 0 条。Insiders 完成 utility 的 87 份诊断和 LuaLS 的 570 份诊断后，两个问题面板均无 Information 及以上诊断。全量测试通过。

## utility 的回调表接收者（2026-12-24）

utility 的 74 个文件在修复前连续四次报告相同的两处警告。回调表中的 getter 把隐式接收者当成函数表，给实例字段赋字符串时触发 `type-assign-mismatch`。修复后原工程 `test/class.lua` 第 827、830 行的接收者均显示为 J12。剩余一条是 `test/tamper-checker.lua` 第 72 行的 `type-need-check-nil`。即使去掉中间的函数调用，数值循环写入后读取固定下标仍会得到可空类型。

[回调表方法的接收者](../skills/luals-server-dev/references/facts/annotations.md#回调表方法的接收者2026-12-24)覆盖点号、冒号、泛型工厂和跨文件修改。全量测试通过。使用相同宿主和相同输入串行检查 LuaLS 的 540 个文件，两个版本均无诊断，单次耗时分别为 56.58 秒和 53.51 秒。

## 移除签名强转后的自检（2026-12-24）

Insiders 和独立 CLI 开始时各有 153 条警告，包括参数类型 76 条、空值检查 35 条、缺失字段 27 条、返回类型 6 条、异步调用和回调 5 条、赋值类型 3 条、字段注入 1 条。

跨文件读取全局表成员时遗漏了赋值目标上的类声明。例如 `script/cli/project.lua` 中的 `ls.args.NUM_THREADS` 原先只得到 `nil`，修复后在 Insiders 会话中悬浮得到 `integer | nil`。见[共享全局表成员上的类声明](../skills/luals-server-dev/references/facts/classes.md#共享全局表成员上的类声明2026-12-24)。

其余改动包括补齐异步调用链和测试夹具、使用类型守卫区分签名与重载集合、在使用可选字段前校验取值。保留严格配置，未新增强转或诊断抑制。全量测试通过，Insiders 完成 570 份诊断后问题面板清零，独立 CLI 检查 540 个文件，Information 及以上为 0 条。

## LuaLS 自身的严格检查

仅在[服务端工作区配置](../../.luarc.json)启用严格类检查，关闭数字到整数的隐式转换以及联合类型和空值的宽松检查。`strict` 组检查整个工作区，移除 `close-non-object` 的单项豁免。其他项目的默认设置不变。

Insiders 完成 569 份工作区诊断后，警告从 0 条增至 21 条。按诊断代码分为参数 12 条、赋值 8 条、返回值 1 条。按原因分为整数类型 12 条、普通表赋给具名类 9 条。CLI 查询同一会话得到相同的分类计数。

在创建导出表和补全计划时绑定已有类型。版本号、转义字节、排序占位值和容量使用整数，补全解析线程回包类型，闭包没有流分析记录时跳过遍历。Insiders 复查 21 → 0。磁盘冷启动另发现悬浮测试重复查表后得到可空字符串，改为复用已断言的译文，复查 539 个文件无警告。没有调整检查规则或抑制诊断。见[严格检查实测](../skills/luals-server-dev/references/facts/type-check.md#自举项目的严格检查)。

### 单独检查无法推断的类型

`cannot-infer-type` 检查未能推断出类型的参数和局部变量。它单独属于旧分组 `strong`，默认关闭。排查推断覆盖情况时可临时把 `diagnostics.neededFileStatus` 中的 `cannot-infer-type` 设为 `Any`。此次单独开启增加 6,269 条警告，撤回后原有 21 条的位置、代码和消息均不变。

## 表身份与无关写入

ZL1 客户端和云端的 `y3/tools/class.lua` 在第 546、807、818 行把 `M.getConfig` 显示成 `any`。修复后两边各 10 个调用点均显示返回 `Class.Config`，第 818 行接收变量和第 820 行读取也一致。通过别名明确覆盖同一方法时仍读取新值。

两工作区全量诊断从 97 条警告变为 108 条。移除 `game/lobby/bob.lua` 的 3 条未定义字段，新增 14 条。两边各有 `tools/class.lua` 第 91 行和 `tools/serialization.lua` 第 975、1003、1016 行。其余为云端 `util/timer.lua` 第 302 行，客户端 `object/scene_object/ui_prefab.lua` 第 41 行、`develop/helper/attr.lua` 第 121 行、`develop/watcher.lua` 第 117 行、`game/py_event_subscribe.lua` 第 222 行和 `game/lobby/client.lua` 第 261 行。

在 `getConfig` 第 81 行模拟读取缓存。键为 `string` 时，补值前后均得到 `Class.Config`。键为 `string | table` 时，补值前后均得到 `Class.Config | nil`。只把原键存入未重绑的局部变量不能消除 `nil`。

自举窗口重载后有 35 条警告，其中未定义字段 12 条、参数不匹配 8 条、判空 8 条、注入字段 5 条、返回值不匹配和同步调用异步函数各 1 条。待分别核对动态填表、循环写入及调用契约。未修改 ZL1 文件或诊断配置。

## ZL1 表身份修复后的 14 条新增警告

两端共 108 条警告。客户端和云端的 `y3/tools/class.lua` 逐字节相同，两份 `serialization.lua` 也相同。8 条来自这两个共享文件，见[字典键与列缓存对照](../skills/luals-server-dev/references/facts/type-check.md#zl1-类配置字典与列格式缓存2026-12-23)。对照只改临时副本。

确认后同步两端注解。`getConfig` 的表参数采用类工厂的公共基类 `Class.Object`，列缓存的数字槽位保留可空字符串。Insiders 全量复查，客户端 103 → 99，云端 5 → 1。按文件、位置、代码和消息对比，仅移除上述 8 条。CLI 同一会话返回 100 条 Warning 和 7 条 Hint。

云端计时器改为摘下队列后按原顺序直接唤醒。Insiders 同会话全量复扫只消除云端最后一条警告，客户端保持 99 条。模拟引擎下同批排序、取消和重复执行结果一致。回调嵌套推进时不再覆盖外层待执行项，外层退出时虚拟时钟仍会写回原目标时间。

| 位置 | 已核对的行为 |
| --- | --- |
| 云端 `util/timer.lua:302` | 已移除跨调用共享的临时数组，直接使用原队列。 |
| 客户端 `object/scene_object/ui_prefab.lua:41` | 访问器找不到 ID 时返回输入的键。给 `M.comp_id` 声明字符串映射后，Insiders 复查客户端 99 → 98，只消除这一条，云端仍为 0。 |
| 客户端 `develop/helper/attr.lua:121` | 五个字符串均为 `UnitAttrType` 的键。原先只有在副本中声明枚举数组才能消除警告。迭代保留字面量后，原文件中循环变量与回调均得到五项联合，参数警告消失。 |
| 客户端 `develop/watcher.lua:11` | 模块名推断为三个计时器名的联合，新增一条访问私有字段 `all_timers` 的警告。公开的 `pairs()` 会排序并复制到数组，调试计数不需要这些开销。保留原遍历，说明原因并仅抑制该行 `invisible`。全量确认客户端 98 → 97，云端仍为 0。 |
| 客户端 `develop/watcher.lua:118` | `makeReport` 直接返回空表，界面调用的是 `count()`。移除尚未实现的返回值声明后，定义与调用处均显示空表。客户端 97 → 96。 |
| 客户端 `game/py_event_subscribe.lua:222` | 引用创建时还没有 `trg_id`。为保留参数转换与分配 ID 的原顺序，字段标为可选，最后一个引用注销时断言 ID 存在。回收处悬浮为 `integer`。客户端 96 → 95。 |
| 客户端 `game/lobby/client.lua:146、261` | 请求保存到 pending，取消时通过 pending 取出并写入 `cancelled`。仅在 247 个文件的副本中给初始表增加 `cancelled` 的假值，96 → 94，只有这两条消失。 |

### 连接请求的取消标记

保留 ZL1 项目原文，Insiders 两个工作区合计 95 → 93 条警告。仅客户端 `game/lobby/client.lua` 第 146、261 行的 `type-undefined-field` 消失。唯一调用的形参和捕获的请求读取 `cancelled` 均显示 `any`，`done` 仍显示 `false`，取消时的写入显示 `true`。见[外部容器实测](../skills/luals-server-dev/references/facts/type-check.md#存入外部容器的局部表)。

### 回调读取同次请求的上下文

ZL1 客户端和云端的 Insiders 全量诊断合计 87 → 85 条警告。客户端 `game/game.lua:628` 的 `context.__time` 从 `nil` 变为 `any`，不再报告未定义字段。`object/runtime_object/player.lua:808` 的随机池结果通过同样的回调参数传递，不再误报将 `nil` 传给 `py.Dict`。没有新增诊断，也没有修改这两个调用点。见[同次调用的空表实测](../skills/luals-server-dev/references/facts/type-check.md#回调捕获同次调用的空表)。

## 自举项目的表与调用契约

2026-12-23，补齐测试中动态填表的返回类型、编码列表和流图节点的初始结构，修正 22 条测试警告。源码按状态是否存在区分解析请求，分别读取签名的参数和返回槽，明确模块搜索结果类型，并在使用可选的快照列、节点、事件或索引前检查，修正 12 条。定向和全量测试通过。Insiders 重启后完成 569/569 份工作区诊断和 1/1 份独立文件诊断，35 条警告剩 1 条。未修改诊断配置或添加抑制。

[元编程别名入口](../../script/metaprogram/runtime.lua)调用的 `M.run` 在其他协程占有入口时可能等待。试给 `M.alias` 加 `@async` 后，原来的 `await-in-sync` 消失，编辑器回调、VM 别名求值和测试新增 5 条。已撤回试验标注，保留原有等待行为。通用别名展开也会经过此入口，异步契约的范围待定。

后续沿求值调用链补齐异步签名，保留回调注册和内部类型名展示的同步签名。动态字段排序提前计算复杂键的显示文本，文档符号链接在 Lua 循环内解析。自举窗口原有 35 条警告全部消除，未改动诊断配置或增加抑制。15 个定向套件和全量测试通过。挂起、恢复和回调边界的反例见[求值台账](../skills/luals-server-dev/references/facts/eval-context.md#自定义别名挂起与同步回调边界2026-12-23)。

## ZL1 跨文件替换模块方法

单测替换 `y3.player.with_local` 后，原先三处接收 `get_by_id` 返回值的变量都显示为 `any`。修复后均为 `Player`。投射物的两处 `data.owner` 均收窄为 `Unit | Player`。实测还发现工厂调用初始化的字段漏绑 `Config.Log`，补齐后日志配置字段可读。Insiders 两个工作区全量诊断从 99 条警告降到 97 条，仅移除投射物第 191 和 214 行的两条误报。

## 暂存物品 ID 后的传参检查

ZL1 的 `object/editable_object/item.lua` 第 69 行将可空的物品 ID 用零兜底后存入局部变量。改前的 `py.ItemID | 0` 在第 70 行传参时报错。改后两处悬浮均为 `py.ItemID`。Insiders 两个工作区从 101 条警告降到 100 条，仅移除这一条，未改业务代码。

## 字符串派生类的兜底值

ZL1 两个工作区的警告从 102 条降到 101 条。仅移除 `object/editable_object/destructible.lua` 第 376 行空字符串兜底的返回值警告，方法悬浮仍为 `py.RoleResKey`。对照 `object/editable_object/item.lua` 第 70 行，普通局部变量仍保留 `py.ItemID | 0` 并报告传参不匹配。

## ZL1 的事件回调形参

`game/py_event_subscribe.lua` 两处 `on_event` 在赋值前的补全中已有字段签名，赋值右侧匿名函数的四个参数却都显示 `any`。按字段声明补足未标注参数后，两处悬浮都显示前两个参数为 `table` 和 `string`。Insiders 中 ZL1 两个工作区的 102 条警告逐条不变，LuaLS 自身无信息及以上诊断。

## 整数派生类的兜底值

ZL1 客户端和云端在 Insiders 中的警告从 149 条降到 131 条，没有新增。消失的 18 条均为返回值不匹配，其中 17 处用零兜底，另有 `object/editable_object/item.lua` 第 505 行用负一兜底。整数派生类仍不能直接代替只包含若干具体值的枚举，`object/editable_object/ability.lua` 第 396、402、643、650 行的警告均保留。

## ZL1 的 Python 容器

客户端手写声明给 `py.Tuple` 和 `py.Dict` 增加 `userdata` 基础类型，保留生成文件中 `py.Dict` 对 `py.DynamicTypeMeta` 的继承。普通相容性检查接受宽泛 `userdata` 后，`helper.lua` 第 209、211、212、214 行的警告全部消失，三个转换调用仍保留具名参数签名。

Insiders 两个工作区的警告从 147 条变为 167 条。移除上述 4 条后新增 24 条，均涉及 Python 字典与 Lua 表边界。其中 17 条来自回调上下文参数，包括 `game/steam.lua` 的 12 条、`object/runtime_object/player.lua` 的 4 条及 `game/game.lua` 第 636 行。这些调用用普通表为引擎回调传递上下文，接口声明要求 `py.Dict`。本轮对照时尚未修改接口声明或业务调用。

项目已停用接口生成器，直接维护客户端 `y3/meta/gameapi6.lua`。24 个服务器请求的回调参数 `context` 改为 `py.Table`。其中 19 个有本地调用，均传入 Lua 表，两个调用已有参数诊断抑制。其余 5 个按同组接口声明处理。Insiders 的警告从 167 条降至 150 条，仅移除上述 17 条。创建房间、请求时间和随机池回调的调用处悬浮均显示 `context: py.Table`。

## 同文件内的类工厂成员

ZL1 客户端的 `Helper` 在导出时已有类名。同文件内，`helper.lua` 第 97、209、212、214 行读取的方法均显示为 `any`，尽管定义跳转可以找到目标。将稳定工厂绑定的类身份恢复提前到局部读点后，这些调用都能看到签名。第 209、212、214 行新增参数不匹配，与第 211 行已有的警告同属宽泛 `userdata` 传给具名 Python 容器。

保留原工程，在 Insiders 两个工作区内对照，警告从 54 条增至 147 条，新增 40 条参数不匹配、30 条返回类型不匹配、18 条判空、3 条未定义字段、1 条赋值不匹配和 1 条缺少返回值。用 247 份 Lua 文件和两份配置串行复核，原样副本也是 147 条。仅把模拟工厂变为局部变量后有 150 条，两组有 143 条位置、代码和消息一致。新增 93 条中的 89 条在后一组也存在。对照只验证复现条件，未逐条认定为项目错误。

## 闭包内直接赋值后读取计时器

[模块导入修复](#模块导入对照2026-12-23)后，计时器工厂的返回值已经非空，但闭包内的读点只保留了多路径写入来源，遗漏了唯一直接赋值。恢复该来源后，ZL1 客户端 `explorer-cloud.lua` 第 72、73 行均显示 `ClientTimer`，第 77 行的独立闭包入口仍为 `ClientTimer | nil`。Insiders 两个工作区的警告由 57 条降至 55 条，仅移除上述第 73 行和 `explorer.lua` 第 232 行的判空警告。

## 模块导入对照（2026-12-23）

ZL1 客户端的 68 个直接赋值导入中，48 个显示为 `any`。Insiders 与独立 CLI 副本结果一致。每组对照从原始文件开始，重开独立会话，等全量诊断完成后查询。仅变更测试文件中的模拟类工厂写入，44 个显式声明的类恢复，14 个直接建表的模块始终正常。计时器的循环方法恢复签名后，赋值点为非空计时器，下一行仍有判空警告，需要独立排查。

其余四个模块中，三个没有顶层返回。另一个返回匿名表，顶层空值标记与嵌套编码表均有条件写入。只固定顶层标记或只用空表替换嵌套表，结果仍为 `any`。同时将顶层和嵌套的条件赋值改为无条件写入后，编码和解码函数都可见。详见[模块返回类与条件字段](../skills/luals-server-dev/references/facts/view.md#模块返回类与条件字段2026-12-23)。

修复后保留原测试和全局模拟，在 Insiders 原工作区复核同一批导入。44 个显式类和 JSON 表恢复，仍为 `any` 的 3 个模块没有顶层返回。两个工作区的警告由 54 条增至 57 条，新增的是单位键、单位 ID 和随机池回调字典的参数类型不匹配。计时器循环方法已能显示具体签名，闭包写入后的判空警告仍在，需另行核对。

## 控制台补全列表删除元素（2026-12-23）

ZL1 客户端 `console.lua` 末尾按动态下标删除候选，原先会撤销整张表的追加推断。调整后 `completes` 在声明、排序、循环和返回处均为 `string[]`，排序回调参数由 `any` 恢复为 `string`。Insiders 完成两端 259 和 53 项诊断，客户端警告从 58 减至 56，只有第 195、197 行的参数警告消失，云端仍为零。见[追加数组中的元素删除](../skills/luals-server-dev/references/facts/view.md#追加数组中的元素删除2026-12-23)。

## 现有表和类的字段相容性（2026-12-23）

ZL1 两端 Insiders 初始有 68 条警告。云端施法上下文声明为 `shape` 后消除一条。切换到新的默认规则后，两端分别完成 259 和 53 项诊断，客户端另有四条传给 `py.Dict` 的警告消失，剩余 63 条全在客户端。未新增诊断。见[字段相容性实测](../skills/luals-server-dev/references/facts/type-check.md#普通表与类的赋值相容性2026-12-23)。

## 固定标签与类名判断（2026-12-23）

ZL1 两端类库改用 `Is` 声明后，Insiders 共完成 259 和 53 份诊断。云端去掉已有的手动转换，单位方法不再可空，警告总数从 69 降至 68。另一条上下文类型警告随注解移除上移一行。见[双向收窄实测](../skills/luals-server-dev/references/facts/narrowing.md#标签和类名共用判断签名2026-12-23)。

## V3 后置省略号（2026-12-23）

V3 3.19.4 在最后一个返回类型后接受省略号，求值时将该类型用于后续位置。兼容前，整数加变长字符串的第三个返回值被推成 `nil`，悬浮只显示两个固定位置。恢复后第三项为字符串，误写布尔值时定位到该值。见[变长返回回归](../skills/luals-server-dev/references/facts/returns.md#旧式变长返回值2026-12-23)。

## ZL1 内联函数返回值（2026-12-23）

同一份项目源码在 Insiders 全量诊断完成后，警告由 127 条降至 122 条，客户端 118 条、云端 4 条。两端 RPC 的处理函数表都保留两个类型实参。客户端排序迭代器的第二个循环变量分别恢复为 `number` 和 `Cloud.Unit.Data`，消除三条实参误报。前后按文件、位置、诊断代码和消息比对，没有新增项。见[多返回值回归](../skills/luals-server-dev/references/facts/returns.md#内联函数的多返回值2026-12-23)。

## ZL1 客户端消息类型守卫（2026-12-23）

客户端原声明将消息数据限定为 `py.Table`。复制到局部变量后，即使守卫只允许字符串继续执行，读点仍错误地保留了类类型。[独立回归](../skills/luals-server-dev/references/facts/narrowing.md#局部副本与互斥类型守卫2026-12-23)验证互斥分支应得到 `never`。项目作者将字段改为 `any` 后，更新服务器前的 Insiders 已在 `rpc.lua` 第 374、379 行分别显示 `any` 和 `string`，项目警告由 128 降至 127。此变化归因于项目声明修正。

## ZL1 云端玩家序列（2026-12-23）

云端 `meta.lua` 用 `PlayerGuids` 表达宿主提供的可按整数读取的 `userdata`。Lua 5.4 下，Insiders 在 `player.lua` 第 77 行显示 `role_id` 为 `integer`。客户端 123 条警告、云端 5 条，和 CLI 逐条一致。相对上一轮只移除云端第 76 行的参数不匹配，没有修改循环和诊断配置。

## ZL1 云端事件注册重载（2026-12-23）

同一元数据文件中的 10 个 `RegisterEvent` 声明原先只取末尾的通用签名。`_roomloaded` 的 `player_guids` 在回调形参和内层循环中都从 `string` 修正为 `userdata`，与宿主实测一致。跳转仍有 10 个位置。客户端 123 条警告、云端 6 条。云端 `player.lua` 第 76 行仍报告参数不匹配，原因是标准库 `ipairs` 的形参限制为表。

## ZL1 局部表和方法接收者（2026-12-23）

重新同步 utility 的 V4 改动并移除客户端子目录旧配置后，客户端 156 条警告，云端 10 条。本轮只改服务器。Insiders 两个根完成诊断后分别是 123 和 6 条，按文件、行列和诊断码与本地 CLI 一致。移除大厅协议 22 条、Inspector 11 条、空间查询 3 条和基类事件转发 1 条，无新增。

调用方的协议表和只读代理形参都能展示四个字段。空间查询的输出参数只声明了任意元素数组，读取结果为 `any`。详见[实参台账](../skills/luals-server-dev/references/facts/type-check.md#局部表作为调用实参2026-12-23)和[接收者台账](../skills/luals-server-dev/references/facts/classes.md#实例读取及继承重载的接收者2026-12-23)。

## ZL1 双根工作区复测（2026-12-23）

Insiders 中，较快的工作区曾只加载 14 份标准库声明中的前 7 份。修复后使用本仓库宿主通过 stdio 分别按正反顺序加载两个根。两次都索引了 259 和 67 个文件，共发布 312 份文档诊断。共用的 14 份标准库声明只计一次。云端没有标准库未定义警告，仍有两条参数类型警告。

单独扫描客户端也曾在参数诊断中栈溢出。循环内对捕获变量的写入依赖同一读点，修复后全局诊断可以完成。详见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md#循环写入依赖同一读点2026-12-23)。

在 Insiders 的 ZL1 窗口重启 LuaLS 后，两个根的加载日志都包含 14 份标准库。客户端诊断完成 259/259，云端完成 53/53。问题面板尚有客户端 50 条、云端 2 条，未定义字段仅涉及项目中的 `msgtype` 和 `event_subtype`。未改项目源码或设置。

## 只读形参的实现检查（2026-12-22）

沿已有绑定检查写入，复用只读字段的赋值警告。定向用例发现函数类型中的只读变参缺少直接的参数注解来源，改为按实现位置读取签名属性。方法接收者、局部别名、写入位置和重新绑定均有对照，见[类型检查台账](../skills/luals-server-dev/references/facts/type-check.md)。

## utility 递归调用后的字段读取（2026-12-22）

Insiders 的 utility 完成 87/87 份文档诊断，信息及以上从 2 条降为 0 条。未修改 utility 源码。直接递归和经闭包转发后，两处 `n` 的悬浮均从 `nil` 变为 `any`。这只说明可能有写入，没有推断递归的实际结果。已用六个运行时的标准库模板对照常用只读参数与精确写入，见[类型检查台账](../skills/luals-server-dev/references/facts/type-check.md)。

## 泛型索引表的工具声明（2026-12-22）

泛型表的实参数量检查改读可见声明。裸表继续独立求值。对照了基础表的类扩展、关闭运行时库、迭代器的键值反推和跨文件修改索引值类型。标准库中的迭代器签名需要能看见同层工具库，单独在工作区夹具内提供别名会漏掉两条参数不匹配诊断。详见[注解事实台账](../skills/luals-server-dev/references/facts/annotations.md)。

## utility 返回表预览及递归副作用（2026-12-22）

共享表测试的返回点和调用方现在都能看到动态键写入。Insiders 的 utility 工作区仍有两条 `type-undefined-field`，都在 `test/trecursive.lua`。第 19 行在递归调用后检查表字段，第 27 行通过 `recursive.resolve` 返回的变参闭包间接调用后检查同名字段。函数只在深度为正时写入第二个形参的 `n`，两处调用方悬浮均得到 `nil`。本轮只核对这两条，未改诊断规则或测试项目。

## utility 共享表测试（2026-12-22）

`test/shared-table.lua` 的深嵌套表测试在深度为零时返回数字，其余路径返回表。改前传入深度 5 仍得到 `1 | table`。按实参筛选后，Insiders 中第 462、490 行的局部变量都显示为表，函数本身仍显示联合。utility 全部 87 个文件完成诊断，警告从 4 条降至 2 条，剩余两条均在 `test/trecursive.lua`。本轮没有改动 utility。

## utility 序列化测试（2026-12-22）

Insiders 的 utility 工作区共 87 个文件。仅将解码回调形参声明为非空时，别名未按成员求差，仍有 12 条警告。修复别名差集后余 6 条，回调不再含空值。补上真值断言对类型守卫的传递后余 4 条，均在其他测试文件中。原序列化测试的 8 条全部撤回，未增添抑制。

## 元编程诊断读取实参（2026-12-22）

实测固定前缀与未知长度的末尾展开、分支缺值和显式空值。实参数量及分支枚举符合预期。英文界面仍显示中文的 `argCount` 说明，改为悬浮和补全共用当前语言的译文。

## 联合中的类名模板（2026-12-22）

按 utility 早期类工厂签名复现。加入表参数后，已知类名原先只得到 `any`，成员无法跳转。声明参数与函数类型现均保留模板，已知类名得到 `Sample`，工厂的联合返回为 `Sample | function`。utility 当前使用 `Class.Resolve`，未改动其实现。

## 语句块关键字恢复（2026-12-22）

循环误用 `then` 时，原解析器提前结束循环，带局部变量的最小用例产生四条解析错误。恢复块体后只报一条 `syntax-expected-do`。已注册的 66 项语法诊断中，原有 36 项缺少具体提示，现均有中英文消息。

## utility 沙盒环境（2026-12-22）

Insiders 完成 utility 的 87 个文件诊断后，Information 及以上由 16 条降到 12 条。仅移除 `test/sandbox.lua` 第 8 至 11 行的四条 `RESULTS` 误报。悬浮为 `any`，补全可查看 `print`、`math` 和 `math.abs` 的类型与说明。未修改 utility。

## utility 模块回调（2026-12-22）

`without-check-nil.lua` 的闭包允许外部提供 `watch`。原先模块内部的读取被判为 `nil`，外部通过透明别名读取拼错的字段又漏报。分别修正读取值和诊断对别名的处理后，utility 面板中 Information 及以上从 17 条降为 16 条，仅移除了第 104 行的警告。见[模块闭包读取外部回调](../skills/luals-server-dev/references/facts/classes.md#模块闭包读取外部回调2026-12-22)。

## 单方法推测与可选索引（2026-12-22）

放宽为单个方法后，在 Insiders 的 server 会话中只调用 `getClassDeclarations` 就能补全 `getCurrentSnapshot` 并看到文档。全局诊断发现 `test/feature/diagnostic/parallel.lua` 第 113 行新增一条判空警告。形参 `reader` 已推测为 `VM~`，可选索引合流时却补回了确定的空值。保留短路路径的原始空值后警告消失。另补了悬浮对照，验证数组和空值各自的推测标记。见[从方法调用推测用户类](../skills/luals-server-dev/references/facts/type-check.md#从方法调用推测用户类2026-12-22)。

## 用户类的方法提示（2026-12-22）

在 Insiders 的 server 会话中，通过 CLI 模拟未注解形参调用 `getClassDeclarations`。只调用这一个方法时没有 `getCurrentSnapshot` 补全。增加 `getAliasDeclarations` 后，补全显示 `getCurrentSnapshot` 的参数、可空返回值和中文说明。见[从方法调用推测用户类](../skills/luals-server-dev/references/facts/type-check.md#从方法调用推测用户类2026-12-22)。

## 推测接收者与转换结果（2026-12-22）

在 Insiders 的 utility 会话复现了 `test/aes.lua` 第 8 行的 `type-param-mismatch`。第一次接入后警告消失，但形参仍显示 `any`。多处调用包含字段读取和字面量时，共同实参求值没有结论。允许继续查看已索引的方法名后，重新加载 87 个文件，验证了回调参数、方法签名和补全。原测试文件未修改。见[推测类型与可空检查](../skills/luals-server-dev/references/facts/type-check.md#推测类型与可空检查2026-12-22)。

## utility 类型名悬浮（2026-12-22）

验收中有一次同时重启两个 Insiders 窗口并运行全量测试，utility 会话查询超时，最后一条日志为创建第三个快照线程的请求通道。LuaLS 自举索引停在 526/527。全量测试完成后分开重启两个窗口恢复，旧进程退出。此前同一批改动的两次重启能正常完成，尚未确定触发条件。

在 utility 的 `class.lua` 中验证类声明、工厂默认父类和参数注解，三者都显示 Class.Object 的字段。工具说明和元编程缩进调整后，Insiders 的 utility 面板保留 26 条原有 Warning，LuaLS 自举面板没有 Information 及以上诊断。见[类型声明与引用的悬浮](../skills/luals-server-dev/references/facts/classes.md#类型声明与引用的悬浮2026-12-22)。

## utility 类工厂默认父类（2026-12-22）

`class.lua` 只调整注解。Insiders 完成 utility 的 87/87 份诊断后，26 条 Warning 逐条不变。LuaLS 自举工作区完成 556/556 份诊断，Information 及以上为 0。目录测试前后均为 74 个项目文件、36 条诊断，仅一条原有 Hint 的字节位置随注解移动。见[类工厂的默认父类](../skills/luals-server-dev/references/facts/classes.md#类工厂的默认父类2026-12-22)。

## utility 局部包装函数（2026-12-22）

未修改 utility。Insiders 中 `doctor.lua` 的 `compare`、`ignoreMainThread`、`toString` 和 `enableCache` 已采用外层显式签名。工作区 87/87 份诊断完成，27 条 Warning 未变化。宽泛的表参数仍没有声明 `root` 的元素类型。见[局部包装后的匿名函数签名](../skills/luals-server-dev/references/facts/annotations.md#局部包装后的匿名函数签名2026-12-22)。

## utility 局部数组推断（2026-12-22）

未改动 utility。Insiders 完成 87/87 份诊断，Warning 从 31 条降到 27 条。撤回的四条是 `test/cltable.lua` 第 55 至 58 行对键值元组的判空提示。独立扫描加载 74 个项目文件，诊断从 41 条降到 37 条，工作区诊断墙钟 4.667 秒，诊断后 GC 的 Lua 堆 76.47 MiB。见[追加数组的声明与读点](../skills/luals-server-dev/references/facts/view.md#追加数组的声明与读点2026-12-22)。

## utility 固定字段断言（2026-12-22）

未改动 utility。Insiders 完成 87/87 份诊断，Warning 从 34 条降到 31 条。撤回的三条均为 `doctor.lua` 中断言后的 `type-need-check-nil`。第 512 行实参仍显示可空，后续三个读点均为非空表。两次独立扫描各加载 74 个项目文件，诊断均为 41 条，工作区诊断墙钟分别为 4.859 秒和 4.576 秒，诊断后 GC 的 Lua 堆分别为 76.40 MiB 和 76.41 MiB。见[一级固定字段的真值断言](../skills/luals-server-dev/references/facts/narrowing.md#一级固定字段的真值断言2026-12-22)。

## utility 保存调用结果后的收窄（2026-12-22）

未改动 utility。Insiders 完成 87/87 份诊断，Warning 从 35 条降到 34 条，唯一消失的是 `doctor.lua` 第 171 行的 `type-need-check-nil`。第 169、170 行的[双向悬浮](../skills/luals-server-dev/references/facts/view.md#保存调用结果后的双向悬浮2026-12-22)与[实参收窄](../skills/luals-server-dev/references/facts/narrowing.md#保存调用结果后的字面量比较2026-12-22)一致。两次独立快照各加载 74 个项目文件，诊断均为 44 条，诊断墙钟分别为 4.479 秒和 4.449 秒，诊断后 GC 的 Lua 堆均为 76.41 MiB。

## utility 条件赋值与悬浮（2026-12-22）

未改动 utility。Insiders 完成 87/87 份诊断，Warning 从 36 条降到 35 条，唯一消失的是 `doctor.lua` 第 79 行的参数警告。独立快照两次加载 74 个项目文件，工作区诊断墙钟分别为 4.422 秒和 4.450 秒，诊断后 GC 的 Lua 堆均为 76.38 MiB。快照的 35 条 Warning 和 10 条 Hint 与编辑器按文件和诊断代码核对一致。编辑器另外 4 条 Hint 只在打开文件时检查，分别为 `big-number-y3.lua` 的两条 `type-assumed-initialized` 和 `class.lua` 的 `unreachable-code`、`unused-vararg`。见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md#单次条件赋值的关联收窄2026-12-22)和[悬浮台账](../skills/luals-server-dev/references/facts/view.md#赋值目标与间接收窄说明2026-12-22)。

## 标准库版本检查（2026-12-22）

Insiders 的 utility 工作区完成 87/87 份诊断，问题面板从 37 条降到 36 条。`doctor.lua` 保留了调试库的兼容回退，原先针对 `debug.getfenv` 的未定义字段警告消失。其余五条诊断随该文件行号前移，内容未变。本轮未修改 utility。LuaLS 工作区完成 551/551 份诊断，问题面板为零。回归见[版本检查台账](../skills/luals-server-dev/references/facts/annotations.md#标准库兼容写法2026-12-22)。

## 类的运行时类型与标准库（2026-12-22）

Insiders 的 utility 工作区完成 87/87 份诊断，问题面板从 40 条降到 37 条。减少的是 `big-number-y3.lua` 第 135 行和 `fs-utility.lua` 第 536、540 行。大数源码不变，路径类的元数据补充原生基础类型。逐行核对见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md#类在运行时类型守卫中的归属2026-12-22)，构造和运行时核对见[类型检查台账](../skills/luals-server-dev/references/facts/type-check.md#表类构造与原生对象2026-12-22)。

## utility 宽泛表与类型守卫复核（2026-12-22）

以用户修正 `M.new` 参数后的工作树对比 `90f1dc29c` 与本轮脚本。CLI 检查 74 个文件，Insiders 完成 87/87 份诊断，两边均从 43 条降到 40 条。减少的三项都是宽泛表传给 Class.Base 的参数警告，位于 `class.lua` 第 853、885 行及 `test/class.lua` 第 830 行。未修改 utility。见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md#显式输入与类型守卫冲突2026-12-22)和[类型检查台账](../skills/luals-server-dev/references/facts/type-check.md#宽泛表与普通类2026-12-22)。

## utility 分步构造复核（2026-12-22）

使用同一宿主对比 `af6673b6c` 和本轮脚本。三轮串行 CLI 检查各 74 个文件，耗时中位数分别为 8.305 秒和 8.207 秒。Insiders 工作区完成 87/87 份诊断。两边均从 45 条降到 44 条，只少了 `class.lua` 第 358 行登记到 `Class.Base` 的赋值警告。本轮未改 utility。错误字段和重复登记的反例见[类型检查台账](../skills/luals-server-dev/references/facts/type-check.md#局部表首次赋给具体类2026-12-22)。

## utility 捕获变量判空复核（2026-12-22）

以当时的 utility 工作树重新取基线。CLI 检查 74 个文件，Insiders 会话诊断 87 个文件，两边均从 54 条降到 51 条。逐项比较，只有 `class.lua` 第 155、156 行的判空和第 158 行的参数类型警告消失。本轮未改 utility。循环后的动态键无法完整展开，悬浮已保留表类型。反例与实测位置见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md#捕获变量在普通调用后的非空性2026-12-22)。

## utility 警告复核（2026-12-21）

暂停 V4 迁移，撤回测试中补写的批量注解。用户回退 `hex.lua` 后的 Insiders 面板有 59 条诊断。复核后磁盘 74 个文件和 Insiders 会话 87 个文件均为 45 条 Warning，按相对路径、行、列、代码与重数一致。LuaLS 自身面板为零。utility 的 Lua 5.5 测试在副本运行，序列化采样分支和非法格式也单独通过。

另用 utility 提交 `0038479` 的原版作对照，改前有 883 条，其中 `test/bench-spatial.lua` 占 671 条。该文件保持原文，现为零。`hex.lua` 只在匹配失败时报告格式错误，未补全编解码功能。相关回归见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md#隐式接收者返回数组与非空断言)和[返回值台账](../skills/luals-server-dev/references/facts/returns.md#未完成推断中的固定返回位置)。

### utility 待逐项讨论的警告

以下是剩余读点和需要核对的行为，尚未判定哪些应改项目。

| 文件 | 行号 | 条数 | 待核对 |
| --- | --- | ---: | --- |
| `class.lua` | 156、157、159、179、227、332、334、339、340 | 9 | 压缩键映射在闭包中延迟构造，重置时清空 |
| `class.lua` | 361 | 1 | 工厂建出的普通表写入 `Class.Base` 注册表 |
| `class.lua` | 420、425 | 2 | 类名和直接传入类表两条路径合并后的配置 |
| `doctor.lua` | 15、80、172、514、521、535 | 6 | 跨版本调试接口、还原元表及注册表根节点 |
| `proxy.lua` | 67、83、99 | 3 | 代理和原表之间的映射 |
| `recursive.lua`、`remote-table.lua` | 58、23 | 2 | 栈顶和已注册接口的存在性 |
| `without-check-nil.lua` | 104 | 1 | 外部可选的 `watch` 回调 |
| `test/aes.lua`、`test/big-number-y3.lua` | 8、286 | 2 | 十六进制转换的可空结果、刻意用非法指数测试拒绝路径 |
| `test/class.lua` | 830 | 1 | getter 的实际接收者与 `Class.Base` |
| `test/cltable.lua` | 55–58 | 4 | 长度断言后读取动态填充的数组 |
| `test/sandbox.lua` | 8–11 | 4 | 沙盒内脚本写入的 `RESULTS` |
| `test/serialization.lua` | 389、391、454、455、476 | 8 | 类型比较断言和自定义解码回调的实参 |
| `test/trecursive.lua` | 19、27 | 2 | 递归调用经参数写入字段 |

## 联合方法调用后的路径转换

utility 的 `fs-utility.lua` 第 28、58 行在转换路径后仍报 `type-param-mismatch`。分支内已经正确排除了字符串，普通调用无法求出两个同名方法的返回值。改为逐成员求值后，[合流读点](../skills/luals-server-dev/references/facts/narrowing.md#联合方法调用后的分支合流)保留字符串。Insiders 与 CLI 的 Information 及以上诊断均由 57 条降到 55 条，磁盘检查只移除了这两条。

## 泛型别名与开放类型排除

`utility` 的 `big-number-y3.lua` 第 902、905 行在排除表后，曾将未注解的操作数展开成含 `nil` 的七类值。修复后两处悬浮均为 `any`，Insiders 面板这两行没有警告。工作区前后均为 57 条 Information 及以上诊断，旧 CLI 结果没有包含这两行。另以标准库与自定义重载测试正反分支和显式可空参数。Insiders 在生成的 `string.lua` 第 142 行补全模式实参，返回 `find`、`iterate`、`match` 和 `replace`。

新增 `doc-type-argument-mismatch`，覆盖声明默认值、跨文件约束更新和同名别名。ZL1、DM44 客户端及 utility 的 Insiders 会话均未发现这条新警告。

## 生成标准库的悬浮与返回组合

utility 里从 `big-number-y3.lua` 第 247 行跳转到生成的 `string.lua` 第 268 行，原先悬浮为空。改为只在标准库文件取不到悬浮配置时使用所属工作区的设置，声明处可以看到签名和说明。试过把标准库整目录挂载到配置里，额外出现 `basic.lua` 第 258 行和 `io.lua` 第 115、116 行的三条注解诊断，故未保留。最终面板与 CLI 均为 57 条，和上轮逐条一致。

调用处按整组显示 `...[string, string, string, string] | nil`。这一展示取代下节的四行可空类型，读点收窄和函数体检查不变。

## 终止分支与返回值展开

utility 的 `big-number-y3.lua` 第 247 行匹配四个捕获值。Insiders 悬浮按位置列出四个 `string | nil`，第 251、252、257 行分别读取 `fracPart`、`intPart`、`expPart` 时均为 `string`。未修改工程。对照同一批 86 个文件，Information 及以上诊断从 59 条变为 57 条，只移除第 251 和 257 行的 `type-need-check-nil`。重载、签名变更及反向条件见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md#终止守卫与多返回值)。固定元组和变长尾项见[返回值台账](../skills/luals-server-dev/references/facts/returns.md#返回元组展开与重复元素)。

## 工厂返回值和固定数字下标

[结构检查的正反例](../skills/luals-server-dev/references/facts/type-check.md#工厂返回的普通表与固定数字键)覆盖普通表与 `shape` 的返回宽限、数字下标及反向元组比较。未新增配置。三个项目未改源码或配置。按 Information 以上（含本级）的文件、行列、代码和重数比较，Insiders 面板与同一会话 CLI 一致。

- utility 从 62 条降为 59 条。`big-number-y3.lua` 第 150 行、`path-recoder.lua` 第 34 行和 `remote-table.lua` 第 129 行的返回值警告消失。
- ZL1 从 36 条降为 35 条。`bob.lua` 第 1095 行可以按返回注解交付队伍信息。
- DM44 客户端使用 `7d21dc647` 与本轮源码分别从磁盘检查相同的 1,166 个文件，343 条降为 341 条，仅减少登录响应和 `Vec3` 两处普通表返回警告。更早的 345 条快照跨过了原型修复，不能用作本轮基线。

## 原型与实例共用类型身份

复查[原型、实例和表形式的后备字段](../skills/luals-server-dev/references/facts/classes.md#同类原型与实例的类型检查)。原型构造的两种写法都能取得实例身份。传输层在类字段推断变完整后只显示了标准输入实现，已把外部注入的 socket 和按字节读写的适配器补到声明中。

按 Insiders 同一会话对照 CLI 与问题面板，Information 以上（含本级）的文件、行、列、代码和重数一致。utility 回退业务改写后的 62 条仍在，只有 `big-number-y3.lua` 第 150 行的实际类型从 `[number, integer] & {}` 简化为 `[number, integer]`。该元表没有 `__index`。ZL1 两个工作区的 36 条未变，云端 `game.lua` 第 48 行向 `CustomEvent` 传入 `Game` 仍有警告，需另查继承声明和事件重载。

## 直接传入回调表的前置局部变量

utility 的构造函数已在唯一赋值处标注参数与返回值。恢复联合声明后，两个闭包读点错误地保留了初始空值。将表构造式的直接字段值关联到对应实参，沿用已有的提前执行检查和提示。详见[收窄台账](../skills/luals-server-dev/references/facts/narrowing.md#表构造式中的前置回调)。

## 三个项目的 V4 迁移复查

按编辑器工作区的实际设置，用同一后台会话的 `diagnostic` 对照 Insiders 问题面板。按文件、行、列、代码及重数核对 Information 以上（含本级）。utility 从 899 条降至 0，ZL1 双工作区从 165 条降至 36，DM44 客户端从 673 条降至 345，剩余均为警告。数字包含项目配置、注解、源码与服务端修复的共同影响，不能作为引擎误报率。两个客户端共 29 对警告的相对位置、代码与消息相同。

局部类的调用初值未知时，按声明补齐中间字段的导航，重新赋值后不再使用。导入的原型与同名实例不相容时，在消息中区分二者。回调返回未知调用时保留可变长度，避免多余槽位被误判为空。给项目包装的全局加载器套用透明返回声明会让已知字段退化为 `any`，未保留该试改。剩余问题见[任务清单](./v4-tasks.md)。

## 未打开文件的默认警告

2026-12-21，编辑器的全局诊断会跳过仅对打开文件启用的类型规则，`check` 则对全部源码启用这些规则。将默认启用的 11 条仅限打开文件的警告改为检查整个工作区。统一 Lua 版本后，ZL1 的面板与命令行逐项一致。详见[诊断台账](../skills/luals-server-dev/references/facts/binding-diagnostics.md#未打开文件的默认警告2026-12-21)。

## 压缩快照与查询后的常驻内存

2026-12-20，完整诊断交付时的内存无法说明长期编辑的开销。增加空闲后首个补全、修改和复原、持续浏览以及全局名引用查询期间穿插补全的对照。保留有限数量的可重建绑定图，避免空闲后集中重建。诊断线程在批次内回收临时图和未受保护的文件视图。见[内存与 CPU 对照](./v4-memory-20261220.md)与[求值台账](../skills/luals-server-dev/references/facts/eval-context.md)。

## 工作区首诊和后续失效共用并行检查

2026-12-20，局部读点位于方法、分支或匿名回调时也能沿语句范围检查绑定，无须保存额外索引。DM44 三轮中位数，修改和撤销的工作区报告从约 20 秒降到约半秒。遮蔽返回值的同名声明仍使调用方报错，撤销时清除。见[函数体内的局部读取](./v4-parallel-diagnostics-20261219.md#函数体内的局部读取)。

2026-12-19，单测冷启动会漏掉首诊被打断、正常首诊后的全量重算和短回放结束后的签名预计算。增加编辑中断、完成后加错再撤销、全程补全和压缩列重传的对照。已知字段先按键查询，避免为其他来源同步建图。小范围修改先核实模块引用，别名冲突只重新筛选原有诊断候选。见[实验记录](./v4-parallel-diagnostics-20261219.md)与[绑定诊断台账](../skills/luals-server-dev/references/facts/binding-diagnostics.md)。

2026-12-19，已有字段写入的文件只增加一个局部读点也会重查整个工作区。单次编辑先根据两版行范围、实际语句与绑定排除外部影响，并保留原来观察到的依赖。万文件同一次加错与撤销均在一秒内返回。见[实验记录](./v4-parallel-diagnostics-20261219.md#局部编辑与诊断修订)与[绑定诊断台账](../skills/luals-server-dev/references/facts/binding-diagnostics.md)。

2026-12-19，连续输入恢复原文仍会重建快照，关闭文件的定时器也会打断同一代首诊。复用仍有效的原文快照后，按文档版本补查过期报告。逐字输入引出的另一处长尾来自未完成的中间代，丢弃了 141 份仍有效的模块冲突候选。改为等新清单完成后再对照上次交付的结果。见[回放与反例](./v4-parallel-diagnostics-20261219.md#恢复原文与定时检查)。

2026-12-20，关闭自动工作区诊断后，冷启动只查一个使用模块的文件也可能在主线程为全库建图。大工程改为解析时共享只读列、需要时临时收集模块引用。未使用模块的文件不触发此批次。见[单文件回放](./v4-parallel-diagnostics-20261219.md#关闭自动工作区诊断)。

## 连续写入后的只读循环

2026-12-18，比较 `7889cc679` 与[共享写入序列](../skills/luals-server-dev/references/facts/narrowing.md)的实现。对一张局部表的同一字段连续赋值 4000 次。每轮分别在新进程中测试改前与改后，取三轮中位数。发布快照后先执行一次完整 GC，仅计量 `getGraph`。内存为相对建图前的 Lua 堆增量，分别在返回时和再次完整 GC 后记录，不能据此推算进程峰值。

| 末尾代码 | 建图毫秒 | 返回时 MiB | GC 后 MiB |
| --- | --- | --- | --- |
| 直接返回字段 | 31.47 → 31.40 | 7.62 → 7.62 | 2.23 → 2.23 |
| 空循环 | 1339.07 → 31.26 | 502.02 → 7.63 | 2.23 → 2.23 |
| 循环内读取字段 | 5508.50 → 32.04 | 505.66 → 7.63 | 4.93 → 2.23 |

改后一万次写入接只读循环单次建图 77.88 毫秒，返回时增量 20.17 MiB，GC 后增量 6.22 MiB。改前的另一组合成测试在重复建图时观察到约 2 GiB 进程工作集，两者的内存统计口径不同。

## 类型标签与方法判断复核

2026-12-19，使用本仓 LSP 对照[三种类型标签声明](../skills/luals-server-dev/references/facts/narrowing.md#三种类型标签声明与方法判断2026-12-19)。已有语法可以表达类与返回标签、标签参数与布尔结果的对应关系。查表和方法判断尚未据此收窄实参，另记录了空值标签和只声明真值重载的反例。本轮仅核对行为，未改标准库或 VM。

## VM 重写

- 2026-12-18 [泛型接收者](../skills/luals-server-dev/references/facts/annotations.md)按调用绑定。原表缺键时只回退到继承的方法，保留本类写入顺序。[V3 回放](v4-v3-delta.md#泛型接收者复测)中 9 个样例恢复原预期。

- 2026-12-18 [泛型实参数量检查](../skills/luals-server-dev/references/facts/annotations.md)命中 V3 泛型运算符对照中的两个错误注解。修正链表的类型参数和快速迭代器签名后，项目按文件、按诊断代码统计与基线一致。

- 2026-12-18 [类内运算符简写](../skills/luals-server-dev/references/facts/annotations.md)复用接收者的类型实参。[V3 运算符复测](v4-v3-delta.md#泛型运算符复测)确认可空调用判空后恢复推断，普通注解的实参数量错误仍缺少明确诊断。

- 2026-12-18 [迭代器的状态表](../skills/luals-server-dev/references/facts/annotations.md)按形参推断键和元素。函数内循环保留控制表达式的作用域，避免读到已经删除的字段。[五个 V3 悬浮样例](v4-v3-delta.md#未注解表的迭代推断)复测通过。

- 2026-12-18 [LuaJIT 类型标签收窄](../skills/luals-server-dev/references/facts/narrowing.md)复用字面量返回重载。反向匹配改用子类型关系，修正虚数同时匹配数字标签的问题。

- 2026-12-18 [枚举声明名与元组签名](../skills/luals-server-dev/references/facts/view.md)复测通过。旧式单实参表注解所在的元组仅在签名提示中保留原文，未增加调用推断规则。

- 2026-12-18 [回调、方法重写和重载实现](../skills/luals-server-dev/references/facts/annotations.md)补齐缺失的形参类型。参数诊断在同一次调用内保留前序实参匹配的候选，避免不同实参各自匹配不同的重载。

- 2026-12-18 [LuaJIT 扩展常量](../skills/luals-server-dev/references/facts/binding-diagnostics.md)已覆盖同名重声明、捕获后写入和常量函数写入。标准 Lua 只读局部变量的遮蔽规则保持不变。

- 2026-12-18 [实参末尾的空返回](../skills/luals-server-dev/references/facts/returns.md)与记录分号修复后，重放 618 条 V3 历史类型用例。两个读点的类型变化均符合原断言，其余 616 条与 V4 首轮结果一致。

- 2026-12-18 [复合赋值及重复方法](../skills/luals-server-dev/references/facts/binding-diagnostics.md)和[记录字段分隔](../skills/luals-server-dev/references/facts/annotations.md)已对照 V3 差异复测。含故意错误的 46 份样例由 30 条降到 25 条，保留未抑制的重复定义。

- 2026-12-17 [原生只读表与按定义归属求值](../skills/luals-server-dev/references/facts/eval-context.md#原生只读表与按定义归属求值2026-12-17)完成独立宿主与双向求值实验。核对循环后修复、跨 VM 字段检查和 26 轮完整诊断。

- 2026-12-17 [跨 VM 求值缓存与来源顺序](../skills/luals-server-dev/references/facts/eval-context.md#跨-vm-求值缓存与来源顺序2026-12-17)核对双 VM 首诊中的重复求值。只读索引对照暴露了多来源遍历次序的影响，固定次序后复核完整诊断。未修改正式服务。

- 2026-12-17 [正式 LSP 并行首诊](../skills/luals-server-dev/references/facts/eval-context.md#正式-lsp-的并行首诊2026-12-17)接入共享快照和绑定列、工作区内双 VM 分工、辅助线程回收、补全来源索引及诊断安全点。修复内置库版本提示差异。两轮完整报告一致，峰值上升、空闲工作集下降。

- 2026-12-17 [同一工作区的调度与撤销](../skills/luals-server-dev/references/facts/eval-context.md#同一工作区的调度与撤销2026-12-17)比较 bee.thread 和 ltask 的全量诊断、前台等待与停止旧计算。额外核对首诊辅助线程退出后的工作集和补全。
- 2026-12-17 [单个请求内的并行求值](../skills/luals-server-dev/references/facts/eval-context.md#单个请求内的并行求值2026-12-17)核对补全按来源分片和单文件诊断按规则分片。来源索引可避免恢复大量无关文件。双 VM 分摊诊断缩短墙钟，进程 CPU 和峰值工作集增加。
- 2026-12-17 [C 层共享快照和写入列表](../skills/luals-server-dev/references/facts/eval-context.md#c-层共享快照和写入列表2026-12-17)核对进程峰值、退出后的工作集及补全延迟。仅映射字节会增加工作集，后台独占映射并在退出后释放可以降低峰值。
- 2026-12-17 [文件粒度的语义缓存](../skills/luals-server-dev/references/facts/eval-context.md#文件粒度的语义缓存2026-12-17)对照一文件一服务、八个服务与直接读同一份不可变输入。记录首次读取、连续命中和淘汰后补全，双 VM 三轮峰值工作集中位数降低 18.8%。
- 2026-12-17 [同一工作区的 ltask 分片求值](../skills/luals-server-dev/references/facts/eval-context.md#同一工作区的-ltask-分片求值2026-12-17)对照按节点查询、批量查询和分片内求值。独立前台缩短补全排队，后台分片会重复读取跨文件依赖。记录 53 组实验和单独的峰值工作集，未改动正式服务。
- 2026-12-17 [并行建图正式接入](../skills/luals-server-dev/references/facts/eval-context.md#并行建图正式接入2026-12-17)复用解析线程准备文件内绑定和流图，主线程仍负责语义求值与最终诊断。修复首诊重复调度，验证取消、重载和前台查询。DM44 同线程数回放的首诊墙钟缩短 7.3%，进程总 CPU 增加 11.1%。
- 2026-12-17 [单工作区并行建图的 CPU 复测](../skills/luals-server-dev/references/facts/eval-context.md#单工作区并行建图的-cpu-复测2026-12-17)分开测量墙钟、主线程与进程 CPU。含解压的建图等待缩短 2.30 秒，主线程少用 4.06 秒，全部线程合计多用 1.05 秒。八次完整诊断的结果一致，未修改正式服务。
- 2026-12-17 [同一 Scope 的流图和跨线程压缩列](../skills/luals-server-dev/references/facts/eval-context.md#同一-scope-的流图和跨线程压缩列2026-12-17)在独立实验里把 1,146 份项目文件的流分析交给解析线程。六轮诊断内容一致，移交压缩列减少通用消息体积，但各并行组峰值和回收后工作集均高于按需建图组。
- 2026-12-17 [分批释放与按列恢复验收](./v4-dm44-cold-graphs.md#正式接入验收)在同一安装目录复测，DM44 空闲工作集下降 33.7%，主线程堆下降 45.4%。诊断内容一致，重复请求复用全部报告。未调整诊断失效范围。
- 2026-12-17 [DM44 绑定图压缩与增量诊断评估](./v4-dm44-cold-graphs.md)测得相同的空闲主线程堆下，压缩和回收时机可使进程工作集相差 93.56 MiB。另按实际诊断入口计数，复现了只改一处普通注释而重算 1,159 份报告的情况。
- 2026-12-17 [DM44 大型 meta 与符号索引实验](./v4-dm44-meta-cache.md)发现只复用语法和声明没有缩短首次完整诊断。延后符号搜索时，释放 12 个大型 meta 的语法列使空闲主线程堆减少 8.36 MiB。单独对照了工作区符号搜索本身保留的内存。
- 2026-12-17 [快照整数列与大型声明文件](../skills/luals-server-dev/references/facts/eval-context.md#快照整数列与大型声明文件2026-12-17)对照 8,000 个纯类型声明和附带空方法的样本。净堆分别下降 25.5% 和 23.2%。普通消费者修改复用声明文件诊断，同名类型合并会刷新。固定 DM44 客户端空闲工作集下降 28.58 MiB，六轮诊断指纹一致。
- 2026-12-17 [字段写入计划与紧凑覆盖集合](../skills/luals-server-dev/references/facts/eval-context.md#字段写入计划与紧凑覆盖集合2026-12-17)在固定的 DM44 客户端副本上交错运行三组。首次完整诊断墙钟中位数下降 23.6%，峰值工作集下降 14.1%，空闲 GC 后主线程堆减少 38.16 MiB，六轮诊断指纹一致。另对照了整份快照与分列序列化的体积和耗时。
- 2026-12-17 [Lua 5.5 宿主加速](../skills/luals-server-dev/references/facts/eval-context.md#lua-55-宿主加速2026-12-17)在 Windows x64 上用 DM44 客户端交错运行普通版、默认加速版和 PGO 版各三轮。默认版首次完整诊断墙钟中位数降低 23.9%，峰值工作集降低 11.9%，空闲回收后主线程堆基本不变。九轮诊断指纹一致。
- 2026-12-17 [客户端耗时复测](../skills/luals-server-dev/references/facts/eval-context.md#停止其他性能实验后的耗时复测)在其他性能实验停止后交替运行四组。启动至完整诊断的墙钟中位数减少 5.1%，进程 CPU 中位数减少 4.4%。一组新版稍慢，四组的主线程协程最长未让出时间均下降。
- 2026-12-17 [分支字段写入与客户端内存](../skills/luals-server-dev/references/facts/eval-context.md#分支字段写入与客户端内存2026-12-17)记录 DM44 客户端六轮 LSP 对照。各轮诊断指纹一致。宿主证明分支写入顺序后，主线程堆中位数下降约 44%，峰值工作集中位数下降约 38%。
- 2026-12-17 [LSP 空闲回收](../skills/luals-server-dev/references/facts/eval-context.md#lsp-空闲回收2026-12-17)覆盖单工作区和双工作区共六轮。每轮仅回收一次，完整诊断与修改前一致，重复拉取全部复用。DM44 主线程堆回落至约 530 MiB，工作集只下降约 1 MiB。
- 2026-12-17 [顺序字段写入与双工作区内存](../skills/luals-server-dev/references/facts/eval-context.md#顺序字段写入与双工作区内存2026-12-17)记录单一前驱链的共享写入和增量复用。完整诊断结果逐条一致，同加载顺序下进程峰值工作集下降约 82%。
- 2026-12-17 [配置与性能复核](./v4-config-usage.md#性能与内存复核)覆盖命名权限、联合比较和动态下标预算。固定样本各组的 CLI 诊断逐条一致，当前仓库 450 个文件零诊断。

- 2026-12-16 [标准库和第三方版本](../skills/luals-server-dev/references/facts/annotations.md#标准库与第三方库版本2026-12-16)接入当前诊断。共享文件复测区分了仅打开时启用的字段诊断和跨文件方法定义遗漏。真实标准库的 [六版回归](./v4-stdlib-2026-12-16.md#正式接入与补测)覆盖版本可见性、返回值与参数选择。

- 2026-12-16 [字面量重载与参数检查](../skills/luals-server-dev/references/facts/returns.md#字面量重载与参数检查2026-12-16)统一参数错误恢复。CLI 自检发现五处变参计数误报，修正正式模板和裸变参数量检查后两轮均只剩原有 116 条 Hint。当前仓库含 Hint 的串行自检，修改前后各两轮，平均墙钟 19.76、19.32 秒，平均进程 CPU 20.66、20.26 秒，峰值工作集分别约 288 至 289、272 至 275 MiB。样本不足以归因性能变化。

- 2026-12-16 [联调与并行化评估](./v4-trial-2026-12-16.md)记录配置与诊断迁移、类型包、保护调用和工作区隔离。复查[实例字段](../skills/luals-server-dev/references/facts/classes.md#实例字段的行尾注解复核2026-12-16)时，确认键未求出时的类型预览应与语义缓存隔离。

- 2026-12-16 [移除尾部空返回提示](../skills/luals-server-dev/references/facts/returns.md#尾部空返回与旧诊断-id2026-12-16)，保留旧配置。旧抑制注解初版静默接受，随后改为在名称处提示该诊断已移除。必需返回值缺失时继续报告 `missing-return-value`，不再同时提示删除语句。

- 2026-12-16 [类工厂候选与首次补全](../skills/luals-server-dev/references/facts/eval-context.md#类工厂候选与首次补全耗时2026-12-16)减少了普通函数引发的跨文件流分析，复用了字段写入和文件诊断的节点索引。两轮 stdio 首次补全从 883、955 毫秒降至 124、132 毫秒。整仓 CLI 自检平均墙钟从 22.63 秒降至 20.56 秒，含 Hint 的 115 条诊断逐字节一致。

- 2026-12-16 [共享全局表写入收集](../skills/luals-server-dev/references/facts/eval-context.md#共享全局表的写入收集耗时2026-12-16)先检查可见写入冲突，再计算需要的成员。整仓 CLI 自检两次平均墙钟由约 34.5 秒降至 19.6 秒。首轮仍有约 735 毫秒的未让出区间。

- 2026-12-16 [未使用的函数与变参的淡化范围](../skills/luals-server-dev/references/facts/binding-diagnostics.md#未使用的函数与变参的淡化范围2026-12-16)已通过单文件 LSP 推送验证。未使用的局部函数整段淡化，未使用的变参只淡化声明。

- 2026-12-16 [共享全局表查询修复](../skills/luals-server-dev/references/facts/eval-context.md#共享全局表的未完成字段影响其他成员2026-12-16)恢复了跨文件函数签名、返回值和实参检查。补齐方法来源及局部类导出后，针对新暴露的 26 条诊断核对了工厂返回类型、进度表、协程回调、计时钩子和测试夹具。复查 432 个文件，默认 Warning 及以上为零。

- 2026-12-16 [共享全局表的未完成字段影响其他成员](../skills/luals-server-dev/references/facts/eval-context.md#共享全局表的未完成字段影响其他成员2026-12-16)。跨文件追加搜索路径会让 `package.searchpath` 回退到候选签名，返回值退化为 `any`，错误实参漏报。普通全局表也复现。本轮只排查，未改求值或显示行为。

- 2026-12-16 [CLI 检查](../skills/luals-server-dev/references/facts/binding-diagnostics.md#cli-检查的文件状态和等级2026-12-16)恢复了按最终诊断等级筛选、JSON 输出和退出码。首轮自检扫描 431 个项目文件，默认 Warning 及以上为零，含启动和加载的墙钟约 18.1 秒。CLI 包含仅限打开文件的规则，不能据此替代 VS Code 问题面板核对。

- 2026-12-16 [被忽略的标准库模板影响共享环境](../skills/luals-server-dev/references/facts/eval-context.md#打开被忽略的标准库模板会污染项目全局绑定2026-12-16)。VS Code 关闭模板后 52 条警告全部消失。独立 LSP 会话以同样的源码和配置复现 0 → 52 → 0，打开时每条警告均与面板吻合。

- 2026-12-15 [本轮试用记录](./v4-trial-2026-12-15.md)记录元编程块诊断、额外键、增量检查和诊断推送修复。启动期间连续编辑曾导致首轮检查只发布 2 个 URI。恢复未完任务后，另一次试用发现连续空诊断没有更新客户端版本。现有推送和拉取回归分别核对版本、刷新及异常撤回。

- 2026-12-15 [冷启动请求对照](./v4-tasks.md#冷启动时的前台请求)定位到全局名查询为无关字符串调用构建流图。提前[筛选签名写入候选](../skills/luals-server-dev/references/facts/classes.md#跨文件签名写入的候选筛选2026-12-15)后，VS Code 重启完成索引后对 `main.lua` 的首次全文提示从请求解码到响应编码用时 175 ms，返回 14 条提示。进度达到 446/446，发布 446 个不同 URI，只有 100 条 Hint，面板无其他级别诊断。独立快照逐文件核对诊断一致。全量 Lua、事实台账、两组 stdio 和 21 份主规格严格校验通过。

- 2026-12-15 元编程性能统计改为协程运行时间。受控时钟复现了嵌套恢复时父协程多计 10 ms 的问题。修复后父协程运行 5 ms、wall 15 ms。慢执行诊断按单次运行时间判断，修正普通回调的诊断终点落在块头导致的倒置范围。回归证据见[绑定诊断台账](../skills/luals-server-dev/references/facts/binding-diagnostics.md#元编程慢执行诊断2026-12-15)。Windows x64 全量 Lua、两组 stdio 和事实台账测试通过，21 份主规格校验通过。独立扫描 408 个项目文件、21 个标准库文件和 16 个配置库文件，语法错误为 0，诊断耗时 16.348 秒，GC 后 Lua 堆 149.00 MiB。VS Code 冷启动后发布 445 个 URI，面板与独立扫描均仅有 100 条 Hint。

- 2026-12-15 元编程首轮集成。独立自举扫描 400 个项目文件、21 个标准库文件和 16 个配置库文件。加载墙钟 1.489 秒，工作区诊断 15.498 秒，诊断后 GC 的 Lua 堆 127.44 MiB。语法错误、标准库及配置库诊断均为 0。项目 97 条均为 Hint。VS Code 中 V4 冷启动的诊断进度从 00:49:45.081 至 00:50:19.410，计 34.329 秒。发布 437 个不同 URI，与独立扫描的结果等级和数量一致。全量 Lua、stdio 补全和恢复套件通过。
- 同日观察到跨文件调用查询首次构建流分析图时的长时间片。将绑定诊断的分段准备逻辑用于跨文件扫描。两次独立冷启动中，`different-requires` 让出点记录的最长间隔分别为 537 和 130 毫秒。后一次 `unreachable-code` 仍有 241 毫秒未让出。日志记录的是两次让出之间的耗时，无法直接推断单个函数的耗时。

- 2026-12-14 源码节点支持读取原始片段、按解码字节定位字符串子范围，并为间接传参保留调用处范围。Custom Alias 回调、UTF-8 与 UTF-16 诊断坐标及全量测试通过。

- 2026-12-14 恢复 V3 对连续语法错误的范围过滤。半写括号表达式的语法快报从两条降至一条，完整诊断与快报一致，AST 仍保留两条错误。语义诊断的去重规则保持不变。

- 2026-12-13 不正常返回统一为 `@return never`。V3 按特殊名称识别 `error` 和 `os.exit`，本版改用标准库声明。V4 服务重新加载后，397 个 URI 完成诊断发布，76 条 Hint，0 Error、0 Warning、0 Information。独立自举扫描同为 76 条 Hint，工作区诊断 10.772 秒，诊断后 GC 的 Lua 堆为 116.49 MiB。

- 2026-12-13 新增 inject-field 和 duplicate-set-field，放宽稳定闭包的判空继承，并为交互查询补充候选声明与部分返回值。项目配置对 type-check 和 duplicate 组启用全文件检查。358 项目文件、20 标准库、16 配置库，加载 1.346 秒，工作区诊断 10.823 秒，诊断后 GC 的 Lua 堆为 114.71 MiB。自举扫描和 VS Code 最新发布均为 76 条 Hint，0 Error、0 Warning、0 Information。

- 2026-12-12 v4 自举导航修复。308 项目、20 标准库、16 配置库，test-project 诊断 22.012 秒。实机 Insiders 启用开发模式与 verb 日志，打开 3 个文档，冷启动期间无悬浮或定义请求。两次 344 个 URI 首末发布间隔分别为 48.222 秒、46.572 秒。面板为 0 Error、0 Warning、0 Information、70 Hint。和切换时记录的 29.667 秒相比偏慢，原因尚未隔离。导航按写入补全的结果不得作为共享表的完整读点值进入诊断缓存。

- 2026-12-12 类绑定导出。新增 missing-fields 检查后，调整三个作用域模块的类注解归属，并让工作区文件夹判空和遍历使用同一局部值。308 项目文件、20 标准库、16 配置库。test-project 诊断墙钟 21.907 秒，GC 后 152.03 MiB。0 Error、0 Warning、0 Information、70 Hint，逐条核对文件、码、级别和消息与上一轮一致。v3 全局扫描后面板为 0。

- 2026-12-12 自举前审查：修复跨文件弃用标记串用，复用单轮块和全局声明，按 URI 去重诊断目标。307 项目文件、20 标准库、16 配置库，扫描诊断墙钟 25.962 秒，GC 后 151.23 MiB。0 Error、0 Warning、0 Information、70 Hint。相比上轮，弃用检查合并重复局部声明后少一条 Hint。

- 2026-12-12：优化前 v4 实机 337 个 URI 首末发布间隔 139.089 秒，test-project 诊断 124.323 秒。参考 v3 复用模块候选，按快照索引类字段，按完整声明列表识别合并类的递归比较。最终两次串行冷启动扫描同一 v4 项目（301 项目、20 标准库、16 配置库），诊断墙钟 27.517 / 28.420 秒，GC 后 Lua 堆均为 150.67 MiB。两次均为 0 Error、0 Warning、0 Information、71 Hint，逐条核对文件、码、级别、消息及对应源码位置一致。全量测试和事实引用校验通过。优化后 v4 实机耗时待新进程验证。

- 2026-12-12：v4 自项目扫描对齐根目录的 uriSet 和可见路径失效后，301 个项目文件的基线为 120 Warning、71 Hint。修正反引号泛型约束、实现签名参数、显式接收者和变参位置、字段声明与分支合流，并校正项目代码和注解。最终 test-project 为 0 Error、0 Warning、0 Information、71 Hint，Hint 文件、码和消息不变。标准库 20 个文件、配置库 16 个文件均无报告。诊断墙钟 124.323 秒，GC 后 Lua 堆 150.02 MiB。全量测试通过。MCP 连接的 v3 窗口全局诊断完成后面板为 0。v4 实机新进程的日志仅见 54 个 URI 发布，不能据此确认实机已全扫。

- 2026-12-12：Task 独立化；旧代诊断及子任务取消；六类绑定错误接入；同范围不同码并存；协商 UTF-8 改按字节转换。全量测试和问题面板复查通过，目标 110 条 Hint 的文件、码和位置与改前一致。耗时、堆及验收边界见[交接](workspace-diagnostic-handoff.md)。

- 2026-12-12：按「v3 误报用准确注解或等价写法规避，v4 漏报补检查并修目标」继续分诊。目标 v3 面板 **65 Warning → 0**；最终重启后同一 URI 完成 449 个文件的工作区诊断，耗时 11.217 秒、无取消，随后面板无 Information 及以上报告。v4 对同一目标复扫 438 个文件，仍为 **0 Error、0 Warning、0 Information、110 Hint**，诊断墙钟 9.512 秒，语法和标准库报告为 0；两者不是同口径覆盖。
  - **v4 漏报**：`return-type-mismatch` 原先只检查函数体直接语句，分支、循环及嵌套块内的返回被遗漏。复用返回数量诊断的 `return-visitor`，不进入内层函数；新回归改前预期两条、实际零条，修后精确位置通过。联合返回包装的直接返回仍能报告。未据此声称所有跨模块漏报已消除。
  - **目标真实缺陷**：拼写建议失败时保留加入词典动作、不遍历空结果；FFI 元文件缺返回、缺 `cdef` 或返回空引用列表时正常退出；运行时文档导出用工作区 URI 定位构建脚本，不依赖 CLI 的 `DOC`。全局名字索引只接收字符串，与局部名字索引约定一致，避免数字键与字符串键混淆以及布尔键进入字符串处理；普通表字面量查询补入布尔键。键身份回归改前得到 `boolean|string`、预期 `boolean`，改后数字、字符串和布尔下标用例通过；不把这项修复描述为实现了非字符串全局赋值的完整追踪。
  - **声明与等价改写**：补网络动态回调、AST 分阶段构造和注释节点契约；更正键名返回范围、FFI 成功分支与测试位置捕获的类型。名字节点读取其实际字符串槽；缓存读改用已守卫的局部引用，未加入诊断禁用或不准确的非空断言。
  - 扩大返回检查后，目标 `doctor` 与本仓 `doctor` 的泛型助手补 `nil/false` 返回重载；本仓 GC 绑定和目录迭代器补真实可空/变体返回，类重声明复用已检查的缓存引用。目标 `lazytable` 的动态键守卫用局部变量等价规避，未声称补齐通用动态键收窄。
  - 本仓全量测试（含事实台账）通过，自扫 297 个项目文件只有 **68 Hint**，标准库与配置库均为零；当前工作区问题面板也为零。目标 `basic`、`parser_test`、`type_inference`、`definition`、`references`、`hover`、`completion`、`diagnostics`、`rename`、`code_action`、`plugins.test`、`cli.test` 均通过，新增失败路径和键身份回归。目标所有既有和本轮改动仍未暂存、未提交。

- 2026-12-12：字面量返回重载细化宽值后，仍需遵守同一读点先前的真假事实；不覆盖生效的语句式 cast。目标 **226 → 225**，同一源码逐条对账只移除 `script/plugins/ffi/c-parser/ctypes.lua` 的 `name_src.declarator` 接收者判空，无新增。诊断回归、VM 及全量测试通过；本仓复扫只有 68 条 Hint，VS Code 问题面板无 Information 及以上项目。
- 2026-12-12：更正目标 LuaDoc 词法缓冲区的元素类型，**294 → 262**，移除 33 条判空，露出 `nextToken` 第二槽可能为整数的返回签名错误。更正第二槽、迭代编译缓存、局部 tracer 与 CodeLens 的契约后 **262 → 253**，只移除 9 条。继续核实全局 tracer、非空源节点克隆、栈内下标、文件完整 AST 与悬浮返回契约；同步补全调用端的文件状态类型后，目标最终 **224 条**（含上项引擎修复）：**114 Warning、110 Hint**，0 语法错误。Warning 为 73 条 `need-check-nil`、23 条 `implicit-return`、15 条 `param-type-mismatch` 和 3 条 `undefined-field`，不是已确认误报数。目标改动仅 LuaDoc，未暂存、未提交。
  - **目标仍可到达的未初始化路径（未改逻辑）**：`script/parser/luadoc.lua` 的词法缓冲区在进入匹配前已初始化，但 AST 插件仍可绕过 `pushWarning`、`NextComment` 的初始化。普通 JSON 的 `json._encode_map` 在首次编码前已导出；直接调用其中的字符串处理函数会写尚未初始化的 `statusBuilder`，不能用普通 `json.encode` 的调用顺序为整个导出表排除判空。
- 2026-12-12：模块初始化调用对可变表内容只保留已证明的表类型，索引结果未知。相同目标源码逐条对账 **224 → 221**，只移除 `script/files.lua:464、498` 和 `script/workspace/workspace.lua:311` 的三条实参误报，无新增；剩余 **111 Warning、110 Hint**。`script/files.lua:286` 的 `setRawText` 未确认调用者总传入已登记的 URI；传入非空文本和未知 URI 会解引用 `nil`，不能用初始化证明该映射的键一定存在。
- 2026-12-12：补齐目标 `glob.patternMatcher` 的原生匹配器字段；为 `lua51.environment` 声明导出前已初始化的 `package`，该名称必须写成 LuaCats 字面键，裸名会被解析成可见性修饰符。VM 对经字段读取到的同一原始表继续使用显式类字段，未提前采信后续写入。对账 **221 → 220 → 219**，分别移除 `script/glob/matcher.lua` 的 `matcher` 和 `tools/lua51.lua` 的 `package`，无新增；剩余 **109 Warning、110 Hint**，目标只改 LuaDoc。
  - **目标真实错误传播问题（未改逻辑）**：`script/plugins/ffi/c-parser/cpp.lua:702、824` 都丢弃递归 `parse_file` 的返回值。上层成功找到头文件、但它包含的下层头文件不存在时，递归调用在 700 行返回 `nil, err`，上层仍可到达 735 或 857 行返回成功。`cdriver` 只检查顶层结果，无法收到原始错误。仍报告的 `parse_file` 未定义是前向解析问题，不能用「必定返回上下文」的注解同时掩盖两件事。
  - **尚未解决的引擎误报**：`tools/lua51.lua` 的 `dofile` 在 `loadfile` 返回空值时调用稳定的 `error` 别名。生成标准库签名已标 `@noreturn`，但跨快照的正常出口复核尚不参与随后读点的收窄。将 `files.stateTrace` 与两个工作区 `folders` 的原有类型移到模块类上，复扫未减少报告，已撤回，不能代替初始化证明。
- 2026-12-12：更正目标诊断调度器和 FFI 引用查询的返回契约，**219 → 217**，只移除两条 `implicit-return`。为直接函数字面量实参绑定紧贴的独立 `@return` 后，补全、遍历、路径替换、文档查询和配置回调可声明真实的可选结果。两组回调逐条对账 **217 → 199**，只移除 18 条 `implicit-return`，没有新增。语法错误和标准库报告均为 0；剩余 **89 Warning、110 Hint**（73 条 `need-check-nil`、12 条 `param-type-mismatch`、3 条 `implicit-return`、1 条 `undefined-field`）。全量测试通过，本仓自扫的 68 条均为 Hint，VS Code 问题面板复查无 Information 及以上项目。59 个目标文件除 LuaDoc 和排版外的 token 与目标 HEAD 一致，目标索引为空。
  - **剩余三条返回告警（未改逻辑）**：`script/fs-utility.lua:319` 的 `fsRemove` 在 `fs.remove` 抛错后仍登记删除；同文件的 `fsSave` 在写入虚拟目录后落尾。`script/plugins/ffi/c-parser/ctypes.lua:150` 的 `add_to_fields` 在 `convert_fields` 不接收该结构而 `convert_value` 成功时丢弃转换结果并落尾；`get_fields` 将其当作失败，且收不到错误消息。它们不是允许缺省的可选查询。
- 2026-12-12：目标解析器只在成功解析函数类型时生成 `doc.overload`，精确声明 `parser.object.overload` 后 **199 → 198**，只移除返回诊断实现对 `doc.overload.returns` 的实参报告。VM 为只声明一次的顶层局部复用闭包创建点的覆盖证明，**198 → 194**，只移除 `script/plugins/ffi/c-parser/ctypes.lua:153、278（两处）、389` 的四条判空误报。全量测试通过，本仓自扫的 68 条均为 Hint，问题面板无 Information 及以上项目。目标还有 **84 Warning、110 Hint**（69 条 `need-check-nil`、11 条 `param-type-mismatch`、3 条 `implicit-return`、1 条 `undefined-field`），0 语法错误与标准库报告。
- 2026-12-12：目标声明了 FFI 模块的 `parse_file` 字段和真实的可空上下文返回，**194 → 193**，最后一条 `undefined-field` 消失。正常读取已绑定字段与失败后忽略 `nil, err` 是两件事；未改错误传播。读点复用跨快照终止签名后 **193 → 191**，只移除 `script/cli/doc/init.lua:137` 的 `data` 和 `tools/lua51.lua:180` 的 `f` 判空误报。目标剩余 **81 Warning、110 Hint**（67 条 `need-check-nil`、11 条 `param-type-mismatch`、3 条 `implicit-return`），语法错误、标准库诊断和未定义字段报告均为 0。
- 2026-12-12：模块前向字段证明按方法引用传播最早观察位置，只有能排除提前调用时才使用已证实的初始化调用写入。目标 **191 → 190**，只移除 `script/workspace/workspace.lua:62` 的 `m.folders` 实参误报；动态分派、调用链和提前传出反例仍报告。全量通过，本仓自扫的 68 条均为 Hint。目标剩 **80 Warning、110 Hint**。
- 2026-12-12：把重载比较对注解形参初值的限制传递到归一化之后创建的闭包，其他赋值仍参与合并。同一目标源码 **190 → 188**，只移除 `script/utility.lua:696、697` 的回调判空误报。目标剩 **78 Warning、110 Hint**；全量通过，本仓自扫只有 68 条 Hint，问题面板无 Information 及以上。
- 2026-12-12：补准目标解析测试的标注位置列表、Lua 5.1 表路径遍历和泛型推导的数组节点契约。按 LuaDoc 引入的位移归一后 **188 → 183**，只移除四条判空和一条实参告警。VM 为内容可变的初始化字段保留显式契约后 **183 → 182**，只移除 `script/files.lua:883` 的 `stateTrace` 实参误报；可空契约仍报告。目标剩 **72 Warning、110 Hint**（61 条 `need-check-nil`、8 条 `param-type-mismatch`、3 条 `implicit-return`），语法错误和标准库报告均为 0。更改仅 LuaDoc，目标未暂存、未提交。
  - **目标真实入口边界（未改逻辑）**：`script/log.lua:99` 的公开 `raw` 可跳过 `pushLog` 对 `m.path` 的检查。初始化前直接传入达到级别阈值的日志，`init_log_file` 会把 `nil` 路径传给 `ioOpen`；正常启动顺序不证明该公开入口安全。
- 2026-12-12：限定配置注册表的键为已登记名称，补一次性定时器、文件监听、分派包装器和作用域原型读点的局部契约。按注解位移归一后 **182 → 181 → 179 → 173**，分别移除一、二、六条，无新增。作用域的语句式字段 cast 会打断同字段的初始化写入证明并暴露三处误报，已改为只作用于该表达式的 `@as`。目标剩 **63 Warning、110 Hint**（55 条 `need-check-nil`、5 条 `param-type-mismatch`、3 条 `implicit-return`），语法错误和标准库报告均为 0。目标 66 个改动文件的 Lua 执行 token 与 `a58fc7b01` 一致，目标未暂存、未提交。
  - **目标真实参数校验问题（未改逻辑）**：`main.lua:7` 把缺省的参数值变成 `true`。裸 `--visualize` 通过 `script/cli/init.lua:31` 的真值检查，随后 `script/cli/visualize.lua:97` 把布尔值传给 `io.open`，并不会到达文件打开失败的正常分支。
  - **尚待分诊**：`ctypes.calculate` 会把一元加减节点按二元节点读取，但 `get_type` 的三个调用方在当前声明路径只传入 `get_name` 收集的字符串修饰符，数组长度另存于 `idxs`。仅凭求值器内的判空报告不能认定该路径可从 C 声明触发。
- 2026-12-12：补准目标 FFI 比较器在非对称守卫后的局部契约。注册器只拿已存在的类型记录与新类型记录比较，形参列表是等长的密集列表；递归比较的类型数组都没有 `.type`，不会在第二个参数非空时把第一个参数传成空值。按注解位移归一后 **173 → 169**，只移除 `script/plugins/ffi/c-parser/ctypes.lua` 比较器的四条判空，无新增。剩 **59 Warning、110 Hint**（51 条 `need-check-nil`、5 条 `param-type-mismatch`、3 条 `implicit-return`），语法错误和标准库报告为 0。目标未暂存、未提交。
  - **目标 FFI 比较错误（已复现，未改逻辑）**：通过 `cdriver.process_context` 解析同名的 `extern int` 和 `extern double` 声明，比较器没有比较类型数组的元素，把冲突声明当成一致，最终保留后声明的 `double`。
  - **目标初始化缺陷（已复现，未改逻辑）**：首次编码前调用 `json._encode_map` 的字符串或非空数组处理器，分别在 `script/json.lua:126、173` 触碰未初始化的状态；正常 `json.encode` 可用。首次解析 LuaDoc 前用 `astHelper.addDoc` 添加缺类名的注解或合法的字符串类型注解，分别在 `script/parser/luadoc.lua:1061、991` 调用未初始化的 `pushWarning` 和 `NextComment`。路径未配置时直接调用 `log.raw`，在 `script/log.lua:44` 把空路径传给 `ioOpen`。
  - **目标关闭队列缺陷（已复现，未改逻辑）**：一个等待关闭的协程在 `__close` 中通过 `await.call` 和 `await.stop` 追加 15 项。队列先追加、再清除旧槽，第一槽变空但长度仍为 16；下次 `await.step` 在 `script/await.lua:235` 把空槽传给 `coroutine.close`。不能把队列声明成无空洞数组来消除该报告。
- 2026-12-12：更正 FFI 的字段声明、表达式操作数和指针修饰符契约，**169 → 167**。C 语法给 `add_to_fields` 的成员是普通字段表或匿名联合表；数组长度在 `idxs`，与 `get_type` 收到的字符串修饰符分开。实测普通字段、匿名联合、指针和数组都照常注册。日志首次打开成功后，局部标注同路径的追加打开，**167 → 166**；初始化前从 `raw` 触发的失败仍报告。
- 2026-12-12：可被闭包重绑的局部在显式 cast 后、可能重绑的调用前使用转换值，不把转换传播过调用。目标 JSON 的状态仍声明可空；逐条对账 **166 → 163**，只移除内部分派后和两个公开处理器后续的三条判空，无新增。直接调用首次未初始化的处理器仍失败，正常编码数组和对象成功。目标剩 **53 Warning、110 Hint**（47 条 `need-check-nil`、4 条 `param-type-mismatch`、2 条 `implicit-return`）；标准库与语法错误为 0。本仓全量测试和自扫通过，自扫 68 条 Hint。目标未暂存、未提交。
  - **目标运行缺陷补证（未改逻辑）**：虚拟文件复制已写入、删除已移除文件，但 `fileCopy` 的新增清单和 `fileRemove` 的删除清单都因下层未返回成功而漏记。可视化入口在参数为布尔值时确实把它传给 `io.open`；报告中的 `nil` 不是该启动场景的实际参数。
- 2026-12-12：按授权修复目标运行逻辑。LuaDoc 插件使用当前文件的错误列表和独立注释游标；JSON 每次编码持有自己的缓冲区和循环检测表；协程关闭时分离当前批次与回调新排入的队列；日志只对已配置路径打开文件；文件工具按实际结果登记复制与删除；可视化 CLI 验证文件路径并关闭输入句柄。目标复扫 **163 → 110**，剩余全为 Hint，按诊断码计数与改前一致；438 个项目文件，无语法错误、标准库诊断、Error、Warning 或 Information。未禁用诊断，目标未暂存、未提交。
  - 目标 `basic`、`plugins.test`、`parser_test` 和 `cli.test` 套件通过。另实测裸 `--visualize` 输出用法错误并返回 1，带路径返回 0 并生成 DOT；原生删除失败不登记、删除成功只登记一次；日志重配保留旧内容，JSON 美化可回读。本仓 VS Code 问题面板没有 Information 及以上报告。

- 2026-12-12：为单一返回的函数字面量绑定显式签名。目标 hover 导出的函数明确允许无说明；新启用的契约检查也暴露链表构造器的返回类型误报，在 `reset()` 已写入实例字段的返回点补正。逐条对账 **295 → 294**，只移除一条 hover 的 `implicit-return`，无新增。
  - 本仓全量测试及事实台账通过，`--test-project` 复扫与 VS Code 问题面板均无验收范围内诊断。目标剩余 **184 Warning、110 Hint**：130 条 `need-check-nil`、24 条 `implicit-return`、21 条 `param-type-mismatch` 和 9 条 `undefined-field`，不是已确认误报的数量。目标工作区保持 LuaDoc 修改未暂存、未提交。

- 2026-12-12：更正目标 `log.print` 与 `without-check-nil.watch` 的可选调试字段，以及 `parser/luadoc.lua` 字符串 token 与两处固定十六进制捕获的局部契约。逐条对账 **305 → 303 → 295**，分别只移除两条未定义字段、六条字符串内容判空和两条实参告警，无新增。日志主入口先初始化路径再加载服务，不能据当前 `ioOpen` 告警判定正常启动必然失败。

- 2026-12-12：更正目标 `test/parser_test/syntax_check.lua` 和 `test/parser_test/grammar_check.lua` 的位置捕获契约。两个 `()` 捕获在匹配成功的迭代中均为整数；不把此保证推广到所有 `gmatch` 模式。逐条对账 **311 → 307**，移除四条 `pos` 实参报告，无新增。
- 2026-12-12：证明未逃逸局部模块表首次被观察前已写入的前向方法，仅在对应的读点采用该来源。逐条对账 **307 → 305**，移除 `astHelper.lua` 的 `addDoc` 和 `formatting.lua` 的 `updateNonStandardSymbols` 两条未定义字段报告，无新增。剩余 195 条 Warning、110 条 Hint。

- 2026-12-12：更正目标 `script/service/net.lua` 三个元方法的实例接收者与 `_event` 字段契约；只加注解时仍报三条。新 VM 在冒号定义的方法体内绑定显式 `@param self`，保留普通参数槽位和原型字段隔离。按相同目标字节逐条对账 **314 → 311**，只移除三条 `_event`，无新增；剩余 201 条 Warning、110 条 Hint。

- 2026-12-12：更正目标 LuaDoc 属性、返回和版本节点的列表契约；按已有判别分支收窄确定的节点种类，另补诊断名称列表和全局标识符字符串契约。目标 **326 → 318**，归一注解位移后只移除 8 条 `param-type-mismatch`，无新增。给待关闭协程队列补元素类型未改变报告，撤回该试验。
  - **目标真实问题（未改逻辑）**：`script/parser/luadoc.lua:681` 的异步重载经通用类型解析，可以把带数组后缀的函数类型包装成 `doc.type.array`；`:1345` 接受该节点作为 `overload`，并未检查节点种类。`script/core/diagnostics/return-type-mismatch.lua` 的重载分支按函数类型枚举 `doc.overload.returns`，数组节点没有该字段；报告保留，未把所有重载节点标成函数来遮掉问题。
- 2026-12-12：为未逃逸局部模块表的顶层固定调用证明正常出口的唯一字段写入。目标 **318 → 314**，逐条对账只移除 `script/workspace/scope.lua` 的三条实参告警和 `getScope` 的返回告警，无新增。文件映射的动态键写入尚不能随此规则一起推断，没有采用会暴露三条同键误报的宽方案。剩余 204 条 Warning、110 条 Hint，目标只改 LuaDoc，未暂存、未提交。

- 2026-12-12：更正目标 LuaDoc 字段节点构造中的可选位置，以及版本和拼写词典的惰性缓存字段。目标 **330 → 326**，按注解位移归一后只移除 `script/parser/luadoc.lua` 的 `start`、`script/version.lua` 的 `version` 和 `script/provider/spell.lua` 的 `_dictionaryLoaded`、`initDictionary` 四条 `undefined-field`，无新增。给文件映射和作用域回退补模块类字段未改变报告，撤回该试验；模块载入时的调用写入仍待证明。目标剩余 216 条 Warning、110 条 Hint，改动仅 LuaDoc，未暂存、未提交。
  - **目标真实问题（未改逻辑）**：`test/plugins/ast/test.lua:9–10` 先运行 AST 插件，再调用 `parser.luadoc`。插件通过 `script/plugins/astHelper.lua:41` 直接进入 `script/parser/luadoc.lua` 的 `buildAndBindDoc`，不会初始化 `pushWarning`、`NextComment`。例如插件传入缺字段名的 `field` 注解，`docSwitch` 会在处理 `LUADOC_MISS_FIELD_NAME` 时调用 `pushWarning`：首次解析会调用 `nil`；此前解析过其他文件时，仍可能向上一次的 `state.errs` 写入。合法插件注解也不保证已拥有当前文件的续行状态。这些入口问题不能用非空注解遮掉。

- 2026-12-12：对不重绑的局部表字面量，把表的可达读取作为其中函数字面量的保守观察点，排除直接字段写入的接收者，不把动态分派变成确定调用。目标 **354 → 330**，逐条对账只移除 `script/json-beautify.lua` 的 23 条 `need-check-nil` 和 1 条 `param-type-mismatch`，无新增，目标源码未改。普通 JSON 编码表在初始化之前导出，报告保留。剩余 220 条 Warning、110 条 Hint。

- 2026-12-12：将单次后赋值的闭包纳入可能调用关系，并在传出函数字面量绑定的局部值时检查初始化。`parseExp` 传给 `parseMultiVars` 时已经过解析入口初始化；不能把传出或可能调用当作确定写入。目标 **436 → 359**，只移除 `script/parser/compile.lua` 的 82 条 `need-check-nil`，露出同文件 5 条 `undefined-field`。为 `parser.state` 补上按开关、按需建立的 `luaJITExtensions` 与 `specials`，**359 → 354**，按字节位移归一后只移除这 5 条，无新增。目标剩余 244 条 Warning、110 条 Hint，未暂存、未提交，只改 LuaDoc。自扫 67 条都是 Hint；重启 LuaLS 后问题面板无 Information 及以上项目。

- 2026-12-12：更正目标解析块的可选局部声明、长字符串节点的可空返回、LuaDoc 函数节点的返回槽、参数交换候选记录、参数推导与 FFI 类型查找的可空结果，以及 Lua 5.1 兼容环境的 `_G` 自引用契约。目标 **471 → 436**，按注解位移归一后只移除 24 条 `undefined-field`、5 条 `need-check-nil`、4 条 `param-type-mismatch` 和 2 条 `implicit-return`，无新增。剩余 326 条 Warning、110 条 Hint，语法错误为 0。给冒号形式的 `__newindex` 增加 `@param self` 未改变报告，撤回该试验。目标改动只含 LuaDoc，未暂存、未提交。
  - **目标真实问题（未改逻辑）**：`script/plugins/ffi/cdefRerence.lua:24` 仅以 URI 含 `ffi.lua` 和 `meta` 判断元文件。若 `meta` 路径内无顶层 `return` 的其他 `ffi.lua` 先按 URI 排序命中，9 行直接索引 `ffi_state.ast.returns[1][1]` 会报错；有返回节点但不声明 `cdef` 时，30 行可能把 `nil` 位置传给只接受整数位置的引用查询。两条路径都没有让 `script/core/command/reloadFFIMeta.lua:30` 按「未找到引用」正常退出。

- 2026-12-12：为目标日志模块、客户端和内存检查器补实际存在、延迟建立的字段契约，保留其可空性。目标 **500 → 471**，按注解位移归一后只移除 29 条 `undefined-field`，无新增；剩余 361 条 Warning、110 条 Hint。日志路径的非空调用契约仍需独立证明，未把可空字段标成必填。目标改动只含 LuaDoc，未暂存、未提交。

- 2026-12-12：顶层闭包若在所有路径上均创建于捕获局部的初始化调用之后，读取时不再合并声明初值，即使闭包会导出。目标 **506 → 500**，只移除 `script/parser/relabel.lua:316、319、325、329、338、339` 的缓存判空误报，无新增。剩余 390 条 Warning、110 条 Hint；目标源码未改。

- 2026-12-12：同一绑定的 `or` 写入为可空声明提供非空且兼容的默认值，并覆盖全部可达路径时，读点只从声明中去掉 `nil`。目标 **508 → 506**，逐条对账只消除 `script/core/completion/completion.lua` 的 `insertEnum` 在补默认表后读取 `mark` 的两条 `need-check-nil`。剩余 396 条 Warning、110 条 Hint；自扫只剩 Hint，问题面板无 Information 及以上项目。本轮未改目标源码。

- 2026-12-12：为目标 Inspector、节流器、连接与监听对象及 glob 匹配器补构造器已建立的实例字段。目标 **545 → 508**，只移除 32 条 `undefined-field`、3 条 `need-check-nil`、2 条 `param-type-mismatch`；无新增。剩余 398 条 Warning、110 条 Hint，解析错误为 0。实例字段不等于原型字段：直接借用原型的普通字段读取与 `__newindex` 的隐式接收者仍需独立证明。目标改动只含 LuaDoc，未暂存、未提交。

- 2026-12-12：更正目标 `vm.selectNode` 的非空结果、内存表返回槽、遍历栈、虚拟路径运算参数和 FFI 集合的泛型索引契约，**559 → 546**，只移除 13 条报告。将分支重绑的初值守卫证明用于显式注解形参，`saveFile` 可声明 `string|fs.path`，并在转换后接受 `ioOpen` 的字符串契约，**546 → 545**，只移除 1 条报告。剩余 435 条 Warning、110 条 Hint；目标只改 LuaDoc，不暂存、不提交。
  - **未保留的试验**：把模块 `reset` 的类型移到类字段没有改变报告，不能代替调用执行和写入的证明。FFI 的动态集合通过索引签名表达；不修改返回记录按固定键检查拼写的现有回归。

- 2026-12-12：目标键类别查找、CDEF 位置查找、FFI 字段转换及插件测试钩子补充明确的可空返回，**564 → 560**，逐条对账只消除 4 条 `implicit-return`。重载守卫求交使用既有相容性规则排除明确不相容的类成员，**560 → 559**，只消除 `script/vm/compiler.lua:104` 的实参误报。目标仍有 449 条 Warning、110 条 Hint；改动仅 LuaDoc，未经暂存或提交。

- 2026-12-12：文件级初始化事实沿全部可见的私有直接调用传递，递归回边、绕过初始化和函数逃逸分别验收；类表别名按表构造来源查询显式字段。目标为 `parser.state` 声明确有的 `ENVMode`。最终 **567 → 564**，逐条对账只消除 `script/parser/compile.lua:941、960` 的未定义字段和 `:5052` 的判空误报。表分派和传出的回调仍不假定已初始化。

- 2026-12-12：目标补全、库文档、解析器和解析测试的查找辅助函数补充了可空返回契约，复扫 **588 → 576**，移除 12 条 `implicit-return`。引擎为稳定局部函数的直接调用证明覆盖外层局部的声明初值，复扫 **576 → 567**，逐条对账只移除 `script/parser/compile.lua:5134–5151` 的 9 条 `need-check-nil`。提前退出、重绑、读取早于调用及未知调用可能清空仍报。目标运行逻辑未改，注解未暂存、未提交。

- 2026-12-12：目标注解续批。更正 `utility.lua` 的单键单结果缓存包装和反序列化根值，`parser/guide.lua` 的键名支持字符串、数字与布尔值；为 JSON、查找、悬浮、客户端名称、拼写建议和导出流程补全已核实的可空返回契约，不改变自然落尾的返回值数量。自授权前基线 **616 → 588**，按目标注解移行归一后只移除 28 条，无新增：本轮引擎修复移除 5 条，目标纯注解改动移除 23 条。剩余 478 条 Warning、110 条 Hint，语法错误为 0。目标改动未暂存、未提交，运行逻辑未改。
  - **未保留的试验**：用文件内可见的非空赋值保留未知调用后的非空事实，会消除已有未知调用判空反例，未采用。将签名直接绑定给单个 `return function` 可修正悬浮返回契约，但新暴露 `script/linked-table.lua:226` 的返回类型误报：`reset()` 已为实例初始化两个必需字段，当前返回形状求值不能跟踪该调用写入；该绑定未保留。

- 2026-12-12：主人授权修改外部目标中经核实的注解等非逻辑问题，目标改动保留未提交，运行逻辑问题只记录。修正 `script/config/env.lua` 的可选转换器、`script/lazytable.lua` 的缓存元组和 `script/cli/doc/init.lua` 的可空文档路径。目标 **616 → 614**，只移除转换器的 `assign-type-mismatch` 和缓存元组的 `param-type-mismatch`；文档路径处回调的 `implicit-return` 仍在。
- 2026-12-12：外部诊断第十一批。读取被当前函数重绑的外层局部时，先回溯当前函数的写入。未知调用后合并可能的写入，但全路径均已经写过时不合并声明初值。目标 **614 → 609**，逐项对账只移除 `script/core/diagnostics/init.lua:155`、`script/parser/relabel.lua:115、116`、`script/parser/luadoc.lua:2362` 和 `script/json-beautify.lua:163` 的实参或判空误报。未赋值路径和闭包确实能清空的路径仍保留报告。全量测试通过；当前项目快照只有 66 条 Hint，问题面板无 Information 及以上项目。

- 2026-12-12：外部诊断第十批。稳定局部表在可能逃逸前的动态键写入，只使该表的字段事实失效。目标复扫 **617 → 616**，逐项对账只移除 `script/lazytable.lua:99` 的 `param-type-mismatch`：写入新建的输出缓冲区不影响已经判空的 `info[3]`。无新增，剩余 110 条 Hint 和 506 条范围内报告。全量测试通过；当前项目快照仍只有 66 条 Hint，问题面板无 Information 及以上项目。
  - **目标真实问题（按源码核实，未改目标）**：`script/lazytable.lua:270` 用数字 `id` 清 `infoMap`，但缓存按代理表 `t` 读取和写入（第 241、207 行）。当旧缓存还活着且首次写入非原始值需要新建 `objs` 时，现有三元组的第 3 槽仍为 `nil`。第 272 行虽已写入新序列化结果，后续读取仍可能命中旧三元组并返回 `nil`，直到弱值被回收。
  - **目标注解问题（按源码核实，未改目标）**：`script/lazytable.lua:190` 的 `infoMap` 把缓存值注解成 `table[]`，但生成的值和第 74 行 `dump` 契约都是固定三元组：第 2 槽是整数，第 3 槽可缺失。第 269 行的元组实参报告涉及这个错误的输入注解，不是对第 270 行缓存键错误的报告。

- 2026-12-12：外部诊断第九批。分支将配置路径统一为数组时，调用签名的字面量比较只收窄仍来自声明初值的路径；分支写入分别求值，不能证明符合声明时保留原声明。目标复扫 **618 → 617**，逐项对账只移除 `script/plugin.lua:113` 的 `param-type-mismatch`，无新增。剩余 110 条 Hint 和 507 条范围内报告。全量测试通过；当前项目快照仍只有 66 条 Hint，问题面板无 Information 及以上项目。

- 2026-12-12：外部诊断第八批。`@alias` 声明可保留连字符；类型表达式仍按差集解析，当紧凑拼写中的操作数至少一个未定义、各段都不是当前泛型、且完整名称命中可见声明时，求值和未定义名称诊断才回退到旧名称。数组和可选后缀作用于完整旧名称。目标复扫 **628 → 618**，逐项对账只移除 `script/workspace/require-path.lua:21` 的最后一条语法报告，以及同文件 6 条、`script/linked-table.lua:222` 1 条、`script/lazy-cacher.lua:161` 2 条名称报告；无新增。剩余 110 条 Hint 和 508 条范围内报告。解析、求值、诊断和全量测试通过；当前项目快照仍只有 66 条 Hint，问题面板无 Information 及以上项目。

- 2026-12-12：外部诊断第七批。隐式方法接收者仍指向原始类表时，字段求值会把确认缺失的结果交给类声明回退；不是隐式接收者的原型查询保持原策略。目标复扫 **657 → 628**：32 条旧报告标识消失，3 条出现，其中 `script/vm/tracer.lua:108、117` 是同一位置的类型从 `nil` 细化为 `nil | parser.object[]`，`146` 行新增判空报告。`vm.traceNode` 按本地变量或全局节点选择入口；本地入口的 `sets/gets` 由构造初始化，全局入口的 `links` 由 `createGlobal` 初始化并自动创建条目。这三条仍待引擎表达上述约束。`script/workspace/scope.lua:44、75、105` 已由声明字段正确推导。`script/vm/variable.lua:171` 的返回报告不再出现，但引擎是采信声明的 `base` 字段；前述错误创建占位对象的契约问题仍成立。剩余 110 条 Hint 和 518 条范围内报告。全量测试通过；当前项目快照仍只有 66 条 Hint，问题面板无 Information 及以上项目。

- 2026-12-12：外部诊断第六批。条件续行中紧接 `and` / `or` 的 `---@cast` 不再截断表达式；仅进入右操作数的路径应用转换。目标复扫 **667 → 657**，逐项对账只移除 `script/vm/compiler.lua:1007、1018、1173` 三个位置引起的 10 条解析错误，无新增。剩余 1 条解析报告来自带连字符的 alias；剩余 110 条 Hint 和 547 条范围内报告。解析、VM、全量测试通过；当前项目快照仍只有 66 条 Hint，问题面板无 Information 及以上项目。

- 2026-12-12：外部诊断第五批。允许可被闭包重绑的局部在直接读点使用尚未被调用打断的真假事实。目标复扫 **675 → 667**，无新增：`script/core/signature.lua:30`、`script/core/fix-indent.lua:77`、`script/core/completion/completion.lua:1589`、`script/core/code-action.lua:350`、`script/core/diagnostics/unbalanced-assignments.lua:30、31` 和 `script/vm/node.lua:520` 的读取都有前置守卫，移除 7 条 `need-check-nil`；`script/parser/relabel.lua:114` 的 `mem` 在本次调用内已初始化为表，移除 1 条 `param-type-mismatch`。剩余 110 条 Hint 和 557 条范围内报告。
  - **FFI 分诊闭环**：`script/plugins/ffi/c-parser/c99.lua:364` 的 `structDeclaration` 只生成两类表：匿名 union 不带 `ids`，普通字段必带 `ids`（其捕获本身也是表）。`script/plugins/ffi/c-parser/ctypes.lua:149` 对前者递归展开并显式返回，对后者的 `convert_fields` 必返回 `true`。因此 168 行的落尾分支在 C 语法入口不可达，不记为真实问题；报告仍在，未为 FFI 字段形状做引擎特判。
  - **目标 CLI 问题**：`main.lua:7` 把无值选项和字面量 `true` 转成布尔值，`script/cli/init.lua:31` 只检查真值，导致单独传 `--visualize` 时 `script/cli/visualize.lua:97` 将 `true` 传给只接受路径字符串的 `io.open`，绕过预期的打开失败处理。成功打开后，102 行也没有检查读取失败就把结果交给解析器。当前引擎在 97 行报告可能为 `nil`，与实测源码路径上的错误类型不同；未运行可能写入目标日志的旧宿主。
  - **仍报告的安全实参**：`script/file-uri.lua:13` 的回调只收到 `%x%x` 捕获的双十六进制数字，按 16 进制转换必得到可传给 `string.char` 的字节；`script/config/template.lua:64` 的 `Type` 不对外暴露，所有访问名称均已在构造模板前注册；`script/config/config.lua:258` 的批次表先创建再安排单次定时器，只有该回调在获取当前表后清空它；`script/lazytable.lua:99` 已判空 `info[3]`，到传给 `pairs` 前只向输出缓冲区追加字符串和更新局部标志，不写 `info`。未对这些模块做引擎特判。
  - **目标返回契约问题**：`script/vm/variable.lua:171` 的 `getBase` 承诺返回 `parser.object`。对未知字段调用 `vm.getVariable(source, key)` 时，260 行的查询可经 `utility.multiTable` 自动创建没有 `base` 的占位对象，对它调用 `getBase` 会返回 `nil`。`script/utility.lua:1024` 的 `cacheReturn` 暴露原函数类型，但包装器以首参为缓存键、只返回首结果；例如接受 `nil` 的函数仍无法用 `nil` 调用包装器（写入 `cache[nil]` 失败）。目标内唯一调用者 `script/proto/diagnostic.lua:266` 只传字符串、只返回一项，未发现当前调用出错。此前已记录同文件 452 行的 `pack` 契约不符。
  - **已确认但仍报告的返回类型误报**：`script/vm/compiler.lua:1131` 的两条赋值路径分别取 `getReturn` 和 `compileNode`，后者在进入编译前将非空节点写入缓存并返回节点；`script/utility.lua:809、823` 的链式方法返回同一个 `switch` 接收者；`script/workspace/scope.lua:44` 的第二返回槽是创建和清空时都赋为表的 `_links`，249 行的最终回退 `m.fallback` 在模块加载时已随 `m.reset()` 初始化。未通过放宽返回类型或关闭诊断来消除这些报告。

- 2026-12-12：外部目标 `a58fc7b01` 的 `implicit-return` 分诊（坐标为报告行）。以下 23 条与已确认规则一致，落尾表示无结果或只用于副作用，不记录为目标运行时错误：`script/cli/doc/export.lua:252、270`（只有显式 `false` 拒绝导出）；`script/core/completion/completion.lua:181、274、696、876、1395、1469、1582、1670`（查询未命中、筛选回调或不产生候选）；`script/core/hover/description.lua:38、76、226、337、440、465`（无可展示内容）；`script/core/look-backward.lua:68、80`（符号未命中）；`script/parser/guide.lua:1023、1097、1208`（不支持的字面量或不在字符串内）；`script/provider/spell.lua:39`（无建议）；`script/jsonc.lua:116`（不是注释）。仍保留这些报告，不为项目特判。
  - **目标待确认问题**：`script/plugins/ffi/c-parser/ctypes.lua:168` 的 `add_to_fields` 在 `convert_value` 返回有效字段时既不插入字段也不返回成功；`get_fields` 把落尾当失败。已确认控制流，尚未验证实际 C 声明是否能到达这条分支，不计入已确认运行时问题。
  - **继续核实的规则报告**：`script/client.lua:23`（设置模式不返回）；`script/core/code-action.lua:45`、`script/core/completion/postfix.lua:343`、`script/core/diagnostics/unreachable-code.lua:18`、`script/core/command/solve.lua:76`（遍历回调无匹配或不停止）；`script/core/hover/label.lua:41、233`、`script/core/hover/return.lua:83`（无展示结果）；`script/json-edit.lua:134、467、482`、`script/json.lua:317`（未消费注释、空行或分隔符）；`script/library.lua:53、516`（无链接格式或对话框正常结束）；`script/parser/compile.lua:838`、`script/parser/luadoc.lua:689`、`script/plugins/ffi/init.lua:92`（查找或解析未命中）；`script/vm/compiler.lua:1566`、`script/vm/infer.lua:68、93`、`test/plugins/node/test.lua:21`（没有推导结果或仅更新状态）。这些 21 条不是已确认的运行时错误。
  - **测试夹具**：`test/parser_test/grammar_check.lua` 和 `test/parser_test/syntax_check.lua` 的 37、46 行各有两条 `implicit-return`，通用位置查询没有显式写出未命中出口。相同文件的 66、85 行或 65、84 行共 4 条整数实参告警则是误报：匹配给出的偏移位于源字符串内，换行位置有序，且由 0 与 `math.maxinteger` 两端哨兵覆盖，调用时不会得到 `nil`。未为测试数据结构添加硬编码推断。
  - **剩余规则报告**：`script/config/template.lua:140、161`（非表非字符串校验失败；常规配置入口只在校验成功时加载）；`script/core/completion/completion.lua:919`、`script/core/completion/keyword.lua:36、389`（查找回调未命中）；`script/core/diagnostics/init.lua:190`（遍历诊断并发布结果，本身无返回数据）；`script/plugins/ffi/c-parser/ctypes.lua:145`（没有字段列表，调用端继续走其他转换）；`script/plugins/ffi/cdefRerence.lua:16、36`（没有找到位置或引用）。至此 62 条 `implicit-return` 都已对照源码：3 条真实行为或注解问题、1 条成功分支待确认可达性、58 条符合规则但未发现运行时错误。

- 2026-12-12：继续分诊外部目标 `a58fc7b01`，确认 `script/fs-utility.lua` 两处真实问题。`fsRemove` 在 `fs.remove` 抛错后既记入 `option.err`，又无条件把路径加入 `option.del`（329 行）；底层返回 `false` 时也会误记。`fsSave` 写入虚拟文件成功后自然落尾（375 行），`fsCopy` 转发该结果，`fileCopy` 只在真值时登记 `option.add` / `option.mod`，因此漏记成功操作。另在 `script/cli/doc/init.lua:43`，没有 `luals.config` 段时回调落尾，`pcall` 仍成功，`getPathDocUpdate` 返回 `nil` 作为第二项，与 `string` 注解不符；调用者会拦截非法类型，因此不是崩溃。未修改目标仓库。
  - **已复现、待修的引擎误报**：`script/plugin.lua:113` 中字符串配置已在另一分支转换成表，传给 `ipairs` 时却仍得到注解联合 `string[] | string`。最小回归使用 `type` 和 `pairslib` 夹具，在转换和未转换两处均报；当前求值优先使用显式声明类型，未合并此读点上的赋值和未写入路径的窄化。未采用简单交换优先级，以免改变无关注解契约。
  - **连字符试验未保留**：仅让 `@alias` 声明复用类名扫描规则，仍保持无空格的类型减法。目标语法错误 11 → 10，但同一文件新增 6 条 `undefined-doc-name` 和 1 条 `return-type-mismatch`（类型引用仍被拆成减法），总数 675 → 681；已撤去该半修复，声明与引用需要一起处理。已提交基线仍为 675 条（110 条 Hint；范围内 565 条，本轮新增定性 4 条，累计 7 条）。

- 2026-12-12：外部诊断第四批。紧贴调用或续行方法链的 `---@async` 绑定当前调用唯一的直接函数字面量参数，不传给内层函数或下一段调用。目标复扫 **682 → 675**，只移除 7 条 `await-in-sync`（`script/vm/ref.lua` 6 条，`script/lclient.lua` 1 条），该诊断清零；全量测试通过。剩余 110 条 Hint 和 565 条范围内报告，其中 3 条已定性，562 条待最终定性。

- 2026-12-12：外部诊断第三批。紧贴 `return` 的 `---@async` 优先绑定唯一直接返回的函数字面量，不受其内部同步回调影响；其余形式沿用既有归属。目标复扫 **687 → 682**，只移除 5 条 `await-in-sync`，无新增，仍有 572 条范围内报告。对照诊断耗时 19.52 秒，修复后 18.46 秒；专项及全量测试通过。

- 2026-12-11：外部诊断第二批。内层回调捕获的变量现在可沿词法父函数找到首次可能的观测点，继续使用原有可达写入证明；未知观测顺序不直接假定已初始化。目标复扫 **704 → 687**，只移除 17 条 `need-check-nil`（`script/cli/check_worker.lua` 7 条，`script/parser/luadoc.lua` 10 条），无新增。CLI 的 `colors` 在两个分支都初始化，随后才可能通过外层回调访问。专项和全量测试通过，当前仓库快照仍为 66 条 Hint。剩余 `need-check-nil` 299 条；处理范围内 577 条（不含 110 条 Hint）。

- 2026-12-11：用当前 v4（基线 `67700d242`）只读扫描外部目标 `D:\Github\vscode-lua\server`（`a58fc7b01`，工作树干净），使用其 `.luarc.json`，以 `project.snapshot --test-project=<目标路径> --mem-limit=2 --loglevel=verb` 保留前后明细。扫描 437 个项目文件和 20 个生成标准库文件，无配置库。识别顶层 `---@meta` 后，诊断从 **751 → 704**：逐条对账只移除了 47 条原生 API 空桩的 `missing-return`，没有新增；非空函数仍检查缺失出口。当前仓库快照仍为 66 条 Hint，专项及全量测试通过。
  - **目标真实注解问题**（坐标相对于目标根）：`script/config/env.lua:13` 将 `converter` 写成必填，但 `vars` 的多数元素省略它，消费端也先判空再调用；应标为可选。`script/utility.lua:431` 的 `pack` 接受任意 `table` 并承诺返回 `table`，而 `t[1]` 缺失时 `pack(1)` 返回 `nil`（452 行），例如空表；需收紧输入契约或放宽返回契约。目标未修改。
  - **已确认的合法写法**：`script/files.lua:952` 的替换回调在占位符无法解析时自然落尾；该路径符合 `implicit-return` 的告警条件，但对 `gsub` 而言它会保留原匹配，不是运行时错误。
  - **待分诊**：剩余 704 条中 110 条为 Hint，594 条在处理范围内；上述 3 条已核实，其余 591 条不可当成真实缺陷。11 条解析错误（已计入诊断总数）来自两组兼容问题：`script/vm/compiler.lua:1007、1018、1173` 条件续行中的 `---@cast` 被当作语句边界，共 10 条；修复需明确其在短路路径上的生效点。`script/workspace/require-path.lua:21` 带连字符的 alias 名另有 1 条，需与本分支的类型减法语法区分。同文件及 `lazy-cacher.lua`、`linked-table.lua` 的 9 条 `undefined-doc-name` 也涉及带连字符的名称引用，应在名称规则明确后重核。其余待核对报告按码：`need-check-nil` 316、`undefined-field` 111、`param-type-mismatch` 64、`implicit-return` 61、`await-in-sync` 12、`return-type-mismatch` 7。

- 2026-12-11：按主人确认，停止向补全项转发已弃用的 `CompletionItem.deprecated` 布尔字段，继续保留 `tags`；旧客户端若只支持布尔字段将不再呈现弃用状态。LSP 入口回归验证 Deprecated tag 保留、旧字段不输出；真实项目诊断 67 → 66，全量测试和项目快照通过。

- 2026-12-11：在根 `.luarc.json` 的 `Lua.diagnostics.globals` 中显式声明预期全局 `ls` 和 `test`，清除两条 `lowercase-global` Information；真实项目诊断 69 → 67，标准库/配置库为 0。当前剩余唯一 Warning 是保留旧客户端兼容性的 `CompletionItem.deprecated` 转发。

- 2026-12-11：移除文件工具中未使用的 `ipairs` 别名，不改变工具运行行为。项目诊断 70 → 69，`tools.fs-utility` 与真实项目扫描通过，问题面板为 0。

- 2026-12-11：移除菱形继承已去重分支中未使用的 `super` 变参声明；额外实参仍由 Lua 忽略。项目诊断 71 → 70，类测试、全量测试和真实项目扫描通过，问题面板为 0。

- 2026-12-11：修复配置模板未知类型的内部契约；修正 `class.get` 的可空返回注解，并补充 `utility.pack` 根值契约及包装函数签名。补充类查询与序列化/反序列化根值回归；项目诊断 74 → 71，参数/返回类型不匹配均为 0；全量测试和项目快照通过。

- 2026-12-11：拆分显式签名的 `missing-return` 与未注解函数的 `implicit-return`。通过快照扫描的 verbose 日志逐条核对 8 处，修正虚拟复制与删除的成功记录及配置校验失败返回，其余路径显式表达无结果或失败。项目诊断 79 → 84 → 76 条，最终两种返回诊断均为 0；全量测试通过。

- 2026-12-11：用具名类局部变量注册文件系统方法；历史类字段复现声明实例接收者，保留 v4 原型访问反例；测试工具声明通过导出选项读到的 shell 覆盖。当前项目诊断 83 → 79 条，明细无新增；剩余真实报告见[工作区诊断交接](workspace-diagnostic-handoff.md#最终保留的-76-条报告)。

- 2026-12-11：模块路径缓存把可选标记放在指纹字段名上，符合刚创建时没有指纹的形状。独立复现确认 `string?` 不会把字段标为可缺省；当前项目诊断 84 → 83 条。

- 2026-12-11：`unused-vararg` 按绑定图识别命名变参的读取，保留只写和重名遮蔽反例。当前项目诊断 85 → 84 条；事实见 T14a。

- 2026-12-11：把链表哨兵限制在私有插入逻辑，首尾读取复用现有无参路径。覆盖空链表、相邻插入和锚点不存在的路径；全量测试通过，当前项目诊断 89 → 85 条。

- 2026-12-11：明确自定义功能和字段迭代器的可空回调，捕获已验证的字符串定义来源；补齐链式接收者、签名来源和 GC 泛型返回契约，并仅将表值键交给 VM 抽象类型查询。当前项目诊断 99 → 89 条，明细无新增。

- 2026-12-11：复用文件路径转换，标注虚拟文件对象接收者；沙箱模块加载复用已初始化的环境，元模板位置捕获明确为整数。当前项目诊断 111 → 99 条，明细无新增；额外验证了原生路径、嵌套虚拟目录、沙箱预加载和模块路径搜索。

- 2026-12-11：修正类配置对象和压缩字段映射的契约，在已初始化路径检查压缩映射存在。当前项目诊断 122 → 111 条，明细无新增；额外验证了压缩字段读写、迭代还原原始键及类重置。

- 2026-12-11：修复可空表达式初始化可选字段时的结构相容误报；非 nil 成员和必需字段仍按原规则检查。当前项目诊断 125 → 122 条，消除补全协议和绑定诊断中的三条返回类型报告，见类型检查事实 T17a。

- 2026-12-11：字段查询、比较事实与签名查询使用已守卫的值；VM 求值接口接受本就可缺失的节点，两处测试夹具使用精确输入和断言。当前项目诊断 135 → 125 条，明细无新增。

- 2026-12-11：合并 LuaCats 运算符种类与优先级、注解分段名与内容位置，绑定器使用已初始化的局部映射。当前项目诊断 142 → 135 条，明细无新增。

- 2026-12-11：位置转换器、路径表、活跃池和优先队列直接构造完整实例状态，方法使用明确的实例接收者。当前项目诊断 154 → 142 条，明细无新增；额外核对 CRLF 位置转换、路径表读写清理、活跃池淘汰与队列排序。

- 2026-12-11：消除类字段查询和类型比较的前置声明；明确唤醒器、定时器、排序回调和测试加载的可用路径，并只把已编译函数传给 `string.dump`。当前项目诊断 170 → 154 条，明细无新增。

- 2026-12-11：修正 setter、空块解析、文档键、环境谓词与联合迭代器的返回契约，版本查询保留已非空的局部结果。当前项目诊断 176 → 170 条，明细无新增。

- 2026-12-11：在空表回退处声明流事件和字段写入数组元素类型，并断言跨函数写入索引在同一分支初始化。当前项目诊断 192 → 176 条；仅减少字段查询 8 条和可达写入收集 8 条报告。

- 2026-12-11：为 LuaCats 和流图构建的互递归局部、测试格式化器的缓冲状态和递归函数声明初始化契约。当前项目诊断 215 → 192 条；仅减少 LuaCats 5 条、流图构建 11 条、测试工具 7 条判空报告。

- 2026-12-11：为 inspect 标明实例接收者；补齐 JSON 编解码及美化器的内部初始化契约，并保持解码异常路径。当前项目诊断 269 → 215 条，涉及的三个文件无剩余报告。核对了 JSON 往返、缺失引号的错误消息及 inspect 循环引用输出。

- 2026-12-11：为 glob 方法标明实例接收者，状态仍与原型分开。当前项目诊断 297 → 269 条；glob 的 28 条未定义字段报告消失，两条真实局部重定义保留。反例覆盖实例拼写错误、原型直接读实例字段、显式声明的原型实参。

- 2026-12-11：复用 LSP 推送结构标注测试通知，并显式区分 include 夹具关闭方法的实例接收者；把诊断签名模块的返回包助手移到调用者之前。当前项目诊断 316 → 297 条，明细对账无新增。

- 2026-12-11：修正流图构建类型贴到位掩码声明的注解问题，并标明七处有意返回空值的助手契约。当前项目诊断 324 → 316 条，明细对账无新增；不改变 `missing-return` 对未标注函数的判定。

- 2026-12-11：修复稳定捕获局部丢失创建点重载守卫的误报，见收窄事实 S19f；当前工作区 328 → 324 条，减少的 4 条均为字段查询内的参数类型报告。实例与原型的接收者问题仍待处理，详见[工作区诊断交接](workspace-diagnostic-handoff.md)。

- 2026-12-11：按当前项目明细分诊，修复 LuaDoc 打断调用链、LuaCats 星号类型和带空格的键枚举、冒号调用参数计数、安全操作判空、原始类表字段查询、布尔重载覆盖和泛型变参。全量测试通过，撤探针后诊断 1405 → 809 条、墙钟 24.289 秒；剩余边界见[工作区诊断交接](workspace-diagnostic-handoff.md)。

- 2026-12-11：修复可选形参显式接收 `nil` 的误报，缩短局部 cast 和签名注解查询路径。当前项目诊断墙钟 28.579 → 23.899 秒，诊断 2025 → 1405 条；仅切换可选形参修复的对照净少 607 条。统一覆盖验收仍未完成，详见[工作区诊断交接](workspace-diagnostic-handoff.md)。

- 2026-12-08：修复隐式词法环境分支、循环、闭包和重绑后的读点来源，以及恢复共享环境后的写入与诊断；修复函数推断把单槽联合值误作返回包。验收范围及剩余边界见收窄事实 S21；目标工程诊断基线不可测。

- 2026-12-08：修复字段读点后必经分析在回边下振荡，改为从完整候选集合收敛；环形流图覆盖及绕行反例、全量测试通过，见收窄事实台账 S17a。目标工程诊断入口未恢复，基线不可测。

- 2026-12-06：按用户确认，宽动态字符串键缺少具名记录必需字段时报告不匹配；`any` 动态键因字段来源未知保留未判定并跳过诊断。补齐 VM 与 feature 正反回归，类型检查事实台账 T17 更新。
- 2026-12-06：按用户确认，`table<number, string>` 不能提供必需具名记录字段时报告不匹配；`table<string, string>` 仍可能包含该字段，保留未判定。共享 `canCast` 按字段名与索引键域比较，VM 与 feature 定向回归通过，T17 更新。
- 2026-12-06：修复弃用字段赋值漏报：字段赋值节点不再计入 deprecated provider 的普通写点排除集合，复用字段定义来源匹配本地类字段和跨快照 meta 字段；定向诊断套件通过。
- 2026-12-03：D3 迁入局部判空守卫与重新赋 `nil` 的点号读取回归，见类型检查事实台账 T7。未改生产逻辑，未跑外部基线。
- 同日：D3 补普通下标与短路守卫四条回归；可空形参在分支内赋默认值后合流仍误报，见 T8。未改生产逻辑，未跑外部基线。
- 同日：D3 修复确定非空的默认值写入后仍报 `need-check-nil` 的问题，见 T9；全量测试通过，改动代码与测试的问题面板为 0，未跑外部基线。
- 同日：D3 迁入判空后同类型 `@cast`、连续提前返回及闭包内判空三条回归，见 T10；不改生产逻辑。
- 同日：D3 迁入动态键删除与同次调用多返回值的判空回归，见 T11；不改生产逻辑。
- 同日：B1 迁移并注册 `undefined-global`，以自定义全局替代标准库依赖；新增 15 条回归，诊断套件由 282 增至 297 例。见绑定诊断事实台账 F5。诊断与全量测试通过，本轮源码和测试的问题面板为 0；全仓面板有 439 项存量，未纳入清理。外部基线不可测，未运行旧引擎扫描。
- 同日：D3 从旧 `need-check-nil` 迁入比较条件循环与泛型迭代器元素两条例子；关闭的探针未迁，闭包写入传播未据此推定。见类型检查事实台账 T12；定向套件通过，未跑外部基线。
- 同日：D3 补迁启用的闭包判空方法调用回归，诊断套件增至 300 例；闭包写入传播仍未验证。`N[]` 数字索引循环的旧“不报告”预期在新 VM 中产生 `need-check-nil`，暂待确认是否属于预期差异。
- 同日：确认 `T[]` 的整数查询返回元素类型，显式 `nil` 元组槽保留可空；修复数值 `for` 循环变量缺值导致的误报，`N[]` 循环回归已迁入并改为不报告，诊断套件增至 301 例。
- 同日：D6 在快照解析前设置 Lua 5.5，迁入 `global x` 后 cast 与命名变参回归；命名变参按注解元素类型求值，`args.n` 为 `integer`。诊断断言可聚焦单个诊断码并忽略其他码，套件增至 306 例。
- 同日：D4 继续对账旧 `await-in-sync`，补迁局部函数字面量与表构造回调函数字面量体内异步调用，诊断套件由 311 增至 313 例；仅增补回归，无生产逻辑变更，定向套件通过。
- 同日：D4 旧文件 26 条活跃用例与新套件逐项对账；D3 `need-check-nil` 旧文件 14 条活跃用例也均有对应，禁用探针未迁，闭包写入传播仍待验证。
- 同日：D3 单独补测 `not` 真值守卫下 `or` 右侧和提前退出后的字段读取，均不报 `need-check-nil`；见类型检查事实台账 T8。套件增至 314 例，不改 VM。
- 同日：D1 将普通表值识别为基础 `table` 类型，VM 现能判定空表与 `string` 不相容；补 VM 相容性与返回类型诊断回归，套件增至 315 例。类字段、泛型表和交集等未判定比较仍未扩展。
- 同日：D1 支持 LuaCats `~` 类型差集，并迁入 `number ~ nil` 返回类型正反回归及函数类型签名测试；诊断套件增至 317 例。类字段、泛型表和类绑定非表值仍未判定。
- 2026-12-04：LuaCats 类型差集统一使用 `-`；更新解析器、meta 签名、测试及设计记录。Lua 表达式中的 `~` 异或不变；解析、VM、诊断和全量测试通过。
- 2026-12-04：D1 补上数组源值到整数索引表的 VM 相容判定，键域与元素类型分别比较；诊断回归覆盖 `number[]` 传给 `table<integer, string>`。其余反向与类相关比较仍未判定。
- 2026-12-05：D1 按历史语义补齐类/记录/数组/元组结构相容；返回诊断在返回读点物化确定表写入并保留调用签名联合值，条件或未知形状继续跳过。迁入两条联合表返回回归，VM 与 feature 定向测试通过，见类型检查事实台账 T18。
- 2026-12-05：确认 `circle-doc-class` 采用类名范围，不包含继承类型表达式；`feature.diagnostic-vm` 精确验证循环类名并排除无环继承的该诊断。
- 2026-12-05：确认末位实参调用返回数量未知时跳过 `missing-parameter`；旧版无匹配签名的调用按一个实参计数。新增 `source()` 未知返回的白名单负向回归。
- 2026-12-05：`missing-parameter` 的末位重载调用改按实参筛选候选，再统计匹配返回包；补充 true/false 两种不同返回数及可选槽回归，旧 spread 链保持通过。
- 2026-12-05：确认可达路径都无值返回的推断函数按零返回处理；空函数体、裸 `return` 与泛型实例的末位调用均补精确缺参回归。零元数单独记录，不改变原 `any` 返回视图；展开数量为 0 时扣除实参占位。
- 2026-12-05：验证固定返回前缀加 `...` 的末位调用总数量仍未知，按已确认策略跳过 `missing-parameter`；新增白名单负向回归，其他未知推断和 `missing-return-value` 的变参边界仍待核对。
- 2026-12-05：验证多个参数匹配的重载中若有一支返回数量未知，即使另一支已知但不足，也跳过 `missing-parameter`；补布尔实参的白名单负向回归。
- 2026-12-05：确认 `missing-return-value` 的函数体返回满足任一已知重载即可；补充重载返回数量不同时的白名单负向回归。
- 2026-12-05：确认 `missing-return-value` 仍须检查变参返回之前的固定必需槽，纯变参签名不要求固定返回值；补普通 LuaDoc 和函数类型重载的精确位置正例及纯变参负例。调用展开数量仍未知。
- 2026-12-05：修复 `missing-return-value` 漏查嵌套块 `return`；迭代遍历当前函数体并跳过内层函数，补 `if` 分支精确正例与内层函数负例。
- 2026-12-05：按确认语义，函数类型未列返回列表时最少/最多返回数均为 0；`returnSlots` 与 `requiredReturns` 不再将空函数类型签名视为未知，补 `fun(flag: false)` 的多余返回精确位置回归。
- 2026-12-05：实现 `missing-return`，以 VM flow 落尾和最低必需返回数报告；循环可能零次执行时按确认语义报告，未注解函数按可达返回的最低保证槽数过滤。新增空函数、分支、循环、可空槽、`noreturn` 与精确位置回归，`feature.diagnostic-vm` 通过；见返回事实台账。
- 2026-12-05：`missing-global-doc` 整体缺文档范围改为覆盖 `function` 关键字至 `end`，与旧例一致；活动回归精确锁定范围并清理已完整迁移的旧测试。
- 2026-12-05：`global-element` 旧例的 `GLOBAL1` 未标记，旧 harness 不约束其诊断；活动回归移除该未指定位置，只精确验证两个明确标记的名称，并清理已迁移旧单例。
- 2026-12-05：`global-element` 同一未声明全局名的两次赋值分别报告；补充两处精确范围回归并确认旧版去重逻辑实际未生效，无生产逻辑改动。见绑定诊断事实台账 F7。
- 2026-12-05：确认 `duplicate-doc-field` 对同名函数字段按签名结构比较，形参名不参与；不同签名保留为重载。迁入重复与不同签名白名单回归，并清理完整迁入的旧单例。
- 2026-12-05：确认已定义泛型类型的实参中出现未定义类型名时应报告 `undefined-doc-name`；补充标记实参名称的精确位置回归。基线跳过该类实参的行为不沿用。
- 2026-12-05：`redundant-return-value` 扩展至当前函数的嵌套块，并跳过内层函数；与 `missing-return-value` 共用返回语句遍历器，新增嵌套 `if` 位置正例和内层函数隔离负例，`feature.diagnostic-vm` 通过。
- 2026-12-05：修复共享 `canCast` 对类值与基础标量比较返回未判定的问题；类到 `string` 等已知标量明确不兼容，类到 `table`/`any`/`unknown` 放行，源联合中的 `any` 保持顶类型语义。补 VM 与 NoAny/Any 返回诊断对照，清理完整迁入的旧返回类型单例；VM 类型相容与 `feature.diagnostic-vm` 通过，见类型检查事实台账 T19。
- 2026-12-05：`deprecated` 补类字段声明的紧邻注解回归与字段方法读取诊断；字段名按读点的字段定义来源匹配，当前字段和独立 `@field` 正反例通过。方法声明与库声明仍未接入。
- 2026-12-05：D1 补嵌套具名记录、固定元组和数组元素的赋值冲突回归，均由共享 `canCast` 精确报告 `assign-type-mismatch`。
- 2026-12-05：元表对象直接与嵌套数字字段赋给 `string` 已补精确 `assign-type-mismatch` 回归；赋值 provider 改用共享 `assignment.split` 切分局部初始化器。显式泛型元表嵌套字段求值与诊断定向测试通过，见 T25。
- 2026-12-05：继续核对赋值类型阻塞；迁入数组内记录字段冲突、缺必需字段与类目标绑定非表值三条精确回归，已有整数索引表到数组参数回归也通过。更新 T16/T17 与 D1 台账；闭包收窄旧例仍保留待迁，`feature.diagnostic-vm` 通过。
- 2026-12-05：复核 D1 记录数组类型冲突、必需字段缺失及数组/具名记录联合返回，精确诊断回归通过；连同索引表到数组和非表值绑定类目标的 VM/feature 覆盖，`vm.type-compatibility`、`feature.diagnostic-vm` 与 `tools.facts` 均通过。返回读点物化结论见 T18。
- 2026-12-05：迁入无 `any` 的类整数索引字段传给 `string` 形参的不相容回归；按确认决定，`number?` 经 `or 0` 可传给 `integer` 联合形参，新增无诊断回归并沿用非严格 `canCast`。
- 2026-12-05：为未知类名字面量、另一类名字面量及字符串传给类形参的三条旧例补精确 `param-type-mismatch` 回归；`feature.diagnostic-vm` 通过，按 T19 共用类目标相容判定。
- 2026-12-05：复核发现 `noreturn` 阻塞项已由新套件覆盖：普通局部函数、`any` 回调和混合普通/`noreturn` 回调均在返回表处报告 `return-type-mismatch`；更新过期阻塞状态，`feature.diagnostic-vm` 通过。
- 2026-12-05：继续 D3 闭包赋值迁移：跨函数读取捕获局部时合并声明初值和所有函数内赋值来源为 union，包括未调用闭包的写入；旧 `if false` 用例不作为基线。VM、feature 与事实台账测试通过，保留闭包写入导致的既有保守收窄规则。
- 2026-12-05：修复泛型迭代器参数诊断：未实例化泛型形参按显式约束比较，不把泛型名本身当成类型；VM 确认迭代元素为 `Item`、可选字段为 `Uri | nil`，feature 精确断言只在字段实参处报告。迁移回归用括号明确迭代器签名的多返回槽；`vm.evaluation` 与 `feature.diagnostic-vm` 通过，见 T20。
- 2026-12-05：按确认语义修复重载联合参数诊断：当无单个签名接受整个联合时，逐成员检查并要求每个成员至少命中一个重载；`1 | 2` 不报、`1 | 3` 仍报，并保留含 `any` 联合的整体放行。`feature.diagnostic-vm` 通过，见 T21。
- 2026-12-05：按确认策略修复受约束泛型的部分联合推导：推导绑定过滤明确不满足约束的成员，参数诊断仍检查原始联合；普通和变参泛型 VM 回归及 `pairs(table | nil)` 参数诊断通过，见 T22。另确认旧 `pairslib` helper 未括号化迭代器多返回，使 `V` 落入外层返回槽；迁移回归改用 `: (K, V)` 后内层误报消失，旧例保留。
- 2026-12-05：按确认的 VM 边界迁移线程数组逆序读取旧例：跨函数表写入不用于推导空表元素类型，因此未标注版本保留参数不匹配反例；正例显式标注 `thread[]`，VM 验证索引值为 `thread`，feature 验证不误报。未扩展跨函数表副作用追踪，见 T23。
- 2026-12-05：修复嵌套全局函数声明未参与共享环境表求值的问题；通过 `--!include` 最小签名夹具验证 `io.open` 与 `package.searchpath`，判空后的可空返回值通过参数检查，未守卫值和错误实参按预期报告。`feature.diagnostic-vm` 通过，见 T24。

- 2026-12-01：绑定阶段恢复 `LOCAL_LIMIT`，VM.Graph 记录首次超出 200 个同时活跃局部绑定的源码节点；覆盖函数参数、块作用域复用、局部函数及 Lua 5.1/5.4 循环变量槽位。AST `errors` 不接收该诊断，后续诊断层可映射节点范围；当前 LSP 诊断未接入，目标工程基线不可测。
- 本轮：对照线上 v3.19 迁移标签、常量写入和 Lua 5.5 显式全局绑定诊断到 `VM.Graph.bindingDiagnostics`；加入标签后续引用判定和全局具名声明/通配声明优先级。回归见绑定诊断事实台账；LSP 消费仍未接入。

- 2026-11-29：短路读点、条件出口与操作数结果，见收窄事实台账 S9。独立求值与收窄套件覆盖调用跳过及可能执行、循环回边、实际操作数和单返回槽位。目标工程语义诊断未启用，基线不可测。

- 2026-11-29：局部和固定字段的真假分支收窄，见收窄事实台账 S8。[独立收窄套件](../../test/vm/narrowing.lua)和当前全量测试通过；本轮问题面板仅有未改动的 `extendLocals` 返回类型警告。目标工程语义诊断未启用，基线不可测。

- 2026-11-29：稳定局部调用的显式类型断言，见收窄事实台账 S7。[独立收窄套件](../../test/vm/narrowing.lua)验收相容、不相交、合流与写入失效；全量测试通过，本轮范围问题面板 0 条。目标工程语义诊断未启用，基线不可测。

- 2026-11-29：稳定局部调用的真值断言收窄，见收窄事实台账 S6。[独立收窄套件](../../test/vm/narrowing.lua)验收形参位置、正常返回、合流和写入失效；全量测试通过，本轮问题面板 0 条。目标工程语义诊断未启用，基线不可测。

- 2026-11-29：稳定局部调用消费 `---@noreturn` 签名属性，见收窄事实台账 S5。[独立收窄套件](../../test/vm/narrowing.lua)验收稳定别名、重绑和可选调用边界；全量测试通过，本轮问题面板 0 条。目标工程语义诊断未启用，基线不可测。

- 2026-11-29：固定字段判空收窄，见收窄事实台账 S4。[独立收窄套件](../../test/vm/narrowing.lua)覆盖字段键等价、写入和调用失效，目标工程语义诊断未启用，基线不可测。

- 2026-11-29：`vm-local-flow-join` 只保留可到达分支出口共有的局部非空事实，显式 `return` 的路径不参与合流。[收窄套件](../../test/vm/narrowing.lua)和当前启用的全量测试（含事实引用）通过；只读检查 VM 目录及收窄套件的问题面板，Information 及以上 0 条。目标工程语义诊断未启用，基线不可测。

- 2026-11-29：`vm-field-lookup` 将已知键的命中状态与求值完成状态分开。当前启用的全量测试和事实引用校验通过，VM 目录问题面板无结果；目标工程语义诊断未启用，基线不可测。
- 2026-11-29：`snapshot-api-style` 按 Scope 的加载方式建立 `ls.vm`，调整类与内部导出表命名，并补齐VM 的函数注解。当前启用的全量测试（含事实引用）通过，目录夹具改前改后均为 2 个文件、0 条语法错误、3/3 个已完成查询；未扫描目标工程。

- 2026-11-29：`snapshot-code-style` 按本仓库既有写法整理快照生产代码和测试，只改空白。当前启用的全量测试、事实引用校验通过；目录夹具改前改后均为 2 个文件、0 条语法错误、3/3 个查询完成。未扫描目标工程。

- 2026-11-29：`snapshot-module-split` 按发布入口、AST 分析、基础语义和流分析拆分，快照及全量测试沿用原断言。目录夹具维持 2 个文件、0 条语法错误、3/3 个查询完成及 `integer` 返回；改动文件面板为 0 条，目标工程语义诊断未启用。

- 2026-11-29：内置类型表示验收，见求值事实台账 S6。全量回归通过，目录夹具维持 2 个文件、0 条语法错误、3/3 个查询完成及 `integer` 返回；目标工程语义诊断未启用，改前、改后、移除和新增均不可测，未运行目标工程扫描。改动文件面板为 0 条；全仓面板仍有 1628 条存量，抽样包括已移除旧 VM/Node 的类型引用，不混入本轮清理。

- 2026-11-29：局部判空收窄验收，[主规格](../../openspec/specs/snapshot-local-nil-narrowing/spec.md)已同步。真分支读点排除 `nil`、写入失效和保守回退由[独立套件](../../test/vm/narrowing.lua)验证，不混入基础求值。全量回归通过，目录夹具维持 2 个文件、0 条语法错误、3/3 个查询完成及 `integer` 返回；目标工程语义诊断未启用，基线不可测。

- 2026-11-29：命名类型合并验收，新增[合并主规格](../../openspec/specs/luacats-named-type-merging/spec.md)，普通签名复用声明文件的命名类型解析。反向发布、类和别名贡献换代及固定返回中的 `nil` 空槽回归通过。目录夹具维持 2 个文件、0 条语法错误、3/3 个查询完成，返回类型 `integer`；目标工程语义诊断改前、改后、移除和新增均不可测。

- 2026-11-29：LuaCats 普通函数签名（`0c9074a6e`）验收并归档，[主规格](../../openspec/specs/luacats-function-signatures/spec.md)已同步。当前启用的全量测试通过；目录夹具维持 2 个文件、0 条语法错误、3/3 个查询完成。语义诊断尚未接入，未运行目标工程基线扫描。

## 这段时间已确认并修掉的问题（本仓库侧）

- `undefined-field` 误报（目标工程 123 → 105）：**开放表的标记要穿过值合并**。
  未注解的字面量表被 `setDynamic()` 标成开放结构后，只要它后面被写过字段
  （`local t = {}; t.a = 1`），值就会被 `rt.mergeTables` 重建成**一张新表**，
  标记丢失 → `t.b` 又被报未定义字段。修法：`mergeTables` 里只要有一张开放表，
  合并结果也标成开放（`rt:mergeTables`，`script/node/runtime.lua`）。
  回归测试：`test/feature/diagnostic/undefined-field.lua`。

- `redundant-return-value` 误报（目标工程 1 → 0）：`Node.List` 展平元素时，
  内层列表（如 `setmetatable` 泛型返回的第一项）取不到值时会把元素整个丢掉（`values[i] = nil`），
  返回值个数随之被算成 0，于是「函数最多返回 0 个值」这种误报。改成取不到就退回 raw 元素
  （`values[i] = value.values[1] or raw`），个数不再凭空丢失。
- `undefined-field` 误报（目标工程 144 → 123）：**未注解的表字面量是开放结构**，任意具名字段都可能存在，
  不该报未定义字段（`local t = {}` / `local t = { foo = 1 }` 读未知字段、`t:m()` 方法调用、
  先写后读未知字段都一样）；只有 `---@type {...}` 与 `---@class` 这类**注解过的**表才是闭合结构。
  修法：`table` 字面量的 coder 里 `{key}:setDynamic()`，`Node.Table:hasDynamicKey()` 认这个标记
  （provider 已有的「开放结构」出口即生效）；视图不变（别加 `[unknownkey]: any` 字段，那会污染
  `{ insert: 1 }` 这类 view 断言）。回归测试：`test/feature/diagnostic/undefined-field.lua`。

- `undefined-doc-name` 误报（目标工程 3 处 → 0）：
  ① `cats/union.lua` 的 `parseCatDescription` 一遇到 `|`/`&` 就结束描述，于是同行描述里的
  `# Event flags (SELECT_READ | SELECT_WRITE)` 被并进 union，`SELECT_WRITE` 被当成类型名报未定义；
  现在只有**跨行续行前缀**（`---|`/`---&`，即 `|` 前有 `---` 的注释符）才把 `|`/`&` 交还给 union，
  其余一律算描述文本，且 `# desc` 取到行尾（顺带修掉描述被 `|` 截断）。
  ② 反引号里的字面名字（`catid` 的 `asCode`，如 `` `fs.copy_options.overwrite_existing` ``）
  是按文档约定写的字面量，不参与类型解析，不再报未定义。
  回归测试：`test/feature/diagnostic-vm.lua`。

- `missing-parameter` 误报（目标工程 4 处 → 0）：
  ① 末位实参是**多返回值调用**时按展开计数（`f(g())` 实际收到 g 的全部返回值），
  原先只数 `#args` → `converter.position(guide.rowColOf(x))` 被报「requires 2 argument(s)」；
  ② `?` 后缀在 `catarray` 上被丢掉（`coder/cat.lua` 的 catarray provider 没并 `nil`），
  于是 `---@param errs typecheck.err[]?` 的形参被当成必填 → `vm.canCastType(uri, def, ref)` 被报
  「requires 4 argument(s)」；现在 `integer[]?` 的类型是 `integer[] | nil`（顺带修掉 1 处
  param-type-mismatch）。回归测试：`test/feature/diagnostic-vm.lua`、
  `test/coder/type-annotation.lua`。

- `redundant-parameter` 误报：内联 `fun(...)` 出现在**列表项的类型位置**时，它的返回值列表会把外层列表的
  `,` 当成自己的返回值分隔符，于是后面那几项「消失」了。典型是
  `---@overload fun(f: integer|async fun(...):..., index: integer)`（`debug.getlocal`）解析成只有 1 个形参
  → 调用 `f(1, 2)` 被报「expects a maximum of 1 argument(s)」。
  修法（`parser/ast/cats/function.lua`，见「内联 fun 的返回值边界」）：
  ① 裸 `...` 返回值是 spread（原先退化成名为 `...` 的普通返回值），而 **spread 只能是最后一项** →
  列表在 spread 处结束，后面的 `,` 归外层（`...`、`:...R` 两种情况都靠这条修好，与上下文无关）；
  ② 逗号后解析不出返回值时把逗号还给外层（恢复 `lexer.ci`），不再静默吞掉分隔符。
  目标工程 `redundant-parameter` 2 处消失（686 → 684，语法错误仍为 0），
  回归测试：`test/parser/ast/cat.lua`、`test/feature/diagnostic-vm.lua`。

- `missing-return-value` 误报：返回值计数把表达式个数当值个数（`...` 展开/不定长要跳过）
- `Table:onCanBeCast` 与 `Union:get` 互相递归导致栈溢出
- 全局变量在 flow 中的自引用读值（典型：`LOGPATH = LOGPATH and ... or ...`）
- 动态键读取（`t[k]`）的收窄泄漏：不同键共用槽位，假分支收窄成 `false | nil` 污染其他键的读取
- `await-in-sync` 两族误报：① `---@async` 写在 function 上一行且处于实参/表构造位置时没绑到字面量
  （`---@diagnostic` 这类注解此前不进注解组，导致"上一行"判定失准）；② 实参传给 `async fun()` 形参的
  函数字面量应视为异步上下文
- Lua 5.5 命名不定长 `...args`：命名表的元素类型原先恒为 `any`，现跟随 `---@param ... T` / `---@vararg T`
  （`n` 仍固定为 `integer`）；有 `---@overload` 时依旧按重载生成精确表
- 表字面量类型里的可选字段被当成必填：`cattablefield` 生成 `rt.field(key, value)` 时丢了 `?` 标记，
  于是 `{ name: string, converter?: fun(...) }[]` 这类注解在「缺失可选字段」时报 `assign-type-mismatch`
  （目标工程 `script/config/env.lua:14` 就是这条，把注解改成 `converter?` 也没用，因为标记本身丢了）。
  现在 `rt.field(key, value, true)` 会把 `nil` 并进字段值，缺失的可选字段不再报错；非可选字段缺失仍报。

- `param-type-mismatch` 一族误报（目标工程 636 → 537，p-t-m 364 → 270，need-check-nil 68 → 63）：
  **字段读取的收窄值要跟基变量的 flow 值走**。`---@type T?`（或返回 `T?` 的调用初值）的局部被
  guard 收窄成非 nil 后，读它的字段仍按注解推导：`(T?):get(field)` 把 nil 成员那份 nil 一起算了进来，
  于是 `state.ast` 被当成 `{} | nil`（`guide.eachSourceType(state.ast, ...)` 就是这一族，约 100 处）。
  修法（`script/node/tracer.lua`）：
  ① 新增 `W:deriveFieldValue(id)`：按 `parentMap` 用**基变量的 flow 值**派生字段值（基变量已被收窄）；
  ② `W:traceRef` 在派生值不含 nil 时改用它（仍带 nil 不采纳，避免把更含糊的值引进来）；
  ③ 调用收窄/向上传播这几处从栈上取字段值的地方改用 `W:getFieldNarrowValue(id)`（栈上没有时派生），
  否则 `assert(x.a)`、`if f(x.a) == 1` 这类收窄会因为栈上没有该字段的值而整个跳过。
  派生值**不写回收窄栈**：字段读取的记忆值会掩盖基变量后续的重赋值。
  回归测试：`test/node/tracer.lua`（`A | B` 注解 + flow 收窄为 `A` → `x.a` 得 `string` 而非 `string | nil`）。
  遗留：目标工程因此多出 1 处 `script/vm/node.lua:351`（`---@cast c -vm.global` 后 `removeObject(c)`）——
  把 `c.cate` 的「联合冗余 nil」去掉后，`c.cate == 'type'` 的向上传播不再排除 `vm.global` 成员。
  值本身更准，问题出在收窄传播链上；根因是**`---@cast` 在这个分支里根本没实现**（见「已知未决」）。

- `param-type-mismatch` 误报（目标工程 537 → 527，p-t-m 270 → 261，need-check-nil 63 → 62）：
  **谓词调用不该把实参收窄成含 nil 的形参变量**。`if not config.get(uri, 'k') then return end` 这类写法，
  被调函数形参可选（`---@param uri uri?`）时，调用收窄会把实参换成「形参注解变量」（view `uri | nil`），
  于是之后的读取都多出一个 nil（目标工程 `provider.lua` 的 `local uri = files.getRealUri(...)` 一族 9 处）。
  修法（`script/node/tracer.lua`）：
  ① `isNilValue` / `isDefinitelyNotNil` 先展开变量包装（新增 `resolveNarrowValue`）——
  原来的判定只看 `type`/`union`，收窄结果包成 `variable` 时根本看不到里面的 nil；
  ② 判定实参是否「确定不是 nil」改用 `argValue:simplify()`：`local uri = f()` 这种实参的值本身是
  调用的返回值（`select`），不展开就判不出非 nil，整条守卫等于没生效。
  回归测试：`test/feature/diagnostic/param-type-mismatch.lua`（形参可选 + 调用取值的局部 + guard）。

- `param-type-mismatch` / `return-type-mismatch` 误报（目标工程 527 → 514，p-t-m 261 → 250，return 23 → 21）：
  **`---@cast` 在这个分支里原本没实现**，现在按位置的收窄补上了。目标工程 75 处 `---@cast`
  （绝大多数是不带 op 的断言，如 `---@cast source parser.object`、`---@cast c vm.global`）之前完全没生效，
  只能靠前后条件的收窄链碰运气。做法：
  ① parser：`parseCatStateCastItem` 里 `local exp = self:parseCatExp()` 是**影子变量**，外层 `exp` 永远是 nil
  （`item.type` 拿不到类型）——去掉 `local`；
  ② coder：`catstatecast` 用 `coder:compileToPrelude(item.type)` 把类型值编译到**文件前导区**
  （cast 常在分支里，落在分支里的赋值可能根本没执行，而 walker 走整条 flow 都会读到它），
  再发一条 flow 指令 `{'cast', varId, op, typeKey, isOptional}`；
  ③ tracer：`W:traceCast` 对**当时的** flow 值应用——不带 op = 断言（直接用注解类型）、
  `+T` = 并入、`-T` = **按同名去掉成员**（不能按 `canCast`，那会把 T 的子类连坐去掉：
  `---@cast p -fs.path` 时 `fs.dummy` 继承 `fs.path`，应当保留）、`?`/`-?` = 并入/去掉 nil。
  形参在函数 flow 里没有 `var`（赋值记在闭包外层），此时只支持不带 op 的断言。
  回归测试：`test/feature/diagnostic/param-type-mismatch.lua`（断言 + `-T` 保留子类两条）。
  else 分支的 cast 归属问题已修（见「已知未决」），`vm/node.lua:351` 现在卡在**值被物化成表**上。

- `undefined-field` 误报（目标工程 514 → 491，undefined-field 105 → 82）：
  两个来源一起修（`script/node/variable.lua`、`script/node/table.lua`）：
  ① `Variable:get` 的循环守卫（`_getVisiting`）把「自引用/循环求值」当成 `exists = false`，
  消费方（undefined-field）于是认定字段**不存在**；改成 `ANY, true`（值不可判定，不代表字段不存在）。
  目标工程 `parser/compile.lua` 里 `local loc = locals[n]` 之后读 `loc.const` 一族（20+ 处）就是它。
  ② `Table:get` 的**字面量键**分支只跳过 `unknownkey` 字段，而 `X[表达式] = v` 这种动态键写入在运行期
  会把键**求值**（`#list + 1` → `value 1`、`op.add<...>`），字面量读取因此命中这些记录 →
  字面量读取只匹配字面量/类型键字段。
  遗留（下轮）：`Table:get` 的 `valueMap` 分支返回的是**字段记录**而不是字段值，definition 等功能
  依赖这一点（去掉就会让 `t.x` 找不到定义），所以这次没动；纯值消费方（tracer 的字段派生等）
  拿到的仍是 field 节点。要把这条理顺，得先让 definition 一侧改走 `fieldMap`/`valueMap`。
  这两个改动没找到能钉住的最小用例（同形状在测试 harness 里不报，目标工程那份依赖上下文），
  回归以目标工程扫描为准（`parser/compile.lua` 一族）。

- `undefined-field` 误报（目标工程 457 → 449，undefined-field 69 → 62、p-t-m 233 → 232）：
  **读取本身创建的子变量不是「字段写记录」**。`local t = {}; local w = t[1]` 这种开放表上的字面量键读取，
  coder 会生成 `r[t]:getChild(1):shadow()`，于是 `t.childs[1]` 出现一个只有 `childs`、没有 `assigns` 的
  子变量；`Variable.childsValue` 原先按 `var.assigns or var.childs` 判定，把它当成写记录，
  `t` 的值里就多出一个「值=该变量自己」的字段记录，读取时又经 `parentFieldValue`/`valueMap`
  绕回同一条记录 → 派生值既是字段记录又是自引用变量 → 下游（`w:match`）读不到字段就报未定义。
  修法（`script/node/variable.lua`）：`childsValue` 改为「该子变量自身或其后代有赋值才算写记录」
  （`hasAssignedField`，带 visited 防自引用环）。嵌套写入的中间层（`t.a.b = 1` 的 `t.a`）因后代有赋值仍然保留；
  读取创建的子变量不再进类表，开放表的任意键读取回落成不可判定值（ANY）。
  回归测试：`test/feature/diagnostic/undefined-field.lua`（读取不报 + 写入/嵌套写入仍是已知值两条防假绿）。

- `param-type-mismatch` 一族误报（目标工程 449 → 429，p-t-m 232 → 217、undefined-field 62 → 59、
  need-check-nil 58 → 57、return 21 → 20）：**泛型 for 的第一个控制变量在循环体内恒非 nil**。
  迭代器返回 `T?`（如目标工程 `files.eachFile` 的 `---@return fun(): uri?`）时，`for uri in files.eachFile(...)`
  的循环体内 `uri` 仍带 nil，于是 `furi.decode(uri)` 一族被报「Cannot assign `uri | nil` to parameter `uri`」。
  做法（新指令，落在新的 tracer 路径上，没动 flow/branch）：
  ① `script/vm/coder/tracer.lua` 新增 `appendNonNil` / `appendNonNilEnd`（发 `{'nonnil', id, alias}` /
     `{'unnonnil', id}`）；
  ② `script/vm/coder/block.lua` 的 `for` provider：`in` 型循环在控制变量赋值之后、循环体之前发 nonnil，
     循环体之后再发 unnonnil（第一个控制变量才收窄，第二个（`for k, v` 的 v）可以是 nil，不收窄）；
  ③ `script/node/tracer.lua` 的 `traceUnit` 处理这两条：nonnil 走 `traceByValue(ref, rt.NIL, revert=true)`
     （只去 nil，**不**按 truthy 去 false——`for x in f()` 里 x 可以是 false），并记下原值；unnonnil 还原。
  用 `rt.NIL` 而不是 `rt.TRUTHY` 是关键：`false` 不会终止循环。
  回归测试：`test/node/tracer.lua`（nonnil/unnonnil 前后两次读取）、
  `test/feature/diagnostic/param-type-mismatch.lua`（第一个变量不收窄后报错、第二个变量仍报错）。

- `need-check-nil` / `undefined-field` 一族误报（目标工程 418 → 400：need-check-nil −7、undefined-field −11，
  文件数 71 → 69）。两处独立成因，都在本仓库侧：
  ① **间接窄化不能写「无信息」的结果**（`script/node/tracer.lua` 的 `W:traceTruthy`）：
     `local t, k, isarray, lastpath = query(...)` 这类**同一次调用的多个返回值**互相 link，
     对其中一个做真值判断时，会把其他返回值也过一遍 `narrowCall{mode='match'}`。
     多个返回值彼此独立时（`---@return table?, string?, boolean?, string?`）该 narrow 会退化成
     「等于原值」甚至 `never`，写回槽位就**覆盖掉已有的守卫收窄**（`if not t then return end` 收窄出的
     `table` 被 `table | nil` 顶掉），字段读的派生值因此掺回 nil（`t.v` → `any | nil`），
     下游 `t.v[k]` 报 need-check-nil（目标工程 `json-edit.lua:628,629,633,662,666,705` 即此族，
     探针 `tmp/probe-guard7`）。
     判据：拿「实际写进 current 的那一侧」与当前值比较，`otherValue:canCast(结果)` 成立（老值已满足新值，
     等于没信息）或结果为 unknown 时不写。**注意**：完全关掉这段 link 传播还会**暴露**另一族
     （`tmp/probe-typeformat`：未知模块返回值的字段读被 `never` 掩盖），所以判据要收窄到「无信息」，
     不能整体禁用。
  ② **`undefined-field` 要按「有效值」判 nil/never**（`script/feature/diagnostic/providers/undefined-field.lua`）：
     原先只看 `node.kind == 'type'`，而 `local a, b = f()` 里第 2 个返回值是 `select` 包裹的 `never`
     （载体 kind 是 `select`）→ 漏判 → 报未定义字段。改成先 `node:simplify()` 再判 nil/never
     （函数没有对应返回值、跨文件未知模块等情形，字段存在性本就不可判定）。
  回归测试：`test/feature/diagnostic/need-check-nil.lua`（多返回值 + 守卫 + 动态键字段读，
  关掉判据会失败）、`test/feature/diagnostic/undefined-field.lua`（多返回值/未知模块 + 真未知字段对照组）。

- **`C stack overflow`（编辑器实测报错，和上面那轮改动无关）**：`log/service.log` 里
  `[error][script\luals.lua:55]<master>: C stack overflow`，出现在**编辑器**启动后约 20 秒的
  **全工作区诊断**（`feature/diagnostic/scope.lua:54`）里，紧跟目标工程 `script/parser/compile.lua`
  的 publishDiagnostics；命令行 `--test project.external-diagnostic` 扫同一个工程**不触发**
  （并发/重入深度不同，命令行侧更浅）。
  栈（`skipping 1996 levels` 那段的端点）：
  `undefined-field.lua:50 getNode` → `variable.lua:943`（`Variable.value` 里 `tracer:trace()`）
  → `tracer.lua:303 traceBlock` → … → `intersection.lua` 的 `values`(47) / `value`(141) / `hasGeneric`
  三者互递归；再往后（param-type-mismatch 那条链）也是同一族。
  **根因**：`buildValues` 里遇到 union raw 就 `rt.intersection(parts)` / `rt.union(newValues)`
  **造新对象**（`script/node/intersection.lua:87-97`），每层对象身份都不同，于是
  `self.value = rt.NEVER`（`Intersection.value` 的在算标记）和 `Field.hasGeneric = false`
  这类「同对象在算」标记都挡不住 —— 类型图无限增长。
  **修法（本轮）**：给 `Intersection` 的 `values` / `hasGeneric` 加**深度护栏**：
  `DEPTH_LIMIT = 64`，计数挂在当前 `Task` 上（`ls.util.weakKTable` 弱键，避免跨请求泄漏/常驻），
  无 Task 时退回模块级计数；超限分别返回 `{ rt.ANY }` / `false`，并节流（5s）`log.error` 一条带栈的信息
  （栈里能看到真实环路，便于后续查根因）。选 64 的理由：实测溢出的环路约 1000 层级别，
  护栏在 64 层就收敛，离 C 调用上限还有几十倍余量；而合法类型嵌套远不到 64。
  **验证方式**：编辑器里 `lua.stopServer` + `lua.startServer` 重启 LS 看 `log/service.log`
  （改前 15:18 / 15:32 / 15:37 三次会话各 `C stack overflow`；改后 15:55 会话 0 次 + 3 条护栏日志）；
  `--test node` / `--test feature` 全绿；目标工程扫描仍 401 且命令行侧不触发护栏（结果无变化）。
  **排除了本轮改动**：把 `traceTruthy` 的 link 传播整块 `if false`（回到改动前行为）重启 LS 仍崩，
  且崩的帧是原始行号 → 与本轮 tracer/provider 改动无关。
  **仍未解（已根治，2026-09-18 第二轮）**：无限增长的真身是 `buildValues` 的 union 分布
  遇循环回边/泛型解析造出的**无限新树**（每层新对象，非同一对象环），深度爬升几乎全在
  `hasGeneric` 帧。根治：`values`/`hasGeneric` 两 getter 各挂结构化签名在算集
  （变量取 key 名、call 取 head/参数数、其余取身份），命中即收敛（values→`{}` 丢弃递归分支
  ≈ 最小不动点，hasGeneric→`false`），深度护栏保留兜底。验证：编辑器 0 次 overflow、
  环在深度 2~6 截断；`--test node`/`--test feature` 全绿；目标扫描 401 不变。
  回归：`test/node/intersection.lua`。更深根因：tracer 求值非只读（`setCurrentValue` 在求值中途
  flush 缓存导致反复重算新对象），属 tracer 层独立任务；结构化签名的已知边界是对
  「同名变量/同形调用在一次求值内合法嵌套」会误判为环（软化不崩溃）。
  `.agents/skills/luals-server-dev/references/known-issues.md` 已于 2026-09-18 清空；
  清空前入库的旧条目（meta 忽略项、类型求值无深度守卫、2026-08-28 truthy/falsy 环）
  见 `git log -p -- .github/skills/luals-server-dev/references/known-issues.md`。
  同轮（2026-09-18）写入该文件的两条护栏/根治条目未入库即被清空，其要点即本文以上内容。

## 2026-09-18（第三轮）：meta 括号类型语法 + 扫描内存爆炸

**背景**：编辑器在目标工程 `meta/template/basic.lua:292` 报 `miss-symbol`（`Missed symbol \`)\`.`）。

- **语法已修（提交 `13f4e624e`）**：`(fun(t):((fun(t,k,v):any,any),any,any))|nil` 现在可解析。
  改法是 `script/parser/ast/cats/exp.lua` 的 `parseCatParen` 在解析内部表达式时清空
  `catInListValue`——括号自成一层，括号内联 `fun` 的无括号返回值独占 `,`，不再让给外层列表。
  结果：外层 `fun(t)` 3 个返回值（首个是内层带 2 个返回值的括号分组）。回归在
  `test/parser/ast/cat.lua`（同时钉住 `table|fun(t,k,v)` 的无返回值写法）。
  「参数不写类型视为 any」原本就成立：`script/vm/coder/cat.lua:496` 对无 `value` 的形参编译 `rt.ANY`。
- **仍缺**：`meta/template/{io,os,debug}.lua` 的 `---|>"r"` / `---|+"n"` 报 `miss-cat-name`（未实现）。
- **内存爆炸定位（未解决，已记入 known-issues）**：命令行扫整个目标工程 `meta/`（968 文件，
  其中 191 个在 `meta/default utf8/`）把机器内存吃光。根因是单文件
  `meta/default utf8/CS.lua`（659KB，Unity+NGUI 绑定）在**加载/索引阶段**无界增长：
  前缀 250 行 82MB → 268 行 126MB → 269 行 651MB → 600 行 >5GB。不是死循环，是跨类传递解析的
  规模效应（删掉该类 7 个 `UIScrollView.*` 自引用字段后 619MB → 225MB；手工合成不复现）。
  注意 `test.lua` 的内存护栏默认上限 10GB，太高；批量扫描要显式 `--mem-limit=2`，
  且**不要并发跑多个扫描**（本次就是并发 + 10GB 上限把机器吃光）。
  测量脚本落在 `tmp/`（`scan-guard.ps1` 看门狗、`prefix-sweep.ps1`、`variant-scan.ps1`、`cs-shrink.ps1`），
  工作流已写进 skill 的 `references/workflow-and-style.md`。
- **旁证**：目标工程正常扫描（456 文件，meta 被其 `.luarc` 忽略）仍是语义诊断 401 处 / 69 文件，
  与上一轮一致。

## 2026-09-20：parser 注释重复解析（内存爆炸真因）+ 内存护栏覆盖 worker

**背景**：上一轮把「扫 meta 目录吃满内存」定位到 `meta/default utf8/CS.lua` 的加载阶段，本轮继续挖根因。

- **真因（已修）**：不是 node/tracer 的类型求值，而是 **parser 里同一位置的注释被反复解析**。
  解析注解时 `parseCatUnion` 等会 `skipSpace` 跨行看到后面的注释 → `skipComment` 重新解析它并再次
  塞进 `curBlock.delayComments`；每条语句后又跑一次 `parseDelayedComments`，队列反复膨胀，
  `ast.comments` 从应有的 ~239 涨到 **545519**（同一条注释被解析 361 次）。
  触发形状需要 `---@source` 这类**未知注解** + 连续 `--` 注释块 + 类/字段注解 + 语句交替。
- **修法**：`script/parser/ast/ast.lua` 的 `skipComment` 按注释起始位置去重（`self.parsedComments`），
  重复遇到时短注释直接 `moveTo(finish + 1)`（与 `parseShortComment` 落点等价）跳过。
- **实测**：该文件解析 0.82s / +17.6MB（修复前 >10GB、269 行前缀 1.87s/651MB）；
  `meta/default utf8` 整目录 191 文件扫描：修复前 9s 内被 3GB 护栏杀掉 → 修复后 98s 完成、峰值 1745MB。
  回归在 `test/parser/ast/cat.lua`（注释数断言）。排除项：目标工程 456 文件扫描仍是 401 处诊断。
- **内存护栏**（`script/tools/mem-guard.lua`，见 skill）：钩子只对设置它的线程生效，所以
  `coroutine.create/wrap` 会被包装以把钩子挂到新协程；`bee.thread` 工作线程是独立 Lua 状态，
  由 `script/async/worker.lua` 在测试模式把 `memLimit` 传进 worker 选项、`worker-init.lua` 各自装一份。
  实测 10 个 worker 全部 `enabled=true`；`--mem-limit=0.5` 扫 600 行前缀时在 master 触发并退出。
  另外 `test.lua` 的 bootstrap 已包 `xpcall`，避免入口早期抛错导致 `eventLoop.stop()` 不执行而挂住进程。
- **新待办**：批量扫描时 worker 编译 `UnityEngine.lua` 会抛 `Source is nil`（单独扫不复现），
  该文件因此没被索引，已记入 known-issues。

## 2026-09-20（第二轮）：残缺下标注解导致整文件不被索引

- **现象**：扫 `meta/default utf8`（191 文件）时 worker 报 `Source is nil`，该文件（`UnityEngine.lua`）
  完全没被索引；master 侧表现为 `attempt to index a nil value (local 'result')`（`coder:makeFromFile`）。
- **机制**：文件里有 C# 生成工具写出的 `---@param results float[*,*]`（7 处）。`parseCatIndex` 里
  `index.index = parseCatExp(true)` 解析 `*` 失败（只记 MISS_CAT_NAME），却仍产出 `index = nil` 的
  `catindex` 节点 → coder 的 `catindex` provider `compile(source.index)` 抛 `Source is nil`
  → 整个 makeCode 请求失败 → 该文件零节点（静默失效）。
- **修法**：`parseCatIndex` 先解析下标、成功后才创建节点；下标解析失败时按**数组**处理
  （产出 `CatArray` = `{[integer]: T}`，`float[*,*]` 等价于 `float[]`），错误照常上报。
  数组语义按约定统一为「默认无 nil 元素」：`T[]` 取值得到 `T`，只有显式 `T?[]` 才需要 nil 检查
  （已写进 skill 的 `architecture.md`「类型语义约定」）。
- **验证**：整目录扫描不再出现 worker 编译失败；新增回归 `test/coder/type-annotation.lua`
  （断言 `X` 为 `fun(results: float)`）与 `test/parser/ast/cat.lua`（断言无 `catindex` 节点），
  两者在还原修复后都会失败（coder 侧正是 `Source is nil`）。
- **另**：目标工程扫描仍为 401 处 / 69 文件；`pub.lua` 那批 `need-check-nil` 属目标工程自身
  `m.publicQueue = {}` / `m.privateQueues = {}` 缺注解（`queue[i]` 于是为可选），不是我们的误报。

## 2026-09-20（第三轮）：`Lua.diagnostics.ignoredFiles` / `libraryFiles` 落地

**问题**：编辑器里 `meta/template/basic.lua` 报 `duplicate-doc-param`——用户问「这个文件怎么没有被默认忽略掉」。

- **原因**：目标工程 `.luarc.json` 其实已经写了 `workspace.ignoreDir = ['/meta']` 和
  `diagnostics.ignoredFiles = 'Disable'`，但本仓库的 `ls.feature.diagnostic` 只读了
  `Lua.diagnostics.enable` / `enableScheme` / `disable`，**没有实现文件级开关**
  （`ignoredFiles` / `libraryFiles` 两个配置项在 `script/config/template.lua` 里有，却没有消费者），
  于是被 ignoreDir 命中的文件照样出诊断。
- **修法**：`ls.feature.diagnostic` 入口按文件过滤——`scope:findRoot(uri).kind == 'library'`
  走 `libraryFiles`，`scope:isIgnored(uri)` 走 `ignoredFiles`；取值 `Enable` 总是诊断、
  `Opened`（默认）仅在 `document.file:isOpenedByClient()` 时诊断、`Disable` 一律不诊断。
  `script/scope/scope.lua` 顺带抽出 `Scope:findRoot(uri)`（`isIgnored` 复用）。
- **验证**：当时的配置用例用 stub root glob 模拟被忽略文件及 `kind='library'`，还原实现后
  该用例报 `expected 0 diagnostics, actual 2`；当前回归在 `test/feature/diagnostic-vm.lua`，
  使用真实 root 与忽略规则；
  `--test feature/node/parser/coder/tools` 全绿；目标工程扫描仍 401 处 / 69 文件。

- **目标工程修正（2026-09-20）**：`script/core/code-lens.lua` 面板 3 条 `param-type-mismatch`
  （62 / 70 / 108）属注解写宽，不是我们误报：`codeLens.resolving.source` 标成可选（但唯一构造点
  `collectReferences` 总是给值）、`codeLens.state` 未声明为必需（`init` 里判空后即认为存在，
  `collectReferences` / `resolveReference` 直接用）。改法：`source` 改必填、`codeLens` 增
  `---@field state parser.state`，`init` 改成先取局部 `state`、判空后再 `self.state = state`。
  复扫目标工程：401 → **398**（该文件 0 条），编辑器面板同步为 0。

## 2026-09-20（第四轮）：显式标注上的「允许逆变」

- **背景**：`script/core/color.lua:10` 报 `assign-type-mismatch`（`parser.object | any` → `string`）。
  类型来源是目标工程自己的注解 `script/parser/guide.lua:80` 的 `---@field [integer] parser.object|any`
  ——即 `source[1]` 本身就是 `parser.object | any`。
- **结论**：按用户口径「手动标注类型时允许逆变」：`X | any` 等价于 `any`，可赋给任何显式标注的类型。
  实现放在 `assign-type-mismatch` provider 内（`hasAnyMember`，含 `actual:simplify()` 后的联合体），
  **不动** `Node.Union:onCanCast`——A/B 实测全局放宽会把目标工程诊断从 398 推到 415
  （+26 处新误报，多为 `any | nil` 之类），因为 `canCast` 还被收窄与表结构兼容复用。
- **验证**：目标工程 398 → **396**（`color.lua:10` 与 `sign.lua:104` 两处消失，新增 0 处）；
  编辑器 `lua.stopServer` + `lua.startServer` 后面板该文件归零；`--test feature/node/parser/coder/tools` 全绿。
  另外给诊断 harness 的断言消息补了实际诊断的 message（`test/feature/diagnostic/init.lua`），
  失败时不再只能看到 code 列表。

## 2026-09-20（第五轮）：未知调用的多返回值不该给 never

- **问题**：`script/cli/doc/init.lua:167` 的 `local ok, outPaths, err = dirty_export.serializeAndExport(...)`
  （`dirty_export` 是 `---@return table`，字段为 any）里 `ok` 是 `any`，但 `outPaths` / `err` 是 `never`。
  期望三个位置都是 `any`。
- **根因**：`matchedFuncs` 为空时 `Node.FCall:returns` 返回单个 `any`；而 `Node.FCall:select` 直接委托给
  `Node:select` 基类，基类只认位置 1（`key == 1` 返回自身），其余返回 `never`。
- **修法**：`Node.FCall:select` 在 `#self.matchedFuncs == 0` 时，任意位置都返回 `returns`（即 any）；
  已知函数仍走 `returns:select(key)`。不动 `Node:select` 基类（`local a, b = 1` 那类单值赋值仍在议，
  现在第二位给的是 `never` 而不是 `nil`，属独立小问题）。
- **验证**：`test/coder/multi-return.lua`（any 调用 + `---@return table` 模块字段调用，两个用例断言
  三位都是 `any`；还原修复后报 `expected: any, actual: never`）；编辑器重启 LS 后 hover 出
  `local outPaths: any` / `local err: any`；目标工程扫描仍 396 处 / 67 文件（分项一致，无副作用）。

## 2026-09-20（第六轮）：右值不足时多余变量应为 nil

- **问题**：`local a, b = 1` 里 `b` 读出来是 `any`（`local x, y, z = f()` 的 any 调用已在上一轮修好，
  这轮是「右值个数不足」的单值赋值）。
- **根因**：`script/vm/coder/state.lua` 的 `localdef` provider 对没有对应右值的变量
  `coder:compileAssign(var, i)`（不给值）→ 该变量没有任何赋值，读取时落到猜测值 `any`。
  而 `assign` provider（`a, b = 1`）那边本来就会 `compileAssign(exp, i, 'rt.NIL', false)`。
- **修法**：`localdef` 在有右值、但变量数多于右值数时，给多余变量赋 `rt.NIL`
  （`local a, b = 1` → `b = nil`；`local a, b = f()` 走解析器造的 `Select`，不受影响）。
  **`local x`（完全没有初始值）保持旧行为**：给它赋 nil 会牵动「nil 变量上的字段写」推断
  （`local mt; mt.__index = mt; function mt:m() end` 的 method 解析会挂，`test/feature/definition/special.lua`
  与 `test/coder/flow.lua` 都依赖旧行为），属另一处待修语义。
- **验证**：`test/coder/multi-return.lua` 新增两个用例（见 Git 提交 `3450753ff`，现迁至 `test/vm/coder.lua`；`local a, b = 1` → `1` / `nil`；
  `local a, b, c = 1, 'x'` → `1` / `'x'` / `nil`）；`--test coder/feature/node/parser/tools` 全绿；
  目标工程扫描仍 396 处 / 67 文件（分项一致，无副作用）。

## 2026-09-21：按返回值相等反推实参类型时不得比实参更宽

- **问题**：`script/provider/diagnostic.lua:257` / `267`（`if not files.isOpen(uri) then`）报
  `Cannot assign `uri | nil` to parameter `uri``——`uri` 是形参且注解为必填 `uri`，读值却被染上了 nil。
  同族的还有 `files.lua:948` / `workspace.lua:196` 等 `scp.uri and furi.decode(scp.uri)`（未修，属另一机制）。
- **定位方法（可复用）**：先用 `--test project.external-diagnostic` 拿到样本，再在 tracer 里临时打点——
  `W:traceRef` 打印 `self:getValue(id)` 的初值、`W:setValue` / `W:setNarrowResult` 打印写入值与 `debug.traceback`
  （按目标变量 id 过滤，如 `uri@245:24`）。打点显示写入者是 `traceCallEqual`：`status == 'Opened'`
  经 `varLinkMap` 反查到 `config.get(uri, 'Lua.diagnostics.libraryFiles')`，再用**形参类型 `uri?`**
  反推实参 `uri`，把 `uri | nil` 写进了收窄栈。
- **修法**（`script/node/tracer.lua` 的 `traceCallEqual`，两道约束）：
  ① 反推结果必须能 cast 到实参自己的类型（`self.map[argAlias]:getExpectValue()`），否则退回实参自己的类型；
  ② 实参已「确定不是 nil」时（`isDefinitelyNotNil`），按同名去掉反推结果里的 nil（`removeMemberByName`），
  与 `traceCallTruthy` 里既有的同款护栏一致。两道约束各自有回归用例。
  **`ownType` 为 `any`/`unknown` 时两道约束都不生效**：`type(x) == 'string'` 一族正是靠这里的反推收窄
  （`test/coder/flow.lua` 的 `--!include type` 用例），不能一刀切掉。
- **试过但放弃的变体（记录以免重走）**：
  - 「实参无类型信息（`finalValue()` 是 any/unknown）就完全不反推」：能多修 3 处
    （`vm/operator.lua:199/205/223`，实参是 `parser.object|any` 字段，属另一问题的另一种表现），
    但会打掉 `type(x) == 'string'` 的收窄（`test/coder/flow.lua:584` `expected: string, actual: any`）→ 放弃。
  - `W:traceIf` 的合并：把「以 return 结尾分支」的 `otherSide` 从「每个 id 一个栈」改成「整体一个栈」、
    或合并时用外层值补缺失项——目标工程扫描**零差异**（396 不变），且第二种会给
    `hover/description.lua:23` 引入一条 need-check-nil → 两者都放弃，只保留 `traceCallEqual` 的改动。
- **验证**：目标工程 396 → **388**（移除 8 处、新增 0 处）：
  `provider/diagnostic.lua:257/267`（本题）、`vm/function.lua:400`（`if not args or not funcs then return end`
  之后仍按 `args?` 判 nil）、`vm/type.lua:797/800/804/813/822`（`uri` 形参被反推成 `vm.infer`）。
  `--test`（全量）全绿；回归 `test/coder/narrow-branch.lua`（两个用例在还原修复后分别报
  `expected: string, actual: string | nil`）；编辑器问题面板（本仓库，`minSeverity=information`）0 条。
  顺带删掉 `test/project/external-diagnostic.lua` 里遗留的 PARAMDEF 调试块。
- 新条目已写进 skill 的 `references/architecture.md`「类型语义约定」。

## 2026-09-21（第二轮）：短路/比较表达式的操作数边界（试过，未落地）

**目标**：修掉 `scp.uri and furi.decode(scp.uri)` 一族（`files.lua:948`、`workspace.lua:196`、`require-path.lua:81`、
`provider.lua:1565`，形参注解可选时 `and` 右侧的读取没被真值收窄后的 `uri | nil` 误报）。

**根因**：`and`/`or`/比较节点的 flow 把**左右操作数各自的条目平铺在同一个节点里**
（`{'and', ref<left>, ref<left.field>, ref<right>, ref<right.field>}`），
walker 只能按位置猜操作数（`traceAnd` 用 exp[2]/exp[3]，比较用 exp[n-1]/exp[n]），
操作数有多条条目（`a.b`、`a.f()`)时两侧就串位；而且**值位置**的 `and`/`or` 在 `traceUnit` 里
只做「遍历条目」，完全不做真值收窄，所以右侧的读取拿不到左侧的收窄值。

**做过的改动（已全部还原）**：
1. coder 在左右操作数之间插 `{'right'}` 标记（`script/vm/coder/exp.lua` binary provider），
   walker 侧 `findRightMarker`/`findOperands`/`traceOperand` 按标记切分操作数；
2. `traceUnit` 的 `and`/`or` 分支改调 `traceAnd`/`traceOr`（新增 `mergeResult=false`：值位置不把收窄合并回外层栈）；
3. 比较分支（`==`/`~=`）同样按标记取左右操作数；
4. 顺手试过两个护栏：`traceCallTruthy` 里「两侧都推成 never 就不写」、
   `seedOpposite` 里「不继承 any/unknown/never/truthy 这类无信息值」。

**实测（目标工程语义诊断总数，基线 388）**：
- 只做 1：381（移除 19 / 新增 12，新增多为 `and` 右侧字段读取被垫成 `truthy`/垃圾值）；
- 1+3：377（移除 19 / 新增 8）；
- 1+3+4（never 护栏）：375（移除 19 / 新增 6）；
- 只做 3 + never 护栏（不做 1）：382（移除 11 / 新增 5）；
- 只做 never 护栏：390（移除 0 / 新增 2）→ **单独也是负收益**；
- `seedOpposite` 里跳过无信息值：447（+72，会把 `if not x or x.f` 一族的空值收窄全丢掉，
  大量 need-check-nil/undefined-field 回归）→ 立刻放弃。

**结论**：方向是对的（左侧收窄确实该垫给短路右侧），但「操作数边界 + 收窄值沿用」会连带改变
大量既有收窄结果：残留的新增误报都属「读取被染成不属于自己声明类型的垃圾值」族
（`vm/compiler.lua:272/1051/1305`、`parser/compile.lua:3697`、`plugins/ffi/c-parser/c99.lua:66`、
`plugins/ffi/cdefRerence.lua:24`），要根治得先给「收窄结果必须与实参/变量自己的类型相容」立一条
统一约束（`never:narrow(X)` 会返回 `X`、`any` 上的真值收窄只得到无成员集的 `truthy` 标记，
都是污染源）。收益（19 处误报）不足以抵掉 6 处新误报与这套改动的回归面，因此本轮**不落地**，
先把结论留在这里，等有精力做统一约束时再一起上。

## 2026-09-22：收窄支持 `goto` / `break` / `continue` 结尾的分支

- **问题**（用户报的面板条目）：`script/core/completion/auto-require.lua:83`
  `local targetSource = m.getTargetSource(targetState)` 报
  `Cannot assign parser.state | nil to parameter parser.state`——前面就是
  `if not targetState then goto INNER_CONTINUE end`，跳走的分支没有落到 if 之后，
  守卫后的 `targetState` 仍被算成 `parser.state | nil`。
- **根因**：parser 只在块尾是 `return` 时记 `block.returns`，coder 也只在 `child.returns` 时给分支打
  `'return'` 标记（tracer 据此把该分支当 `terminated`，合并时只取它的 `otherSide`）。
  `goto` / `break` / `continue` 结尾的分支没这个标记，于是被当成「会顺序落到 if 之后」，
  收窄结果与另一侧一起并成 `T | nil`。
- **修法**（三处，链路很薄）：
  1. `script/parser/ast/block.lua`：块尾是 `goto` / `break` / `continue` 时记 `block.exits = true`
     （`returns` 保持原语义，两者互斥）；
  2. `script/vm/coder/block.lua`：if 分支的 tracer 标记改成
     `child.returns and 'return' or (child.exits and 'exit') or false`；
  3. `script/node/tracer.lua`：`traceIfChild` 把 `'exit'` 与 `'return'` 一视同仁地当 `terminated`。
- **验证**：目标工程 388 → **377**（移除 16 / 新增 5，新增全部是下面记录的那一族：由这次改动暴露、
  待统一约束修）。移除的 16 处集中在 `auto-require.lua:83/114/138`、`param-type-mismatch.lua:161`、
  `provider/diagnostic.lua:106`、`utility.lua:1440`、`vm/compiler.lua:1480`、`vm/node.lua:251`、
  `vm/sign.lua:223/229`、`test/full/self.lua:46/69`、`cpp.lua:247/251/256`、`completion.lua:356`
  ——都是「`goto` / `break` 守护后实参仍带 nil」的误报。
  `--test`（全量）全绿；回归 `test/coder/goto-narrow.lua`（5 个用例，还原修复后第 1 个
  就报 `expected: string, actual: string | nil`）与 `test/feature/diagnostic/param-type-mismatch.lua`
  末尾两个用例（goto 守护 / break + `goto continue` 守护，还原修复后报 unexpected `param-type-mismatch`）。
- **已知新增误报（5 处，待修）**：`auto-require.lua:123`、`duplicate-set-field.lua:68/88/89`、
  `luadoc.lua:1973`。都是「exit 分支的 `otherSide` 反推给出与变量自身声明不相容的值」：
  `def == src` 这种**两个变量比较**的反推会把 `def` 换成另一个变量的表类型（`{ uri: uri }`），
  随后 `def.start` 报未定义字段；字段比较（`a.t ~= 'x'`）的反推会给出 `never`。
  按 `canCast` 做「收窄结果必须与分支前的值相容」的过滤试过三种方向，都会连带丢掉大量正常收窄
  （目标工程 +25 ~ +233 处），所以这次**不带过滤**先落地，把统一约束留作后续任务。

## 2026-09-22（第二轮）：`tonumber` 带 base 的重载 + 内联 cast 的缺口

- **问题**（用户报的面板条目）：目标工程 `script/file-uri.lua:13`
  `string.char(tonumber(n, 16) or 0)` 报 `Cannot assign 0 | number to parameter integer`。
- **结论**：这是 **meta 注解缺一条重载**，不是实现问题（按 Lua 语义，`tonumber(s, base)`
  只解析整数并按 integer 返回，失败返回 nil）。改 `meta/template/basic.lua`：
  `fun(e: string, base?: integer):number?` 拆成 `fun(e: string):number?` +
  `fun(e: string, base: integer):integer?`（**不能把 `base?` 保留成第三条**：两条字符串重载同时匹配
  2 参调用时返回值并成 `number?`，目标工程零差异）。
- **验证**：目标工程 377 → **376**（移除 2：`file-uri.lua:13`、`parser/luadoc.lua:96` 的 `utf8.char(v)`；
  新增 1：见下）；`--test` 全量绿。
- **新增 1 处（已定位，属独立缺口）**：`tools/lua51.lua:378` `osExit(code--[[@as integer]])`
  （`code = tonumber(code) or 0`）现在报 `Cannot assign 0 | truthy | number to parameter boolean|integer|nil`。
  A/B 确认是这次 meta 改动带出来的：改前该处读值是 `0 | truthy`（**含 truthy 标记**，
  因标记能 cast 一切而侥幸通过），改后 1 参重载让 `number` 进入并集，于是真实暴露。
  但它**不是真误报**：作者写了 `--[[@as integer]]` 明确覆盖，而我们**不支持内联 `@as`**。
  已记为台账 `references/facts/casts.md` F1（open），并把 walker/coder 侧的半边补齐：
  `appendCast` 带上所在表达式的 alias、`W:traceCast` 把结果写回读取点（alias 仅在
  `coder.compiled[varSource]` 为真时记，否则 `---@cast x T` 注解会踩 `No such key`）。
- **试过**：三种重载写法（2 条 / 顺序调换 / 3 条含 `base?`）+ 过滤思路都实测过，数据记在
  上面的结论里；`truthy` 标记一族的根因见 `facts/narrowing.md` F5。

## 2026-09-22（第三轮）：内联 `--[[@as T]]` cast

- **背景**：上一轮 `tonumber` 重载把 `tools/lua51.lua:378` 的 `osExit(code--[[@as integer]])` 暴露出来
  （读值 `0 | truthy | number`，靠 truthy 标记侥幸通过），根因是**我们不支持内联 `@as`**
  （`---@cast` 语句式支持，内联式 parser 里没识别）。已记在 `facts/casts.md` F1。
- **实现**（三处）：
  1. `script/parser/ast/exp.lua` `Ast:parseInlineCast`：在 `parseTerm` 的链循环里、`skipSpace`（会吃掉注释）
     **之前**判断 `--[[@as T]]`，类型解析完写进 `exp.catAs`；注释照常登记（去重表/注释列表/待处理注释）。
  2. `script/vm/coder/tracer.lua` `T:appendRef`：见到 `source.catAs` 就在 ref 之后发
     `{'cast', id, nil, typeKey, nil, alias}`（alias = 这次读取点的 uniqueKey）。
  3. `script/node/tracer.lua` `W:traceCast`：带 alias（内联式）时**只写回该读取点、不写回收窄栈**；
     `---@cast x T`（无 alias）保持原来的「变量收窄」语义。
- **语义**：内联 cast 是**一次表达式的类型覆盖**，不是变量收窄——`X = s --[[@as string]]` 后，
  再读 `s` 仍是 `string | nil`（测试里钉住了）。
- **踩过的坑**（都记进 `facts/casts.md`）：`lexer:moveTo(x)` 之后的下一次取词从 `x + 1` 开始
  （注释末尾传多 1 会把后面的 `)` 吃掉 → 目标工程出现 2 处 `miss-symbol`，已修）；
  类型要临时切 `self.status = 'Cats'` 再 `parseCatExp()`；测试片段里写 `--[[@as T]]` 必须用
  `[==[ ... ]==]`（否则 `]]` 提前结束字符串，两个测试文件都踩过）。
- **验证**：目标工程 377 → **375**（移除 2 / 新增 0，语法错误 0）：
  `file-uri.lua:13`（tonumber 重载）、`tools/lua51.lua:378`（本轮）；`--test` 全量绿；
  新增回归 `test/coder/inline-cast.lua`（见 Git 提交 `84529a120`；现迁至 `test/vm/evaluation.lua`）、`test/parser/ast/exp.lua`（2 个 TEST + 2 个 do 块）、
  `test/feature/diagnostic/param-type-mismatch.lua` 末尾 4 例（2 组 cast/对照，都验过 A/B：
  还原修复后对照组报错、cast 组报 unexpected）。
- **未覆盖**：`---@as T` 短注释内联式；`a + b --[[@as T]]` 会挂在 `b` 上（挂点按「注释前紧邻的项」）。
  目标工程那 1 处 `---@as` 写在语句行首（语义不明），暂按不处理。

## 2026-09-22（第四轮）：无界返回的 List 语义（`doc.makeDoc` 第二个返回值）

- **问题**（用户报的面板条目）：`script/core/command/exportDocument.lua:13`
  `local docPath, mdPath = doc.makeDoc(outputPath)` 里 `mdPath` 报
  `Cannot assign any | nil to parameter string`；`doc.makeDoc` 的 hover 显示返回是 `any...`
  （无界返回），用户问「这个 List 应该是无限长的吧」并要求对照 node 测试的设计。
- **对照设计**（`test/node/vararg.lua` + `script/node/list.lua` 的原注释）：
  「一个值 + `max = false`」= 无界单值 list = **任意位置都存在、读值不加 `| NIL`**（vararg 语义）；
  「多个值 + `min`」= 只有前 `min` 个保证有，更后面的位置带 `| NIL`。设计本身没问题。
- **真实原因**：`doc.makeDoc` 结尾是 `return table.unpack(outPaths)`（`outPaths` 为 any），
  它的 returnsPack = 「一个值 any + 无上界」；而 `FCall.returns` 为「不定长返回」把**末位元素又追加**
  成了第二个值 → 单值无界 list 变成两个值 → `select(2)` 走不到「单值无界」那条规则 → `any | nil`。
- **修法**：`script/node/fcall.lua` 的 `FCall.returns` 里，仅当末位元素与已有最后一项**不同**
  才追加（`tail:simplify() ~= last:simplify()`）。
- **试过并放弃**：把 `Function.returnsPack`（推断路径）的 `min` 从「值个数」改成「各 returnList 的
  min 取最小」（想让 `return ...` 的函数 min = 0）——目标工程 **+121 处误报**
  （`return-type-mismatch` 一片，如 `await.lua:37 return ...`），已还原；数据记进 `facts/returns.md`。
- **验证**：目标工程 377 → **373**（本轮相对该基线移除 4 / 新增 0：`exportDocument.lua:13:47` 与 `:13:69`
  两处 + 上两轮的 `file-uri.lua:13`、`luadoc.lua:96`）；`--test` 全量绿；
  新增回归 `test/node/fcall.lua`（`return ...` 的调用 `select(2)` = `unknown`，还原修复即报 `unknown | nil`）、
  `test/node/vararg.lua`（把「单值无界 = 任意位置不掺 nil」「多值无界 = 超出 min 才掺 nil」这两条
  设计规则钉住——原来只测了视图没测 `select`）。
- 顺带：`test/project/probe.lua` 的文件名过滤现在把 `\` 与 `/` 视为等价（`--probe-file=cli/doc/init.lua` 才命中）。

## 2026-09-22（第五轮）：字段反推不要把基值算成 `never`（`targetSource` 被收窄成 never）

- **问题**（用户报的面板条目 + hover 观察）：`script/core/completion/auto-require.lua:88`
  `vm.getDeprecated(targetSource.node)` 的实参报 `parser.object | nil`；用户 hover 发现
  `targetSource` 在 `if targetSource.type == 'getlocal' and ...` 的 `and` 右侧变成了 **`never`**，
  并判断「通过 `type == 'getlocal'` 收窄类型应该不变」——判断正确。
- **定位**（探针）：`PARAM` 处的临时打点显示
  `PROP2 targetSource@83:23 key=type pvalue=parser.object narrowed=never`；
  根因是 `Node:narrowByField`（`script/node/node.lua`）对**类/实例**基值只判一个方向
  `myValue:canCast(value)`：`parser.object` 的 `type` 字段声明是宽的 `string`，
  `string:canCast('getlocal')` 为假 → 直接返回 `(NEVER, self)` → 基变量被写成 `never`。
  而且这时传进来的 `value` 本身已经是 `never`（上一级就已判成不可能），属于「拿不可能当收窄值继续推」。
- **决策（用户确认「先按这个落地并记录决策」）**：**不加宽整体判据**。
  试过放宽成「两个方向任一能 cast 就算可能」：目标工程 377 → 371（移除 12 / 新增 6），
  但会打破全局变量的真值收窄——`test/feature/hover/manually.lua:56`
  （`if GB then print(GB) end` 里 GB 从 `string` 退回 `string | nil`，因为 `_ENV` 那一级被写成 `_G` 而不是 `never`），
  全量测试会挂。改为加一条**前置守卫**：`value` 已是 `never` 时不做任何收窄，直接返回 `(self, NEVER)`。
- **验证**：目标工程 377 → **376**（移除 7 / 新增 6）；`--test` 全量绿（含 `test/node/narrow.lua` 新增的语义钉）；
  用户报的那条（`auto-require.lua:88` 与 `:115`）消失。
- **新增 6 处（待分诊）**：都是先前靠 `never` 侥幸压住的老问题被暴露——
  `vm/operator.lua:157/158/163`（`c.node`/`c.signs`，那里 `c` 只推成 `vm.global` 一个类）、
  `hover/description.lua:263/264`（`enum.default`），以及 `plugins/ffi/c-parser/c99.lua:66`、
  `vm/compiler.lua:2320`、`vm/function.lua:444`、`vm/node.lua:272/307-309`、`vm/type.lua:886`。
  下一步逐条判断「我们推得太窄」还是「目标工程注解该补」（后者按项目约定属正当修复）。

## 2026-09-23：判等收窄只在单值比较上成立（`X == any` 不再污染成 `never`）

- **问题**（用户报的面板条目）：`script/core/completion/auto-require.lua:106`
  `doc.enum[1]:match("...")` 报 `Undefined field 'match'`；用户定位到「`X == any or X` 时把另一侧收窄成了 `never`」，
  期望「两边都该是 any」。
- **定位**（探针）：`var:doc@106:44-106:46 view=never` / `field@106:44-106:54 view=never`。
  链路是：`word` 参数为 `any`，`doc.enum[1]` 的值是 `parser.object | any`；
  `union:narrowEqual(any)` 逐成员判等时，成员 `any` 先命中 `type.lua` 的身份短路
  `if self == other then return self, NEVER end`（`any == any` 被当成“同值 ⇒ 另一侧不可能”）→
  成员全部落空 → `(NEVER, self)` → tracer 父级反推把 `doc` 写成 `never`。
- **参照其他语言**（`tmp/ts-narrow.ts`、`tmp/ts-narrow2.ts`，用本机 `tsc` 实测）：
  与 `any` / `unknown` 比较时 TS 两个分支都不收窄（`string === any` 仍是 `string`）；
  与**非单值类型**比较也不收窄（`'x' === (string)`、`{a} === {a}` 都保持原类型）；
  只有**单值**比较才收窄（`'x' === 'y'` → true 支 `never`、else 支 `"x"`）。
  → 结论：判等收窄的前提是「比较值是单值」，`never` 只能由单值比较产生。
- **决策（用户确认）**：按 TS 语义修，范围取「非单值类型参与判等」，即
  `any` / `unknown` / 同类型变量 / 类等**多值**比较一律不收窄，两侧都保持原类型。
- **落地**：
  - `Node:isMultiValue`（`script/node/node.lua`）：非「字面量 / `nil` / `never`」即为多值；
  - `script/node/{type,value,union}.lua` 的 `narrowEqual`：TRUTHY/FALSY 与 `any`/`unknown` 反推分支之后
    加多值守卫；`type.lua` 的身份短路**移到守卫之后**（否则 `any == any` 先命中短路）；
  - `script/node/tracer.lua` `W:traceByValue` 入口守卫：比较值是多值（TRUTHY/FALSY 除外）时直接返回，
    连向上反推都不做（否则基变量仍会被 `narrowByField` 写成 `never`）；
  - `narrowByField` 本身**不动**（F3 的 `never` 守卫保留）——验证过在 `narrowByField` 加同样的守卫
    会把 `if x.a then x is A else x is B` 的字段筛选打断（`test/coder/flow.lua:234` 挂）。
- **验证**：目标工程基线 376 → **372**（移除 7 / 新增 3），用户报的 `auto-require.lua:106` 消失；
  `--test` 全量绿（新增 `test/node/narrow.lua` 3 例、`test/coder/flow.lua` 2 例语义钉）。
- **新增 3 处（待分诊，先前靠 `never` 压住）**：
  `core/diagnostics/missing-return-value.lua:30/31`（`ret` 被推成 `parser.object[] | nil`，是循环变量元素类型的精度问题，
  与本次改动无关，改动只是让原本被 `never` 屏蔽的报点换个分支露出来）、
  `vm/node.lua:309`（`c.name` 为 `'' | parser.object | string | nil`，传 `vm.isSubType` 的
  `vm.node | string | vm.node.object` 不成立）。

### 2026-09-23（第二轮）：字段判等不再把基值算成 `never`（`narrowByField` 的判据细分）

- **背景**：F7 落地后 `auto-require.lua:106` 已经消失，但探针显示该函数里 `doc` 在条件区间内仍是 `never`；
  用临时打点定位到唯一的写入点：`narrowByField('type', 'doc.enum')` 返回 `(NEVER, self)`
  —— 即 `doc.type ~= 'doc.enum'`（字段声明是宽的 `string`）把「字段相等」那一支的基值算成了不可能。
- **根因**：`narrowByField` 只用 `myValue:canCast(value)`（「字段域 ⊆ 比较值域」）判「必然相等」，
  否则一律「必然不等」。字面量比较里这两个方向都不成立（宽字段只是**可能**相等），却被算成不可能。
- **落地**（`script/node/node.lua` 与 `script/node/union.lua` 的 `narrowByField`）：
  - 比较值是单值（字面量 / `nil`）且 `value:canCast(myValue)`（落在字段域内）→ 两侧都保持原样；
  - 字段声明是 `any`/`unknown`（值不可知）→ 两侧也保持原样；
  - 只有「字段域被该值覆盖」（`字段: 'x'` 对 `'x'`）与「字段域与该值不相交」才继续二选一；
  - 联合体成员级同样处理（能容纳该字面量的成员进入 narrowed，但**不**从其它侧排除）。
  - `Node.Key` 允许直接传字面量，入口先规范化成节点（否则新判据会在 `rt.value` 上炸）。
- **验证**：目标工程 372 → **367**（移除 7 / 新增 2）；`--test` 全量绿；
  语义钉见 `test/node/narrow.lua`（宽字段 / `any` 字段 / 同值 / 不相交 / 联合体五组）。
- **新增 2 处（待分诊）**：`core/hover/label.lua:36`（`doc.extends` 注解是 `parser.object[] | parser.object`）、
  `vm/function.lua:444`（F3 已记的同一条）。
- **对最初基线**：376 → **367**（移除 13 / 新增 4）——两轮合计净减 9。
- **试过但未采用**：
  1. 把单值比较也收窄到字面量（`string == 'x'` → 真值支 `'x'`，对齐 TS）。
     372 → 370（移除 8 / 新增 6），新增的 4 条是「宽字段成员进入 narrowed 后的 `Undefined field`」
     （`vm/node.lua:190/228`、`vm/function.lua:37`、`vm/tracer.lua:103`），净收益更小，先记进台账不落地。
  2. 联合体里让「字段可能相等」的成员**同时**留在其它侧（语义更保守）。
     367 → 372，新增 5 条（`core/semantic-tokens.lua:195/212/222`），故联合体只把成员放进 narrowed。

### 2026-09-23（第三轮）：动态键读取（`t[expr]`）按基值求值

- **问题**（用户报的面板条目）：`core/completion/completion.lua:270`
  `text:sub(lines[firstRow], lastOffset)` 的实参报 `Cannot assign 'integer | nil' to parameter 'integer'`。
  用户判断「`T[]` 的取键结果应当是 `T`，可空应由 `T?[]` 显式表示」。
- **核实**：`Node.Array` 的字面量索引读本来就是 `T`（`T?[]` 才是 `T | nil`），
  本例是**非字面量键读取**：中间码为 `r["field@270:41-270:55"] = r["var:lines@270:41-270:45"]:getChild(rt.UNKNOWNKEY):shadow()`
  —— 所有动态键共用同一个 `t[unknown]` 槽位（`tracer.lua:1037` 已记该共享），
  该槽位读值走静态兜底链，拿到的是注解链上的 `integer[] | nil`（`state: parser.state?`），
  于是元素读带上 `nil`；本地同形状复现里槽位污染更明显（`truthy` / `any | integer` / `any`）。
- **决策（用户确认）**：动态键读取按**基值**求值，UNKNOWNKEY 槽位只留作动态键写与基值含糊时的兜底。
- **落地**（`script/node/variable.lua`）：新增 `Node.Variable:getDynamicKeyValue`：
  - 仅对 `key == rt.UNKNOWNKEY` 的变量生效，且槽位上有本文件的动态键写入（`assignValue` / `childsValue` / `fields`）时**不接管**（否则 `test/coder/common.lua` 的 `A[XXX].C = 1` 会变脸）；
  - 基值取 `parent:getCurrentValue() or parent:getStaticValue()`：List → rest 元素（不补可选 `?`）、
    其它 → `get(rt.UNKNOWNKEY)`（Array → 元素、类/表 → 未知键字段）；
  - 接入 `getStaticValue` 与 `value` getter 的取值链首位；带重入保护。
- **验证**：`arr[i]` → `integer`（原 `any`）、`optArr[i]` → `integer | nil`、类字段链 `lines[i]` → `integer`；
  目标工程 376 → **359**（移除 29 / 新增 12），`parser/compile.lua` 的
  `getPosition(Tokens[Index], 'left'/'right')` 一族共 16 条误报消失；`--test` 全量绿；
  语义钉见 `test/coder/flow.lua`。
- **仍未决（open）**：用户报的 `completion.lua:270` 那一条仍在 `integer | nil`——
  该链的 parent 落在 **master 变量**上（拿到的是注解链 `state: parser.state?` → `integer[] | nil`），
  收窄后的值只在 read-site shadow 上；下一步查 `getChild`/`childs` 解析到 master 的原因，
  或让读值优先取 read-site 值。新增 12 处待分诊（主要是 `parser/luadoc.lua:753-757` 的
  `content:sub` 一族 `Need check nil`）。

### 2026-09-23（第四轮）：动态键写入只标记结构，不做值传播

- **问题**（用户提的）：`T[XXX] = 1` 之后 `T[YYY]` 会读到 `1`（动态键之间互相污染），
  用户建议干脆去掉 unknownkey、或加一个「开放结构」标记代替。
- **评估了三档**（目标工程基线 376，`--test` 全绿）：
  | 方案 | 总数 | 移除/新增 |
  |---|---|---|
  | 上一轮收尾（F9 状态） | 359 | 29 / 12 |
  | 写入端不记录（`compileAssign` 键解析不出就 return） | 355 | 38 / 17 |
  | 写入端记 `[unknownkey] = ANY` | 358 | 36 / 18 |
  后两档都丢掉了 `hasDynamicKey`（开放结构判定）→ 回来 8 条 `Undefined field` 误报
  （`await.lua:60`、`completion.lua:1065/1068`、`provider.lua:1663/1664`、`pub.lua:149`、
  `string-merger.lua:67-72`、`doctor.lua:572`）。
  另外试过 coder 端给基值打标记（`Variable:setTableLike` + `{base}:setTableLike()`）：
  写入目标的基值 key 不在 `coder.map` 里（`No such key: var:self@...`），显式 compile 又 `Source already compiled`。
- **落地（读侧一条）**：`script/node/table.lua` 的 `M:get` 里，`unknownkey` 读取返回 `any`、不做值推断；
  写入记录保留（`hasDynamicKey` 继续压住未定义字段）。用户举的例子因此成立：`T[XXX] = 1; T[YYY]` → `any`。
- **验证**：目标工程 376 → **342**（移除 44 / 新增 10）；`--test` 全量绿；
  语义钉见 `test/coder/flow.lua`（`T[x] = 1; T[y]` → `any`）、`test/node/get.lua`（结构视图不变）。
- **新增 4 处（待分诊）**：`parser/luadoc.lua:2223`（`old = docs[param1]` 动态读 → `old.virtual` 报
  Need check nil / Undefined field）、`utility.lua:857`、`vm/global.lua:74`（返回类型与注解不符）。

### 2026-09-23（第五轮）：自助迭代——动态键读取在 tracer 里也按基值求 + 分诊两族

- **F12**（落地）：`tracer.lua` 的 `W:traceRef` 在 `isDynamicKeyRef` 分支上改用
  `Node.Variable:getDynamicKeyValue()`，即动态键读取在 tracer 里的取值与读侧（F9）一致，
  不再采用共用槽位上被其它动态键污染过的流值。收益：`if arr[i] then X = arr[i] end` 里
  `X` 从 `integer | truthy` 变成 `integer`（local 复现，已钉测试）；目标工程总数 342 不变。
- **分诊 `return-type-mismatch`（18 条 / 10 文件）**：主要三类，都不是「收窄丢失」：
  1. 目标工程注解本身不准：`parser/compile.lua:24` 的 `---@return table<integer, boolean>`——
     `map[schar(byte)] = true`、`schar = string.char`，键是字符串，注解应为 `table<string, boolean>`；
     `utility.lua:756` 的 `---@param mode? '"left"'|'"right"'` 同理（引号套引号 → 值里含引号，
     调用方传 `'left'` 自然不匹配，应为 `'left'|'right'`）。这两处是本仓库诊断**正确**、目标注解该改。
  2. `vm/value.lua:176/200/223` 一族：`result` 的读值里带 `false | parser.object | any | nil` ——
     `any.falsy`（F5 已知项）+ `n[1]` 的目标注解宽（`parser.object`），不是本轮能顺手收的。
  3. `op.*` 未折叠运算结果的 view 出现在注解比对里（`json-edit.lua:405`、`vm/global.lua:74` 等），
     已实测 `op.*` 都能 cast 到 integer/number（钉了测试），问题在目标表的动态字段被并进类型。
- **`undefined-field` 47 条里的大簇（约 35 条）**：`parser/compile.lua` 的 `Chunk[i]` 一族
  （`chunk.locals` / `chunk.globals` / `chunk.type`）。探针结论：读取节点已是 `any` ✓，
  但局部变量的 tracer 值仍取到「表达式键写入记录」的字段值（`Chunk[#Chunk+1] = {...}` 那张表）→
  缺注解字段。记进台账 **F13**（含下一步：查 `local chunk = Chunk[i]` 的值来源），本轮未动。
- **结论**：这一轮没有「一条修一片」的银弹；`compile.lua` 那簇是下一个高价值目标，
  但修点在「表达式键写入记录 → 局部变量取值」这条链上，需要先定位值来源。

### 2026-09-23（第六轮）：目标工程注解修复 4 处（用户确认「确定是注解问题就直接改」）

- **判定依据**：本仓库的诊断正确、目标工程注解写错。逐处核对了取值域与调用方：
  1. `script/parser/compile.lua:24` `---@return table<integer, boolean>` → `table<string, boolean>`：
     `stringToCharMap` 里是 `map[schar(byte)] = true`（`schar = string.char`），
     全部读取点也是 `CharMapXxx[ssub(...)]` / `[nextToken]`（字符串键）→ 键不是 integer。
  2. `script/utility.lua:756` `---@param mode? '"left"'|'"right"'` → `'left'|'right'`：
     引号套引号让字面量的值里含引号，而调用方传的是 `'left'`/`'right'`
     （`folding.lua:98`、`highlight.lua:158/182/200` 4 条参数不匹配即由此而来）。
  3. `script/encoder/init.lua:16` `m.len` **缺 `---@return`** → 补 `---@return integer`：
     函数体各分支返回 `#us // 2` / `j - i + 1`（整数），只有 `utf8.len(...)` 那一支推断出 `nil`，
     于是 `converter.lua:42/64/215` 三处被带成 `integer | nil`。
- **验证**：目标工程 342 → **334**（移除 52 / 新增 10，新增项与上轮完全相同，说明是干净收益）；
  两仓库都不涉及行为改动（注解/文档级），本仓库 `--test` 不受影响仍全绿。
- **顺带记录**：
  - `script/parser/compile.lua` 一个文件占了剩余诊断的 ~30%（`assign-type-mismatch` 65/74 +
    `undefined-field` ~35），根因是 F13 那条 `Chunk[i]` 链，不是重复上报 ——
    试过在 `assign-type-mismatch` provider 里按「位置 + 消息」去重：总数不变（那些条目消息各不相同，
    是同一变量不同赋值的独立诊断），已回退，别重走。
  - 剩余 `return-type-mismatch` 里，`vm/global.lua:74`（`cache` 的表达式键字段并进类型）、
    `json-edit.lua:405`（同一形状）、`vm/value.lua:176/200/223`（`any.falsy` 带出 `false`，F5）都不是注解问题。

### 2026-09-23（第七轮）：F13 定位（动态键槽位守卫）+ 两条路的实测取舍

- **定位**：`compile.lua` 那簇（约 48 条）的根因是 `Node.Variable:getDynamicKeyValue` 的前置守卫
  「槽位上有本文件的动态键写入（`assignValue`/`childsValue`/`fields`）时以写入为准」——
  于是 `local chunk = Chunk[i]` 取到的是「写入记录里的那张表」（缺 `locals`/`globals` 等注解字段），
  而不是 F9/F10 的派生值。去掉守卫后 `Chunk[i]` → `any`，该簇 48 条消失。
- **实测两条路**（都配 `--test` 全绿的前提；改动只在 `script/node/variable.lua`）：
  | 路 | 目标工程 | 备注 |
  |---|---|---|
  | A 保留守卫（当前） | 334（移除 52 / 新增 10） | `t[k] = v` 后读 `t[k]` 可见（`files.lua` 那类写法受益） |
  | B 去掉守卫（+ 字段链基值补 `parent.value`） | **307**（移除 93 / 新增 24） | 与 F10 一致，但新增 11 条 `files.lua:232-244`（`file` 被推成 `false | nil`，真值收窄的 falsy 标记泄漏 = F5） |
- **未落地原因**：B 的收益更大（−27）但代价里有 11 条是**不健全**的推值（`false` 不该出现在 `m.fileMap[uri]` 的结果里），
  且要改 `test/coder/common.lua:42-44` 的旧钉；这属于「动态键槽位」的设计取舍，
  建议 B + 同期修 F5（truthy/falsy 标记不作为读值）一起走，净收益会更大。
- 已回退到 A（334、测试绿），决策与数字都记进台账 F13。

### 2026-09-23（第八轮）：选 B 落地 + `and`/`or` 操作数边界（F13/F14）

- **B 落地**（`script/node/variable.lua`）：去掉 `getDynamicKeyValue` 的「槽位有写入就以写入为准」守卫，
  字段链基值补 `parent.value` 兜底，并让 `Variable:get` 也走派生值（表的视图与字段读一致）。
  目标工程 334 → **307**（移除 93 / 新增 24）。
- **F14：`and`/`or` 操作数边界**（本轮新增的根因）：`traceAnd`/`traceOr` 原来读 `exp[2]/exp[3]` 当左右操作数，
  但字段读取的左操作数前面还平铺着**基值的路径 ref**（`{'and', ref(file), ref(file.trusted), {not …}}`），
  于是基值被当成条件做真值收窄 → `files.lua:232-244` 的 `file` 被收成 `false | nil`（11 条误报）。
  - 试过在 tracer 里猜边界（「前两个都是 ref 就跳过第一个」）：334→295 但新增 26 条，不如标记法；
  - **落地**：coder 编译完 `and`/`or` 的左操作数后插一个 `'|'` 标记（`T:markOperand`，
    `script/vm/coder/{tracer,exp}.lua`），tracer 的 `splitLogicOperands` 按标记切分：
    每组最后一个子节点是操作数（当条件 ✓），前面的路径 ref 按 ref 追踪（`script/node/tracer.lua`）。
  - 效果：目标工程 307 → **286**（移除 107 / 新增 17），`files.lua` 那批消失。
- **新增 17 条待分诊**：4 条在 `cli/doc/export.lua:75/79`（`if a.name and b.name and a.name ~= b.name`：
  `a.name` 被收成 `truthy` 后 `truthy:get('name')` / `truthy ~= …` 报未定义字段 / Need check nil）——
  这正是台账 **F5**（真假标记不能作为读值暴露给消费方）的剩余范围；试过在 tracer 里跳过 `any` 的真值收窄，
  会挂 `test/coder/narrow-branch.lua:47`（该标记是「确定非 nil」的证据，F2 的边界），故 F5 的修点在消费侧。
  其余为 c99.lua:66、cdefRerence.lua:24、vm/compiler.lua:272、tools/lua51.lua:201-203 等同类/已记条目。
- **当前基线**：376 → **286**（移除 107 / 新增 17）。

### 2026-09-23（第九轮）：比较运算也打操作数标记（F14 收尾）

- **继续追 F5 那 4 条**（`cli/doc/export.lua:75/79`）：打点抓到写入栈——
  `setNarrowResult ← traceByValue(:1084) ← traceEqual ← traceConditionUnit('==' 分支) ← traceAnd …`，
  即 `a.name ~= b.name` 的 `~=` 节点也用「最后两个子节点 = 左右操作数」的旧读法，
  而它的子节点是 `[ref(a), ref(a.name), ref(b), ref(b.name)]`（路径 ref 平铺）→
  **`b`（基值）被当成比较值**，于是 `b` 被写成 `false | nil` → `b.name` 报未定义字段。
- **落地**：把 F14 的操作数标记从 `and`/`or` 扩展到 `==`/`~=`（coder 侧 `markOperand`），
  `traceConditionUnit` 的 `==`/`~=` 分支改用 `splitLogicOperands` 精确切分；
  无标记的旧格式 flow 回退到「最后两个子节点 + 其余为副作用 ref」的原读法
  （`test/node/tracer.lua` 手工构造的 flow 靠这个回退保持原语义）。
- **验证**：目标工程 286 → **282**（移除 107 / 新增 13），`export.lua` 那 4 条消失；`--test` 全量绿。
- **当前基线**：376 → **282**。
- **剩余 13 条待分诊**（都是此前已记的同类/条目）：`missing-return-value.lua:30/31`、`hover/label.lua:36`、
  `c-parser/c99.lua:66`、`cdefRerence.lua:24`、`utility.lua:857`、`vm/compiler.lua:272`、
  `vm/function.lua:444`、`vm/global.lua:74`、`vm/sign.lua:274`、`tools/lua51.lua:201-203`。

### 2026-09-23（第十轮）：反推过滤补基准（F2 补充）

- **背景**：上一轮把「目标注解」那一类核了一遍，结论是**这一类实际是空的**——
  `cdefRerence.lua:24` 加注解无效（探针显示迭代函数返回本来就是 `uri | nil`、循环变量也对，
  是**读取**被放宽了）、`hover/label.lua:36` 的诊断按注解判定是对的（要改只能放宽目标注解，属维护者判断）。
- **落地**（`script/node/tracer.lua` `W:traceCallEqual`）：F2 的过滤器原本只以
  `getExpectValue()` 为基准，实参没有声明类型时（for-in 循环变量、未注解局部）整段失效 →
  现在 `expect` 缺失/为 any/unknown 时退回用**实参自己的当前读值**当基准。
  效果：目标工程 282 → **281**（移除 `utility.lua:667` 的 `text:sub(offset, nl)`，新增 0），`--test` 全绿。

### 2026-09-23（第十一轮）：反推过滤补到 `traceCallTruthy`（F2 补充 2）

- **定位**：instrument `W:setNarrowResult`（只打印 id 为 `uri@22:9`/`uri@24:40` 的写入 + 调用栈）后一眼看到顺序——
  `uri@22:9` 先被写成 `uri`（正确），随后被 **`W:traceCallTruthy`** 覆写成 `string | number`（`if find(uri, …) and …` 的谓词反推）。
- **落地**：F2 那条「反推不得比实参自己的类型更宽」的过滤原来只有 `W:traceCallEqual` 有，
  `W:traceCallTruthy` 只有 nil 处理 → 抽成 `limitByOwnValue(rt, ownNode, argValue, narrowed, otherSide)`
  （`expectValue` 缺失/为 any/unknown 时以实参自己的当前读值为基准）并接到两条路径。
- **验证**：目标工程 281 → **278**（移除 110 / 新增 12），`cdefRerence.lua:24`（`getState(uri)` 那里
  `uri` 被放宽成 `string | number`）消失；`--test` 全量绿。
- **当前基线**：376 → **278**。
- **剩余 12 条**：`missing-return-value.lua:30/31`、`hover/label.lua:36`（目标注解判断，未动）、
  `c-parser/c99.lua:66`、`utility.lua:857`、`vm/compiler.lua:272`、`vm/function.lua:444`、
  `vm/global.lua:74`、`vm/sign.lua:274`、`tools/lua51.lua:201-203`（`mod._M = mod` 一族：
  赋值而非调用实参，走的不是这条过滤，下一轮单独看）。

### 2026-09-23（第十二轮）：`tools/lua51.lua` 的 `Need check nil` 一族

- **现象**：`tools/lua51.lua:201-203` 三条 `Need check nil`（`mod._M = mod` 等），`mod` 被推成含 nil。
- **定位**：
  - `findTable`（`tools/lua51.lua:63`）**完全没有注解** → 返回值靠推断，原本是 `... | nil` ✗。
    已按函数体补 `---@param name string` + `---@return table?` + `---@return string?` →
    `mod` 从 `... | nil` 变成 **`table | nil`**（精度提升，条目数不变）。
  - 剩下的 `nil` 来自 `if not mod then error('name conflict …') end`：**`error` 在我们的 meta 与目标的
    meta 里都没有 `never` 返回标注**（`meta/.../basic.lua` 里就是 `function error(message, level) end`），
    于是这一支不算终止、`mod` 合并后仍是 `table | nil` → `mod._M` 报 `Need check nil`。
- **决策点**（未落地）：要让这一族消失，需要给 `error` 补 `---@return never`
  （改 meta = 数据层，影响所有 `error(...)` 守卫的收窄，量级大，得单独跑一轮基线）
  或在引擎里维护一份「永不返回」的内建清单（更 hack）。两条都属于新的取舍，先记录不动。
- **当前基线**：376 → **278**（本轮净变化 0：`findTable` 注解只提精度）。

### 2026-09-24：`error` 的 never 返回语义（受控测量后不采用，OpenSpec 第 1 个 change）

- **背景**：`tools/lua51.lua:201-203` 的 `Need check nil`（台账 F15）——`if not mod then error(…) end` 之后
  `mod` 仍是 `table | nil`，因为 `error` 没有 `never` 返回语义。
- **实测**（基线 278）：
  | 做法 | 目标工程 | 结论 |
  |---|---|---|
  | A：`meta/template/basic.lua` + `meta/whimsical/basic.lua` 给 `error` 加 `---@return never` | 278 → 278（0/0） | **惰性**：终止判定只看 `block.exits` 这类语法信息 |
  | A + B′：`script/node/tracer.lua` 增 `traceCallStatement`（语句级调用返回 `never` ⇒ 分支不落地） | 278 → **281**（移除 1 / 新增 4） | **不采用**：净变差；目标工程 meta 的 `error` 覆盖我们的注解，三条原目标未修掉 |
- **处理**：全部实验改动已回退（目标工程回到 278）；结论写进台账 F15；本 change 以
  `skip_specs: true` 归档（不产生 spec 增量）。
- **副产品**：这一轮把 OpenSpec 流程跑通了一遍（proposal → design → 受控测量 → 判据 → 回退 → 归档）。

### 2026-09-24（第二轮）：`truthy` 标记的字段读取按 `any`（OpenSpec change #2）

- **问题**：台账 F5——`truthy` 是收窄标记（无成员集），作为读值暴露时读它的字段必然报「未定义字段」。
  目标工程 `plugins/ffi/c-parser/c99.lua:66`（`if not (decl.ids and decl.ids[1] and decl.ids[1].decl) then`）即此。
- **落地**（`script/node/type.lua` 的 `M:get`，1 行）：`truthy` 并入 `any` / `unknown` 那一支 → 字段读取恒 `any`。
  不动 tracer（标记必须留在 flow 里：F2 的反推靠它当「确定非 nil」的证据，见
  `test/coder/narrow-branch.lua:47`）。
- **实测**：目标工程 278 → 278（移除 0 / 新增 0）；`--test` 全绿（新增钉
  `test/node/truthy.lua`「`truthy` 读字段 → `any`」）。
- **探针复核**：`decl.ids[1].decl` 已从「未定义」变成 `any` ✓，但那条 FP 仍在——
  外层成因是 `decl.ids[1]` 被写成 `false | nil`（真值收窄的 **falsy 降解**：
  `if A and B and C` 链里后面的操作数继承了前面的 falsy）。**下一轮**：修 falsy 污染。
- 结论已写台账 F5；change 归档（增量并入 `openspec/specs/narrowing/`，第一个真 spec）。

### 2026-09-24（第三轮）：`and` 的「另一侧事实」漏键（OpenSpec change #3 `falsy-degradation-leak`）

- **定位**（探针 + flow dump，`c-parser/c99.lua:66`）：`if not (decl.ids and decl.ids[1] and decl.ids[1].decl)`
  的中间码是嵌套写法 `ternary(d, ids, ternary(d.ids, d.ids[1], …))`。追踪「`not` 为真」方向即
  `and` 为假方向（`revert = true`），第三个操作数求值时 `decl.ids[1]`（`field@66:46-66:56`）
  的读值是 `false | nil`——`any.falsy` 的假值降解，而不是应有的 `truthy`。
- **根因**：`W:traceAnd` 末尾合并 `otherSide`（另一分支的事实）时只并「两侧都有的键」。
  左侧是**嵌套的** `and` 时（`(A and B) and C`），`B` 的真值事实只出现在内层 `stack2.otherSide`，
  于是被丢掉 → 外层 seed 里没有 `B` → 右操作数 `C` 读 `B` 时穿透到 `stack1.current` 的假值降解。
- **落地**（`script/node/tracer.lua` 的 `W:traceAnd`，末尾合并一处）：区分方向 ——
  另一侧是**合取**时（种子取自 `stack1.otherSide`，即「`and` 为假」方向，另一侧 = 「A 且 B 为真」）
  把两侧贡献的键并集都带上；另一侧是**析取**时（「`and` 为真」方向）保持原来的「共有键 `|` 并集」。
- **实测**：目标工程 278 → **277**（移除 1 / 新增 0），移除的正是 `c99.lua:66:58` 的
  `Undefined field 'decl'`；`--test` 全绿。
- **中途试过（未采用）**：一律并集取键（不分合取/析取）→ 挂 `test/node/tracer.lua:442`：
  `if x and y then … else x end` 的 else 里 `x` 从 `string | nil` 变成 `nil`（析取方向单侧键在另一分支
  未必成立）。该测试语义正确，据此把改动收窄到合取方向。
- **钉**：`test/node/tracer.lua` 新增 `(A and B) and C` 一例（`x.a.b3` 必须 `truthy`）；
  把 `conjunctive` 强制为 false 时它立刻退回 `false | nil`，确认该钉盯着本缺陷。
- 结论写台账 **F16**（F5 的遗留也一并标注：`W:traceOr` 的 `current` 合并同类漏键，暂无实例，未动）。

### 2026-09-24（第四轮）：终止分支的 guard 事实盖掉存活分支赋值（OpenSpec change #4，受控测量后不采用）

- **目标**：`vm/value.lua:176/200/223` 的 `return-type-mismatch`，读值是
  `false | parser.object | any | nil`——`false` 是标记（`any.falsy`）被当成读值。
- **定位**（探针 + flow dump）：`if result then return nil else result = n[1] end` 里，
  `W:traceIf` 把**终止分支**的 `otherSide`（「该分支不成立」的假值事实 = `false | nil`）
  与存活分支的赋值并成一条流。而那条 `otherSide` 是在**分支体跑完之后**读的，
  所以带着分支体内嵌套收窄写入的 `result` —— 正是 F1 guard 机制（`if not x then return end`）
  的副作用面。
- **做法**：先收集存活分支（含 `changed`），再把终止分支的 `otherSide` 按「未被存活分支赋值的键」补进来。
- **实测**：目标工程 278 → **279**（移除 1 / 新增 2）——
  那 1 条移除是上一轮的 `c99.lua:66`，即**本轮净 +2、零移除**。
  - 收益：`vm/value.lua:176/200/223` 的读值里 `false` 消失（但诊断没消失：`parser.object` 仍不可 cast 到 `string`）
  - 代价：`vm/type.lua:529/562` 新增 `Cannot assign 'table | nil' to parameter 'table'`；
    探针显示 `mark = mark or {}` 的收窄丢失（读值退回注解 `table?`），并且
    `var:uri@396`、`var:errs@394/397/398/399`、`var:n@493`、`var:child@498`、`field@399`、
    `unary@397/398/399` 一簇变成 **`never`**（读值污染）。机制未查清
    （`W:traceIf` 末尾 `union[#union+1] = stack.current[id]` 值为 nil 时留数组空洞，
    `rt.union` 见此走 `#nodes == 0 ⇒ NEVER`）。
- **处理**：回退（目标工程回到 277），结论写台账 **F17**，change 以 `skip_specs: true` 归档。
- **下一步方向**：从**标记的生产侧**入手（`narrowEqual` / `narrowByField` 写出 `false | nil` / `never` 的地方），
  别再在合并处打补丁；同族线索：`parser/compile.lua:2263` 一族的 `type: never` / `args: { [1]: never }`、
  `vm/compiler.lua:346`、`vm/function.lua:444`、`vm/global.lua:74`、`utility.lua:857`。
- **副产品**：探针加了「flow dump 也受 `--probe-file` 约束」的过滤（原来同段 key 文本会在别的文件先命中，
  吃满 3 次机会），省了反复试过滤词。

### 2026-09-24（第五轮）：多值类型与单值比较的判等（OpenSpec change #5 `narrow-multi-value-equality`）

- **定位**（承上一轮的「从标记的生产侧入手」）：`script/node/type.lua` 的 `M:narrowEqual` 尾部
  对「多值类型 vs 单值比较」一律 `return rt.NEVER, self` —— `string == 'doc.field'` 的相等侧
  被判成不可能，`never` 随即作为读值写进流并向上反推：
  - `vm/compiler.lua:346` 的返回表里 `type: never`
  - `if field.type ~= 'doc.field' … return nil end` 之后读 `field.type` 得到 `never`
  - `vm/tracer.lua:102` 的 `variable.base.type ~= 'local'` 把 `variable` 收成没有 `base` 的成员
- **落地**（3 处）：
  1. `script/node/type.lua` `M:narrowEqual`：多值类型与单值比较、且 `other:canCast(self)` 时，
     相等侧取那个单值（不相容才是 `never`）
  2. `script/node/union.lua` `M:narrowEqual`：相等侧收集**各成员自己的收窄结果**
     （多值成员收窄成那个单值，不留整个 `string`）；不等侧改成「成员还能取到别的值就保留」
  3. `script/node/tracer.lua` `W:traceByValue`：「不等于」方向的字段反推加 `isFieldReadable` 前提
     （成员缺该字段时按字段分类不是可靠证据，不写回基值）
- **实测**：目标工程 278 → **276**（移除 2 / 新增 0）——移除 `vm/vm.lua:75:41`（`parser.object | nil`
  的实参误报），**本轮净 −1、新增 0**；诊断消息里的 `type: never` 9 处 → 8 处；`--test` 全绿。
- **钉**：`test/node/narrow.lua`（多值类型与单值比较 3 组）、`test/node/tracer.lua`
  （成员缺字段时 `~=` 反推不写回——去掉判断立刻退回 `never`）。
- **试过未采用**（都记进 proposal）：
  - 只改联合体成员分类 → `never` 仍在，治不了根
  - 相等侧整块留下多值成员 → `node.type == 'global'` 失去精度，新增 `compiler.lua:945/956`、`type.lua:886`
  - `isFieldReadable` 对两个方向都生效 → 275（多移除 4 条：`hover/label.lua:36`、`tools/lua51.lua:204-206`）
    但新增 3 条值质量回归 → 收窄到只挡「不等于」方向
- 结论写台账 **F18**；change 归档（增量并入 `openspec/specs/narrowing/`）。
- **下一步线索**：`parser/compile.lua:2263` 一族的 `assign-type-mismatch` 里仍有
  `args: { [1]: never }`、`finish: … | truthy | …`——这些站点本身是「目标工程注解偏松」
  （表字面量缺 `parser.object` 的必填字段），修标记也清不掉；要清它们得先确认注解该不该补。

### 2026-09-24（第六轮）：本仓库自扫清账（OpenSpec change #6 `self-scan-cleanup-1`）

- **触发**：用户反馈「当前项目有很多警告」，并要求**把「自主迭代收尾时清理本仓库警告」写进规则**
  （已写入 `AGENTS.md` 第 0 节第 6 条 + 第 8 节「清理诊断」）。
- **自扫基线**（`--test project.external-diagnostic --test-project=d:\github\vscode-lua-4\server`，
  报告存 `tmp/self-scan1.txt`，基线文件 `tmp/self-scan-baseline.txt`）：**514 条 / 129 文件**，
  语法错误 0。分类：
  | code | 处 / 文件 | 主要成因 |
  |---|---|---|
  | `param-type-mismatch` | 214 / 73 | 大半是「实参可能是 `nil`」与注解不符（本仓库自己的注解偏紧/写法偏松） |
  | `undefined-doc-name` | 101 / 11 | `@enum` 名字（`lsp/spec.lua` 67 处）在我们分支里**没有实现**；`bee.fspath` 一族 19 处（`3rd/bee.lua/meta` 未进本工程） |
  | `undefined-field` | 98 / 38 | 主要是 `createNode` / `parseID` 的**字面量名字泛型**没解析成类（见下） |
  | `return-type-mismatch` | 59 / 40 | 未逐类 |
  | `need-check-nil` | 22 / 13 | 未逐类 |
  | `assign-type-mismatch` | 11 / 10 | `providers()` 的泛型赋值 5 处同因 |
  | `redundant-parameter` | 6 / 4 | `converter:range(start, finish)` 一族：`---@overload` 的**方法调用参数计数**把 self 算多了一个 |
  | `lowercase-global` | 3 / 3 | 一个真 bug（见下）+ `ls` / `test` 两个刻意全局 |
- **本轮清掉的**（514 → **508**）：
  - `script/node/tracer.lua:381` 的 `branch = 'pdata3'`——**遗留的调试全局赋值**（真 bug，删）
  - `Node.Tracer` 补 `@field scope/map/parentMap/flow/parent/parentStack/walker`（4 处）
  - `runtime/make-args.lua` 补探针开关 `PROBE_FILE/FILTER/FLOW/VAR/CODE` 的声明（6 处）
  - `test/project/probe.lua` 的 `show`/`showP` 补 `fun(): any`（辅助工具自身注解）
  - `lowercase-global` 3 → 2
- **本轮发现但没动的引擎 bug（下一轮入口）**：`local attrName = self:parseID('LuaParser.Node.AttrName', true)`
  读出来是 **`true`**（第二个实参！），`self:createNode('LuaParser.Node.X', {...})` 读出来也不是那个类——
  探针复核 `parser/ast/state/local.lua` 的 `attrName` 全为 `view=true`；`createNode` 的注解现在是
  `---@generic T: string` + `---@param kind \`T\`` + `---@return T`（**返回字面量字符串**），
  而 `parseID` 是 `---@generic T: LuaParser.Node.ID` + `---@return T?`。
  上游靠「反引号字面量 → 同名类」的推断拿到类，我们这边要么该改注解、要么该补这条推断——
  这就是 `undefined-field` 一大簇（`label.lua` / `local.lua` / `cats/*`）的根因。
- **下一批候选**（按性价比）：`@enum` 名字支持（一处能清 69）、上面那条字面量泛型、
  `redundant-parameter` 的 `@overload` + 方法调用计数、`converter:range` 一族。
- 备注：`ActivePool` 那种 `---@class X` + `local M = {}`（非 `Class()` 注册）的表，加 `@field` **不生效**，
  清账时不要在这类站点上白费；要修得先让类字段模型支持未注册的表（记在这里备用）。
- **补记（同轮，change #7 `self-scan-cleanup-2`）**：上面这份 508 条是**自举扫描**的存量，
  不是用户看到的东西——按约定应当**以问题面板为准**。改为用 `readProblems` 读面板后，
  本仓库（`server/**`，`minSeverity=information`）实际只有 **15 条 warning**，
  逐条清完 → **面板 0 条**（自扫对照：508 → 502）。
  面板与自扫的差距说明两套规则集不同（面板来自扩展自带的 LS），**面板才是判据**。
  这 15 条的成因与本轮的清法见 change #7 的 proposal（都是我们自己的注解/用例问题：
  `rt.value` 实参 cast、`Node.Tracer.map` 的诚实类型 + 使用点 cast、`catAs` 声明、
  刻意覆盖 `coroutine.create` 的 `---@diagnostic`、`ls.args` 补 `SAVE`/`BASELINE`、
  假 root 补 `uriSet`、测试里把字段塞进 `extends` 的误用等）。

### 2026-09-24（第八轮）：目标工程 `need-check-nil` 29 条一族的深挖（OpenSpec change #8，两处候选均不采用）

- **起点**：目标工程剩 **276** 条（`param-type-mismatch` 144 / `assign-type-mismatch` 74 /
  `need-check-nil` 36 / `return-type-mismatch` 12 / `undefined-field` 10）。
  其中 `need-check-nil` 的 **29 条全在 `script/parser/compile.lua`**，形状统一：
  `local child = parseExp()` + `if child then … child.start …`（`parseExp` 是无 `---@return` 注解的递归局部函数）。
- **诊断链**（探针 + 中间码 + 临时打印，均已回退）：
  1. then 分支里 `child` 的 flow 值 = **`never`**（`W:traceRef` 打印 `value=type:never`）⇒ 分支内读值退化成 nil
  2. `child` 的静态值 = `select:nil`：`selHead=fcall selKey=value:1 headReturns=nil selValue=nil`
     ⇒ `List:select(1)` 踩到「空 list ⇒ `NIL`」（`list.lua:128-130`）
  3. 同一个调用点在**不同时机**视图不一致（变量视图 `fun(…):{...} | nil`，调用点 head 视图 `fun(…):nil`）⇒ 与编译早期的缓存有关
  4. 叠加第二层：`Variable.currentValue` 由 Tracer 写入、随 `class.flush` 失效，而 `Walker.started`
     让 `trace()` 直接返回 ⇒ 被清掉的收窄值不会重算，诊断侧读到退化的 `guess`（nil）
- **两处候选**（都按「先量后改」做过，`--test` 全绿，**均 0/0 已回退**）：
  1. Tracer 按 flush 代数重跑 walk（`runtime.traceEpoch` + `Walker.epoch/running` + `getUpvalue` 走 `parent:trace()`）
  2. `Function:addReturnDef/addReturnList` 加 `flushCache()`（返回值集合变了让 `returnsPack` 重算）
- **不闭合点**（写进 change 的 design）：`setCurrentValue` 会把自己登记进 flush 列表，
  于是**同一趟 walk 内**后一次写入触发的 flush 会清掉先前的值，而代数只在 walk 结束时对齐 ⇒
  「被同趟 flush 清掉」与「没被清」不可区分 ⇒ 不会重跑；去掉 `Walker.started` 早退还会暴露
  两处边界（`getUpvalue` 直接 `start` → `stacks` 为空；闭包递归 → C 栈溢出）。
- 结论写台账 **`facts/returns.md` F2**（含下一步：先做个**最小 repro** 钉死
  「调用点 head 的返回类型为什么是 `nil`」——是 `matchedFuncs` 换了实例，还是 `returnsPack`
  在递归求值里被当成 `PROVISIONAL` 后缓存）。

### 2026-09-24（第九轮）：`need-check-nil` 一族的**最小复现**落库（OpenSpec change #9）

- **成果**：把上一轮只能在目标工程 4000 行文件里观察的现象，压成仓库内 30 行的复现：
  - 复现：`test/project/repro/guard-loop-reassign.lua` —— 守卫（`if not exp then return nil end`）
    + `while true do … exp = bin end`（**循环内重赋值**）+ 循环体内读 `exp.start`
  - 对照（都不报）：`guard-loop-noreassign.lua`（循环内不重赋值）、`guard-noloop.lua`（无循环）
    ⇒ 诱因锁定在「循环内重赋值 + 循环体内的读」
  - 复现文件里的误报位置用 `---@diagnostic disable-next-line: need-check-nil` 标注并写明来龙去脉，
    面板保持干净；排查时去掉那行即恢复信号（同形状的对照文件在 `tmp/repro1/annotated.lua` 里留了一份）
- **机制补充**（本轮新查到的两条）：诊断侧读到的是未收窄的 `guess`（union 含 nil），而
  **probe 方式**（不跑诊断 provider）读到的是已收窄值 ⇒ 与 walk 跑过的时机有关；
  另外 `Node.Tracer.Walker` 是 `__getter.walker` 缓存字段，一次 flush 就整个丢掉、下次读时新建
  ⇒ 「flush 后不重算」只在没新建 walker 的路径上成立，解释了两种时机结果不同。
- **顺手清面板**：上一轮清理时新引入的 `script/parser/ast/exp.lua` 的
  `---@cast exp LuaParser.Node.Base` 被面板判成 `cast-type-mismatch` ⇒ 改成
  `---@diagnostic disable-next-line: inject-field`（字段已声明在 `Node.Base`，别名挂不了字段）；
  加上复现文件缺 `@return` 的 7 条 `incomplete-signature-doc` ⇒ 面板 8 → **0**。
- 台账新增 **F19**（含三次实测候选与「下一步」）；目标工程本轮无改动（276 → 276）。

### 2026-09-24（第十轮）：**不要自扫**（规则修正）

- 用户明确：**不要用本仓库 LS 自举扫描**（`--test project.external-diagnostic --test-project=<本仓库>`），
  纯浪费时间——面板（`vscodeOperator_readProblems`）才是判据：规则集不同、结果对不上
  （同一时刻面板 15 条 vs 自举 514 条）。
- 规则已改：`AGENTS.md` 第 0 节第 6 条去掉「自扫作为批量对照」那一条，明确写「**不要自扫**」；
  第 8 节的「清理诊断」同步。
- 本仓库诊断一律读面板；面板存量的**分类结论**记在本节下面的「本仓库问题面板」里，
  下面的历史自扫数字**只作沿革保留**，不再更新、也不再作为判据。

### 2026-09-24（第十一轮）：动态键标记 `unknownkey` 的字段读取（OpenSpec change #11）

- **入口**：目标工程 276 条里逐条看 `undefined-field`（10 条），发现 `service/service.lua:104` 的形状是
  `for cache in pairs(vm.cacheTracker) do if cache.dead then` —— 探针显示循环变量 `cache` 的读值 = `unknownkey` ✗。
- **成因**：`unknownkey`（动态键 `t[expr] = v` 写出来的「结构未知」成员）与 `provisional` 是一对
  「行为像 any、身份独立」的标记（两者的 `onCanCast` / `onCanBeCast` 完全一样），但只有 `provisional`
  挂了「任意字段 → any」的类（`anykv`）⇒ `unknownkey` 的字段读取走空继承表返回 `never`，
  于是「遍历被动态键写过的表」的代码一片 `undefined field`。
- **落地**（1 行）：`script/node/runtime.lua` 给 `UNKNOWNKEY` 也挂 `anykv`
  （与 `ANY` / `UNKNOWN` / `PROVISIONAL` / `TRUTHY` 一致；**不在** `Type:get` 里加特判——那是重复机制）。
- **实测**：目标工程 276 → **274**（移除 2 / 新增 0）：`service.lua:104`（`cache.dead`）与
  `test/parser_test/perform/init.lua:42`（`path:string()`）；`--test` 全绿；面板 0。
- 钉：`test/node/get.lua`（`rt.UNKNOWNKEY:get('anyField')` = `any`；去掉修复立刻退回 `never`）；
  台账新增 **F20**。

### 2026-09-28（第十二轮）：类字段的「读取可见性」与「赋值要求」分开（OpenSpec change #12 `class-field-visibility`）

- **入口**：目标工程 274 条里最后 8 条 `undefined-field`，其中 `plugins/ffi/init.lua:88/348`
  （`self.globalAsts` / `b.globalAsts`）经探针（`--probe-file=plugins/ffi/init.lua`）确认基值是**类**
  `ffi.builder`，而类的字段集里没有 `globalAsts`。
- **成因（两条，同源）**：
  1. `---@class ffi.builder` 在同文件声明两次，第二次绑定的值经 `setmetatable({...})`（**调用返回**）；
     而 `Variable.fields`（类字段的第二条来源）只认「赋值值本身就是表字面量」⇒ 字面量字段进不了类。
  2. 赋值检查把「由绑定值推断出来的字段」当成必填 ⇒ 两次绑定各自绑了一半字段，互相报
     `assign-type-mismatch`（`ffi:85` 早于本轮就存在，`ffi:340` 是被第 1 条修好后**新暴露**的）。
- **语义依据（本仓库自己的语义）**：`---@class X` + `local x = <值>` 的字段来源有两类
  —— `---@field`（声明）与绑定值的字面量（推断）。**读取**要求可见（补上「经调用返回」这条缺口）；
  **赋值**只该按声明 + 继承要求（推断字段是可见性，不是注解要求）。
  目标工程 `assign-type-mismatch` 里对 `hasMarkClass` 的额外宽松也正是这个意思。
- **落地**：
  - `script/node/variable.lua` `Variable.fields`：赋值值是 `call` / `fcall` / `select` 时
    `value:each('table', ...)` 并入其返回的表。
  - `script/feature/diagnostic/providers/assign-type-mismatch.lua`：`variable.classes` 非空
    （`tryBindCat` 的 `addClass` 结果，`---@param` / `---@type` 不填）时，要求表改成
    「各绑定类的 `---@field` + 继承字段」。
- **实测**：目标工程 274 → **270**（移除 4 / 新增 0）：`ffi` 的 2 条 `undefined-field`（88/348）+
  3 条 `assign-type-mismatch`（85 / 340 / `parser/compile.lua:5084` 的 `local state = {...}` →
  `parser.state`）；`--test` 全绿；面板 0。
- **试过未采用**（详见 OpenSpec proposal）：
  1. `Variable.fields` 不限调用、沿 value 链找表 —— 数字一样但 `test/node/variable.lua:234` 挂；
  2. 改 `Type:onCanBeCast` 的类分支（改 cast 语义本体）—— 会波及 144 条 `param-type-mismatch`；
  3. `hasAnyMember` 扩到 `intersection`（放行 `T & (any|nil)`）—— 只压 1 条且语义上 `T & any` = `T`。
- **钉 / 复现**：`test/feature/diagnostic/undefined-field.lua` 末条、
  `test/feature/diagnostic/assign-type-mismatch.lua` 末两条；
  `test/project/repro/{class-table-fields,class-setmetatable,setmetatable-fields}.lua`（0 诊断的控制组）；
  台账新增 `facts/classes.md`（F1 成立、F2 未满足）。
- **本轮新记的未决**：
  - `facts/returns.md` F3：泛型 for 的循环变量在「循环前用宽形参调用过同一个表 + 循环内嵌套 if」
    的读位置上退回**列表值** ⇒ `ret.start` 一族误报（复现 `test/project/repro/ipairs-narrow-field.lua`，
    同族 = `missing-return-value.lua:30/31`、`parser/compile.lua:3451`）。
  - `facts/classes.md` F2：`setmetatable(t, { __index = X })` 的 `MT['__index']` 泛型没绑定
    （值恒为 `T & (any|nil)`）⇒ 目标工程测试里「`---@class B` + 无继承的 `__index` 类」那条
    期望报错的用法，在**默认配置**下不报（仓库配置的面板里仍报）。

### 2026-09-28（第十三轮）：`if` 分支赋值未合并「条件不成立」那条路（受控测量后不采用，OpenSpec change #13）

- **入口**：目标工程剩余 8 条 `undefined-field` 里的 `script/vm/operator.lua:157`：
  `if c.type == 'string' or c.type == 'doc.type.string' then c = vm.declareGlobal(...) end`
  之后 `if c.type == 'doc.type.sign' and c.node ...` 报 `node` 未定义。诊断期打印（已回退）
  显示基值是**类 `vm.global`** —— 分支里那次赋值把循环变量的值（`parser.object`，有 `node`）顶掉了。
- **最小复现**：`test/project/repro/branch-assign-merge.lua`（`if c.a then c = G end` 之后读 `c.a`）。
  成因在 `W:traceIf` 的合并：只并「各分支栈」的值，没有「不走本分支」那条路的值
  ⇒ `if cond then v = X end` 之后 `v` 只剩 `X`。语义上应是 `旧值 | X`。
- **受控测量（基线 270，均不采用已回退）**：
  | 做法 | 目标工程 | 结论 |
  |---|---|---|
  | 合并时补上该路的值，取条件反面收窄（`otherSide`），无则取变量在外层的值 | 270 → **291**（移除 0 / 新增 21） | 目标那条没修掉（该路 `otherSide` 里 `c` 是 `never`），却把 F15 一族解开 |
  | 同上，但该路值优先取外层旧值 | 270 → **309**（移除 1 / 新增 40） | 目标那条修掉了，但把 `has_seen` 一族（`if not has_seen then has_seen = {} end`）放宽回去 |
  | 同上，且只放宽「分支里真正被赋值」的 id（`Stack.assigned`） | 270 → **289**（移除 0 / 新增 19） | 仍净变差 |
- **结论**：这条语义改动本身是对的，但会把 F15（`error` 没有 `never` 返回语义 ⇒ guard 之后
  真的可能走到）一族一起解开；两件事要一起做（F15 的收敛方向当年单独做也是净变差）。
  台账新增 **F21**（含两条下次的入口：`otherSide` 里的 `never` 不健全、节点 `view` 崩过一次）。
- 本轮**没有代码改动**：只落复现文件 + 台账 + 本轮纪要（OpenSpec change #13 以
  `skip_specs: true` 归档）。

### 2026-09-28（第十四轮）：动态键读取的元素推导不掺「恒假」成员（OpenSpec change #14）

- **入口**（用户点出）：`script/core/completion/completion.lua:270` 的
  `text:sub(lines[firstRow], lastOffset)` 报 `Cannot assign integer | nil to parameter integer`
  —— 之前只把它归进「`X | nil → X` 的 50 条」桶里，没逐条诊。
- **成因**：`lines[firstRow]` 的键不可静态解析（`firstRow` 是变量）⇒ 走**动态键**路径
  （`getDynamicKeyValue`）。那条路的基值取的是**槽位**值：
  `parent:getCurrentValue()`（会被 flush 清掉）→ 退回 `parent:getStaticValue()`
  = 未收窄的旧值 `integer[] | nil`（`state` 的守卫收窄没体现在槽位上），
  于是 `Union:get(unknownkey)` 把「基值为 nil」那层 nil 计进了元素类型。
- **落地**（`script/node/variable.lua` `Variable:getDynamicKeyValue` 循环里 1 行 + 小助手）：
  对 `base:simplify()` 的结果先过滤**恒假**成员（`v.truthy == NEVER`，即 `nil`/`false`，
  运行期不可索引）；全滤掉/没滤掉都原样返回。元素类型自身含 nil（`(integer|nil)[]`）不受影响。
- **实测**：目标工程 270 → **260**（移除 10 / 新增 0）：`completion.lua:270`、
  `parser/guide.lua:817`、`vm/compiler.lua:758 / 873 / 1345 / 1378 / 1447 / 1485`、
  `vm/global.lua:74`、`vm/sign.lua:274`。`--test` 全绿；面板 0。
- **试过未采用**：在 `traceRef` 的动态键分支里改用「基值的 flow 值」（给
  `getDynamicKeyValue` 加 `baseOverride` + 用 `nodeID[baseNode]` 找基值 id）——
  动态键子变量是在 `getChild` 里**转发到值链上的变量**，`parent` 不在 flow 里，
  查不到 ⇒ 0/0，回退（详见台账 F22）。
- **台账**：新增 **F22**（含一条要点：这条**没有 harness 回归钉** ——
  `TEST_DIAGNOSTIC` 与节点级构造都不复现同一形状，回归以复现文件 + 目标基线比对为准）。

### 2026-09-28（第十五轮）：字段判等收窄的「另一侧」不按补集排除（OpenSpec change #15）

- **入口**（用户点出）：`script/core/completion/completion.lua:1365` 的
  `vm.getDefs(src.node)` 报 `Cannot assign parser.object | nil to parameter parser.object`，
  且「`src` 被收窄成 `never` 了」。
- **成因**：`insertEnum` 里是一串 `elseif src.type == '...'`。`src : vm.node.object`
  （`= vm.object | vm.global | vm.variable`，其中 `vm.object = parser.object | vm.generic`）。
  **字段判等收窄的「另一侧」**（`src.type ≠ 值`）用了 `narrowed` 的**补集**：
  `type` 是多值 `string` 的成员（`parser.object` / `vm.generic`）被判成「能取到该值」⇒
  从另一侧整块排除 ⇒ 每个 `elseif` 都再丢一批 ⇒ 第 4 个分支里 `src` = `never`
  （`never` 的字段读退回注解并集 ⇒ 带 nil ⇒ 形参误报）。这与 F18（`narrowEqual` 的不等侧）
  是同一条语义，只是没落到**字段**判等上。
- **落地**（`script/node/union.lua` `Union:narrowByField`）：另一侧的成员判定不再整块取补集 ——
  ①「没有该字段」的成员保留（F18 已定）；②「字段是多值（`string`/`any`）」的成员也保留；
  只有「字段恰是该值」（单值且互相可转）的成员才排除。真值测试 `if x.field then` 传进来的
  「比较值」是**字段自己的类型** ⇒ 那种情况仍按 `canEqual` 互补（行为不变）。
- **实测**：目标工程 260 → **259**（移除 1 / 新增 0：`vm/compiler.lua:269`）；
  `--test` 全绿（同步更新 `test/node/narrow.lua` 里两条**记录旧补集行为**的断言）；
  面板 0。
- **试过未采用**：先把真值测试按 `TRUTHY`/`FALSY` 标记 gate —— 探针显示那种情况传进来的是
  `key=uri value=uri kind=union`（字段自己的类型，不是标记）⇒ gate 不生效，260 → 260
  （移除 1 / 新增 1：多出 `parser.guide.lua:488`）。
- **残留（未满足，F24）**：`completion.lua:1365` 的 `never` 修掉了，剩下的误报来自
  **`vm.generic` 没声明 `---@field node`** ⇒ `src.node` = `parser.object | nil`；
  复现 `test/project/repro/union-missing-field.lua`。方向：目标工程补注解
  （目标工程里**没有** `---@class doc.type.array` 这类具体类，`doc.type.array` 只是
  `parser/guide.lua` 表里的运行期 tag ⇒ 「收窄到子类」那条路不适用，已核对）；
  引擎侧则属 **F3**（`Node:narrowByField` 的类/实例版：字段声明比比较值宽时把基值算成
  `never`；当时只落了「传入 value 已是 never 就不收窄」的守卫，完整约束未立）——
  两条 fact 都已互相引用。
- **台账**：新增 **F23**（成立）与 **F24**（未满足）。

### 2026-09-28（第十六轮）：「表值 → 类」的缺字段不算不匹配（OpenSpec change #16）

- **入口**（用户问题）：`completion.lua:1683` 的 `param-type-mismatch`，而上面一行是
  `---@diagnostic disable-next-line: missing-fields`；用户问「上游怎么处理两个诊断报同一位置的优先级」。
- **上游机制（查证）**：
  - **没有**跨诊断的同位置优先级：按位置去重只在单个诊断内部（`script/core/diagnostics/init.lua:117-129`
    的 `mark[result.start]`）；结果汇总（`provider/diagnostic.lua` 的 `mergeDiags`）只拼接；
    禁用按**代码名**匹配（同文件 120 行 `vm.isDiagDisabledAt(uri, start, name)`），所以
    `missing-fields` 的 disable 挡不住 `param-type-mismatch`。
  - 上游这里只出 `missing-fields`，是因为 `Lua.type.checkTableShape` 默认 **false**
    （目标工程 `script/config/template.lua:432`）+ `vm.isSubType` 的门控
    （`script/vm/type.lua:572-581`：child 是 table、parent 非基础类型时直接 `return true`）
    ⇒ param/assign 那两条**不做**表形状检查，形状问题由专门的 `missing-fields` 报。
- **落地**（`script/node/type.lua` `M:onCanBeCast` 的类分支）：表值与该类**有同名交集**、
  又**缺**其它必填字段时判为相容（交集中的字段类型照旧比）；字段齐全的、与该类毫无交集的表
  （`{[1] = ...}` 这类索引构造）走原判据。就地比较不新建节点，并加 `_classCastDepth` 兜底
  （自引用字段否则爆栈）。
- **实测**：目标工程 259 → **220**（移除 23 / 新增 0），包括用户报的 `completion.lua:1683` 与
  `1365`（F24 的目标实例，连带修掉）；`vm/operator.lua` 8 处、`vm/compiler.lua` 3 处的移除行
  **与目标工程自己写的 `disable-next-line: missing-fields` 逐行对上** ⇒ 宽限与目标工程意图一致。
  `--test` 全绿（更新 `test/node/cast_type.lua:81-83`、新增 `test/node/cast_table.lua` 1 组断言）；
  面板 0；复现目录 0 诊断。
- **试过未采用**：① 无限制宽限（259 → 194，但把联合/数组值也放了 ⇒ 丢真检查）；
  ② 临时拼「已出现字段」表再 canCast ⇒ 爆栈（新节点让 cast 缓存失效）；
  ③ 只要求「有缺失」不要求「有交集」⇒ `{ [1] = ... }` 也放行，破 return-type-mismatch 的钉子。
- **台账**：新增 **F25**（成立）；F24 补记「目标实例已被 F25 连带移除」。

### 2026-09-28（第十七轮）：目标工程 `completion.lua` 的 `name` 加内联 cast（目标侧注解）

- **入口**（用户）：`completion.lua:1861` 报 `Cannot assign parser.object | truthy to parameter string`，
  问「是不是得加一下 as 注解」。
- **判断**：是目标工程侧的正解 —— 那两处 `matchKey(source[1], name)` 的 `name` 来自
  `doc.class[1]` 这类 luadoc 构造节点的 `[1]`，注解是 `[integer] parser.object|any`
  （`guide.lua:80`，对所有 parser 对象都太宽），而运行期 `[1]` 是**名字字符串**；
  目标工程自己在 1166 行就有同一写法的先例：`source[1]--[[@as string]]`。
- **排查教训**：诊断的 **range（列）** 才指出出问题的实参 —— 我先按「第一个实参」改，
  结果 220 → 220（移除 2 / 新增 2，只是位置平移）；探针（`--probe-file=… --probe-filter=@1861`）
  显示 `call(...)(string, parser.object | truthy)` ⇒ 真正报的是**第 2 个实参 `name`**
  （用户给的区间 1861:41–45 也是 `name`）。改成 `name--[[@as string]]` 后
  220 → **218**（移除 2 / 新增 0）。
- **落地**：目标工程 `script/core/completion/completion.lua` 1861 / 1884 两处
  `matchKey(source[1], name--[[@as string]])`（该处 `name` 已被 `if name and …` 守卫为真，
  所以断言 `string` 是健全的）。引擎**零改动**。
- **附带**：落 `test/project/repro/inline-cast-index.lua`（内联 cast 挂在索引读取上、
  含条件位置，都是干净的对照组）；台账 `facts/casts.md` 新增 **F2**（含那条「先看列」的教训）。
- 全量 `--test` 绿；面板 0；复现目录 0 诊断；本轮 OpenSpec change 以 `skip_specs: true` 归档。

### 2026-09-29（第十八轮）：`ret.start` 为什么会报 —— 循环变量读值退化的定位（OpenSpec change #18）

- **入口**（用户）：目标工程 `missing-return-value.lua:30` 报 `Undefined field start`，
  问「`any` 取字段为什么会报」。
- **先纠正前提**：provider 检查的是**基值**（不是 `any`）——诊断期打印给出
  `base=parser.object[] | nil exists=false`：基值是 `parser.object[]`（`Array` 不认具名字段
  ⇒ `exists = false` ⇒ 报），而悬浮看到的 `any` 是**读节点自己的值**（tracer 的宽松路径）
  ⇒ 两处用不同路径取值，才有「值是 any 却报未定义」的观感。
- **逐位置探针**（`--probe-file=core/diagnostics/missing-return-value.lua --probe-filter=ret@`）：
  `@25`（声明）= `any`、`@26`（正好是 `vm.countList(ret)` 的实参读）= `any`、
  `@30/@31`（`local rmin, rmax = vm.countList(ret)` 之后的嵌套 if，报错处）= `parser.object[] | nil`、
  第二个循环 `@39/@40` = `never` ⇒ **同一个循环变量在不同读位置取值不同**，
  且是在「调用 + 结果比较」之后退回未收窄的声明类型。
- **归因**：`returns` 声明 `parser.object[]?`，元素是 `parser.object | nil`，`start` 本来就有
  ⇒ 按注解不该报 ⇒ **我们的**缺口（循环变量/元素解析），不是目标工程注解问题。
  两个候选诱因（下一步二分确认）：① `ipairs(<未收窄的 parser.object[] | nil>)` 的元素/泛型 V 退化；
  ② `W:traceLink` 的「间接窄化」→ `W:traceCallEqual` 按形参注解反推实参，把 `ret` 写成
  `parser.object[] | nil`（形参 `list: parser.object[]?`）。
- **本轮无代码改动**：只做定位 + 台账（`facts/returns.md` F3 追加证据与归因）+ 纪要；
  OpenSpec change 以 `skip_specs: true` 归档。全量 `--test` 绿、面板 0。

### 2026-09-29（第十九轮）：二分 `ret.start` 的元凶（OpenSpec change #19，无代码改动）

- **入口**：接第十八轮的两个候选，做受控二分（基线 218）。
- **候选 ②**（`W:traceLink` 的间接窄化 → `W:traceCallEqual`：对结果做比较时按**形参注解**反推实参）
  **就是元凶** ✓：把那段整块停掉 ⇒ `missing-return-value.lua:30/31` 消失；
  但整体 **移除 6 / 新增 7**（净 +1）⇒ **不可整段停**：它同时修掉 `compile.lua:2789`、
  `vm/operator.lua:199/205/223`，并挡住 `cli/doc/export.lua:122`、`newline-call.lua:46/49`
  —— 是**承重**机制。
- **候选 ①**（`ipairs(<未收窄表>)` 的元素解析）**不是**成因：停掉 ② 后复现文件里
  `ret` 各位置都回到 `repro.Obj`。
- **目标侧候选**（实测 218 → 217：移除 2 / 新增 1 ⇒ 未采用，已回退）：
  `vm/function.lua:291` 的 `---@param list parser.object[]?` 太窄 —— 7 个调用点里 6 个传单节点
  （`source.args`、`return` 节点；按目标工程自己的约定「节点 = 带编号子项」），
  只有 `function.lua:203` 传真数组。放宽成 `parser.object | parser.object[] | nil` 后
  30/31 消失，但本体 `local lastArg = list[#list]` 读值变宽、`lastArg.type == 'call'` 的收窄没生效
  ⇒ `function.lua:319` 新增一条。**要两处一起改**（参数注解 + 本体元素读），
  否则先把「字段判等收窄没作用在索引读值上」那个缺口修掉。
- **归因更新**：F3 不再是「循环变量的元素解析」单一成因，而是**目标工程形参注解太窄 +
  参数反推按形参注解写回变量**两者叠加（反推本身是承重机制）。
- 本轮无代码改动：二分补丁与目标工程改动均已回退，目标基线 218（0/0）；`--test` 全绿、面板 0。

### 2026-09-29（第二十轮）：目标工程 `countList` 注解 + 元素读两处一起改（OpenSpec change #20）

- **接第十九轮**（用户选了「目标侧两处一起改」）：
  1. `script/vm/function.lua:291`：`---@param list parser.object[]?` →
     `parser.object | parser.object[] | nil`（7 个调用点里 6 个传单节点：`source.args`、`return` 节点）；
  2. `script/vm/function.lua:300`：`local lastArg = list[#list]` →
     `local lastArg = list[#list]--[[@as parser.object?]]`
     （参数放宽后元素读是并集；断言回节点，`?` 保住原来的 `if not lastArg` 判空）。
- **实测**：目标工程 **218 → 216（移除 2 / 新增 0）**：
  `core/diagnostics/missing-return-value.lua:30/31` 消失，且不再冒出上一轮试出的
  `function.lua:319`；本轮两条一起改 218 → 216 ✓（只改注解那步是 -2/+1）。
- 全量 `--test` 绿（本仓库零改动）、面板 0；新基线存 `tmp/20-base-final.txt`（216）。
- **余下的引擎侧候选**（本轮用目标侧 cast 绕过，仍记台账）：
  ① 「字段判等收窄」作用在索引读出来的值上不生效（`list[#list]` 后 `lastArg.type == 'call'`
  没能收窄并集；其中「字段不存在 ⇒ 读值 never」被判成「可能相等」也是原因之一）；
  ② 「参数反推写回变量」是否该只作用于该次读取（整段停是净变差）。

### 2026-09-29（第二十一轮）：`---@noreturn` 落地（OpenSpec change #21 `noreturn-narrowing`）

- **入口**：用户报 `script/json-edit.lua:405` 的 `return-type-mismatch` 问「是不是判太严」。
  先做语义判断 → **注解没错，是我们漏了「永不正常返回的调用终止分支」这条语义**：
  守卫 `if not i then decode_error(...) end` 之后 `statusPos` 仍带 `nil`（`decode_error` 是
  `error(...)` 的包装），写进表字段后与 `---@return {… f: integer …}` 冲突。
  插桩 `Node.Table:onCanBeCast` 打出的失败键是 **`f`**（`act` 带 nil、`exp=integer`）；
  合并没丢字段（`addChilds` 打出的键集 `{d,s,v,f}` 齐全）。
- **落地**（三处）：
  1. `---@noreturn`：**不注册 cat parser**（未注册 subtype 的 cat 就是普通 `Cat`，
     与 `---@async` 同路），coder 在 `getCatGroup` 里按 `subtype` 认 → `setNoReturn()`；
  2. 推断：`Node.Function:isNoReturn()` 看**自身 flow 末位 unit** 是否是对 noreturn 的调用
     （`ls.node.tailCallNoReturn`，walker 与推断共用同一份判定；记忆 + 环保护）；
     flow 由 `finishTracer(funcKey)` 发射 `setFlowTracer` 挂到函数节点上；
  3. 收窄：`W:traceIfChild` 里 `traceBlock` 之后，末位 unit 是 noreturn 调用 → `terminated`；
     判据收严（未知被调用者、多目标里有任一能返回 → 不终止）。
- **实测**：目标工程 **216 → 199（移除 17 / 新增 0）**（`tmp/cmp-01.txt`），
  含 `json-edit.lua:405`、`json.lua`/`jsonc.lua` 各 4 条 `param-type-mismatch`、
  `tools/lua51.lua:170/204/205/206`（= F15 的老证据，那个 open 条目本轮关闭）。
  比 proposal 预估的 12 条多 5 条（`parser/lines.lua`、`proto/converter.lua`、`text-merger.lua`、
  `parser/compile.lua:3368`）。
- **试过未采用**：`Node.FCall` 值位置给 `never`（216 → 199 不变、耗时 9.74s → 10.12s，+3.9%，回退）；
  复用 meta 里既有的 `---@throw`（DSL 形式带条件语义，会把 `assert(v)` 之后误判为不可达）。
- 全量 `--test` 绿、`tools.facts` 绿、本仓库面板 0（面板里 2 条 `doc-field-no-class` 是
  `---@field` 位置写错，已移进类注释块）。台账：`narrowing.md` F26 新增、F15 关闭，
  另记 `view.md` V1（诊断消息里因 `checkSkip` 判环把字段藏成 `...`，本轮不动实现）。
- **顺带确认**：`[Intersection] values cycle detected` 那条日志改动前后都出现 1 次（既存噪声）。

### 2026-09-29（第二十二轮）：`compile.lua:459` 的 `nestOffset` —— 收窄值被 flush 清掉后按需重算（OpenSpec change #22 `narrow-flush-rewalk`）

- **入口**：用户报 `script/parser/compile.lua:459`「Cannot assign `integer | nil` to parameter `integer`」，
  说 `nestOffset` 上面判过空。**语义判断：代码本身没问题**（`if nestOffset and nestOffset < finishOffset then`
  的守卫成立），是我们的读值问题。
- **定位**（探针 + 两处插桩）：
  - 探针 `--probe-file=parser/compile.lua --probe-filter=var:nestOffset`：该读点 view = **integer**；
  - 插桩 `param-type-mismatch`：`rawKind=variable tracer=true cv=nil value=select view=integer | nil`
    —— 有 tracer，但 `getCurrentValue()` 为 nil，`.value` 退化成静态值（`sfind` 那句被编译成 `rt.select(call,1)`）；
  - 插桩 `W:traceRef`：walker 确实算出过 `integer` 并写回过 ⇒ **收窄值后来被清掉了**。
- **根因**：`Node.Variable.currentValue` 是 getter 字段，`class.flush` 会清它；而 `W:start` 的 `started`
  让 walker 只走一次 ⇒ flush 之后不重算。台账 `narrowing.md` F27（与 F19 同根因）。
- **规模**：同插桩统计 —— 199 条里 `param-type-mismatch` 有 **15 条**属于这一类。
- **四次候选实测**（前三次 + 在 `value` getter 里按需重走均 `C stack overflow`，细节在 F27；
  关键教训：在 getter 里重走会把**求值环**重新喂活，`skipping 1981 levels`）。
- **落地**：触发点移到**诊断 pass 边界**（`ls.feature.diagnostic(uri)` 拿到 vfile 后遍历 `coder.map`
  的 tracer 逐个 `Node.Tracer:restart()`，每个 tracer 每 pass 至多一次）+ `W:start` 的 `walking` 护栏
  + `xpcall` 异常清理 + `hasWalker` 标记（不为没用过的 tracer 建对象）。
  回归测试：`test/node/tracer.lua` 两组（flush 后 `restart` 恢复收窄 / 不 `restart` 退化成 `integer | nil`）。
- **数字**：目标工程 **199 → 156（移除 36 / 新增 1）**，比预估的 15 条多 21 条 ——
  **F19 的 `child.*` 一族（29 条 need-check-nil）也一并消失**，F19 关闭；
  新增的那 1 条是 `compile.lua:3375:42` 的 `undefined-field`
  （`child and child.finish` —— 值位置 `and` 右操作数拿不到左侧收窄，F4 残留；净 −35）。
  **说明**：本轮当时的记账写成「新增 0」，是统计比对输出时正则漏了缩进行的 `+` 行；
  2026-09-30 复核 `tmp/cmp-final3.txt` 更正为「新增 1」（`cmp-01`（#21）与 `cmp-not-unit2`（#23）复核无误）。
  扫描耗时 10.3s → 10.56s（无回归）；全量 `--test` 绿、`tools.facts` 绿、面板 0。
- 余下的同形家族（`op.add<...>`/模板串味的 66 条）另论，未在本轮范围。

### 2026-09-30（第二十三轮）：值位置 `not` 的子树从没被走（OpenSpec change #23 `tracer-not-unit`）

- **入口**：用户报 `script/plugins/astHelper.lua:72`「Cannot assign `parser.object | nil` to parameter `parser.object`」，
  同样是「上面判过 arg 了还有 nil」。**语义判断：代码没问题**。
- **定位**（探针 + 插桩）：
  - 探针细查两个读点：返回值读 `var:arg@72:61-72:63` 的 `currentValue = parser.object` ✓，
    实参读 `var:arg@72:44-72:46` 的 `currentValue = nil`、`staticValue = parser.object | nil` ✗；
  - 插桩 `W:traceRef`：整轮**一次都没**以该别名进入 ⇒ 该 ref 压根没被走；
  - `--probe-flow` 看到 flow 形状：`{'if', {'return', {'condition', ref arg@71}, {'not', {'not', {refs...}, {call...}}}}}` ——
    实参 ref 嵌在 `'not'` 里，而 `W:traceUnit` **没有 `'not'` 分支**（只有 `and`/`or`）。
- **修法**：把 `W:traceUnit` 的 `and`/`or` 分支扩成 `and`/`or`/`not`（只遍历子树让内部 ref 拿到
  `currentValue`，不做真值收窄）。与上一轮 F27 区分：那是「算过被 flush 清掉」，这是「压根没算」。
- **数字**：目标工程 **156 → 154（移除 2 / 新增 0）**：`plugins/astHelper.lua:72` 与
  `core/diagnostics/undefined-doc-name.lua:26`；扫描耗时 10.41s（无回归）。
  回归测试 `test/node/tracer.lua`（撤掉修法立刻红：`expected: integer, actual: integer | nil`）。
- 全量 `--test` 绿、`tools.facts` 绿、面板 0；台账 `narrowing.md` F4 更新（值位置 `not` 子树已走）。

### 2026-09-30（第二十四轮）：面板残留 `compile.lua:3043` 的定位与**复现手段**（OpenSpec 未开轮，无代码改动）

- **入口**：用户刷新面板后 `compile.lua:3043` 仍在（问「是不是我粘贴错了」）。
  **不是粘贴问题**：面板 LS 确实在跑 HEAD 代码（面板里有 #22 新增的 `compile.lua:3375:undefined-field`、
  没有 #23 修掉的 `astHelper.lua:72`），而它仍报 `compile.lua:3043/3044`（`if child then … child.start`）。
- **两侧对比**：
  - 批量 harness（全新一次性分析）**不复现**：默认配置、载入目标工程 `.luarc.json`（`Lua 5.5`）、
    甚至「`flushCacheNow` + 第二趟」都是 154 条、没有 3043/3044。
  - 面板与批量 harness 的其它差异：面板忽略 `/meta`、`/3rd`、`/libs`（harness 仍载 456 个文件），
    且面板是**增量逐文件**分析、会话里有大量 flush。
- **复现手段（本轮主要产出，实测）**：在 pass 边界除 `tracer:restart()` 外，
  **把「本次 walk 写过的收窄节点」也 flush 掉**（`W:markNarrowed` 记录 + `rt:lockCache/unlockCache`
  一次 flush 批次）⇒ 批量 harness 立刻精确复现面板那批：**156 → 193（移除 3 / 新增 32）**，
  新增的 32 条正是面板的 `compile.lua:1290/1387/1407/3043/3044/…`。
- **定位结论（2026-09-30 续）**：不是「重走写不回」单点问题，而是 **F2（错值掩盖）+ flush（暴露）**：
  1. 插桩 `W:traceVar`/`W:traceRef`：每次 walk 里 `local child` 的静态值都是 **`nil`**（F2，
     `parseExp()` 是无注解递归局部函数）⇒ `if child then` 分支判死 ⇒ 分支内读点被写成 **`never`**；
     `never` 不含 nil ⇒ `need-check-nil` 不报 ⇒ 批量 harness「看起来已修好」；
  2. 插桩 `need-check-nil`：真实 flush 把 `never` 冲掉 ⇒ 读值退回 `parser.object | nil` ⇒ 报错
     （强制 flush 场景实测 `cv=nil value=nil`）。
- **两条改法实测后否决**（都已回退）：`restart` 里顺手 flush 收窄节点（强制 flush 场景 156→193
  = 精确复现面板那批；普通过程 154→174）；walk 内写入 `skipFlush`（154→174，移除 10 / 新增 25，
  且把 #21/#22 修好的族带回来 ⇒ `setCurrentValue` 的 flush 是承重的）。
- 本轮**无代码改动**（回退后工作区干净）；台账 `returns.md` F2 追加完整链条 + 两条实测 + 下一步入口、
  `narrowing.md` F27 追加「面板残留 + 复现手段」；change `narrow-rewalk-restore` 归档（`skip_specs`）。
  下一步：修 F2 —— 从「`getStaticValue()` 为什么给出真 nil」入手，验收指标 =
  强制 flush 场景 193 → 154、面板重启 LS 后 `compile.lua:3043/3044` 消失。

### 2026-09-30（第二十四轮·续）：用调试器在活 LS 里定位 `Select.value` 的 stale nil

- **手段**：attach `🍄attach`（`127.0.0.1:11466`，sourceMaps 把 `script/*` 映射到本仓库）。
  对面确实是**本仓库的 4.0 构建**（`ls.env.ROOT_PATH = d:\github\vscode-lua-4\server`），
  服务的正是目标工程（`file:///d%3A/github/vscode-lua/server`，name=server）⇒ 面板那批就是它产的。
  主线程断点有效（先在 `event-loop.lua:30` 验证）。**关键坑**：`vfile.diagnostic` 按
  `calculated && version == vfile.version` 命中缓存 ⇒ 不 `calculated = false` 就根本不会跑 provider
  （第一次「断点不命中」就是这么来的）。
- **活进程实测**：
  - LS 缓存里那份 `compile.lua` 结果 **30 条含 `3043/3044`**；强制 `calculated=false` 重算后 **63 条不含**
    （need-check-nil 变成 3411/3417/…）⇒ 「首趟分析的残缺结果被缓存」。
  - 落盘探针（`Select.value` 取到 nil 时写栈）给出三条同形栈：
    `undefined-field provider → vfile:getNode → Variable.value → tracer:trace()
     → traceIf/traceIfChild/traceCondition/traceConditionUnit/traceEqual/traceByValue
     → isMultiValue/finalValue → Select.value`
    ⇒ **第一次读它的是诊断 pass 里的 tracer walk**（不是 coder 期），此刻返回集合还空 ⇒ `nil` 被缓存。
  - 活状态：`local:child@3033 => { parent: { [1]: nil } }`、`select#1@3033 => nil`，
    同一时刻函数 `retList=[1,1]`、`returnsPack` 视图完整 ⇒ 是「早期 nil 被缓存」，不是函数没返回值。
- **依赖边现状**（代码坐标）：`select.lua:53-54` 有 `head:addRef(self)`（call→select ✓）、
  `fcall.lua:125-126` 有 `head/args:addRef(self)`（head 变量/实参→call ✓），
  但**函数节点没有出边**：`matchedFuncs` 不登记 `f:addRef(call)`、`addReturnList` 只 insert 不 flush
  ⇒「返回集合补齐」传不到 call/select。
- **失效为什么难做**（本续实测）：单独 `addReturnList → flushCache()` = 批量 **0/0**（不炸也没用）；
  一旦登记 `f:addRef(call)` 再清（eager 或只 `class.flush`）⇒ **147k 层爆栈**（`intersection.lua:19`，
  在 `undefined-field` provider 里）。机制修正：**不是「缺缓存所以不收敛」**（首次求值同样无缓存却收敛），
  而是**事后清缓存会新建等价节点、身份型环保护失效**，叠加「每条 `return` 都触发、与别的文件求值交错」
  ⇒ 整片图的记忆被反复抹掉 ⇒ 发散（先例：`classes.md` F25「试过 #2」）。
- **候选与决定**：
  - **A（窄、安全，用户暂不采用，仅记账）**：`ls.scope.onDidLoad` 那次刷新前清 `calculated`，
    让索引就绪后的重算覆盖首趟残缺结果（实测重算不再出 3043/3044）。
  - **B（正、难）**：让函数→call/select 的失效不破坏交集收敛（打标记 + 静默期重算；或提前 `addReturnList`）。
  - **C（目标侧）**：给无注解递归函数补 `---@return`（注意别引入新诊断）。
- 本轮**无代码改动**：调试探针（`select.lua` 的落盘 traceback、`need-check-nil.lua` 的 f2 日志）
  均已 `git checkout` 撤掉；探针产物（`log/f2-*.txt` 1838 个、`log/select-stale-*.txt` 3 个）**已于第二十八轮清理**，
  结论全部留在台账 `returns.md` F2，不再需要原始落盘。
  台账 `returns.md` F2 已补「调试图定位 + 依赖边现状 + 失效难做的机制 + A/B/C 候选」；`tools.facts` 绿。

### 2026-09-30（第二十五轮）：统一求值上下文与失效时机（OpenSpec change #25 `eval-context-unify`，分 4 步落地）

- **动因**：定位 F2 / F27 时反复撞在「**求值期发生失效** ⇒ 节点换身份 ⇒ 基于身份的环保护失效」
  （实测 147k 层爆栈，`classes.md` F25 是同一现象的前例）。所以先把地基（求值上下文 + 失效时机）统一。
- **第 1 步（ctx + 入口锁，零行为变化）**：`runtime` 新增按**协程隔离**的求值上下文栈
  `enterEval/exitEval/evalContext/withEval`（以 `coroutine.running()` 为键的弱键表 —— LS 的 task 会交错，
  单一栈会弹错协程的 ctx）；最外层 `enterEval` 同时 `lockCache()`、`exitEval` 同时 `unlockCache()`
  ⇒「求值期不失效 + 静默点批量 flush」一步到位。`Node.ResolveContext` 扩 `inProgress`。
  诊断按文件入口接 `withEval`（注意 `withEval` 与闭包都要标 `---@async`）。
- **第 2 步（状态入 ctx）**：**2a 不做** —— `union/table/variable` 的 `visited` 是**每次遍历**的环保护，
  接 ambient 会让同一次求值里第二个独立遍历吞掉合法的重复访问（`union:each/every` 的 `visited` 还是公开 API 参数）
  ⇒ per-traversal 去重由各自内部维护。**2b 已做** —— `intersection` 的 `buildingValues`/`buildingHasGeneric`
  /`taskDepths`/`depth`（**结构签名键**）从模块全局搬进 `ctx.intersection`（`Node.Intersection.EvalState`），
  无 ctx 退回模块级；顺带消掉「异常中途逃逸 ⇒ 模块级残留 `true` ⇒ 同签名求值永远返回 `{}`」的坏状态。
  **结构键不能换成身份键**（身份随节点重建失效）。
- **第 3 步（占位入 ctx）**：`Node.Variable.__getter.value`（全仓库唯一把占位写进缓存字段的地方）
  改为 `ctx.inProgress[self]`，重入时 `return placeholder, false`（**占位不缓存**）；
  无 ctx 退回旧写法。`rt.PROVISIONAL` 作为类型/识别标记全保留。
- **第 4 步（防回归）**：`flushCacheNow` 加 test 断言「`cacheLocked > 0` 不得旁路失效」——
  全量测试与目标工程扫描**零命中**（说明不变量在当前代码里成立）；
  新增 `test/node/eval-context.lua`（ctx 嵌套可见 / 异常出栈 / 失效推迟到出栈后生效）。
- **数字**：每步后目标工程 **154（removed 2 / added 0，与改前一致）**、全量 `--test` 绿、面板 0；
  `[Intersection] values cycle detected` 日志 2 → 2；耗时 A/B 基线 10.26s → 第 1 步 9.88s（无回归）。
  **F2/F27 族未顺带消失**（符合预期：那两条的 stale 值是 `Select.value`/`FCall.returns`，不在 `Variable.value`）。
- 台账：新增 `facts/eval-context.md`（E1 求值期不失效 / E2 per-eval 与 per-traversal 分开 + 结构键 /
  E3 占位只放 ctx / E4 面板缓存的跨文件陷阱），与 `returns.md` F2、`classes.md` F25 交叉引用。

### 2026-09-30（第二十六轮）：F2 依赖边方案在新地基上重试 —— 仍爆栈，归因修正为「深度爆炸」（OpenSpec change #26，无代码改动）

- **动机**：`eval-context-unify`（#25）把「求值期不失效」与 `intersection` 的**结构签名键环保护**落地后，
  值得重放 #24 炸掉的那版 F2 修法（`FCall.matchedFuncs` 登记 `f:addRef(self)` +
  `Function:addReturnList → flushCache()`），验证「清缓存 ⇒ 节点重建 ⇒ 身份键失效」这个旧归因。
- **结果**：**仍 147014 层爆栈**（`script\class.lua:593 → intersection.lua:154 buildValues →
  intersection.lua:254/270 → intersection.lua:382 onCanCast → node.canCast`，起点 `undefined-field provider`）。
- **归因修正**（已写进 `facts/returns.md` F2）：这不是签名环 —— **结构键也拦不住**，因为
  `buildValues` 每层都经 `rt.intersection(parts)` **新建交集节点**、签名各不相同 ⇒ 没有"同签名再次进入"；
  而 `values` getter 里的 `enterDepth` + `DEPTH_LIMIT = 64` **没有拦住这条路径**
  ⇒ 待查：这条链是否都在计数内、`taskDepths` 的 task 键在递归里是否稳定。
- **结论**：**F2 的依赖边方案在「深度爆炸」修掉之前都不可能采用**；下一条入口二选一：
  ① 查 `DEPTH_LIMIT` 为何没生效；② 目标侧 C 方案（给无注解递归函数补 `---@return`）。
- 实验已回退；目标工程仍 **154**（0/0）、全量 `--test` 绿、面板 0（本轮无代码改动）。

### 2026-09-30（第二十七轮）：`visited` 传递的审计与同形样板收敛（OpenSpec change #27 `simplify-dedup`）

- **动机**：引入求值上下文（#25）后，回头审计 30 处 `visited` 站点，看哪些「自己传 visited」可以去掉。
- **审计结论（逐处看过）**：
  - **per-eval（跨节点互递归）**：`resolveGeneric` 家族（`param_of:41`、`select:102`、`spread:137`、
    `table:578`、`tuple:197`、`union:372`）**已经是 `ctx.visited`** ✓ 无需再改；
  - **per-traversal（每次遍历）**：`simplify` ×6、`isTableLike` ×3、`each/every/findValue` ×3 ⇒
    **不能去掉**（共用会吞掉同一次求值里第二个独立遍历的合法重复访问，`facts/eval-context.md` E2）；
  - **各自的局部图去重**：`runtime-helper:9`、`variable:1103/1269/1320`、`union:124` ⇒ 作用域自足；
  - **渲染/调试专用**：`table:706-734`（viewer）、`view.lua`、`tools/inspect.lua` ⇒ 另一套机制。
  ⇒ 「以前独立的 visited 传递」绝大部分**是必要的**；唯一可整理的是 6 处**完全同形**的 `simplify` 覆盖体。
- **落地**：`script/utility.lua` 新增 `ls.util.simplify(node, visited)`（「沿 `.value` 链委派 + visited 防环」
  的唯一实现，与既有 `ls.util.visited` 配对；注释里标明是 **per-traversal** 语义、不要换成 ctx）；
  **共 11 处**完全同形的 `simplify` 覆盖体各收敛成一行：`param_of` / `select` / `spread` / `subtract` /
  `ternary` / `variable`（第一轮）+ `call` / `fcall` / `field` / `index` / `list`（第二轮，第一轮漏了这 5 处）；
  另把 2 处「线程式手写守卫」换成 `ls.util.visited`（`union:isTableLike`、`variable:hasAssignedField`，
  与同族实现保持一致）。**不动基类** `Node:simplify`（默认 `return self`，改成"沿 value 委派"会改变
  `Node.Field` 等依赖默认的类）。
  其余手写 `visited`（`class.lua` 的按名去重、`completion/string.lua` 的别名链、`node.lua` 的链式循环、
  `runtime-helper.lua` 的队列遍历、`variable.lua:1103/1261` 的局部递归、`union.lua:124` 的集合去重）
  **形态不同、作用域自足，不收编**（收编只会加间接层）。
- **数字**：两轮合计 `14 files changed, 31 insertions(+), 106 deletions(-)`（净 **-75 行**）；
  目标工程 **154（removed 2 / added 0）**、全量 `--test` 绿、面板 0（零行为变化）。

### 2026-09-30（第二十八轮）：求值入口收口 —— 跳转类入口接 `withEval`（OpenSpec change `eval-context-entries`）

- **动机**：#25 只把求值期包在三处（按文件诊断的 task body、hover、completion），跳转类入口
  （definition / references / implementation）**未包** —— 它们的 provider 会读 `vm:getNode` /
  `variable:getEquivalentLocations` / `node.value`（即一定触发求值），求值中途登记的失效会让节点换身份，
  身份型环保护随之失效（先例：F2 的 147k 层递归）。不补齐时「求值期不失效」这条在跳转请求上不成立。
- **落地**：三个 capability 文件在**调用点**各包一层 `scope.rt:withEval(...)`
  （`---@async` 贴调用、闭包不换行、结果经闭包外 `local results` 带出），共 15 insertions / 3 deletions。
  包装位置定在 capability 调用点，**不下沉到 `ls.feature.*`**：下沉会让测试与内部调用路径也隐含
  「求值期」语义，且与已落地三处写法不一致。
- **让出安全性（单独核对）**：入口内 `ls.scope.waitReady` 会经 `ls.await.yield` 让出，
  而 `resume` 用 `presume(co)` 回到**同一协程**（`script/tools/await.lua:58`）⇒ `exitEval` 能拿到同一把栈，
  锁不会因让出而泄漏（这是「包在调用点」成立的前提）。
- **数字**：目标工程 **154 → 154（移除 0 / 新增 0）**（批量扫描走诊断 provider、不经过这三个入口，
  故期望与实测均为 0/0）；全量 `--test` 绿（`[Intersection] values cycle detected: 2` 与基线一致）；面板 0。
- **收尾清理（无代码改动）**：删掉 `log/f2-*.txt` + `log/select-stale-*.txt`（1841 个探针落盘）与
  `tmp/scan-*.txt` 中 44 个旧基线，**只保留当前基线 `tmp/scan-154.txt`**（后续轮次比对仍要用）。

### 2026-09-30（第二十九轮）：F2 爆栈的真正归属 —— 护栏装错了层，落地 `canCast` 深度上限（OpenSpec change `f2-depth-limit`）

- **动机**：F2 的依赖边修法两次实测都在 **147014 层**爆栈，归因是「深度爆炸」；但 `intersection` 明明有
  `enterDepth` + `DEPTH_LIMIT = 64`。要查的是「它为什么没拦住」。
- **取证（三轮临时插桩，事后全部 `git checkout` 撤掉）**：先重放 change #24 的依赖边补丁复现爆栈
  （`class.lua:593 stack overflow`），再读数：`values` getter 的**嵌套**最大值 `maxNesting=9`、
  `intersection` 构造嵌套 `maxInitNesting=1`、守卫计数 `maxD=19`、`bailDepth=0`、
  `states=0 / tasks=0 / rts=1`。
  - 三个候选中**排除**「状态分片（跨 runtime/ctx）」（`states=0`、`rts=1`）与「任务键分片」（`tasks=0`），
    **坐实 M3：加深的链根本不走那两个 getter** —— 失控在 `Node:canCast` 的递归
    （`canCast ↔ onCanCast/onCanBeCast`；`logOverflow` 落盘的 traceback 里
    `node.lua:261 ↔ union.lua:55 ↔ table.lua:405 ↔ node.lua:267`，`skipping 8833 / 9989 / 11982 levels`）。
  - 为什么剪不掉：`castCache` 的环保护键是**身份路径** `{self, other}`，而这条链**每层都新建节点**
    （`buildValues → rt.intersection(parts)`）⇒ 身份永不重复。
- **落地**：`script/node/node.lua` 加 `CAST_DEPTH_LIMIT = 64`（`M:canCast` 改深度包装、
  原实现挪到模块级 `castImpl`；超限按 unknown 宽松 `true` 放行，复用 `castCache` 命中 `'unknown'` 的既有语义）；
  `runtime.lua` 加 `Runtime.castDepth`，并在 `flushCacheNow` / `reset` 一并清掉（异常穿出不留「永久宽松」）。
- **数字**：**仅护栏** 目标工程 154 → 154（移除 0 / 新增 0，零行为变化）；
  **护栏 + 重放 F2 依赖边补丁（仅实验，不落地）** 154 → **149**（移除 5 / 新增 0）且**不再爆栈**
  ⇒ F2 的依赖边方案从「不可采用」变为**可采用**（另开一轮带面板验证）。全量 `--test` 绿、面板 0。
- **台账**：`casts.md` 新增 F3（机制 + 数字 + 试过未采用）；`returns.md` F2 补「前置障碍已解除」。

### 2026-10-08（第三十轮）：F2 依赖边落地（OpenSpec change `f2-dependency-edge`）

- **背景**：上一轮查明 147k 爆栈是 `canCast` 护栏缺失（已修），F2 的依赖边方案从「不可采用」变「可采用」。
  本轮把那条边补上：`script/node/fcall.lua` 的 `matchedFuncs` 里 `f:addRef(self)`（函数 → 调用反向依赖）
  + `script/node/function.lua` 的 `addReturnList → flushCache()`（返回集合变化 ⇒ 重算）。
- **踩坑（重要，已写进台账）**：第一次落地时我在 `Runtime:flushCacheNow` 里顺手清了 `castDepth`（想兜异常泄漏），
  结果**护栏形同不存在** —— 依赖边让失效在递归**中途**频繁发生，一清计数就归零，
  立刻复现 `intersection.lua:151` 栈溢出。去掉该行即恢复。
  ⇒ 计数只在 **pass 边界**复位（`ls.feature.diagnostic` 入口 + `Runtime:reset`），绝不在失效点清。
- **数字**：目标工程 **154 → 149（移除 5 / 新增 0）**；移除的正是**同族**：
  `compile.lua:3365(x2) / 3375 / 3411 / 3417`（`child` / `exp` 的 `need-check-nil` / `undefined-field`，
  与面板的 `3043/3044` 同形 —— 同源于「早期空返回集合被缓存」）。
  全量 `--test` 绿、`tools.facts` 绿、本仓库面板 0。
- **面板侧已确认（2026-10-08 用户确认）**：目标工程面板里的 `compile.lua:3043/3044` 一族**不再报**
  ⇒ F2 **已满足**（批量 + 面板两侧都成立）；`narrowing.md` F27 记「该残留由 F2 解释，
  不需要再改『重走』」。
- **台账**：`returns.md` F2 记「依赖边已落地 + 数字 + 面板待确认」；`casts.md` F3 补「失效点不得清计数」的坑。

### 2026-10-08（第三十一轮）：`param-type-mismatch` 分诊 + 落地「`X | any` 等价于 any」（OpenSpec change `any-member-relaxation`）

- **动机**：分诊参数类型不匹配 88 条（先按文件/消息形状分组：`vm/compiler.lua` 13、
  `vm/sign.lua` 12、`provider/provider.lua` 9、`vm/type.lua` 7 …，再取代表点做最小复现）。
- **发现（引擎内部不一致）**：同一声明 `---@field [integer] Node|any` 的两种用法结果不同 ——
  **赋给** `string` 不报、**传给** `string` 参数却报。原因是**赋值**检查早就有 `hasAnyMember`
  规则（`assign-type-mismatch.lua` 注释写明「`X | any` 等价于 any」），而**参数/返回值**检查没有。
- **排除的诱因**：把 `Runtime` 的 `ANY.truthy` preset 从 `TRUTHY` 改成 `ANY`，只把消息文字从
  `parser.object | truthy` 变成 `parser.object | any`，**误报仍在**（拦路成员是具体类，不是 `truthy`）
  ⇒ 该实验已回退。
- **落地**：`script/feature/diagnostic/define.lua` 新增共享判定 `hasAnyMember`；
  `assign-type-mismatch.lua` 改用它（行为不变）、`param-type-mismatch.lua` 的 `canAssign`
  与 `return-type-mismatch.lua` 的返回值循环各补一处放宽；两处测试各加「带 any 不报 + 不带 any 必报」成对两例。
- **数字**：仅 param 放宽 **154 → 133（移除 21）**；param + return **154 → 130（移除 24 / 新增 0）**
  （24 里含上一轮 F2 依赖边的 5 条）。全量 `--test` 绿、`tools.facts` 绿、本仓库面板 0。
  剩余 130：`param-type-mismatch` 72 / `assign-type-mismatch` 48 / `return-type-mismatch` 5 /
  `undefined-field` 3 / `need-check-nil` 2。
- **分诊其余家族的判定**（新台账 `facts/type-check.md` T2）：`set.extends` 一族约 20 条属
  **目标侧注解不一致**（字段 `parser.object[]|parser.object` 被传给只收单节点的参数，批量清可一次消掉）；
  其余以目标侧注解偏松为主（`parser.object` 的「一把抓」字段），按目标自己的注解判定成立，
  **不硬改引擎迎合**。

### 2026-10-08（第三十二轮，目标侧）：清 `extends` 一族（21 条）——声明改单节点 + 三处内联 cast

- **族**：`parser.object` 的 `extends` 字段被声明成 `parser.object[]|parser.object`（目标工程 `guide.lua`），
  于是所有「把 `X.extends` 当单个节点用」的调用点都按联合判 ⇒ 21 条
  （`vm.compileNode(X.extends)` ×13、`containsGenericName(field/arg.extends)` ×3、
  `vm.getGeneric(set.extends)` ×2、`operator.extends` ×2、`guide.eachSourceType(field.extends)` ×1）。
- **语义核查**：目标自己只在 `doc.class` 里把 `extends` 当名单
  （`luadoc.lua` 的 `result.extends[#result.extends+1] = extend`），其余（`doc.alias` / `doc.type.field` /
  函数 arg / `@operator`）都是单个类型节点（`vm/operator.lua` 里也有同义注释）；名单消费方用
  `ipairs(set.extends)`，而 `parser.object` 自带 `---@field [integer] parser.object|any`，不受影响。
- **实验（一行声明）**：改 `parser.object`（单节点）⇒ 移除 21 / **新增 1**（`compiler.lua:346` 的返回表：
  `extends = vm.cloneObject(...)` 产出 `vm.object`（含 `vm.generic`），装不进 `parser.object` 字段）；
  改 `vm.object` ⇒ **移除 18 / 新增 0** ⇒ 采用。
- **落地（目标工程 3 文件 6 行）**：`guide.lua` 的字段声明 → `vm.object`；
  `compiler.lua`（2 处）与 `sign.lua`（1 处）加 `X.extends--[[@as parser.object]]`（内联 cast 是注释，
  零运行时影响，目标工程自己也在用这个惯用法）。
- **数字**：目标工程 **130 → 109（移除 21 / 新增 0）**，基线存 `tmp/scan-109.txt`。
- **过程教训（记下避免重犯）**：用 PowerShell 改目标工程文件时，`Get-Content -Raw` 在中文 Windows 上
  按 GBK 解码无 BOM 的 UTF-8 文件 ⇒ **整文件中文注释变乱码**（已 `git checkout` 回退重做）；
  目标侧改文件一律用编辑工具，不要用 PowerShell 读写（另：`Set-Content -Encoding UTF8` 会加 BOM）。

### 2026-10-08（第三十三轮，目标侧）：清 `uri | nil` 一族（9 条）——folder 作用域用子类给必有 uri

- **族**：`scope.lua` 的 `---@field uri? uri` 是给 override / fallback 作用域用的（它们确实没有 uri），
  但 `scope.folders` / `workspace.folders` 里全是 folder 作用域（只有 `createFolder` 会建、且必然设 uri）
  ⇒ `for _, scp in ipairs(folders)` 里 `scp.uri` 一律带 nil，报 9 条
  （`furi.decode(scp.uri)` / `ws.isReady(scp.uri)` 一族）。
- **落地**（目标工程 2 文件 12 行）：新增 `---@class scope.folder: scope` + `---@field uri uri`；
  `m.folders`（含 `workspace.m.folders`）改 `scope.folder[]`；`createFolder` 返回 `scope.folder`
  （函数尾 `return scope--[[@as scope.folder]]`，内联 cast 对 **return** 检查有效）。
  顺带修正两处被暴露的注解不符：`scope._links` 声明 `table<uri, boolean>` → `table<uri, true>`
  （实际只写 `true`/nil）；`mt:eachLink` 的返回 `fun(): uri` → `next` 的真实形状
  `fun(t: table<uri, true>, i?: uri): uri?`（该方法在目标里无调用方）。
- **数字**（逐步）：只加子类 ⇒ 109 → 106（移除 6 / **新增 3**：`createScope 'folder'` 赋值 + 两处注解不符）；
  补掉那 3 条 ⇒ **109 → 103（移除 6 / 新增 0）**，基线 `tmp/scan-104.txt`（内容为 103 条）。
- **残留 5 条属引擎侧**：全是 F4「值位置 `and`/`or` 右操作数拿不到左侧收窄」
  （`libUri and furi.decode(libUri)`、`uri and ('%08x'):format(...)` 等），下一轮做引擎修法。

### 2026-10-10（第三十四轮，引擎侧）：F4 值位置 `and`/`or` 收窄的第一次尝试 —— 净变差，回退

- **目标**：`narrowing.md` F4 的最后一块 —— 值位置 `and`/`or` 的**右操作数拿不到左侧收窄**
  （目标工程残留 5 条：`libUri and furi.decode(libUri)`、`uri and ('%08x'):format(...)` 等）。
- **做法（尝试 A）**：值位置 `and`/`or` 不再平铺走子树，而是**套一层临时栈**后复用条件位置的
  `traceAnd`/`traceOr`（左侧收窄垫给右操作数继承），出栈即丢、不外传。
- **实测**：目标工程 **103 → 99（移除 8 / 新增 4）** ⇒ 净变差。
  新增的 4 条揭示**收窄不只落在栈里**：
  `completion.lua:1365`（`src.node or {}` ⇒ `src.node` 报 `undefined-field`）、
  `compile.lua:3697`（`lastValue and lastValue.finish or lastVar.finish` ⇒ `need-check-nil`）、
  `compiler.lua:1651`（`doc.extends.types or {}` ⇒ `undefined-field`）、
  `sign.lua:110`（`object.pattern and ... or n[1]` ⇒ `string | number` 传给 `string`）。
  共同点：操作数是**字段读取** ⇒ 假值侧收窄沿 `parentMap` 上行（基变量被收窄）、
  或被 `traceRef` 的 `setCurrentValue` 按收窄后的值写回读点。
- **处置**：按纪律回退（**无代码改动**，目标工程回到 103），把上面这组数字与四个实例写进
  `facts/narrowing.md` F4 —— 避免下次重走同一条「复用条件位置走法」的路。
- **下一步入口**（写进 F4）：只给「右操作数的读点」垫环境（左侧仍按旧法平铺追踪）；
  或先定位那两个持久副作用的入口再定收窄范围。

### 2026-10-10（第三十五轮，引擎侧）：F4 变体 B —— 安全但无效，回退（收窄按 read-site id 键）

- **做法（变体 B）**：值位置 `and`/`or` 仍平铺追踪（左侧与其余部分不变），只在走**右操作数**前
  把左侧收窄按**值**算好垫进一层临时栈；不调用条件位置的 `traceConditionUnit`（避开上一轮那批持久副作用），
  且只采纳**可靠事实**（`and` 为真 ⇒ 两侧为真；`or` 为假 ⇒ 两侧为假；反向不出事实 —— 否则
  `(A and B) or (C …)` 会把 `C` 里的基值凭空收成 nil，实测新增 5 条）。
- **实测**：目标工程 **103 → 103（移除 0 / 新增 0）**，即**安全但无效**；最小用例
  `---@param x string?  …  return x and f(x)` 仍报 `param-type-mismatch`。
- **根因（临时日志实测）**：垫值确实写进了栈（`[F4seed] id=x@7:18 narrowed=string`），
  但**右操作数的读点是另一个 read-site id**（`id` 按「名字@行:列」编码）⇒ 按 id 键的收窄到不了右侧读点。
  要做这条修法得另加一套**按变量（节点）键**的临时收窄通道（右操作数的读点在 `traceRef` 里先查它、
  再回退 `getStaticValue`）。
- **处置**：回退（**无代码改动**），两条尝试（A：移除 8 / 新增 4；B：0/0 但 0 移除）与根因写进
  `facts/narrowing.md` F4 —— 下一次直接按「按变量键的通道」设计，不再在按 id 键的收窄栈上打转。

### 2026-10-10（第三十六轮，引擎侧）：F4 基础值短路收窄落地（OpenSpec change `short-circuit-variable-narrowing`）

- 用户选定 `workspace/require-path.lua:81` 的 `libUri and furi.decode(libUri)`，确认是误报后要求修引擎。
- 机制：右侧临时环境按变量身份（masterVariable 或本身）键，左侧只按旧法遍历，复用当次 ref 返回值；不调用条件收窄、不向基变量反推、不写共享收窄栈。
- 完整方案实测 **103 → 99（移除 5 / 新增 1）**，新增仍是 `parser/compile.lua:3697`；去掉普通临时栈、避免重复 traceRef、跳过无变化结果、同步临时 id 均无效，未采用。
- 采用基础值范围（string/number/boolean/nil 及别名）：**103 → 100（移除 3 / 新增 0）**，本例及 `workspace.lua:196`、`provider.lua:1565` 消失；类/表与动态键留待独立排查。
- 回归：`test/feature/diagnostic/param-type-mismatch.lua` 新增 8 个短路用例，`test/node/tracer.lua` 新增不同 read-site id 的 and/or 与退出恢复两例；全量 `--test` 绿，既有 Intersection 环日志仍在、求值溢出 0。
- 基线：`tmp/short-circuit-before.txt`（103），`tmp/short-circuit-after.txt`（100）；事实记录在 `facts/narrowing.md` F4。

### 2026-10-10：短路类/表完整落地，联合体成员快照

- 对 compile.lua:3697 的 collect/apply 取证确认当次收窄没有 nil；联合体 rawNodes 携带可变包装，后续重新展开回染。节点回归以人工构造包装成员验证修复前 `string | truthy` → `truthy | nil`，复制已解析成员则稳定。
- `collectLogicValues` 对 union 结果按 narrowed.values 副本重建，取消基础值限定，恢复类/表右侧收窄；不改 Union 全局行为。**100 → 98（移除 2 / 新增 0）**，相对原始 **103 → 98（移除 5 / 新增 0）**。
- 新增节点快照回归与循环/类字段诊断用例；全量 --test 绿，既有 Intersection 环日志不变、求值溢出 0；调试会话已停止，临时取证只在 tmp/。

### 2026-10-10：下一批数组到整数索引泛型表转换

- 上轮已归档提交 0c4f37c50；本轮 change array-index-table-cast。
- utility.lua:713 的 any[] → table<integer, any> 符合数组整数键语义，确认误报。裸结构节点测试已绿，泛型参数诊断最小例失败；根因为 Node.Call 无目标侧 onCanBeCast。
- 在 Node.Call 增加复杂实例目标转换委托 other:canCast(self.value)，不改 Array/Table，不改目标注解。
- **98 → 97（移除 1 / 新增 0）**；新增 3 个诊断正负向用例、裸结构与泛型别名节点回归，全量 --test 绿，求值溢出 0。事实见 type-check.md T5。

### 2026-10-10：批扫求值边界与真实诊断对齐（在飞）

- 数组转换上轮已归档提交 6b30a516c。当前 change assignment-key-guard-narrowing。
- main.lua:41 的 if key 内方法调用：面板 0、独立 probe string、批扫报 nil；取证批扫读时 currentValue 已清，restart 后 string。coder 没漏编译，真实诊断 task 已 withEval，批扫直接调用缺失边界。
- 用户确认仅在批扫调用点补齐 withEval。**97 → 127 条，差分打印移除 3 / 新增 17**；总数与差分不对应仍待核查。main.lua、luadoc.lua、library.lua 三处旧误报消失；新增有真实问题（global.lua:276 缺 name 判空），也有守卫已成立却仍报的候选误报，分诊未完成，不能宣称收尾。
- 新增赋值键方法链正负向测试绿，全量 --test 绿，求值溢出 0。取证日志仅在 tmp/，临时 provider 插桩已撤。下一步查新基线重复 key 与求值期内 guard 事实丢失。见 facts/eval-context.md E5。

### 2026-10-10：求值锁内当前值写入与基线计数收口

- 核实重复明细：97 条/65 处 → 127 条/79 处，8 个 assign 坐标各重复 5 → 7 条；差分之前是原始条数与唯一键混用。批扫现显示唯一位置 + 原始条数，基线明细不删。
- 节点最小例确认锁内 setCurrentValue 写 string 后仍读旧 string | nil。只清本变量 value 缓存，普通失效级联仍延迟；两次写 string/nil 与既有延迟测试绿。
- 锁定基线 **127 → 117（移除 10 / 新增 0）**；相对原始无锁按位置 **65 → 69（移除 4 / 新增 8，原始 117 条）**。剩余 8 个 parser 字段候选误报留下一批，不回退正确调用边界。
- global.lua:276 的真实 nil 风险仍漏报，最小未初始化局部的分支赋值例也漏报；属于已知无初值 local 未发 NIL，不能把它消失记成修复。已列 eval-context E5 反例，用户同意本轮收口不扩大。

## 本仓库问题面板（2026-09）

### 2026-10-10：短路完整方案重新分诊

- 用户明确：合理副作用允许；诊断数量只筛查，不能凭新增数回退。已写入本文件「遇到诊断时的处理顺序」。
- 重放完整方案 **100 → 99（移除 2 / 新增 1）**。两个移除点有短路守卫，语义合理；新增 `parser/compile.lua:3697:34` 是受保护的 lastValue 读点，确属误报，不是 lastVar 的真实 nil 风险。
- 探针确认左右 lastValue 均为 `parser.object | truthy | nil`，flow 使用同一逻辑 id。最小循环抽取与类短路成对测试在完整方案绿，尚未复现工程层误报；先 simplify 再收窄无效，不能据此断言缓存根因。
- 本轮完整方案保持为实验，恢复基础值实现，保留无守卫类字段访问诊断断言。证据与下一步记录在 facts/narrowing.md F4；既有 OpenSpec 变更追加分诊任务，未归档。



**「处理本仓库诊断」= 用 MCP 工具读本仓库的问题面板内容**：`vscodeOperator_readProblems`
（`workspacePath` 传本仓库路径；`minSeverity=information`，只看 error / warning / information，
**hint 一概不管**），以面板里实际显示的条目为准，
注意工作区里同时开着目标工程，面板里会混进目标工程的条目 —— 用
`pathGlob = 'd:/github/vscode-lua-4/server/**'` 过滤出本仓库的。
逐条判断「代码/注解写错」还是「LS 误报」。

注意：本仓库的问题面板由**扩展自带的 LS**（可能与当前工作区源码版本不同）产生，
其规则集未必等于本仓库 `script/feature/diagnostic/` 里的那套，
所以面板里可能出现本仓库 LS 现在不报、或反之的条目。**以面板为准**（用户就是这么定义的），
判断某条该不该报时按本仓库自己的语义来定，不要拿别的实现当判据。

**不要自扫**（2026-09-24 用户明确）：下面的 `--test project.external-diagnostic --test-project=<本仓库>`
一律不跑，规则集不同、结果对不上，纯浪费时间。
- 面板存量（2026-09-28 复查，清完 #6/#7/#9/#12 四轮后）：**0 条**（`information` 及以上）
- 历史沿革（均已弃用，仅备查）：自举扫描首次可用时 3847 → 1340 → 508 → 502 条
- 关键修复（都是本仓库自身缺能力或缺注解，不是代码写错）：
  - `Variable:onView` 缺失：诊断消息里 view 到变量节点会抛 `Cannot view node of kind variable`
    （整轮扫描中断，典型是 `return s` 的 return-type-mismatch）。
  - `undefined-doc-name` 判定只按 `type` 节点处理，遇到 `falsy` / `truly`（运行时是 union）直接抛错。
  - `Union:onCanBeCast` 会把 `type` 节点经过 `.value` 退化成「继承链合并表」，表与类之间不可转，
    于是「子类实例传给可选参数（`Node?`）」误报（`Node.Value` / `Node.Variable` 那两族，约 460 处）。
  - `test.lua` 的 `---@class Test` 缺 `---@field scope Scope`：`test.scope.rt` 于是落成一坨裸字段表，
    `rt.value` / `rt.field` / `rt:reset()` 等全部按 undefined-field 报（约 2500 处）。
- 剩余大头：`Class 'X'` / `New 'X'` 的实参字面量被解析成类 X（本应是字面量 `'X'`），
  cast 到形参时误报 param-type-mismatch（384 处，占 param-type-mismatch 一半以上）。

### 问题面板已清条目

- `script/node/tracer.lua` seed 分支：`self.map`（`table<string, Node.Variable>`）取出的值
  直接 `---@cast ... Node.Tracer` 是非法转换（Variable 与 Tracer 无继承关系）。
  改为先经 `---@type table<string, Node>` 的视图取一次，再 cast 到 `Node.Tracer`。
- `script/node/variable.lua`：`setCurrentValue` 的形参放宽为 `Node?`
  （tracer 在查不到值时写入 nil 表示「清除收窄值」，同时触发 flushCache）。
- 2026-12-05：裸表绑定类实例的直接读取已补 `@field` 字段定义跳转回归并通过；继承覆盖、方法及泛型记录来源仍按各自待处理条目核对。
- 2026-12-05：补全修复直接表字面量、嵌套字段写入表及空白点号后带后续 token 的候选；接收者查找尝试对象末端附近偏移，字段名兜底枚举局部初始化器和静态字段写入表。
- 2026-12-05：补全补齐函数字面量、局部函数内局部表及独立字段写入候选；可见局部收集扩展到 return function 与 local-function block，静态字段兜底只枚举 assign 目标并按声明身份隔离 do 块。
- 2026-12-05：核对嵌套 do 同名局部遮蔽，内层候选只保留内层声明，不重复外层同名候选；现有 completion 回归通过。
- 2026-12-05：completion 增加基础关键字前缀和 `showWord=Enable` 的 Text 上下文词 provider；关键字仅在非空前缀提供，Text 按当前文档词过滤并保留 textEdit。
- 2026-12-05：字段补全按接收者字段签名区分 Function/Method；点号字段函数和冒号方法分别返回 `name()` 标签及对应 kind，普通字段仍保持 Field。
- 2026-12-05：hover 核对字符串拼接和连续 return：拼接读值为 `string`，连续 return 的局部读取为 `1`；旧 `"12"` 与 `1 | nil` 展示保留为差异，不改 VM 求值。
- 2026-12-05：一次迁入 10 条 include hover 回归：table.remove/move、math.max 两例、pcall 三槽、xpcall 一槽、coroutine.wrap 首槽及 os.date("*t") 均按现行值通过。旧标准库预期保留夹具，不据旧引擎输出改 VM。
- 2026-12-05：批量核对 10 条重载与联合 hover：多行 union 按现行字符串字面量展示，truly 重载保留 `truly`/`truly | never`，assert 多返回三槽实测均为 `any`。
- 2026-12-05：批量核对10条低成本 hover：nil、{}、单字段表、0xff、字符串字面量、unknown、类、别名和 string|integer 均按现行展示通过；保留三字段记录等复杂旧差异。
- 2026-12-05：一次迁入50条基础 hover 回归并逐项对账；除法、比较、长度保留宽类型，字符串拼接保留string，函数声明修正局部/全局身份；定向与全量通过。
- 2026-12-05：继续批量迁入 hover 注解、继承类、函数签名、返回槽、泛型与重载回归；一行注解未附着的用例改为标准多行格式，定向套件通过。
- 2026-12-05：再批量迁入50条基础 hover 回归，覆盖基础类型、表、记录、元组、类继承、别名、签名、泛型、重载和多返回；标准多行注解和现行宽类型通过定向与全量测试。
- 2026-12-05：修复 D5 方法声明与跨快照库字段的 deprecated 读点；声明目标不再重复报告，字段来源按非当前快照且分组精确匹配。
- 2026-12-05：解除 B2：诊断文件与工作区调度脱离旧 vfile，改按 Document URI、快照版本、scope URIs/documents 刷新并推送；push 回归接入 feature 主入口。
- 2026-12-05：D5 完成跨快照库字段与全限定方法声明弃用：include 字段和 `DeprecatedMeta.init` 均精确报告，声明位置不重复；剩余字段赋值和真实 meta 壳待验。
- 2026-12-05：修复多索引表赋给目标时未判定冲突的问题；整数键对 string 值、字符串键对 integer 值的明确不相容由共享 canCast 报告。
- 2026-12-06：继承字段独立表达式补齐跳转回归，子类实例读父类字段可定位父类声明；覆盖与多继承差异仍另列。
- 2026-12-06：修复简单表成员别名引用与实现：alias=t 后 alias.x 与 t.x 共同归并到原字段声明/写入位置；嵌套与跨文件别名仍待。
- 2026-12-06：按用户确认，动态字符串键的表构造值未静态提供必需记录字段时由共享 canCast 判为不相容；可选字段、混合已知字段和未知 table 形状仍保守处理。
- 2026-12-06：行尾 `---@type` 绑定到上一行局部并补 hover 回归；下一行局部现行被绑定效果影响为 boolean，旧 y any 差异保留。
- 2026-12-06：Lua 5.5 重载 named varargs 修复为由重载形参合成元素联合；named args 包现为 number|string，三槽重载值按候选合并。
- 2026-12-06：下一批 hover 已迁入动态数字键、多字段表、私有字段继承、具名 vararg、三字段结构和行尾注解现行展示回归。
- 2026-12-06：修复类悬浮私有字段泄漏，getClassFieldViews 按 cat-visibility 过滤 private；protected/public 保留。
- 2026-12-06：修复类悬浮泄漏 private 字段：getClassFieldViews 按 cat-visibility 过滤 private，protected/public 保留。
- 2026-12-06：hover 接入 cat-see-name 类声明视图；类名可复用 getClassFieldViews，别名和跨文件 see 另列。
- 2026-12-06：递归类字段与嵌套具名方法跳转回归通过，新入口可定位递归 next 字段和方法声明。
- 2026-12-06：迁入 coder/common 基础批次到 vm/evaluation：全局嵌套字段、可选别名、记录、数组、元组、索引表及异步函数形状通过新 VM。
- 2026-12-06：函数式 `__index` 的误报和表式 `__index` 的漏报经通用重载筛选及记录索引交集修复；分层 VM、悬浮与诊断回归通过。

## 2026-12-13 工作区调度与编辑协议

- 通过七个真实 stdio 会话分别核对保存后依赖清空、修改后语法首报与语义报告、版本、取消、共享库和重载。对账表及五轮工作区资源读数见[恢复清单](lsp-restoration-tasklist.md)。
- 等待就绪的多个监听器会在一次性回调移除自身时漏唤醒。改为遍历本次分发的监听器副本。配置重载可在轮询途中注销 watcher，读取结果只在原监听器仍归属该根且未被后续事件替代时发布。

## 2026-12-18 注解语法与表达式续行

- 同一 Lua 5.4 客户端工程的 1,158 个项目文件和 13 个标准库文件中，修复前有 18 条 Error。表达式中的诊断指令引发 11 条，两个匿名表转换引发 6 条。恢复正确解析后这 17 条消失。另一条函数类型注解的分隔符错误保留为 Warning。
- 完整工作区诊断从 7,073 条降到 7,048 条，Error 为 0。服务端自身 478 个项目文件的诊断仍为 252 条，按文件和诊断码核对无变化。

## 2026-12-18 共享全局类

- 同一客户端工程的两个入口都声明了同一个全局类。Insiders 中，两个入口读到类名，其他文件的悬浮原为 any。修复后，其他文件也能显示类名和类成员。重新声明的模块加载函数与标准库有不同返回签名，部分导入字段仍显示 any。
- 按同一配置扫描，lowercase-global 从 7 条降到 3 条，Error 仍为 0，Warning 从 6,657 条增至 6,731 条。新增类型诊断以参数不匹配和字段不存在为主，未逐条判定。全量诊断 24.28 → 26.48 秒，诊断后 GC 的 Lua 堆 155.62 → 160.47 MiB，均为单次读数。
- 服务端项目增加一份 VM 测试。诊断从 252 条增至 366 条。初次复核的 17 条新增未定义字段均为函数体读取顶层稍后写入的路径，修复后不再出现。其余差异留待独立核对。

## 2026-12-18 跨文件全局声明的类型优先级

- 同一客户端工程有 1,158 个项目文件和 13 个标准库文件。实际两个入口都声明了同一类。模块加载函数的另一份签名只返回 unknown。优先采用泛型返回签名后，Insiders 跨文件悬浮能看到玩家类、获取本地玩家的返回类型和说明。两处直接写入同一模块的工具字段也恢复了类名。只有一个入口标类的情形另用 VM 和悬浮测试验证。
- 同配置单次全量诊断由 26.48 秒增至 56.65 秒，诊断后 GC 的 Lua 堆由 160.47 增至 222.47 MiB。模块成员恢复后，首次模块名冲突检查会查询全工程调用。采样显示联合类型去重、模块查找和表字段求值也占用时间。复用已去重的联合成员、按字面量构造枚举后，两次不采样的全量诊断分别为 59.00 和 56.65 秒，结果均为 7,743 条。
- Error 仍为 0，Warning 从 6,731 增至 7,356，Information 3 条、Hint 384 条。判空、参数不匹配和未定义字段分别净增 234、210、94 条。两条模块名冲突对应同一目标的两种导入路径。连续扩展嵌套空表时新增三条字段注入警告，仍需核对。其他新增项未经逐条确认。
- 服务端自身 481 个项目文件共 366 条诊断，按文件和诊断码与上一轮一致。

## 2026-12-18 客户端全量诊断复核

- 沿用上一轮客户端配置和 1,158 个项目文件、13 个标准库文件。未修改工程、配置或抑制列表。按相对路径、诊断码和起始字节核对基线的 32 类诊断，按规则归类并检查有代表性的读点和新增位置。位置对比本身不能判定余下的每条报告都正确。
- 基线 7,743 条。原位置消失 6,452 条，保留 1,291 条，另有 55 条新位置。合计 1,346 条，其中 Error 0，Warning 978，Information 3，Hint 365。标准库 0 条。唯一的注解语法问题仍为 Warning。
- 消失的位置中有 5,578 条未定义全局、529 条未定义字段、184 条判空、92 条字段注入。确认过的嵌套空表三处连续写入恢复正常。新位置含 30 条判空、19 条参数类型、3 条原型赋给实例、2 条返回类型和 1 条未定义字段。
- 单次加载墙钟 3.514 秒，全量诊断墙钟 53.442 秒，诊断后 GC 的 Lua 堆 220.70 MiB。上一轮为 56.65 秒和 222.47 MiB。单次数据只用于检查有无明显回退。
- 新出现的三处同名类赋值中，其他文件确实把类工厂的原型存进全局变量，初始化时又把该变量当成实例。诊断现在会标明原型。同名函数的赋值冲突也会展示两个参数列表。
- 保留的 67 条未定义全局集中在同一个没有可见声明的名称。判空 311 条、参数不匹配 305 条。仍需区分真实调用契约、框架初始化时序和分析精度。没有把普通整数当成名义派生类，也没有将子类同名字段改为自动合并父类重载。
- 进一步的边界包括回调表在函数赋值前被遍历并转存、其他方法或实例保证的非空值、声明签名未覆盖继承初始化器。未对这些场景作统一放宽。

## 2026-12-18 客户端事件重载复核

- 对比上一轮相同的 1,158 个项目文件和 13 个标准库文件。诊断从 1,346 条降至 1,328 条，减少 18 条事件名实参不匹配，按位置和规则比对无新增。当前为 0 条 Error、960 条 Warning、3 条 Information 和 365 条 Hint。
- 加载墙钟 3.906 秒，全量诊断墙钟 56.292 秒，诊断后 GC 的 Lua 堆为 221.42 MiB。上一轮为 3.514 秒、53.442 秒和 220.70 MiB。均为单次结果。
- 仅加入父类签名即可消除这 18 条警告，但编辑器中另一个文件声明的专用回调仍为 `any`。同一优先级下合并各文件贡献的函数字段后，显式事件可以匹配。对使用类工厂原型注册事件的冒号调用，还需要单独复核隐式接收者的回调上下文。
- 在 Insiders 的 V4 会话实测，通用事件的触发器参数取得声明类型，悬浮只显示一份相同签名。特殊错误码在形参和读取处均为 `integer`，维护消息参数为 `string`，218 条事件重载中的消息参数也能选中对应的事件类型。未改动项目源码和配置。

## 2026-12-18 客户端闭包形参复核

- 同一批 1,158 个项目文件、13 个标准库文件。诊断从 1,328 条降至 1,315 条，按位置和规则比对，减少 9 条参数类型不匹配和 4 条判空警告，无新增。剩余 947 条 Warning、3 条 Information、365 条 Hint，无 Error。
- 消失的诊断包括归一化后传入定时回调的间隔 7 处、先设置默认值的格式字符串 2 处和排行榜对象 4 处。已检查外层初始化和回调内的实际读点。
- 本次加载墙钟 3.855 秒，诊断墙钟 56.062 秒，诊断后 GC 的 Lua 堆为 221.37 MiB。

## 2026-12-18 保留队首移除的判空提示

10 个取队首的位置共引出 30 条 `type-need-check-nil`，计数按后续读取位置统计。显式传入位置 1 匹配 `table.remove` 的双参签名，返回类型为 `T?`。现有分析不把队列长度、首项存在或之前检查的结果传递给该返回槽。

- 4 处直接在长度大于零的分支或循环中移除，涉及 16 条。
- 3 处检查长度为零并提前返回，涉及 8 条。
- 另 3 处涉及可见性查询、递归下载回调和广播等待，分别为 1、3、2 条。广播等待可能让出协程，检查过首项不保证恢复时队列仍非空。

保留现有标准库签名，不把显式位置 1 一律改为非空。上述 30 条已单独归类，不视为全部已确认的误报。

## 2026-12-18 宿主全局约定与声明文件诊断

- 对照 3.19.4 源码的 7 处 `vm.isMetaFile` 判断。V3 对声明文件跳过 `duplicate-set-field`、`unused-function` 和 `unused-vararg`。空声明函数还跳过 `missing-return` 和形参的 `unused-local`。两项全局诊断检查可见的同名声明，允许业务脚本实现宿主约定。
- V4 已处理重复字段和空声明的返回检查，未用局部检查不含形参。本轮恢复另外四项。普通文件的空函数仍检查未用函数和变参。对照 V3 的 `missing-global-doc` 测试，紧贴无参且无返回值全局函数的 LuaDoc 正文足以说明用途，无需为此豁免文件里的其他函数。
- DM44 客户端 1,158 个项目文件和 13 个标准库文件。与上一轮按规则和位置比对，1,315 条减到 1,308 条，无新增。`y3/meta/manually.lua` 减少 3 条小写全局、3 条未用变参和 1 条已有说明的全局函数缺文档。项目的 `py.Table` 类和同名宽表别名冲突仍按类优先处理，22 条相关报告归为项目声明冲突。
- 两次复扫的诊断位置、级别和消息一致。加载墙钟分别为 3.829 和 3.946 秒，诊断墙钟分别为 55.382 和 57.983 秒，诊断后 GC 的 Lua 堆分别为 221.42 和 221.37 MiB。未修改项目源码或配置。
- 首次全量测试在 `test/feature/meta-resources.lua` 的资源失效路径遇到一次 `invalid key to 'next'`。该套件独立运行 8 次和全量重跑均通过，原因尚未确定。

## 2026-12-18 闭包晚写、跨文件类与编辑器复查

- 在 DM44 客户端的 Insiders 窗口和同一会话的 CLI 上复查悬浮与跳转。跨文件读取恢复 RPC 与 Log 的类型，函数体控制关键字不再命中外层函数。通过编辑器实际键入成员前缀，复查类字段、参数、中文文档、接受补全和后续签名提示。同一类字段从两条查询路径得到的相同签名只显示一次。
- 1,158 个项目文件和 13 个标准库文件。与上一轮按位置和规则对比，1,308 条变为 1,305 条，包含 943 条警告和 362 条提示。保留项的级别、范围和消息不变。加载墙钟 4.014 秒，全量诊断墙钟 57.736 秒，诊断后 GC 的 Lua 堆 221.99 MiB。
- 闭包保护的两个字段各减少两条未定义字段报告。恢复 RPC 的类型后新增一条返回值不匹配。请求失败或超时时第二个结果可以为空，外层直接转发却声明始终有响应，保留检查。未修改项目源码或配置。
- 后续复核要区分嵌套表在其他方法里的定名写入、固定名称列表驱动的写入和任意字符串键写入。没有把任意动态键当成所有字段都存在的证据。

## 2026-12-18 数值循环上界

- 在未改动的 DM44 客户端复扫。Lua 5.4 严格整数检查下，上界是一般数字时，整数初值和整数步长的循环变量曾被当成一般数字。修复后警告由 943 条减至 931 条，无新增。减少的 12 条均为参数类型不匹配，包含下标的直接使用及赋给其他变量后的读取。
- 对照本机 Lua 5.3、5.4、5.5 的运行结果，补齐浮点上界、反向循环、浮点初值、浮点和未知步长的测试。保留旧版本原有的推断。测试副本中的项目改写不计入以上结果。

## 2026-12-18 把已经判空的变量赋给可空局部变量

- DM44 的界面循环先查已有行，缺行时创建新节点。新节点为空就退出循环，否则把它赋给有可空声明的行变量。原实现只对直接的字面量写入建立非空事实，丢失了复制时已知的非空条件。
- 对不同绑定之间的直接复制，在赋值点读取源绑定的控制流事实。只传递非空性，保留目标的声明。未改动的 DM44 客户端警告从 931 降至 928，减少的三处均为同一行变量的读取，没有新增。加载 3.883 秒，全量诊断 56.962 秒，诊断后 GC 的 Lua 堆 221.97 MiB。

## 2026-12-18 模块导出表的字段注解

- 从 DM44 测试副本发现，给空表字段补上字典注解后，跨文件按键读取仍得到 nil。类实例查询已读取字段声明，普通表的可达写入查询却只使用初始化表达式。两条路径现在都识别字段写入上的显式类型。
- 未改动的 DM44 在本轮修改前有 928 条警告，修改后有 929 条。存档池的字段误报减少 1 条。类注册表由空表恢复为声明的字典，备用分支又把签名中的字符串赋给类变量，合流得到类与字符串的联合，随后读取配置新增 2 条判空警告。保留这两条做参数契约和分支可达性的对照。

## 2026-12-18 日期表输出与时间参数

- DM44 取 UTC 日期后，将年月日组成整数记录返回。标准库曾把输出字段和日期参数都标成整数或字符串。核对六个运行时版本及项目自带解释器后，输出的八个数值字段改为整数，输入保留数字字符串。普通格式的字符串结果写入主签名，避免未声明返回值混入 any。
- 六版本回归覆盖两种日期表格式、无参数和普通文本格式。原工程由 929 条降至 928 条，仅减少上述记录返回值的类型警告。全量诊断 51.667 秒，完成后 GC 的 Lua 堆 220.92 MiB。

## 2026-12-18 V4 自检与并行诊断差异

- 对同一工作区按文件、行、列和诊断码比较。CLI 两次各 287 条，Insiders 两次冷启动各 303 条。额外的 16 条含 9 条未定义字段、6 条注入字段和 1 条不可见成员。单线程 LSP 与 CLI 一致，只并行解析也一致。没有打开文档的并行 LSP 多报 6 条，具体数量随诊断任务分配变化。
- 类工厂的递归保护曾把未完成求值记为否定结果。仅清理工厂缓存后，另一种文件顺序还会在 different-requires.lua 留下一条 diagnosticRevision 误报。改为同时阻止不完整类进入读点缓存。若把所有未解析调用都视为阻塞，普通字符串实参也会干扰同名类型，因此只对重入传播等待状态。
- 复查共享类字段的显式类型、泛型返回约束、异步回调别名、源码和测试夹具的类型契约。未更改工作区配置、诊断等级或抑制规则。CLI 检查 483 个项目文件，单线程和并行 LSP 各发布 512 份结果，Insiders 完成 512 个文件后复查问题面板，Information 及以上均为零。

## 2026-12-18 V4 自检修复后复扫 DM44 客户端

- 使用 `95fa794f2` 串行扫描原工程和既有试改副本，均沿用 Lua 5.4 配置。原工程 1,158 个项目文件和 13 个内置文件，错误和信息均为 0，警告由 928 降到 922，提示仍为 362。按文件、诊断码、字节范围和等级比较，无新增位置。加载 3.519 秒，全量诊断 51.494 秒，回收后 Lua 堆 222.65 MiB，约为项目源码字节数的 21.44 倍。
- 减少的 6 条均为泛型返回检查。两处缓存包装、两处成功返回回收对象、两处无约束泛型的空返回不再报告。回收函数的两处失效分支仍返回 nil，消息中的期望类型由 T 变为 table。
- 试改副本保留之前对项目的修改，1,157 个项目文件，警告由 84 降至 79。78 条能按行内容、诊断码和标记内容映射到原工程。另有一处路径参数警告仅在副本出现。未改原工程或试改副本。
- 原工程优先复核 48 条，包括有直接非空依据的取队首 24 条、唯一 ID 的间接传播 1 条、反序列化函数前置声明 16 条、闭包与其他收窄 6 条、结构类型匹配 1 条。另有 19 条边界项。候选数来自静态复核，未把其余警告一概判为项目错误。旧文件 Unit_Base.lua 仍贡献 94 条，curLevel 的 95 条判空涉及关卡初始化时机。
- 对比 Class 库，原工程与当前服务端的源码只有一处差异，服务端在类表分支增加了 Class.Base 类型转换注解。原工程的两条 config 判空留作类型契约和分支可达性的对照。

## 2026-12-18 DM44 非空数组与取队首

- 对照上一轮 `95fa794f2` 的 DM44 客户端原工程，未改项目文件或配置。串行执行 `project.snapshot`，两次均为 1,158 个项目文件、10,890,535 字节源码，另有 13 个内置文件。
- 错误和信息仍为 0，警告由 922 降至 895，提示仍为 362。按文件、诊断码、字节范围、消息与等级逐条核对，未新增警告。NoticeSystem、SummonSkinSystem、RaidComponent、SimpleGraph、ChatBoxUI、SuitEffectChangeUI 和 SliderItemTips 的 24 条直接判空消除。UniqueIndex 与 LocalUniqueIndex 的非空分支不再传播可空整数，CBaseBuff、CharacterAFKUI 和 CUIBaseTabPage 各少 1 条。
- 保留 AchievementBroadcastUI 的 1 条、game.lua 的 3 条及 sync.lua 的 2 条。三处分别在检查后调用可见性查询、在递归回调中取队首、在取队首之前等待。旧长度判断不足以保证取值时仍非空。
- 初版只按字段求值能否完成来筛选重载，额外漏掉 game.lua、sync.lua 和 NewSystemUnlockUI 的 6 条。改为只认可显式数组类型后又遗漏 18 条未注解队列的有效判断。最终单独匹配非空条件，保留原有元素类型推断。
- 同机单次对照，加载墙钟 3.519 → 4.478 秒，全量诊断墙钟 51.494 → 52.609 秒，GC 后 Lua 堆 222.65 → 222.71 MiB，约为项目源码的 21.44 倍。单次差异不用于推断稳定开销。

## 2026-12-18 DM44 反序列化回调的初始化顺序

- 在 `3ff24de10` 上用与原文件字节一致的副本和项目配置复现 16 条 `decode` 判空警告。迭代器读取回调表时，局部函数尚未赋值。标准 `next` 在这段代码中只取键值，回调实际在初始化后执行。所有回调共用一个较早的观察位置，间接调用的行解码函数也受影响。
- 独立副本只提前定义 `decode`，保留分发表全部写入的原始先后次序。单文件诊断从 16 降至 0。Lua 5.4.8 和仓库的 Lua 5.5 各验证 14 组输入，原版与调整版编码字节一致，交叉解码的结果、共享引用和循环引用均一致。
- 直接调用和自定义迭代器立即调用均可触发真实空调用。显式声明非可空函数类型会隐藏这两类错误。记录[最小对照](../skills/luals-server-dev/references/facts/type-check.md#回调表在前置声明赋值前被遍历2026-12-18)，未修改项目原件或 VM 规则。

## 2026-12-18 前置局部函数与提前注册

- 在 `192476734` 的基础上实现[前置声明规则](../../openspec/specs/ast-snapshot/spec.md#scenario-闭包引用前置声明的局部函数)。DM44 原始 `serialization.lua` 的 16 条 `decode` 判空均消失，未改项目或配置。最小对照中的直接提前调用及自定义迭代器立即调用仍各报告一条。未给出调用时机的注册函数采用宽容规则。
- 串行对照 DM44 原工程 1,158 个项目文件与 13 个内置文件。按诊断码、位置、等级、消息逐条比对，警告 895 → 879，提示仍为 362，错误与信息均为 0。仅移除上述 16 条警告。加载墙钟 3.798 秒，诊断墙钟 52.609 → 52.121 秒，GC 后 Lua 堆 222.71 → 222.53 MiB，约为源码字节数的 21.43 倍。单次对照不代表稳定提速。

## 2026-12-18 先声明再赋值的回调句柄

- 只读复扫 DM44 客户端 1,158 个文件，连同标准库共 1,171 个。逐项对比时仅减少 `buff_1066.lua:100` 的 `timer` 参数类型警告和 `EventBus.lua:101` 的 `unsubscribe` 判空警告。警告 879 → 877，提示 362，错误和信息均为 0。加载墙钟 3.809 秒，诊断墙钟 52.121 → 51.638 秒，GC 后 Lua 堆 222.53 → 222.71 MiB，后者约为源码的 21.44 倍。单轮结果只用于排查回退。
- 通过独立 LSP 会话打开原始文件。`serialization.lua:917` 的 `decode`、`buff_1066.lua:98` 的 `timer`、`EventBus.lua:99` 的 `unsubscribe` 各出现一条 `type-possible-early-call`，均可选择单行或文件快速修复。闭包内分别显示函数签名、`LocalTimer` 和函数类型。关闭各文件后该提示均为零。
- 后续将 `type-possible-early-call` 改名为 `type-assumed-initialized`，描述闭包读取的初始化假定。配置与源码抑制仍接受旧名，诊断和快速修复使用新名。

## 2026-12-19 闭包继承创建点的局部转换

- DM44 `MercSystem.lua` 两处技能回调在判空后又写了 `@cast`。修改前只去掉转换即可消除警告。修改后保留原件，实际 LSP 悬浮显示 `newAbility` 与 `ability` 都是 `CBaseAbility`。单独使用转换时也可继承，创建之后的转换不再取消较早的判空。见[收窄事实 S19g](../skills/luals-server-dev/references/facts/narrowing.md#s19g-发生过局部转换的闭包捕获2026-12-19)。
- 只读复扫 1,158 个项目文件和 13 个内置文件，按位置、诊断码、等级和消息比较。警告 877 → 875，提示 362，错误和信息为 0。仅减少上述两条警告。加载墙钟 3.864 秒，诊断墙钟 51.638 → 51.695 秒，GC 后 Lua 堆 222.71 → 222.48 MiB，约为源码的 21.42 倍。单次差值不代表稳定变化。
- 在独立 LSP 会话中将该文件两处按数字下标返回的表改用元组注解，`GetMercLevel` 和 `GetMercShowAttr` 的返回类型警告随之消失。`FindMercData` 的 `implicit-return` 仍在，未改项目文件。

## 2026-12-19 未声明返回契约的自然结束改为提示

- `implicit-return` 默认从 Warning 调整为 Hint，仍检查所有文件，允许用户将等级调回 Warning。显式要求必需返回值的 `missing-return` 保持 Warning。真实 LSP 请求对照了自然结束、裸返回、显式返回 `nil`、可空和必需返回注解。
- 只读复扫 DM44 客户端。错误和信息仍为 0，警告 875 → 834，提示 362 → 403。按文件、位置、诊断码、消息及等级逐项对比，仅 41 条 `implicit-return` 改变等级。

## 2026-12-19 整数字面量构造派生类与字段错误定位

- 只读复扫 DM44 客户端 1,158 个项目文件。警告 834 → 793，提示 403，错误和信息均为 0。对照上轮的文件、诊断码、位置、消息和等级，减少 40 条参数不匹配（36 处直接传入整数，4 处构造新表）及 1 条返回值不匹配（直接返回负整数）。另有 14 条参数和 1 条返回值诊断移到表内出错的值。未发现新增诊断。
- 中文 LSP 实测，`ability_base_attack.lua` 第 94、109、175 行只标出 `buffId`，消息保留 `Buff.AddData` 并说明 `key` 需要 `py.ModifierKey`，实际为 `integer`。`buff_1007.lua` 直接填写整数时不报告。`buff_1081.lua` 和 `buff_1082.lua` 引用显式常量 `ACTIVE_EFFECT_ID` 时仍报告。

## 2026-12-19 直接用整数字面量初始化的显式局部常量

- 在 `3cc6e2dd8` 基础上只读复扫同一批 1,158 个 DM44 项目文件。警告 793 → 791，提示 403，错误和信息均为 0。按文件、位置、等级、诊断码和消息逐项对照，仅撤回 `buff_1081.lua` 第 15 行和 `buff_1082.lua` 第 26 行的 `ACTIVE_EFFECT_ID` 参数警告。
- 中文 LSP 请求确认上述两份文件都没有诊断，`ability_base_attack.lua` 的三处普通 `buffId` 仍报告。连续编辑同一文档，去掉 `<const>` 或把初值换成加法后恢复警告，改回直接整数字面量后撤回。

## 2026-12-19 以 DM44 试改副本筛查误报

- 后续优先使用本机 `tmp/dm44-errors-4/sandbox/global_script`。已知项目自身错误不改、不通过放宽 LuaLS 检查消除。副本沿用原工程的 `.luarc.json`，有 1,157 个项目文件，包含此前试改。它不是原工程的逐字副本，诊断数量不可直接混用。
- `84c642f68` 复扫副本有 52 条警告，其中 51 条能按文件、源码行、诊断码和标记内容映射到原工程。`y3/object/runtime_object/mover.lua` 第 340 行的路径参数警告仅出现在副本。
- 修复判空分支用短路表达式补默认值后的非空收窄。按文件、位置、等级、诊断码和消息对照，副本警告 52 → 51，仅撤回 `MallMgr.lua` 第 1315 行 `flag` 的返回类型误报。错误与信息仍为 0，提示 365。未改原工程和副本。

## 2026-12-19 闭包写入非空值后的调用

- 在 `ff034321d` 基础上复扫同一 DM44 试改副本，1,157 个文件，警告 51 → 50，提示 365，错误和信息均为 0。逐项对照仅撤回 `y3/tools/await.lua` 第 32 行 `waker` 的判空警告。原工程和试改副本均未修改。
- 真实 LSP 会话验证了提前返回与终止函数两种守卫。连续编辑时添加写空值的函数、允许省略形参、改成可空类型或加重载，警告均恢复。每次改回必填的函数类型后警告撤回。
- 诊断墙钟 48.452 → 48.284 秒，回收后 Lua 堆 222.21 → 222.23 MiB。单轮对照只用于观察明显回退。

## 2026-12-19 调用返回标签与固定字段收窄

- 在 `3e11fb538` 基础上复扫 DM44 试改副本的 1,157 个项目文件。警告 50 → 49，提示 365，错误和信息均为 0。逐项对比仅撤回 `LeaderboardCompetitionSystem.lua` 第 180 行 `data.packDelta` 的参数警告。第 1391 行在事件调用后读取 `self._pendingChallenge` 的警告保留。原工程和副本均未改动。
- 中文 LSP 核对判定前后的字段类型。另用普通函数的重载声明复现，不依赖标准库函数名。诊断墙钟 48.284 → 48.462 秒，回收后 Lua 堆 222.23 → 222.18 MiB。单轮数据仅用于排查明显回退。

## 2026-12-19 函数内的全局初始化

- 在 `aaf9dd0fc` 基础上复扫同一 DM44 试改副本的 1,157 个项目文件。警告 49 → 48，提示 365，错误和信息均为 0。只撤回了 `game2/ts_lib/lib/gameServer/pub.lua` 第 36 行的参数警告。原工程和副本均未改动。诊断墙钟 48.462 → 47.980 秒，回收后 Lua 堆 222.18 → 222.15 MiB。单次测量只用于排查明显回退。
- LSP 实测该文件的全局对象在判空、传参和赋值后的读取均为 Bob。最小用例交换两个函数的定义顺序、提前调用、只调用读取函数或同时导出两个函数，所有读点都显示表并跳到初始化赋值。提前调用可能漏报，符合本次约定。
- 另一组的 CharacterAFKUI.lua 第 1234、1239 行仍报 nil。UIManager.lua 第 11 行初始化为空，MainUnitManager.lua 第 155 行只给本机玩家的 UIManager 实例写入英雄对象。

## 2026-12-19 空值占位与具名实例字段

- 在 `703843aa3` 基础上串行复扫同一 DM44 试改副本，1,157 个项目文件。两轮均只撤回 CharacterAFKUI.lua 第 1234、1239 行的参数警告。警告 48 → 46，提示 365，错误和信息均为 0。原工程与副本均未修改。
- 真实 LSP 读取两处 UIManager.m_hMainUnit，都显示 CBaseUnit_Hero。多文件对照中撤回写入后变为 any，恢复写入后只更新对应实例，另一同类实例保持 any。
- 改前、首轮和补齐重绑保护后的诊断墙钟依次为 47.980、48.553、48.743 秒，回收后 Lua 堆为 222.15、222.16、222.11 MiB。首轮与最终代码有差异，样本仅用于检查明显回退。

## 2026-12-19 字段、容器与可空接收者

- 基线 `4535d6fc7`。同一 DM44 清理副本的独立 stdio LSP 读取 1,157 个工程文件和 13 个内置文件。原工程、副本和配置均未改动。工作区诊断从 46 条警告、365 条提示变为 788 条警告、365 条提示，错误与信息均为 0。可空接收者 6 → 741，赋值类型不匹配 4 → 16，参数类型不匹配 21 → 16。新增检查与原来只检查局部变量的结果不能直接按总数比较。
- `UIBase.lua` 第 11 行的字段取自 `ui_prefab.lua` 第 64 行的可空方法，其失败路径确实返回 nil。另一条初始化路径直接使用无注解形参。保留联合中明确的 nil，未给整类字段豁免。更多实测见[类型检查](../skills/luals-server-dev/references/facts/type-check.md)。
- 同一稳定键连续写入 2,000 次再读一次。解析与建图单独计时，预热一次后取三次均值。字符串形参键末次求值 289 → 20 毫秒，回收后 Lua 堆增量 1.50 → 1.48 MiB。固定字符串键 6 → 6 毫秒。函数签名键与类实例键从错误的 nil 变为最后写入的整数，末次求值分别为 28 和 33 毫秒。

## 2026-12-19 工作区首诊与内存

- 保持字段判空等功能开启，在同一 DM44 试改副本上核对 1,153 条诊断。优化前与优化后各场景的文件、位置、等级、代码和消息一致。未修改 DM44 源码和配置。
- 独立 stdio LSP 首诊期间发 96 次补全。首诊 39.95 → 17.73 秒，补全 P95 为 71.72 → 41.40 毫秒，最大值 312.44 → 82.58 毫秒。峰值工作集 1,256 → 588 MiB，空闲工作集 485 → 308 MiB。详见[完整测量与限制](v4-perf-20261219.md)。
- 复查[一万文件](v4-10k-20261219.md)的不同源码密度、并发补全、可重建数据和磁盘缓存。限定实验目录和已知输入。未改默认预加载上限和持久化行为。

## 2026-12-19 不可达语句与判空

- [判空与置灰共用可达性](../skills/luals-server-dev/references/facts/narrowing.md#不可达语句中的判空2026-12-19)。同一份 DM44 试改副本减少一条判空警告，余下 787 条警告、365 条提示。关闭不可达提示也保留同样的判空行为。可达语句里的未知调用仍会使字段收窄失效。

## 2026-12-19 转发调用中的模块别名

- [转发回调的形参来源](../skills/luals-server-dev/references/facts/binding-diagnostics.md#转发回调的形参来源2026-12-19)对照了入口文件单独诊断和两份文件一起诊断。补查也按实参展开转发签名，修复只在其中一条路径漏报的问题。
- 普通回调、受约束的泛型及方法使用同一个查询入口。调用位置按外层参数计数。字面量选择查找重载时没有冲突，选择加载重载后两份文件均报告同一模块的不同名称。

## 2026-12-19 单文件请求与首诊并行

- [补查模块引用的并发对照](../skills/luals-server-dev/references/facts/binding-diagnostics.md#单文件与工作区同时补查模块引用2026-12-19)覆盖同名加载、冲突、前台接管、取消和编辑。辅助报告未通过版本校验时，仍然有效的请求在本地补查。
- [DM44 固定副本的实测](v4-perf-20261219.md#取消与编辑)在单文件报告和工作区报告同时进行时先编辑、再撤销。两条别名冲突随编辑出现和消失。另开两个会话分别取消其中一个请求，另一方正常完成。三个会话最后均与 1,152 条基线诊断一致。

## 2026-12-19 工作区旧结果编号

- [旧编号读取](../skills/luals-server-dev/references/facts/binding-diagnostics.md#工作区诊断旧编号的读取2026-12-19)覆盖同一文件的不同转义形式、过期编号、移除文件、取消及重试。带编号和不带编号的两轮完整对照见[工作区报告重拉](v4-10k-20261219.md#工作区报告重拉)。

## 2026-12-19 补值路径与构造返回类型

- 使用仓库的 Windows x64 宿主串行运行 `project.snapshot`。DM44 固定副本有 1,157 个项目文件和 13 个标准库文件。本轮起点为 `96a24683c` 的语义实现。按文件、范围、等级、代码和消息对照，警告由 787 条变为 832 条，原有 16 条消失，新增 61 条。两轮均有 365 条提示，没有错误或信息，标准库零诊断。
- [补值路径](../skills/luals-server-dev/references/facts/narrowing.md#普通字段在分支合流后的非空性2026-12-19)消除了 11 条字段判空误报。`y3/util/event.lua` 第 30、42、59、60、67、68 行均已排除空值。函数入口可能跳过的循环保留未初始化路径。
- [唯一固定签名](../skills/luals-server-dev/references/facts/returns.md#唯一非泛型调用签名与未完成的实参2026-12-19)使 `AtkBossEventFormUI.lua` 第 174、182 行和 `CruiseFormUI.lua` 第 114、123、132 行在创建控件后立即使用时不再报警。恢复类型后，`timer.lua` 第 126、168 行在闭包中补值后也能排除空值。
- 新增的 60 条判空和 1 条参数类型检查涉及 9 个界面文件及计时器。`EventFormUI.lua` 占 28 条，创建的控件在销毁时会被赋空。`BossDetectionFormUI.lua` 第 260 行在判空后已经调用过其他方法。`StarboneUnsealPopupUI.lua` 第 114 行传入可空的按钮。`timer.lua` 第 171 行位于执行回调之后。这些位置仍受跨方法写入和调用失效规则约束，尚未逐条判定为项目错误。
- 原工程在 Insiders 完成 1,171 个文件的全量诊断后，问题面板有 1,568 条警告，没有错误或信息。`StarboneUnsealPopupUI.lua` 第 42 行的 `slotBtn` 从 `any` 恢复为 `CUIBaseButton`，第 45 行可查看方法签名。`SummonSkinSystem.lua` 第 625 行与下一行的差异见[相同键类型的容器对照](../skills/luals-server-dev/references/facts/type-check.md#已有普通表写入有类约束的容器2026-12-19)。未改动原工程或固定副本。
- LuaLS 全量测试、事实台账和 24 份规格校验通过。CLI 自查 497 个文件，诊断为零。Insiders 的服务端工作区完成全量诊断后，无信息及以上问题。

## 2026-12-19 回调实参与返回值的诊断文字

- [回调签名对照](../skills/luals-server-dev/references/facts/type-check.md#回调签名和字面量重载的提示2026-12-19)补充传参、返回和嵌套字段。Insiders 中 DM44 原工程 `y3/object/runtime_object/timer.lua` 第 54 行原先只显示两个 `function`。调整后能直接看到 `M.get_by_handle` 要求 `py_timer` 和 `on_timer`，注册接口只传 `py_value`。两轮面板均为 1,568 条警告。
- 在同一份 DM44 固定副本上，调整前后 1,197 条诊断的文件、范围、等级和诊断码完全一致。仅 `util.lua` 的一条返回值不匹配消息补充了实际函数签名。全量测试、事实台账和规格通过。LuaLS 自查及 Insiders 服务端工作区均无信息及以上问题。

## 2026-12-19 普通调用后的固定字段判空

- [固定字段非空性](../skills/luals-server-dev/references/facts/narrowing.md#普通调用后的固定字段非空性2026-12-19)只跨普通调用保留非空结论。已知改写、接收者重绑等仍使结论失效。无法识别的间接副作用可能漏报。字段赋值回溯仍限 12 条前驱边。
- DM44 固定副本的警告从 832 条降到 682 条，`type-need-check-nil` 从 784 条降到 633 条。`CBaseItem.lua` 第 494 行新增一条参数不匹配，普通表传给了要求 `Mover.CreateData.Line` 的参数。原有 365 条提示不变，无错误或信息。末两次复扫的诊断位置、等级、诊断码和消息一致。
- Insiders 中 DM44 原工程的 1,171 个文件完成诊断后，警告从 1,568 条降到 1,415 条。`BossDetectionFormUI.lua` 第 259 至 261 行的 `self._receiveBtn` 悬浮均为 `CUIBaseButton`，该文件仍有第 138 行的另一条警告。未改动原工程或固定副本。
- 全量测试、事实台账和 24 份规格校验通过。CLI 自查 497 个文件，Insiders 服务端工作区复查，均无信息及以上问题。

## 2026-12-19 类方法内覆盖初始空值

- [同一方法内覆盖占位](../skills/luals-server-dev/references/facts/narrowing.md#类方法内覆盖初始空值2026-12-19)在 DM44 固定副本上使警告从 682 条降至 677 条。减少的 5 条判空分别来自 `GameApp.lua` 第 50、51、173 行的鼠标坐标和 `PlayerData.lua` 第 22 行的玩家字段，无新增。无错误或信息，365 条提示不变。
- Insiders 原工程全量诊断完成后，警告从 1,415 条降至 1,392 条。26 个原诊断范围消失，3 个同起点的判空范围由 `player` 扩展到 `player.m_hCurrentInventory`。`AFKManager.lua` 第 1581 行的玩家悬浮为 CBasePlayer，背包为 nil 或 any。`PlayerManager.lua` 第 10 行预留本地玩家，第 48 行在同一方法内覆盖。背包在另一方法填入。`GameApp.lua` 第 50、168 行坐标表已不含 nil。`PlayerData.lua` 第 22 行的玩家从 nil 或 any 变为 any，填充值来自无注解参数。
- 更正归因：`MonsterActor.lua` 第 52、88 行虽为先置空再覆盖，但 `CBaseUnit.lua` 第 43 行显式声明了可空字段。第 312 行悬浮仍为 table 或 nil，固定副本的 56 条 `self._cfg` 判空未消失。未修改两个工程或屏蔽诊断。
- 全量测试、事实台账和 24 份规格通过。CLI 自查 497 个文件，Insiders 服务端工作区完成全量诊断后复查，均无信息及以上问题。

## 2026-12-19 直接清空未注解类字段

- [未注解字段的直接清空](../skills/luals-server-dev/references/facts/narrowing.md#未注解类字段的直接清空2026-12-19)替代同一方法内无条件覆盖的要求。当前读点保留清空、条件清空和补值顺序。跨方法不传播直接赋空，显式可空声明和表达式自身的可空类型仍参与检查。
- DM44 固定副本的警告从 677 条降至 598 条，减少 79 条判空和 1 条参数不匹配，新增 1 条赋值不匹配。无错误或信息，365 条提示不变。两次复扫诊断的文件、位置、等级、诊断码和消息一致。`EventFormUI.lua` 从 18 条警告降至零。仍有 363 条 `self.m_rootUI` 判空，初始化值来自声明为可空的调用等来源。
- Insiders 原工程全量诊断 1,171 个文件，警告从 1,392 条降至 1,188 条。`EventFormUI.lua` 第 122、135、172 行悬浮均为 EventTabUI，原工程该文件只剩第 120 行的另一条警告。两个工程新增的都是 `tamper-checker.lua` 第 158 行，普通表保存到局部后写入要求 TamperChecker.Status 的字典，消息为值类型不匹配，范围却在键 t。未修改项目或诊断配置。
- 全量测试、事实台账及 24 份规格校验通过。CLI 自查 497 个文件无诊断。Insiders 服务端工作区两次冷启动完成 526 个文件的全量诊断后均有一条未定义字段警告。`different-requires.lua` 第 77 行通过 scope.vm 读出的局部变量调用 diagnosticRevision 被报告，第 105 行通过形参调用未报告。两处悬浮均为 VM，跳转均命中 `script/vm/dependencies.lua` 第 45 行。复用编辑器会话请求单文件诊断可复现，尚未确认与本轮改动的因果关系。

## 2026-12-19 服务端首轮诊断缺少 diagnosticRevision

- [类工厂未完成与字段缓存](../skills/luals-server-dev/references/facts/classes.md#类工厂未完成与字段缓存2026-12-19)记录了同一份工作区的诊断顺序与缓存对照。上一轮发现的警告可在未打开文档的 LSP 客户端复现。用 `731068b3c` 和 `050be0c41` 两版引擎分别诊断后一版工作区，均得到相同的一条警告。固定后一版引擎，更换为前一版工作区则没有警告，分给临时诊断线程的文件数也从 249 变为 248。
- 临时副本中保留已知声明、跳过受影响的字段缓存写入后，526 个文件零诊断。未改正式引擎，Insiders 复查仍有该条警告。

## 2026-12-19 赋值诊断的值和键范围

- [赋值定位对照](../skills/luals-server-dev/references/facts/type-check.md#赋值诊断的值和键范围2026-12-19)覆盖变量、字段、元素、只读、禁止的额外键和内层构造式。嵌套记录引用别名时的既有漏报已记入任务清单。
- DM44 固定副本 1,157 个项目文件，前后均为 598 条警告和 365 条提示。按文件、诊断码、等级和消息比对，963 条全部一致。17 条赋值不匹配移到对应右值，其余 946 条范围不变。`tamper-checker.lua` 第 158 行从 t 移到 status，`SummonSkinSystem.lua` 第 627 行从下标表达式移到 entry。工作区诊断墙钟 30.24 秒，诊断后 GC 的 Lua 堆 193.19 MiB。
- 定向、全量测试和 24 份规格校验通过。CLI 自查 497 个文件零诊断。Insiders 服务端工作区复查时未见信息及以上问题，未重启或重新验证并行首诊。

## 2026-12-19 嵌套记录的别名展开

- [记录字段里的别名](../skills/luals-server-dev/references/facts/type-check.md#记录字段里的别名2026-12-19)补齐了上一轮发现的漏报。此前记录字段和写访问器绕过了别名展开，嵌套类型与直接写出同一类型的检查结果不同。
- 新检查发现服务端转换器将声明为任意整数的等级写入 LSP 枚举字段。提供器以 0 占位，汇总时按配置设置等级，语法诊断直接指定协议等级。更新内部注解和转换处的类型说明后，CLI 自查 497 个文件零诊断，协议数据未改变。
- DM44 固定副本 1,157 个项目文件。与 `3d6fc5321` 的结果逐条核对，598 条警告、365 条提示的文件、诊断码、等级、消息和范围均相同。最终复扫诊断墙钟 31.13 秒，诊断后 GC 的 Lua 堆 193.20 MiB。

## 2026-12-19 DM44 剩余警告复核

- [固定字段和回调的判空复核](../skills/luals-server-dev/references/facts/narrowing.md#dm44-固定字段和回调的判空复核2026-12-19)记录 29 个两边均可复现的位置。固定副本 CLI 全局诊断完成 1,170 份，原工程 Insiders 会话完成 1,171 份。优先复核同函数内判空或补值后的 7 处，动态键和循环 8 处、同步回调 9 处及其他 5 处分别保留证据。
- 另有 `y3/演示/第三方/行为树.lua` 第 27、30、36 行的多余参数。Selector 和 Sequence 声明了可变参数重载，运行时把变参传给父类并收集全部子节点。项目的 New 通过 Lua.Constructor 转发子类 __init，该方法只声明一个 children 参数。保留两份签名的区别，不据此放宽普通函数的参数数量检查。
- 本次未修改服务器实现、DM44 源码或配置。关闭了核对用的独立 CLI 会话。

## 2026-12-19 DM44 同函数内的判空和补值

- [15 处固定字段读点](../skills/luals-server-dev/references/facts/narrowing.md#dm44-固定字段补值与循环回边2026-12-19)的诊断与悬浮已逐项核对。签名写入候选在读点按实际调用验证。字段来源回溯识别循环汇合，区分子表写入与父表覆盖，直接检查字段的重载调用只跨普通调用保留非空性。
- DM44 固定副本的 1,157 个项目文件中，警告 598 → 578，判空 549 → 529。无新增诊断，仍有 365 条提示，无错误或信息。另减少 5 条已有判空后的警告，分别为 `monster_ability_line_flame.lua` 第 142 行，`FormUIRank.lua` 第 204、226、233 行和 `RefineFormUI.lua` 第 804 行。9 处同步回调和另外 5 处边界未变。
- 最后两次复扫的文件、等级、诊断码、消息和范围一致。最终诊断墙钟 31.23 秒，诊断后 GC 的 Lua 堆为 193.39 MiB。对照为 31.13 秒和 193.20 MiB。此次只修改服务端，未改工程源码或配置。

## 2026-12-19 内联回调继承字段非空性

- 支持[延迟形参](../../doc/type-system.md#延迟执行的回调)的块注解和函数类型。普通内联回调可以沿用局部对象上已经判空的字段。签名明确标记延迟时需在回调内部重新判断。既有异步传播规则不变。
- 相比 `2ce1e6a2e`，DM44 固定副本的 1,157 份项目文件中，警告 578 → 574，提示仍为 365，无错误或信息。10 条判空消失，包含前次列出的 9 处和 `LongPressRepeatHelper.lua` 第 161 行。6 条新增的参数不匹配都在 `CBaseUIComponent.lua` 的 3 次方法调用中，参数来自全局表。没有改动工程源码或屏蔽诊断。
- 两轮诊断的文件、范围、等级、诊断码和消息完全一致。最终诊断墙钟 30.55 秒，诊断后 GC 的 Lua 堆 193.32 MiB。

## 2026-12-19 全局表字段和内联回调赋值

- 对比 `a65ef44eb`，[固定副本](../skills/luals-server-dev/references/facts/narrowing.md#dm44-全局表字段与回调赋值2026-12-19)的警告从 574 条降至 566 条，提示仍为 365 条。按文件、范围、等级、诊断码和消息比对，无新增。
- 拖拽回调少了 4 条参数不匹配。仅检查一个字段时，另一字段仍有两条警告。另 4 条弹窗判空按未标记延迟形参的默认约定消失。注册方法实际保存了回调，延迟期间清空字段仍可能漏报。未改工程源码及配置。
- 两轮结果逐条一致。最终一轮工作区诊断墙钟 30.92 秒，诊断后完整 GC 的 Lua 堆 193.46 MiB。

## 2026-12-19 读取函数的字段来源

- 比较 `caeb6228d`，DM44 固定副本的警告 566 → 565，提示仍为 365 条。唯一变化是[自定义事件](../skills/luals-server-dev/references/facts/narrowing.md#dm44-原始字段读取后的补值2026-12-19)第 51 行的判空消失。未修改工程或诊断设置。

## 2026-12-19 闭包内工厂补值与表构造器

- 对照 `cdb53190f`，[计时器与排行榜](../skills/luals-server-dev/references/facts/narrowing.md#dm44-工厂补值与表构造器2026-12-19)分别复扫。警告 565 → 564 → 562，提示维持 365 条。未新增诊断，未改动 DM44。

## 2026-12-19 继承的可选方法

- 相对 `f009d1a2c`，[英雄子类](../skills/luals-server-dev/references/facts/type-check.md#子类实现基类可选方法2026-12-19)少两条判空。DM44 固定副本剩余 560 条警告和 365 条提示，错误与信息均为零。对比 `caeb6228d`，共减少六条警告。
- 510 条判空中，`self.m_rootUI` 和 `self._cfg` 分别有 363、58 条。这是按接收者文本分组的告警数，没有将整组判为误报。[待讨论清单](v4-tasks.md#dm44-判空与构造签名待讨论2026-12-19)记录了原始位置和决策边界。

## 2026-12-19 未声明实例字段的可空初始化

- 对照 `dd4e6f75e`，[可空初始化](../skills/luals-server-dev/references/facts/narrowing.md#未声明实例字段的可空初始化2026-12-19)在 DM44 固定副本两次复扫结果逐条一致。警告 560 → 181，判空 510 → 131，未新增其他诊断。全局扫描保留 365 条提示，错误和信息均为零。赋值处的新提示默认只对打开的文件启用。
- 减少的 379 条中，`m_rootUI` 占 363 条，`_noticeRoot` 占 5 条。后者在初始化方法内仍有 7 条。`_cfg` 继承了显式可空声明，56 条和 2 条均保留。CLI 实测 `get_child` 的返回值仍含 nil，`m_rootUI` 的外部读取还包含另一分支未注解的 parent 带来的 any。
- 本次 `project.snapshot` 扫描 1,157 个项目文件和 13 个标准库文件。最终一轮诊断墙钟 31.52 秒，诊断后 GC 的 Lua 堆 193.91 MiB。未修改项目副本。

## 2026-12-19 基础类型守卫

- [直接判断与字面量比较](../skills/luals-server-dev/references/facts/narrowing.md#字面量重载的基础守卫2026-12-19)接入主线。独立 LSP 会话只在内存里更新 `IsHero` 的声明，核对第 1144 行的接收者类型、成员补全、判空诊断和撤回。未改动 DM44 文件。
- 相对 `b972cabae` 的固定副本基线，未改注解的两次扫描均逐条保留 181 条警告和 365 条提示，错误与信息为零。1,157 个项目文件与 13 个标准库文件，前后诊断墙钟分别为 31.52 秒和 30.98 秒，GC 后 Lua 堆分别为 193.91 MiB 和 194.19 MiB。首次复扫加载用时 9.88 秒，最终复扫回到 3.75 秒。耗时仅作回归观察。

## 2026-12-19 实例字段清空后读取原型默认值

- [原型默认值回归](../skills/luals-server-dev/references/facts/narrowing.md#实例字段回退到原型默认值2026-12-19)。相对 `62d6ac5ce` 的同源码扫描基线，DM44 固定副本两次复扫仅撤回 `y3/tools/log.lua` 第 135 行的判空。警告 181 → 180，提示 365 条，错误和信息均为零。未改动项目文件。
- 1,157 个项目文件和 13 个标准库文件。两次完整诊断墙钟为 31.16 秒和 31.77 秒，GC 后 Lua 堆均为 194.22 MiB。仅作回归观察。

## 2026-12-19 保存旧原型方法后包装

- [保存旧方法的悬浮与跳转](../skills/luals-server-dev/references/facts/view.md#保存原型方法再包装2026-12-19)在独立 CLI 会话核对。相对 `e50f2b141`，DM44 固定副本仅撤回 `monster_ability_ground_smash.lua` 第 118 行的判空，警告 180 → 179，提示 365 条。未修改项目副本。
- 1,157 个项目文件与 13 个标准库文件，全量诊断墙钟 31.44 秒，GC 后 Lua 堆 194.32 MiB。

## 2026-12-19 字符串模式的捕获和回调

- [模式串回归](../skills/luals-server-dev/references/facts/returns.md#字符串模式与捕获返回值2026-12-19)在 DM44 固定副本的 1,157 个项目文件和 13 个标准库文件上验证。与 `wrapperDm1` 对照，警告 179 → 184，提示 365 条，错误和信息均为零。全量诊断墙钟 32.13 秒，GC 后 Lua 堆 194.69 MiB。未改动副本。
- `attribute.lua` 第 292 行的逐行迭代误报撤回。初版新增 13 条警告，补齐任意输入都能匹配的模式后撤回其中 7 条。余下 5 条来自 `Util.lua` 和 `ConfigManager.lua` 中的两处重复匹配。`gsub` 已匹配花括号，回调收到普通字符串，后续 `match` 未保留第一次匹配的结构。另 1 条在 `unit.lua` 第 1996 行，宿主返回的文本若没有圆括号，捕获可能为空，需核对宿主契约。
- 同一份 LuaLS 工作区用旧引擎和模板检查无诊断。新签名暴露 32 条，其中 24 条来自悬浮测试回调允许空值。补足断言、明确判空、修正 URI 拆分返回注解并覆盖 UTF-16 越界后，CLI 检查 501 个文件无诊断，Insiders 面板复查为空。

## 2026-12-19 调试信息的字段和栈帧判空

- [调试信息回归](../skills/luals-server-dev/references/facts/returns.md#调试信息的字段和栈帧判空2026-12-19)相对 `53ad07931` 复扫 DM44 固定副本的 1,157 个文件。警告 184 → 194，增加 10 条 `type-need-check-nil`，未撤回旧诊断。没有修改副本。
- `global_main.lua` 两条、`y3/testcase/double.lua` 四条、`y3/object/runtime_object/local_player.lua` 两条来自第 2、3 层。`y3/tools/log.lua` 一条来自动态层级。`y3/tools/doctor.lua` 一条来自已经通过局部变量判断的函数，属于保存类型标签后未收窄的误报。
- LuaLS 自检初次新增七条。日志补缺帧处理，`doctor.lua` 的函数分支与 `ltest.lua` 的函数参数明确类型后恢复零诊断。诊断注册也在没有调用帧时回退到 `?`。

## 2026-12-19 二进制格式、文件加载和读取

- [打包检查](../skills/luals-server-dev/references/facts/type-check.md#二进制格式项2026-12-19)按实参和格式项定位。[加载器与读取分支](../skills/luals-server-dev/references/facts/returns.md#文件完整返回值与读取分支2026-12-19)保留同源返回值，恢复了参数包的格式枚举补全。
- LuaLS 首轮自检新增 12 条警告，来自 8 处整文件读取。文件工具和模块加载器返回读取错误，调试与测试入口确认读取成功后再使用。修复后 504 个文件零诊断。
- 相对 `32696e15f`，DM44 固定副本 1,157 个文件警告 194 → 195。新增 `y3/debugger.lua:13` 的 `type-param-mismatch`，读取结果未判空就传给 `load`。`y3/tools/utility.lua:313` 已经检查读取结果。没有修改副本。

## 2026-12-20 文本返回值与数字守卫

- [文本与数字推断](../skills/luals-server-dev/references/facts/returns.md#文本与数字字面量调试库重载2026-12-20)首轮使 LuaLS 自检出现 11 条警告。普通 `tonumber` 接受可空输入后撤回 10 条。[数字守卫](../skills/luals-server-dev/references/facts/narrowing.md#数值标签和重置后的空表读取2026-12-20)使 JSON-RPC 的长度检查能证明整数，505 个文件恢复零诊断。
- 相对 `514ea1624`，DM44 固定副本 1,157 个文件从 195 条警告变为 203 条。CLI 悬浮确认两个有跨方法写入的容器在动态读取时被认定为空。修复后 201 条，原有 195 条未变化。没有修改副本。
- `ConfigManager.lua:2406` 将动态文本转换后组成的数组作为整数数组返回，元素可能为空。`MallMgr.lua:554、662` 对宽数字整除后传给整数形参，浮点操作数仍可能产生浮点值。
- `MallMgr.lua:1917、2120` 的上限来自非空十进制数字捕获，当前捕获只保留字符串类型，转换仍含空值。`y3/util/patch.lua:10` 的元方法参数无注解，排除整数后的剩余可能值超出 `Fix32` 允许的数字和字符串。外层包装函数有更窄的键类型，尚未传到元方法。

## 2026-12-20 数字捕获的转换

- [捕获结果](../skills/luals-server-dev/references/facts/returns.md#非空数字串的捕获与转换2026-12-20)对照 `dbc20cdc8`。DM44 固定副本 1,157 个文件的警告从 201 降至 199，只撤回 `MallMgr.lua:1917、2120` 两处。没有改动副本。
- 其余四处保留。`ConfigManager.lua:2406` 的分割会保留中间空段，映射时转换失败可能留下空洞。`MallMgr.lua:554、662` 的参数未排除小数，整除后仍可能是浮点值。副本没有对应的实际配置，无法证明运行时一定碰到这些输入。
- `y3/util/patch.lua:10` 的局部缓存只有第 20 行一个外部读取，键有数字或字符串注解。现有唯一使用位置推断面向直接调用和回调，缺键回退签名没有表达索引键到回调形参的传递。保留为后续可研究的通用推断问题。

## 2026-12-20 唯一索引提供回调形参类型

- [唯一索引回归](../skills/luals-server-dev/references/facts/returns.md#唯一索引与回调键类型2026-12-20)对照 `46fd74553`。未改动 DM44 固定副本。1,157 个文件的警告从 199 降到 198，逐条比对只撤回 `y3/util/patch.lua:10:24` 的 `type-param-mismatch`。本仓库 506 个文件没有诊断。
- 独立 CLI 会话在工作区就绪后核对 `n` 的五处悬浮。第 5、7 行是 `number | string`，第 8 行是 `integer`，第 10 行是 `float | string`，第 12 行恢复为 `number | string`。上一轮记录的 `ConfigManager.lua` 和 `MallMgr.lua` 三处输入问题仍保留。

## 2026-12-20 格式化实参检查

- [格式化参数](../skills/luals-server-dev/references/facts/type-check.md#格式化参数与未求出的返回位置2026-12-20)对照 `23995662c`。首轮仓库扫描发现三个 JSON 工具的行列号调用都误报。CLI 核对三个 `find_line` 的悬浮均为两个 `unknown?` 返回值。修正元编程实参查询后，506 个文件恢复零诊断。
- 未改动 DM44 固定副本。1,157 个文件的 198 条警告按路径、位置、编号和消息对比均未变动。

## 2026-12-20 原始读写与局部表身份

- [原始读写回归](../skills/luals-server-dev/references/facts/returns.md#原始读写与局部表身份2026-12-20)对照 `3bfb1619d`。修复联合分支误取后备字段，以及签名写入后经别名把原表传入下一次调用却读到旧值的问题。写入值依赖缺失时保持未完成，后续对同一键的确定写入可覆盖它。
- 首轮仓库检查在局部读点发现一处流图缓存判空警告，修正后本仓库 506 个文件零诊断。DM44 固定副本 1,157 个文件的 198 条警告按路径、位置、编号和消息逐条一致。

## 编辑器配置复核（2026-12-21）

[局部变量名排除](../skills/luals-server-dev/references/facts/binding-diagnostics.md)接入 `unused-local`。开发期间，VS Code Operator 与本仓库 CLI 同时报告 18 条诊断。补全项的内部编辑类型、可选值断言、行内提示参数文档和悬浮测试的异步标记修正后，Operator 返回 0 条 Information 及以上诊断。随后重启服务端核对实际悬浮时，曾复现 1 条既有的[类工厂字段缓存误报](../skills/luals-server-dev/references/facts/classes.md#类工厂字段缓存复测2026-12-21)，同一会话的方法跳转正确。

## 2026-12-20 自举服务器实例的悬浮和补全

- 同一工作区、同一宿主，分别加载 4d084ec7b 和 8209b9a4b 的脚本。在启动赋值处服务器为 LanguageServer，在 master 的状态上报中跨文件读取却为 any。二者都没有方法补全和定义目标。测试会多次写入临时服务器，不能以启动代码中的一次赋值为所有跨文件读取的确定值。
- LuaLS 显式声明可选的服务器字段。保存检查过的局部实例，避免其他调用让字段上的判空结论失效。启动沿用工厂返回的实例，状态请求使用注册回调的参数，测试替身沿用进度测试的内联类型标注。没有改变 VM 的跨文件写入优先级。
- Insiders 自举的状态上报处，getIdleTime 恢复两个返回值及说明，冒号补全包含该方法在内共 17 项。独立会话定位到 script/language-server/idle.lua 第 45 行。530 份工作区报告无 Information 及以上诊断。

## 2026-12-21 合并共享快照与并行诊断

- 在 Windows x64 上重编宿主，四线程分配器测试、全量测试和 stdio 诊断回归通过。合并前的 Insiders 窗口有一条 `diagnosticRevision` 未定义提示。重启后 544 个目标中有 514 个交给 4 个临时诊断线程，全部完成后 Operator 两次查询均无 Information 及以上诊断。仅记录本次结果，原有类工厂缓存问题仍待复核。
- CLI 从磁盘检查本仓库 515 个文件，零诊断。服务端启动日志另有两次协程让出较慢的警告，行内提示 500 毫秒，赋值类型诊断 161 毫秒。两项均为协程连续运行时间。

## 2026-12-21 DM44 客户端合并前后对照

[原工程回放](v4-dm44-merge-20261221.md)串行执行 12 轮。每轮 1,158 个项目文件与 13 个标准库文件，共收到 768 条 Warning 和 403 条 Hint。合并前后逐条对照范围、级别、代码及消息，没有差异。六个位置的补全与悬浮一致，传入原结果 ID 重拉时没有变动。

## 2026-12-21 重载实现的形参

合并主签名和重载输入后，旧用例缺少类型守卫声明的问题显现。补入夹具的 `type` 声明，增加未收窄的错误传参和跨重载组合反例。真实函数 `bindGC` 已去掉两条手动转换，读点见[事实记录](../skills/luals-server-dev/references/facts/classes.md#实现形参合并主签名和重载2026-12-21)。
