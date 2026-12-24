# snapshot-local-nil-narrowing Specification

## Purpose

让快照 VM 对同一函数或主块内的局部变量读取应用明确的判空事实，同时保持原声明类型不变，为后续控制流分析提供一个独立可验收的起点。

## Requirements

### Requirement: 闭包读取重赋值的未注解形参

未注解形参在每次调用时有独立的入口值。闭包读取该形参时，VM SHALL 只在能证明所有首次调用或逃逸路径都经过重赋值时排除入口值。需要保留入口值时，VM SHALL 使用形参的入口类型，不能将其视为空局部声明。

#### Scenario: 默认值已覆盖入口
- **WHEN** 外层函数将形参无条件替换为整数，之后可能再次写入另一个整数，最后创建读取该形参的回调
- **THEN** 回调内的读值 SHALL 只包含可达的整数来源，不得凭空加入 `nil`

#### Scenario: 入口值或后续清空仍可到达
- **WHEN** 形参入口为字符串，整数赋值可被绕过，或者回调可在赋值前传出
- **THEN** VM SHALL 保留字符串和整数两种来源
- **AND** 若回调传出后又可能清空形参，回调读值 SHALL 保留该次写入的 `nil`

### Requirement: 真分支内只排除同一局部绑定的 nil 成员

在同一函数或主块内，`if value ~= nil then` 的真分支中，若已知局部绑定 `value` 的类型是包含 `nil` 的联合，且该读取前的判空事实仍成立，VM SHALL 只对该读取排除 `nil`。其他成员 SHALL 保留，声明类型 SHALL NOT 被改写。无法证明事实时 SHALL 保留原有读取行为。

#### Scenario: 分支内外使用同一个声明
- **WHEN** `value` 的原类型为 `string | nil`，分别查询条件之前、`if value ~= nil then` 的真分支内、`else` 内以及 `if` 之后对 `value` 的读取
- **THEN** 真分支内 SHALL 得到 `string`，其他三个读取 SHALL 仍得到 `string | nil`

#### Scenario: 排除 nil 不等于按真假收窄
- **WHEN** 原类型为 `boolean | nil` 的局部变量通过同一判空条件
- **THEN** 真分支的读取 SHALL 保留 `boolean`

#### Scenario: 同名局部和内层函数不继承事实
- **WHEN** 真分支内读取另一个同名局部绑定，或在内层函数中读取外层被判空的变量
- **THEN** 这些读取 SHALL 继续使用它们原有的类型

### Requirement: 局部写入使先前的判空事实失效

若同一绑定的写入可能发生在该判空检查与读取之间，VM SHALL NOT 使用先前的事实。对可直接从语法证明非 `nil` 的普通局部赋值，VM SHALL 为该路径建立新的非空事实，不改写声明类型；右侧是否为 `nil` 无法确定时，写入 SHALL NOT 建立非空事实。`false` SHALL 视为非 `nil`，但不视为真值。

#### Scenario: 写入前后各读一次
- **WHEN** 类型为 `string | nil` 的局部变量在真分支内先被读取，再被重新赋值，随后再次读取
- **THEN** 第一次读取 SHALL 得到 `string`，第二次 SHALL 保留 `string | nil`

#### Scenario: 内层分支可能写入
- **WHEN** 真分支内的嵌套条件分支可能给同一绑定赋值，之后在外层真分支内读取
- **THEN** 后续读取 SHALL NOT 继续沿用外层判空事实

#### Scenario: 将判空后的局部变量赋给另一绑定
- **WHEN** 已声明类型的局部变量或形参直接接收另一局部绑定的值，赋值处的全部到达路径都证明来源非空，且来源没有闭包写入
- **THEN** 该写入 SHALL 建立非空事实，只从目标的声明类型中排除 `nil`。不得将来源的字面值或具体类型替换到目标上
- **AND** 自赋值、可能绕过的赋值、仍可为空的来源 SHALL NOT 据此建立无条件非空事实

#### Scenario: 闭包内补齐捕获变量
- **WHEN** 闭包先检查外层局部变量，在缺值路径上赋予确定非空的结果，合流后直接使用该变量
- **THEN** 当前读点 SHALL 排除初始的 `nil`，包括由具有固定返回类型的函数补值的情形
- **AND** 可能返回空值的补值、只保证首个结果非空的调用的后续返回槽 SHALL NOT 据此排除 `nil`

#### Scenario: 闭包内直接赋值后读取显式可空的捕获变量
- **WHEN** 闭包把已确认非空的调用结果赋给显式可空的外层变量，随后直接读取该变量
- **THEN** 读点的悬浮与诊断 SHALL 排除 `nil`，即使另一个闭包可以清空该变量
- **AND** 结果可能为空或随后调用了可清空该变量的函数时 SHALL NOT 以本次赋值排除 `nil`

#### Scenario: 普通调用后保留捕获变量的非空性
- **GIVEN** 当前路径已通过判空、提前返回、终止调用或确定非空的赋值排除了捕获变量的 `nil`，另一个闭包可清空该变量
- **WHEN** 随后经过普通调用，包括同一表达式中较早的调用和循环的迭代器构造调用，调用处没有可见的相关写入
- **THEN** VM SHALL 保留已有的非空性。仅有另一个闭包可以清空该变量，SHALL NOT 导致读点重新包含 `nil`
- **AND** 此规则 SHALL NOT 排除未初始化路径，亦不得据此保留真假、字面值、具体子类或字段。已知为表的捕获变量无法完整列举动态字段时，悬浮 SHALL 仍显示表类型

#### Scenario: 调用可见的写入使捕获变量重新可空
- **WHEN** 当前路径直接重赋值、调用可静态定位的局部函数，或将闭包直接作为回调实参传入，且对应写入可能清空捕获变量
- **THEN** VM SHALL 从写入或调用开始撤销该变量先前的非空证明。其他变量和同一表达式中更早的读取 SHALL 不受影响
- **AND** 验证工厂补值时可按需核实其首个返回值。首个结果非空 SHALL NOT 为后续返回槽提供证明。可空或无法确认的来源 SHALL NOT 据此排除 `nil`

### Requirement: 局部判空事实在可到达分支出口合流

同一函数或主块内，VM SHALL 在 `x ~= nil` 的真路径和 `x == nil` 的假路径识别同一局部绑定的非空事实。`if` 后的读取 SHALL 只采用所有可到达出口共有且仍有效的非空事实；缺少 `else` 时 SHALL 计入全部条件不成立的路径。明确由同一函数或主块的 `return` 终止的路径 SHALL NOT 参与合流。无法证明时 SHALL 保留原有读取行为。

#### Scenario: 判空后提前返回
- **WHEN** `x` 为 `string | nil`，且 `if x == nil then return end` 后读取 `x`
- **THEN** 该读取 SHALL 得到 `string`，声明仍为 `string | nil`

#### Scenario: 判空分支未终止
- **WHEN** `x` 为 `string | nil`，且 `if x == nil then end` 后读取 `x`
- **THEN** 该读取 SHALL 仍得到 `string | nil`

#### Scenario: 判空路径赋非空默认值
- **WHEN** 可空形参在 `nil` 路径被赋予表字面量，另一条路径已经排除 `nil`
- **THEN** 合流读点 SHALL 排除 `nil`，形参声明 SHALL 保持可空；若右侧仍可能为 `nil`，合流读点 SHALL 保留 `nil`

#### Scenario: 判空路径用短路表达式生成默认值
- **WHEN** 可空整数形参只在为空时重赋值，赋值表达式按条件返回一个整数，以另一个整数作为 `or` 的右侧兜底
- **THEN** 合流后的读取 SHALL 排除 `nil`。当 `or` 或已启用的 `??` 最终以确定非空的字面量兜底时，`false` 也 SHALL 视为非空
- **AND** 兜底仍可为空、可能跳过补值或随后重新赋入可空值时 SHALL 保留 `nil`。使用同一绑定的当前值为自身补默认值时 SHALL 继续检查默认值与声明是否相容

#### Scenario: 仅终止路径写入
- **WHEN** 已判空的 `x` 在一个分支中被写入且该分支随后明确返回，其他可到达路径没有写入
- **THEN** 后续读点 SHALL 保留非空事实；若写入路径没有返回，则 SHALL 不沿用该事实

#### Scenario: 内层函数返回
- **WHEN** 判空分支中的 `return` 只属于内层函数且外层分支仍可继续
- **THEN** VM SHALL NOT 把该外层分支排除在合流之外

### Requirement: 局部判空事实沿循环和跳转的可达路径传递

VM SHALL 将 `while`、`repeat`、数值 `for` 和泛型 `for` 的正常路径、回边与出口分开处理，且只使用全部可达前驱共有的非空事实。`break` SHALL 到达最近一层循环的出口；能解析的 `goto` SHALL 到达同一函数或主块中可见的对应标签，不到达下一条语句。无法解析目标时 SHALL 保守回退。不可达语句 SHALL 仍参与词法绑定，不参与事实合流。

#### Scenario: 循环正常退出与 break
- **WHEN** 类型为 `string | nil` 的 `x` 经过 `while x == nil do ... end`
- **THEN** 正常退出 SHALL 携带非空事实；若存在可达的 `break` 出口且该路径未证明非空，循环之后 SHALL 保留原类型

#### Scenario: 回边可能写入
- **WHEN** 循环入口前已证明 `x` 非空，但循环回边前可能给 `x` 赋值，且回到循环体时没有重新判空
- **THEN** 循环体内的读取 SHALL NOT 沿用第一次进入循环时的非空事实

#### Scenario: 循环写入的右侧依赖当前读点
- **WHEN** 闭包中的捕获变量或表字段在循环内被赋值，求取写入结果是否非空时又依赖同一读点
- **THEN** VM SHALL 终止该循环依赖，不用尚未完成的收窄证明自身非空。其余路径仍可使用独立成立的非空事实
- **AND** 参数诊断 SHALL 能完成该文件和后续文件的检查

#### Scenario: 跳转绕过守卫
- **WHEN** `goto` 令一条路径绕过判空到达标签
- **THEN** 标签之后 SHALL NOT 仅凭顺序路径上的判空收窄；若所有到达标签的路径都保有该事实，则 SHALL 保留它

### Requirement: 固定字段读点应用非空事实

VM SHALL 按接收者和固定字面量键识别一级字段判空事实。接收者可以是同一局部绑定或隐式默认环境中的同一全局名。仅当全部可达前驱都保有该事实时，VM SHALL 从对应字段读取排除 `nil`。VM SHALL NOT 改写字段声明、由字段推断接收者类型，或把事实传播给别名。普通调用返回后，VM SHALL 保留当前路径上已经证明的非空性。接收者重绑、可能命中该字段的写入及已知的对应调用写入效果 SHALL 使事实失效。

#### Scenario: 等价的字段写法
- **WHEN** 类型为 `string | nil` 的 `box.uri` 经过 `if box.uri == nil then return end`
- **THEN** 后续的 `box['uri']` SHALL 得到 `string`

#### Scenario: 全局表的一级固定字段
- **GIVEN** 隐式默认环境中的 `Drag.item` 已通过判空或非空赋值
- **WHEN** 后续读取 `Drag['item']`，接收者与该键均未被改写
- **THEN** 该读取 SHALL 排除 `nil`。其他全局表的同名字段、同一表的其他字段及遮蔽全局名的局部表 SHALL NOT 继承这个结论
- **AND** 直接替换 `Drag`、通过 `_ENV.Drag` 替换、重绑环境或可见的局部函数替换全局表后，读取 SHALL NOT 沿用替换前的结论

#### Scenario: 分别声明为可空的两个字段
- **GIVEN** 同一接收者的两个字段分别声明为可空，在已知写入中总是成对赋值和清空
- **WHEN** 当前路径只判定了其中一个字段非空
- **THEN** VM SHALL NOT 仅凭成对写入就从另一个字段的类型中排除 `nil`。直接传入的内联回调也只继承已有的非空事实

#### Scenario: 可空字段在缺值时补齐
- **GIVEN** 同一接收者的普通存储字段可空，包括通过别名声明的可空类型
- **WHEN** 到达读取的每条路径均已判定字段非空，或已向该字段写入确定非空的值，之后未发生使结论失效的操作
- **THEN** 合流后的读取 SHALL 排除 `nil`。一条路径写入的子类 SHALL NOT 覆盖另一条路径上原有实例的类型
- **AND** 若存在绕过补值的路径、补值本身可能为空，或字段区分读写契约，检查器 SHALL NOT 仅凭补值排除 `nil`

#### Scenario: 字段补入表构造器
- **WHEN** 一级字段已赋为表构造器，之后只有普通调用，没有已知清空或重绑
- **THEN** VM SHALL 在正常执行到的读取排除 `nil`，即使尚不能求出每个成员的值。此证明不改变字段声明，也不能据此断言某个成员具有特定类型

#### Scenario: 循环体可能不执行
- **WHEN** 函数入口的循环只在循环体内初始化可空字段，执行可跳过整个循环
- **THEN** 循环后的读取 SHALL 保留首次进入时可能存在的 `nil`

#### Scenario: 字段补值经过循环和合流
- **WHEN** 每条入口路径都已判空或写入非空值，循环体仅有普通调用、未改写该字段的迭代及对子表的写入
- **THEN** VM SHALL 在循环体内及正常退出后保留字段的非空性，包括嵌套循环。可达回边上的清空、接收者重绑或已知迭代器写入 SHALL 使事实失效
- **AND** 写入固定字段指向的子表的动态键 SHALL NOT 当成直接覆盖父字段。字段明确指回父表自身时，动态写入仍可能覆盖父字段。已经赋为表构造器的字段，不会被只在同一下标原值为假时执行的补值覆盖。检查与写入的接收者或键不一致时 SHALL NOT 采用这条补值规则

#### Scenario: 单实参重载调用检查固定字段
- **GIVEN** 调用签名能按返回字面量区分参数类型，唯一实参是同一局部接收者的固定字段
- **WHEN** 调用返回值与字面量比较，当前分支能确定参数范围
- **THEN** VM SHALL 在该分支内收窄对应字段，点号和等价的固定下标共享结果。其他字段、接收者的声明类型和分支外的无条件读取 SHALL NOT 因此改变
- **AND** 实参先用 `and` 检查同一接收者再取字段时，只有匹配的签名排除 `false` 和 `nil` 两种短路结果，才 SHALL 依据本次比较同时确认接收者为真并收窄字段。比较本身不能排除短路时 SHALL 保留未检查的可能

#### Scenario: 普通调用后连续读取字段
- **WHEN** 普通的固定字段已在当前路径上判为非空或已补入确定非空的值，随后调用函数或方法
- **THEN** 调用后的读取 SHALL 继续排除 `nil`，包括同一表达式中较晚的读取、将接收者作为参数的调用和可选调用的正常后继
- **AND** 仅凭这条规则 SHALL NOT 跨调用保留真假、字面值、具体子类、数组长度或类型守卫推断出的类型

#### Scenario: 直接检查字段的调用结果跨过普通调用
- **GIVEN** 单实参调用直接检查固定字段，比较结果能从签名推出实参不含 `nil`
- **WHEN** 后续只有普通调用，且字段仍未被改写
- **THEN** VM SHALL 仅延续非空性。原类型为 `table | string | nil` 且检查时确定为 `table` 的字段，在调用后恢复为 `table | string`。仅能确认结果为空或不能排除空值时 SHALL NOT 延续该收窄

#### Scenario: 签名写入候选与实际效果
- **WHEN** 建图时只根据实参形态找到了可能影响字段的写入签名
- **THEN** VM SHALL 按调用处的实际绑定核实该效果，不能只因参数形态相同就撤销非空性。同一表达式仅考虑该读取之前的调用

#### Scenario: 私有方法独立检查显式可空字段
- **GIVEN** 类显式声明了可空字段，调用者在调用私有方法前已判空或补齐同一实例的字段
- **WHEN** 私有方法读取该字段，即使只找到一个直接调用点
- **THEN** VM SHALL 按字段声明和方法体内的流事实检查该读取，SHALL NOT 仅凭调用者的判空或赋值排除 `nil`

#### Scenario: 内联回调中的固定字段判空
- **GIVEN** 匿名函数直接作为实参传入。调用前的每条可达路径都已检查该一级固定字段非空或向普通存储字段写入了确定非空的值
- **WHEN** 对应形参未声明 `(deferred)`，执行到回调内读取时没有已知的接收者重绑或可能覆盖该字段的写入
- **THEN** 回调内该字段 SHALL 允许沿用外层非空性。该规则 SHALL NOT 把具体类型、真假或字面值保留到回调中，亦不得直接传给已保存的闭包或回调返回的另一层闭包
- **AND** 若该形参声明了 `(deferred)`，回调内 SHALL NOT 依赖外层的字段判空或赋值。回调内部重新判空仍生效

#### Scenario: 判空后发生潜在修改
- **WHEN** 判空后到读取前，局部接收者被重绑、可能指向同一表的别名写入同一个键、发生可能覆盖该字段的动态键写入，或通过签名写入及稳定局部函数的直接写入可能改变该字段
- **THEN** 字段读取 SHALL 保留未收窄的类型。单独写入另一个已知键 SHALL NOT 使该事实失效
- **AND** 可选调用仅在实际执行的分支上应用写入效果。接收者可能被闭包重绑时 SHALL NOT 跨调用沿用先前的字段判空结果

### Requirement: 判空诊断覆盖一层固定字段和下标

`type-need-check-nil` SHALL 保留对直接局部读取的检查，并覆盖以局部绑定（含隐式 `self`）为起点的一层固定字段或固定字面量下标。将该值用作普通访问的接收者或直接调用的目标时，检查器 SHALL 使用该位置经流分析后的类型。只有求值完成且值为 `nil` 或联合明确包含 `nil` 时才报告。仅有 `any`、未完成的求值或受可选链保护的访问 SHALL NOT 据此报告。

#### Scenario: 同一可空字段直接访问与先存入局部
- **GIVEN** 局部对象的可选字段 item 在当前读点仍可能为空
- **WHEN** 直接读取 item 的成员，或把 item 存入局部后读取其成员
- **THEN** 两种写法 SHALL 都在未经保护的可空接收者上报告。仅取出 item 或检查其是否为空 SHALL NOT 报告
- **AND** 字段已在分支、提前返回或短路右侧收窄时 SHALL NOT 报告。使收窄失效的写入或调用之后，按新的读点类型判断

#### Scenario: 按可收窄的接收者范围检查
- **WHEN** 局部表的固定字符串键或数组的固定数字下标读到可空值，再直接访问该值的成员
- **THEN** 检查器 SHALL 与一层点号字段使用相同规则
- **AND** 对多层字段路径、动态下标及函数调用结果本身暂不扩大检查。较长表达式中符合条件的局部或一层接收者仍 SHALL 独立检查

#### Scenario: 只有本函数内可达的语句需要判空
- **GIVEN** 控制流已证明一条语句无法执行
- **WHEN** 检查语句里的可空接收者或直接调用的可空函数
- **THEN** 检查器 SHALL NOT 报告 `type-need-check-nil`，即使关闭了 `unreachable-code`
- **AND** 跳转标签恢复的可达路径 SHALL 继续检查
- **AND** 嵌套函数 SHALL 按自己的控制流检查，不继承外层语句的不可达状态

### Requirement: 从字面量重载反推调用中的接收者和实参

单实参普通函数或无显式参数的冒号方法在条件中直接使用时，VM SHALL 将接收者视为第一个实参，依据显式重载的单个字面量返回值收窄稳定局部绑定或一级固定字段。直接判断真假要求每个返回值都是布尔字面量。与字面量作相等或不等比较时 SHALL 按实际比较结果选择候选。VM SHALL NOT 按函数名称判断语义。

#### Scenario: 正向类型判断与输入注解冲突
- **GIVEN** 根据当前绑定的签名和命中的返回标签，可以确定该分支中实参的运行时类型
- **WHEN** 显式注解限定的输入与该类型确定没有交集
- **THEN** 在成立分支中，VM SHALL 将该读点收窄为 `never`。仅因缺少注解或无法确定相容性 SHALL NOT 推出 `never`
- **AND** 原类型已有更具体的相容成员时，VM SHALL 保留这些成员

#### Scenario: 局部副本保留唯一来源的显式约束
- **GIVEN** 未注解的局部变量从明确声明类型的字段取值，当前读点可沿唯一赋值和局部副本回到该声明
- **WHEN** 类型守卫确定该分支与声明类型没有交集，包括相反分支提前返回的情况
- **THEN** VM SHALL 将该读点收窄为 `never`。原字段为 `any` 时 SHALL 按守卫匹配的类型收窄
- **AND** 重新赋值后 SHALL 以当前可达来源为准。多来源合流或仅有推断值时 SHALL NOT 沿用旧声明判定分支不可能成立

#### Scenario: 真分支保证子类
- **GIVEN** 两条重载分别允许 Hero 返回真、Unit 返回假，Hero 继承 Unit
- **WHEN** 对 Unit 实例调用无参方法并判断结果，或将实例显式传作唯一实参
- **THEN** 成立分支 SHALL 将接收者收窄为 Hero，失败分支 SHALL 保留 Unit。更具体的 Hero 子类 SHALL 保留原有身份
- **AND** 在成立分支内，悬浮、成员补全和可空方法诊断 SHALL 使用收窄后的实例类型。撤回重载、重绑接收者或覆盖该字段后 SHALL NOT 沿用旧结论

#### Scenario: 数字子类型覆盖

- **WHEN** 单实参重载分别以整数和浮点数为形参，返回不同字面量
- **THEN** 在判断重载能否覆盖输入时，两者合起来 SHALL 覆盖 `number`。具体分支仍 SHALL 只与返回目标字面量的形参求交
- **AND** 只声明其中一种数值形参时，VM SHALL NOT 将其视作覆盖所有数字

#### Scenario: 不完整或不确定的关系
- **WHEN** 全部重载不能覆盖输入类型，或存在宽泛返回、未知候选或超出分析预算
- **THEN** 读点 SHALL 保留原类型。仅列举若干已知子类不能证明已覆盖开放基类
- **AND** VM SHALL NOT 从不匹配的重载或动态标签猜测实参类型

#### Scenario: 保存单参数调用的标签后再与字面量比较
- **GIVEN** 同一函数中，局部变量直接用普通函数的调用结果初始化，唯一实参是局部变量或形参，双方均未重绑、被闭包改写或被显式转换类型
- **WHEN** 将该结果与非空字面量作相等或不等比较，字面量可位于任一侧
- **THEN** VM SHALL 保留结果变量自身的收窄，同时用原调用的字面量重载和当前分支的有效限制收窄实参
- **AND** 进入后续分支或提前返回后 SHALL 保留仍有效的排除条件，多个可选标签合流时 SHALL NOT 把它们当作必须同时成立的条件
- **AND** 任一变量被重新赋值、将标签再次转存或缺少可用的重载时 SHALL NOT 通过该标签反推实参

### Requirement: 从布尔索引映射反推对象类型

普通函数的第一个实参或方法接收者由泛型绑定，其后没有实参或只有一个固定字符串标签或类名时，VM SHALL 根据签名实例化布尔索引映射。VM SHALL 支持直接返回映射索引及经一层泛型别名转发的索引，不依赖函数名或工具类型名。反推 SHALL 复用稳定局部及固定字段的失效规则。

#### Scenario: 仅通过被检验对象绑定泛型

- **GIVEN** 签名只接受一个必填的泛型对象或仅接受泛型方法接收者，返回布尔索引映射。真值键是一个类或完全由类组成的联合
- **WHEN** 以 Knight、Pet 和 nil 的联合作为输入，目标为 Hero 和 Pet 的联合，Knight 继承 Hero
- **THEN** 真分支 SHALL 保留 Knight 和 Pet，假分支 SHALL 只保留 nil。取反和与布尔字面量比较 SHALL 遵守相同规则
- **AND** 参数不满足泛型约束、数目不符、真值键混有普通基础类型或比较值非布尔时，VM SHALL NOT 依据该映射收窄
- **AND** 若被检验类型包含可解析的联合别名，注解索引 SHALL 按展开后的键求值，保留映射允许的布尔返回值

#### Scenario: 类名和标签共用分支语义
- **GIVEN** Knight 继承 Hero，Hero 和 Pet 都继承 Unit。标签映射或反引号泛型将第二个实参解析为 Hero
- **WHEN** 以 Knight 和 Pet 的联合作为输入，真假键分别声明目标类和从输入排除目标类后的差集
- **THEN** 真分支 SHALL 保留 Knight，假分支 SHALL 保留 Pet。取反或与布尔字面量比较时 SHALL 按对应的判断结果选择分支
- **AND** 若输入是开放的 Unit，真分支 SHALL 得到 Hero，假分支 SHALL 保留 Unit

#### Scenario: 单向保证和无效选择
- **WHEN** 签名明确声明目标类可返回真，整个基类都可返回假
- **THEN** 假分支 SHALL NOT 排除目标类
- **AND** 标签非直接字符串字面量、目标类未知、映射未覆盖输入、别名被撤回或超出预算时 SHALL 保留原类型

### Requirement: 稳定局部调用的签名可以终止路径

对普通调用语句，若 VM 能沿未重绑的局部初始化链确认唯一目标且其签名声明 `---@return never`，该调用 SHALL NOT 有顺序后继。目标未知、局部链可能重绑或调用可以被跳过时 SHALL 保留后继。该规则 SHALL NOT 修改签名的返回值类型。

#### Scenario: 稳定的局部别名
- **WHEN** `local f = fail` 中的 `fail` 签名明确声明 `---@return never`，两者均未重绑，且 `if x == nil then f() end` 后读取 `x`
- **THEN** 判空分支 SHALL NOT 到达后续读点，原类型为 `string | nil` 的 `x` SHALL 收窄为 `string`

#### Scenario: 可重绑或可跳过的调用
- **WHEN** `f` 可能被重绑到能正常返回的函数，或守卫中的调用是可选调用
- **THEN** 后续读点 SHALL NOT 据此排除判空分支

### Requirement: 稳定局部调用正常返回可以证明直接实参为真

普通调用语句的唯一稳定局部目标带有无目标类型的 `---@narrow 参数名` 时，VM SHALL 将对应位置的直接局部实参或一级固定字段标记为真，事实仅从正常返回后继开始生效。延迟解析的名称调用 SHALL 在读点核实所有可用签名对该位置均声明真值断言。已知且有可保留成员的联合 SHALL 排除 `false` 和 `nil`，`boolean` 的真值子集 SHALL 为 `true`。VM SHALL NOT 改写声明或据此判断整条路径不可达。显式类型断言及不能证明目标稳定的调用 SHALL NOT 建立该事实。

#### Scenario: 调用用原类型读取实参
- **WHEN** `x` 为 `string | false | nil`，作为带真值断言的固定形参直接传入稳定局部函数
- **THEN** 调用处实参 SHALL 保留原类型，正常返回后的读取 SHALL 为 `string`

#### Scenario: 真值断言接收类型守卫

- **WHEN** 被断言的条件将单实参调用或无参方法的返回值与非空字面量比较，或直接使用布尔字面量重载的结果
- **THEN** 正常返回后，VM SHALL 按条件成立时的重载规则收窄稳定局部或一级固定字段。断言内读取仍 SHALL 保留原类型
- **AND** 被调签名未断言该实参、重载不能覆盖输入、断言可绕过、绑定被重赋或字段被改写时，VM SHALL NOT 沿用该收窄

#### Scenario: 真值断言接收显式的非空比较
- **WHEN** 真值断言对应的实参为稳定局部与 `nil` 的不等比较，任一侧均可写 `nil`
- **THEN** 正常返回后该局部 SHALL 只排除 `nil`，保留 `false`。未声明真值断言的函数 SHALL NOT 产生该事实，重赋值后原事实失效

#### Scenario: 真值断言检查一级固定字段
- **WHEN** 断言的实参是一级固定字段或字面量下标
- **THEN** 点号和等价下标 SHALL 共享断言后的真值条件。显式与 `nil` 比较不等时 SHALL 只排除 `nil`，保留 `false`
- **AND** 绕过断言、接收者重绑、断言本身或后继调用可能清空该字段时 SHALL NOT 依赖原断言。动态下标和多层路径 SHALL NOT 建立此断言
- **AND** 普通调用后 SHALL 只延续非空性。局部函数向动态键写入确定非空的值或向数组末尾追加元素时，SHALL NOT 据此撤销局部接收者上具名字段的非空性。数组追加仍可能影响数字键

#### Scenario: 真值与非空合流
- **WHEN** 一条路径断言 `x` 为真，另一条可达路径只证明 `x` 非空
- **THEN** 合流后的读取 SHALL 保留 `false`；后续重新写入 `x` SHALL 撤销合流得到的事实

### Requirement: 稳定局部调用正常返回可以收窄直接实参的类型

普通调用语句的唯一稳定局部目标带有显式命名类型的 `---@narrow 参数名 类型` 时，VM SHALL 只对对应固定位置的直接局部实参建立正常返回后的类型约束。VM SHALL 在读点按约束与现有类型的可证交集收窄，不改声明或路径可达性。合流只使用所有可达前驱共有的显式约束；该绑定可能被写入时 SHALL 撤销先前约束。

#### Scenario: 相容和开放类型
- **WHEN** 将 `string | nil` 或 `any` 的直接局部实参传给声明 `---@narrow 参数名 string` 的稳定局部目标
- **THEN** 调用处实参 SHALL 保留原类型；调用正常返回后 SHALL 读到 `string`

#### Scenario: 类型不相交
- **WHEN** 原类型为 `number` 的实参经过 `---@narrow 参数名 string` 断言
- **THEN** 后续读点 SHALL 保留 `number`，该调用 SHALL NOT 据此失去顺序后继

#### Scenario: 路径绕过断言或后续写入
- **WHEN** 存在可达前驱没有建立相同类型约束，或在断言后可能写入同一局部绑定
- **THEN** VM SHALL NOT 在后续读点使用该约束

### Requirement: 条件分支按真假收窄局部绑定和固定字段

直接以局部绑定或固定字段作为条件时，VM SHALL 在真值路径排除 `false` 和 `nil`，在假值路径只保留这两个可能值；`not` SHALL 交换路径。VM SHALL 只收窄仍有相容值的读点，不改写声明。条件后的事实 SHALL 按可达前驱合流，并沿用局部绑定与固定字段原有的写入失效规则。

#### Scenario: 开放类型的两侧和合流
- **WHEN** `x` 的原类型为 `any`，查询 `if x then ... else ... end` 两侧及两侧均可达的合流读点
- **THEN** 真侧 SHALL 为 `truly`，假侧 SHALL 为 `falsy`（`false | nil`），合流后 SHALL 为 `any`

#### Scenario: 固定字段的假值守卫
- **WHEN** `box.uri` 的原类型为 `string | nil`，且 `if not box.uri then return end` 后读取 `box['uri']`
- **THEN** 在没有可能修改该字段的操作时，字段读值 SHALL 为 `string`

### Requirement: 唯一写入点的真值条件可以反推稳定局部变量

一个初始为空的局部变量只有一次条件赋值时，VM SHALL 在该变量为真的读路径上恢复其写入所必需且仍有效的局部真值条件。

#### Scenario: 在条件内赋值，在条件外判断结果
- **GIVEN** 同一函数内局部变量 `ts` 初始为 `nil`，唯一一次后续赋值只会在稳定的局部变量或形参 `mt` 为真时执行
- **WHEN** 之后直接判断 `ts`，或判断其为假后提前返回
- **THEN** 在可证明 `ts` 为真的路径上读取 `mt` 时，VM SHALL 排除 `nil` 和 `false`
- **AND** 仅凭 `ts` 为假 SHALL NOT 推断 `mt` 为假，无条件合流后 SHALL NOT 沿用该关联

#### Scenario: 关联缺少稳定来源
- **WHEN** 有额外写入、任一变量可能被闭包改写、相关绑定被显式重设类型，或循环可能让上轮写入对应本轮的新绑定
- **THEN** VM SHALL NOT 根据这次关联收窄读点

### Requirement: 局部条件变量保留初始化时的判空事实

VM SHALL 在同一函数中根据局部条件变量的真假，恢复其初始化表达式能证明的局部读点事实。支持与 `nil` 的相等、不等比较、括号、取反，以及 `and` 与 `or` 中结果确定的操作数。VM SHALL NOT 为此重新执行初始化表达式中的调用或推测字段仍未变化。

#### Scenario: 组合条件取反
- **GIVEN** 局部标记由其他条件与可空变量的判空比较通过 `or` 初始化
- **WHEN** 进入标记为假的分支，或标记为真时已经返回
- **THEN** VM SHALL 在剩余路径上排除该变量的 `nil`，保留可能的 `false`
- **AND** 对称地，`and` 为真时两侧都成立。仅知 `or` 为真或 `and` 为假时 SHALL NOT 假定两侧都成立或都不成立

#### Scenario: 按判断发生的位置校验写入
- **WHEN** 从标记声明到判断之间可能重写标记或相应局部变量，包括循环回边带来的重写
- **THEN** VM SHALL NOT 从旧条件恢复该变量的事实
- **AND** 判断后重写标记 SHALL NOT 撤销已成立的局部事实，重写被检查的变量时 SHALL 按新值分析

### Requirement: 同一次调用的多个返回值按条件关联收窄

多个稳定的局部绑定来自同一次调用时，VM SHALL 根据其中一个返回值的真假条件，或它与字符串、数字、布尔值、`nil` 字面量的 `==`、`~=` 比较，筛选原始返回值组合。字面量位于比较的任一侧时 SHALL 得到相同结果。读取其他返回值时，VM SHALL 只排除与当前分支条件确定不相容的组合，保留读点已有的有效收窄。重载、元组联合展开和[函数体推断](../luacats-function-signatures/spec.md#requirement-无返回注解的函数保留可达返回值组合)产生的候选 SHALL 遵守相同规则。不同调用的返回值 SHALL NOT 相互收窄。

#### Scenario: 跨文件终止调用排除整组返回值

- **GIVEN** 同一次调用产生 `[string, integer] | [nil]`，两个值分别绑定到稳定局部变量
- **WHEN** 首个值为假时仅调用跨文件声明的 `never` 函数或其稳定局部别名
- **THEN** 守卫后读取第二个值 SHALL 得到 `integer`，将条件反转后 SHALL 得到 `nil`
- **AND** 若调用目标未知、存在可正常返回的候选或原有绑定已被改写，VM SHALL NOT 据此排除返回组合
- **AND** 修改被调用函数的返回声明后，读点 SHALL 按新签名重新判断

#### Scenario: 分支筛选元组联合的返回值
- **GIVEN** 同一次调用将 `(true, integer)` 或 `(false, string)` 赋给 `ok` 和 `value`
- **WHEN** 以 `ok` 为条件，读取两侧及两个分支均可达的合流点上的 `value`
- **THEN** 真分支 SHALL 得到 `integer`，假分支 SHALL 得到 `string`，合流后 SHALL 得到 `integer | string`

#### Scenario: 用字符串状态码筛选结果
- **GIVEN** 同一次调用将 `('ok', integer)` 或 `('error', string)` 赋给 `status` 和 `value`
- **WHEN** 以 `status == 'ok'` 为条件
- **THEN** 真分支的 `value` SHALL 为 `integer`，假分支 SHALL 为 `string`
- **AND** 改用 `'ok' ~= status` 后两侧的类型 SHALL 对调

#### Scenario: 判断后一个返回值收窄前一个返回值
- **GIVEN** 同一次调用将 `(string, 0)` 或 `(nil, 1)` 赋给 `data` 和 `code`
- **WHEN** 在 `code ~= 0` 的分支提前返回
- **THEN** 后续读点的 `data` SHALL 为 `string`

#### Scenario: 精确区分两个假值
- **GIVEN** 同一次调用将 `(false, integer)` 或 `(nil, string)` 赋给 `flag` 和 `value`
- **WHEN** 分别检查 `flag == false`、`flag == nil` 和 `not flag` 成立时的 `value`
- **THEN** 三个读点 SHALL 依次得到 `integer`、`string` 和 `integer | string`

#### Scenario: 状态码不能排除候选时保留已有的判空结果
- **GIVEN** 同一次调用可能返回 `('ok', integer)` 或 `(string, string | nil)`，分别由 `status` 和 `value` 接收
- **WHEN** 先排除 `value == nil` 的路径，再在 `status == 'ok'` 成立时读取 `value`
- **THEN** 两组候选都可能返回 `'ok'`，该读点 SHALL 保留 `integer | string`

#### Scenario: 重载的一个候选缺少第二个返回值
- **GIVEN** 同一次调用的两个重载分别返回 `true` 和 `(false, string)`，局部变量 `ok` 和 `err` 接收结果
- **WHEN** 以 `ok` 为条件分别读取 `err`
- **THEN** 真分支 SHALL 得到 `nil`，假分支 SHALL 得到 `string`

#### Scenario: 相关变量不再保留同一次调用的原值
- **GIVEN** 局部变量 `ok` 和 `value` 接收同一次调用的返回值
- **WHEN** 任一相关变量被重新赋值、可能由闭包改写或被显式类型转换注解覆盖
- **THEN** VM SHALL NOT 再用这两个变量之间的原有关联收窄读点

### Requirement: 函数体内按形参组合关联收窄

当函数签名提供多组形参组合时，VM SHALL 在函数体内保留各组形参之间的对应关系。判断任一稳定形参时，VM SHALL 按[多返回值的关联收窄规则](#requirement-同一次调用的多个返回值按条件关联收窄)筛选组合，用仍可能成立的组合收窄其他稳定形参的读点。真假判断、字面量比较、分支合流和写入失效 SHALL 遵守相同规则。VM SHALL NOT 仅凭各形参分别声明的联合类型推定它们之间存在关联。

#### Scenario: 判断事件名收窄事件数据
- **GIVEN** 函数通过[元组联合展开](../luacats-function-signatures/spec.md#scenario-形参列表展开固定元组的联合)声明两组形参 `('login', integer)` 和 `('chat', string)`，按位置绑定到 `event` 和 `data`
- **WHEN** 函数体判断 `event` 是否等于 `'login'`
- **THEN** 真分支的 `data` SHALL 为 `integer`，假分支 SHALL 为 `string`，两个分支都可达的合流点 SHALL 为 `integer | string`

#### Scenario: 判断后一个形参收窄前一个形参
- **GIVEN** 签名声明两组形参 `(integer, true)` 和 `(string, false)`，按位置绑定到 `value` 和 `ok`
- **WHEN** 函数体在 `ok` 为假时提前返回
- **THEN** 后续读点的 `value` SHALL 为 `integer`

#### Scenario: 相关形参不再保留入口值
- **GIVEN** 形参 `event` 和 `data` 来自同一组候选
- **WHEN** 任一形参被重新赋值、可能由闭包改写或被 `@cast` 覆盖
- **THEN** VM SHALL NOT 再用这两个形参之间的入口关联收窄读点

### Requirement: 短路表达式按实际执行路径传播事实并返回操作数

`and` SHALL 只在左侧为真时执行右侧，`or` SHALL 只在左侧为假时执行右侧。条件位置 SHALL 分别合流到真假出口，值位置 SHALL 合流到表达式之后。右侧读点 SHALL 使用仍有效的局部和固定字段事实；被跳过的调用 SHALL NOT 清除字段事实。结果 SHALL 为选中操作数的单个值，两侧均可能返回时 SHALL 合并可作为短路结果的左值成员和右侧首值，确定跳过右侧时 SHALL NOT 求取右侧。

#### Scenario: 右侧读点与值位置合流
- **WHEN** `value` 的类型为 `string | nil`，求值 `value and use(value)` 后再读取 `value`
- **THEN** 右侧实参 SHALL 为 `string`，表达式之后的读取 SHALL 仍为 `string | nil`

#### Scenario: 只合流可到达的条件路径
- **WHEN** `value` 的类型为 `string | nil`，且 `value or guard` 为假
- **THEN** 假侧对 `value` 的读取 SHALL 为 `nil`，真侧 SHALL NOT 仅凭整个条件为真排除 `nil`

#### Scenario: 选中操作数而非布尔结果
- **WHEN** 求值 `false and missing()`，或 `value or false` 且 `value` 的类型为 `string | nil`
- **THEN** 前者 SHALL 得到 `false` 且不求取 `missing()`，后者 SHALL 得到 `string | false`

### Requirement: 数组的非空事实按控制流生效

`T[]` 在元素类型不含 `nil` 时 SHALL 表示从 1 开始的连续数组，允许长度为零。`T?[]` SHALL 允许元素为空及数组含洞。`T[]?` SHALL 表示数组本身可空。VM SHALL 区分数组本身不为 `nil` 与数组长度大于零。

#### Scenario: 分支、循环与提前退出
- **GIVEN** 接收者为稳定的局部数组或稳定的固定字段路径
- **WHEN** 进入长度大于零的分支或循环体，或在长度等于零的路径提前退出
- **THEN** 仍受该判断保证的读点 SHALL 具有数组非空事实
- **AND** 合流时只要存在不能证明非空的可达前驱，就 SHALL NOT 延续该事实

#### Scenario: 取走唯一元素与循环回边
- **GIVEN** 只知道队列长度大于零
- **WHEN** 移除队首后未经重新判断就再次移除队首
- **THEN** 第一次调用 SHALL 使用移除前的非空事实，第二次 SHALL NOT 沿用该事实
- **AND** 下一轮循环条件重新确认非空后 SHALL 再次建立该事实

#### Scenario: 长度判断后调用其他对象的方法
- **WHEN** 已确认数组非空，取出首项前又执行了一次普通调用，包括其他对象的方法调用
- **THEN** VM SHALL NOT 仅因调用没有显式接收该数组而保留调用前的长度判断。调用后重新检查长度可以再次确认非空

#### Scenario: 长度检查与取值之间发生变化
- **WHEN** 数组被重绑、经别名修改或经过可能改变队列的调用或协程让出，且无法证明原判断仍有效
- **THEN** VM SHALL NOT 沿用之前的非空事实
