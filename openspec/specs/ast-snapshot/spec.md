# 文件语法快照

## Purpose

定义可跨线程传输的文件语法快照，使主线程能够直接从文件级语法结构重建语义，并独立获取与同一源码版本一致的节点位置。

## Requirements

### Requirement: 按运行时配置启用 LuaJIT 扩展语法

解析器 SHALL 在 `runtime.version` 为 `LuaJIT` 且 `runtime.enableLuaJITExtensions` 为真时启用 V3 的扩展语法集合。开关 SHALL 默认为假。各版本均 SHALL 支持通过 `runtime.nonstandardSymbol` 独立启用单项，且总开关 SHALL 保留显式配置的其他语法。同时启用相互冲突的语法时，行为未定义。以下场景均以语法不冲突为前提。

#### Scenario: 总开关与单项独立生效
- **WHEN** 仅选择 LuaJIT，或在其他版本只打开总开关
- **THEN** 解析器 SHALL 对未单独启用的扩展语法报告语法诊断
- **WHEN** 用户只选择 `number_underscore` 和 `??`
- **THEN** 数字分隔符和空值合并 SHALL 可用，三元表达式和箭头函数仍需另行启用

#### Scenario: 兼容 V3 的语法组合
- **WHEN** LuaJIT 项目开启总开关
- **THEN** 快照 SHALL 支持带点号的安全访问和调用、空值合并、三元表达式、算术右移、复合赋值、逻辑别名、常量声明、循环继续、箭头函数及数字分隔符
- **AND** 不带点号的安全调用、索引及方法、额外的注释语法和反引号字符串 SHALL 仍由各自的非标准符号控制

#### Scenario: 扩展语法区分上下文
- **WHEN** 同一文件用 `~=` 做语句中的异或赋值和表达式中的不等比较
- **THEN** 解析器 SHALL 区分两种用途，VM SHALL 只对复合赋值写回结果
- **AND** 空值合并 SHALL 保留左侧的假值，三元表达式 SHALL 保留被选分支的假值和空值
- **AND** `const` 与 `continue` SHALL 仍可作标识符使用，扩展常量在有效作用域内被写入或重新声明时 SHALL 报告诊断

#### Scenario: 编辑中切换扩展开关
- **WHEN** 客户端修改已打开文件所在项目的扩展开关
- **THEN** 语法诊断、定义和悬浮 SHALL 使用新选项重新解析的快照，无需编辑文件

### Requirement: 文件语法快照可序列化

解析产物 SHALL 是可序列化的文件快照，以快照内节点 ID 表达节点信息和结构。字节位置 SHALL 与结构分存并对应同一快照；主线程 SHALL 能在不重建整棵对象树的情况下读取结构和位置。

#### Scenario: 序列化往返保留语法和位置
- **WHEN** 包含局部声明和读取的文件 AST 跨线程传输
- **THEN** 主线程 SHALL 能通过节点 ID 遍历两者，并读取各自对应的字节范围

#### Scenario: 大型声明文件的结构列跨线程传输
- **WHEN** 包含类、字段和分组注解的文件经解析线程传到主线程
- **THEN** 按节点 ID 查询首个子节点、下一个兄弟节点、所属注释和注解分组 SHALL 与相同选项下的直接解析结果一致
- **AND** 缺失的链接 SHALL 返回 `nil`，按 `pairs` 遍历 SHALL 恰好得到各列中存在的键值对

### Requirement: 只发布当前文件状态的快照

主线程 SHALL 拒绝文件版本或解析配置已经过时的解析结果，且快照与声明索引贡献 SHALL 一起对查询可见。

#### Scenario: 较早请求的结果迟到
- **WHEN** 较新的文件快照已发布后，较早的 worker 结果才返回
- **THEN** 迟到结果 SHALL NOT 覆盖当前快照或其声明索引，也 SHALL NOT 触发换代

#### Scenario: 裸全局引用随文件快照更新
- **WHEN** 从默认共享环境的裸全局声明或读取处查找引用
- **THEN** 同一 VM 中的当前文件快照 SHALL 提供同一共享环境的裸名读写位置，包括只读取该名称的文件
- **AND** 同名局部、非默认环境和表成员 SHALL NOT 混入；不包含声明时 SHALL 排除声明性写入
- **AND** 文件快照替换或撤销后 SHALL NOT 返回旧位置

### Requirement: AST 可独立驱动 VM 求值测试

VM SHALL 支持从文件快照和节点身份查询语义，无需 LSP 请求或 worker 调度。

#### Scenario: 共享全局表的固定字段独立求值
- **GIVEN** 多个文件写入同一共享全局表，其中一个字段的初始化值依赖循环或无法确定
- **WHEN** 读取另一个能确定来源的具名成员
- **THEN** VM SHALL 保留该成员的类型、调用返回值及参数检查，且 SHALL NOT 把按键取得的部分结果缓存成完整表
- **AND** 同文件先后覆盖的字段 SHALL 按读点选取，多个外部文件对同一路径的冲突写入 SHALL NOT 按文件名决定取值

#### Scenario: 全局表跨文件保留绑定的类
- **WHEN** 顶层用表构造器直接初始化带 `@class` 的共享全局变量，其他文件读取该变量
- **THEN** 求值、悬浮和补全 SHALL 保留类及成员。同文件的初始化值和重新赋值 SHALL 仍按读点查询
- **AND** 多个文件的有效写入均直接初始化同一公开类时 SHALL 保留该类，定义查询 SHALL 保留各处声明
- **AND** 不同类、同名文件局部类、同文件后续无注解覆盖或条件写入 SHALL NOT 仅按名称合并成同一个类
- **AND** 相同类名 SHALL NOT 证明两个表具有相同对象身份。对同一字段的冲突写入 SHALL NOT 通过类预览选中任意一处

#### Scenario: 跨文件全局声明的类型优先级
- **GIVEN** 读点在其他文件，各来源各有一次无条件全局写入
- **WHEN** 一处直接用表构造器初始化公开类，另一处使用无注解表构造器
- **THEN** 读取、悬浮和补全 SHALL 保留公开类及能确定的额外成员，定义和引用 SHALL 保留各处来源
- **AND** 两个构造器都初始化同一成员时 SHALL 优先使用带类的初始化。同级初始化互相冲突时 SHALL NOT 按文件名选值
- **AND** 明确的类型声明 SHALL 优先于无注解写入和仅声明为 `any` 或 `unknown` 的写入。函数有具体返回类型或泛型返回类型时 SHALL 优先于只返回宽泛类型的签名
- **AND** 多个同等明确的类型不一致时 SHALL NOT 依赖文件名或发布顺序选出其一。同文件已有的写入 SHALL 继续按读点生效
- **AND** 两个文件向同一直接成员写入可确定为同一导出对象的值时 SHALL 保留该对象的成员。不同对象或未完成的求值 SHALL NOT 作为相同对象处理

#### Scenario: 跨文件导出类与无注解调用同时写入
- **GIVEN** 读点在其他文件，写入均位于顶层且无条件
- **WHEN** 全局名有公开类表声明，其他来源仅用无注解调用初始化它
- **THEN** 读取和成员查询 SHALL 保留已声明的类
- **WHEN** 共享环境的直接成员导出一个由表或调用初始化、没有重绑的局部公开类，其他来源仅以无注解调用写入该成员
- **THEN** 跨文件读取 SHALL 使用唯一的类声明，定义查询 SHALL 保留不同写入位置
- **AND** 条件导出、局部变量重绑、不同的明确声明或标量冲突 SHALL NOT 用这条规则消解。类型优先级 SHALL NOT 用于推断对象身份

#### Scenario: 全局类的嵌套成员
- **WHEN** 闭包通过共享环境读取全局表的固定字段
- **THEN** VM SHALL 沿用该字段的写入路径。跨文件嵌套写入的值无法确定时 SHALL 保留字段名和可确定的兄弟字段
- **AND** 若同文件顶层稍后写入该完整路径，函数体内的读取 SHALL NOT 仅因位置靠前就报告字段不存在。顶层立即读取及同名局部变量不适用此规则

#### Scenario: 未解析的调用目标仅借用声明展示签名
- **WHEN** 字段求值未完成，但静态路径上有唯一可用函数声明
- **THEN** 悬浮及签名帮助 SHALL 在函数签名首行末尾附加 `-- unresolved`，并保留原有返回值列表
- **AND** 展示签名 SHALL NOT 参与调用求值或诊断，确定目标后 SHALL 不再显示标记

#### Scenario: 局部读取保留当前字面量
- **WHEN** 读取 `local x = 42` 后的 `x`，或读取明确执行 `x = 7` 后的 `x`
- **THEN** VM SHALL 分别得到字面量 `42` 或 `7`，不因初始化或赋值宽化为 `integer`

#### Scenario: 合流只保留可达路径上的值
- **WHEN** `x` 初始化为 `42`，且仅一条可达分支将它改为 `7`
- **THEN** 合流后的读点 SHALL 得到 `42 | 7`

#### Scenario: 短路 OR 按各自读点收窄
- **WHEN** `first`、`second`、`third` 均为 `any`，条件为 `not (first or second or third)`
- **THEN** 每个操作数在自身真假值被测试前 SHALL 保持 `any`；该条件成立分支中的三个值 SHALL 分别收窄为 `false | nil`

#### Scenario: 数值常量折叠使用读点值
- **WHEN** 在 `local x = 1; x = 2; return x + 1` 中查询返回表达式
- **THEN** VM SHALL 折叠为 `3`，不得使用旧的初始化值

#### Scenario: 泛型绑定不宽化实参
- **WHEN** 将 `42` 或读点值已知为 `42` 的局部变量传给 `fun<T>(value: T): T`
- **THEN** VM SHALL 绑定并返回字面量 `42`

#### Scenario: 反引号泛型形参从字符串读值绑定类型名
- **WHEN** 固定形参的类型是反引号包住的单个泛型名，且实参读值为可解析的字符串字面量
- **THEN** VM SHALL 在签名声明文件解析该类型名并按普通泛型候选规则实例化返回槽；类成员的定义 SHALL 复用既有 VM 字段查询
- **AND** 形参类型仍为 `string`；非字符串 SHALL NOT 提供候选；未解析的名字 SHALL 作为同名名义类型候选；普通泛型 SHALL 保留实参原值

#### Scenario: 单占位符模板保留前后缀和数组形状
- **WHEN** 固定形参使用带字面前后缀的反引号泛型，直接接收字符串或从数组元素取得字符串
- **THEN** VM SHALL 拼接类型名并在签名声明文件解析；形参 SHALL 保留对应的字符串、可空或数组结构
- **AND** 非字符串和表的具名字段 SHALL NOT 提供数组模板候选；未解析的名称 SHALL 作为同名名义类型候选

#### Scenario: 泛型绑定代入整个签名
- **WHEN** 以 `42` 和 `nil` 调用 `fun<T>(value: T, other: T?): (T?, T | false, T & number)`
- **THEN** VM SHALL 由 `value` 推断 `T = 42`，将形参实例化为 `42` 和 `42 | nil`，再从实例化后的签名依次读取 `42 | nil`、`42 | false` 和 `42`
- **AND** VM SHALL NOT 修改原签名或读取函数体

#### Scenario: 枚举声明名悬浮
- **WHEN** 光标位于 `@enum` 或 `@enum(key)` 的声明名上
- **THEN** 悬浮 SHALL 显示 `(enum)` 和声明名，范围仅覆盖名称，表尚未写完也可显示
- **AND** 类型引用 SHALL 仍按别名解析为表值或表键的联合，普通别名 SHALL NOT 标为枚举

#### Scenario: 泛型别名替换并参与调用反推
- **WHEN** `Box<T>` 定义为 `{ value: T }`，`Outer<T>` 定义为 `Inner<T>`，且 `ABC<K>` 定义为 `K`
- **THEN** 查询 `Box<string>.value` SHALL 得到 `string`；经嵌套别名接收的数组 SHALL 能反推出调用方泛型；`ABC<T>` 接收 `1` SHALL 推断 `T = 1`
- **AND** 泛型别名 SHALL 按声明位置绑定实参，并在查询需要时递归展开，不改变调用方的别名解析环境

#### Scenario: 可选形参按联合规则反推
- **WHEN** `T?` 接收 `false | nil`，或 `fun<T>(a: T, b: T?): T` 接收 `(42, 21)`
- **THEN** VM SHALL 分别推断 `T` 为 `false` 和 `42 | 21`
- **AND** `T?` 收到 `nil` 或省略时 SHALL NOT 提供候选

#### Scenario: 泛型候选宽化只用于验证合并
- **WHEN** 从求值结果为 `42` 和 `21` 的两个实参推断同一个无约束泛型 `T`
- **THEN** VM SHALL 按宽化后的 `integer` 判断候选可以合并，但推断结果 SHALL 是原始候选的联合 `42 | 21`，而非 `integer`，不论实参的字面量来自显式注解还是隐式读点
- **AND** 此规则 SHALL NOT 改变 VM 的赋值和读点行为

#### Scenario: 泛型自身的约束按原始候选检查
- **WHEN** 泛型 `T` 自身的约束是字面量 `42`
- **THEN** 候选 `42` SHALL 满足该约束，候选 `21` SHALL NOT 因同为 `integer` 而满足该约束或参与推断
- **AND** 没有合格候选时，VM SHALL 使用原约束作为绑定；受约束的变参按槽保留位置，不相容槽使用原约束

#### Scenario: 真值约束保留候选的真值部分
- **WHEN** 泛型受 `truly` 或其别名约束，候选为宽 `boolean` 或可空联合
- **THEN** VM SHALL 分别保留 `true` 或联合中可证明为真的成员；候选无法确定时 SHALL 保持查询未完成
- **AND** 真值与假值重载并存时，`never` 返回分支 SHALL NOT 污染可用返回结果或后续重载匹配

#### Scenario: 空类型参与联合和返回包
- **WHEN** `never` 与其他类型合并
- **THEN** 联合 SHALL 排除 `never`；只有 `never` 时 SHALL 保留它
- **AND** 合并返回包时，固定槽含 `never` 的路径 SHALL NOT 与其他可能的路径一同参与后续调用；单独的变参尾槽含 `never` SHALL NOT 使路径为空

#### Scenario: 声明不正常返回的签名
- **WHEN** 函数声明或函数类型的固定返回槽直接声明为 `never`
- **THEN** VM SHALL 标记该签名不会正常返回，明确调用此类稳定局部函数的语句 SHALL NOT 产生正常后继
- **AND** VM SHALL NOT 将单个失败重载的标记传播给其他重载，也不得将可选值、含其他可能值的联合或单独的变参尾槽视为必定终止
- **AND** 注解补全 SHALL NOT 提供旧的 `@noreturn` 标记

#### Scenario: 联合形参只从固定分支未覆盖的值反推
- **WHEN** `T | number` 接收 `string | number`
- **THEN** VM SHALL 只将 `string` 作为 `T` 的候选；若固定分支覆盖全部成员，组合槽 SHALL NOT 提供候选

#### Scenario: 交集形参验证固定分支后反推
- **WHEN** `T & number` 接收 `42`，且另一个独立 `T` 形参接收 `21`
- **THEN** VM SHALL 保留原始候选 `42`，与 `21` 合并成 `42 | 21`
- **AND** 固定分支不相容时 SHALL NOT 提供候选，多个泛型分支竞争时 SHALL NOT 猜测归属

#### Scenario: 注解数组保留元素并参与泛型推断
- **WHEN** `fun<T>(x: T): T[]` 接收 `42`，或 `fun<T>(xs: T[]): T` 接收注解的 `string[]`
- **THEN** VM SHALL 将前者实例化为 `42[]`，整数下标读取为 `42`；后者 SHALL 从数组元素反推 `T = string`
- **AND** 读取注解数组 SHALL NOT 隐式添加 `nil`

#### Scenario: 数字转换与整数索引读取
- **WHEN** 将 `number`、`float`、`1.0` 或 `1.5` 转到 `integer`
- **THEN** VM SHALL 允许前三者并拒绝 `1.5`；类型包含关系 SHALL 继续区分 `number` 和 `integer`
- **AND** 动态数字键读取数组、普通索引表或类的整数索引 SHALL 返回可能命中的值，不因可能越界加入 `nil`
- **AND** 索引和重载的宽窄、类型交集 SHALL 保留原有规则

#### Scenario: 整数数值循环变量读取注解数组
- **WHEN** `for i = 1, #values do` 中 `values` 的类型为 `T[]`，循环控制表达式均为整数
- **THEN** 循环变量 `i` SHALL 求值为 `integer`，`values[i]` SHALL 读取为 `T`，不因循环变量缺少 VM 值而得到 `nil`

#### Scenario: 数值循环的上界与步长
- **WHEN** Lua 5.3 至 5.5 的数值循环初值为整数，步长为整数或省略
- **THEN** 循环变量 SHALL 为 `integer`，即使上界为小数或只能确定为 `number`
- **AND** 初值或步长不能确定为整数时 SHALL 保留 `number`。Lua 5.1、5.2 和 LuaJIT 沿用全部控制值均为整数才推断为整数的规则

#### Scenario: 整数键读取固定元组保留显式 nil 槽
- **WHEN** 使用动态 `integer` 键读取 `[T, nil, T]`、`[T, T]` 或 `[T, T, nil]`
- **THEN** VM SHALL 分别返回 `T | nil`、`T` 和 `T | nil`
- **AND** 元组读取 SHALL 保留显式 `nil` 槽，不因越界额外添加 `nil`

#### Scenario: Lua 5.5 命名变参包按注解求值
- **WHEN** Lua 5.5 函数声明命名变参 `...args`，并用 `---@param ... T` 或 `---@vararg T` 声明元素类型
- **THEN** `args[integer]` SHALL 求值为 `T`，`args.n` SHALL 求值为 `integer`
- **AND** 普通 `...` 展开 SHALL 继续求值为变参元素类型

#### Scenario: 普通表动态键读取及写入
- **WHEN** 动态键读取普通表，或同一函数作用域的代码在读取前对表字段写入
- **THEN** VM SHALL 合并动态键可能命中的字段值，不因可能越界额外添加 `nil`，并保留显式写入的 `nil`
- **AND** 确定的顺序写入 SHALL 覆盖同一对象的同一具体键的旧值；分支、循环或跳转中的不确定写入 SHALL 保守合并可能值
- **AND** 无法确定写入对象或键是否影响读取时 SHALL 保持未完成；本阶段 SHALL NOT 要求追踪跨函数调用的表写入副作用

#### Scenario: 同文件普通表的字段别名保留读点来源
- **WHEN** 局部变量保存普通表的嵌套字段，再通过该变量写入保存的表，随后重绑原字段
- **THEN** 重绑前经原字段读取 SHALL 得到该写入的值，且定义跳转到该写入
- **AND** 重绑后，两个接收者 SHALL 分别读取旧表与新表，定义跳转 SHALL 分别定位到对应表的写入或构造键
- **AND** 未显式初始化的全局嵌套字段 SHALL 保留先写后读的值推断与定义跳转

#### Scenario: 类具名成员的求值和定义跳转使用相同的继承选择
- **WHEN** 读取或查询一个类的具名成员，且不存在优先命中的显式字段契约或索引
- **THEN** VM SHALL 按既有继承遍历顺序选择第一个有贡献的类，保留该类的多条贡献，不合并被覆盖的成员
- **AND** 定义查询 SHALL 复用此选择，即使字段值尚未求出；仅以 `@type` 使用类的实例写入 SHALL NOT 成为类成员来源
- **AND** 已选中的显式具名声明 SHALL 提供定义位置；显式字段与索引的既有匹配规则不变

#### Scenario: 泛型签名返回的记录保留具名字段定义位置
- **WHEN** 泛型签名从普通表实参取出记录类型，或对有来源的记录做交集或联合
- **THEN** 返回记录固定字段的定义查询 SHALL 定位到调用点读取所选的写入或构造键，合并重复位置但保留同型不同来源
- **AND** 来源 SHALL NOT 改变类型相等、相容性或展示，不得污染其他调用的记录
- **AND** 规则 SHALL 适用于任意函数名和类型索引键，不推断调用副作用或任意标量来源

#### Scenario: Custom 字段变换保留类型和定义来源
- **WHEN** 已获准执行的 Custom 别名枚举具名记录或类的字段，将字段标为可选后构造新记录
- **THEN** 新记录 SHALL 保留字段类型和定义来源，不修改输入，且类字段 SHALL 沿用既有继承与覆盖规则
- **AND** 当前快照替换或撤销后 SHALL NOT 返回旧字段或旧定义；不支持或无法完整枚举的形状 SHALL 保持未完成
- **AND** 字段枚举、可选化和记录构造 SHALL 仅经显式上下文提供，不暴露宿主内部对象或改变执行授权

#### Scenario: Custom 变换链划定逐分支执行范围
- **WHEN** 已获准执行的 Custom 别名通过节点的 `chain` 开启变换链并调用链内 `every`
- **THEN** 后续步骤 SHALL 分别作用于展开后的联合成员；交集 SHALL 先按既有 VM 规则求交，不拆分交集两侧
- **AND** `eachField` SHALL 跳过明确的非表值，保留字段定义来源；无法完整枚举的分支 SHALL 使结果保持未完成
- **AND** `result` SHALL 合并各分支并返回普通节点；此后的 `array` SHALL 将整个结果作为数组元素
- **AND** 回调中开启的独立链 SHALL NOT 改变外层的分支范围；未调用 `result` 的链 SHALL NOT 作为别名结果

#### Scenario: Custom 按字符串查询已声明类型
- **WHEN** 已获准执行的 Custom 别名调用 `c.type`，传入字符串或包装后的字符串字面量
- **THEN** 查询 SHALL 按别名声明文件的普通类型可见性解析非参数化类型，只读取当前快照，不接受自选 URI
- **AND** 直接返回缺失或无效的查询结果时求值 SHALL 保持未完成；显式 `nil` 类型 SHALL 仍为完成态，递归别名 SHALL 沿用既有循环保护
- **AND** 声明发布、替换和撤销后 SHALL 使用新一代快照，不复用旧结果或扩大执行授权

#### Scenario: Custom 转发函数参数并替换返回值
- **WHEN** 已获准执行的 Custom 别名用 `c.member` 读取静态字符串键，并用 `c.signature` 指定新的返回槽
- **THEN** 求值 SHALL 为每条原签名保留参数名、类型、可选性、变参和泛型作用域，原签名 SHALL 保持不变
- **AND** 指定 `omitReceiver` 时 SHALL 省略显式的 `self` 接收者，不得重复移除冒号方法的首个业务参数
- **AND** 缺失、不可调用或循环依赖的成员 SHALL NOT 产生伪造签名

#### Scenario: 内置构造签名运算符
- **WHEN** 在工厂变量的 `@type` 或函数、可调用类的 `@overload` 中引用 `Lua.Constructor<T, Method>`
- **THEN** 调用 SHALL 接受目标方法除接收者外的参数，返回一个目标类型的值，签名帮助、悬浮和参数检查 SHALL 使用转发后的签名
- **AND** VM SHALL NOT 依据构造函数或类型运算符的名称分派行为，既有精确类的字段写入限制 SHALL 保持不变

#### Scenario: 自定义别名读取模块返回值并保留字段定义位置
- **WHEN** 显式启用的 VM 通过函数签名展开自定义别名，且求值体请求模块返回值
- **THEN** 别名声明 SHALL 在签名声明文件解析，模块路径 SHALL 按调用文件和工作区配置选择
- **AND** 查询 SHALL 只读当前已发布快照，不执行模块；具名字段定义 SHALL 指向模块中的来源
- **AND** 快照过时或撤销、缺失字段及无法完成的循环 SHALL NOT 给出旧位置或伪造定义，不按函数名触发

#### Scenario: 普通工作区默认推断标准库 require 的返回值
- **WHEN** 普通工作区加载随服务端发布的 `package` 声明，且标准库 `require` 以可解析的字符串字面量调用
- **THEN** 调用 SHALL 通过签名和标准库自身可见的别名读取模块首返回值并保留字段来源，转发其他模块的首返回值亦适用
- **AND** 路径选择 SHALL 排除调用文件自身，再从剩余匹配中选择；局部同名函数 SHALL 按其自身声明求值
- **AND** 首返回值 SHALL 按当前已发布的别名声明求值，不继续使用被替换的快照

#### Scenario: 模块查找优先遵循搜索模板顺序
- **GIVEN** 项目中有 `config.lua` 和 `lib/config.lua`，调用文件的有效 `runtime.path` 为 `["lib/?.lua", "?.lua"]`
- **WHEN** 分别从 `main.lua` 和 `lib/main.lua` 查询普通模块 `config`
- **THEN** 两处查询 SHALL 都按 `runtime.path` 的模板顺序先返回 `lib/config.lua`，再返回 `config.lua`，即使后者更靠近调用文件
- **AND** `runtime.pathStrict` 开启和关闭时 SHALL 使用相同的排序规则，同一文件匹配多个模板时 SHALL 只保留最先命中的模板
- **AND** 模块返回类型 SHALL 取自首个匹配文件，定义跳转 SHALL 按相同顺序提供全部匹配位置，悬浮 SHALL 保留文件与命中模板的对应关系

#### Scenario: 同一搜索模板命中多个文件
- **GIVEN** 宽松模式下 `?.lua` 同时匹配 `a/config.lua` 和 `b/config.lua`，两个目录属于同一个项目根目录
- **WHEN** 先后从 `b/main.lua` 和项目根目录的 `main.lua` 查询 `config`
- **THEN** 前一次查询 SHALL 优先返回距离较近的 `b/config.lua`，后一次查询因距离相同 SHALL 按 URI 升序优先返回 `a/config.lua`
- **AND** 文件加载顺序、查询先后和缓存命中 SHALL NOT 改变同一调用位置的结果顺序

#### Scenario: 同名模块补全使用模块搜索首项
- **GIVEN** 多个文件可以补全为同一模块名
- **WHEN** 从调用文件按前缀请求模块补全
- **THEN** 同名项 SHALL 只展示一次，目标文件与排除自身后精确查找的首项一致，保留具名 `@meta` 模块的优先级
- **AND** 补全文档 SHALL 展示所选文件的相对路径及包含实际目录前缀的匹配模板
- **AND** 切换调用目录或调整搜索模板顺序后 SHALL 按当前调用位置重新选择同名项

#### Scenario: Custom 别名段驱动模块名编辑器功能
- **WHEN** 字符串实参对应的形参类型或泛型约束绑定到当前已发布快照中声明了相应编辑器段的别名
- **THEN** 内置库回调 SHALL 按模块搜索顺序返回全部匹配文件的开头位置，并提供带搜索模板的路径悬浮和按前缀补全；`Lua.Module<T>` 首返回值查询仍只取首个匹配
- **AND** 模块查询 SHALL 使用调用文件的路径规则并排除调用文件自身
- **AND** 相同别名声明 SHALL 适用于不同函数；同名但未注册的别名和已被替换的快照 SHALL NOT 触发旧回调
- **AND** 分派 SHALL 位于 feature 层，不向回调传递 Scope、AST 或 VM；标准库的三个编辑器入口 SHALL 在随服务端发布的 meta 中声明

#### Scenario: Custom 别名的值段和编辑器段各自按需执行
- **WHEN** 别名声明使用独占一行、位于 Lua 字符串和注释以外的 `@value`、`@definition`、`@hover` 或 `@completion` 段标记
- **THEN** 每段 SHALL 显式命名，解析和绑定 SHALL NOT 执行任何段；无标记的非空块体 SHALL 视为隐式值段
- **AND** 别名头有静态类型时 SHALL NOT 同时包含显式或隐式值段；普通求值和收窄 SHALL 使用静态类型或仅执行动态值段
- **AND** 普通工作区 SHALL 默认允许用户声明的值段和编辑器段按需执行，无须 `@meta` 或显式启用；编辑器查询 SHALL 仅执行绑定声明在当前快照中的对应段，不按函数名或别名名注册
- **AND** 调用 SHALL 注入局部上下文 `c`，不继承宿主全局环境或暴露内部对象；本期不要求 CPU 或内存预算
- **AND** 定义段 SHALL 一次返回有序目标列表，悬浮段 SHALL 返回标题和说明，补全段 SHALL 一次返回有序候选列表；缺段、无结果或执行失败 SHALL 沿用正常回退，不提交部分结果或放宽执行授权
- **AND** 编辑器段的有效结果 SHALL 与其他 provider 的结果合并，而不是替换内置结果；定义与补全 SHALL 保留 Custom 结果的相对顺序

#### Scenario: 带 Custom 类型的局部变量定义跳转
- **WHEN** 在局部变量读点查询定义，且该变量的显式类型绑定到具有 `@definition` 回调的别名
- **THEN** 定义结果 SHALL 包含变量声明和绑定的别名声明
- **AND** 当可达值均为同一个确定字符串时，SHALL 以该字符串作为 `c.text` 追加 Custom 目标；值未知或不唯一时 SHALL NOT 执行回调

#### Scenario: 表构造式具体字段优先于动态键
- **WHEN** 表构造式包含具体字段 `foo` 和动态键，读取该表的 `foo`
- **THEN** VM SHALL 优先读取具体字段，不合并动态键的值；构造后的动态写入规则不变

#### Scenario: 注解记录动态键读取
- **WHEN** 动态键读取 `{ x: 'x', y?: false }` 或其别名
- **THEN** VM SHALL 合并可能命中的字段值，保留可选字段的 `nil`，不因可能缺键额外添加 `nil`
- **AND** 联合键 SHALL 分别读取各成员并合并结果；具体键未命中时 SHALL 贡献 `nil`

#### Scenario: 注解记录交集
- **WHEN** 对两个注解记录或其别名求交集
- **THEN** VM SHALL 合并两侧的不同名字段，同名字段的值 SHALL 按类型交集求值；不相容的字段类型为 `never`
- **AND** 可选字段 SHALL 将 `nil` 纳入交集，仅两侧都可选时结果字段仍为可选；联合 SHALL 逐成员分配，无法完成的递归 SHALL 保持未完成
- **AND** 本阶段 SHALL NOT 要求处理类、数组等其他形状的交集

#### Scenario: 固定元组与注解记录的交集
- **WHEN** 对固定元组 `[number, string]` 与记录 `{ n: integer }` 求交集，不论两侧顺序
- **THEN** VM SHALL 保留两个数字槽和具名字段，分别读取为 `number`、`string` 和 `integer`
- **AND** 动态键 SHALL 合并可能命中的槽和字段；组合结果 SHALL 可沿用既有元组及记录泛型反推
- **AND** 组合结果可继续与记录求交；涉及组合结果的交集若两侧元组槽不同 SHALL 保持未完成

#### Scenario: 泛型签名通过类型索引组合返回类型
- **WHEN** 泛型函数声明返回类型 `T & MT['__index']`，并以 `{ own = true }` 和 `{ __index = { inherited = 8 } }` 作为实参调用
- **THEN** VM SHALL 按实参绑定 `T`、`MT`，并使调用结果同时可读取 `own` 和 `inherited`，其值分别为 `true` 和 `8`
- **AND** VM SHALL 通用地求值类型索引，不按函数名特判，也 SHALL NOT 将返回类型写回第一个实参或其别名

#### Scenario: 泛型签名支持调用前建立的自引用元表
- **WHEN** `metatable` 初始为空，随后执行 `metatable.__index = metatable` 和 `metatable.inherited = 8`，再以 `T & MT['__index']` 签名调用泛型函数
- **THEN** VM SHALL 保留传入元表在调用前写入的自引用字段，并使调用结果的 `inherited` 字段可读为 `8`
- **AND** VM SHALL NOT 将返回类型写回原对象或其别名

#### Scenario: 普通表字面量按已知数组范围反推
- **WHEN** 直接将 `{42, [4] = false, tag = 'x'}` 或 `{42, 21}` 传给 `T[]` 形参
- **THEN** VM SHALL 分别将 `T` 推断为 `42 | false | nil` 或 `42 | 21`，对应的实例化形参为 `(42 | false | nil)[]` 或 `(42 | 21)[]`
- **AND** VM SHALL 忽略非正整数键，仅因 `1` 到最大已知正整数键之间的空洞额外加入 `nil`，不因可能越界而加入 `nil`
- **AND** 没有已知正整数元素时 SHALL NOT 提供候选；本批不追踪构造后的字段写入

#### Scenario: 固定元组按位置反推并代入泛型
- **WHEN** `[T1, T2]` 形参接收注解元组 `[number, string]` 或注解数组 `string[]`
- **THEN** VM SHALL 分别绑定 `(T1 = number, T2 = string)` 或 `(T1 = string, T2 = string)`，并按位置将绑定代入签名中的固定元组
- **AND** 显式 `nil` 槽 SHALL 提供 `nil` 候选，缺槽 SHALL NOT 提供候选；变长元组不属于本批
- **AND** 每个候选 SHALL 沿用现有泛型约束与合并规则，例如 `[T, T]` 接收 `[42, 21]` 时推断为 `42 | 21`

#### Scenario: 从固定元组反推数组元素
- **WHEN** `T[]` 形参接收固定元组 `[number, string]` 或其别名
- **THEN** VM SHALL 按槽位顺序合成一个 `number | string` 候选，沿用现有泛型约束和候选合并规则
- **AND** VM SHALL 保留显式 `nil` 和 `false` 槽值；空元组 SHALL NOT 提供候选，不因可能越界而补 `nil`
- **AND** VM SHALL NOT 改变元组或数组的下标读取规则

#### Scenario: 固定回调按形参和返回槽的位置反推
- **WHEN** `fun(x: A): B` 形参接收 `fun(x: number): string`
- **THEN** VM SHALL 仅从签名按位置绑定 `A = number`、`B = string`，不读取函数体
- **AND** 缺槽 SHALL NOT 提供候选，无其他候选或声明约束时 SHALL 回退到 `any`；显式 `nil` SHALL 作为候选

#### Scenario: 嵌套回调反推重载返回中的索引字段
- **WHEN** 重载的记录形参含返回 `V` 的回调，返回值为 `T & { [any]: V }`，且实参回调返回一个函数
- **THEN** VM SHALL 从回调签名推断 `V` 为该函数签名，实例化返回值时同时保留 `T` 的具名字段和索引字段
- **AND** 确定匹配的记录形参 SHALL 优先于对应的裸泛型形参；记录字段确定不兼容时 SHALL NOT 匹配该重载
- **AND** 字段为 `any` 或不同参数的宽窄关系互相竞争时 SHALL 保留可能的候选；悬浮 SHALL 复用调用筛选

#### Scenario: 重复泛型在回调输入侧取交集、输出侧取联合
- **WHEN** `fun(x: T, y: T)` 接收 `fun(x: number, y: string)` 或 `fun(x: number, y: integer)`
- **THEN** VM SHALL 分别推断 `T = never` 或 `T = integer`；已知交集为空 SHALL NOT 按缺候选回退到 `any`
- **AND** `fun(): (T, T)` 接收 `fun(): (number, string)` 时，VM SHALL 推断 `T = number | string`

#### Scenario: 单索引签名从注解表、数组和固定元组反推
- **WHEN** `{ [K]: V }` 形参分别接收 `{ [number]: string }`、`{ x = 1, y = false }`、`string[]` 和 `[string, boolean]`
- **THEN** VM SHALL 分别从注解表提取 `(K = number, V = string)`，从直接表字面量提取键和值联合，从数组推断 `(K = integer, V = string)`，从元组推断 `(K = 1 | 2, V = string | boolean)`，并将绑定代入签名中的索引键和值
- **AND** 固定元组 SHALL 按槽序合成键和值各自的候选，保留显式 `nil` 和 `false` 槽值，不因可能越界补 `nil`；空元组 SHALL NOT 提供候选

#### Scenario: 固定索引值从表字面量反推键
- **WHEN** `{ [T]: 2 }` 接收 `{ x = 1, y = 2 }`
- **THEN** VM SHALL 根据值 `2` 匹配字段并推断 `T = "y"`

#### Scenario: 多索引签名按已知键和值匹配表字面量
- **WHEN** `{ [A]: 1, [B]: 2 }` 接收 `{ x = 2, y = 1 }`，或 `{ [1]: A, [2]: B }` 接收 `{ [1] = 'x', [2] = 'y' }`
- **THEN** VM SHALL 分别推断 `[A, B] = ["y", "x"]` 和 `[A, B] = ["x", "y"]`
- **AND** 同一签名中的两侧泛型字段 SHALL 从排除固定键和值后的剩余集合推断；无固定键和值时 SHALL 使用全部键和值
- **AND** 仅直接传入的表构造式参与匹配，VM SHALL NOT 推断构造后字段写入

#### Scenario: 具名记录字段参与泛型反推
- **WHEN** `{ x: T1, y: T2 }` 形参接收 `{ x = 42, y = 'ready' }` 或注解为 `{ x: number, y: string }` 的记录
- **THEN** VM SHALL 分别推断 `[42, "ready"]` 和 `[number, string]`
- **AND** 实例化后的记录 SHALL 保留字段名和值，字段读取 SHALL 返回对应值
- **AND** 读取可选字段 SHALL 将 `nil` 纳入结果
- **AND** 缺失的实参字段 SHALL NOT 提供泛型候选；本批不要求推断泛型类字段或混合索引签名的记录

#### Scenario: 元组从索引声明反推
- **WHEN** `[T1, T2]` 形参接收 `{ [1]: number, [number]: string }` 的实参
- **THEN** VM SHALL 优先匹配对应的字面量索引，否则匹配宽索引，推断得到 `[number, string]`
- **AND** 缺少匹配的槽位 SHALL NOT 提供泛型候选，显式 `nil` SHALL 保留为候选

#### Scenario: 数组从单索引声明反推
- **WHEN** `T[]` 形参接收 `{ [integer]: string }` 或 `{ [number]: string }` 的实参
- **THEN** VM SHALL 从索引值推断 `T = string`
- **AND** 显式 `nil` SHALL 保留为候选；多索引表不在本批范围内

#### Scenario: 泛型类索引字段参与反推
- **WHEN** `Map<K, V>` 声明单个索引字段 `[K] V`，`Map<A, B>` 形参接收 `{ [number]: string }`
- **THEN** VM SHALL 沿类字段分别推断 `A = number`、`B = string`
- **AND** 类类型实参 SHALL 保留声明身份和槽位顺序，显式 `nil` SHALL 保留为候选

#### Scenario: 数值幂折叠保留浮点类型
- **WHEN** VM 折叠内建数值幂运算 `^`
- **THEN** 结果 SHALL 是浮点数，即使操作数和结果的数值恰好都是整数；例如 `1 ^ 2` 折叠为 `1.0`，`-1 ^ 2` 折叠为 `-1.0`

### Requirement: 注解说明与相邻声明的边界

解析器 SHALL 在注解的有效子节点后追加尾注。VM SHALL 区分类名声明和紧邻的变量绑定。

#### Scenario: 尾注保留类型列表

- **WHEN** 类型、泛型、变参、别名、父类或转换列表之后有普通文本说明
- **THEN** 列表中的节点 SHALL 保留，尾注 SHALL 位于最后一项之后
- **AND** 顶层类型与后续的单个方括号标识符之间有空白，且右方括号后紧跟赋值说明时，解析器 SHALL 把说明作为尾注。只有方括号而没有赋值说明时仍按类型索引处理

#### Scenario: 独立类声明

- **WHEN** 类注解组与下一条赋值之间有空行
- **THEN** 类名和字段 SHALL 可供引用，下一条赋值 SHALL NOT 自动绑定该类

### Requirement: 共享环境声明与运行时读点分离

诊断 SHALL 复用 VM 确认的共享环境声明。值查询 SHALL 保留读点对应的写入顺序。

#### Scenario: 环境别名声明类和开放表

- **WHEN** 通过共享环境的别名向固定键写入一个有明确类注解的值，另一个文件又扩展其嵌套字段
- **THEN** 裸名引用 SHALL 识别该声明并保留类类型，别名重绑为私有表后的写入 SHALL NOT 创建全局名
- **AND** 经已确认的环境别名读取字段时，VM SHALL 识别其他文件可见的裸名直接赋值。只写入该裸名的子成员不构成直接赋值。检查字段是否声明时允许同文件的晚写，查询当前值时 SHALL NOT 通过类成员索引提前取用未来赋值
- **AND** 从全局表成员写入推断的普通表 SHALL 允许继续增加字段。显式记录、封闭类和禁止额外写入的索引签名仍按各自约束检查

#### Scenario: 延后导出的类

- **WHEN** 闭包读取同文件末尾唯一无条件导出的全局类，其他文件只给该名称写入成员
- **THEN** 闭包 SHALL 保留可证明的类成员，顶层提前读取和不存在的成员仍按各自读点检查
- **AND** 全局冒号方法的隐式接收者 SHALL 使用绑定的类或声明位置的接收者。重绑或局部遮蔽后的读取不得沿用原值

### Requirement: 诊断依据读点可证明的值

VM SHALL 区分尚未证明的值、显式删除和已确认的空值。

#### Scenario: 空表和预留键

- **WHEN** 表构造器为固定键显式预留空值，或赋值右侧使用同一接收者同一字段作为逻辑或的左操作数
- **THEN** 该读点 SHALL NOT 报未定义字段。拼错字段和后来显式删除的字段仍 SHALL 参与检查
- **AND** 对空表动态索引时，若另一方法对同一对象有可能匹配的写入，VM SHALL NOT 仅凭构造器认定结果必为空
- **AND** 同一普通表在其他独立函数里有同键写入时，不得仅凭初始空表认定字段缺失。外层函数晚写与回调提前传出仍按已有执行顺序检查

#### Scenario: 闭包判空后读取外层稍后写入的字段
- **WHEN** 闭包对普通表的字段作真假或空值判断，外层函数在闭包定义之后对同一对象的同名字段有非空写入
- **THEN** 判空处和非空事实仍有效的分支内 SHALL NOT 仅因写入在后而报告未定义字段
- **AND** 该写入 SHALL NOT 提前成为读点的值。未保护的读取、拼写错误、不同对象、显式删除及调用后已失效的保护仍按原有顺序检查

#### Scenario: 顺序和分支

- **WHEN** 局部变量先作替换式转换再判空，或先判空再作替换式转换
- **THEN** 单一路径的读点 SHALL 按源码顺序应用转换与判空
- **AND** 可空字段在唯一前驱上刚写入明确非空的首个结果后，紧随的同一绑定同一字段读点 SHALL 可排除空值。调用、重绑及条件合流不得沿用该证明
- **AND** 以单个调用终止的守卫分支 SHALL 只在签名可证明不返回时沿用另一分支的调用结果比较

#### Scenario: 延迟回调与可替换的处理器

- **WHEN** 稳定局部表中的函数字面量捕获稍后赋值的局部，且表只在赋值后被使用
- **THEN** 函数体 SHALL 可使用已初始化的值。表提前传出或调用时仍 SHALL 保留未初始化路径
- **AND** 其他函数可以改写同一个局部表的处理函数时，不可达诊断 SHALL NOT 仅凭默认函数不返回而标灰后续语句
