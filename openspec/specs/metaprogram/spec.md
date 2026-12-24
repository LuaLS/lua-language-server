# 元编程

## Purpose

规定语言服务如何在受限环境内执行项目提供的类型、诊断和编辑扩展。使查询结果、缓存、异常记录和性能统计分别遵守各自的生命周期。

## Requirements

### Requirement: 元编程诊断按位置查询实参

`argCount` SHALL 返回调用实参数量的最小值和最大值。最小值是整数，最大值未知时为 `math.huge`。悬浮与补全 SHALL 用当前语言说明该上限不适合直接用作循环上限。

#### Scenario: 固定前缀与不定长尾部

- **WHEN** 调用在固定参数后展开不定长结果
- **THEN** `arg` SHALL 保留固定前缀，允许按有限下标查询展开位置。带括号的变参 SHALL 只占一个位置

#### Scenario: 空值和越界

- **WHEN** 一个实参显式为 `nil`，或末尾调用只在部分分支返回该位置
- **THEN** `arg` SHALL 返回相应节点。缺少该位置的分支 SHALL 在 `each` 中提供空值。确定越界时 `arg` SHALL 返回空值而非节点

### Requirement: 用户代码与项目语义隔离

宿主 SHALL 在独立的元编程 Scope 中分析用户块，按 Lua 5.5 和沙盒实际提供的能力检查。元编程 SHALL 通过只读语义接口访问项目，SHALL NOT 写入宿主 AST 或在求值时注册项目类型名。

#### Scenario: 块内类型声明
- **WHEN** 一个元编程块声明可共享类型，另一个可见块与普通项目源码各自引用该名称
- **THEN** 可见块 SHALL 能引用共享类型，普通项目源码 SHALL NOT 看到块内声明

### Requirement: 同一源文件的元编程块共用一份语法快照

在同一个元编程 Scope 中，宿主 SHALL 将同一源文件当前版本的元编程块解析到一份独立于项目代码的 AST 中。块头和正文 SHALL 保留原文件位置。文件私有的共享声明 SHALL 在同文件的其他元编程块可见，块内局部变量和诊断抑制范围 SHALL NOT 逸出当前块。

#### Scenario: 前向引用与同名局部变量
- **GIVEN** 同一文件的两个元编程块各有一个同名局部变量，前一个块引用后一个块声明的文件私有共享函数
- **WHEN** 查询这些名字的定义
- **THEN** 共享函数引用 SHALL 定位到原文件中的块头，两个局部变量 SHALL 分别定位到各自块内的声明
- **AND** 其他文件的元编程块和普通项目代码 SHALL NOT 看到该文件私有共享函数

#### Scenario: 单个块出错
- **GIVEN** 同一源文件内有两个相互独立的元编程块，长注释边界完整
- **WHEN** 第一个块的正文出现语法错误，第二个块仍然有效
- **THEN** 错误 SHALL 定位到第一个块的原文，宿主 SHALL 撤回该块的旧贡献
- **AND** 第二个块 SHALL 仍可分析并提供原有贡献

### Requirement: 元编程类型错误不阻止注册和执行

元编程代码中的静态类型错误 SHALL 按诊断规则报告。宿主 SHALL NOT 仅因类型错误拒绝注册、撤回已生效的声明或跳过调用。语法错误、初始化失败和运行期异常仍按各自的规则处理。

#### Scenario: 共享函数的返回值与声明不符
- **GIVEN** 一个共享函数声明返回整数，实际返回字符串，调用它的入口可正常编译和初始化
- **WHEN** 检查该函数并触发入口
- **THEN** 检查器 SHALL 在实现处报告返回类型不匹配，调用处仍按声明的整数类型分析
- **AND** 入口 SHALL 能调用该函数并取得实际返回的字符串
- **AND** 修复返回值后，类型不匹配诊断 SHALL 撤回

### Requirement: 拆分后的元编程以所属客户端工作区为读取边界

工作区拆分后，`readServerText` 和 `readDiskBytes` SHALL 以当前子工作区根目录解析普通相对路径，并按实际目标检查读取权限。两种接口 SHALL 允许读取所属客户端工作区内的公共资源和其他子工作区的文件。外部库中的函数 SHALL 仍能读取自身定义所在 Root 的资源。两种接口 SHALL 遵守入口限制，纯文件级诊断 SHALL NOT 跨文件读取。

#### Scenario: 从服务端读取公共资源和客户端项目的配置
- **GIVEN** 客户端打开 `project/` 并拆分为 `server/` 和 `client/`，服务端未挂载 `assets/` 或 `client/`
- **WHEN** 服务端元编程分别读取 `config.json`、`../assets/skills.json` 和 `../client/config.json`
- **THEN** 两个接口 SHALL 分别读取 `project/server/config.json`、`project/assets/skills.json` 和 `project/client/config.json`
- **AND** 读取操作 SHALL NOT 将 `assets/` 或 `client/` 加入服务端的项目扫描范围

#### Scenario: 项目代码读取客户端工作区之外的普通文件
- **GIVEN** 服务端元编程定义在 `project/server/`，`project/` 是所属客户端工作区
- **WHEN** 它通过 `../../outside.json` 或项目内指向该文件的链接读取同一外部文件
- **THEN** 两个接口 SHALL 拒绝读取，即使文件内容已在缓存中

#### Scenario: 两个子工作区依赖同一公共资源
- **GIVEN** `server/` 和 `client/` 都读取了未纳入 Lua 项目扫描的 `project/assets/skills.json`
- **WHEN** 该文件发生变化
- **THEN** 两个子工作区 SHALL 分别使依赖旧内容的结果失效，后续查询 SHALL 反映最新内容

#### Scenario: 跨库读取资源
- **WHEN** 入口执行另一库定义的共享函数，后者读取所属客户端工作区或自身所在 Root 内的文件
- **THEN** 宿主 SHALL 同时检查当前函数的实际读取目标与入口限制，即使命中共享缓存也必须执行检查
- **AND** 函数返回后调用方 SHALL NOT 继承被调函数的资源权限

### Requirement: 元编程可自由构造和复用匿名类型

元编程 SHALL 能直接构造具名字段、匿名记录和数组，并把这些类型互相嵌套。构造字段 SHALL NOT 要求已有同名字段、项目类型声明或独立的符号 ID。是否通过入口缓存复用构造结果由作者决定。

#### Scenario: 嵌套表中的同名字段
- **WHEN** 一个元编程别名构造匿名表，其中 `User` 和 `Order` 两个子表的 `id` 字段分别为 `integer` 和 `string`
- **THEN** VM SHALL 按接收者分别提供对应的字段类型，字段读取、悬浮和补全的结果 SHALL 与查询顺序无关
- **AND** 构造和读取该表 SHALL NOT 在项目中注册 `User` 或 `Order` 类型名

#### Scenario: 复用匿名记录作为数组元素
- **WHEN** 作者将匿名记录保存在入口缓存中，同一快照内该入口再次执行时用保存的节点构造数组
- **THEN** 该入口 SHALL 能直接复用保存的节点，数组元素 SHALL 保留该记录的字段和类型
- **AND** 快照失效后，该入口 SHALL NOT 通过缓存取得旧节点，重新构造的数组 SHALL 反映新快照的字段和类型

### Requirement: 类型节点统一提供查询与变换方法

别名求值时，宿主 SHALL 以 `Node` 提供类型实参、构造结果和查询结果。`Node` SHALL 提供 `get`、`len`、`literal`、`valueType`、`fields`、`array`、`raw`、`fallback`、`signature` 和 `parameters`。`Field` SHALL 提供 `optional`、`required`、`readonly` 和 `matchesKey`。上下文 `lua` SHALL 保留类型实参、节点构造、类型名解析和工作区查询，以及原有查询与变换函数的兼容入口。

#### Scenario: 提取形参并在另一个签名中展开
- **GIVEN** 元编程通过 `Node:parameters()` 提取函数的完整形参，或用户引用全局工具 `ParamsOf<F>`
- **WHEN** 得到的元组在另一函数类型的形参列表中展开
- **THEN** 结果 SHALL 保留形参顺序、名称、可选标记和变参类型，冒号方法的隐式接收者 SHALL 占第一项并在可确定时保留声明类类型。显式书写的接收者 SHALL NOT 重复插入
- **AND** 空形参表 SHALL 产生空元组。按下标读取可选形参 SHALL 包含空值。没有函数签名的普通节点调用该方法 SHALL 返回 `nil`
- **AND** 带变参的形参元组 SHALL 仅允许在末尾展开。后续正整数下标 SHALL 取得变参类型，固定长度查询 SHALL 返回空值。
- **AND** 已确定的重载分支 SHALL 按完整形参序列展开。位置相同的不同类型 SHALL NOT 任意交叉组合
- **AND** 回调引用同一类稍后声明的初始化方法时 SHALL 可以获得已知参数类型，递归依赖不得固化为完整签名或阻止编辑后重新推断

#### Scenario: 截取元组并保留形参信息
- **GIVEN** 用户使用全局工具 `Slice<T, Start, End>` 或在元编程中调用 `Node:slice(first, last)`
- **WHEN** 对固定元组截取区间
- **THEN** 下标 SHALL 从 1 开始，包含两端，负下标从末尾倒数，省略结束下标表示取到末尾。范围 SHALL 与元组取交集，空范围产生空元组
- **AND** 结果 SHALL 保留空值槽及形参名、可选标记和变参信息。元组联合 SHALL 按分支分别截取
- **AND** 对变长元组，正下标起始且取到末尾时 SHALL 保留变参，在固定前缀内截取时 SHALL 产生固定元组。依赖未知长度的范围 SHALL 让节点方法返回 `nil`，全局工具回退为 `any[]`
- **AND** `Lua.Select` SHALL 复用元组截取并保留自身对零下标及越界负下标的检查

#### Scenario: 别名上下文使用唯一的注入名称
- **WHEN** 作者编辑或执行别名的求值、定义、悬浮或补全分段
- **THEN** 宿主 SHALL 注入 `lua` 并按分段提供成员。执行、补全与悬浮 SHALL 优先使用该局部上下文而非同名共享函数
- **AND** 宿主 SHALL NOT 注入或建议旧上下文名 `c`。用户显式声明的局部变量仍按正常词法规则解析

#### Scenario: 别名求值段直接使用类型参数
- **WHEN** 作者在别名求值段使用可作为 Lua 标识符且不与宿主名称冲突的类型参数
- **THEN** 该名称 SHALL 作为局部 `Node` 绑定到本次实参或默认值，与 `lua.args` 按名称和按位置读取的节点相同
- **AND** 同名局部声明 SHALL 按词法作用域遮蔽该名称。其他分段及共享函数 SHALL NOT 继承该局部绑定
- **AND** 宿主保留名称 SHALL 维持原有含义，同名类型参数 SHALL 仍可通过 `lua.args` 访问

#### Scenario: 编辑求值段中的类型参数
- **WHEN** 作者在项目声明文件或生成的内置工具文件中编辑别名求值段
- **THEN** 编辑器 SHALL 按作用域补全类型参数及其节点方法，悬浮 SHALL 显示 `Node`，跳转定义 SHALL 定位到别名头中的参数
- **AND** 工作区外的内置文件缺少自身配置时，补全 SHALL 使用所属工作区的设置

#### Scenario: 按键读取元组、数组和记录
- **GIVEN** 一个含有整数和显式 `nil` 的二元组、一个整数数组和一个具有 `get` 字段的记录
- **WHEN** 别名用 `get` 按整数或字符串取值，键直接传入或以字面量节点传入
- **THEN** 元组第二项 SHALL 返回表示 `nil` 的节点，第三项 SHALL 返回 `nil` 和 `missing`
- **AND** 数组正整数下标 SHALL 返回整数节点，记录的 `get` 字段 SHALL 能与同名方法独立读取
- **AND** 固定元组的 `len` SHALL 包括末尾的空值，空元组长度 SHALL 为零，长度未知时 SHALL 返回 `nil`
- **AND** 无法确定的键或宽泛表上无法判定的成员 SHALL 返回 `nil` 和 `unknown`

#### Scenario: 区分未知字面量和已知类型
- **WHEN** 读取一个值不确定但类型已知为整数的节点
- **THEN** 类型节点的 `literal` SHALL 返回 `nil`，`valueType` SHALL 返回 `integer`。诊断入口的语法节点 SHALL 也能通过 `valueType` 取得已知值的类型
- **AND** 已知的空值 SHALL 以字符串 `nil` 表示。无法完成求值时 SHALL 返回空值

#### Scenario: 变换字段并复用结果
- **WHEN** 对 `fields` 枚举或 `lua.field` 构造的字段连续应用只读、可选和必填变换
- **THEN** 每次变换 SHALL 返回保留其余属性及定义来源的副本，输入字段 SHALL 保持不变
- **AND** 方法与旧上下文函数生成的字段 SHALL 能交给同一记录构造器使用

#### Scenario: 跨调用复用节点
- **WHEN** 别名从入口缓存取出上次构造的节点并尝试枚举无法完整取得的字段
- **THEN** 当前别名求值 SHALL 保持未完成，SHALL NOT 将失败视为空记录
- **AND** 内层别名返回后，后续节点操作 SHALL 使用外层求值的上下文

#### Scenario: 别名内编辑节点操作
- **WHEN** 在别名求值块中对类型实参、未重新赋值的局部节点或字段迭代变量请求补全和悬浮
- **THEN** 编辑器 SHALL 按接收者提供对应方法及其签名，SHALL NOT 将类型节点方法混入诊断入口的语法节点

### Requirement: 元编程可根据类型实参生成返回类型包

元编程定义的类型别名 SHALL 能根据类型实参产生有序的返回类型包。函数签名在返回值列表中展开该包时，调用结果 SHALL 保留各返回值的位置、数量和类型。标准库与用户声明 SHALL 使用同一机制，VM SHALL NOT 按函数名决定返回值。

#### Scenario: 同一签名根据格式字面量返回不同数量的值
- **GIVEN** 自定义解码函数的签名展开元编程生成的返回类型包，格式字面量 `"id"` 对应一个整数，`"entry"` 依次对应整数和字符串
- **WHEN** 在两个调用点分别传入这两个字面量，并交换查询顺序
- **THEN** 两次调用 SHALL 分别返回一个值和两个值，各位置的类型 SHALL 与对应格式一致
- **AND** 第二次调用的两个返回值 SHALL 可以分别赋给两个局部变量

### Requirement: 元编程可构造字段回退类型

元编程 SHALL 能用原表类型和后备类型构造保留两者区别的结果类型。标准库与用户声明 SHALL 能使用相同的能力。VM SHALL 按实际绑定的声明和类型处理查询，SHALL NOT 根据函数名或别名的拼写选择行为。

#### Scenario: 标准库与自定义原型函数共用字段回退
- **GIVEN** 标准库 `setmetatable` 与用户的原型函数通过元编程描述相同的原表和后备类型
- **WHEN** 分别查询两个函数的返回值
- **THEN** 两者 SHALL 按相同的原表优先规则提供字段类型和定义来源
- **AND** 构造返回类型本身 SHALL NOT 向原实参及其别名写入后备字段

#### Scenario: 元表与普通字段后备来源独立
- **GIVEN** 一张元表提供元方法和普通工厂方法，原表没有这些成员
- **WHEN** 元表未提供 `__index` 或其 `__index` 指向另一张表
- **THEN** 返回类型 SHALL 保留元表本身作为元方法来源。普通字段读取和补全 SHALL NOT 仅因工厂方法存在于元表上而提供该成员
- **AND** 普通字段查询 SHALL 仍以原表优先，按 `__index` 查找缺少的成员。原始读取 SHALL 只查询原表

#### Scenario: 普通交集保留原有行为
- **GIVEN** 两个记录的同名字段分别为 `boolean` 和 `string`
- **WHEN** 一个声明显式返回两者的交集，另一个用前者作原表、后者作后备类型
- **THEN** 交集的同名字段 SHALL 仍为 `never`，回退类型的同名字段 SHALL 为 `boolean`

### Requirement: 通过 __index 指向的类表推断实例身份

标准库 `setmetatable` 的声明 SHALL 通过元编程表达实例身份。能确定表形式的 `__index` 指向某个类的类表时，返回值 SHALL 具有该类的实例身份，SHALL NOT 要求元表本身就是该类表。字段查询 SHALL 仍遵守[原表优先规则](../vm-field-lookup/spec.md#requirement-普通读取按原表优先的顺序查找字段)。

#### Scenario: 类表自身和独立元表提供相同的后备类
- **GIVEN** 非 `shape` 类 `Player` 的类表以自身为 `__index`，另一个独立元表的 `__index` 也指向该类表
- **WHEN** 分别用这两个元表调用 `setmetatable`，并将两个返回值传给要求 `Player` 实例的形参
- **THEN** 两次传参 SHALL 均通过类身份检查
- **AND** 原始普通表及其已有别名 SHALL NOT 因调用本身获得 `Player` 身份

#### Scenario: 类工厂的原型作为字段后备来源
- **GIVEN** `@declareclass` 工厂返回类原型，元表的 `__index` 指向该原型
- **WHEN** 用新建的表或已经写入字段的局部表构造对象
- **THEN** 返回值 SHALL 展示该类名，提供实例读取属性和原表字段。对原型的写入 SHALL NOT 使另一张表的求值退化为 `any`，通过原表别名完成的写入仍 SHALL 生效
- **AND** 原型自带构造重载时 SHALL NOT 额外匹配函数形式的 `__index`。确定缺少 `__index` 时 SHALL 保留原表字段，不引入普通后备成员

#### Scenario: 同形的普通后备表不提供类身份
- **GIVEN** `__index` 指向一张与非 `shape` 类 `Player` 字段相同的普通表
- **WHEN** 对普通表调用 `setmetatable` 并检查返回值
- **THEN** 返回值 SHALL 能读取后备字段，SHALL NOT 仅凭字段相同而满足 `Player` 的实例要求

### Requirement: 匿名类型在交给 VM 时冻结

元编程 SHALL 能在构造期间修改自己新建的匿名类型，包括建立自引用和相互引用。VM 接收求值结果时 SHALL 冻结根节点和沿类型引用可达的所有节点。后续修改结构 SHALL 通过新建类型实现。

#### Scenario: 递归类型构造完成
- **WHEN** 作者先创建匿名记录，再添加一个以该记录自身为元素类型的数组字段，最后返回该记录
- **THEN** VM SHALL 完成冻结并保留递归关系，读取数组元素时 SHALL 得到原记录类型

#### Scenario: 通过保留的引用访问已冻结的子节点
- **WHEN** 作者保留子节点的引用，将包含它的根类型交给 VM，随后尝试通过保留的引用修改子节点
- **THEN** 宿主 SHALL 拒绝该修改，原类型和已缓存的查询结果 SHALL 保持不变
- **AND** 作者 SHALL 能新建类型并复用未变化的只读子节点，新类型的字段变化 SHALL NOT 影响原类型

### Requirement: 入口缓存与语义快照保持一致

同一入口的调用 SHALL 互斥执行。入口拥有独立的 `cache` 根表。快照失效时宿主 SHALL 原地清空根表，SHALL NOT 允许旧调用向新快照写回结果。

#### Scenario: 普通文件编辑
- **WHEN** 普通项目文件的编辑使语义快照变化，元编程入口仍有效
- **THEN** 入口 SHALL 保持注册，已保存的根表引用 SHALL 看到清空后的状态
- **AND** 继续访问失效的语义对象 SHALL 在用户元编程源码的访问位置报告异常

### Requirement: 缓存闭包保留原有词法环境

宿主 SHALL 允许在入口的 `cache` 中复用 Lua 闭包，并保留 Lua 的词法绑定。宿主 SHALL NOT 将闭包捕获的环境自动替换为后续调用的环境。`push` 等请求专属接口仅在所属入口调用期间有效。该调用结束或取消后，即使语义快照不变，再次使用该接口也 SHALL 在调用处报告错误，不得向任何请求提交结果。

#### Scenario: 同一快照内复用捕获旧提交接口的闭包
- **GIVEN** 首次调用缓存了一个直接使用 `push` 的闭包，随后正常返回
- **WHEN** 同一入口在下一次调用中执行该闭包
- **THEN** 使用旧 `push` 时 SHALL 报错，前后两次调用的结果列表均不得收到该次提交

#### Scenario: 复用闭包并显式传入当前提交接口
- **GIVEN** 缓存的闭包通过形参接收提交函数
- **WHEN** 入口每次调用均传入本次的 `push`，期间协程让出并恢复
- **THEN** 该接口 SHALL 在本次调用恢复后继续有效，结果 SHALL 仅归属提供该接口的调用

### Requirement: 诊断贡献与异常按来源管理

诊断入口 SHALL 只向当前被检查文件提交主诊断，可关联其他文件的位置。未捕获异常 SHALL 丢弃本次调用的全部贡献，清空该入口的缓存并保留其他入口的结果。

#### Scenario: 多条调用路径在同一处出错
- **WHEN** 不同入口在同一个共享函数的同一位置发生异常
- **THEN** 宿主 SHALL 合并主诊断并分别记录用户调用路径
- **AND** 入口修改或移除时 SHALL 只撤回经过它的路径，最后一条路径撤回后清除主诊断
- **AND** 快照更新、后续成功和取消 SHALL NOT 自动清除这些异常，用户可单独或全部清除

### Requirement: 分开统计初始化和运行期

宿主 SHALL 按入口注册周期分别累计初始化与运行期回调的次数、协程运行时间和端到端耗时（wall）。两项时间 SHALL 使用单调时钟按微秒累计，不依赖线程 CPU 时钟。性能 CodeLens SHALL 分阶段展示次数、总值和平均值，显示开关独立于引用计数。

#### Scenario: 回调等待资源
- **WHEN** 一次执行包含异步读取等待或协程让出
- **THEN** wall 时间 SHALL 包括完整的等待间隔，协程运行时间 SHALL 只累计本次执行在该协程恢复到让出或结束之间的各段
- **AND** 仅等待时间过长或累计耗时较高 SHALL NOT 触发慢执行诊断

#### Scenario: 嵌套恢复其他协程
- **WHEN** 协程 A 在执行入口期间同步恢复协程 B，直到 B 让出或结束才继续执行
- **THEN** B 运行期间的耗时 SHALL 计入 A 的 wall 时间，SHALL NOT 计入 A 的协程运行时间

#### Scenario: 内置文档和项目文档使用相同的统计开关
- **WHEN** 内置文件在项目目录之外且没有自己的功能配置
- **THEN** 性能和引用 CodeLens SHALL 分别沿用所属工作区的开关
- **AND** 性能标题 SHALL 使用客户端语言。中文依次显示执行次数、CPU 耗时和真实时间。CPU 耗时沿用累计运行区间，真实时间包含等待

#### Scenario: 查看入口和重新解析文件
- **WHEN** 客户端查看已启用但尚未执行的入口
- **THEN** CodeLens SHALL 显示零次，SHALL NOT 为了读取统计而调用回调
- **WHEN** 同一文件重新解析且别名声明头唯一、对应分段正文未变
- **THEN** 该分段 SHALL 保留累计值并使用新位置。声明撤回、声明头更改或分段正文改变后 SHALL NOT 沿用旧统计

#### Scenario: 单次协程运行时间超限
- **WHEN** 同一入口的同一阶段多次超过单次协程运行时间阈值
- **THEN** 宿主 SHALL 对该阶段保留一条 `slow-metaprogram` 诊断，记录最长单次协程运行时间及超限次数，默认等级为 `Information`
- **AND** 普通快照更新 SHALL 保留仍有效入口的统计，入口撤回或重新注册时 SHALL 清除旧统计及慢执行诊断
- **AND** 初始化超限 SHALL 标记块头。回调正文有非空内容时 SHALL 标记首个非空行，从首个非空白字符到该行末尾，不含换行符
