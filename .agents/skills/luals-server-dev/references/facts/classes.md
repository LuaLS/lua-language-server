# 事实台账：类字段（`---@class` 绑定值的字段集）

格式同 `narrowing.md`：断言 / 证据 / 代码 / 状态。

## 同文件类表别名和泛型实参（2027-01-02）

- 断言：保留原表身份的局部别名和直接转发结果可看到类名与字段。另一形参使用相同裸泛型时，补全和字段跳转可从前后任一侧的类表确定声明。
- 反例：别名不能访问继承而来的私有成员，配置表不能填写私有成员。别名重绑后只提示新表的字段。完整调用中不相容的输入仍按原规则推断。
- 证据：`test/feature/completion-key.lua`、`test/feature/constructor-fields.lua`、`test/feature/hover/types.lua`、`test/feature/diagnostic/member-names.lua`。[#911](https://github.com/LuaLS/lua-language-server/issues/911) 的四个空表位置均只给出相应类声明的两个字段。
- 代码：`script/vm/constructor-fields.lua`、`script/vm/field-receiver.lua`、`script/vm/member-access.lua`、`script/vm/signature-overload.lua`、`script/feature/hover/providers.lua`。

## 类预览与包内权限（2026-12-30）

- 断言：类名、类表和隐式接收者的悬浮不展示其他文件中仅允许包内访问的字段或方法。
- 反例：本文件的包内成员和子类可访问的受保护成员不受影响。组合权限按并集判断。
- 证据：`test/feature/hover/package.lua`。DM44 服务端的 `ClientManager` 继承了另一文件的包内字段，旧预览可见 `__buildKeyMap`，修复后隐藏该名称，保留有受保护权限的 `__getter`。

## 跨文件调用全局类表的别名（2026-12-28）

- 断言：全局名引用已有类表，随后给原表添加方法。从另一文件通过别名调用时能按实参推断泛型，未传实参使用默认值，显式类型不被原表的类覆盖。修改默认值后旧调用方读到新结果。
- 反例：别名重新绑定普通表后能读到新字段，不能再使用旧类的构造签名。只有成员可见并不能证明表的调用签名仍然可用。
- 证据：`test/vm/generic-class-call.lua`、`test/feature/generic-class-call.lua`。SMBX2 的 `Animation` 是 `Effect` 的别名，移除覆盖它的重复构造函数后，修复前可以查找 `count` 但不能直接获得构造签名。
- 代码：`script/vm/environment-field.lua`、`script/vm/generic-class-call.lua`。

## 闭包改写后的类表别名（2026-12-28）

- 断言：调用可能改写局部别名的闭包后，经别名写字段会使类路径查询遇到不确定来源。查询同文件显式实例的方法仍返回恰好一条异步调用提示。
- 反例：可选下标不跳过布尔假值。将不确定来源当成数组读取会在类路径索引阶段抛出异常。
- 证据：`test/feature/module-class.lua`。
- 代码：`script/vm/class-initializer.lua`、`script/vm/flow-read.lua`。

## 继承数组的类保留成员和数组元素类型（2026-12-28）

- 断言：直接、别名和泛型继承字符串数组时，实例与构造式都能补全具名字段，正整数常量和动态整数读回字符串，写入不相容值报告 `type-assign-mismatch`。
- 反例：零、负数和小数不套用元素类型，动态数字没有确定命中元素时不报赋值错误，删除元素不报错。精确键只覆盖自身，显式数字索引优先，冲突的数组父类保留不确定结果。
- 证据：`test/feature/class-index.lua`。
- 代码：`script/vm/class-field.lua`、`script/vm/field-key.lua`、`script/vm/field.lua`。

## 子类构造器键遮挡父类写入（2026-12-27）

- 断言：普通子类构造器中的具名键及固定字符串键，可以遮挡父类的同名方法和常量写入。再派生一层后，取值、补全与定义仍选子类。
- 反例：同类后续定义的方法仍覆盖构造器初值。删除键后恢复父类方法，重新发布又恢复子类。宽泛索引在子类已有同名键时有效，缺键时仍可命中继承的方法。
- 证据：`test/vm/class-order.lua`、`test/feature/definition/method.lua` 和 [语言服务器对照](../../../../docs/v4-meta-audit.md#子类构造器键遮挡父类写入)。
- 代码：`script/vm/class-field.lua`。
- 状态：已验证。

## 同一公开类的多处方法实现与字段引用过滤（2026-12-27）

- 断言：同一公开类的多个同级方法实现可以同时导航。局部子类原表和稳定别名可定位缺失键对应的父类实现。查字段引用关闭包含声明时只列出读取和调用。
- 反例：无注解同名表的方法不能仅凭全局名称变成类实例的方法。父类被覆盖、低优先级来源、其他类、改绑或显式转换不能混入。字段作为更长写入路径的接收者时仍然是读取。
- 证据：`test/vm/shared-field.lua`、`test/feature/implementation/init.lua`、`test/feature/references/init.lua`、`test/feature/references/field.lua`、[Umbrella 导航复测](../../../../docs/v4-meta-audit.md#同一公开类的多处方法实现与字段引用过滤)。
- 代码：`script/vm/class-field.lua`、`script/vm/field.lua`、`script/vm/global-preference.lua`、`script/vm/global-alias.lua`、`script/feature/references.lua`。
- 状态：已验证。

## 局部类表挂接的子表和方法（2026-12-27）

- 断言：顶层稳定局部表的静态字段可以引用另一个已声明的局部类表。父类字段和子类实例能查询后续方法。普通表在挂接前后定义的静态成员均保留值和位置，外部通过原表及其别名写入保持共享。
- 反例：父表、子表或路径可能被替换时，不能把后续方法归入旧类。显式约束保持优先。读取不能提前看到当前作用域的未来写入。类名与路径同名不能替代绑定。
- 证据：`test/vm/class-table.lua`、`test/vm/module-table.lua`、[Luvit、DirectWrite 和 HC 对照](../../../../docs/v4-meta-audit.md#局部类表挂接的子表和方法)。
- 代码：`script/vm/class-initializer.lua`、`script/vm/class-table.lua`、`script/vm/class-field.lua`、`script/vm/field.lua`、`script/vm/vm.lua`。
- 状态：已验证。

## 重载函数字段的导航（2026-12-26）

- 断言：同组及继承的函数字段参与重载后，声明跳转覆盖各字段名，定义跳转额外保留实现，转到实现仍只列出实际方法。
- 证据：`test/feature/definition/method.lua` 核对两个文件、三种读取写法、撤回子类声明、无实现、别名、私有父类、普通字段遮蔽和写入。
- 实测：三个包 36 组事件字段的具体事件名声明位置从 28 处恢复到 481 处。每组恰有一个实现位置。
- 代码：`script/vm/class-field.lua`。
- 状态：已验证。

## 具名方法与宽泛索引（2026-12-26）

- 断言：固定字符串键已有确定的方法时，读取、补全和定义采用该方法，宽泛索引用于其余键。显式具名字段和精确键仍然优先。
- 证据：`test/vm/class-order.lua` 覆盖继承、定义来源、精确键、同名显式字段、条件写入、替换和改名。`test/feature/partial-signature.lua` 核对声明前后的原型读取及实例签名。`test/feature/diagnostic/signature-pack.lua` 对照点号、冒号和固定下标调用的参数诊断。
- 反例：未知键仍按索引读取。普通赋值、被非方法值覆盖的写入和条件写入不能据此替代索引。
- 实测：Umbrella 稳定版 754 个类中，9,475 个去重方法名由全部显示普通字段变为 9,460 个有可调用补全。其余 15 个均有明确同名 `any` 字段，12 个在本类，3 个在父类。
- 代码：`script/vm/class-field.lua`。
- 状态：已验证。

## 父类缺失时保留本类方法（2026-12-26）

- 断言：父类不可解析时，当前类顶层无条件定义的点号、冒号方法仍能提供类型、补全与定义，实参检查保留类的泛型绑定。
- 证据：`test/vm/class-order.lua` 先缺少父类，再补上并移除，确认本类方法始终可查，继承字段随之更新。`test/feature/diagnostic/signature-pack.lua` 验证已知方法的实参、返回值和未知调用。
- 反例：条件、内层函数、非方法写入和被普通赋值覆盖的方法不能据此取得类型、补全和定义。私有方法对外仍报告不可见。
- 实测：缩减 Umbrella 依赖后，两个列表的 `get` 都能跳到本类，六组结果保持元素类型，十二处错误使用全部报告。
- 代码：`script/vm/class-field.lua`。
- 状态：成立。

## 异文件共享子表的方法与模块返回的全局类（2026-12-26）

- 断言：同一路径下的类可以从其他文件取得方法。模块直接返回稳定的全局类表时保留显式字段与初始化项。
- 证据：`test/vm/shared-field.lua` 核对三文件的点号、冒号方法以及多层路径、定义、补全、撤回和重新发布。`test/vm/class-table.lua` 核对返回类名、字符串字段和整数初始化值，同级构造函数覆盖子表后仍可见。
- 反例：局部同名表、私有环境、动态键、父表重绑与晚初始化不能把其他对象的方法并给原类。兄弟路径的冲突不会抹掉本路径，精确类仍只接收允许的成员。模块返回重绑的新表不能继承原类字段。
- 实测：luastg-flux 的 ImGui 目录中，`ListBox` 在五种接收者上均返回布尔值和整数。经 `require` 读取版本号得到字符串。定义落到两处重载和一处实现，错误标签和拼错的方法仍报告。
- 代码：`script/vm/class-initializer.lua`、`script/vm/ast.lua`、`script/vm/declarations.lua`、`script/vm/vm.lua`、`script/vm/semantic.lua`。
- 状态：成立。

## 表构造式字段上的类型注解（2026-12-26）

- 断言：具名字段和固定字符串下标字段的 `@type` 为读取和赋值检查提供声明。类绑定表与实例能读到同一字段类型，重新发布后均能读到更新。模块导出表的写入按展开别名后的字段来源检查。
- 反例：错误初值、后续错误写入、错误的调用参数和函数体返回值仍报告不相容。末尾调用展开的第二个返回值不会套用第一个值的注解。
- 实测：在 `6484e29d7` 上，TTSLua 的 `Info.lua` 被另一文件调用时漏掉两处错误传参和两处错误赋值。修复后均报告。初始化为空表的字符串字典按键读取后可返回字符串，返回整数的签名仍报错。
- 证据：`test/vm/table-annotations.lua`、`test/feature/diagnostic-vm.lua`。
- 代码：`script/vm/table.lua`、`script/vm/field.lua`、`script/vm/class-field.lua`、`script/vm/class-initializer.lua`、`script/feature/diagnostic/providers/assign-type-mismatch.lua`。
- 状态：成立。

## 全局类继承和子表类的实例方法（2026-12-26）

- 断言：全局子类直接初始化为表后，追加无关字段不会让异文件丢失继承方法。显式覆盖仍优先。全局子表绑定类后，变量类型和函数返回类型都能从该类取得方法、签名、定义与补全。
- 反例：拼错的继承方法仍缺失。全局类表的根在另一文件初始化时，当前文件在子表初始化前仍报告缺失，初始化后可读。替换根或子表、条件覆盖、动态键覆盖及使用私有环境后，方法不会登记到原类。
- 实测：`f6201daf6` 上两例状态都是 `missing`。修复后分别得到 `integer` 和 `string`，覆盖基类方法后得到 `boolean`。umbrella-unstable 的 15 条 `derive` 和 ftl-hyperspace 的 2 条 `GetShipManager` 缺失消失。
- 证据：`test/vm/shared-field.lua`。
- 代码：`script/vm/field.lua`、`script/vm/class-initializer.lua`、`script/vm/ast.lua`。
- 状态：成立。

## 共享字段以局部类为默认值（2026-12-25）

- 断言：跨文件对子字段的写入不覆盖同路径默认的稳定局部类。根表已有该字段或同文件更早给该路径赋值时，读点保留已有值。
- 证据：`test/vm/global-class.lua` 中追加成员存在时，修复前读到 `nil`，修复后为 `integer`。根表初值 42、不同路径上的 7 和同文件初值 18 均保留。撤回补写后相应字段消失，重新发布后恢复；局部类重绑后不再借用原类字段。
- 代码：`script/vm/environment-field.lua`、`script/vm/global-preference.lua`。
- 状态：成立。

## 函数内引用稍后定义的全局表方法（2026-12-25）

- 断言：默认共享环境中，函数通过固定路径读取同文件稍后定义的唯一顶层方法时，可以取得其签名和返回类型。其他文件只写入兄弟字段不影响该结论。
- 证据：`test/vm/global-class.lua` 中调用结果在其他文件增加和撤回同路径定义时依次为 `string`、`integer`、`string`。顶层立即读取、局部遮蔽、私有环境、条件和循环定义、多次写入、父表重绑、不同路径均不借用该方法。`test/feature/diagnostic-vm.lua` 中点号和冒号调用均能检查实参。
- 实测：DM44 服务端 `client/client.lua` 第 129 行的 `current` 从 `nil` 恢复为返回 `Client` 的函数，链式调用的 `login` 从 `any` 恢复为七参数方法。单独读取父表仍只有当时可见的 `GMMap`。在四文件副本中传入布尔值时恢复一条 `type-param-mismatch`。
- 代码：`script/vm/ast.lua`、`script/vm/field.lua`、`script/vm/field-key.lua`、`script/vm/environment-field.lua`。
- 状态：成立。

## 共享表补默认值后的跨文件成员（2026-12-25）

- 断言：共享字段用自身旧值或默认表、工厂结果初始化时，其他文件可按显式类声明读取方法。已有普通记录可继续合并子字段，未覆盖的可选字段和其他导出路径保持原状。
- 证据：`test/vm/global-class.lua` 覆盖等价下标、不同路径、声明文件与调用文件、无类注解但已有记录、嵌套写入、冲突及撤回。`test/feature/diagnostic/nil-field.lua` 覆盖模块导出后通过另一引用补方法。把别名展开所得的匿名记录也当作完整记录时，会误报缺少 `find`。
- 实测：DM44 服务端 `client/client.lua` 第 269 行初始化 `ac.client`，另一文件补写 `GMMap`。修复后 `login.lua` 第 82 行的 `currentClient` 为 `Client`，`rpc/core.lua` 第 107 行的 `getByPlayerID` 返回 `Client | nil`。副本中分别补写无关字段和 `GMMap`，两条故意传错参数的警告均由零条恢复为两条。
- 边界：没有显式子类声明且读不到旧记录时，默认值左侧仍可能无法求值。初始化之前的同文件引用不在本次合并范围内。
- 代码：`script/vm/environment-field.lua`、`script/vm/field-key.lua`、`script/vm/field.lua`。
- 状态：成立。

## 冒号方法定义处的接收者（2026-12-25）

- 断言：先声明局部变量，在闭包内赋为表再定义冒号方法，隐式 `self` 不应继承外层变量最初的空值。方法内按原名读取外层变量仍按闭包规则求值。
- 证据：`test/vm/narrowing.lua` 中先后在两张表上定义方法，嵌套闭包和后一个方法分别读到整数 1 和字符串 second。方法内重绑参数前后分别读到 second 和整数 3。`test/feature/diagnostic/nil-field.lua` 中延迟初始化的读点由两条判空警告降至零。显式可空参数、条件置空、两种变量交错赋值与闭包写入保留对应位置的检查。
- 实测：DM44 服务端 `gamePlay2/lib/EquipEvilsoulTransaction.lua` 第 119 行，方法名左侧的变量为 `any`，隐式参数从 `nil | any` 变为 `any`。第 154、155 行的字段判空属于闭包写入外层变量的独立问题。
- 代码：`script/vm/ast.lua`、`script/vm/flow-read.lua`、`script/vm/semantic.lua`。
- 状态：成立。

## 普通模块表的方法与全局表的类来源（2026-12-25）

- 断言：普通表在主块中读取固定常量后，稍后定义的模块方法仍可取得其他方法的签名。传入全局表时，只恢复该全局名的类。
- 证据：`test/feature/diagnostic-vm.lua` 中，构造反向查找表不再导致未定义字段，传给后定义方法的错误参数仍报告。直接调用、传递整表、动态取方法及经包装方法提前调用仍报告未定义字段。
- 反例：`test/vm/global-class.lua` 在同一文件和不同文件中检查根表与两个字段类型，交换写入顺序及追加普通字段后结果不变。根表不能传给需要子字段类型的参数，实际子字段可以。
- 代码：`script/vm/flow-call-writes.lua`、`script/vm/type.lua`。
- 状态：DM44 服务端 `s2c_server.lua` 第 141 行恢复 `unbind`。独立对照中传入 `ctx` 可匹配 `CTX`，不能匹配 `CTX.Redis`。

## 类与具名记录的交集（2026-12-25）

- 断言：两侧顺序不影响结果。附加字段属于交集，原类和其他实例不变。继承字段和泛型形参先按类实例解析再求交。
- 证据：`test/vm/return-fields.lua` 验证可空的继承字段与同一非空类求交、类方法返回类型、补全、子类型方向和冲突字段。`test/feature/diagnostic-vm.lua` 验证同名字段和新增字段都按交集检查赋值。
- 反例：没有必填 `id` 的原类不能作为细化后的类型。字符串字段与整数求交得到 `never`。
- 代码：`script/vm/annotation.lua`、`script/vm/type.lua`、`script/vm/class-field.lua`、`script/vm/field.lua`。
- 状态：DM44 副本中仅把返回注解改成类与记录的交集，调用点由求值失败恢复到具体类、字段和方法签名。

## 泛型别名返回未注解的表（2026-12-25）

- 断言：元编程别名原样返回类型参数或提供字段回退时，同文件未注解的原表可追加方法。局部别名与闭包可读取已写入的方法，重绑及另一次调用不继承写入。实参或接收变量上的显式记录仍拒绝未声明字段。
- 证据：`test/vm/signature-writes.lua` 的 Keep、自定义元表和独立后备表用例覆盖读取、返回类型、补全和隔离。`test/feature/diagnostic-vm.lua` 的 Identity 用例仅保留两处显式记录的写入诊断，动态下标清空用例仍保留两条空值诊断。
- 代码：`script/vm/semantic.lua`、`script/vm/signature-writes.lua`、`script/vm/field.lua`。
- 状态：DM44 服务端 `hook.lua` 第 45、146 行恢复函数签名，返回点显示五个方法。

## 局部类表直接导出到全局（2026-12-25）

- 断言：顶层未重绑的公开类表赋给全局后，跨文件调用保留方法、签名和返回值，其他文件追加字段不影响方法。重绑、条件导出、后续覆盖、显式目标类型和文件局部类不沿用这条规则。
- 证据：`test/vm/global-class.lua` 的 Store 用例覆盖普通读点、显式环境、增删其他文件的字段和缺失成员。`test/feature/hover.lua` 的 PublicStore 用例核对赋值处、外部悬浮与补全。
- 代码：`script/vm/class-initializer.lua`、`script/vm/ast.lua`、`script/vm/environment-field.lua`、`script/vm/field.lua`。
- 状态：DM44 服务端 Insiders 的三个导出全局均显示类名，跨文件的 GetSeat、Add、AddCount 均显示方法签名。

## 从初始化方法向继承回调转发参数（2026-12-24）

- 断言：`__init` 决定对外构造参数。继承回调通过 `ParamsOf` 从同一类的方法取得形参，回调在前、方法在后也能得到类型。方法的隐式接收者占首项，显式接收者不重复。继承回调取第二项至末尾，转发可选参数和变参。
- 证据：`test/vm/callable-instance.lua` 覆盖首读、重新发布、循环依赖、可选参数、变参和重载。`test/vm/custom-node.lua` 对比无签名、空形参列表与变参下标。`test/feature/class-factory.lua` 使用实际类库，通过跨文件转赋值核对回调参数悬浮。
- 代码：`meta/template/tools.lua`、`script/vm/custom-node.lua`、`script/vm/signature-pack.lua`、`script/vm/signature-context.lua`。
- 状态：DM44 客户端 Insiders 实测回调内 `parent` 为 `UI`，`unit` 为 `NpcActor`，`fixedHeight` 为 `number | nil`，`prefabName` 为 `string | nil`。

## 类型参数与独立调用声明类（2026-12-24）

- 断言：局部初始化与独立调用都按实际签名解析 `@declareclass T: Parent`。跨文件转赋值和局部别名可以贡献父类，父类名实参使用调用文件的可见类型。普通同名函数、动态名字及仅作其他参数的字符串不产生类声明。
- 证据：`test/vm/class-factory.lua` 中 `ShopPanel` 合并三条声明，`MixedPanel` 同时保留手写和调用声明的父类。父类字段改为数字时子类读取随之变化。撤销注解或更换转赋值目标后原继承消失。`test/feature/class-factory.lua` 通过真实类库的转赋值验证继承字段的悬浮、补全和定义位置。
- 代码：`script/vm/declarations.lua`、`script/vm/class-factory.lua`、`script/vm/type-visibility.lua`。
- 状态：已通过 VM 和 feature 类工厂套件。

## 前向声明的局部类表（2026-12-24）

- 断言：先声明局部变量，再在顶层唯一一次用带类注解的工厂调用初始化，能从实例找到随后定义的方法和隐式接收者字段。同名类型或可空类型注解得到相同结果。
- 证据：`test/feature/class-factory.lua` 的 `DeferredService` 通过方法和字段的定义查询，修改前方法查询返回零个位置。
- 反例：已有初值、条件赋值、重复赋值、同名局部遮蔽和赋值前的成员写入均不能给目标类添加该成员。
- 代码：`script/vm/ast.lua`。

## 共享全局表成员上的类声明（2026-12-24）

- `test/vm/global-class.lua` 在一个文件中给全局表成员声明 Options，分别用表构造器和工厂调用初始化。另一文件读取可选的 threads 字段时，类型为 `integer | nil`，状态为 `found`。增加和撤回对同级字段的外部写入后，结果不变。
- 将声明文件替换为不带类声明的空表赋值后，同一读点重新求值得到 `nil`。修复前，仅用表构造器初始化时，第一次读取就只得到 `nil`。
- `script/vm/environment-field.lua` 的 `sharedMemberValue` 在跨文件求值时读取赋值目标绑定的类。用例已通过。

## 表身份与同名字段（2026-12-23）

- `test/feature/hover/flow.lua` 中，原先写入回调参数表的动态键后，模块方法调用结果显示为 `any`。修复后结果为 Config，随后写入参数表的同名字段仍可读到方法。
- `test/vm/field-key.lua` 覆盖直接写入、别名重绑及分支合流。一个分支指向目标表、另一个指向参数表时，读点保留 1 和 2。仅修改无关表时只保留 1。`test/vm/evaluation.lua` 中给另一变量写入同名数字下标后原表仍返回 100。
- `test/vm/function-context.lua` 中，其他对象覆盖同名方法时，继承方法的回调参数为 Child。经 Child 的别名替换方法时，参数回到 `any`。`test/feature/diagnostic-vm.lua` 覆盖同一局部环境中裸名和显式环境字段的写入。

## 跨文件替换导出类的成员（2026-12-23）

- `test/vm/global-preference.lua` 中，另一文件替换方法后，原先读取整个子表无法完成求值。修复后类名仍为 Players，被替换方法返回 2，其他导出路径仍返回 1。撤回写入后恢复 1。具名子类、标注类的工厂返回值、数字和布尔键同时保留。
- `test/feature/diagnostic/nil-field.lua` 中，替换导入模块的一个方法，原先另两个方法提供默认值后都报可空。修复后只在返回值声明为可空的方法上保留警告。

## 实例读取及继承重载的接收者（2026-12-23）

- `test/feature/diagnostic-vm.lua` 核对独立元表用具名键或方括号字符串键指向局部方法表。隐式接收者允许实例提供字段，直接读方法表、同名的其他局部表和显式类仍报告缺失。
- 同一套件核对子类以自身调用基类事件重载。原本会把父类的接收者反向传给子类检查。将接收者绑定到同一实例后通过，无关类、字段冲突及独立回调的参数不兼容仍报告。

## 类身份和字段访问方向（2026-12-15）

- 断言：整数派生类可以沿继承链用作父类或整数，不接受反向赋值和兄弟类型。非 shape 类的类型实参参与比较。读取和写入声明分别继承，只读声明会截断继承来的写入能力。
- 证据：`test/vm/type-compatibility.lua` 的 PlayerId、PlayerTag、DogReader 和 DogWriter，`test/feature/diagnostic-vm.lua` 的 Timeout、Locked 和 Child。`test/vm/class-factory.lua` 比较 Example 的原型和实例。
- 代码：`script/vm/class-identity.lua`、`script/vm/class-field.lua`、`script/vm/type.lua`。
- 状态：定向测试通过。

## 自举中的全局类导航（2026-12-12）

- 断言：悬浮按光标所在的标识符展示。全局变量有直接声明时，成员写入不会成为根变量的定义。跨文件静态路径按根名和各级键匹配。同文件重写父表后，旧初始化项失效。同深度存在多个外部来源时不按遍历顺序猜测。局部遮蔽和非共享环境不借用全局结果。
- 断言：导航可以查询唯一写入、表构造中单个具名字段的类型及其来源，再沿接收者的类或模块类型查询方法。部分初始化值只用于导航，不能写回普通求值缓存。全局类预览合并显式声明、初始化项及跨文件方法，单个未解析成员显示 any。多处直接赋值只有显式声明类型一致时才采用共同类型。同组诊断指令保留前置类型注解。
- 证据：`test/feature/definition/init.lua` 的 Registry、Configuration、Service 和 Channel 用例覆盖定义范围、悬浮、重绑、遮蔽和类型冲突。`test/feature/hover.lua` 的 GlobalConfig 分别点选根和字段。实机从 `main.lua` 第 12 行三个标识符分别跳转到 `script/luals.lua` 第 12 行、`script/runtime/make-args.lua` 第 6 行和第 52 行。
- 代码：`script/vm/ast.lua` 的 getGlobalFieldSource、getDefinitions 和 getClassTypeDeclaration，`script/vm/field.lua` 的 evaluateForNavigation，以及 `script/feature/hover/providers.lua` 的展示分派。
- 状态：成立。自项目 308 份源码快照，test-project 诊断 22.012 秒，0 Error、0 Warning、0 Information、70 Hint。

## 工厂结果未知时的同文件类成员读取

- 断言：主块局部变量以调用初始化，有显式公开类声明且绑定稳定。全局工厂冲突或局部工厂为 `any` 时，同文件内点号、冒号调用仍保留方法参数、结果和定义。
- 证据：`test/feature/class-factory.lua` 的 `LocalService` 检查悬浮、补全、跳转和错误实参，`KnownResult` 保留工厂所声明的记录字段。实机对照见[诊断记录](../../../../docs/diagnostic-history.md#同文件内的类工厂成员)。
- 反例：重绑后不恢复原类，见 `test/feature/definition/init.lua` 的 `FactoryExport`。工厂名字不参与判断。
- 代码：`script/vm/global-preference.lua`、`script/vm/semantic.lua`。
- 状态：成立。

## 局部类表的字段读取与模块导出

- 断言：原表和别名在绑定所在函数内按显式字段声明读取。闭包从声明类型开始，只用本函数内的条件和写入收窄。模块导出原表得到类类型，保留可解析的额外成员和来源。重绑新表不继承原声明。
- 证据：`test/vm/cache.lua` 的 Bound、`test/feature/definition/init.lua` 的 ExportContract 和 `test/vm/evaluation.lua` 的 EventSink。
- 代码：`script/vm/ast.lua` 索引初始化表，`script/vm/field.lua` 区分声明、原始字段和模块导出，`script/vm/semantic.lua` 在所属函数内跳过字段收窄。
- 状态：成立（2026-12-12）。

## 类字段写入的类型注解

- 断言：类实例读到带显式类型的类字段写入时，按注解求值。初始化为 nil 的惰性字段仍保留声明的读取类型。
- 证据：`test/feature/diagnostic-vm.lua` 的 LazyFields 用例，以及项目扫描中的 Document.words 和 Document.positionConverter。
- 代码：`script/vm/field.lua` 的字段分派和 `script/vm/class-field.lua` 的类字段写入求值。
- 状态：成立（2026-12-12）。

## 类型声明与引用的悬浮（2026-12-22）

- 断言：类名与别名声明可以悬浮，选区不包含属性、泛型参数和父类。泛型引用按实参展开，约束不满足时展示声明签名。枚举保留专用标签，普通字段名不会误认成别名。
- 证据：`test/feature/hover/types.lua` 覆盖带点的类名、默认父类、参数、泛型和工具库的中英文说明。原模板与生成文件都逐项验证别名说明、带注释的 Lua 示例及其悬浮渲染，示例由解析器检查。`test/feature/hover.lua` 对照普通别名 Plain 和枚举 Values、Keys、Pending。
- 代码：`script/feature/hover.lua`、`script/feature/hover/providers.lua` 和 `script/feature/documentation.lua`。
- 状态：定向测试通过。Insiders 的 utility 会话已核对 Class.Object 的声明与使用处、Class.Instance 的别名声明和 Lua.Constructor 的中文说明。

## VM 类字段枚举（悬浮用）

- 断言：`VM:getClassFieldViews` 按类声明顺序列出具名字段，合并 `---@field`、`---@class X: { ... }` 基表与继承链，泛型实参按声明绑定；任一声明无法枚举时返回 nil，调用方不再展示类条目。注解类型名与类值悬浮据此追加 `(class) Name { field: type, }` 条目。
- 证据：`test/feature/hover.lua` 的 `(class) A`、`(class) C { field: any }` 与 `(class) Child { name, id }` 用例。
- 代码：`script/vm/class-field.lua` 的 `classFieldNames`、`getClassFieldViews` 与 `script/vm/field.lua` 的 `VM:getClassFieldViews`；`script/feature/hover/providers.lua` 的 `pushClassView` 与 `cat-name` 悬浮入口。
- 状态：成立；类值悬浮合并初始化表字段见下条，`(alias)` 条目由注解类型名悬浮提供。

## VM 无初值局部的 `---@class` 声明类型

- 断言：`---@class C` 注解组紧跟的、没有初值的 `local x` 声明按类类型求值（`local x: C` 加 `(class)` 条目）；有初值的局部变量保留可确定的初始化值。工厂结果未知、显式字段读取和模块导出规则见上文。
- 证据：`test/feature/hover.lua` 的 `---@class Class` + `---@field` + `local t` 用例；`test/vm/type-value.lua` 的类加字面量表用例保持通过。
- 代码：`script/vm/ast.lua` 的 `bindBlock` 在注解组内记录 `class` 注解并写入 `graph.declaredTypes`；`script/vm/annotation.lua` 的 `evaluateType` 接受 `class` 节点。
- 状态：成立（2026-12-03）。

## VM 带初值局部的 `---@class` 悬浮合并

- 断言：`---@class C` 组内的带初值 `local x` 悬浮时类型显示为 `C`，`(class)` 条目先列类声明字段，再合并初始化表里的字面量字段（同名以类声明为准）；内部仍保留原表身份。
- 证据：`test/feature/hover.lua` 的 `local x = { b = 1 }` 与 `@field a number` 合并用例；`test/vm/type-value.lua` 类加字面量表用例保持通过。
- 代码：`script/vm/ast.lua` 的 `graph.classTypes` 记录声明到类注解；`script/feature/hover.lua` 的 `pushDeclaredClassView`。
- 状态：成立（2026-12-03）。

## F1 `---@class` 绑定值推断出的字段：读取可见，但不是赋值要求

- 断言：
  1. `---@class X` + `local x = <值>` 的**字面量字段**属于 X 的字段集；值经**调用返回**时
     （`local x = setmetatable({ field = ... }, ...)`，编码器可能包一层 `Node.Select`）同样算。
     以 X 为类型的方法体 `self.field`、或该变量 `x.field` 读取，都不该报 `undefined-field`。
  2. 目标是 `---@class` 标注（`variable.classes` 非空）时，赋值检查只按 `---@field` 与继承字段比对；
     由绑定值推断出来的字段**不是**赋值要求 —— 否则「同名类多次声明、各自绑定部分字段」的
     装配写法会互相要求对方缺的字段。
- 证据：
  - 历史基线 `688e8c889` 的 `test/project/repro/class-table-fields.lua` —— 目标工程 `plugins/ffi/init.lua` 的形状
    （同名 `---@class` 两次 + 第二次经 `setmetatable({...}, { __index = builder })`），修前
    `self.globalAsts` / `b.globalAsts` / `b.cacheEnums` 误报未定义字段，且两次绑定互相报
    `assign-type-mismatch`；现在整个文件 0 诊断
  - `test/project/repro/class-setmetatable.lua` —— 对齐目标工程测试
    （`test/diagnostics/assign-type-mismatch.lua`）里的 4 种写法：`B: A` + `setmetatable({}, a)`、
    `B: A` + `{__index = a}`、`MyClass` 两次声明 + `setmetatable({initialField = true}, self)`
    都不报；`B`（与 `A` 无继承）+ `{__index = a}` 是**预期报错**那条（文件里 disable 注明）
  - `test/project/repro/setmetatable-fields.lua` —— 对照：无 `---@class` 时
    `setmetatable({ a = 1 }, {})` 的字段本来就读得到
  - 钉：`test/feature/diagnostic/undefined-field.lua`（末条：类第二次绑定经 `setmetatable` 不报）、
    `test/feature/diagnostic/assign-type-mismatch.lua`（末两条：`---@class` 多次绑定不报；
    `---@class` + `local d = 1` 仍报）
- 代码：
  - `script/node/variable.lua` `Variable.fields`：赋值值 `kind` 为 `call` / `fcall` / `select` 时
    `value:each('table', ...)` 并入其返回的表（只扩调用，见「试过」）
  - `script/feature/diagnostic/providers/assign-type-mismatch.lua`：`getDeclaredFields`
    取 `variable.classes` 各绑定类的 `fields` + `extends` 里 `Table` / `Type.fieldTable`
    合成要求表，用它替代完整 `expect` 做 `actual >> requireType`
- 数字：目标工程 274 → **270**（移除 4 / 新增 0）：`plugins/ffi/init.lua` 2 条 `undefined-field`
  （88 / 348）+ 3 条 `assign-type-mismatch`（85 / 340 / `parser/compile.lua:5084` 的
  `local state = {...}` → `parser.state`，后两条是改动前就存在的同族误报）
- 试过（别重走）：
  1. `Variable.fields` 对**所有**赋值值（不限调用）沿 value 链找表 —— 目标工程同样 270，
     但 `test/node/variable.lua:234`（`X.a = 1; local t = X` 断言 `t.fields == false`）挂；
     变量值的字段本来就经变量自身的 value 可达，不需要从这里再引一遍
  2. `Type:onCanBeCast` 的类分支改成只用 `fieldTable + extendsTable`（改 cast 语义本体）——
     会一并影响 `param-type-mismatch`（目标 144 条）等面，风险面太大，未采用
  3. `hasAnyMember` 扩到 `intersection`（把 `setmetatable` 返回的 `T & (any | nil)` 直接放行）——
     只压掉 1 条，且语义上 `T & any` 应等于 `T`、不能当 `any` 用，未采用
- 边界（现状，别把这两条当误报改）：
  - `parser.object` 一族（目标工程 `parser/compile.lua` 的 `node = getfield` 等 65 条
    `assign-type-mismatch`）来自 `---@param node parser.object`，是**参数注解**声明的必填字段，
    不受本轮影响 —— 属目标工程注解偏松
  - `---@class` + 字面量缺 `---@field` 字段**不报**（`{ y = 1 }` vs `---@field x integer`）：
    `Table:onCanBeCast` 对空表/开放字面量本就不判；本轮只把「推断字段」从要求里去掉，没放宽声明字段
- 状态：成立（2026-09-28）
- 当前 v4 边界：原型方法的隐式接收者不借用同名类其他实例的字段。当前工作区的复现用显式实例接收者表明该方法的调用契约；`test/feature/diagnostic-vm.lua` 保留直接访问原型缺失字段的反例。

## F2 `setmetatable(t, { __index = X })` 的 `__index` 分量没进返回值（未满足）

- 断言（未满足）：`MT['__index']`（`meta/template/basic.lua` 里 `setmetatable` 的
  `---@return T & MT['__index']`）应当解出实参 `MT` 的 `__index` 字段类型；
  现在 `MT` 拿的是约束 `table|nil`，于是 `setmetatable({...}, { __index = A })`
  的值恒为 `T & (any | nil)` —— `__index` 的类完全没进来
- 证据（探针）：`--test project.probe --test-project=<目标工程或 repro 目录> --probe-file=class-table-fields.lua --probe-filter=call@`
  → `call@15:15 kind=fcall view=(fun<T:table, MT:table | nil, V>(table: T, metatable?: MT):T & (any | nil))(...)`；
  自写同签名的局部函数（非可选的 `mt: MT`）同样如此 ⇒ 与可选参数无关
- 影响：`---@class B` + `setmetatable({}, { __index = A })`（A 与 B 无继承）在**默认配置**下
  不报 `assign-type-mismatch`（目标工程测试期望报）；B 继承 A 时不报是对的
- 代码：泛型在**返回位置的字段读取**（`MT['__index']`）上的解析；见
  `script/node/generic.lua`、`script/node/call.lua` / `script/node/fcall.lua`（`resolveGeneric`）
- 状态：未满足（open）。要精确对齐目标工程测试，先修「返回位置上按已绑定泛型取字段」

## 快照 VM 类具名成员继承与定义来源

- 断言：显式字段优先；没有显式匹配时，求值与定义查询按同一继承顺序取第一个贡献类，保留该类的多条写入。仅带 `@type` 的实例写入不贡献给类，写入值未解析不影响成员跳转。
- 证据：`test/vm/evaluation.lua`、`test/feature/definition/types.lua`。
- 代码：`script/vm/field.lua`、`script/vm/ast.lua`。
- 状态：成立（2026-12-04）。

## 原始局部类表读取显式声明字段

- 断言：局部类表或其方法接收者仍是声明的初始表时，原始表缺失的字段可查类声明，包括有可见性标记的泛型类字段；拼错的字段及重绑后普通表的缺失字段仍可报错。
- 证据：`test/feature/diagnostic-vm.lua`；类方法的两个报告缩减为一个精确拼写反例，重绑反例仍通过。
- 代码：`script/vm/field.lua` 的字段求值和定义查询共用初始表身份检查。
- 状态：成立（2026-12-11）。

2026-12-12 补充：绑定器区分实际引用隐式接收者的 `self` 与普通变量。隐式接收者的记录字段求值在确认原始表缺失字段后可用声明字段取值，且不影响原始类表的普通访问。`test/feature/diagnostic-vm.lua` 覆盖声明字段满足方法返回契约、未声明字段仍报错；`test/vm/evaluation.lua` 的原始原型表未实现重载方法的反例保持未完成。外部目标 `a58fc7b01` 的 `workspace/scope.lua` 三条相关返回和参数误报消失。

## 原始局部类表的别名字段

- 断言：同文件的局部别名仍指向用于初始化类绑定的表构造时，可读到该类显式声明的字段并跳到声明处。拼错字段、把别名重绑到另一张表，以及从无关联的类绑定借用字段不成立。
- 证据：`test/feature/diagnostic-vm.lua`、`test/feature/definition/types.lua`；目标 `script/parser/compile.lua:941、960` 的 `State.ENVMode` 误报移除。
- 代码：`script/vm/table.lua` 保留表构造节点，`script/vm/field.lua` 用节点匹配原类绑定，只查询声明字段，不借用跨方法写入。
- 状态：成立。目标的 `parser.state` 需声明 `ENVMode`；初始化后的取值只可能为 `@fenv` 或 `_ENV`。

补充：从表字段读回同文件的原始类表时，存在性和定义也可沿原构造找到显式字段声明。`test/feature/diagnostic-vm.lua` 验证自引用、读点早于写入和重绑到另一张表；`test/feature/definition/types.lua` 验证跳转到 LuaDoc。普通求值不凭声明假定后续写入已执行。目标 `tools/lua51.lua` 将 `package` 写成字面键后，同一源码有无此修复对账为 220 → 219，只移除一个 `undefined-field`。

## 具名方法使用所属类的实际泛型参数

- 断言：在类实例上取得由字段写入定义的方法时，参数、返回和重载签名都使用该实例的泛型实参。方法自己声明的同名泛型仍按方法的约束求值；实例间不互相污染。
- 证据：`test/feature/diagnostic-vm.lua` 的 `Box<string>` 与 `Box<integer>` 双实例，以及重载、返回值和同名泛型的精确反例。
- 代码：`script/vm/field.lua` 将类绑定经字段写入求值传入 `script/vm/signature.lua`，共享签名的外层绑定规则。
- 状态：成立（2026-12-11）；同一项目复扫 778 → 766 条。

## 原始局部类表的跨方法字段存在性

- 断言：未重绑的局部类表及其方法接收者可从其他方法的类绑定写入确认字段存在，并跳转到写入处；普通求值不据此假定写入已执行。拼错字段与重绑后写入新表的字段不能用这条规则消除原表的未定义字段报告。
- 证据：`test/feature/diagnostic-vm.lua`、`test/feature/definition/types.lua`。
- 代码：`script/vm/field.lua` 在原始表身份检查后，仅为存在性和定义查询补查类绑定写入。
- 状态：成立；同一项目复扫 766 → 716 条。

## 包装返回的局部类表

- 断言：类绑定的初始化式经调用返回时，如果仍求得同一文件生成的原始表，且读取的表和初始化表身份一致，则与直接绑定表一样查询该绑定的字段存在性和定义。普通读取不假定其他方法执行过；同名类的另一张表不能提供字段证据。
- 证据：`test/feature/diagnostic-vm.lua` 的泛型包装、拼写及同名类反例；`test/feature/definition/types.lua` 的原绑定写入跳转。诊断改前多出一条 `item`。
- 代码：`script/vm/field.lua` 用 `evaluateLocalSource` 统一处理字面量与调用返回槽位，再验证原始表来源和身份。
- 状态：成立；当前项目诊断 356 → 352 条。

## 显式实例接收者不扩充原型字段

- 断言：原型方法可以为显式 `self` 形参声明独立的实例类型。方法体读取该实例的声明字段，原型自身不能读取实例字段；显式原型类实参与不相容的实例形参仍报告参数类型错误。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖实例调用、实例字段拼写错误、明确标注的原型实参和原型缺字段；`script/tools/glob.lua` 的实例字段报告 28 → 0，原有两条重定义报告不变。
- 状态：成立。该契约不改变未标注的隐式 `self` 或开放表的相容性。

2026-12-12 补充：冒号定义的 `@param self` 也能给方法体中的隐式接收者单独声明实例类型，不扩充原型字段，也不把 `self` 加入显式参数槽。绑定锚点为注解参数名。`test/feature/diagnostic-vm.lua` 验证实例字段写入、拼错字段、原型隔离及普通实参的错误范围；修复前实例字段多报一条，修复后只保留反例。

## 同名类绑定的表初始化字段

- 断言：普通类声明直接绑定的初始化表贡献具名字段和字符串字面量键。合并后的类可按需查询单项，显式契约与已有写入优先。仅声明类型的实例不扩充类。
- 证据：`test/vm/type-value.lua` 的 Constructed、`test/feature/definition/init.lua` 的 Person。修复前其他实例上的两个字段均报 undefined-field，修复后均可读取、补全并跳到工厂里的初始化字段。
- 代码：`script/vm/class-initializer.lua` 在绑定图中按声明记录字段节点，`script/vm/class-field.lua` 复用类查询顺序，`script/vm/table.lua` 单独求对应初始化项。
- 状态：成立。另有返回值边界，工厂先创建空表再逐项写入时，带类标注的其他实例能读取写入，实际返回的原表在调用方读取仍可能显示 nil。沿用 returns.md 中“返回的局部新表保留固定键写入证据”的约定，尚未扩展返回点的普通值推断。

## 同名类的扩展和实例写入

- 断言：项目可以补充内置类的成员。父类仍在声明文件中绑定，用户读取时沿继承关系合并可见扩展。对同类另一张局部表的单独写入不属于共享声明。
- 证据：`test/project/type-visibility.lua` 实际加载 `builtin.lua` 与 `string.lua`，验证 `string` 继承 `stringlib` 时的补全、字段定义、覆盖和撤销。`test/feature/diagnostic-vm.lua` 中两个 Box 表的反例仍报告 `itme` 与 `extra` 两处 undefined-field。
- 代码：`script/vm/type-visibility.lua` 选择声明，`script/vm/class-field.lua` 处理继承，`script/vm/field.lua` 将局部表的写入查询限定在原绑定。
- 状态：成立。

## 类工厂的默认父类（2026-12-22）

- 断言：工厂指定的默认父类在工厂文件中绑定。任一可见的同名类声明提供显式父类时，默认父类不参与成员查找和类型兼容。撤销该声明后恢复。子类可以使用受保护字段，外部实例不能访问。
- 证据：`test/vm/class-factory.lua` 覆盖局部遮蔽、跨文件扩展、继承与撤回。`test/feature/class-factory.lua` 验证访问权限、传参、悬浮、定义和补全。`test/vm/callable-instance.lua` 核对无参回退和具体初始化签名。
- 代码：`script/vm/type-visibility.lua` 在合并声明后选取默认父类，`script/vm/generic.lua` 的 `classBody` 返回对应快照、类型节点和来源。
- 状态：定向测试通过。utility 的 `GCNode` 类表补全显示三个受保护字段，外部实例补全不显示。将宽泛的生命周期声明放到内部注册表类型后，方法补全保留 `onDel` 形参。

## 类工厂的声明与注入字段

- 断言：仅靠字符串泛型返回值或 `@type` 不能把写入注册为具名类成员。标记 `@declareclass name` 的工厂在局部初始化调用提供字面量类名时，直接写入及隐式接收者写入都能成为类成员。同组私有字段保留在创建出的类上。
- 证据：`test/vm/class-factory.lua` 覆盖非首参数、别名、同名遮蔽、局部类、动态名称和撤销。`test/feature/class-factory.lua` 通过模块转发工厂，核对字段跳转、内外部补全与真实 Class 库声明。
- 代码：`script/vm/ast.lua` 预收集字符串候选，`script/vm/class-factory.lua` 按函数签名确认，`script/vm/type-visibility.lua` 合并可见声明，`script/vm/class-field.lua` 查找注入字段。
- 状态：成立。未增加按工厂名称识别的配置。

2026-12-13 补充：类名形参直接使用反引号泛型时，注入字段中对应的类型实参绑定到创建的类。`test/vm/class-factory.lua` 验证两个类的接收者类型与成员读取，`test/feature/class-factory.lua` 核对真实 Class 库。表类型内的 `fun(self: T): any, boolean?` 只解析出一个函数返回槽，用 `fun(self: T): (any, boolean?)` 可以保留两个。

## 类成员来源与写入诊断（2026-12-13）

- 断言：普通类的类表、初始化项及方法的隐式接收者可以贡献成员。外部实例可写入已有成员或匹配索引签名的键。同名局部变量和外部实例的写入不扩展类。全局类的隐式接收者按方法声明处绑定。
- 断言：精确类限制初始化项、类表和接收者写入，允许在类表上声明冒号方法。未声明的写入不能通过自身成为已知成员。类属性括号与标签之间允许空格。
- 证据：`test/feature/diagnostic-vm.lua` 的 Extensible、Strict、Locked 和 GlobalObject，`test/vm/class-factory.lua` 的 GlobalExtensible 跨文件读取。
- 代码：`script/vm/ast.lua`、`script/vm/class-initializer.lua`、`script/vm/field.lua`、`script/feature/diagnostic/providers/inject-field.lua`。
- 状态：成立。动态键和接收者契约不确定时不报告。

## 成员可见性（2026-12-14）

- `test/feature/diagnostic-vm.lua` 覆盖成员声明文件、同类方法、类表、子类、字符串索引，组合权限按并集计算。不同文件中的同名类不会自动共享 package 权限。
- `test/feature/completion-vm.lua` 核对同类方法与外部实例的候选差异。`test/feature/class-factory.lua` 核对注入字段归属生成类，工厂定义文件不替代类身份。

## 调用写入和字段回退（2026-12-15）

- `test/vm/signature-writes.lua` 覆盖局部别名、分支写入、重绑、普通赋值覆盖、同名函数遮蔽和先构建流图再补全。标准库与自定义函数使用同一份签名写入规则。共享全局声明只接受已确认写入共享环境的字面量键，私有环境和动态键不贡献全局名。
- `test/vm/type-value.lua` 通过生成的标准库检查原表的 `false` 遮蔽后备字段、缺失时读取后备字段及原始读取。递归匿名节点和共享子节点在提交后冻结。

## 跨文件签名写入的候选筛选（2026-12-15）

- 断言：仅字符串相同，键位置不符、缺少必需的值或接收者节点不受支持时，查询不为这些调用所在的文件建立绑定图。名称明确不匹配或调用位于函数体内时，无需为此完成流分析。
- 反例：另一个文件将原先不匹配的名称绑定到写入函数后，原调用可以写入共享环境。先发布调用，再补充键位于首个形参的签名，局部别名仍能命中。撤销别名或签名后相应声明消失。
- 证据：`test/vm/signature-writes.lua` 的 Candidate 和 Installed，检查图的创建、全局名可见性和字段读取值。
- 代码：`script/vm/signature-writes.lua` 的 globalWriteGraph、prepareSignatureWrites 和 signatureGlobals。
- 状态：成立。筛选只排除不可能的写入，命中的调用仍需检查流、实际签名及共享环境身份。

## 递归实参与继承（2026-12-15）

- `test/vm/type-compatibility.lua` 的 Stream、Nested、Consume 和 Produce 验证递归类型与继承代入。比较期间按声明、代次、原型标记和实参复用成员，交替比较不同实参仍区分正反方向。
- `test/vm/narrowing.lua` 的 PlayerId 经重载返回值排除字符串后仍为派生类。中间类改为继承字符串或撤销后，后代不再满足数字约束。

## 实例字段的行尾类型注解（2026-12-16）

- 证据：VS Code 自举工作区中，`script/feature/diagnostic/providers/assign-type-mismatch.lua:30` 的 `vm` 悬浮为 `VM`，`vm.tableSources` 与 `source` 均为 `any`。字段定义能跳转到 `script/vm/vm.lua:91` 和 `:125`。初始化行尾标有 `table<table, VM.TableSource>`，重置时未另标类型。
- 对照：同一类中只有一次直接赋值的 `trustedCustomSnapshots` 也显示为 `any`。用空表初始化并带行尾类型的 `moduleConsumers` 在类预览里只显示 `table`。无注解的弱表局部变量在 `script/vm/union.lua:304` 显示为 `any`，在 `script/metaprogram/node.lua:3` 显示为 `{}`。
- 代码：`script/vm/ast.lua` 的 bindAssignment 在创建字段写入时保存前置类型，后续行尾类型只回填 declaredTypes。`script/vm/class-field.lua` 的 findWrites 查询 fieldWritesByNode 中的 declaredType，缺失时对右侧求值，任一写入未完成就返回未完成。`script/feature/hover/providers.lua` 的 viewType 将未完成结果显示为 `any`。
- 状态：未满足(open)。已确认行尾类型未同步到字段写入。两处弱表调用的推断差异尚未定位。

## 实例字段的行尾注解复核（2026-12-16）

- 断言：显式类型参与字段写入查询，无注解的重置不覆盖同一字段的声明类型。索引键不能完成求值时，稳定局部变量可显示单一索引声明的预览，不将预览作为完整结果写回。
- 证据：`test/vm/signature-pack.lua` 覆盖初始化加重置、类键、可空联合键和预览前后未完成状态。重载当前服务后，VS Code 在 assign-type-mismatch.lua 第 30 行显示 vm.tableSources 为 { [table]: VM.TableSource }，source 为 VM.TableSource | nil，第 32 行 source.uri 为 Uri。
- 代码：`script/vm/ast.lua`、`script/vm/class-field.lua`、`script/vm/field.lua`、`script/feature/hover/providers.lua`。
- 状态：原例已闭合。未声明类型的弱表在不同调用点的推断差异仍独立保留。

## 命名权限与共享声明（2026-12-17）

- 显式公开的字段和方法在匹配私有命名规则时仍可见。仅声明读写方向或只读的字段仍匹配名称。多规则同时命中按 private、protected、package 的顺序选择。
- 证据见 `test/feature/diagnostic/member-names.lua`。同一份 AST 在两个 VM 中按各自的配置返回补全和访问权限。`test/lsp/stdio-restoration.mjs` 覆盖未编辑源码时修改和撤销目录配置。
- 代码见 `script/vm/member-names.lua`、`script/vm/ast.lua`、`script/vm/class-field.lua`。

## 共享全局类表（2026-12-18）

- `test/vm/global-class.lua` 核对跨文件读取、多个同类入口、不同类与局部类、同文件覆盖、撤销、两个定义位置和先查整表再读冲突字段。单入口修复前得到匿名记录，多个入口遇到冲突时无法完成求值。
- 同组测试在顶层和闭包内访问嵌套字段。未将字段名传递给共享环境查询时，闭包读取到空表。函数内访问稍后由顶层写入的字段返回 unknown，顶层提前读取、拼写错误及同名局部接收者仍为 missing。
- `test/feature/hover.lua` 验证双入口的类名、字段悬浮和补全。`test/feature/diagnostic-vm.lua` 验证只有绑定类声明的赋值免于 lowercase-global。V3 标签 `3.19.4` 的 `script/core/diagnostics/lowercase-global.lua` 也检查赋值上的类声明。
- `test/vm/evaluation.lua` 中直接返回的初始化表保留字段值，共享环境的别名保留原环境身份。`test/feature/definition/init.lua` 的 Channel 由两次带类型的调用初始化，根有两个定义，字段只有一个定义。

## 跨文件全局声明的类型来源（2026-12-18）

- `test/vm/global-preference.lua` 中，一个入口声明公开类并用表构造器初始化，另一个入口只给同名全局赋空表。修复前第三个文件求值不完整。修复后交换文件名均得到 Engine，普通表和第三个文件写入的独立字段也能读取。改为另一公开类后不再选中 Engine，撤回声明后缓存失效。
- 同一测试中，明确的返回类型参数优先于仅返回 unknown 或 any 的签名，调用保留实参的字面量。换成明确的 boolean 返回时，两套签名冲突，调用不再得到单一返回值。
- 两个构造器都初始化 mode 时，修复前交换文件名得到 1 或 false。现在带类的初始化值优先，对方是未解析调用时也得到 1。两处都声明同一类但字段值不同时，求值不完整。条件写入及经环境别名写入不参与直接声明排序。
- `test/vm/type-value.lua` 覆盖签名检查时使用的联合复制和 nil 拆分，保留 false、0 和成员顺序。枚举的重复布尔值与相等的整数、浮点数合并，数字与同文本字符串仍为不同成员。
- `test/feature/hover.lua` 验证混合入口仍可跳转到两处定义。`test/feature/completion-vm.lua` 中，两个入口把同一个模块赋给直接成员，修复前补全数为 0，修复后只有 add。把后一个赋值换成新表后补全数为 0。

## 共享环境别名和延迟导出（2026-12-18）

- `test/vm/global-class.lua` 中，共享环境的点号写入、前置和尾随注解保持同一类。新增再撤回另一个文件的嵌套写入后，原类声明的成员与初始化方法的字段仍可读取，拼错的成员仍缺失。
- 同一测试中，闭包可以读取同文件末尾导出的类方法。另一个文件添加调试字段不改变结果。顶层导出之前的读取仍缺失。
- `test/vm/type-value.lua` 验证类调用签名对接收者的绑定。`test/feature/diagnostic-vm.lua` 同时覆盖全局方法接收者的局部遮蔽、开放表连续写入与显式记录的额外字段。

## 环境别名反查与原型赋值（2026-12-18）

- `test/vm/global-class.lua` 为共享环境别名显式标类，另一文件对裸名直接赋值时能读回 42。撤销该来源后，即使第三个文件对其子字段赋值，也不能把部分字段当作原先的直接赋值。再次发布可恢复读取，局部同名表仍缺字段。
- `test/feature/diagnostic-vm.lua` 区分同名原型和实例的赋值消息，短名称相同的函数赋值冲突展示参数类型。
- `test/vm/global-class.lua` 中，先读共享环境的开关键再按条件初始化。读点能确认该键有声明，但不会提前得到后面才写入的真值。

## 继承的同名函数字段（2026-12-18）

- `test/vm/type-value.lua` 中，子类分两处声明专用事件和泛型父类。专用事件返回整数，通用事件按父类的类型实参返回字符串，额外参数选中布尔返回值的重载。点调用与冒号调用一致。父类返回的显式 `self` 仍是子类。
- 同一测试中，两条路径到达同一个祖先，函数别名只贡献一条签名。将祖先字段依次改为数字、私有函数、读取属性，子类只保留自己的签名。改回公开函数后重载恢复。另一个反例中，两个签名的事件组相同，必须同时比较事件名。
- `test/vm/function-context.lua` 的匿名回调分别得到专用事件的整数和通用事件的字符串。`test/feature/diagnostic-vm.lua` 在两处交换显式回调后只报告两个错误实参，父类的宽签名没有吞掉专用事件的错误。
- `test/vm/function-context.lua` 中，第二个文件向同一类补充布尔事件，撤回后恢复父类的字符串回调。父子声明使用同一回调别名时可以得到整数，换成两个不同的回调别名后保留 `any`。`test/vm/type-value.lua` 验证不同优先级的同名类仍由项目覆盖库声明。
- `test/vm/function-context.lua` 中，同一个工厂原型通过冒号调用能按事件名取得整数形参，显式传入原型的点调用仍为 `any`。无继承的原型重载也可取得布尔形参。`test/feature/hover.lua` 中，父子类相同的通用签名只显示一次。

## 跨文件的直接成员导出（2026-12-18）

- 断言：无注解的顶层调用与全局类表或稳定的局部类导出并存时，外部读点保留明确的公开类和方法。定义保留两个写入点。标量冲突、条件写入和重绑的局部变量不适用。
- 证据：`test/vm/global-preference.lua` 的 Logger 和 Service 用例交换文件名，并在原路径重新发布快照。DM44 的 `ApiManager2.lua` 第 370、377 行分别显示 RPC 和 Log。
- 代码：`script/vm/global-preference.lua`、`script/vm/environment-field.lua`、`script/vm/ast.lua`。
- 状态：定向测试和 Insiders 会话复查通过。

## 挂到类字段后继续填充的局部表（2026-12-22）

- 断言：方法先把局部表挂到类字段再填充，外部读取已知键得到具体值。未列出的键返回 `any` 和 `unknown`。局部读取看不到未来写入。
- 证据：`test/vm/class-table.lua`、`test/feature/diagnostic/class-return.lua`。
- 实测：utility 的 `test/sandbox.lua` 四处读取 `RESULTS` 不再报告未定义字段，`math.abs` 可补全。
- 反例：显式字段、局部类型声明、局部重绑和其他表的写入均不打开该表。撤回后续写入后恢复 `missing`，释放求值缓存后重新查询保留嵌套字段。
- 代码：`script/vm/class-table.lua`、`script/vm/class-field.lua`、`script/vm/field.lua`。
- 状态：成立。

## 模块闭包读取外部回调（2026-12-22）

- 断言：闭包读取未注解模块表上未提供的 `watch` 时，VM 返回 `any` 和 `unknown`。同一读点撤回模块返回语句后恢复 `nil` 和 `missing`。外部写入回调不报错，读错导出字段时报告 `type-undefined-field`。
- 证据：`test/vm/evaluation.lua`、`test/feature/diagnostic-vm.lua`。Insiders 的 utility 会话完成 87 个文件的诊断，`without-check-nil.lua` 第 104 行的字段和局部变量均显示 `any`，该行警告消失。
- 反例：主块直接读取、同名局部表、第二返回值、带类或记录注解的表均保留原检查。显式清空字段后读出 `nil`，通过值为固定字符串的局部变量清空亦然。回调先注册、后定义方法的用例仍报告该方法可能缺失。
- 代码：`script/vm/field.lua`、`script/feature/diagnostic/providers/undefined-field.lua`。
- 状态：成立。

## 模块导出表的字段类型（2026-12-18）

- 断言：字段赋值上的显式类型适用于该次写入的读取。空表初值不抹掉字典的索引类型。普通表后续的确定覆盖仍按新写入求值。
- 证据：`test/feature/diagnostic-vm.lua` 的 `PathConfig` 用例在同一模块切换字符串和整数值类型，再恢复字符串。相邻用例检查普通表重新赋值后仍能报告返回类型错误。
- 代码：`script/vm/field.lua` 的 `evaluateRawField`。
- 状态：改前独立双文件夹具把显式字符串字典的读取推为 nil，改后只有无声明空表和错误返回值报告不匹配。

## 类工厂重入和跨文件字段声明（2026-12-18）

- 断言：解析工厂时递归访问同一被调用节点，不能写入永久否定结果，也不能把缺少该工厂片段的读点缓存为已完成。普通未解析的调用含有同名字符串时，其他确定的类声明仍可用。
- 证据：`test/vm/class-factory.lua` 的 Retry 用例先阻止工厂被调用节点重入，再在同一代读取同一方法。旧实现会丢失工厂声明，仅清理工厂缓存仍会复用不完整的变量类型。SplitStore 用例验证重置方法所在文件排在初始化方法前时仍得到字符串元素，并加入普通调用作反例。
- 代码：`script/vm/class-factory.lua`、`script/vm/type-visibility.lua`、`script/vm/annotation.lua` 和 `script/vm/class-field.lua`。
- 状态：定向测试通过。V4 的 Scope.roots 在 load.lua 重置，在 scope.lua 声明数组类型。修复后消除 103 条判空和两条参数类型误报。

## 类方法预留字段与实例写入（2026-12-19）

- [具名实例与同类对照](../../../../../test/vm/global-class.lua)中，只有隐式接收者写入 nil 时，两个实例都显示 any。在其他文件给其中一个实例赋 42，只有该实例得到 42。另一个来源冲突后回到 any，撤回后恢复 42。局部同名变量与私有环境写入均不参与。显式字段、写入注解、false、当前读点清空、对象重绑和条件赋值分别有对照。
- [参数诊断](../../../../../test/feature/diagnostic-vm.lua)中，刚清空的隐式接收者、赋整数的具名实例与刚清空的局部实例都不满足表形参。只在类内预留空值、当前没有有效写入的另一个实例不报告。多文件 LSP 实测替换及撤回字段赋值后，悬浮在具体表与 any 之间切换。

## 声明字段按实例读取（2026-12-19）

- `test/vm/field-narrow.lua` 中，普通字段连续写入 Dog、Cat 后读取分别得到 Dog、Cat，中间经过未知调用、重绑或分支汇合后回到 Animal。同类型的另一个接收者没有变化。访问器的写入不能改变其读契约。
- 标有 narrow 的字段从其他闭包和文件汇总已知子类。增加、修改和撤回候选分别得到单类、联合和原值。存在错误类型、未知值或超过预算时回退到原声明。可空字段跨闭包仍可空，当前函数直接写入后能读取非空子类。`test/feature/hover/class-call.lua` 验证子类悬浮和补全，并验证不相容写入仍报告。

## 类工厂未完成与字段缓存（2026-12-19）

- 用 `050be0c41` 的服务端工作区做空编辑器 LSP 冷启动，4 个解析线程，临时诊断线程分到 249 个文件。526 个文件发布完成后，`script/feature/diagnostic/providers/different-requires.lua` 第 77 行报 `type-undefined-field`，第 105 行显式形参调用同一方法没有报告。在临时诊断线程最先诊断目标文件或只分配该文件时，两处都没有报告。
- 在临时引擎副本中保持分配不变，诊断目标文件前只清除该文件中名为 vm 的字段访问缓存，报告消失。只清除读取局部变量 vm 的缓存，报告仍在。按已缓存的 VM 类型筛选，只清除声明列表缺少 `script/vm/dependencies.lua` 的结果有效，只清除列表包含该文件的结果无效。该文件通过工厂扩展 VM，在第 45 行定义 diagnosticRevision。
- `script/vm/class-factory.lua` 在被调用者求值未完成时仅对仍活跃的同一节点返回等待标志。`script/vm/annotation.lua` 在没有等待标志时可以用当前声明创建类型，`script/vm/semantic.lua` 将完成的字段值写入节点缓存。临时副本只对 dependencies.lua 的未完成候选传播等待状态，报告消失。只在字段求值期间遇到工厂候选未完成时跳过该次字段缓存写入，也得到零条报告。
- 反例：把所有求值未完成的候选都标为等待，526 个文件产生 67 条 `await-in-sync`、2 条 `invisible` 和 1 条 `type-need-check-nil`。`test/vm/class-factory.lua` 的 Retry 覆盖同节点重入，SplitStore 包含普通调用使用同名字符串的对照。本次未确定最初导致被调用者求值未完成的原因。

## 类工厂字段缓存复测（2026-12-21）

- 本仓库 `check . --json` 的 508 个文件为零诊断。一次 Insiders 冷启动完成 537 个诊断目标后，问题面板与同一会话的单文件 `diagnostic` 均报告 `different-requires.lua` 第 77 行的 `diagnosticRevision` 未定义。同一会话对该位置的 `hover` 能返回方法签名，`definition` 指向 `script/vm/dependencies.lua` 第 45 行。现象与 12 月 19 日记录一致，本轮未调整 VM 缓存。

## 类上的遗留构造重载（2026-12-21）

- `script/class.lua` 中直接调用类表需要 `__alloc`。`New` 的返回类型通过 `Lua.Constructor` 从 `__init` 获取初始化签名。`Timer`、`File`、`GC`、`GCNode` 和 `Log` 均未定义 `__alloc`，移除类上的构造重载后，Insiders 会话中这五个类的悬浮均保留类预览，不再出现额外的函数签名。构造器和可调用实例的对照用例见 `test/feature/constructor.lua`、`test/vm/callable-instance.lua`。
- `script/tools/gc.lua` 的 `GCHost:bindGC` 主签名接受表，重载接受函数。把回调类型标到 `GCNode:__init` 后，函数体内传入的回调仍被判为表。入口补充函数类型后，回调分支正确收窄为 `function`，分支结束后仍为 `table | function`。显式去掉已包装的函数分支后，传给 `GC:add` 的值显示为 `table`。本次保留两个调用签名，通过局部注解表达实现范围，未调整 VM。

## 实现形参合并主签名和重载（2026-12-21）

- 断言：实现中的输入包含主签名及重载按位置接受的类型，调用匹配和返回值仍逐签名处理。
- 证据：`test/vm/function-context.lua`、`test/feature/diagnostic/signature-pack.lua`、`test/feature/diagnostic-vm.lua`。`size` 内部由 `integer` 改为 `integer | string`，两条分支分别为 `string` 和 `integer`。原诊断夹具未加载 `type`，补入声明后，守卫前传给只收表的函数会报错，守卫后不报。
- 实测：移除 `script/tools/gc.lua` 的两处手动转换后，Insiders 会话中 `bindGC` 的 `obj` 在第 21 行为 `table | function`，第 33 行为 `function`，第 35 行为 `table | GCNode`。手动转换会使初值比较守卫失效，现有赋值合流逻辑无需更改。
- 代码：`script/vm/signature.lua`、`script/vm/signature-context.lua`、`script/vm/flow.lua`。
- 状态：成立。

## 工厂调用的局部类字段与透明导入

- 局部类由未知工厂初始化，给访问器表中的成员赋值时，中间字段能显示类声明的表类型并跳转到字段注解。改写局部变量后，悬浮显示新表中的整数，未知赋值后不再跳回旧声明。
- 同一模块返回类原型时，赋给同名实例的诊断标出 `(prototype)`。改为返回实例后诊断消失。
- 证据：`test/feature/definition/field.lua`、`test/feature/hover.lua`、`test/feature/diagnostic-vm.lua`。

## 同类原型与实例的类型检查

- 本轮结果替代此前关于同名原型赋值报错及显式接收者回调为 `any` 的结论。`test/feature/diagnostic-vm.lua` 中模块直接或经泛型函数导出同名原型和实例均可赋值，换成无关类后有一条不匹配。子类原型可以传给要求基类的形参，反向返回仍有诊断。
- `test/vm/function-context.lua` 的事件回调在冒号和显式点号调用中都得到 `integer`。`test/vm/class-factory.lua` 验证原型与实例双向相容，联合交换顺序时仍保留两份成员视图，只展示一次类名，原型上查不到仅实例持有的 `y`。
- `test/vm/type-value.lua` 在标准库签名下验证 `@declareclass` 原型自引用、独立元表指向原型、额外构造重载和局部表的别名写入。返回值展示 `Entity`，保留原表的 `false` 和实例 getter 的整数类型。去掉 `__index` 时原表的 `flag` 仍为 `false`。
- `test/vm/evaluation.lua` 中仅含空具名字段表的元组显示为 `[number, integer]`，附带具名字段的元组仍展示交集。

## 多继承中的祖先字段与派生类字段（2026-12-25）

- DM44 服务端的 Class 工厂登记 Class.Object，存档基类另将可选的 `__class__` 声明为必填。修复前，CSCharacterInventory 取到必填声明，CSCharacterEquipmentSlot 取到可选声明。两个类的 28 个共同记录字段中，只有此处的可选性冲突。单独传装备槽和传两者的联合均不能满足背包参数。
- `test/vm/class-order.lua` 中 Slot.name 修复前为 `string | nil`，修复后两种父类排列都为 `string`。定义指向细化字段的文件，撤回后指向祖先，恢复后重新取细化类型。无关父类、匿名父类、未确定的父类、不同泛型实参和循环继承均有独立断言。`test/feature/diagnostic-vm.lua` 保留子类自行把必填字段改为可选后的传参诊断。
- 以 `b822d5dd8` 为基线，同一副本 433 份项目源码（23,441,084 字节）和 14 份标准库，`--test project.snapshot --mem-limit=2` 各跑两轮。诊断墙钟从 18.697、16.614 秒变为 16.892、17.053 秒，诊断后 GC 的 Lua 堆从 114.62、114.67 MiB 变为 114.67、114.64 MiB。该入口含 Hint，项目诊断 52 → 49。Insiders 完成 447 份诊断后，Information 及以上 24 → 21，仅消除 CSCharacterStorge.lua:136、CSCurrentChara.lua:551 和 MoshenBag.lua:141 三处不匹配。

## 类工厂回调字典（2026-12-29）

- `test/vm/class-factory.lua` 在同一工厂声明的回调字典中使用实例接收者。重新取得同名类、直接派生类和未重新调用工厂的隔代子类传给父类均通过，改写整数属性为字符串的子类仍不相容。

## 表构造式中已有类表的继承关系（2027-01-01）

- 断言：基类、继承该基类的泛型类表、固定了参数的子类表可共同放入基类数组，嵌入记录和字典或传参、返回时沿用类表声明。跨文件的子类表也保留原声明。
- 反例：与基类有同名字段的无关类仍不相容。泛型父类的已知实参冲突仍不相容。合法的前置元素不遮挡后面错误的元素。显式注解漏写必需类型实参仍报告 `cats-type-argument-count`。
- 证据：`test/feature/diagnostic/class-return.lua` 的 `Bag<T>` 继承和跨文件的 `NotChild`。#3345 的原帖在 4.0.11-preview 误报首个元素，逐一分开时三个元素均误报。
- 代码：`script/vm/constructor-check.lua`、`script/vm/generic-class-call.lua`。
- 状态：定向测试通过。

## 普通赋值贡献的成员命名权限（2027-01-02）

- 断言：4.0.11-preview 与修复前的主分支都能正确匹配 `_[aeiouA-Z]` 和 `_*[a-zA-Z0-9]`。相同键通过字段注解或方法声明定义时，各有四处 `invisible`，换成类表的直接赋值时两组均为零。
- 证据：`test/feature/diagnostic/member-names.lua` 的 `VowelNames`、`SuffixNames` 覆盖赋值及固定字符串下标，`SharedClass` 覆盖同一快照在不同 VM 下改变规则和补全。
- 反例：同名普通表、显式公开的字段、匹配前缀但不匹配后缀的字段仍可见。子类可用受保护字段，同文件可用包内字段，跨文件不沿用。
- 代码：`script/vm/declarations.lua`、`script/vm/member-access.lua`、`script/vm/class-field.lua`。
- 状态：两组赋值样例现各按预期报告四个字段。

## 局部类表在定义处的字段判空（2027-01-02）

- 断言：更新 2026-12-12 的局部类表读取结论。定义所在函数仍按声明读取，但同一绑定在读点有效的真假和空值判断会收窄字段。普通赋值不替换声明契约。
- 反例：不向原表或别名的另一绑定转移判断。对目标字段的写入、动态键写入和分支汇合会撤回条件，无关字段写入不撤回。独立闭包的读写按其自身路径处理。
- 实测：#1664 先补齐参数注解的名称以启用调用检查。修改前类表原值和条件内复制的局部变量都保留空值，普通记录没有此问题。修改后只有条件外传入可空值时报错。
- 证据：`test/vm/cache.lua` 的 Bound、`test/vm/narrowing.lua` 的 Pending 和 Flags、`test/feature/diagnostic-vm.lua` 的 Pending。
- 代码：`script/vm/field.lua` 和 `script/vm/semantic.lua`。
- 状态：已验证。

## 实例赋值左侧的字段导航（2027-01-02）

- 断言：各文件独立获得同一类的实例时，字段声明来自类。全局同路径的实例写入可由转到实现查找，不混入赋值左侧的声明查询。行内记录的具名键也是显式声明。
- 实测：按 #3222 的视频从 `NewShipType.displayedName` 的左侧请求跳转。4.0.11-preview 的局部变量已能跳转。两个全局脚本时定义只到另一个脚本的赋值，三个时定义能到注解，两者的转到声明均为空。修复后 1 至 4 个脚本均只跳到 `meta.lua` 第 4 行，转到实现分别列出 1 至 4 处赋值。
- 反例：将第二个脚本改成普通表或不同类时不返回共同声明，恢复后可再次跳到注解。无注解的构造键与普通写入仍不属于声明。
- 证据：`test/feature/definition/types.lua` 的 NewShipType 和行内记录用例，`script/vm/field-navigation.lua` 与 `script/feature/definition.lua`。
- 状态：已验证。

## 多个类实例的交集

- 断言：工厂返回的类交集可传给任一成员的形参。交换顺序、增加成员后仍可满足原有要求，同时继承两个类的实例也满足它们的交集。每个泛型类保留自己的类型实参，字段读取、诊断和悬浮使用这些实参。
- 反例：单个成员不能代替整个交集，无关类不能按同名字段通过。显式冲突的泛型实参和缺失的附加必填记录字段仍不相容。
- 证据：`test/vm/class-intersection.lua`、`test/feature/diagnostic/intersection-input.lua`、`test/feature/hover/types.lua`。

## 跨文件扩展的全局表与隐式接收者写入（2027-01-02）

- 证据：#3528。全局表的冒号方法在 bar 缺失时写入字符串 baz 再读回。单文件能返回该字符串，另一文件仅写入同表的 other 字段即变成 nil，不依赖 @meta。修复后，先查调用结果或先查方法内部都得到同一字符串，增改或撤回扩展文件也保持一致。
- 反例：判空前的首次读取仍可能报告字段缺失。方法外、其他方法以及显式声明接收者类型的读取不继承该写入；重新绑定后读新表，遮蔽写入不影响外层。
- 测试：`test/vm/shared-field.lua` 覆盖外部扩展变化、读点、遮蔽、重绑和显式接收者。实现见 `script/vm/field.lua` 和 `script/vm/raw-field.lua`。
