# 诊断配置

## Purpose

同一项目的多个目录可以共用诊断规则，拆分为多个工作区后仍可继承项目根目录的设置。子目录可以单独启用本模块的检查或调整某条诊断的等级，无需重复列出父目录已经配置的其他规则。

## Requirements

### Requirement: 已启用的内置警告默认覆盖未打开的工作区源码

内置诊断默认等级为 `Warning` 且默认启用时，检查范围 SHALL 为 `Any`。用户配置的等级和检查范围各自独立生效。

#### Scenario: 未打开的源码存在类型问题
- **GIVEN** 项目没有覆盖诊断范围，客户端未打开该源码文件
- **WHEN** 语言服务执行工作区诊断或拉取该文件的诊断
- **THEN** 字段、判空、赋值、参数、返回值、类型转换和重复字段的已启用警告 SHALL 对该文件生效

#### Scenario: 保留用户指定的检查范围和默认关闭项
- **WHEN** 用户将 `type-param-mismatch` 的检查范围设为 `Opened` 或 `None`
- **THEN** 未打开的文件 SHALL 不报告该诊断
- **AND** 默认关闭的文档完整性检查、仅打开文件时启用的提示、库文件和忽略文件的独立范围 SHALL 保持原有行为

#### Scenario: 旧分组兼容说明
- **WHEN** 生成 `diagnostics.neededFileStatus` 和 `diagnostics.severity` 的设置说明
- **THEN** 说明 SHALL 标明 `!` 仅用于覆盖同一层的旧分组配置，并建议新配置使用诊断代码通配符

### Requirement: 赋值诊断定位到出错的值或键

赋值类型不匹配时，诊断 SHALL 指向对应的右值表达式。若错误来自禁止写入的键或只读字段，诊断 SHALL 指向左侧的键表达式或字段名。定位 SHALL NOT 改变类型检查的范围、诊断码或等级。

#### Scenario: 多个赋值目标分别对应右值
- **WHEN** 变量声明、变量重新赋值、字段或下标写入的值类型不相容
- **THEN** 诊断 SHALL 指向对应右值。对于已保存的表，范围 SHALL 留在当前使用处。新表有明确的内层错误时 SHALL 指向能确定的最内层值
- **AND** 赋值给带写入类型的访问器时，类型错误 SHALL 指向右值，禁止写入时 SHALL 指向字段名

#### Scenario: 错误来自禁止的键
- **WHEN** 表的 `never` 兜底明确禁止写入某个键，赋值或直接构造新表时触发该检查
- **THEN** 诊断 SHALL 指向该键。具名键只标名称，方括号键只标括号内的表达式。同一构造式存在多个明确禁止的键时 SHALL 按源码顺序选择首个
- **AND** 已声明的字段发生值类型不匹配时，诊断 SHALL 仍指向值

### Requirement: 表构造式的类型不匹配定位到字段值

赋值、传参或返回新表时，类型不匹配诊断 SHALL 保留原诊断码和外层类型说明。能确定出错字段时，消息 SHALL 从外到内逐层列出字段名或下标、期望类型和实际类型，范围 SHALL 指向最内层能确定的值表达式。

#### Scenario: 可空字段中的嵌套表
- **GIVEN** 参数类型 `Wrapped` 的可选字段 `data` 要求 `Options`，其中 `key` 要求 `PlayerId`
- **WHEN** 传入新表，`data` 是嵌套的新表，`key` 填入普通整数变量
- **THEN** 诊断 SHALL 指向变量，依次说明参数、`data` 和 `key` 的类型不匹配

#### Scenario: 合并指向同一字段的类型错误
- **GIVEN** 联合分支、重载或保护调用的多条签名均不接受一个表构造式
- **WHEN** 能提供字段错误的候选指向同一组源码节点和键，且每层期望类型和实际类型一致
- **THEN** 赋值、传参和返回诊断 SHALL 保留一条完整字段路径，定位到最内层的错误值。结构相同的回调类型即使分别求值也可保留详情
- **AND** 当字段、键或各层类型存在冲突时 SHALL 不选择任一冲突路径。后续重复候选不能消除已发现的歧义。任何可接受该值的候选仍可使检查通过

#### Scenario: 多个候选的失败路径不同
- **WHEN** 联合类型的多个分支或多个重载都不接受构造式，并分别指向不同的字段
- **THEN** 诊断 SHALL 停在有歧义的表层级，SHALL NOT 按候选遍历顺序选择其中某个字段

### Requirement: 回调类型不匹配时展示签名

赋值、传参、返回值及其嵌套字段发生类型不匹配时，诊断 SHALL 对可以取得单一签名的回调显示参数和返回值，并保留可空分支。签名展示 SHALL NOT 改变诊断范围、相容性检查或重载选择。

#### Scenario: 传入要求额外参数的回调
- **WHEN** 注册接口只提供一个整数参数，传入的回调还要求第二个字符串参数，签名不相容
- **THEN** 消息 SHALL 列出两边的参数名和类型，范围 SHALL 指向传入的回调

#### Scenario: 回调本身和返回值都允许为空
- **WHEN** 类型不匹配消息展示带返回值的可空回调
- **THEN** 消息 SHALL 用括号包住整个函数签名，回调自身的空值分支位于括号外，返回值的空值分支仍位于括号内
- **AND** 不可空的回调和无返回项的回调 SHALL 保持原有展示

### Requirement: 类型检查严格度只影响诊断

在源码、可见声明和其他配置相同的条件下，调整类型检查严格度 SHALL 只影响相关诊断的报告。该设置 SHALL NOT 改变类型相容性、子类型关系、重载选择、泛型实参推断、返回类型或流分析结果。

#### Scenario: 调整数字传给整数形参时的检查严格度
- **GIVEN** 实参的静态类型为 `number`，具体值未知，形参要求 `integer`
- **WHEN** 切换该转换的诊断严格度并重新检查调用
- **THEN** 检查器 SHALL 按当前严格度决定是否报告该转换
- **AND** 同一调用的实参类型、签名选择和返回类型 SHALL 保持不变

#### Scenario: 不同严格度下复用同一声明
- **GIVEN** 两处调用使用相同的重载声明和泛型声明，实参类型相同，只有诊断严格度不同
- **WHEN** 分别先检查其中一处，再查询另一处的悬浮和补全
- **THEN** 两处的重载选择、泛型实例化结果和成员类型 SHALL 一致
- **AND** 各处诊断 SHALL 遵守自身的有效设置，不受查询顺序影响

### Requirement: 目录间的诊断映射按诊断 ID 继承

对每个诊断 ID，`Lua.diagnostics.neededFileStatus` 和 `Lua.diagnostics.severity` SHALL 分别选择有匹配项的最高优先级配置层，再在该层内按匹配精度选择，精确 ID 优先于 glob。普通目录设置 SHALL 就近优先，匹配的路径规则 SHALL 沿用[配置继承](../configuration-inheritance/spec.md)规定的优先级。高优先级层只配置其他诊断时 SHALL NOT 遮蔽当前 ID 的继承值。

#### Scenario: 子目录的 glob 覆盖父目录的精确等级
- **GIVEN** 根目录在 `diagnostics.severity` 中将 `unused-local` 设为 `Error`，`vendor/.luarc.json` 将 `unused-*` 设为 `Hint`
- **WHEN** 查询 `vendor/a.lua` 和 `src/a.lua` 的 `unused-local` 等级
- **THEN** 两处 SHALL 分别为 `Hint` 和 `Error`
- **AND** 移除子目录的 glob 后，`vendor/a.lua` SHALL 恢复为 `Error`

#### Scenario: 同一层的精确等级优先于 glob
- **GIVEN** 同一配置块在 `diagnostics.severity` 中将 `unused-*` 设为 `Hint`，将 `unused-local` 设为 `Error`
- **WHEN** 分别以两种键顺序读取该配置
- **THEN** `unused-local` SHALL 始终为 `Error`，`unused-function` SHALL 始终为 `Hint`

#### Scenario: 同层多个 glob 匹配时优先采用非通配符字符更多的模式
- **GIVEN** 同一 `diagnostics.severity` 对象将 `unused-*` 设为 `Warning`，将 `*-local` 设为 `Error`
- **WHEN** 查询 `unused-local` 的等级
- **THEN** `unused-*` 有七个非通配符字符，`*-local` 有六个，等级 SHALL 为 `Warning`

#### Scenario: 同层等精度 glob 使用固定顺序
- **GIVEN** 同一 `diagnostics.neededFileStatus` 对象将 `unused-*` 设为 `Opened`，将 `*-vararg` 设为 `Any`
- **WHEN** 交换两个键的书写顺序并重新加载配置
- **THEN** 对 `unused-vararg` 选取的生效范围 SHALL 保持一致，不依赖对象遍历顺序
- **AND** 在同层为 `unused-vararg` 指定精确值后 SHALL 使用该值

#### Scenario: 外层项目的路径规则用 glob 覆盖库内的精确设置
- **GIVEN** 根目录的 `[./vendor/]` 在 `diagnostics.neededFileStatus` 中将 `unused-*` 设为 `Opened`，`vendor/.luarc.json` 的 `[./a.lua]` 将 `unused-local` 设为 `Any`
- **WHEN** 查询 `vendor/a.lua` 的 `unused-local` 生效范围
- **THEN** 该诊断 SHALL 使用外层项目指定的 `Opened`

#### Scenario: 父子目录分别启用不同的诊断
- **GIVEN** `check-api` 和 `check-sql` 默认均关闭，根目录将 `check-api` 设为 `Any`，`server/` 只将 `check-sql` 设为 `Any`，没有其他设置干预
- **WHEN** 检查同一工作区内的 `server/main.lua`、`server/db/query.lua` 和 `client/main.lua`
- **THEN** 两个服务端文件 SHALL 同时启用 `check-api` 和 `check-sql`，客户端文件 SHALL 启用 `check-api` 并保持 `check-sql` 关闭

#### Scenario: 子目录只覆盖一条诊断的等级
- **GIVEN** 根目录将 `check-api` 和 `check-sql` 的等级设为 `Warning`，`server/` 仅将 `check-api` 改为 `Error`，没有其他设置干预
- **WHEN** 查询 `server/` 中文件的诊断等级
- **THEN** `check-api` SHALL 为 `Error`，`check-sql` SHALL 保持 `Warning`
- **AND** 删除子目录对 `check-api` 的设置后，下一次读取生效配置时该项 SHALL 恢复为父目录的 `Warning`

#### Scenario: 子工作区只覆盖一条诊断的等级
- **GIVEN** 项目拆分为 `server/` 和 `client/`，项目根目录将 `check-api` 和 `check-sql` 的等级设为 `Warning`
- **WHEN** `server/` 仅将 `check-api` 改为 `Error`
- **THEN** `server/` 中 `check-api` SHALL 为 `Error`，`check-sql` SHALL 仍为 `Warning`
- **AND** `client/` 中两条诊断 SHALL 仍为 `Warning`

#### Scenario: 子目录撤销所有上层对单条诊断的等级设置
- **GIVEN** 一条诊断的默认等级为 `Warning`，客户端设为 `Hint`，根目录设为 `Error`，没有其他设置干预
- **WHEN** 子目录在 `diagnostics.severity` 中将该诊断 ID 的值设为 `null`
- **THEN** 该诊断 SHALL 使用 `Warning`，其他诊断 ID 的等级 SHALL 保持原有继承结果

### Requirement: 目录间的诊断禁用列表默认继承

子目录的 `Lua.diagnostics.disable` SHALL 默认保留上层的有效禁用项并加入本层列出的诊断 ID。子目录 SHALL 能显式屏蔽继承的禁用项。

#### Scenario: 子目录追加一项禁用规则
- **GIVEN** 根目录禁用 `unused-local`，`server/` 只列出 `unused-function`，没有其他设置干预
- **WHEN** 读取 `server/db/query.lua` 和 `client/main.lua` 的有效禁用列表
- **THEN** 服务端文件的列表 SHALL 包含两项，客户端文件的列表 SHALL 只包含 `unused-local`

#### Scenario: 显式屏蔽后再恢复继承
- **GIVEN** 根目录禁用 `unused-local`，`server/` 将 `Lua.diagnostics.disable` 设为 `["- ...", "unused-function"]`
- **WHEN** 读取 `server/main.lua` 的有效禁用列表
- **THEN** 该列表 SHALL 只包含 `unused-function`，根目录和兄弟目录的配置 SHALL 保持不变
- **AND** 撤销屏蔽并保留本层条目后，该列表 SHALL 再次包含两项

### Requirement: 语义诊断按 ID 前缀和 glob 批量配置

内置语义诊断 SHALL 使用表达用途的分类前缀。语言服务 SHALL 按诊断 ID 匹配 `Lua.diagnostics.disable`、`Lua.diagnostics.severity` 和 `Lua.diagnostics.neededFileStatus` 中的精确名称与 glob。内置和元编程诊断 SHALL 共用该机制，批量配置 SHALL NOT 要求独立的分组声明。新配置与补全 SHALL 使用上述三个入口。

#### Scenario: 用同一模式调整一类诊断的等级和生效范围
- **GIVEN** 项目将 `unused-*` 的等级设为 `Warning`，生效范围设为 `Opened`
- **WHEN** 检查含未使用局部变量和未使用函数的文件
- **THEN** 两条诊断 SHALL 在文件打开时以 `Warning` 报告，关闭后不再按此规则报告，其他类别的诊断 SHALL 不受影响

#### Scenario: 元编程诊断无需单独声明分组
- **GIVEN** 项目通过元编程注册 `myproject-invalid-event` 和 `myproject-invalid-path`，均未声明 `group`
- **WHEN** 用户在配置或抑制注解中使用 `myproject-*`
- **THEN** 两条诊断 SHALL 均可匹配该模式，不需要预先注册组名

#### Scenario: 缺少文档的诊断默认关闭
- **WHEN** 没有配置诊断生效范围
- **THEN** `cats-missing-local-export`、`cats-missing-global` 和 `cats-incomplete-signature` 的生效范围 SHALL 为 `None`
- **WHEN** 旧配置将 `luadoc` 组的文件范围显式设为 `Any`
- **THEN** 三项检查 SHALL 遵循旧组的设置，同层 `diagnostics.neededFileStatus` 中的 `None!` SHALL 覆盖该分组

#### Scenario: 通过兼容层读取旧分组设置
- **GIVEN** 旧项目设置了 `Lua.diagnostics.groupSeverity` 或 `Lua.diagnostics.groupFileStatus`
- **WHEN** 服务端读取旧配置
- **THEN** 兼容层 SHALL 按原有组成员及普通诊断改名映射转换设置，保留对应诊断的等级或生效范围
- **AND** 旧 `unused` 组对 `trailing-space` 和 `unreachable-code` 所指规则的设置 SHALL 仍然生效，即使它们的 ID 不匹配 `unused-*`

### Requirement: 小写全局变量的类声明

报告 `lowercase-global` 时，语言服务 SHALL 跳过直接绑定了 `@class` 的赋值目标。

#### Scenario: 声明类表与使用类类型
- **WHEN** 一个小写全局变量直接绑定类声明，另一个小写全局变量只用 `@type` 引用该类
- **THEN** 仅前者 SHALL 获得类声明豁免

### Requirement: 声明文件中的宿主约定

语言服务 SHALL 识别文件顶层的 `@meta`，包括不带名称、带名称和以 `_` 占位的标记。声明文件 SHALL 跳过 `unused-function` 和 `unused-vararg`。同一 Scope 可见的声明文件直接写入共享环境的全局名 SHALL 免于 `lowercase-global` 和 `global-element`，包括其他文件对该全局名的赋值。

#### Scenario: 宿主按约定调用脚本中的全局函数
- **GIVEN** 声明文件描述全局回调的签名，普通文件将函数赋给该全局名
- **WHEN** 检查两个文件
- **THEN** 同名赋值 SHALL 免于两条全局声明提示，拼写不同的全局名 SHALL 仍按配置检查
- **AND** 实参类型、普通局部变量和函数文档 SHALL 仍按各自的规则检查

#### Scenario: 声明可见性与撤回
- **WHEN** 声明文件只写入同名局部变量、普通表字段或私有环境
- **THEN** 这些写入 SHALL NOT 使其他文件中的同名全局获得豁免
- **AND** 当最后一份可见的同名全局声明被撤回或移除 `@meta` 时，后续诊断 SHALL 恢复普通检查。目录名 `meta` 本身不授予豁免

#### Scenario: 弃用诊断附带声明中的替代建议

- **WHEN** 已经命中 `deprecated` 诊断，且可确定的声明在 `@deprecated` 同一行写有说明
- **THEN** 诊断 SHALL 在本地化提示后附上说明原文。说明前可用单独的 `#` 分隔，正文中的编号、百分号等字符 SHALL 原样保留
- **AND** 同一读取涉及多个定义时，只有来源明确且说明一致才附上说明。说明缺失或冲突时 SHALL 保留原提示。跨文件增改和撤回说明 SHALL 随声明快照生效
- **AND** 说明 SHALL NOT 改变已弃用的判断条件、诊断范围、级别和标签。类、字段和方法的说明 SHALL 分别来自自己的标记

#### Scenario: 类前的弃用标记不传给首个字段
- **WHEN** 同一注解组在 `@class` 前标记 `@deprecated`，随后列出若干 `@field`
- **THEN** `deprecated` 诊断 SHALL 对承接该类的变量沿用已有的弃用检查，不得将类标记转给首个字段
- **AND** 字段前的独立弃用标记 SHALL 只用于该字段，字段读写均保留诊断。同组的类标记和字段标记互不消耗
- **AND** 后续类声明、注解换组或类声明与语句之间的空行 SHALL 阻止类标记传给无关变量

#### Scenario: 跨文件读取已弃用的全局名

- **WHEN** 读取默认共享环境的全局名，读点可见的整名赋值均带有 `@deprecated`
- **THEN** 诊断 SHALL 标记读取位置，不论赋值来自构造式、另一个全局名、字段、局部表或函数声明。给表追加成员 SHALL NOT 取消整名标记
- **AND** 标记 SHALL NOT 传播到被引用的原名、同名局部变量或私有环境。存在未弃用的可见赋值时不报告。更新或撤回声明后 SHALL 重新判断

#### Scenario: 声明文件定义并导出已弃用的模块
- **GIVEN** 声明文件将本文件的局部变量或全局名标记为弃用
- **WHEN** 顶层语句在该名称下声明静态成员，或直接返回该名称作为唯一的模块导出
- **THEN** 这些位置的根名称 SHALL 不报告 `deprecated`
- **AND** 实参、赋值右侧、动态下标、函数体内的使用及已弃用字段的读写 SHALL 继续检查。普通文件不享受此豁免

#### Scenario: 只有注解的空声明桩
- **WHEN** 内置声明或顶层标有 `@meta` 的文件中，声明了必需返回值的函数体为空或只含注解
- **THEN** 语言服务 SHALL 跳过该函数的 `missing-return`。普通文件中的同类函数 SHALL 在结束关键字处保留报告
- **AND** 赋值、嵌套函数声明等实际语句 SHALL 继续参与返回检查。自然落尾的诊断位置 SHALL 取最后一条 Lua 语句的末尾，不受后续注解影响

#### Scenario: 普通文件保留未用声明检查
- **WHEN** 普通 Lua 文件和声明文件各自定义未使用的带变参局部函数
- **THEN** 普通文件 SHALL 保留 `unused-function` 和 `unused-vararg`，即使函数体为空

### Requirement: 全局函数的说明文字

紧贴全局函数声明的独立 LuaDoc 正文 SHALL 满足无参且无返回值函数的文档要求。说明文字 SHALL NOT 代替形参和返回值的注解。

#### Scenario: 说明与声明相邻
- **WHEN** 全局函数前紧贴非空的三横线说明
- **THEN** `cats-missing-global` SHALL 不再报告整个函数缺少文档
- **AND** 上一条语句的行尾注释、隔有空行的说明和单独的未知注解 SHALL NOT 满足该要求

### Requirement: 编译期错误使用统一前缀

解析阶段和绑定阶段报告的编译期错误 SHALL 统一以 `syntax-` 开头。解析错误 SHALL 沿用解析器的完整错误名，绑定错误 SHALL 使用小写、连字符分词的名称。前缀只影响对外错误码，诊断内容和源码位置 SHALL 保持不变。

#### Scenario: 解析和绑定错误使用同一前缀
- **WHEN** 解析器分别报告缺少表达式、缺少结束符、循环外的 break 和无效字符串转义
- **THEN** 对外错误码 SHALL 分别为 `syntax-expected-expression`、`syntax-expected-end`、`syntax-break-outside-loop` 和 `syntax-invalid-string-escape`
- **WHEN** 绑定阶段发现给常量赋值
- **THEN** 对外错误码 SHALL 为 `syntax-set-const`

#### Scenario: 函数捕获的上值超过编译器限制
- **WHEN** 一个词法函数直接读写外部绑定，或为嵌套函数转发该绑定，能确定所需上值超过所选运行时允许的数量
- **THEN** 完整绑定诊断 SHALL 用 `syntax-upvalue-limit` 标记该函数首次超限的引用并提示上限。Lua 5.1 与 LuaJIT 的上限为 60，Lua 5.2 至 5.5 为 255
- **AND** 每个函数按绑定去重，包含写入和捕获的隐式接收者。Lua 5.2 及以后版本的全局访问按实际环境绑定计数。当前函数自己的局部绑定和可能由编译器内联的常量 SHALL NOT 计入

### Requirement: 按来源区分语法诊断级别

语法诊断中，只有阻止 Lua 代码编译的问题 SHALL 使用 `Error`。LuaCats 注解内部的语法错误 SHALL 使用 `Warning`，保留原有 `syntax-` 诊断码、位置和抑制规则。快速诊断和完整诊断 SHALL 使用相同的级别。

#### Scenario: 注解和正文使用同一错误码
- **WHEN** 类型注解中的字符串和 Lua 字符串都包含非法转义
- **THEN** 两条诊断 SHALL 同为 `syntax-invalid-string-escape`，前者为 `Warning`，后者为 `Error`
- **AND** 注解内嵌的表达式解析失败 SHALL 同样使用 `Warning`

#### Scenario: 注释本身未闭合
- **WHEN** 包含注解的 Lua 长注释缺少闭合符号
- **THEN** `syntax-unfinished-comment` SHALL 使用 `Error`

#### Scenario: 表达式换行时插入诊断指令
- **WHEN** `@diagnostic disable-next-line` 出现在下一行的参数分隔逗号或二元运算符之前
- **THEN** 解析器 SHALL 继续解析原表达式，指令 SHALL 只抑制下一行指定的诊断

### Requirement: 配置和抑制注解按诊断 ID 匹配 glob

`Lua.diagnostics.disable` 和源码诊断抑制注解 SHALL 支持使用 `*` 匹配诊断 ID 中的任意字符序列。显式模式 SHALL 同时适用于普通诊断和带 `syntax-` 前缀的编译期错误。无参数禁用注解 SHALL 保留对编译期错误的报告。

#### Scenario: 批量禁用并精确恢复
- **WHEN** 源码先按 `unused-*` 禁用诊断，再按 `unused-function` 恢复
- **THEN** 此次禁用 SHALL 不再影响 `unused-function`，其他匹配的诊断 SHALL 仍被禁用

#### Scenario: 显式禁用模式与无参数禁用的区别
- **WHEN** 同一文件包含普通诊断和编译期错误
- **THEN** 在各自的生效范围内，禁用 `syntax-*` SHALL 只抑制编译期错误，显式禁用 `*` SHALL 抑制两类诊断
- **AND** 无参数的 `@diagnostic disable` SHALL 只抑制普通诊断

### Requirement: 普通诊断 ID 与语法错误码的改名兼容规则

普通诊断 ID 改名时，语言服务 SHALL 维护历史名称到当前名称的映射。原本接受这些名称的配置与源码抑制入口 SHALL 长期兼容普通诊断的旧名。语法错误码改名后，禁用配置与源码抑制注解无需兼容旧码。两类诊断的补全、快速修复生成的内容、当前用法文档和 LSP 诊断输出 SHALL 统一使用当前名称。

本次 LuaCats 诊断前缀调整以 V3.19.4 发布的名称为兼容边界。内置注解诊断 SHALL 使用 `cats-` 前缀。配置和源码抑制 SHALL 接受对应的 V3 精确 ID，旧 `luadoc` 分组 SHALL 沿用原成员。语言服务 SHALL NOT 为本次更名保留仅在 V4 预览版或开发阶段使用的名称，也不得改写用户定义的诊断名或 glob。

#### Scenario: V3 注解诊断仍可配置和抑制
- **GIVEN** 项目使用 `undefined-doc-name` 设置等级，并用 `doc-field-no-class` 抑制一条字段注解诊断
- **WHEN** 语言服务检查未定义的注解类型名和没有所属类的字段注解
- **THEN** 未定义类型 SHALL 按设置的等级报告 `cats-undefined-name`，字段诊断 SHALL 被抑制
- **AND** 补全、快速修复和诊断报告 SHALL 使用 `cats-undefined-name` 和 `cats-field-no-class` 等当前 ID

#### Scenario: 预览版的旧前缀不匹配新 ID
- **WHEN** 配置或源码抑制使用 `doc-undefined-name` 或 `doc-*`
- **THEN** 两者 SHALL NOT 匹配 `cats-undefined-name`，`cats-*` SHALL 匹配该诊断
- **AND** `doc-*` 仍 SHALL 按普通 glob 规则匹配项目自行注册的 `doc-custom`
- **AND** `invalid-operator` 和 `invalid-format-tag` SHALL NOT 作为 `cats-invalid-operator` 和 `cats-invalid-format-tag` 的别名

#### Scenario: 使用旧 ID 配置和抑制诊断
- **GIVEN** 用户通过 `no-unknown` 配置诊断等级，并在其中一个位置用旧 ID 抑制该诊断
- **WHEN** 两处代码均触发 `cannot-infer-type`
- **THEN** 被抑制的位置 SHALL 不报告该诊断，另一处 SHALL 按配置的等级报告 `cannot-infer-type`
- **AND** 旧 ID SHALL NOT 被报告为未知诊断，补全 SHALL 只提供当前 ID

#### Scenario: 已改名的语法错误码
- **WHEN** 客户端收到已改名的语法错误
- **THEN** LSP 诊断 SHALL 使用当前错误码，SHALL NOT 为兼容旧码重复上报同一错误
- **AND** 原本支持按错误码抑制的配置与源码注解 SHALL 支持当前错误码，旧码不要求继续生效

### Requirement: 移除冗余空返回提示并标明失效的抑制注解

语言服务 SHALL NOT 再提供内置诊断 `redundant-return`。旧配置 SHALL 继续接受该名称，不将它映射到其他诊断。源码抑制注解引用已移除且没有当前声明的该 ID 时，语言服务 SHALL 在名称范围内通过 `unknown-diag-code` 提示诊断已移除。诊断名补全、生成的配置候选和内置诊断输出 SHALL NOT 包含该 ID。

#### Scenario: 函数末尾显式空返回
- **WHEN** 没有必需返回值的函数以空 `return` 结束
- **THEN** 语言服务 SHALL NOT 将该语句标记为冗余
- **WHEN** 声明必须返回一个数字的函数以空 `return` 结束
- **THEN** 语言服务 SHALL 保留 `missing-return-value`，不再同时提示删除该语句

#### Scenario: 旧抑制注解不影响返回值数量检查
- **GIVEN** 用户已在配置和下一行抑制注解中禁用 `redundant-return`
- **WHEN** 函数返回了超过声明上限的值
- **THEN** 语言服务 SHALL 在多出的值处报告 `redundant-return-value`，在抑制注解的 `redundant-return` 处报告 `unknown-diag-code`，并说明诊断已移除

### Requirement: 淡化未使用的局部函数和变参

语言服务 SHALL 为 `unused-function` 和 `unused-vararg` 诊断附加 `DiagnosticTag.Unnecessary`，范围覆盖各自未使用的声明。

#### Scenario: 局部函数和变参均未使用
- **WHEN** 客户端收到同一个局部函数的 `unused-function` 和 `unused-vararg` 诊断
- **THEN** 前者 SHALL 从 `local` 开始，覆盖函数体直到配对的 `end` 结束
- **AND** 后者 SHALL 只覆盖变参声明，两条诊断 SHALL 各自保留淡化标签

#### Scenario: 已使用的函数有未使用的命名变参
- **WHEN** Lua 5.5 函数已被调用，但命名变参未被读取
- **THEN** `unused-vararg` 的范围 SHALL 包含省略号和变参名，SHALL NOT 扩展到函数体

### Requirement: 提示闭包读取依赖的初始化顺序

当局部变量（包括函数）的前置声明因回调执行时机不明而采用[宽容规则](../ast-snapshot/spec.md#scenario-闭包引用前置声明的局部函数)时，语言服务 SHALL 在局部变量的声明名称处给出一条 `type-assumed-initialized` 提示，说明分析假定闭包执行时该变量已完成初始化。默认等级为 `Hint`，默认仅在已打开的文件中显示，不附加 `Unnecessary` 标签。关闭提示 SHALL NOT 改变闭包读点的类型。

#### Scenario: 同一声明由多个回调读取
- **WHEN** 同一个前置声明被多个提前注册或转存的回调读取，分析依赖对执行时机的假定
- **THEN** 语言服务 SHALL 按局部绑定去重，只在声明名称处提示一次，不在各个读取处重复提示

#### Scenario: 读取不依赖宽容规则
- **WHEN** 函数只是互相引用，或已经能证明回调在赋值后才传出
- **THEN** 语言服务 SHALL NOT 仅因声明早于赋值而给出该提示

### Requirement: 提示实例字段的非空假定

当[未声明的实例字段](../ast-snapshot/spec.md#scenario-可空表达式初始化未声明的实例字段)依赖初始化假定把可空值中的 `nil` 对外标为 `nil~` 时，语言服务 SHALL 在赋值的字段名上给出 `type-assumed-initialized` 提示，说明可通过显式声明可空字段来保留检查。默认仅在已打开文件中显示 `Hint`，不附加 `Unnecessary` 标签。

#### Scenario: 写入值已经只含推测空值
- **WHEN** 未声明的实例字段初始化为 `string?~`，没有确定的空值需要放宽
- **THEN** 语言服务 SHALL NOT 为该写入增加 `type-assumed-initialized` 提示

#### Scenario: 实例读取有原型默认值保证
- **WHEN** 赋入的值可空，读取时有[确定的原型默认值](../class-fields/spec.md#scenario-清空实例字段后读取原型默认值)
- **THEN** 语言服务 SHALL NOT 为该写入给出 `type-assumed-initialized` 提示。同一方法中其他依赖初始化假定的字段 SHALL 仍然提示

#### Scenario: 提示与读取独立
- **WHEN** 其他方法多次读取同一字段，或用户抑制该提示
- **THEN** 语言服务 SHALL NOT 在读取处重复提示，也不改变任何读点的类型
- **AND** 显式声明、直接清空、仅有 `nil`、仅有 `any` 或不含 `nil` 的赋值 SHALL NOT 触发该提示

### Requirement: 通过快速修复抑制诊断

对于支持源码抑制的 Lua 诊断，语言服务 SHALL 在 `textDocument/codeAction` 的 `quickfix` 中提供禁用本行和禁用本文件的编辑。编辑 SHALL 使用当前诊断名称，不修改工作区配置，不为其他来源或未知名称写入注解。

#### Scenario: 客户端没有附带诊断列表
- **WHEN** 客户端发送空的代码操作上下文，或仅提供 `only` 筛选器
- **THEN** 语言服务 SHALL 将缺失的诊断列表视为空列表，不产生诊断快速修复，也不抛出内部错误
- **AND** 与诊断无关的选区操作 SHALL 继续遵循范围和 `only` 的筛选条件

#### Scenario: 只禁用目标行
- **WHEN** 选择针对某行的禁用操作
- **THEN** 编辑 SHALL 在该行前按原缩进插入 `---@diagnostic disable-next-line: 名称`。若上一行已有指定名称的单行禁用注解，SHALL 追加名称，保留原有禁用效果
- **AND** 同一行的同名诊断只提供一次操作，其他行的同名诊断仍然有效

#### Scenario: 禁用整个文件
- **WHEN** 一次请求中包含多条同名诊断
- **THEN** 语言服务 SHALL 对该名称只提供一次文件级操作，在文件开头插入 `---@diagnostic disable: 名称`，保留字节序标记、首行解释器指令和原换行符
- **AND** 编辑 SHALL NOT 把抑制注解插入字符串和多行注释正文，或用外层文件抑制操作覆盖有独立抑制范围的元编程块

### Requirement: 区分函数自然结束时的返回诊断等级

语言服务 SHALL 按返回契约区分函数自然结束的诊断。两种诊断的默认文件范围均为 `Any`，允许分别配置等级和禁用。

#### Scenario: 未声明返回类型
- **WHEN** 函数没有声明返回契约，一条可达路径返回值，另一条路径自然结束
- **THEN** 语言服务 SHALL 默认以 `Hint` 等级报告 `implicit-return`，用户显式配置的等级优先

#### Scenario: 声明了返回类型
- **WHEN** 函数声明了必需的返回值，但存在自然结束的可达路径
- **THEN** 语言服务 SHALL 默认以 `Warning` 等级报告 `missing-return`
- **AND** 允许省略全部返回值的签名 SHALL NOT 仅因自然结束收到上述诊断

### Requirement: 按局部变量名排除未使用提示

服务端 SHALL 按声明所在文档读取 `Lua.diagnostics.unusedLocalExclude`。`unused-local` 和 `unused-function` SHALL 分别对局部变量名和局部函数名执行 glob 匹配，排除命中的名称，并保留对其他名称的检查。

#### Scenario: 通配符与完整名称并用
- **GIVEN** 排除规则包含 `ll_*` 和 `reserved`
- **WHEN** 检查未使用的局部变量 `ll_1`、`ll_2`、`ll`、`xx` 和 `reserved`
- **THEN** `unused-local` SHALL 仅标记 `ll` 和 `xx`

#### Scenario: 局部函数名称排除
- **WHEN** 设置 `test_*` 并声明两个未使用的局部函数 `test_case` 和 `other`
- **THEN** `unused-function` SHALL 仅标记 `other`

### Requirement: 不可调用值与不支持的运算

`type-not-callable` 和 `type-invalid-operator` SHALL 属于 `type-check` 组，默认级别为 `Warning`，文件状态为 `Any`。两项检查 SHALL 使用读点已收窄的类型，并遵守诊断开关和不可达代码规则。

#### Scenario: 调用目标的类型
- **WHEN** 调用已确定不可调用的值，包括省略括号传入字符串时误用的字符串变量
- **THEN** `type-not-callable` SHALL 标记被调用的表达式，SHALL NOT 标记实参
- **AND** 函数、可调用类、继承的调用签名及基础类型的调用扩展 SHALL 被接受
- **AND** 可选链 SHALL 按运行时配置跳过短路分支，普通调用的空值风险交给 `type-need-check-nil`
- **AND** 对没有类声明的普通表，只有直接构造或直接绑定该构造式时才凭表值判断。通过动态注册表取得的表 SHALL NOT 仅因缺少调用签名而报警

#### Scenario: 运算符和声明
- **WHEN** 检查算术、位运算、连接、长度、有序比较及相应的复合赋值
- **THEN** `type-invalid-operator` SHALL 标记不支持的运算符。相等比较和逻辑运算 SHALL NOT 触发此项检查
- **AND** 原生合法的数值运算及字符串连接 SHALL 继续有效。允许自定义行为的运算 SHALL 复用 `@operator` 的候选选择，所有适用签名都显式返回 `never` 时拒绝这组操作数
- **AND** 无声明时 SHALL 尊重运行时的隐式转换。允许转换的数字字符串和可能为数字的宽字符串不报错，确定不能转换的字符串字面量仍报错
- **AND** 残缺的运算、无法求值的操作数和不返回的表达式 SHALL NOT 单独产生此诊断

#### Scenario: 二元运算中的关联读点
- **WHEN** 两个操作数读取同一个稳定局部绑定，或读取同一次调用返回组中的两个稳定局部变量
- **THEN** 同一绑定 SHALL 只检查同一成员与自身的组合。同次调用 SHALL 只检查在读点可达的各组，组内各位置仍按联合规则检查，缺项按空值处理
- **AND** 括号和反向比较 SHALL 保留上述关联。不同绑定的独立来源、不同调用、重赋值、闭包改写或读点类型断言 SHALL NOT 据此建立关联

#### Scenario: 联合、可空和推测成员
- **WHEN** 运算或调用涉及联合类型
- **THEN** 默认 SHALL 检查每个明确分支。`Lua.type.weakUnionCheck` 开启时，存在可行组合即可通过。`Lua.type.weakNilCheck` 开启时忽略可空联合的空值分支
- **AND** 推测成员 SHALL NOT 触发警告，也 SHALL NOT 掩盖其他确定非法的成员。`integer?~` 的整数分支仍参与检查，`integer?` 的空值分支默认也参与检查

### Requirement: 多组返回值的文档覆盖范围

`cats-incomplete-signature` 和 `cats-missing-global` SHALL 使用已声明返回组的最大展开宽度判断文档是否缺项。

#### Scenario: 不同宽度的返回组
- **WHEN** 一个函数声明成功时返回两项、失败时只返回一项
- **THEN** 两种返回语句 SHALL 均视作已覆盖。第三项仍缺少文档
- **AND** 无法确定展开上限或返回项可变长时 SHALL NOT 据此推断缺少文档

### Requirement: 按函数可见范围检查签名文档

`cats-missing-public-signature` 和 `cats-missing-internal-signature` SHALL 是可分别启用的 Warning，默认检查范围为 `None`。保留原有 `cats-missing-local-export` 的范围和文档判定。

#### Scenario: 公开接口与内部函数分别启用
- **WHEN** 模块通过首个返回值直接返回函数，或将函数作为返回表上可确定的直接成员导出
- **THEN** 公开检查 SHALL 识别函数定义、方法、字段赋值、表构造式和本文件可解析的局部别名。全局函数和全局表具名函数也纳入公开检查
- **AND** 未导出的局部函数、内部表具名函数和受访问权限限制的成员 SHALL 归入内部检查。作为调用实参的匿名回调 SHALL NOT 因开启这两条规则而需要文档
- **AND** 同一函数有多个公开导出位置时 SHALL 只检查一次。已被覆盖的导出位置和模块第二个返回值 SHALL NOT 使局部函数被归入公开检查

#### Scenario: 严格检查与已有规则同时开启
- **WHEN** 仅有文字说明或尚无任何参数和返回注解
- **THEN** 严格检查 SHALL 逐项提示缺失的参数和显式返回值文档，包含变参，排除 `self` 和 `_`。没有需记录的参数和返回值时 SHALL 接受函数的文字说明
- **AND** 对同一缺项，已有 `cats-incomplete-signature`、`cats-missing-global` 和新规则 SHALL 按此顺序只保留第一条有效提示。导出函数已报告具体缺项时 SHALL NOT 再提示整体缺少导出文档。被配置或源码抑制的提示 SHALL NOT 遮蔽其他有效规则

#### Scenario: 分支中的返回值
- **WHEN** 同一函数在条件分支、循环或嵌套语句块中返回值
- **THEN** 以上四条签名规则 SHALL 按归属于该函数的可达返回语句检查，按已声明返回组的最大展开宽度计算文档覆盖范围。每个缺少文档的位置只标记源码中最早的对应表达式
- **AND** 内层函数的返回值 SHALL NOT 计入外层签名。未开始写参数或返回注解时，`cats-incomplete-signature` 仍保持静默

#### Scenario: 同一行的函数分别检查自己的签名
- **GIVEN** 带参数或返回注解的函数与内层函数或下一条函数声明在同一行
- **WHEN** 检查 `cats-undefined-param` 和签名文档缺项
- **THEN** 每个函数 SHALL 只使用绑定到自身的注解组，未绑定的函数 SHALL NOT 借用同行函数的参数或返回声明
- **AND** 外层参数注解中的拼写错误 SHALL 仍定位到该参数名，即使内层声明了同名参数。直接作为实参的匿名函数 SHALL 检查自己的注解组

### Requirement: 数值循环起点

`count-down-loop` SHALL 在上界为字面量 1 时使用起点局部变量在读点的确定数字值，括号与一元负号按表达式计算。取不到确定值时保留原有启发式检查。

#### Scenario: 递增循环到 1
- **WHEN** 起点为已知负数或正数局部变量的相反数
- **THEN** 检查器 SHALL NOT 建议负步长，重赋为大于 1 的起点后 SHALL 继续提示缺失的负步长
