# Addon 统一维护清单

2026-12-28。按[维护分工](v4-design.md#addon-声明包的维护分工)，迁移期由 LuaLS 团队负责全部 91 个声明包，后续逐包交还社区。以[首轮盘点](v4-addon-audit.md)的编号和锁定提交为准。保留原作者、上游、许可、面向的库版本和生成来源，变更只涉及声明及其配套配置。

## 91 包的调用与返回值复查

2026-12-29。服务端 `e4182e6e9`，LLS-Addons 的 `v4` 分支 `0ee3673`。在首轮基线上重新应用 83 份差异，8 包沿用原件。82 包涉及 Lua 文件，31 包涉及配置，有重叠。累计修改或新增 1,240 个 Lua 文件和 31 个配置。按包的[使用方复验](v4-meta-audit.md#91-包的正反例复验)覆盖正常调用和错误用法。

- [LuaUnit 3.5](https://github.com/bluebird75/luaunit/blob/LUAUNIT_V3_5/luaunit.lua#L2319-L2327) 的运行器不提供原先列出的五个设置方法。改用模块的输出详细程度设置，其余开关见声明包的命令行示例。
- [LuaSocket](https://github.com/lunarmodules/luasocket/blob/master/src/tcp.c) 的 TCP、UDP 构造结果允许切换状态。保留客户端、服务端及切换前后能使用的方法，调用顺序由运行库检查。快捷工厂沿用其明确的结果类型。
- LÖVE 颜色转换的透明度有值和无值时分别检查。Garry’s Mod 的约束与射线求交等操作按成功和失败分组，实体句柄和 Lua 空值分开处理。各包的上游依据、历史类型缺口和用例保存在 LLS-Addons 仓库 `v4/README.zh-CN.md`、`v4/usage.json` 和 `v4/verification.json`。
- 本轮的本地交付包 `LuaLS-v4-addons-91-0ee3673.zip` 只包含差异、清单、说明和核验工具。`manifest.json` 的 SHA-256 为 `0139cb2d61fba207fbaad1145f9b8cbf66106c6a53a1305c40ce6941089689c1`。首次交付包仍保留。原件中识别到的 89 份根目录说明、署名和许可类文件重建前后逐字节相同。这一核对不能代替逐包复核分发许可。完整声明的分发、生成源同步和宿主实机验证仍单独跟踪。

## 91 包的 V4 迁移副本

2026-12-28。使用服务端 `80180b2fd`。下方各包的原始诊断和缺失来源保留作基线。此次在独立目录按锁定版本回放，65 包需要补丁，26 包可沿用原件。59 包涉及 Lua 文件，27 包涉及配置，二者有重叠。合计修改或新增 377 个 Lua 文件和 27 份配置。详见[使用方验收](v4-meta-audit.md#91-包的使用方回放)。

- [lapis 的原提交](https://archive.softwareheritage.org/api/1/revision/1b14281a16c0f9ca4b7d55ba6a24ad56d4bfc7e4/)从 Software Heritage 恢复，根目录标识 `33dcb17c026df17c9ce9c370a958cb55efefe0c9`，24 个文件按归档对象核对，包括 22 个 Lua 文件、配置和许可。
- LuaPlayerYT 从[失效的原提交](https://github.com/antim0118/lpyt-lls-addon/tree/aefae4947f54638e7474145d6d6881dd2f33e5e6)切换为[同作者文档仓的 0.5_beta_4](https://github.com/antim0118/LuaPlayerYTDocs/tree/a694120c4aede342fda4691ce5d3d04101a91a81/public/LLS/0.5_beta_4)。以该目录为 `library/`，另配 Lua 5.1。原来的六种具名句柄分别声明为继承 `userdata` 的类。保留上游文件中的作者信息，旧包内容无法比对。
- 迁移旧双层引号、类型名、形参与返回值顺序、构造器和枚举等声明。LuaSTG 用具名 `@meta` 暴露 25 个模块。LÖVE、Garry’s Mod 和 SMBX2 把模块或文件加载行为移到函数签名。[CC 的补全构造器](https://tweaked.cc/library/cc.shell.completion.html#v:build)保留附加参数与返回回调。
- X4 按 LuaJIT 运行时和[FFI 的值转换](https://luajit.org/ext_ffi_semantics.html)区分标量、64 位值、字符串输入和指针。以包内 C 原型核对 257 个结构体，指针允许零下标。保留没有足够依据的返回值名称，不猜具体类型。Umbrella 稳定版的 263 个外部类只保留类型身份。不稳定版的 Java 枚举约束、泛型引用和内部派生类单独处理。饥荒的 657 个未提供成员定义的组件采用文件局部类。以上占位类型没有补造宿主成员。
- 依赖按使用方显式挂载。busted 依赖 luassert，Penlight 依赖 luafilesystem，tex-lualatex 和 tex-lualibs 依赖 tex-luatex，love-nuklear 和 HC 依赖 love2d，RavenM 依赖 RavenscriptIDEA，DarkRP 依赖 garrysmod。LuaMetaTeX 仅需两个文件局部的方向类型，直接挂载 LuaTeX 会引入同名的 `node.direct.vpack`。Luvit 保留默认模块路径再追加搜索路径。FicsIt-Networks 的单文件预加载上限设为 1,536 KiB。

交付包 `LuaLS-v4-addons-91.zip` 以每包原件为基线，包含清单、差异、应用和复验工具，替代前八包的补丁。清单 `manifest.json` 的 SHA-256 为 `30426f2f63497212a6692954d4546e5032692f827df9cd97985899486ef3083f`。应用工具只处理声明、配置和来源说明，不执行第三方插件。保持现有客户端安装流程。尚未向目录仓或声明仓提交，生成源同步、许可复核、各宿主的实际运行验证和交接另外跟踪。

## FiveM 的可选链配置

[目录仓的 V4 补丁](https://github.com/LuaLS/LLS-Addons/tree/v4/v4)在首轮迁移后为第 44 包追加可选链符号与 `Lua.runtime.optionalChainMode` 的 `falsy` 模式。保留原有扩展和声明改动。配置变更现涉及 28 包，首轮统计与交付包保留作历史基线。用锁定原件回放 FiveM 后，检查四种可选操作的悬浮均为 `false`，普通索引仍报 `type-not-indexable`，并复验 `Citizen.CreateThread`。

### FiveM 的同名字段解包

第 44 包在 `Lua.runtime.nonstandardSymbol` 中追加 `in`。回放解包后的字段值、补全与跳转，并核对从 `Citizen` 一次取出的 `CreateThread` 和 `CreateThreadNow` 的签名及定义。仍不执行旧插件。

### FiveM 清单的独立环境

第 44 包用 `[**/fxmanifest.lua]` 与 `[**/__resource.lua]` 指定 `FiveM.ManifestEnv`，普通脚本不继承其字段。按 [FiveM 清单文档](https://docs.fivem.net/docs/scripting-reference/resource-manifest/)列出常见字段，按[宿主初始化逻辑](https://github.com/citizenfx/fivem/blob/master/data/shared/citizen/scripting/resource_init.lua#L3-L39)用字符串索引描述自定义元数据及附加表。候选只列出具名字段，任意自定义名允许字符串或字符串数组。检查两种清单的补全、定义、签名、实参错误和普通脚本隔离，保留原有线程、解包和可选链回放。新增一份声明后该包共 57 个 Lua 文件。

### FiveM 受保护的资源

[通用二进制识别](v4-design.md#识别二进制内容)替代旧插件按 `FXAP` 前缀清空正文的做法。只用合成的含零字节样本验证诊断和符号隔离，并用 `FXAP_VERSION` 开头的源码验证不会误跳过。无需修改包配置。没有用真实受保护资源验证覆盖率。

## NodeMCU 两版固件的模块加载

保留 15、16 号包原有的声明基线和许可。按固件源码核对旧插件改写的模块名，用声明文件直接表示模块导出和全局副作用。仅提供类型，不执行旧插件或安装固件。

- [ESP8266 c8faff28e](https://github.com/nodemcu/nodemcu-firmware/tree/c8faff28e7e1676c7d14ece13e2cbb293860337e/lua_modules) 对应全部 22 条映射，含 21 个 Lua 模块和原生 [ads1115](https://github.com/nodemcu/nodemcu-firmware/blob/c8faff28e7e1676c7d14ece13e2cbb293860337e/app/modules/ads1115.c)。分开声明 `bme280` 的原生全局库与 Lua 模块，分别返回三个 LCD 驱动、屏幕和 `mcp23017` 的构造函数。FTP 运行时才有全局 `FTP`。闪存中的 FTP 和 Telnet 加载函数为可选字段，取出并判空后再调用。
- [ESP32 69cdca306](https://github.com/nodemcu/nodemcu-firmware/tree/69cdca306002c1ea413badf08c22c07bb534bd35/lua_modules) 的 20 条映射只有 8 个同名实现，按该版本声明 `bh1750`、`ds18b20`、`ds3231`、`HDC1000`、`imap`、`lm92`、`mcp23008` 和 `yeelink_lib`。该分支的 [HTTP 模块](https://github.com/nodemcu/nodemcu-firmware/blob/69cdca306002c1ea413badf08c22c07bb534bd35/lua_modules/http/http.lua) 和 [Telnet 示例](https://github.com/nodemcu/nodemcu-firmware/blob/69cdca306002c1ea413badf08c22c07bb534bd35/lua_examples/telnet.lua) 不能作为 `httpserver` 或 `telnet` 的同名实现。
- 两版 [IMAP](https://github.com/nodemcu/nodemcu-firmware/blob/c8faff28e7e1676c7d14ece13e2cbb293860337e/lua_modules/email/imap.lua) 均只设置全局表，加载成功时由加载器返回 `true`。温度传感器在 ESP8266 使用 `read_temp` 和数值结果，在 ESP32 使用 `readTemp` 和字符串结果。

服务端 `b1ca162a6` 在两个独立项目中回放 30 次模块加载，检查签名、悬浮、补全、定义和不应存在的全局名。ESP32 的 55 个文件和 ESP8266 的 95 个文件独立扫描均为零语法错误、零项目诊断、零标准库诊断。未用开发板验证。固件提交号、未匹配名称和包级结果见 LLS-Addons 的 `v4/verification.json`。

### NodeMCU 显示屏构造函数

按上游构建表声明全部可选型号，设备上的实际可用范围由固件编译选项决定。用局部函数的见证类型复用签名，替代旧插件按文本匹配型号和三个占位函数的做法。U8G2 还支持只传帧缓冲回调。回调在帧开始时收到 `nil`，随后收到逐行编码的字符串。

| 固件 | U8G2 I²C | U8G2 SPI | UCG SPI | SPI 总线参数 |
|---|---:|---:|---:|---|
| ESP8266 | 40 | 83 | 10 | 整数编号 |
| ESP32 | 39 | 83 | 10 | `spi.master` 返回的 `busmaster` |

ESP8266 对照 [U8G2](https://github.com/nodemcu/nodemcu-firmware/blob/c8faff28e7e1676c7d14ece13e2cbb293860337e/app/include/u8g2_displays.h) 与 [UCG](https://github.com/nodemcu/nodemcu-firmware/blob/c8faff28e7e1676c7d14ece13e2cbb293860337e/app/include/ucg_config.h) 头文件。ESP32 按[构建入口](https://github.com/nodemcu/nodemcu-firmware/blob/69cdca306002c1ea413badf08c22c07bb534bd35/components/modules/CMakeLists.txt)调用的 [U8G2](https://github.com/nodemcu/nodemcu-firmware/blob/69cdca306002c1ea413badf08c22c07bb534bd35/tools/u8g2_config_displays.pl) 和 [UCG](https://github.com/nodemcu/nodemcu-firmware/blob/69cdca306002c1ea413badf08c22c07bb534bd35/tools/ucg_config.pl) 脚本从配置键还原导出名。ESP32 的三个 UCG 名称与菜单文字不同，且没有 ESP8266 的 `sh1122_i2c_256x64`。

服务端 `d8c16f3a6` 回放两包的 265 个构造入口。补丁前全部缺少签名，其中 ESP32 有 3 个未定义字段。补丁后逐项验证签名、具体型号定义、返回对象和绘图方法补全，另验回调、错误总线类型与丢弃返回值。两包的 150 个 Lua 文件独立扫描仍为零诊断，未在开发板上运行。

## Penlight 的全局名和独立环境

按[上游加载器](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/import_into.lua)声明 36 个模块名。挂载 Addon 即提供全局补全，不按 `require` 的出现位置修改环境，也不把旧插件额外添加的 `strict` 和 `import_into` 作为全局名。运行时只有使用这些全局名才需要预先加载[全局入口](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/init.lua)或显式导入全局表。直接加载子模块、创建独立环境都不需要预加载全局入口。

`pl.import_into` 无参时返回同一个环境表两次。传入已有表时，两个返回值均保留其字段，`utils` 按源码替换，其余缺少的键回退到 `pl`。传入 `true` 时第二个返回值为独立的写入表。类型信息体现在函数返回值上，不改写实参的所有别名。

[列表类](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/List.lua)将自身指定为 `pl.Class` 的实例类型，同时保留 `pl.Instance` 的接口。未指定类型参数的类仍构造普通实例。服务端 `895311685` 回放 36 个全局定义、局部遮蔽、直接加载子模块、两种返回表、已有字段冲突和列表构造、复制、链式调用与派生类。Penlight 的 39 个文件独立扫描为零语法错误、零项目诊断、零标准库诊断。未执行旧插件或上游运行库。

服务端 `901642967` 复查另外 7 个构造入口。[Map](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/Map.lua) 的构造类与实例类型分开声明，让 [MultiMap](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/MultiMap.lua)、[OrderedMap](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/OrderedMap.lua) 和 [Set](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/Set.lua) 继承方法时保留自己的构造结果。`Set` 的实例没有方法查找，集合操作通过类表调用。独立导入的 `Map` 和 `Set` 字段均为构造类。[Date](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/Date.lua) 支持 UTC 参数，`Interval` 继承日期方法，`Format` 接受省略格式的调用。使用方回放覆盖全局、直接加载和独立环境的构造、复制、方法签名、补全与跳转。39 个文件重新扫描仍为零诊断。

### Penlight 的数组构造、切片和删除

声明仓库 `v4` 分支的 `53558e9` 对照锁定的 [tablex](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/tablex.lua#L757-L857) 与 [List](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/List.lua#L221-L301) 修正九个接口。

- `tablex.new` 和 `set` 都以整数下标调用生成函数，按返回值推断元素。固定值保留原类型。两个 `range` 接受小数步长，[`tablex.range`](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/tablex.lua#L391-L404) 保留整数重载。
- `tablex.sub`、`List.slice` 和 `List.chop` 可省略起止下标。切片允许只读来源，`List.slice_assign` 仍要求两个下标和替换序列。
- `tablex.clear`、`tablex.removevalues` 对数组声明空值写入，`List.clear` 和 `List.chop` 标明会修改接收者。四个入口都检查只读实参。局部数组删除后的读取保留原元素类型和空值，无法精确确定删除位置或长度。`removevalues` 以局部透明别名区分普通数组和 `pl.List`，空数组返回值的首项仍为空值，列表保留方法。

服务端 `5aa55644c` 核对 `tablex` 全部 46 个函数的签名和跳转，新增的整数重载和主函数分别可达。由锁定源重建补丁后，Penlight 的 39 个文件语法、项目和标准库诊断均为零。91 个包的 92 组 LSP 回放通过，包含上述九个入口和 11 个反例。未执行上游运行库。

### Penlight 列表的元素类型

声明仓库 `v4` 分支的 `aaaaedb` 将 [List](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/List.lua#L49-L78) 改为 `pl.List<T = any>`，继承 `T[]`。旧的裸类型和空列表仍可用。需要限制空列表后续写入时，显式标出元素类型。直接加载、全局名、独立环境以及 `List.new` 都按本次构造推断。保留对 `pl.Class` 和 `pl.Instance` 的兼容，通用父类的返回参数使用 `never`，避免它给具体构造结果混入 `pl.List<any>`。实际结果由列表自己的重载提供。未覆盖的构造实参可能落到父类的宽泛签名。

- `pl.List.Of` 在创建列表时将同类基础字面量扩大为对应类型，整数与小数混合时使用 `number`。记录保留字段，重复复制仍可读取。复制、切片、过滤和同类型拼接保留元素类型，不同类型拼接保守返回 `pl.List<any>`。
- `pl.List.Mapped` 对照 [tablex.imap](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/tablex.lua#L326-L333) 把回调的空结果映射为 `false`。[map2 和 transform](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/List.lua#L402-L423) 按回调结果返回列表。原地改变类型后，已有引用的静态类型不随返回值更新。无法确定结果的运算符字符串和动态方法名保留宽泛类型。
- `tablex` 的切片、键、值和范围函数返回泛型列表。`dir` 的文件名以及 `stringx` 的拆分结果保留字符串类型。上游 [wrap](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/stringx.lua#L559-L572) 在清理后的文本为空时返回普通数组，因此保留该分支。

服务端 `4b8c861de` 从锁定源重建并比对四个声明文件，Penlight 的 39 个文件语法、项目和标准库诊断均为零。`tablex` 的 46 个函数仍有 66 条签名和 66 个定义目标。91 包的 92 组 LSP 回放通过，包含 10 个不相容写入、派生类和显式 `pl.Class` 传参。未执行上游运行库。

### Penlight 映射的键值类型

声明仓库 `v4` 分支的 `52def79` 将 [Map](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/Map.lua#L39-L102) 改为 `pl.Map<K = any, V = any>`。空映射和裸类型保留宽泛键值。按键读取和 `get` 的结果可空，`getvalues` 保留各位置的空值。遍历已有条目、`keys`、`values` 和 `items` 分别保留对应的键值类型，键值对按第一、第二项区分。写入方法要求可变接收者，`set` 允许传入 `nil` 删除键，`update` 返回映射。本轮保留 `MultiMap`、`OrderedMap` 和 `Set` 原有声明。

服务端 `fee6d1828` 支持[从实参类的唯一公开索引推断字典泛型](../../openspec/specs/luacats-function-signatures/spec.md#requirement-从实参类的唯一公开索引推断字典泛型)。复制时由声明中的局部透明别名去掉缺键引入的 `nil`。连续复制两次后，字符串键、整数值和记录字段的字面量联合仍能推断。多个索引冲突或父类未解析时，VM 放弃这条推断证据。

从锁定源重建后，Penlight 的 39 个文件语法、项目和标准库诊断均为零。91 包的 92 组 LSP 回放通过，覆盖 10 个键值不相容或只读写入的反例。未执行上游运行库。

### Penlight 多值映射、有序映射和集合

声明仓库 `v4` 分支的 `6b53087` 对齐以下构造、读取和写入行为。服务端 `beb367ce6` 负责[嵌套字典与数组的推断](../../openspec/specs/luacats-function-signatures/spec.md#scenario-泛型字典与数组互相嵌套)。处理来源只依赖通用签名中的形参结构。

- [MultiMap](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/MultiMap.lua#L17-L50) 的值为列表。上游通过 [class_of](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/class.lua#L82-L93) 区分普通表和映射。普通表逐键构造列表，映射及其派生类逐键追加整个值。传入多值映射会增加一层列表。`set` 和 `update` 的函数体均未返回映射。[List.partition](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/List.lua#L475-L486) 的回调结果为 `nil` 时使用字符串键 `"<nil>"`。
- [OrderedMap](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/OrderedMap.lua#L40-L135) 接收普通字典、单键表数组以及已有的有序映射。键、值和迭代结果分别保留类型。`insert` 可省略值以移动已有键，`set` 接受空值删除键，`update` 保留失败时的空值与错误消息。
- [Set](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/Set.lua#L39-L82) 从列表取元素，从集合和映射取键。实例未启用方法回退，按元素读取为 `true | nil`。通过类表调用取值、映射和集合运算。[tablex.makeset](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/tablex.lua#L581-L589) 同样返回集合。

从锁定源重建后，6 个声明文件与暂存结果一致。Penlight 的 39 个文件语法、项目和标准库诊断均为零。91 包的 92 组 LSP 回放通过，包括 12 个类型不相容和只读写入反例。未执行上游运行库。

在服务端 `beb367ce6` 上另有三处限制。直接嵌套两次 `OrderedMap` 时，末尾调用的多返回展开保留了经别名计算出的 `never` 路径，外层结果会混入宽泛映射。分行或为内层调用加括号可保留类型。按显式 `integer[]` 构造集合时，空表重载也会匹配，结果含 `pl.Set<any>`。两个映射的 `update` 接收类型不相容的表时可能漏报，拆开参数重载仍可复现。

### Penlight 嵌套构造与更新检查

服务端 `2af784b98` 排除固定返回槽中可确定为 `never` 的别名，直接把 `OrderedMap` 构造结果交给 `OrderedMap` 或 `MultiMap` 时能保留键值类型。服务端 `2d645f11a` 支持[交集中的唯一裸泛型](../../openspec/specs/luacats-function-signatures/spec.md#scenario-交集中的唯一裸泛型先接收实参)。声明仓库 `v4` 分支 `becb288` 同步调整以下声明。

- `Set` 接收显式数组时保留元素类型并排除空值。未提供元素证据的空表仍得到 `pl.Set<any>`。
- [MultiMap 更新](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/MultiMap.lua#L23-L35)区分普通表的值列表和映射实例的单个值。[OrderedMap 更新](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/OrderedMap.lua#L40-L62)按普通字典、键值表数组和映射实例检查。两个 `UpdateInput` 计算别名仅在各自文件可见。
- 从锁定来源重建后，Penlight 的 39 个文件与暂存结果一致，语法、项目和标准库诊断均为零。91 包 92 组 LSP 回放通过，集合测试含 25 处错误调用或写入。未执行上游运行库。
- 在服务端 `2d645f11a` 上，显式标注的字典数组之间仍可能漏报值类型不匹配。后续[同键字典的结构比较](../../openspec/specs/array-index-cast/spec.md#requirement-同键字典递归检查值类型)已补齐该检查。复验 `OrderedMap:update` 时，字符串键和整数值的接收者拒绝字符串值字典数组，接受整数值字典数组。开放表仍允许额外字段，未要求每个键值表恰好只有一个键。

## LuaFileSystem 的属性与目录对象

2026-12-29。以 [LuaCATS 的锁定声明](https://github.com/LuaCATS/luafilesystem/tree/9b5cfc15be744c829c66519cb11e49669ae7e39b) 为基线，按 [LuaFileSystem 1.9.0 的实现](https://github.com/lunarmodules/luafilesystem/blob/146ab458e821cd7617892099fe8e6e399b46185c/src/lfs.c#L1091-L1115) 核对 13 个模块函数、目录与锁的方法。模块返回值和全局 `lfs` 指向同一份声明，Penlight 的 `pl.path` 继续转发七个入口。

- [文件属性](https://github.com/lunarmodules/luafilesystem/blob/146ab458e821cd7617892099fe8e6e399b46185c/src/lfs.c#L931-L990)按键返回整数、权限字符串或文件类别。整表读取与传入结果表都保留失败返回值。用 `Partial` 描述可能写入的字段，失败路径保留旧值。块信息只在部分平台可用，只有链接查询额外提供可选的 [target](https://github.com/lunarmodules/luafilesystem/blob/146ab458e821cd7617892099fe8e6e399b46185c/src/lfs.c#L1060-L1074)。
- [目录迭代](https://github.com/lunarmodules/luafilesystem/blob/146ab458e821cd7617892099fe8e6e399b46185c/src/lfs.c#L665-L737)返回迭代函数和目录对象。Lua 5.4 起的第四个关闭值统一表示为可空。目录锁返回可释放的对象。文件锁和文本模式切换都接收打开的文件句柄。
- LuaFileSystem 和 Penlight 共 40 个文件的独立语法、项目和标准库诊断均为零。使用方回放覆盖原表、按键读取、目录遍历、锁释放、错误实参和 Penlight 转发。Lua 5.1、5.4 和 LuaJIT 按语言服务配置复查，不执行宿主库。

## LuaLogging 的日志输出模块

第 30 包按[上游源码](https://github.com/lunarmodules/lualogging/tree/828c906a97ef6157bbd377ef97e8a5b52bbe63a1/src/logging)在 `logging` 表声明 8 个日志输出模块，保持 `envconfig` 独立。补全不跟踪加载顺序，运行时访问同名字段前仍要加载子模块。为 `nginx` 绑定可调用类，把 `email` 和 `file` 的调用重载与 `new` 返回类型修正为 `logging.logger`。

服务端 `4f5c493e3` 以符合声明的选项回放直接调用子模块、调用 `new` 和调用主模块字段三种写法。24 例中原有 13 例缺少构造签名或日志对象类型，修正后全部通过。检查主模块字段补全、构造签名、返回类型、`info` 补全与签名。10 个 Lua 文件独立扫描为零语法错误、零项目诊断和零标准库诊断。未执行旧插件或运行库。

## Garry’s Mod 的数组插入

第 35 包的具名声明覆盖标准库时，只保留了指定位置插入的签名。补上末尾追加的重载，两个签名都用显式泛型和数组写入声明，保留宿主返回数字下标的约定。用锁定原件回放，271 个文件无语法、项目和标准库诊断。另用 LSP 检查两种调用均返回数字，原空表读出的元素为字符串。

包内另有同名的 `_G.rawset` 声明，挂载后标准库的写入推断失效。在临时副本中只移除该声明即可恢复。首版插入签名补丁保留了它，后续修复见下节。

## 五个宿主的标准库同名函数

LLS-Addons 的 `v4` 分支提交 `84caef4` 在 `v4/stdlib.json` 记录了 295 条包内去重的同名路径。Garry’s Mod 有 139 条，PICO-8 有 15 条，Picotron 有 10 条，StarfallEx 有 93 条，TTSLua 有 38 条。五包的配置均与本轮修改前一致。

- Garry’s Mod 复用 109 条内置路径，包括此前遮蔽读写推断的 `rawget` 和 `rawset`。保留宿主专有的插入下标、调试接口和禁用接口等差异。
- 其余四包禁用了基础库，在包内补足读写声明、泛型和重载。保留 PICO-8 和 Picotron 的绘制接口、StarfallEx 的协程和错误回溯约定，合并 TTSLua 重复的 `tostring` 声明。

用服务端 `985364a9b` 从锁定原件重放五个补丁，逐文件核对结果。五包共 435 个文件，均无语法、项目和标准库诊断。LSP 回放中，原先缺签名的 Garry’s Mod 25 条和 TTSLua 1 条均已恢复，295 条路径都能取得签名、悬浮和定义。五包中向空表写入字符串再按同一个键读取，都能推断出写入的字符串字面量。91 包共 92 项回放通过。以上检查针对声明和语言服务，未运行宿主程序。

2026-12-29，PICO-8、Picotron、StarfallEx 和 TTSLua 的 `rawget` 改用泛型键 `@reads table[K]`，`rawset` 改用等价的 `@writes table[K]: V`。Garry’s Mod 继承内置声明。重新从锁定原件生成 91 包并核对哈希，全部 92 项 API 回放通过。五个宿主都验证了可选字符串字段在 `rawget` 判断前后依次为 `string | nil` 和 `string`。

## PICO-8 和 Picotron 的数组函数

LLS-Addons 的 `v4` 分支提交 `e9582e2` 按 [PICO-8](https://www.lexaloffle.com/dl/docs/pico-8_manual.html#ADD) 和 [Picotron](https://www.lexaloffle.com/dl/docs/picotron_manual.html#add) 的手册复查两包各 7 个接口。原声明下，向局部空表调用 `add` 后读取首项得到 `nil`，循环变量和回调参数均为 `any`。PICO-8 的 `rnd` 接收数组还会报参数类型错误。

- `add` 的写入类型只取插入值，支持指定位置和局部函数别名。[PICO-8 用例](https://www.lexaloffle.com/bbs/?pid=125142)使用其返回的插入值。未查到 Picotron 返回值的可靠依据，保留未声明状态。
- `all` 返回的迭代器允许结束，循环变量和 `foreach` 回调都保留元素类型。`count` 的第二个参数可省略。`del`、`deli` 和接收数组的 `rnd` 在单值上下文中返回可选元素。数字形式的 `rnd` 仍然返回数字。
- 服务端 `cdd5a7912` 从锁定原件重放补丁，15 和 16 个 Lua 文件均无语法、项目和标准库诊断。使用方覆盖记录字段、混合元素、删除、随机取值及每包两项非法实参。91 包的 92 项回放均通过。首次全量命令结束时 Windows 占用了临时目录，改用独立目录复跑通过，两包的常规命令也已通过。未运行宿主程序。

### 初始非空的局部数组

现有[元素写入推断](../../openspec/specs/luacats-function-signatures/spec.md#requirement-局部空表按可达追加点推断数组)针对局部空表。用上面的服务端实测，初始只有一个整数的数组在首位插入字符串后，读取首项仍得到原整数，第二项仍为 `nil`。内置 `table.insert` 和 PICO-8 的 `add` 都能复现。调用前的读取正常。该次声明迁移未改 VM。后续已按[初始数组的写入规则](../../openspec/specs/luacats-function-signatures/spec.md#requirement-初始非空的局部数组合并可达写入)修复，复验时首项和第二项都保留了整数与字符串。PICO-8 的循环和回调也能读取合并后的元素类型。

## 三个包的批量数组操作

LLS-Addons 的 `v4` 分支提交 `c096337` 复查 7 个接口。按实际读取的源元素声明数组写入，目标和返回数组都保留可能出现的类型。服务端使用 `2f78b1cf1`。

- [Penlight](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/tablex.lua#L708-L843) 的 `tablex.insertvalues` 省略位置时直接追加。原先误报缺少参数和列表不能赋给整数。补上两参数重载，仍检查三参数调用中的位置。核对 `icopy` 和 `move` 的复制参数与返回对象，`set` 可以用整数下标调用生成函数或写入固定值。
- [LuaTeX lualibs](https://github.com/latex3/lualibs/blob/a86c5cdf063692ff7d31da439bddd88c1a3ec0c9/lualibs-table.lua#L305-L325) 的 `table.append` 和 `table.prepend` 按顺序项复制。[Garry’s Mod](https://github.com/Facepunch/garrysmod/blob/48bccb31365af42b231b329ad0a53e94a6846790/garrysmod/lua/includes/extensions/table.lua#L113-L126) 的 `table.Add` 用 `pairs` 遍历来源，具名键的值也能加入目标数组。
- 从锁定版本重新应用补丁，按依赖分别检查 39、22、271 个 Lua 文件，均无语法、项目及标准库诊断。91 包的 92 项回放通过，覆盖初始空表和非空数组、返回数组、别名、记录、生成函数、字典和错误的位置参数。未运行宿主程序。
- 现有声明不精确追踪覆盖范围和长度。实测对已有整数的列表追加空表时，来源的元素查询为 `nil`，读取首项得到 `integer | nil`。若在声明中直接减去 `nil`，两个空表合并后的元素会变成 `never`。首轮保留了可空结果，后续修复见下文。

### 批量写入的空来源

按[元素类型为 never 时没有数组写入](../../openspec/specs/luacats-function-signatures/spec.md#scenario-元素类型为-never-时没有数组写入)，Penlight 的 `tablex.insertvalues` 和 `tablex.move`、LuaTeX lualibs 的 `table.append` 和 `table.prepend`、Garry’s Mod 的 `table.Add` 在来源的元素类型中排除空值。仅在没有可写元素时返回原来的目标类型。三个包各自使用文件局部透明别名计算返回类型，不向使用方增加全局类型。Penlight 的 [`icopy`](https://github.com/lunarmodules/Penlight/blob/edd8e20557d220dcd6b6fe18d2529150a010073b/lua/pl/tablex.lua#L708-L743) 即使来源为空也会清除尾部，保留原来的可空写入。

以仅有整数 1 的数组为目标，五个接口及 `insertvalues` 的两种调用都保留首项字面量 1，直接读取目标和读取返回表一致。两张空表追加后首项仍为 `nil`。复验已有元素、真实追加及 `icopy` 清尾，三个包共 332 个 Lua 文件，语法、项目和标准库诊断均为零。

## 本轮核对范围

- 使用本仓宿主和 `3fb6cefb2` 的脚本，按[相同方法](v4-addon-audit.md#核对方法和限制)检查 89 包、6,803 个 Lua 文件。58 包有项目诊断，31 包为零，另两包缺锁定源码。没有改动包、执行插件或安装运行库。
- “解析 / 诊断”分别计入 133 处解析错误与 12,491 条独立项目诊断。两列可能重合。新规则 `type-not-indexable` 命中 8 包、77 处，已计入诊断总数。单独加载导致的缺失依赖须在配套库齐全时复测。
- “恢复 / 复查”只统计[此前签名回放](v4-meta-audit.md#函数签名与定义的全量回放)中没有签名的 3,509 条旧样本。本轮在 30 包重放相同编号的调用，有 45 条取得签名。原始目标行的命中情况没有变化。剩余 3,464 条中有 1,938 条来自 X4，按[运行时对照](v4-meta-audit.md#全局名从静态字段取得类实例)启用 LuaJIT 后能取得签名。未命中的样本可能受接收者、运行时、同名覆盖和提取方式影响，不能直接计作引擎缺陷。
- 这次额外构造的调用中有 21 处新增提示，全部出自 SMBX2，未计入上面的声明文件诊断。例如 `Background` 在声明方法后又被同名函数覆盖。详见[新增诊断的来源](v4-meta-audit.md#不可索引的接收者)。
- 破折号表示无待复查样本或未取得对应数据。86 包有原始调用样本，transformice、lldebugger 和 RavenscriptIDEA_withRavenM 缺少适合自动回放的入口。零诊断不能替代补全、悬浮、跳转和调用验收。

## 宿主类型和历史接口

2026-12-28。由 LuaLS 团队维护缺失的宿主类型和原生绑定的类型映射。核对声明、生成来源和 Lua 侧的调用方式，优先让仅供单文件内部使用的类带上 `local`。复查公开注解、回调和跨文件引用，保持调用方可用。需要保留的废弃接口标记 `@deprecated`。旧插件的增强能力另议。

- FTL 首批迁移后仍有 67 处未定义类型引用，涉及 24 个名称。原声明中的 `Path` 仅见于 `generated/hs.lua`。在临时使用方通过 stdio 验证，项目同名类的字段能从船员的路径跳转到项目源码，挂载 SMBX2 后也能跳到其 `Path.lua`。局部类能隔离同名字段。核对 `FindPath` 返回值、`SetPath` 参数与成员读取，避免空类误报未知成员或宽泛别名放过错误参数。`ShipEvent` 和 `PowerReadyState` 在 `hs.lua` 与 `eventhooks.lua` 共享，不能分别定义为两个文件局部类。
- X4 的 FFI 原型含限定符、指针和不同宽度的整数。分开核对输入、输出及结构体字段在绑定层的表示。切换到 LuaJIT 可恢复函数查询，仍需修正生成声明。
- HLA-VScript 的 `CDebugOverlayScriptHelper.lua` 中三个方法已注明 `@deprecated` 和缺少 `Vector2D` 的原因。`types.lua` 中该类已被注释，8 处参数类型仍待核对。保留废弃提示，避免把它当作当前可构造的对象。

## 八包的宿主类型与旧注解迁移

在服务端 `757e751d7` 上，以首批构造器补丁和 LuaSTG 的替换补丁为起点。八包共 589 个 Lua 文件，修改 66 个。锁定原件、首批副本和本轮副本的独立项目诊断依次为 724、115、0 条。未新增诊断禁用。下表仅列这次继续修改的五包，原始清单保留历史统计。另见[使用方回放](v4-meta-audit.md#八包宿主类型的使用方回放)。

| 编号 | 库 | 上轮 → 本轮 | 核对依据和改法 |
| ---: | --- | ---: | --- |
| 35 | garrysmod | 18 → 0 | [CtrlColor](https://github.com/Facepunch/garrysmod/blob/48bccb31365af42b231b329ad0a53e94a6846790/garrysmod/gamemodes/sandbox/gamemode/spawnmenu/controls/ctrlcolor.lua#L39-L49) 继承 DPanel 并转发调色器方法。区分[打开文件失败](https://wiki.facepunch.com/gmod/file.Open)与[无效实体](https://wiki.facepunch.com/gmod/NULL)。玩家查询按名导入同一局部实体类。骨骼绑定姿势用[从零开始的整数键](https://wiki.facepunch.com/gmod/util.GetModelMeshes)。保留天空盒[可能缺失](https://wiki.facepunch.com/gmod/game.Get3DSkyboxInfo)的返回值。 |
| 55 | powder-toy | 2 → 0 | [刷子读写](https://github.com/The-Powder-Toy/The-Powder-Toy/blob/302ef02aa7712f4da5b6621a82f8249c96b92913/src/lua/LuaInterface.cpp#L202-L218)使用整数编号。保留自定义编号，仅无参读取要求使用返回值。总数采用实际导出的 [NUM_BRUSHES](https://github.com/The-Powder-Toy/The-Powder-Toy/blob/302ef02aa7712f4da5b6621a82f8249c96b92913/src/lua/LuaSimulation.cpp#L2175-L2179)。 |
| 59 | smbx2-lunalua | 20 → 0 | 按[旧名对照](../../doc/migration.md#标准库类型对照)迁移环境、包表和类型名。保留禁用 FFI 库的配置，位图使用 LuaJIT 的 cdata。碰撞过滤器在别名上声明两个受约束的形参。17 个枚举文件根据同文件的常量值补全 22 个别名，保留代码候选。只保留光照优先级的已知类型，未假定不存在的 DEFAULT 成员对应哪个数值。 |
| 67 | HLA-VScript | 8 → 0 | [原声明](https://github.com/FrostSource/HLA-VScript/blob/cb8fbc8fae61e8450dfb97939377055dd2901d4a/library/classes/CDebugOverlayScriptHelper.lua#L264-L272)明确标记了废弃原因。三个历史方法共用一个文件局部的 HLA.Vector2D，未增加全局名称或构造器。 |
| 73 | ftl-hyperspace | 67 → 0 | 将手写声明放在 `hs_aux.lua`。生成的两个文件都按名导入 ShipEvent 和 PowerReadyState。后者按[允许扩展的整数状态](https://github.com/FTL-Hyperspace/FTL-Hyperspace/blob/8d58fed224c8ab9dfa7fcb2bfc92c745dd5c112a/src/game/Ship/CrewMember_Extend.h#L22-L55)处理。其余名称按需导入。 |

FTL 仅对 [SWIG 开放的成员](https://github.com/FTL-Hyperspace/FTL-Hyperspace/blob/8d58fed224c8ab9dfa7fcb2bfc92c745dd5c112a/lua/modules/hyperspace.i#L1420-L1459)补字段，类型取自同版本的[结构定义](https://github.com/FTL-Hyperspace/FTL-Hyperspace/blob/8d58fed224c8ab9dfa7fcb2bfc92c745dd5c112a/libzhlgen/test/functions/ELF_amd64/FTLGameStripped.h#L2765-L2788)。[护盾动画](https://github.com/FTL-Hyperspace/FTL-Hyperspace/blob/8d58fed224c8ab9dfa7fcb2bfc92c745dd5c112a/lua/modules/hyperspace.i#L2052-L2064)和[舱门状态](https://github.com/FTL-Hyperspace/FTL-Hyperspace/blob/8d58fed224c8ab9dfa7fcb2bfc92c745dd5c112a/lua/modules/hyperspace.i#L2564-L2572)保留嵌套类型。对 Hyperspace.Path 等 18 个未找到公开成员的类型，使用各自独立的局部 userdata 类。避免把 C++ 布局中的字段直接暴露给 Lua。[渲染模式](https://github.com/FTL-Hyperspace/FTL-Hyperspace/blob/8d58fed224c8ab9dfa7fcb2bfc92c745dd5c112a/lua/modules/graphics.i#L22-L27)和[触摸动作](https://github.com/FTL-Hyperspace/FTL-Hyperspace/blob/8d58fed224c8ab9dfa7fcb2bfc92c745dd5c112a/libzhlgen/test/functions/ELF_amd64/1.6.13/Global.zhl#L64-L70)按枚举原值检查。

本轮补丁直接针对各包锁定原件，替代之前的版本。未修改目录仓、声明来源仓、生成器、插件或用户安装。后续需同步生成源，并在相应宿主环境中确认实际版本和运行时行为。

## 同名构造函数和模块成员的首批迁移

在 8 个锁定版本的独立副本上修改 29 个声明文件，未改原件、生成器、插件、包配置或安装目录。下表为迁移前后的独立项目诊断，原始清单仍按锁定版本统计。补丁必须在对应包根目录应用，不能直接套到目录仓。生成的声明还需把修改同步回生成源。

| 编号 | 包 | 文件 | 诊断 | 声明处理和待核事项 |
| ---: | --- | ---: | ---: | --- |
| 3 | luassert | 2 | 2 → 0 | 把直接调用移到现有模块类的重载，保留两个 `.new` 和示例。与 busted 联测。mock 仍继承 spy 工厂，签名帮助会同时列出父类签名。 |
| 25 | xmake | 1 | 1 → 0 | 分开全局任务定义和 [core.base.task](https://xmake.io/api/scripts/extension-modules/core/base/task.html) 模块。显式接收 [import 的返回值](https://xmake.io/zh/posts/quickstart-12-custom-scripts.html) 后可以查询 `run`。未模拟隐式注入调用方环境或本地同名模块遮蔽。 |
| 35 | garrysmod | 1 | 19 → 18 | 结构声明用局部 Color 值承接四个分量，保留全局构造函数和原有类方法。 |
| 55 | powder-toy | 2 | 10 → 2 | 七种控件分别绑定局部实例类。初始化 simulation 后再设置 signs。剩两处 Brush 来源待核。 |
| 59 | smbx2-lunalua | 10 | 26 → 20 | 十组管理表保留构造重载和静态成员。保留 Animation 对 Effect 的别名。DataType 使用声明中的三个数值常量。剩余泛型参数和环境类型等仍待核。 |
| 67 | HLA-VScript | 1 | 9 → 8 | 分开 CNativeOutputs 构造函数与实例方法。剩八处 Vector2D 的声明来源待核。 |
| 73 | ftl-hyperspace | 3 | 646 → 67 | 区分工厂、实例、静态成员与枚举。把 263 处 Read-only 放到字段说明，消除 526 条未定义类型。余下 67 个引用涉及 CachedImage 等未找到的类型。 |
| 88 | luastg-flux | 9 | 11 → 0 | 分开 Color、ImGui 和 Rand 的工厂与实例。按枚举原值标注拖放条件。Color 的丢弃返回值提示与 ImGui 弃用提示有效，Rand 工厂的类重载仍未触发丢弃返回值提示。 |

共 724 → 115 条。77 处 `type-not-indexable` 在迁移副本中全部消失，未新增诊断禁用项。声明扫描不能验证宿主运行时，也不能证明已完成配置、依赖和授权核对。详细的签名、补全和跳转验收见[复查记录](v4-meta-audit.md#构造工厂实例方法和全局别名)。

后续复测：第 88 包的替换补丁把 Rand 的读取要求移到局部构造函数，通过见证类型声明工厂重载。[复测](v4-meta-audit.md#构造重载上的返回值要求)恢复丢弃返回值提示，声明诊断仍为零。替换补丁基于同一锁定提交，不能叠加到首版补丁之上。

## 交接前的核对项

1. 对照锁定提交和实际 API，确认声明由随库文件、生成器或独立仓库维护。生成内容优先核对生成源，避免下次同步覆盖手修。
2. 分别核对独立加载和带依赖的用法，记录运行时与宿主条件。区分[同名构造函数重绑](v4-meta-audit.md#同路径构造函数改用类上的调用重载)与可调用类，复测受影响的具体调用和跳转。
3. 留下修复提交、复现样例、验收结果和未解决事项。确认接手维护者后按包更新维护分工。

## 核实锁定来源（2 包）

LuaPlayerYT 原锁定仓失效，确认以[同作者文档仓 0.5_beta_4 的声明](https://github.com/antim0118/LuaPlayerYTDocs/tree/a694120c4aede342fda4691ce5d3d04101a91a81/public/LLS/0.5_beta_4)为新基线，单独验证。下表保留原始来源，换源不代表与旧提交等价。

| 编号 | 声明包与锁定版本 | 解析 / 诊断 | 恢复 / 复查 | 下次核对 |
| ---: | --- | ---: | ---: | --- |
| 48 | [lapis](https://github.com/Sylviettee/lapis-annotations/tree/1b14281a16c0f9ca4b7d55ba6a24ad56d4bfc7e4) | — | — | 锁定仓和归档失效，核实可追溯的替代来源。 |
| 75 | [LuaPlayerYT](https://github.com/antim0118/lpyt-lls-addon/tree/aefae4947f54638e7474145d6d6881dd2f33e5e6) | — | — | 锁定来源失效，核实文档仓候选版本能否替代。 |

## 先修解析错误（9 包）

| 编号 | 声明包与锁定版本 | 解析 / 诊断 | 恢复 / 复查 | 下次核对 |
| ---: | --- | ---: | ---: | --- |
| 72 | [X4](https://github.com/chemodun/X4-LuaLSAddon/tree/996a927c1e40c5c19c509e5171857b253cd4ad20) | 104 / 4847 | 0 / 1938 | 核对 LuaJIT 环境、C 类型来源和生成语法。复验 1,938 个 FFI 函数。 |
| 9 | [lovr](https://github.com/LuaCATS/lovr/tree/1e998502a69ac407272250ab905f661e1e683cc1) | 10 / 10 | — | 核对生成源，修复字符引号和记录分隔，区分记录与数组。 |
| 66 | [umbrella-unstable](https://github.com/demiurgeQuantified/UmbrellaAddon-Unstable/tree/43184cbac329c61fecb4d86debe3706408b89270) | 8 / 467 | 29 / 123 | 单测不稳定版，核对 Java 泛型约束、实参数量及成员读写。 |
| 13 | [luvit](https://github.com/Bilal2453/luvit-meta/tree/8bf02dcd176479ef148849ffceb58b6e8a41b05d) | 4 / 93 | 0 / 9 | 拆分旧配置与模块入口，核对 FFI、日期别名和回调签名。 |
| 21 | [tex-luatex](https://github.com/LuaCATS/tex-luatex/tree/7ca7443df24d91225a83e9552707c68623c04421) | 2 / 46 | 3 / 3 | 核对文件句柄、打开模式、运算符与 pdfe 泛型参数。 |
| 36 | [yue](https://github.com/Frityet/luayue-definitions/tree/da1a70826d9948909d24902832b983a677e129cd) | 2 / 20 | 0 / 1 | 处理双冒号类型名和父表初始化顺序，排除长注释中的示例。 |
| 24 | [penlight](https://github.com/goldenstein64/pl-definitions/tree/ef73834d7b54b989a4decf9f4598b83b3c9ef621) | 1 / 46 | — | 核对后置泛型包、索引表参数、文件句柄及旧插件。 |
| 40 | [luanti](https://git.sr.ht/~fgaz/luanti-lls-definitions/tree/9b363a3ba723699618504ea2a1752c47c44e0a71) | 1 / 2 | 0 / 1 | 将声明中的回调改为函数类型，复查泛型语法。 |
| 53 | [StormworksAddonLua](https://github.com/Ierdna100/StormworksAddonLua/tree/443f7c5de47af4072a0174331b8c8cafa7b89f0e) | 1 / 1 | 0 / 2 | 用明确分隔符区分说明文字与类型，复查签名。 |

## 核对声明、宿主和配套库（49 包）

| 编号 | 声明包与锁定版本 | 解析 / 诊断 | 恢复 / 复查 | 下次核对 |
| ---: | --- | ---: | ---: | --- |
| 61 | [trilogyloader](https://github.com/fokichevskiy/TrilogySnippets/tree/741f760fda3927d256eca079b7c841e158319eba) | 0 / 2950 | — | 确认 int、bool 和游戏对象类型的来源，核对重复参数。 |
| 54 | [umbrella](https://github.com/demiurgeQuantified/UmbrellaAddon/tree/81e2229beafe14ce7109718eead98f88ae4c20e1) | 0 / 1749 | 0 / 27 | 确认 ByteBuffer、LuaClosure 等外部类型来源，按稳定版单测。 |
| 63 | [dontstarve](https://github.com/LuaCATS/dontstarve/tree/c50876bc773ee2c3aa255f6e0f6652de4d225d95) | 0 / 657 | — | 检查 657 个组件类型的生成范围、插件路径和 `.d.lua` 搜索路径。 |
| 73 | [ftl-hyperspace](https://github.com/ranhai613/ftl-hs-lua-lls-addon/tree/f953a8c4e3747b848f7776061ade808b28a6fc99) | 0 / 646 | 0 / 537 | 将 Read-only 移入说明，核对 53 处构造后写成员及缺失的游戏类型。 |
| 42 | [unbound-api](https://github.com/Wolf-64/unbound-api/tree/b0b3e739f8c33b80ca91e2c5486aed0ce9397c61) | 0 / 418 | 0 / 83 | 核对 Entity、Edit 等宿主类型，迁移回调写法与同名接口。 |
| 41 | [REFramework-LLS](https://github.com/youwereeatenbyalid/REFramework-LLS/tree/5d47ff59c853d625813f8309d425ad7c65925161) | 0 / 80 | — | 确认由宿主提供的全局名及指针类型。 |
| 77 | [darkrp](https://github.com/EmekC/darkrp-luals/tree/eea96bcb80be20c2ed59a8f8fb01157fc1509db8) | 0 / 76 | — | 与 Garry’s Mod 配套检查类型和事件重载。 |
| 33 | [tex-lualibs](https://github.com/LuaCATS/tex-lualibs/tree/be2e6a1eea2037954c51821a5639e1f4ee2b0637) | 0 / 53 | — | 核对文件句柄、日期和 LPeg、LuaTeX 配套类型。 |
| 56 | [RavenscriptIDEA_withRavenM](https://github.com/RavenfieldCommunity/ravenscriptidea/tree/401a959757f26a77f36340fffd207081e42ea881) | 0 / 41 | — | 与 RavenscriptIDEA 联测。无自动调用样本，手工验证宿主扩展。 |
| 79 | [qsys](https://github.com/alvaroyurrita/Q-SYS-Addon-for-LuaLS/tree/3659bed9b40deb579da8861bf317054cff454caa) | 0 / 31 | 0 / 6 | 分隔括号说明，核对 XML、位匹配类型和运算符。 |
| 59 | [smbx2-lunalua](https://github.com/Wild-W/smbx2-lunalua-luacats/tree/ea6ebc3a730462717159994e6ae2ee85d67146c5) | 0 / 26 | 4 / 58 | 核对 Checkpoint、Transform、Shader、vector 和同名构造函数。清理旧名与插件设置。 |
| 4 | [openresty](https://github.com/LuaCATS/openresty/tree/3376d52b3e061f40751f5d12505a610b898d13ce) | 0 / 24 | — | 核对 LuaJIT、FFI 类型和继承来源，保留数字键类型。 |
| 1 | [luanti-full-api](https://github.com/Voxrame/luanti-ide-helper/tree/45d1ff393c31f71ffcb2271d87bdcfdb10b65bfd) | 0 / 21 | 0 / 2 | 核对回调写法、参数名和 `void`，与第 40 包区分版本。 |
| 35 | [garrysmod](https://github.com/luttje/glua-api-snippets/tree/690aaf945f520ab353f8a14009ed2571d32db61d) | 0 / 19 | 0 / 1 | 区分全局构造函数与局部 Color 类。核对旧加载映射和插件，搭配 DarkRP 验证事件重载。 |
| 52 | [TTSLua](https://github.com/bavalpey/TTSLua/tree/765887cebb1777e51182d9faa38351b6a3dece01) | 0 / 18 | 0 / 12 | 核对包库开关、加载入口、声明中的字段读写。 |
| 7 | [skynet](https://github.com/LuaCATS/skynet/tree/afa6717ac4f71e42012fa2ebf4b410d04db647ae) | 0 / 15 | — | 补齐 buffer、fd 等类型，核对参数名与废弃标记。 |
| 28 | [love-nuklear](https://github.com/goldenstein64/love-nuklear-definitions/tree/ddcd51e4a01f322c9eced32c3e0944355db2cc2c) | 0 / 12 | — | 搭配 love2d 检查缺失类型，复测 219 个固定键。 |
| 64 | [scribunto](https://github.com/Dianliang233/scribunto-addon/tree/a9a4229772a1795181bf555c9dac4ad66b40ab9c) | 0 / 12 | 6 / 33 | 核对 `mw` 的自定义加载入口与索引表参数。 |
| 88 | [luastg-flux](https://github.com/RulHolos/LuaSTG-Flux-LuaLS/tree/36005a11b311d5ce4d72a031e5888c46531615d2) | 0 / 11 | 0 / 77 | 复查 ImGui 和 Rand 的同路径构造函数、枚举成员路径和编辑器设置。 |
| 55 | [powder-toy](https://github.com/Maticzpl/TPT-LuaAPI-Addon/tree/00e37a93344e84c72faf809109246d358c21769b) | 0 / 10 | 0 / 29 | 迁移 `ui.lua`的同路径构造函数，检查旧配置与清空写入。 |
| 14 | [lpeg](https://github.com/LuaCATS/lpeg/tree/6b14986eef93e162fe26441bc0f075d7fa621f78) | 0 / 9 | — | 核对 Capture 别名上的运算符与实际可调用类型。 |
| 67 | [HLA-VScript](https://github.com/FrostSource/HLA-VScript/tree/cb8fbc8fae61e8450dfb97939377055dd2901d4a) | 0 / 9 | 0 / 3 | 核对 Vector2D 与 CNativeOutputs 构造函数。 |
| 29 | [bee](https://github.com/LuaCATS/bee/tree/c8ce19fd5536a7e98ef186d1d75825f0bb8c9216) | 0 / 8 | — | 对照 bee.lua 随库 meta 与目录锁定版，复测启动选项和文件句柄。 |
| 23 | [tex-lualatex](https://github.com/LuaCATS/tex-lualatex/tree/cbe834dbff92cca438a3614331041662678309bd) | 0 / 7 | — | 搭配 tex-luatex 验证缺失类型。 |
| 76 | [castlexyz](https://github.com/trobukan/castlexyz/tree/777c10db03582e4083a96912d6d8efefdbc46bae) | 0 / 7 | — | 核对七处缺失返回与废弃设置。 |
| 31 | [moonloader](https://github.com/GovnocodedByChapo/moonloader-definitions/tree/1c4ae0017747b761aff23ccbfb14de506ce7aa60) | 0 / 4 | 0 / 21 | 核对连续类声明的绑定类、imgui 的中间表和编辑器设置。 |
| 71 | [lsqlite3](https://github.com/KaitlynEthylia/LuaSQLite3-annotations/tree/0df638da32f0a2a6f9da26e1dbc09a7a34c57c11) | 0 / 4 | 0 / 30 | 按实际绑定类检验方法，补全索引表的键和值类型。 |
| 89 | [hc](https://github.com/natroute/hc-definitions/tree/141fae19167043165fbcccb51bfddf58b4603eb1) | 0 / 4 | — | 配套 love2d 复验空间哈希构造器和类参数。 |
| 6 | [cc-tweaked](https://gitlab.com/carsakiller/cc-tweaked-documentation/-/tree/326198850420345d07524eeb6dbd4ccb191faeb1) | 0 / 3 | — | 核对旧标准库类型和 `shell.completion` 的回调实参。 |
| 10 | [luafilesystem](https://github.com/LuaCATS/luafilesystem/tree/9b5cfc15be744c829c66519cb11e49669ae7e39b) | 0 / 3 | — | 迁移文件句柄、打开模式类型，验证属性表的 `mode` 键。 |
| 65 | [ncine](https://github.com/nCine/nCine-LuaCATS/tree/7c2081b5339a274a44806a279c9a8b5d90dfd6f5) | 0 / 3 | — | 区分标量与向量两种大小插值类，修正重复类名和引用。 |
| 74 | [luaposix](https://github.com/kayibea/luaposix-annotations/tree/83af5c70b9e4c0142bb8638a10e955410f6c7fe0) | 0 / 3 | — | 迁移旧文件句柄和打开模式名称。 |
| 78 | [celeste-bosses-helper](https://github.com/TheDavSmasher/bosses-helper-addon/tree/b2f4c990471498442165d747bc0d0b1978047ee5) | 0 / 3 | 2 / 5 | 核对模块导出、Func 类型参数及可空字段访问。 |
| 3 | [luassert](https://github.com/LuaCATS/luassert/tree/d3528bb679302cbfdedefabb37064515ab95f7b9) | 0 / 2 | 0 / 2 | 将 stub、mock 的同名构造函数迁到类重载，验证两个 `.new` 入口，再与 busted 联测。 |
| 34 | [tex-luametatex](https://github.com/LuaCATS/tex-luametatex/tree/498d82d799e13c3c7c6135899ef303c009cce897) | 0 / 2 | — | 搭配 tex-luatex 验证类型来源。 |
| 43 | [mirai](https://github.com/cloudwindy/mirai-types/tree/dcef757bcfa3803838f773a9160c6ff7a09e079d) | 0 / 2 | — | 核对独立声明来源和旧文件句柄名称。 |
| 44 | [fivem](https://github.com/tf-framework/fivem-lls-addon/tree/c93a8d64d0b541feda6b09b86961a7d62db2ee6d) | 0 / 2 | 1 / 394 | 查生成源的 `matrix` 类型参数、重名实现和旧插件。 |
| 68 | [pico8](https://github.com/ahai64/pico8/tree/b2be49393ada9b637cf71bd66486624e04849092) | 0 / 2 | — | 核对 key、value 的作用域和旧库检测设置。 |
| 69 | [picotron](https://github.com/ahai64/picotron/tree/4d72239728930551f340311efe2aa47af57333cc) | 0 / 2 | 0 / 8 | 按文件检查环境重绑与小写全局名。 |
| 91 | [lpp-vita](https://github.com/fcr--/lpp-vita-annotations/tree/0dc7cd8d81216b85c30a03410cfdfbf5cf2029d8) | 0 / 2 | — | 核对缺失类型和说明文字分隔。 |
| 5 | [love2d](https://github.com/LuaCATS/love2d/tree/530363cf02c26ecebc420d8a51e45b81f46d4d5d) | 0 / 1 | — | 迁移旧 FFI 名和设置，用 love-nuklear、HC 联测。 |
| 15 | [nodemcu-esp32](https://github.com/serg3295/nodeMCU-emmylua/tree/232b42845e2f7a32ef8837417b409f5db666ecdf) | 0 / 1 | — | 检查缺失返回值，核对旧 OnSetText 插件承担的功能。 |
| 25 | [xmake](https://github.com/LelouchHe/xmake-luals-addon/tree/2725b0c46c12aa3479714a7924609fb89bdc8259) | 0 / 1 | 0 / 87 | 核对同步来源。`plugin_task.lua` 第 11 行声明函数，第 74 行再定义 `task.run`，检查实际加载环境。 |
| 30 | [lualogging](https://github.com/goldenstein64/lualogging-definitions/tree/13aabcde86b98c3bd3d2cacc0121f288496db045) | 0 / 1 | — | 核对日期类型及原有插件功能。 |
| 50 | [ao](https://github.com/martonlederer/ao-definitions/tree/be10064eb23ea2208dae6e559e2f70a8e1b54b06) | 0 / 1 | — | 复核赋值类型和自定义数学库的签名。 |
| 51 | [RavenscriptIDEA](https://github.com/RavenfieldCommunity/RavenscriptIDEA/tree/e6bdff5064afe2377f711822073165c18d153874) | 0 / 1 | — | 核对 Ray 调用运算符和旧插件，与 RavenM 联测。 |
| 58 | [starfallex](https://github.com/Periapsises/Starfall-LLS/tree/98d815cfad55470e174904968f49b70d260d66db) | 0 / 1 | — | 核对重复形参和旧 ResolveRequire 的模块解析需求。 |
| 81 | [sucata](https://github.com/sucataengine/sucata-lua-addon/tree/f867726c44a1e206b654bc2251ff4bbe282a1c03) | 0 / 1 | — | 修正声明与实际参数名的差异。 |
| 82 | [ficsit-network](https://github.com/fensoft/LuaLS-FicsIt-Networks/tree/2f67d887a07a25888ee8537412c27eb7fb667d51) | 0 / 1 | — | 核对最新生成源与锁定大文件差异，继续检查内存占用。 |

## 独立诊断为零，仍需功能复核（31 包）

以下 24 包本次无单列异常，交接前仍需按目标库版本验证公开入口的补全、签名和跳转。编号沿用首轮盘点。

8 [luaecs](https://github.com/LuaCATS/luaecs/tree/21192fbdccc0f140dae2f74f7c3ec7d74e2aadd0)、11 [cocos4.0](https://github.com/LuaCATS/cocos4.0/tree/c0b2259e0d367561fd4563ae114b029b4dfe3a8f)、12 [moneymoney](https://github.com/lukasbestle/moneymoney-devkit/tree/5140a9fe454a011c3fb7fc0d5245d4e3048bd329)、17 [luasocket](https://github.com/LuaCATS/luasocket/tree/89f73a8593da0c424e1022ca5223a5464e68079d)、18 [luazip](https://github.com/LuaCATS/luazip/tree/f792059f60b712eead0756aa7093f9f33fba0fe1)、19 [md5](https://github.com/LuaCATS/md5/tree/125e9e81dce1ed1d32b40f3350da5f04f8389dae)、20 [lzlib](https://github.com/LuaCATS/lzlib/tree/59f32d09b91795f164350e405c19dd704289c469)、22 [slnunicode](https://github.com/LuaCATS/slnunicode/tree/a7baedf731d6b8189349098ec3bd3b1caa730adb)、26 [luaharfbuzz](https://github.com/LuaCATS/luaharfbuzz/tree/367727ebf464723eb62b3deebb5369e0128991e5)、27 [argparse](https://github.com/goldenstein64/argparse-definitions/tree/d1290fcce2a9ca6127779b71b2d3bb67516bf656)、38 [luaunit](https://github.com/serg3295/luaunit/tree/4f1f07f05c1864adec00ee434f4fbdb60a457b83)、39 [halion](https://github.com/misohoza/halion/tree/69762d5e6fecf02309cd7bfdcdda025462afbdcb)、45 [lmathx](https://github.com/LuaCATS/lmathx/tree/81552938df621c7deeafa1ba492fca72186b9c57)、47 [dkjson](https://github.com/goldenstein64/dkjson-definitions/tree/d60898da82f56bccee67fcf5a60900ee04198203)、49 [lua-cjson](https://github.com/goldenstein64/lua-cjson-definitions/tree/1d3ef3d10e3a36ebcbab0bc7d4bfa67c92ba3934)、60 [toml-edit](https://github.com/nvim-neorocks/toml-edit-lua-ls-addon/tree/574c6f96b44078f07464991eb67c48971c9a3cbe)、62 [devilspie2](https://github.com/sparr/LuaLS-Addon-devilspie2/tree/4883f4ceab9b7da38693cdf92ef38244e0f2551f)、70 [lua-enet](https://github.com/masakk1/LuaCATS-lua-enet/tree/4a99b86a34d17764def2ed1c3e2204d5df322a69)、80 [osm2pgsql](https://github.com/FreemapSlovakia/osm2pgsql-lua-definitions/tree/a8549fcfba2a56df3dd070fa9b25d7d836dd6a5d)、83 [rapidjson](https://github.com/saspivey98/rapidjson-definitions/tree/4acc8c172f1cd70905cd5252e4095d0d1ac312b5)、84 [luasql](https://github.com/saspivey98/luasql-definitions/tree/8c6fcf16250e7f307ce36d598ea9d028b174177c)、85 [ethos](https://github.com/flyingeek/ethos-lua-definitions/tree/fc634ec91350c3cdbd3d9afdc992cd7c79f2b543)、86 [lua-bint](https://github.com/Yue-bin/lua-bint-type/tree/b740d6b2843c9170e929779629fce7da18defca1)、90 [drive-by-sable](https://github.com/GuilleX7/Drive-By-Sable-CC-API/tree/ce47ad6d1c7c3d7c7b95879a707728f0c6fc5d7c)。

| 编号 | 声明包与锁定版本 | 解析 / 诊断 | 恢复 / 复查 | 下次核对 |
| ---: | --- | ---: | ---: | --- |
| 2 | [busted](https://github.com/LuaCATS/busted/tree/5ed85d0e016a5eb5eca097aa52905eedf1b180f1) | 0 / 0 | — | 将旧路径依赖改为配套的 luassert，验证断言跳转。 |
| 16 | [nodemcu-esp8266](https://github.com/serg3295/nodeMCU-emmylua/tree/950d0656ab5e509713764db9538c0c4f6ca4c59b) | 0 / 0 | 0 / 1 | 核对反引号代码候选与真实回调签名，和 ESP32 分开验收。 |
| 32 | [raksamplite](https://github.com/DepsCian/raksamp-lite-definitions/tree/ff6a6ee0a772bf8d7c6e1003b9a4ffc622789346) | 0 / 0 | 0 / 1 | 分离 `[lua]` 编辑器配置，核对废弃的第三方检测。 |
| 37 | [transformice](https://github.com/MouseTool/tfm-types/tree/8291df0f66daf264d106ca584623722740a76376) | 0 / 0 | — | 无自动调用样本，手工验证带默认值说明的参数。 |
| 46 | [lldebugger](https://github.com/b0mbie/local-lua-debugger-api/tree/0e2cc61ffe566f7f61bf1fbfdba7de3101b9f7f3) | 0 / 0 | — | 无自动调用样本，核对调试器使用的公开入口。 |
| 57 | [fenster](https://github.com/jonasgeiler/lua-fenster-type-definitions/tree/5a7e9cd25954df5d858cc6d97e6afd1d7378574c) | 0 / 0 | 0 / 9 | 按窗口的实际类型名验证方法，核对独立声明版本。 |
| 87 | [forts](https://github.com/TretinV3/LuaFortsAPI/tree/08fc97b1beebdb91db59311ee431cce24c2aa856) | 0 / 0 | 0 / 6 | 核对同名事件声明和回调入口。 |
