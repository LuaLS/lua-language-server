# class-fields Specification

## Purpose

规定类与普通表的相容规则，以及类字段的读写类型、继承和只读初始化。明确从绑定值推导的字段何时可读，以及赋值检查应当要求哪些显式声明的字段，避免把实现细节误当成构造实例的必填项。

## Requirements

### Requirement: 类与普通表按目标类型检查相容性

普通表类型和 `shape` 类作为目标时，检查 SHALL 按目标要求的字段判断相容性。`Lua.type.strictClassCheck` SHALL 默认为 `false`。赋值、传参和嵌套字段的相容性诊断 SHALL 默认允许已有普通表、记录和 `shape` 实例按字段匹配以表为实例的普通类。开启该设置后，这些位置 SHALL 要求已知结构的来源具有目标类或其子类的身份。两种模式均 SHALL 保留构造宽限。普通类之间 SHALL 始终检查继承关系。此设置 SHALL NOT 改变严格子类型关系、类型差集、`Is`、流收窄或重载选择。返回值检查 SHALL 允许普通表或 `shape` 类在返回槽的最外层按字段满足以表为实例的类。符合继承关系的来源仍 SHALL 满足泛型实参和显式读写属性的方向约束。

#### Scenario: 宽泛的 table 可以用于要求类实例的位置
- **GIVEN** 来源只有 `table` 类型，没有已知结构或类身份，包括显式声明和从开放类型经类型判断得到的表
- **WHEN** 赋值或传参给以表为实例的类
- **THEN** 相容性检查 SHALL 接受该值，严格子类型检查 SHALL NOT 据此认定来源属于目标类
- **AND** 数组、元组、字典、记录、有具体类身份的值及非表基础类型派生类 SHALL 保留原有检查

#### Scenario: 宽泛的 userdata 可以用于要求原生类实例的位置
- **GIVEN** 来源只有 `userdata` 类型，包括从开放类型经类型判断得到的值
- **WHEN** 将其赋给或传给直接或间接继承 `userdata` 的类
- **THEN** 普通相容性检查 SHALL 接受该值，严格子类型检查 SHALL NOT 据此认定来源属于目标类
- **AND** 来源已有具体类身份时 SHALL 继续检查类之间的相容性。此规则 SHALL NOT 放行 `lightuserdata`、普通表或其他基础类型，也不得把宽泛 `userdata` 赋给以表为实例的类

#### Scenario: 字段相同的两个普通类
- **GIVEN** `Player` 和 `Item` 都只声明整数字段 `id`，两者均未标记 `shape`，也没有继承关系
- **WHEN** 将 `Item` 实例传给要求 `Player` 的形参
- **THEN** 参数检查 SHALL 报告类型不匹配，交换来源和目标后也 SHALL 报告类型不匹配
- **AND** `Player` 自身及满足读写约束的派生类实例 SHALL 通过该参数检查

#### Scenario: 严格模式下由目标类的 shape 属性开放字段匹配
- **GIVEN** 普通类 `Player` 和 `shape` 类 `HasId` 均只要求整数字段 `id`，两者没有继承关系
- **WHEN** 开启 `Lua.type.strictClassCheck` 并分别以这两个类为目标检查已有值的赋值
- **THEN** `Player` 实例 SHALL 可以赋给 `HasId`，仅具有 `HasId` 类型的值 SHALL NOT 赋给 `Player`

#### Scenario: 已有普通表和 shape 类按相同规则参与比较
- **GIVEN** 已有普通表、普通类 `Player` 和 `shape` 类 `HasId` 都只有整数字段 `id`
- **WHEN** 目标要求 `Player` 实例
- **THEN** 传入或赋入已有普通表或 `HasId` 实例默认 SHALL 通过检查，开启严格模式后 SHALL 报告类型不匹配。将二者作为声明为 `Player` 的返回值时 SHALL 在两种模式下通过字段检查
- **AND** 目标为 `HasId` 或要求同一字段的普通表类型时，三种来源 SHALL 均通过检查。已有值缺少必填字段或字段类型不相容时 SHALL 不通过

#### Scenario: 传参时只使用当前可达的字段写入
- **GIVEN** 同一函数内的新局部表先写入 `id`，再写入 `path`，最后把 `path` 从字符串改为布尔值
- **WHEN** 每次写入后都传给要求整数字段 `id` 和字符串字段 `path` 的普通类参数
- **THEN** 默认模式 SHALL 只接受第二次传参。严格模式 SHALL 拒绝三次传参
- **AND** 若参数改为要求相同字段的 `shape`，两种模式 SHALL 都只接受第二次传参

#### Scenario: 两个分支补齐不同的实参字段
- **GIVEN** 同一函数内未重绑的局部表先初始化公共字段，再在互斥分支内分别写入不同的必填字段
- **WHEN** 每个分支将整张表直接传给要求本分支字段的函数，或在实参上查看悬浮
- **THEN** 参数检查与悬浮 SHALL 使用该实参读点可达的写入，已在本路径写入的字段必然存在，另一分支的写入不可见
- **AND** 写入前的调用仍缺少该字段。合流后仅部分路径写入的字段 SHALL 保持可选，不能作为必填字段通过检查

#### Scenario: 工厂返回值仅在当前槽位按结构检查
- **GIVEN** 函数声明返回 `Player`，该类要求整数字段 `id`
- **WHEN** 函数返回局部普通表、带元表的表、`shape` 实例或仅知类型为 `table` 的值
- **THEN** 检查 SHALL 保留可确定的字段约束，SHALL NOT 仅因缺少类身份而报错。不能确定字段时不据此报错
- **AND** 无关的非 `shape` 类、错误的字段类型、联合中不相容的分支及非表的基础类型派生类 SHALL 继续检查
- **AND** 工厂宽限 SHALL NOT 改写来源变量或影响重载选择、赋值与传参。已有嵌套字段 SHALL 遵循 `Lua.type.strictClassCheck`

#### Scenario: 固定数字键参与类的字段检查
- **GIVEN** 目标类声明 `[1] number`、`[2] integer` 和可选的 `[3]? boolean`
- **WHEN** 比较表构造式、已有表或元组与该类的字段
- **THEN** 检查 SHALL 按数字键核对已提供的值，区分数字键和同文字符串键。返回值缺少必填下标或已知的下标类型不相容时 SHALL 报告类型不匹配
- **AND** 省略可选项 SHALL 通过检查。固定数字键与具名字段、继承和泛型实参 SHALL 一同参与比较。直接构造式中的类型错误 SHALL 定位到实际出错的值
- **AND** 在局部变量上分步初始化类时 SHALL 保留构造期间的暂缺字段规则

### Requirement: 记录字段按别名展开后的类型比较

比较记录字段、类的公开结构和访问器写入类型时，检查器 SHALL 对来源和目标中的别名采用与内联类型一致的相容规则。检查 SHALL 保留可选性、联合成员、泛型实参和读写方向。

#### Scenario: 嵌套记录的额外键
- **GIVEN** 记录的 options 字段引用别名，该别名只允许可选的整数 timeout 并用 `never` 禁止其他键
- **WHEN** 直接构造内层表或传入已有表
- **THEN** 额外键和错误的 timeout 值 SHALL 与内联声明时一样报告，合法值和省略的可选字段 SHALL 通过

#### Scenario: 递归字段之后还有其他字段
- **WHEN** 两种记录沿字段递归引用自己
- **THEN** 同一次比较中再次遇到相同的来源和目标时 SHALL 结束该递归分支，仍检查其他字段。泛型实参不同的分支 SHALL 分开比较
- **AND** 只有别名相互引用且无法展开出实际类型时，比较 SHALL 保持未确定

### Requirement: 公开结构按来源的公开成员检查

普通记录或 `shape` 类作为目标时，VM SHALL 按目标要求的成员逐个核对来源。来源类的公开方法和字段无论来自显式声明还是推断，都可满足相应要求。目标类自身推断出的成员 SHALL NOT 变成额外的必填条件。

#### Scenario: 实例通过公开方法满足结构要求

- **GIVEN** 目标要求名为 RequestRemove 的函数，来源类通过冒号方法定义了同名公开方法
- **WHEN** 该实例被传入、赋值或返回
- **THEN** 签名相容时 SHALL 通过，无需重复声明字段。缺少必填成员或签名不相容时 SHALL 报告类型不匹配
- **AND** 目标的可选字段实际存在于来源时，VM SHALL 检查其类型，不能因为字段来自推断就忽略类型冲突

#### Scenario: 非公开成员不能提供公开结构所需的访问能力

- **WHEN** 公开结构要求某个成员，而来源在所需的访问方向上只提供私有、受保护或包内访问
- **THEN** VM SHALL NOT 用该成员满足公开要求。调用位置本身能访问该成员也不能将权限转交给结构的使用方

### Requirement: 普通表字段的可选与可空写法等价

普通表的具名字段在字段名后标记可选，或在字段类型中显式包含 nil，SHALL 具有相同的读写和类型相容规则。赋值、传参、返回值和缺失字段检查 SHALL 一致处理这两种写法。

#### Scenario: 省略字段与显式赋空

- **GIVEN** 三个记录分别将同一个字段声明为 `x?: integer`、`x: integer?` 和 `x: integer | nil`，其他字段相同
- **WHEN** 构造记录或传入已有表，其他必填字段均已提供
- **THEN** 三种声明 SHALL 都接受省略 x、显式赋 nil 或提供整数。提供字符串时均 SHALL 报告类型不匹配
- **AND** 没有额外收窄依据时，按声明读取 x 的结果 SHALL 都是 `integer | nil`。仅写成 `x: integer` 的字段仍须提供整数

### Requirement: 基础类型沿继承链传递

类的继承链没有指定基础类型时，VM SHALL 默认使用 `table`，无论类声明是否绑定表构造式。显式继承 `table` 的类及其子类 SHALL 适用相同的表构造、传参、赋值和返回规则。

类直接或间接继承基础类型时，VM SHALL 在类型相容检查、运算的操作数判定和类型收窄中识别继承得到的基础类型，同时保留派生类的类型身份。共享基础类型 SHALL NOT 使无相互继承关系的两个非 `shape` 类自动相容。普通别名 SHALL 继续按展开后的类型检查。

#### Scenario: 排除表类后继续判断其他类型
- **GIVEN** 输入是纯声明的普通类、数字和字符串的联合
- **WHEN** 表分支和字符串分支依次提前返回
- **THEN** 第一分支 SHALL 保留具体类，第二分支 SHALL 只保留字符串，剩余路径 SHALL 只保留数字
- **AND** 表类的调用签名 SHALL NOT 使它在运行时类型判断中属于 `function`

#### Scenario: 原生对象与表类混用
- **GIVEN** 一个类显式继承 `userdata`，其子类与普通表类组成联合
- **WHEN** 按 `table` 或 `userdata` 判断运行时类型
- **THEN** 两条路径 SHALL 分别保留对应的具体类和成员，普通表 SHALL NOT 直接初始化原生对象实例
- **AND** 在元数据文件中直接绑定类声明的空表可用于声明方法，SHALL NOT 视为实例构造。实例赋值和后续重新赋值仍须检查

#### Scenario: 多层继承整数类型
- **GIVEN** `EntityId` 继承 `integer`，`PlayerId` 继承 `EntityId`
- **WHEN** 将 `PlayerId` 值分别传给要求 `EntityId`、`integer`、`number` 或 `table` 的形参
- **THEN** 前三种传参 SHALL 通过，要求 `table` 的传参 SHALL 报告类型不匹配
- **AND** 需要整数操作数的运算 SHALL 接受 `PlayerId` 值

#### Scenario: 整数字面量直接构造整数派生类
- **GIVEN** `PlayerId` 经 `EntityId` 继承 `integer`
- **WHEN** 赋值、传参、返回值或表构造式中的字段需要 `PlayerId`
- **THEN** 直接写出的整数字面量 SHALL 通过检查，包括十六进制整数、括号和一元负号。重载筛选 SHALL 接受对应的整数派生类形参
- **AND** 浮点字面量、普通整数变量和其他同级派生类的值 SHALL NOT 获得此宽限。即使能推断出普通变量的具体整数值，也 SHALL 按已有值检查

#### Scenario: 字符串字面量构造字符串派生类
- **GIVEN** `ResourceKey` 直接或间接继承 `string`
- **WHEN** 赋值、传参、表字段、返回值或重载筛选需要 `ResourceKey`
- **THEN** 直接写出的字符串字面量和直接用字符串字面量初始化的普通字符串 `<const>` 局部常量 SHALL 通过检查，包括空字符串、长字符串和带括号的字面量
- **AND** 可达的 `or` 右侧 SHALL 沿用该规则，左侧可能返回的真值仍须匹配目标。左侧恒真时 SHALL NOT 借用右侧的构造能力
- **AND** 普通变量、拼接结果、经其他变量初始化的常量和同级派生类的值 SHALL NOT 因能确定具体字符串而通过。整数与字符串的构造规则 SHALL NOT 混用

#### Scenario: 整数派生类接受短路表达式中的整数兜底
- **GIVEN** 赋值、传参、表字段或返回值需要整数派生类 `PlayerId`
- **WHEN** `or` 右侧可达，且是整数字面量或可按整数字面量使用的显式局部常量
- **THEN** 右侧 SHALL 保留构造能力。左侧可能返回的真值 SHALL 仍按已有值检查，`PlayerId?` 可以通过，普通整数或同级的 `ItemId` 不能通过
- **AND** 右侧为普通整数变量、浮点数或运算结果时 SHALL NOT 获得此宽限。左侧恒真时也 SHALL NOT 借用右侧的构造能力

#### Scenario: 短路表达式保留左侧唯一的派生类
- **GIVEN** `or` 的两条路径均可达，排除假值并展开别名后，左侧只剩一个整数或字符串派生类
- **WHEN** 右侧是可直接构造该类的字面量或显式局部常量
- **THEN** 整个表达式 SHALL 保留左侧的派生类类型。存入普通局部变量后，悬浮和传参 SHALL 使用该类型，不再单列兜底的字面量
- **AND** 多个候选类、基础类型不匹配、普通变量和运算结果 SHALL 沿用原来的合并规则。左侧恒假时 SHALL 使用右侧本身的类型
- **AND** 启用的 `||` SHALL 与 `or` 一致。空值合并运算符 `??` SHALL NOT 应用此规则

#### Scenario: 显式局部常量保留整数字面量的构造能力
- **GIVEN** 带 `<const>` 的局部变量在声明时直接由整数字面量初始化，未声明其他类型或显式声明为 `integer`
- **WHEN** 在赋值、传参、表字段或返回值中读取该常量
- **THEN** 构造检查和重载筛选 SHALL 按对应的整数字面量处理，包括闭包读取和前置属性覆盖的多个局部变量
- **AND** 初值来自其他变量或计算表达式时 SHALL NOT 获得此宽限，显式声明的同级派生类也 SHALL 保留自己的类型身份

#### Scenario: 基础类型与同级派生类不能代替目标类
- **GIVEN** `PlayerId` 和 `ItemId` 都继承同一个派生自 `integer` 的普通类 `EntityId`
- **WHEN** 将已有的普通整数或 `ItemId` 值传给要求 `PlayerId` 的形参
- **THEN** 两次检查 SHALL 均报告类型不匹配，反向将 `PlayerId` 传给要求 `ItemId` 的形参也 SHALL 报告类型不匹配

#### Scenario: 按基础类型收窄后保留派生类身份
- **GIVEN** `PlayerId` 间接继承 `integer`，变量类型为 `PlayerId | string`
- **WHEN** 分支条件将变量收窄到数字类型
- **THEN** 分支内的变量类型 SHALL 为 `PlayerId`，SHALL NOT 扩大为 `integer` 或 `number`

### Requirement: 泛型参数的相容方向由类型系统处理

泛型类的相容性检查 SHALL 由类型系统处理参数的相容方向。LuaCats SHALL NOT 为此提供 `in`、`out` 等泛型参数修饰符。首轮 SHALL 尝试将类型实参代入成员声明，按字段读写和函数签名的相容规则比较。若实现复杂度或计算开销过高，MAY 对相应参数放弃方向检查。

#### Scenario: 使用已有泛型声明检查相容性
- **GIVEN** 用户按现有语法声明泛型类及其成员
- **WHEN** 检查该类不同实例化结果之间的赋值、传参或返回值
- **THEN** 检查 SHALL 使用现有声明，诊断 SHALL NOT 要求用户标明类型参数的相容方向

#### Scenario: 读取器按可读出的值判断相容性
- **GIVEN** `Dog` 继承 `Animal`，`Reader<T>` 仅提供类型为 `T` 的读取属性
- **WHEN** 首轮按代入类型实参后的成员检查传参
- **THEN** `Reader<Dog>` SHALL 可以传给要求 `Reader<Animal>` 的形参，反向传参 SHALL 报告类型不匹配

#### Scenario: 写入器按能接受的值判断相容性
- **GIVEN** `Dog` 继承 `Animal`，`Writer<T>` 仅提供接受 `T` 的写入属性
- **WHEN** 首轮按代入类型实参后的成员检查传参
- **THEN** `Writer<Animal>` SHALL 可以传给要求 `Writer<Dog>` 的形参，反向传参 SHALL 报告类型不匹配

#### Scenario: 因成本放弃某项方向检查
- **GIVEN** 某个泛型参数的方向判断因实现复杂度或计算开销过高而暂缓
- **WHEN** 两个实例仅在该参数的传递方向上存在分歧
- **THEN** 检查 SHALL 允许双向传递，SHALL NOT 因此放宽类身份判断、互不相容的类型标记或直接字段读写的检查

### Requirement: 泛型实参参与非 shape 类的身份判断

目标为非 `shape` 泛型类时，类型相容检查 SHALL 考虑该类的类型实参，SHALL NOT 因对应的类型参数未用于字段而忽略它。沿继承关系比较时，检查 SHALL 使用来源在目标父类上绑定的类型实参。目标为 `shape` 类时，检查 SHALL 按代入类型实参后的字段要求进行。

#### Scenario: 仅通过类型实参区分句柄
- **GIVEN** 非 `shape` 类 `Handle<Kind>` 只声明整数字段 `id`
- **WHEN** 形参要求 `Handle<'player'>`，实参类型为 `Handle<'item'>`
- **THEN** 检查 SHALL 报告 `param-type-mismatch`，反向传参也 SHALL 报告类型不匹配
- **AND** 传入 `Handle<'player'>` 实例时 SHALL 通过检查

#### Scenario: 泛型类内二元运算符的同类简写
- **GIVEN** 泛型类 `Box<T>` 的类内加法运算符只写了另一个操作数的类型 `Box`，返回类型为 `T`
- **WHEN** 左右两个实例的类型均为 `Box<string>`
- **THEN** VM SHALL 以左侧实例绑定的类型实参补全同类操作数，结果为 `string`
- **AND** `Box<string>` 和 `Box<integer>` SHALL NOT 因简写而相容
- **AND** 显式写出的类型实参或可用的类默认实参 SHALL 优先于简写

#### Scenario: 子类固定父类的类型实参
- **GIVEN** `PlayerHandle` 继承非 `shape` 类 `Handle<'player'>`，父类的字段均未引用类型参数
- **WHEN** 分别将 `PlayerHandle` 实例赋给 `Handle<'player'>` 和 `Handle<'item'>` 类型的变量
- **THEN** 前者 SHALL 通过检查，后者 SHALL 报告类型不匹配

#### Scenario: shape 类只比较代入后的字段
- **GIVEN** `Handle<Kind>` 声明为 `shape` 类，唯一字段 `id` 的类型为 `integer`
- **WHEN** 将 `Handle<'item'>` 实例传给要求 `Handle<'player'>` 的形参
- **THEN** 检查 SHALL 通过
- **AND** 若将 `id` 的类型改为 `Kind`，检查 SHALL 因字段类型不相容而报告类型不匹配

### Requirement: 类工厂的原型与实例分别查询成员

调用绑定到带 `@declareclass` 的签名并能确定声明的类名时，旧形参名写法的首个返回值 SHALL 代表该类的原型。类型参数写法仅在首个返回槽显式声明为该类型参数时 SHALL 赋予原型身份。其他返回槽 SHALL 沿用签名。成员查询 SHALL 区分同一类的原型与实例。没有工厂标记的普通 `@class` 绑定 SHALL 保持现有行为。

#### Scenario: 工厂求值期间查询同名类
- **GIVEN** 一个文件直接声明类，另一文件通过类工厂补充方法
- **WHEN** 工厂的被调用表达式仍在求值，嵌套查询又需要这份声明
- **THEN** 本次查询 SHALL NOT 把暂时缺失的工厂声明或缺少该方法的类型作为完整结果缓存
- **AND** 在同一代内再次读取相同节点 SHALL 能查到该方法，串行与并行诊断 SHALL 得到相同的结果

#### Scenario: 同一类的原型和实例共用类型身份
- **GIVEN** 类工厂返回原型，另一个值是同一类的实例，二者的泛型实参相同
- **WHEN** 检查赋值、传参、返回值、继承关系、泛型推断或重载匹配
- **THEN** VM SHALL 按相同的类身份比较两者。原型经模块导出或作为点号调用的显式接收者时 SHALL 遵循相同规则
- **AND** 无关类、不相容的泛型实参和违反读写约束的字段 SHALL 继续按既有规则检查。原型和实例出现在同一联合中时，成员查询 SHALL 保留各自的可见性，展示同一类名一次

#### Scenario: 同名函数类型的赋值错误
- **WHEN** 赋值两侧的短名称都是 `function` 且可以取得不相容的签名
- **THEN** 赋值诊断 SHALL 展示签名差异

#### Scenario: 原型提供方法和默认值，实例持有自己的字段
- **GIVEN** 原型上定义了默认值 `maxHp` 和方法 `__init`，方法通过隐式 `self` 写入 `hp`，类还为实例声明了一个读取属性 `ratio`
- **WHEN** 分别查询原型和实例的成员
- **THEN** 两者 SHALL 都能访问 `maxHp` 和 `__init`，方法内的 `self` SHALL 能访问实例成员
- **AND** 仅由实例写入的 `hp` 和仅由实例读取属性提供的 `ratio` SHALL 在实例上可见，SHALL NOT 作为原型的成员提供读取、补全或定义

#### Scenario: 清空实例字段后读取原型默认值
- **GIVEN** `@declareclass` 工厂产生的原型在文件顶层给字段提供了唯一、无条件且可证明非空的默认值，实例字段没有显式类型契约
- **WHEN** 当前实例给该字段写入可空值后读取
- **THEN** VM SHALL 保留写入值的非空成员，仅将空值分支替换为原型默认值。写入来源本身的类型 SHALL 保持不变
- **AND** 确定清空后 SHALL 只读到默认值，之后确定写入的非空值 SHALL 覆盖默认值。`false` 是有效值。点号和固定字符串下标 SHALL 使用同一规则
- **AND** 原型初值可空、仅在条件分支中提供、已被改写或撤回时，VM SHALL NOT 据此排除空值。普通表及显式可空字段 SHALL 保持原有规则

#### Scenario: 在覆盖前保存原型方法
- **GIVEN** 一个文件在类工厂返回的原型上定义方法，另一文件在顶层用稳定的局部名称取得同类原型，先读取再包装同名方法
- **WHEN** 查询保存旧方法的读点
- **THEN** 求值和定义跳转 SHALL 排除本文件中尚未生效的顶层写入，按已有可见性规则查找其他来源。存在确定可达的本地写入时 SHALL 优先采用该写入
- **AND** 包装后的顶层读取 SHALL 指向已生效的包装方法。包装函数 SHALL 按自身声明及函数体推断类型，不自动复制旧参数签名。显式 `@type $old` SHALL 仍可复用保存的签名
- **AND** 函数体中的延迟读取 SHALL NOT 仅按函数体的源码位置排除稍后的顶层定义。替换原方法的返回注解后，依赖它的包装返回值 SHALL 随之更新

#### Scenario: 经别名和模块返回传递原型
- **GIVEN** 模块将类工厂返回的原型赋给局部别名并返回该别名
- **WHEN** 调用方先查询同名类的实例再查询导入的原型，或以相反顺序查询
- **THEN** 两种顺序 SHALL 分别得到相同的原型成员和实例成员，SHALL NOT 因类名相同而混用结果

### Requirement: 类字段可分别声明读取类型和写入类型

类的同一字段 SHALL 能分别声明读取类型和写入类型。赋值检查及右侧的期望类型 SHALL 使用写入声明，读取表达式 SHALL 使用读取声明。普通字段未区分读写时 SHALL 保留原有行为。

#### Scenario: 读取字段赋值上的显式类型
- **GIVEN** 模块导出一个类表，表的字段用 `@type` 明确声明为字符串到字符串的字典，初值为空表
- **WHEN** 另一个模块用字符串键读取该字段中的值
- **THEN** 读取 SHALL 使用该次写入的字典声明，不能从空表初值推断出结果恒为 `nil`
- **AND** 只把声明改成字符串到整数的字典时，要求字符串返回值的读点 SHALL 报告类型不匹配，恢复声明后 SHALL 撤回

#### Scenario: 同一个类分散在多个文件中
- **GIVEN** 一个文件在初始化时用显式类型声明实例的数组字段，另一个文件的重置方法向同一字段写入无注解的空表
- **WHEN** 重置方法所在文件排序靠前，第三个文件读取数组元素
- **THEN** 求值 SHALL 在同一组类声明中优先采用显式类型，不得将元素推成恒为 nil
- **AND** 该优先级 SHALL NOT 使父类写入覆盖子类自己的字段

#### Scenario: 写入后读取转换过的属性
- **GIVEN** 类字段 `timeout` 的读取类型为 `integer`，写入类型为 `integer|string`
- **WHEN** 通过实例赋入字符串后立即读取该字段
- **THEN** 赋值 SHALL 通过类型检查，读取和悬浮 SHALL 仍给出 `integer`
- **AND** 写入整数 SHALL 通过类型检查，写入布尔值 SHALL 报告类型不匹配

#### Scenario: 一对读写声明描述同一属性
- **WHEN** 同一类为一个字段各提供一条读取声明和写入声明，并交换两条声明的顺序
- **THEN** 两种顺序 SHALL 提供相同的读写类型，成员补全 SHALL 只列出一次该字段，SHALL NOT 因这对声明报告 `duplicate-doc-field`

### Requirement: 按实例收窄字段的读取类型

普通存储字段在当前函数内有可证明的赋值时，读取 SHALL 保留该实例实际写入的子类。字段声明可用 `(narrow)` 允许跨函数及跨文件考虑同一实例的赋值。收窄 SHALL NOT 更改声明类型、写入检查或其他实例的读取类型。

#### Scenario: 同一函数内更换子类

- **GIVEN** 两个独立实例的普通字段都声明为 Animal
- **WHEN** 先给第一个实例的字段赋 Dog，随后改赋 Cat
- **THEN** 两次写入后的读取 SHALL 分别得到 Dog 和 Cat。第二个实例的字段 SHALL 仍为 Animal，写入不相容的类型仍须报告

#### Scenario: 跨函数读取带 narrow 的字段

- **WHEN** 不同函数给同一个可识别实例的字段写入相容的子类，另一函数读取该字段
- **THEN** 带 `(narrow)` 的字段 SHALL 合并可确认的候选子类。无法确认实例、来源不全或合并超过分析预算时 SHALL 退回声明类型
- **AND** 未标记的普通声明字段 SHALL NOT 仅依据其他函数的赋值改成子类。显式区分读取与写入的属性仍按其读取契约查询

### Requirement: 多继承字段优先采用派生类声明

查询类字段时，VM SHALL 优先使用当前类自己的声明。在待查询的父类中，如果一个候选还通过另一个候选继承，VM SHALL 先查派生类，再查同一类型实参下的祖先。其余可选候选沿用原有查询顺序，同一个类的合并声明保持在一起。字段读取、写入、定义位置、补全类型和相容性检查 SHALL 使用一致的优先级。

#### Scenario: 经两条路径继承同一个字段

- **GIVEN** Root 声明可选的字符串字段 name，Data 继承 Root 并将 name 声明为必填，Bag 继承 Data
- **WHEN** Slot 同时继承 Bag 和 Root，无论哪一个写在前面
- **THEN** Slot 的 name SHALL 取 Data 的必填声明，定义跳到 Data，Slot 和 Bag 与 Slot 的联合均可传给要求 Bag 的形参
- **AND** 若 Slot 自己将 name 声明为可选，传给要求 Bag 的形参 SHALL 仍有诊断

#### Scenario: 不同实参和无关父类保留原顺序

- **WHEN** 一个父类继承的泛型实例与另一个候选的类型实参不同，或两个父类没有继承关系
- **THEN** VM SHALL NOT 仅根据相同的类名或字段名调整这两个候选的顺序

### Requirement: 类字段的读取和写入声明分别继承

类字段查询 SHALL 按访问方向分别查找读取声明和写入声明。普通字段 SHALL 同时提供两个方向。子类有对应方向的声明时 SHALL 优先采用该声明，缺少该方向且未明确禁止该方向时 SHALL 按既有继承顺序继续查找。每个方向的类型、可见性和定义位置 SHALL 取自该方向选中的声明。访问权限不足时 SHALL NOT 改用父类同方向的声明。

#### Scenario: 子类为父类的可读属性补充写入
- **GIVEN** 父类只声明 `name` 的公开读取类型为 `string`，子类只声明 `name` 的公开写入类型为 `string`
- **WHEN** 通过子类实例读取和写入 `name`
- **THEN** 两种访问 SHALL 均可用，读取的定义 SHALL 指向父类，写入的定义 SHALL 指向子类
- **AND** 父类自身 SHALL NOT 因此获得写入声明

#### Scenario: 子类只覆盖普通字段的读取方向
- **GIVEN** 父类声明普通字段 `count` 为 `number`，子类只将其读取类型声明为 `integer`
- **WHEN** 查询子类实例的 `count`
- **THEN** 读取类型 SHALL 为 `integer`，写入类型 SHALL 仍为父类提供的 `number`

#### Scenario: 私有写入声明遮蔽父类的公开写入声明
- **GIVEN** 父类的 `id` 可公开读写，子类仅声明 `id` 的私有写入权限
- **WHEN** 外部代码通过子类实例访问 `id`
- **THEN** 读取 SHALL 仍然可用，写入 SHALL 报告访问权限不足
- **AND** 撤销子类写入声明后，公开写入 SHALL 恢复，读取来源 SHALL 保持不变

### Requirement: 按项目命名约定补充成员可见性

在通过性能验收后，语言服务 SHALL 保留 `Lua.doc.privateName`、`Lua.doc.protectedName`、`Lua.doc.packageName` 和 `Lua.doc.regengine`。未显式指定可见性的字段和方法 SHALL 允许按声明所在位置的有效配置匹配名称。显式可见性 SHALL 优先于命名约定。没有配置名称模式时，语言服务 SHALL 跳过模式匹配。

#### Scenario: 项目按字段名前缀约定私有成员
- **GIVEN** 项目将 `doc.privateName` 设为 `["_*"]`，使用默认的 glob 语法
- **WHEN** 类中的字段或方法名称以下划线开头且未显式指定可见性
- **THEN** 补全和访问诊断 SHALL 与显式声明该成员为私有时一致
- **AND** 同样命名但显式声明为公开的字段 SHALL 保持公开

#### Scenario: 共享源码使用不同的命名约定
- **GIVEN** 两个工作区挂载同一份声明，只有一个工作区按名称将该成员视为私有
- **WHEN** 分别查询该成员或撤销其中一方的命名约定
- **THEN** 各工作区 SHALL 按各自的有效配置判断可见性，结果 SHALL 与分别重新加载一致

### Requirement: 只读字段只允许在表构造式中初始化

类字段的 `readonly` 属性 SHALL 独立于可见性。表构造式 SHALL 允许为只读字段提供符合声明类型的初值。表构造完成后，对该字段的赋值 SHALL 报告只读诊断。显式只读声明 SHALL 阻止继承同名字段的写入声明。

#### Scenario: 构造式提供初值后再次赋值
- **GIVEN** `Player` 的 `id` 字段声明为只读的 `integer`
- **WHEN** 表构造式以整数初始化 `id`，随后再次赋入整数
- **THEN** 初始化 SHALL 通过检查，后续赋值 SHALL 报告只读诊断
- **AND** 将构造式中的初值改为字符串时，初始化 SHALL 仍报告类型不匹配

#### Scenario: 构造函数内首次赋值
- **GIVEN** 表构造式未提供某个只读字段的初值
- **WHEN** 构造函数或本类方法首次对该字段赋值
- **THEN** 赋值 SHALL 报告只读诊断，SHALL NOT 因调用位置或此前没有写入而放行

#### Scenario: 只读属性与可见性组合
- **GIVEN** 父类字段可公开读写，子类将同名字段声明为 `protected` 和 `readonly`
- **WHEN** 通过子类实例访问该字段
- **THEN** 读取 SHALL 遵守 `protected` 的权限规则，即使有读取权限，赋值也 SHALL 报告只读诊断
- **AND** 写入检查 SHALL NOT 回退到父类的公开写入声明

### Requirement: 类允许纯声明且访问属性不要求原表存储

类 SHALL 允许只用注解声明。类声明本身 SHALL NOT 要求绑定表、初始化实例字段或提供访问器实现。对实例执行 `missing-fields` 检查时，普通字段和 `readonly` 字段 SHALL 沿用既有必填规则，显式声明读取、写入或两者的属性 SHALL NOT 要求原表中存在同名键。

#### Scenario: 声明类时不必提供实例字段
- **GIVEN** 类声明包含必填的普通字段、只读字段和访问属性
- **WHEN** 文件只有这组注解，或通过类系统定义类而未在类表上初始化实例字段
- **THEN** 类声明 SHALL 生效，SHALL NOT 因缺少实例字段初值或访问器实现而报告缺字段

#### Scenario: 计算属性保持声明的读取类型
- **GIVEN** `List` 声明 `count` 的读取类型为 `integer`，实例原表没有 `count` 键
- **WHEN** 模块直接返回该实例或它的 `count` 属性
- **THEN** `missing-fields` SHALL NOT 报告缺少 `count`，读取类型 SHALL 仍为 `integer`

#### Scenario: 存储字段和访问属性同时缺失
- **GIVEN** 实例声明了必填的普通字段和只读字段，还声明了只写属性和同时可读可写的访问属性
- **WHEN** 模块直接返回实例原表，且能证明这些键均缺失
- **THEN** `missing-fields` SHALL 只列出缺失的必填普通字段和只读字段

### Requirement: 显式读写属性按访问方向检查相容性

赋值、传参和返回值检查比较同名字段时，若来源或目标任一侧的有效声明显式区分读取、写入或标记了 `readonly`，检查 SHALL 使用各方向分别继承后的声明。普通字段在这种比较中 SHALL 以同一类型提供读写两个方向。目标要求读取时，来源 SHALL 可读且其读取类型可赋给目标的读取类型。目标要求写入时，来源 SHALL 可写且目标的写入类型可赋给来源的写入类型。检查 SHALL NOT 要求目标未要求的方向。

#### Scenario: 只读字段不能满足可写要求
- **GIVEN** `Player` 声明普通字段 `id` 为 `integer`，`Guest` 继承 `Player` 并将 `id` 声明为只读的 `integer`
- **WHEN** 将 `Guest` 实例传给要求 `Player` 的形参
- **THEN** 参数检查 SHALL 报告类型不匹配，SHALL NOT 仅凭继承关系放行

#### Scenario: 目标只要求读取
- **GIVEN** 目标是只要求读取 `integer|string` 的 `shape` 类，来源的同名普通字段为 `integer`
- **WHEN** 将来源赋给目标
- **THEN** 字段检查 SHALL 通过
- **AND** 若来源只提供写入，或来源可读出 `integer|string` 而目标要求读出 `integer`，字段检查 SHALL 不通过

#### Scenario: 来源接受的写入范围更宽
- **GIVEN** 两个 `shape` 类的 `timeout` 都读出 `integer`，一个允许写入 `integer|string`，另一个只允许写入 `integer`
- **WHEN** 将允许写入两种类型的实例作为只要求写入整数的返回值
- **THEN** 字段检查 SHALL 通过，交换来源和目标后 SHALL 不通过

#### Scenario: 双方都是普通字段
- **WHEN** 参与相容性比较的同名字段均为普通字段，包括容器和泛型类中的普通字段
- **THEN** 字段值 SHALL 按其目标类型检查相容性，SHALL NOT 额外要求反向赋值也成立

### Requirement: `---@class` 绑定值推断出的字段对读取可见

`---@class X` 的字段集 SHALL 包含「绑定到 X 的变量的字面量字段」；
绑定值经**调用返回**（`local x = setmetatable({ field = ... }, ...)`）时，
该字面量的字段同样 SHALL 计入。以 X 为类型的方法体（`self`）或该变量读其字段时，
SHALL NOT 报「未定义字段」。

#### Scenario: 同名类第二次绑定经 `setmetatable`

- **WHEN** `---@class C` + `local builder = { switch = 1 }`，随后同一函数/文件里
  `---@class C` + `local b = setmetatable({ extra = true }, { __index = builder })`
- **THEN** `b.extra` 与 `builder` 方法体里的 `self.extra` SHALL 都可读
- **AND** SHALL NOT 报 `undefined-field`

#### Scenario: 无注解的 `setmetatable` 返回值

- **WHEN** `local t = setmetatable({ a = 1 }, {})`（无 `---@class`）
- **THEN** `t.a` SHALL 可读（与变量值路径一致）
- **AND** SHALL NOT 报 `undefined-field`

### Requirement: `---@class` 目标的赋值检查不要求「推断出来的字段」

检查 `---@class` 绑定的表构造式时，字段检查 SHALL 只按 `---@field`
声明的字段与继承来的字段比对；由绑定值推断出来的字段 SHALL NOT 作为赋值要求
（推断字段是「读取可见性」，不是注解要求）。非表值（如 `local d = 1`）SHALL 仍报
`assign-type-mismatch`。

#### Scenario: 同名类多次声明各自绑定部分字段

- **WHEN** `---@class Dup` + `local d1 = { a = 1 }`，随后 `---@class Dup` + `local d2 = { b = 2 }`
- **THEN** 两次绑定 SHALL 均不报 `assign-type-mismatch`

#### Scenario: 非表值仍要报

- **WHEN** `---@class Dup2` + `local d = 1`
- **THEN** SHALL 报 `assign-type-mismatch`

### Requirement: 构造类实例时允许暂缺字段

构造以表为实例的类时，表构造式 SHALL 可以直接提供初值，无需预先具有该类身份。空表或仅提供部分同名字段的构造式 SHALL 沿用构造期间的缺字段宽限。已提供的同名字段 SHALL 检查类型和适用的读写约束。该宽限 SHALL NOT 用于接收已有的普通表。

#### Scenario: 本函数内分步构造后首次赋给具体类
- **GIVEN** 局部普通表或 `shape` 变量直接由表构造式初始化，变量本身没有重新赋值
- **WHEN** 在同一函数内按源码顺序首次将该变量直接赋给具有具体类约束的目标，包括局部变量、字段、数组或字典元素
- **THEN** 该次赋值 SHALL 允许按构造规则检查。普通表按赋值点可达的固定键写入覆盖初值，显式记录或 `shape` 按声明检查。字段类型不符且能确定写入来源时 SHALL 定位到出错的值
- **AND** 调用是否设置元表 SHALL NOT 影响判定。无关普通类、非表基础类型派生类以及继承链上的泛型实参冲突 SHALL NOT 获得宽限

#### Scenario: 构造宽限只在第一次有具体类约束的赋值生效
- **WHEN** 再次登记同一局部表、传给函数、通过别名或闭包登记，或变量本身有重新赋值
- **THEN** 赋值及传参 SHALL 按已有值检查。第一次赋值 SHALL NOT 改变来源变量的类型或其他诊断轮次的结果

#### Scenario: 部分字段的字面量
- **GIVEN** 非 `shape` 类 `C` 声明字符串字段 `kind` 和整数字段 `n`，函数的形参类型为 `C`
- **WHEN** 直接传入只提供字符串字段 `kind` 的表构造式
- **THEN** 检查 SHALL NOT 仅因暂缺 `n` 报告 `type-param-mismatch`，导出时的缺字段检查 SHALL 仍按 `missing-fields` 的规则执行
- **AND** 若先将相同内容保存为普通表再传入，检查 SHALL 报告 `type-param-mismatch`。补齐 `n` 后默认 SHALL 通过，开启严格模式后仍 SHALL 报告该诊断

#### Scenario: 已出现字段的类型仍要比
- **WHEN** 构造 `C` 实例时提供了整数字段 `kind` 和 `n`，但 `C` 要求 `kind` 为字符串
- **THEN** 检查 SHALL 报告类型不匹配

#### Scenario: 字段齐全与无交集的构造式
- **GIVEN** 类 `C` 要求字符串字段 `kind` 和整数字段 `n`
- **WHEN** 构造式提供类型正确的全部字段，或仅提供无关字段 `other`
- **THEN** 前者 SHALL 通过检查，后者 SHALL 报告类型不匹配

### Requirement: 显式表类型的元素写入与删除

对显式声明的数组、字典和普通记录，检查器 SHALL 在键确定命中写入约束且写入值确定非空时，按声明检查值类型。对数组元素或普通字典条目写入 `nil` 时，检查器 SHALL 允许删除，即使能确定删除后数组存在空洞。已有的只读、访问器与额外字段限制仍适用。

#### Scenario: 字典的值为匿名记录
- **GIVEN** 字典的值类型是要求 `owned` 和 `scores` 两个字段的匿名记录
- **WHEN** 给某个键直接赋空表或只提供 `scores` 的表构造式
- **THEN** 检查 SHALL 报告 `type-assign-mismatch`，后续逐项补写字段不改变这次赋值的结果
- **AND** 如果 `owned` 声明为可选，提供类型正确的 `scores` 即可通过检查

#### Scenario: 写入与声明不相容的非空值
- **GIVEN** 整数数组、值为整数的字符串键字典，以及声明了整数字段的普通记录
- **WHEN** 向数组的整数下标、字典的字符串键或记录的已声明整数字段写入字符串
- **THEN** 三处 SHALL 报告赋值类型不匹配。通过局部变量或类的容器字段访问时结果一致

#### Scenario: 从头逐项清空连续数组
- **GIVEN** 连续数组 `integer[]` 当前有三个元素
- **WHEN** 按下标 1、2、3 的顺序依次写入 `nil`
- **THEN** 检查器 SHALL NOT 对其中任何一次删除报告数组空洞或元素类型不匹配
- **AND** 删除后的读点 SHALL 遵守[数组非空事实的失效规则](../snapshot-local-nil-narrowing/spec.md#requirement-数组的非空事实按控制流生效)

#### Scenario: 单独删除数组元素
- **WHEN** 单独清空中间项、末项或动态下标对应的元素
- **THEN** 检查器 SHALL 允许删除，不要求后续代码清空剩余元素或填补空洞
- **AND** 对元素可空的数组 SHALL 同样允许删除

#### Scenario: 删除字典条目
- **WHEN** 对值类型非空的普通字典，将某个键的值设为 `nil`
- **THEN** 检查器 SHALL 允许删除。整数键字典也 SHALL NOT 受连续数组的约束

### Requirement: 普通表可用 never 索引签名限制额外写入

普通表默认 SHALL 允许扩展字段。作者可显式声明键类型为 `any`、值类型为 `never` 的兜底索引签名。写入已声明的具名字段时，检查器 SHALL 优先使用该字段的写入约束。确定未声明的额外键落到该索引签名时，检查器 SHALL 对写入 `nil` 以外的值的操作报告诊断。该约束 SHALL NOT 改变类的 `exact` 规则。

目标类型的 `never` 兜底索引 SHALL 参与整表相容性检查。若能确定来源包含被该索引禁止的额外字段，则赋值、传参和返回值检查 SHALL 报告类型不匹配。检查 SHALL 对直接使用的表构造式和已保存的表值采用相同的额外字段规则。检查器 SHALL NOT 要求来源证明其字段集合完整，也 SHALL NOT 仅因无法排除额外字段而判定类型不相容。

#### Scenario: 传入已经包含额外字段的表
- **GIVEN** 目标只声明可选整数字段 `timeout` 和值类型为 `never` 的兜底索引，来源包含整数字段 `timeout` 和额外的布尔字段 `debug`
- **WHEN** 分别将来源赋给该类型的变量、传给该类型的形参、从声明返回该类型的函数返回
- **THEN** 三处 SHALL 分别报告 `assign-type-mismatch`、`param-type-mismatch` 和 `return-type-mismatch`，即使来源在其他位置已经构造完成
- **AND** 移除来源的额外字段，或仅移除目标的兜底限制后，三处 SHALL 通过检查

#### Scenario: 来源的额外字段是否存在尚不确定
- **GIVEN** 目标要求整数字段 `timeout`，并声明值类型为 `never` 的兜底索引。来源形参只声明整数字段 `timeout`，无法确定还有哪些字段
- **WHEN** 将该形参赋给目标类型的变量、传给要求该类型的函数或作为该类型的返回值
- **THEN** 三处 SHALL 通过检查，来源无需声明相同的兜底索引
- **AND** 若将来源的 `timeout` 改为字符串类型，三处 SHALL 仍报告具名字段类型不相容

#### Scenario: 首次写入可选字段和拼错的字段
- **GIVEN** 一个普通表声明了可选整数字段 `timeout` 以及值类型为 `never` 的兜底索引签名，初始为空表
- **WHEN** 先给 `timeout` 赋整数，再给拼错的 `timout` 赋整数
- **THEN** 首次写入 `timeout` SHALL 通过，写入 `timout` SHALL 在额外键处报告诊断
- **AND** 通过固定字符串下标写入相同的键 SHALL 与点号写入结果一致

#### Scenario: 普通表没有声明兜底限制
- **WHEN** 普通表没有限制额外写入的索引签名，且没有其他写入约束
- **THEN** 检查器 SHALL NOT 仅因写入了新的具名字段而报告错误
