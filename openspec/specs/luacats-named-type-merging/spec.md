# luacats-named-type-merging Specification

## Purpose

规定同名类与别名如何按文件、库和工作区的可见范围解析。文件新增、替换或撤销后，成员选择、名称来源和跨文件查询结果都应保持稳定。

## Requirements

### Requirement: 注解类型名按声明范围检查

未定义类型名检查 SHALL 在同一组泛型形参的约束中识别整组形参。类、别名、函数和内联函数类型的泛型形参 SHALL 只在所属声明及其有效作用域内可见。字段和基类实参中的类型名 SHALL 逐项检查。

#### Scenario: 前向约束与独立声明

- **WHEN** 泛型约束引用同一形参列表中靠后的参数，另一个无关声明使用同名参数
- **THEN** 约束内的引用 SHALL 被识别。没有其他可见声明时，无关声明处 SHALL 报告 `cats-undefined-name`

#### Scenario: 类和函数的泛型作用域

- **WHEN** 类成员、重载或可确定接收者的方法引用所属类的类型参数，或函数体引用其签名上的泛型参数
- **THEN** 检查 SHALL 接受这些引用和嵌套函数中的有效引用。相邻函数、其他类及内联函数类型外的同名引用 SHALL NOT 借用这些参数

#### Scenario: 类的类型参数直接作为父类
- **WHEN** 泛型类直接以自身的类型参数作为父类，或在多个父类中包含该参数
- **THEN** 检查 SHALL 将该参数识别为已声明的名称，即使参数带有约束或父类表达式有括号。相邻类 SHALL NOT 借用该参数

#### Scenario: 字段、基类和实参中的未定义名

- **WHEN** 字段的数组元素、回调签名或基类的泛型实参引用未知类型
- **THEN** 检查 SHALL 在各未知名称处报告 `cats-undefined-name`。未定义的基类名称本身 SHALL 只报告 `cats-undefined-class`，其泛型实参仍须检查

### Requirement: 文件局部类型允许显式导入

类和别名的名称 SHALL 默认沿用全局可见性规则。`local` SHALL 将名称的默认可见范围限定在声明文件。其他文件 SHALL 能通过显式类型导入引用该声明，无需额外的 `export` 标记。

#### Scenario: 只有导入文件能按导入名引用局部类型
- **GIVEN** 一个文件声明了文件局部类型，另一个文件显式导入它
- **WHEN** 在导入文件中引用该类型
- **THEN** 引用 SHALL 绑定原声明。未导入的其他文件 SHALL NOT 因此次导入而获得该名称

#### Scenario: 区分库和模块的导入来源
- **WHEN** 用户在类型导入中指定来源
- **THEN** 不加引号的库名 SHALL 指向配置中命名的库，带引号的模块名 SHALL 指向该模块。两者 SHALL 分别补全库名和模块名
- **AND** 逐项导入 SHALL 支持在花括号中列出类型并用 `as` 重命名，命名空间与星号导入 SHALL 仅包含公开类型

#### Scenario: 按命名库内的相对路径选定声明文件
- **GIVEN** 同一库的两个目录或不同库中存在同名文件
- **WHEN** 导入来源同时给出库名和相对于库根的文件路径
- **THEN** 路径补全、类型名补全、绑定和跳转 SHALL 以指定库和文件为准，SHALL NOT 回退到其他同名模块
- **AND** 从选定文件按名导入局部类型 SHALL 沿用显式指定模块时的规则

#### Scenario: 导入文件局部名称时必须指定模块和类型名
- **GIVEN** 一个库的两个模块各自声明了名为 `State` 的文件局部类型
- **WHEN** 使用方从其中一个模块按名导入 `State`，可另取别名
- **THEN** 名称补全和定义跳转 SHALL 对应所选模块的局部声明
- **AND** 按库名导入、模块的命名空间导入及星号导入 SHALL NOT 暴露这两个局部名称

#### Scenario: 先选择来源再引用类型
- **WHEN** 用户编写显式类型导入
- **THEN** 导入来源 SHALL 位于待导入的名字或命名空间别名之前。来源确定后，类型名补全 SHALL 使用该来源的可导入类型
- **AND** 用户 SHALL 能为整个来源指定当前文件内的类型命名空间，通过前缀和点号补全并引用原声明，无需逐项列名

#### Scenario: 文件导入的作用域和原声明身份
- **WHEN** 一个文件用星号引入来源中的公开类型
- **THEN** 这些名称 SHALL 只参与当前文件的类型查找，SHALL NOT 创建运行时变量或改变其他文件的可见范围
- **AND** 当前文件的局部类型 SHALL 优先于导入类型。逐项和命名空间导入 SHALL 优先于星号。已明确指定的逐项名称或命名空间成员在所选来源中不存在时 SHALL NOT 回退到同名全局类型

#### Scenario: 重命名导入别名或来源中的类型
- **WHEN** 从可写文件中重命名导入别名或命名空间
- **THEN** 编辑 SHALL 仅修改当前文件中相应的别名及其使用处
- **AND** 重命名原始类型时 SHALL 保留使用方自取的别名与命名空间前缀。若必须修改只读库中的声明，重命名 SHALL 整体放弃

### Requirement: 跨 Root 查找别名时各用户 Root 同级

在同一 Scope 内，Workspace、Shared 和 Library SHALL 具有相同的别名查找优先级。文件局部类型仍然优先。查找全局别名时，若引用文件所属的 Root 有同名别名，查询 SHALL 只联合本 Root 的声明。否则查询 SHALL 联合其他可见用户 Root 的同名别名，与加载顺序无关。所有用户 Root 均未命中时才回退到内置库。

#### Scenario: 共享源码与依赖库声明同名别名
- **GIVEN** 共享源码将 `PlayerId` 声明为 `integer`，依赖库将其声明为 `string`，服务端没有同名声明
- **WHEN** 服务端、共享源码和依赖库各自引用 `PlayerId`
- **THEN** 服务端 SHALL 得到 `integer | string`，定义跳转 SHALL 包含两份声明
- **AND** 共享源码 SHALL 得到 `integer`，依赖库 SHALL 得到 `string`
- **AND** 撤销共享声明后，服务端 SHALL 得到 `string`，恢复声明后 SHALL 再次得到 `integer | string`

#### Scenario: 库内缺少声明时项目别名与其他库的别名共同参与
- **GIVEN** 库 A 没有声明 `Id`，库 B 将其声明为 `string`，此时库 A 对 `Id` 的引用得到 `string`
- **WHEN** 项目新增指向 `integer` 的全局别名 `Id`
- **THEN** 库 A SHALL 得到 `integer | string`，库 B SHALL 仍得到 `string`，项目 SHALL 得到 `integer`

### Requirement: 同名声明按类与别名分别合并

对于当前查询可见且受支持的非泛型声明，先按可见性选择名称所属层。同层有同名 class 时，解析 SHALL 合并所有可见同名 class 的声明字段和继承关系。选中 alias 时 SHALL 只联合命中层的同名 alias。局部类型声明 SHALL NOT 泄漏到其他文件。无可见声明时，普通类型名 SHALL 仍作为同名的不透明名义类型求值，不得绑定不可见声明、替换为 `any` 或 `nil`；未定义名称由独立诊断报告。

#### Scenario: 类合并不同字段与基类
- **WHEN** 两个可见的同名 class 分别声明不同字段并继承不同的具名基类
- **THEN** 查询 SHALL 能读取两个类声明的字段以及两个基类提供的字段；重复继承或继承环 SHALL NOT 导致查询无限重复

#### Scenario: 同名别名取联合
- **WHEN** 同一命中层的两个同名 alias 分别指向 `integer` 和 `string`
- **THEN** 该名称 SHALL 解析为 `integer | string`

#### Scenario: 类优先于同名别名
- **WHEN** 同一层中同一个名称同时有可见的 alias 和 class
- **THEN** 该名称 SHALL 只解析为合并后的类，不把 alias 值并入结果

#### Scenario: 局部声明不跨文件合并
- **WHEN** 一个文件声明局部类，另一文件以同名查询且没有可见的全局声明
- **THEN** 另一文件 SHALL 得到同名的不透明名义类型，不得读取局部类的字段或使用其定义位置
- **AND** 该类型名 SHALL 由独立诊断报告为未定义

#### Scenario: 移除全部别名后保留名称类型
- **WHEN** 一个函数返回由多个文件贡献的同名 alias，随后移除所有贡献
- **THEN** 新查询 SHALL 返回该名称的不透明名义类型，而非旧别名联合或未完成结果
- **AND** 再次发布该名称的声明后，新查询 SHALL 解析到当前声明

### Requirement: 同键字段和换代有稳定结果

普通同键字段发生冲突时，类自身的声明字段 SHALL 优先于继承字段。不同文件的同名类声明 SHALL 按文件名排序，普通同键冲突取排序在前的项，不取联合。相同文件集合的发布顺序 SHALL NOT 改变合并结果。

#### Scenario: 反转发布顺序不改变同键读值
- **WHEN** `a.lua` 和 `b.lua` 分别在同名 class 里声明 `x: integer` 与 `x: string`，两份快照以相反顺序分别发布到两个 VM
- **THEN** 两个 VM 对该类字段 `x` 的查询 SHALL 均得到 `integer`

#### Scenario: 文件撤回使合并结果换代
- **WHEN** 两份同名 class 已完成合并，提供优先字段的快照随后被撤回
- **THEN** 重新查询 SHALL 使用仍可见的声明，不返回被撤回的字段结果

#### Scenario: 别名结果未完成时不缓存部分联合
- **WHEN** 已选 alias 的一项尚未解析完成，例如存在别名循环
- **THEN** 查询 SHALL 保持未完成，不把部分联合缓存为完整结果

### Requirement: 继承的同名函数字段共同提供重载

读取类声明的函数字段时，VM SHALL 按从近到远的继承顺序收集父类的同名公开函数签名。直接函数、同一声明内的重载及可解析为函数的别名均可参与。普通字段、读写属性和写入目标 SHALL 保留原有的覆盖规则。

#### Scenario: 子类实现继承的可选方法
- **GIVEN** 基类声明可选的函数字段，子类在类表上无条件定义了同名公开方法，且没有其他不确定写入
- **WHEN** 通过子类或继续继承该实现的实例读取方法
- **THEN** VM SHALL 排除方法本身的 `nil`，保留继承签名的参数和可空返回值。通过基类或其他未实现该方法的子类读取时 SHALL 保留可选性
- **AND** 条件定义、私有方法和可见的清空操作 SHALL NOT 提供这项非空保证。撤回实现后，后续查询 SHALL 恢复基类的可选性

#### Scenario: 重载函数字段的导航
- **WHEN** 类成员的可调用签名来自同一类或继承链上多条公开的函数字段声明
- **THEN** 转到声明 SHALL 包括参与重载的每个字段名。转到定义 SHALL 同时保留方法实现，转到实现 SHALL 只提供实现位置
- **AND** 没有方法实现时，定义结果仍保留原有的函数类型位置。被普通字段覆盖、未参与合并的私有声明或已撤回的声明 SHALL NOT 作为附加重载位置
- **AND** 写入仍按写入方向的字段覆盖关系查找，不收集读取方向的其他重载

#### Scenario: 继承事件与混合索引记录
- **GIVEN** 基类的字段同时列出具名成员和索引，派生类继承了该字段，某个事件重载接受基类作为接收者
- **WHEN** 通过派生类实例请求事件补全或使用回调
- **THEN** 具名成员与索引均相同的记录 SHALL 相容，该事件和回调的参数类型 SHALL 保留
- **AND** 索引键、索引值或具名字段类型不同时 SHALL NOT 仅因记录的一部分相同就认定等价

#### Scenario: 子类补充了专用事件
- **GIVEN** 子类在一处声明专用事件的函数字段，另一处声明继承提供通用事件的泛型父类
- **WHEN** 调用通用事件
- **THEN** VM SHALL 保留父类的泛型实参和实际接收者的 `self` 类型

#### Scenario: 泛型父类的约束引用自身
- **GIVEN** 唯一可见的泛型父类在约束中引用自身，子类将自己作为类型实参传给父类
- **WHEN** 查询子类实例的成员
- **THEN** 悬浮、补全和定义跳转 SHALL 能访问父类方法，方法参数和返回值 SHALL 保留对应的类型实参
- **AND** 同名类有多份声明时 SHALL 继续按约束选择。父类实参数量不符而无法求值时，字段预览 SHALL 安全返回，保留现有参数数量诊断

#### Scenario: 子类将自身传入基类方法
- **WHEN** 已确认父子关系，父类的函数字段用 `self` 声明接收者，子类补充同名重载
- **THEN** 结构比较 SHALL 用同一子类实例绑定父类方法的接收者。业务参数、返回值、普通字段和独立函数的兼容性检查 SHALL 保持有效

#### Scenario: 不同文件为同一个类补充事件
- **WHEN** 同一优先级的两个文件为同一个类声明不同事件的同名公开函数字段
- **THEN** 两处签名 SHALL 均可选中，撤回其中一份声明后不再使用其签名
- **AND** 不同优先级的同名类声明仍 SHALL 优先使用较高优先级的同键字段

#### Scenario: 菱形继承与父类换代
- **WHEN** 两条继承路径到达同一祖先的同一泛型实例
- **THEN** 同一个祖先签名 SHALL 只加入一次
- **AND** 父类改成普通字段、读取属性或私有字段后，下一次查询 SHALL NOT 保留原函数签名

### Requirement: 通用内置类型按声明来源隔离

内置工具类型 SHALL 使用大驼峰名称，沿用基础类型名称的 `table<K, V>` 除外。高频通用工具 SHALL 直接以全局名称公开，特定用途或具有 Lua 特色的工具 SHALL 使用 `Lua.` 前缀公开。解析类型引用时 SHALL 优先选择本文件局部声明。用户全局别名 SHALL 依所属 Root 分层查找，同一 Scope 内的用户全局类 SHALL 跨所有可见 Root 合并。标准库内部的类型引用 SHALL NOT 绑定到用户提供的声明。

#### Scenario: 工具类型按用途公开
- **WHEN** 项目在注解中引用工具类型，且没有同名用户声明
- **THEN** `Is`、`Partial`、`Required`、`Readonly`、`Pick`、`Omit` SHALL 可直接使用
- **AND** `Is<T, C>` SHALL 由全局工具库的透明别名声明。关闭标准库时，判断结果仍能用于[按类名或标签收窄对象](../snapshot-local-nil-narrowing/spec.md#requirement-从布尔索引映射反推对象类型)
- **AND** 字段回退、原表成员查询和构造签名转发 SHALL 分别使用 `Lua.WithFallback`、`Lua.RawMember` 和 `Lua.Constructor`
- **AND** 联合、交集和差集 SHALL 沿用原生类型运算，标准库 SHALL NOT 为已有差集运算另行声明同义工具类型 `Exclude`

#### Scenario: 基础表类型与泛型索引表分别解析
- **WHEN** 注解使用不带类型实参的 `table`
- **THEN** VM SHALL 直接使用内核的[宽泛表类型](../class-fields/spec.md#scenario-宽泛的-table-可以用于要求类实例的位置)，不依赖工具库，也不为它补充键值类型实参
- **WHEN** 注解使用 `table<K, V>`
- **THEN** 全局工具库 `tools.lua` SHALL 以普通泛型别名声明该形式，等价于 `{ [K]: V }`。键和值的类型参数均为必填，不提供默认值
- **AND** 关闭运行时 `table` 库 SHALL NOT 影响该别名，也不能因引入别名而恢复运行时库

#### Scenario: 标准库类型名保留大写缩写
- **WHEN** 服务端生成任一支持版本的标准库
- **THEN** `Lua.` 前缀后的 FFI、JIT、UTF8、IO、OS、GC 缩写 SHALL 全部大写，后续词保持原大小写，例如 `Lua.FFICDecl`、`Lua.JITLuaFuncInfo`、`Lua.UTF8Results`、`Lua.IOLib`、`Lua.OSDate` 和 `Lua.GCOptions`
- **AND** 标准库 SHALL NOT 为旧预览版拼法保留别名。运行时模块名、全局变量、版本限制和局部类型的可见范围 SHALL 保持不变

#### Scenario: 工具声明按公开名称分为两份
- **WHEN** 用户查询公共工具类型的声明位置
- **THEN** 全局工具 SHALL 来自 `tools.lua`，带 `Lua.` 前缀的工具 SHALL 来自 `tools-lua.lua`。同一工具 SHALL 只提供一份内置声明

#### Scenario: 公共工具类型独立加载
- **WHEN** 项目通过 `Lua.runtime.builtin` 禁用全部运行时库
- **THEN** 全局和 `Lua.` 前缀的公共工具类型 SHALL 仍可用于项目注解、补全和类型求值
- **AND** 加载工具类型 SHALL NOT 引入被禁用的库表或函数

#### Scenario: 字符串工具独立于运行时库与版本
- **WHEN** 项目禁用 `string` 库或选择没有 `string.unpack` 的运行时
- **THEN** `Lua.DigitString`、`Lua.PatternCaptures`、`Lua.StringBytes`、`Lua.UnpackResults` 及其格式解析函数 SHALL 从 `tools-lua.lua` 加载
- **AND** 工具文件 SHALL NOT 改变运行时库表和函数的可用性，也不得使同名项目文件自动获得内置信任

#### Scenario: 运行时库不承载元编程实现
- **WHEN** 服务端生成某一版本的标准库
- **THEN** 自定义别名和元编程入口 SHALL 位于独立的工具或诊断文件，运行时库声明仅引用所需工具
- **AND** `Lua.Select`、`Lua.NumberFromText`、`Lua.DebugInfoFor`、`Lua.ReadResults`、`Lua.UTF8Results` SHALL 在对应库禁用后仍能求值
- **AND** `Lua.DebugInfo` 的字段及 UTF-8 结果 SHALL 继续遵守目标版本，SHALL NOT 因工具可见而引入对应的库表或函数

#### Scenario: 二级工具类型与项目声明隔离
- **WHEN** 项目声明 `WithFallback` 并引用 `Lua.WithFallback`
- **THEN** 两个名称 SHALL 独立解析，用户可直接使用内置的二级名称
- **AND** 即使项目另行声明 `Lua.WithMetatable` 或 `Lua.MetatableOf`，标准库与调试库中设置和查询元表的签名 SHALL 继续引用内置声明

#### Scenario: 项目代码覆盖内置类型
- **WHEN** 项目文件引用与通用内置类型同名的类型
- **THEN** 解析 SHALL 优先选择本文件的局部声明，其次选择用户全局声明，最后选择内置默认声明。用户文件中的 `@meta` SHALL NOT 将其归入内置库 Root。

#### Scenario: 同名别名优先使用本 Root 的声明
- **WHEN** 用户文件没有同名局部类型，Workspace 和多个 Library 都定义同名全局别名
- **THEN** 各文件 SHALL 只联合本 Root 的同名别名
- **AND** 撤销本 Root 的全部同名别名后，查询 SHALL 联合其他可见用户 Root 的同名别名，所有用户 Root 均未命中时才回退到内置默认声明

#### Scenario: 同名类跨用户 Root 扩展
- **WHEN** 同一 Scope 的 Library 声明全局类 `Player` 的字段 `name`，Workspace 通过同名类声明增加字段 `score`
- **THEN** 两个 Root 中的类型引用 SHALL 均能读取这两个字段，定义查询 SHALL 指向各字段的贡献位置
- **AND** 撤销 Workspace 的扩展后，两个 Root 的新查询 SHALL 只保留 Library 的贡献

#### Scenario: 显式元数据函数与内置库同路径时的来源选择

- **GIVEN** 工作区或普通库的显式 `@meta` 文件为内置库表声明静态函数，函数由顶层无条件定义、固定键直接赋值或构造器初值给出
- **WHEN** 从项目读取全局路径或沿未改写的局部别名访问同一静态路径
- **THEN** LuaLS SHALL 优先使用唯一的项目函数。直接调用和稳定别名 SHALL 得到相同的参数、返回值、补全说明、定义和实现。别名也 SHALL 保留新增函数与未被覆盖的内置方法
- **AND** 引用和重命名 SHALL 按同一来源区分项目与内置实现，拒绝不完整的重命名。显式库表类型 SHALL 按类声明解析，具名字段和精确下标的显式契约 SHALL 保留优先级，内置库内部 SHALL NOT 引入项目函数
- **AND** 仅位于普通用户目录、动态写入、条件定义和已被重绑的接收者 SHALL NOT 取得这一优先级。同级冲突 SHALL 保留歧义，只有满足显式元数据重载合并条件的声明可组合
- **AND** 撤销覆盖或更改根目录身份后，之后的查询 SHALL 按新来源恢复对应的结果

#### Scenario: 标准库专属类型使用 Lua 前缀
- **WHEN** 标准库声明库表类型及库专属的类和别名
- **THEN** 这些类型 SHALL 使用 `Lua.` 前缀，例如 `Lua.StringLib`、`Lua.TableLib`、`Lua.MathLib`、`Lua.CoroutineLib` 和 `Lua.DebugLib`
- **AND** 运行时库表名称、VM 基础类型名称及通用全局工具类型名称 SHALL 保持不变
- **AND** 标准库 SHALL NOT 为已改名的 V3 专属类型自动注册旧名兼容别名，例如 `openmode`、`file*` 和 `osdate`

#### Scenario: 用户分别扩展字符串和标准库表
- **WHEN** 内置 `string` 的成员查找回退到 `Lua.StringLib`，项目为两者分别补充成员
- **THEN** 字符串实例 SHALL 能读取两处扩展及未覆盖的标准方法，库表 SHALL NOT 获得仅声明在字符串类型上的方法
- **AND** 同名声明字段 SHALL 优先使用较高优先级的贡献，撤销覆盖后 SHALL 恢复原有成员
- **AND** 标准库内部的类型引用 SHALL NOT 反向引入项目扩展

#### Scenario: 自定义加载函数复用内置模块类型
- **WHEN** 用户签名使用未被遮蔽的 `Lua.ModName` 和 `Lua.Module<T>`
- **THEN** 模块名编辑器查询和返回类型推断 SHALL 使用调用文件的模块解析上下文

#### Scenario: 用本次加载名解析模块导出的子模块
- **WHEN** 内置加载函数、自定义加载函数或显式类型注解通过 `Lua.Module<T>` 查询一个已确定名称的模块
- **THEN** 计算模块返回值时，入口文件顶层变长参数的第一项 SHALL 取本次传给 `lua.moduleReturn` 的名称。调用方 SHALL 能根据由该名称拼接出的子模块名获得字段类型、成员补全与定义跳转
- **AND** 同一入口经不同名称加载时 SHALL 分别求值，先后顺序、诊断和编辑查询 SHALL NOT 互相污染。子模块改动后 SHALL 更新依赖结果，循环加载 SHALL 仍受已有保护
- **AND** 直接查询入口文件、按文件路径加载、其他变长参数位置和嵌套函数自己的变长参数 SHALL NOT 采用该名称。没有确定名称时 SHALL NOT 根据文件路径猜测名称

#### Scenario: 文件加载函数复用路径与文件返回类型
- **WHEN** 标准库的 `dofile`、`loadfile` 或自定义加载函数通过签名声明文件路径参数
- **THEN** 路径补全、悬浮和跳转 SHALL 按调用文件的项目工作区查找文件
- **AND** `dofile` 和声明相同返回关系的自定义函数 SHALL 能从匹配文件推断返回类型。只有路径注解的函数 SHALL NOT 因路径匹配而自动获得文件返回类型

#### Scenario: 文件加载器复用完整返回值查询
- **GIVEN** 调用方的项目工作区能确定目标 Lua 源文件及其顶层返回值
- **WHEN** 元编程通过语言服务提供的接口查询文件返回类型
- **THEN** 语言服务 SHALL 按已有文件搜索顺序选取首个目标，从语义快照取得完整返回值序列，保留位置、数量和中间的空值。查询 SHALL NOT 执行目标文件或授予元编程额外的文件访问权限
- **AND** `dofile` 和声明相同关系的自定义函数 SHALL 能直接展开该序列。已有的首值查询 SHALL 保持单值语义
- **AND** 目标文件的后续返回值发生变化时，依赖它的查询 SHALL 更新，即使首个返回值没有变化

#### Scenario: 区分文件没有返回值与无法求值
- **WHEN** 别名通过 `lua.fileReturns` 请求目标文件的返回序列
- **THEN** 无返回值的主块 SHALL 给出空元组，显式返回一个空值 SHALL 保留一个槽位。末尾的调用 SHALL 按其返回序列展开
- **AND** 自定义加载器 SHALL 能通过 `Lua.FileReturns<T>` 复用相同的语义。动态路径、缺失文件或循环依赖 SHALL 保守回退为未知序列。旧的 `lua.fileReturn` 和 `Lua.FileReturn<T>` SHALL 仍只查询首值

#### Scenario: 加载结果与执行结果分别建模
- **WHEN** 调用 `loadfile` 加载文件
- **THEN** 成功分支 SHALL 返回可调用的函数，失败分支 SHALL 返回空值和字符串错误信息。对同次调用的首值判空后 SHALL 能收窄错误信息
- **AND** 调用成功加载的函数时 SHALL 取得与直接执行同一文件一致的可确定返回值序列
- **AND** 目标、环境或返回值无法确定时 SHALL 保守回退，不得将未知返回值视为确定的空序列

#### Scenario: 用户覆盖与标准库绑定隔离
- **WHEN** 用户重新定义 `Lua.ModName` 或 `Lua.Module<T>`
- **THEN** 标准库声明的 `require` 签名 SHALL 继续绑定标准库自身的模块类型，项目签名中的同名引用按项目可见层级选择

#### Scenario: 带标注的工厂声明具名类
- **WHEN** 局部变量直接由带 `@declareclass name` 的函数调用初始化，对应形参收到字符串字面量
- **THEN** VM SHALL 按调用位置的实际函数绑定和实参登记类名，引用可跳至该字面量，直接字段及冒号方法内的隐式接收者写入 SHALL 作为该类贡献
- **AND** 同名但无标注的函数、动态名称及撤销标注后的调用 SHALL NOT 产生隐式声明
- **AND** 同一变量已有同名显式声明时 SHALL 保留单一声明位置及其局部可见性

#### Scenario: 按类型参数登记类和父类
- **GIVEN** 函数用反引号模板从实参绑定类名类型参数，并用 `@declareclass T: Parent` 指定相应父类
- **WHEN** 局部初始化调用或独立调用语句提供静态字符串类名
- **THEN** VM SHALL 按被调用值的实际签名登记类。可追溯的跨文件转赋值和局部别名 SHALL 生效，同名普通函数、被遮蔽的签名及动态计算的类名 SHALL NOT 贡献声明
- **AND** 多次调用和同名手写声明 SHALL 合并可见父类。父类名实参 SHALL 按调用文件的可见性解析，固定父类和泛型父类模板 SHALL 按签名所在文件绑定
- **AND** 撤回调用、替换函数或移除注解后，查询 SHALL 只保留仍有效的声明。文件局部类的新增父类及类型补全 SHALL NOT 泄漏到其他文件
- **AND** 类型参数写法 SHALL 保留函数声明的返回值，仅显式返回该类型参数的首个返回槽表示原型。登记继承本身 SHALL NOT 产生返回值

#### Scenario: 工厂提供默认父类

- **WHEN** 工厂用形参名声明 `@declareclass name: Base` 且创建出的类在可见声明合并后没有显式父类
- **THEN** 该类 SHALL 继承工厂声明文件中可见的 `Base`，按普通继承规则处理类型兼容、字段访问、补全、跳转和签名
- **AND** 调用文件的同名局部类 SHALL NOT 改变父类绑定。受保护成员对派生类可见，普通外部实例无权访问

#### Scenario: 显式父类优先于工厂默认父类

- **WHEN** 工厂用形参名提供默认父类，同名类任一可见声明指定了父类
- **THEN** 显式继承链 SHALL 取代工厂默认父类，工厂同组字段仍然有效
- **AND** 撤销显式继承后 SHALL 恢复默认父类，撤销工厂的默认父类后 SHALL 清除其贡献

#### Scenario: 工厂声明私有字段
- **WHEN** `@declareclass` 后跟同组 `@field private` 声明
- **THEN** 每个创建的类 SHALL 获得该字段，在类声明所在文件补全并可定位到工厂字段声明
- **AND** 外部文件的实例补全 SHALL NOT 公开该私有字段，公开字段仍可用

#### Scenario: 工厂注入字段引用类名形参的泛型
- **WHEN** 同一工厂以字符串字面量创建两个类，类名形参使用直接的反引号泛型模板，注入字段类型引用该泛型
- **THEN** 字段中的泛型 SHALL 分别绑定到对应类及其合并成员，不得泄漏到另一类
- **AND** 索引表中函数参数引用该泛型时 SHALL 保留接收者类型和括号内的全部返回槽

### Requirement: 字符串不因内容与类名相同而满足实例类型

赋值、传参和返回值检查 SHALL 按普通字符串相容规则处理类名字符串，SHALL NOT 仅因字符串内容与类名相同就将它视为该类实例。

#### Scenario: 普通形参要求类实例
- **GIVEN** 已声明类 `Player`，函数形参要求 `Player` 实例
- **WHEN** 传入字符串 `'Player'`
- **THEN** 即使该类没有声明字段，检查也 SHALL 在实参处报告 `param-type-mismatch`
- **AND** 传入该类实例，或将形参改为 `Player | string` 后传入同一字符串，检查 SHALL 通过

#### Scenario: 按名称推断返回类型
- **GIVEN** 已声明类 `Player`，函数以反引号泛型形参接收类型名，返回类型为该泛型参数
- **WHEN** 传入字符串 `'Player'`
- **THEN** 参数检查 SHALL 接受该字符串，返回类型 SHALL 推断为 `Player`
- **AND** 实参自身的类型 SHALL 保持为字符串字面量类型

### Requirement: 类型声明与引用的悬浮

语言服务 SHALL 在类名和别名的声明与引用上显示类型信息和可用的声明说明。悬浮范围 SHALL 限于对应名称。类字段沿用现有的合并、排序和分级预览规则，枚举声明保留枚举标识。

#### Scenario: 泛型声明与实例

- **WHEN** 用户悬浮于泛型类型的名称
- **THEN** 声明处 SHALL 显示形参及其约束，引用处可求值时 SHALL 按实际类型参数展示结果
- **AND** 无法展开时 SHALL 保留声明签名。元编程实现正文 SHALL NOT 作为说明展示

#### Scenario: 内置工具的本地化说明

- **WHEN** 用户查看全局或 `Lua.` 前缀的内置工具别名
- **THEN** 声明和引用 SHALL 显示相同的用途说明和简短示例。示例 SHALL 使用标记为 `lua` 的 Markdown 代码块，用注释说明用法或结果。生成的中文和英文工具库 SHALL 各用相应的语言

### Requirement: 类型重命名支持带点的名称

类和别名重命名 SHALL 允许以点分隔的非空标识符，按完整名称检查冲突和绑定。普通 Lua 变量和字段的重命名 SHALL 继续要求单个合法标识符。

#### Scenario: 从声明或引用重命名带点的类名

- **WHEN** 从声明、继承、工厂默认父类或参数类型处将 `Class.Registered` 重命名为 `Class.Object`
- **THEN** 编辑范围 SHALL 覆盖同一绑定的完整类型名，排除同前缀的其他类型和普通字符串
- **AND** 新名称包含空段、非法标识符或与已有类型重名时 SHALL 拒绝编辑

### Requirement: 项目类型名只允许静态注册

项目类型名 SHALL 来自源码或 meta 文件中可静态收集的声明。元编程 SHALL 能根据类型参数按需构造结果类型，SHALL NOT 将类型参数、资源内容或求值结果中的名称动态注册为项目类型名。

#### Scenario: 按名称参数推导字段不引入同名声明
- **WHEN** 项目没有声明 `User`，用户定义的泛型别名以字符串字面量类型 `'User'` 为参数，从资源中推导字段
- **THEN** 该次实例化 SHALL 提供推导出的字段
- **AND** 在实例化之前和之后查询普通类型名 `User`，均 SHALL 保留未声明名称的行为

#### Scenario: 显式别名公开动态求值的类型
- **WHEN** meta 文件声明全局别名 `User`，指向按表名从资源中推导字段的泛型别名实例
- **THEN** 其他可见文件 SHALL 能直接通过 `User` 读取推导出的字段，无需预先查询该实例
- **AND** 撤销唯一的 `User` 声明后，再次求值该实例 SHALL NOT 恢复该名称的声明
