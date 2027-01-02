# VM 内置类型

## Purpose

为 VM 的基础语义提供统一的内置类型表示，使类型注解、别名和普通函数签名可共享这些类型，并为后续收窄保留其值域区别。

## Requirements

### Requirement: 基础类型独立于标准库声明

VM SHALL 直接提供基础类型及其类型关系。没有加载标准库 meta 时，基础类型仍 SHALL 可用于注解解析、类型名补全和类型检查。标准库与用户声明 SHALL 可以扩展基础类型的成员，不改变基础类型的值域。

#### Scenario: 未加载标准库
- **WHEN** 工作区没有加载任何标准库 meta，用户在注解中使用 `integer`、`number`、`string` 和 `table`
- **THEN** 类型名补全 SHALL 提供这些名称，注解 SHALL 不产生未定义类型诊断
- **AND** 整数 SHALL 满足数字类型要求，泛型表 SHALL 仍按键和值的类型检查

#### Scenario: LuaJIT 的 cdata 基础类型
- **WHEN** 注解使用 `cdata` 或类继承 `cdata`
- **THEN** VM SHALL 将其与 `userdata`、普通数字区分。LuaJIT 的长整数字面量和虚数 SHALL 满足 `cdata` 类型，虚数 SHALL 保留自身的具体类型

#### Scenario: LuaJIT 的类型标签用于比较和收窄
- **WHEN** 使用 LuaJIT 标准库签名，比较 `type` 或其稳定别名的返回值与类型标签
- **THEN** 服务端 SHALL 在标准 Lua 的八种标签之外提供 `cdata`。比较成立和不成立时 SHALL 按重载筛选原有联合成员，保留匹配的 FFI 类身份
- **AND** 标准 Lua 5.1 至 5.5 的类型标签 SHALL 仍为八种。替换为普通同名函数后 SHALL NOT 依据名称推导收窄

#### Scenario: 标准库的原生对象
- **WHEN** 查询标准 Lua 或 LuaJIT 的文件句柄，或 LuaJIT 的 FFI 库命名空间和字符串缓冲区实例
- **THEN** 标准库声明 SHALL 提供 `userdata` 基础类型，保留各自的具体类名和方法。对应的库表 SHALL 仍是 `table`
- **AND** `ffi.C` 和 `ffi.load` 返回的命名空间对未声明的字符串键 SHALL 回退到 `any`，具名声明仍优先
- **AND** 禁用字符串缓冲区模块后，文件写入签名 SHALL NOT 引入对该模块的类型引用

#### Scenario: 扩展声明的生命周期
- **WHEN** 项目为 `string` 添加方法，随后撤回该声明
- **THEN** 添加时字符串实例 SHALL 能查到该方法，撤回后 SHALL 不再提供该声明贡献的成员
- **AND** 两次查询中的基础类型 `string` SHALL 均可用

### Requirement: 基础类型的成员回退不传递类型身份

为 VM 内置基础类型声明成员来源时，VM SHALL 通过通用字段回退查询来源类型的成员，SHALL NOT 据此把基础类型视为来源类型的子类。VM 固有的基础类型关系和[普通类继承基础类型](../class-fields/spec.md#requirement-基础类型沿继承链传递)的规则 SHALL 保持不变。

#### Scenario: 字符串可用库表成员但不能代替库表
- **GIVEN** 标准库为 `string` 声明了到 `Lua.StringLib` 的成员回退
- **WHEN** 在字符串值上查询 `sub`，并检查要求传入 `Lua.StringLib` 的形参
- **THEN** 字符串值 SHALL 能查到 `sub` 的库声明
- **AND** 传入字符串值 SHALL 不满足该形参的类型要求，传入标准库表 `string` SHALL 满足要求

### Requirement: 内置类型保留各自的值域

VM 的共享类型解析 SHALL 识别 `any`、`unknown`、`truly`、`falsy` 和 `never`。`any` 表示任意值类型，`unknown` 排除 `nil`，`truly` 排除 `nil` 和 `false`；这三者 SHALL 保持独立的开放类型，不展开成具体类型列表。`falsy` SHALL 表示 `false | nil`；`never` SHALL 表示空类型，而非 `nil` 或未完成。

#### Scenario: 签名中的开放类型与空值
- **GIVEN** 函数参数或返回值直接使用内置类型，或引用该类型的别名
- **WHEN** 检查必需数量和已提供的值
- **THEN** `unknown` 与 `truly` SHALL 均要求提供非空值。前者允许 `false`，后者不允许
- **AND** `any`、`falsy`、显式可选或包含 `nil` 的参数 SHALL 允许省略。未注解参数沿用原有规则，声明不返回的函数 SHALL NOT 因 `never` 要求提供返回值

#### Scenario: 联合别名参与类型差集

- **WHEN** 差集左侧包含可以展开的联合别名
- **THEN** VM SHALL 逐个排除确定属于右侧类型的成员。排除 `nil` 时仍保留 `false`，全部排除时返回 `never`
- **AND** 未排除任何成员时 SHALL 保留别名身份。无法完成展开时 SHALL NOT 猜测成员并删除

#### Scenario: 排除具体类型后开放类型保持开放
- **WHEN** 从 `any` 减去普通具体类型，或通过单参数字面量返回重载的反向比较排除该类型
- **THEN** 结果 SHALL 仍为 `any`，不得将其枚举为其他重载的形参联合。正向命中和已有有限联合的筛选 SHALL 保持有效
- **AND** 从 `any` 减去 `nil`、`truly`、`falsy` 时，结果 SHALL 分别为 `unknown`、`false | nil`、`truly`

#### Scenario: 从类型注解与别名识别预设
- **WHEN** 单局部的 `---@type` 直接使用预设名称或通过普通别名引用该名称
- **THEN** 查询 SHALL 完成并给出相应预设；`falsy` 包含字面量 `false` 和 `nil`，不把 `false` 扩大成 `boolean`

#### Scenario: 空类型、nil 和未完成各不相同
- **WHEN** 分别查询标注为 `never`、`nil` 和尚未声明类型名的局部绑定
- **THEN** 查询 SHALL 分别得到已完成的空类型、已完成的 `nil` 和未完成

#### Scenario: 普通函数签名复用预设语义
- **WHEN** 普通函数的固定形参和返回项使用内置预设，并在返回列表中包含 `falsy`、显式 `nil` 和 `never`
- **THEN** 签名和调用 SHALL 保留这些类型的表示及其返回位置，不读取函数体
