# 配置继承

## Purpose

规定目录配置如何继承和撤销映射项，哪些设置可以在目标范围生效，项目工作区如何配置标准库，以及何时按配置项回退到启动配置、客户端配置和默认值。所有允许按目录继承的数组使用相同的增删和排序语法，配置中原有的运算符和路径仍能作为普通字符串使用。

## Requirements

### Requirement: 基础配置按配置项覆盖

合并客户端配置与启动参数指定的配置时，启动配置提供的同名配置项 SHALL 整体替换客户端的值。客户端独有的配置项 SHALL 保留。

#### Scenario: 客户端重复通知相同配置
- **GIVEN** 工作区已加载客户端配置
- **WHEN** 客户端再次发送配置变更通知，重新取得的配置与文件关联内容均相同
- **THEN** 服务 SHALL NOT 仅因这条通知重新加载工作区
- **AND** 首次加载、修改或移除配置项、改变文件关联时 SHALL 正常应用配置

#### Scenario: 客户端为没有分隔符的映射传入字符串
- **WHEN** 客户端把 `configuredByTheme` 之类的字符串传给没有声明分隔符的布尔映射设置
- **THEN** 校验器 SHALL 拒绝该值并使配置回退到默认值，加载器 SHALL NOT 尝试拼接空分隔符
- **AND** 该设置接受的布尔映射和键名数组 SHALL 继续保留原有含义

#### Scenario: 启动配置与客户端提供不同的数组
- **GIVEN** 客户端设置 `diagnostics.disable` 为 `["unused-local"]`，并设置 `diagnostics.enable` 为 `false`
- **WHEN** 启动配置只设置 `diagnostics.disable` 为 `["unused-function"]`
- **THEN** 基础配置的禁用列表 SHALL 只有 `unused-function`，`diagnostics.enable` SHALL 仍为 `false`

### Requirement: VS Code 的 Lua 设置以窗口为单位

扩展清单中生成的 Lua 设置 SHALL 统一声明为 `window`。向 VS Code 请求 `Lua`、`files.associations` 和 `editor.acceptSuggestionOnEnter` 时，语言服务 SHALL 省略 `scopeUri`，使同一窗口的各项目取得相同的客户端基础配置。目录差异 SHALL 由 `.luarc.json` 或 `.luarc.jsonc` 表达。仅从根配置读取的 `workspace.folders` SHALL 在目录配置 Schema 中提供，SHALL NOT 注册为 VS Code 设置。

#### Scenario: 多根窗口共享客户端配置但分别应用目录设置
- **GIVEN** VS Code 同时打开 `server` 与 `client`，工作区设置启用诊断
- **WHEN** 两个项目载入或刷新配置，且 `client/.luarc.json` 关闭诊断
- **THEN** 两个项目请求客户端配置时 SHALL 都省略目录地址
- **AND** `server` SHALL 保持诊断开启，`client` SHALL 关闭诊断

#### Scenario: 自动补全遵循编辑器的回车接受设置
- **GIVEN** 客户端支持 `workspace/configuration`，且用户正在给有具名字段的形参传入表构造式
- **WHEN** 初始加载或刷新配置时，编辑器返回 `editor.acceptSuggestionOnEnter` 为 `off`
- **THEN** 语言服务 SHALL 允许由左花括号、逗号和换行触发的补全，左花括号后可返回形参类的字段
- **AND** 未提供该项或返回其他值时 SHALL 保留原有的回车保护，手动请求始终不受该项限制

### Requirement: 命令行生成扩展设置和目录配置 Schema

语言服务 SHALL 支持独立命令 `--build-config`，根据当前配置模板生成 VS Code 设置、六种语言的设置和扩展界面译文以及适用于 `.luarc.json` 和 `.luarc.jsonc` 的六份 Schema。生成命令 SHALL 在完成后直接退出，不启动 LSP。

#### Scenario: 更新已有扩展目录
- **GIVEN** 目标目录中的 `package.json` 已定义命令和其他设置
- **WHEN** 以 `--build-config=<目录>` 或 `--build-config <目录>` 执行生成命令，前后可包含通用选项
- **THEN** 工具 SHALL 更新 Lua 设置、保留原有命令和其他设置，并以 0 退出
- **AND** 未指定输出目录时 SHALL 使用当前目录下的 `tmp/config/`

#### Scenario: 已有配置无法解析
- **WHEN** 目标目录中的扩展清单或设置译文不是有效的 JSON 对象
- **THEN** 工具 SHALL 报告出错文件并以非零状态退出，原文件 SHALL 保持不变

### Requirement: 目录配置优先于启动配置和客户端配置

语言服务 SHALL 从客户端工作区根目录到目标文件所在目录依次应用 `.luarc.json` 或 `.luarc.jsonc` 中的普通设置，再应用匹配的路径规则。普通目录设置之间，同一标量以最近的有效目录设置为准，映射和数组继续遵循各自的继承规则。

只要存在适用于目标的目录设置或路径规则，该配置项 SHALL 仅使用目录配置合并的结果。启动配置和任何客户端的同名数组、映射及标量 SHALL NOT 参与合并。整个配置项缺失时，语言服务 SHALL 依次使用 `--config-path` 指定的值、客户端值、内置默认值。空数组、空映射和 `false` SHALL 视为已设置。

#### Scenario: 客户端搜索路径不改变项目的模板顺序
- **GIVEN** 客户端提供 `["?.lua", "?/init.lua"]`，根配置将 `runtime.path` 设为 `["script/?.lua", "?.lua"]`
- **WHEN** 项目中存在 `script/tools/locale.lua` 和 `tools/locale.lua`
- **THEN** 搜索 `tools.locale` 时 SHALL 优先命中 `script/tools/locale.lua`，有效路径 SHALL 只包含根配置的两个模板

#### Scenario: 路径规则单独提供某项时也阻断外部继承
- **GIVEN** 启动配置设置了 `runtime.path` 和 `diagnostics.severity`，客户端关闭了诊断
- **WHEN** 只有 `[./a.lua]` 规则设置 `runtime.path` 为 `["...", "lib/?.lua"]` 以及 `diagnostics.severity` 为空映射
- **THEN** `a.lua` 的搜索路径 SHALL 只有 `lib/?.lua`，诊断等级映射 SHALL 为空，诊断开关 SHALL 保持关闭
- **AND** 同目录的 `b.lua` SHALL 沿用启动配置中的路径和等级映射

#### Scenario: 目录覆盖启动配置，移除设置后恢复基础值
- **GIVEN** 客户端将 `runtime.unicodeName` 设为 `false`，启动配置将其设为 `true`
- **WHEN** 工作区根目录的 `.luarc.jsonc` 将该项设为 `false`
- **THEN** 工作区内没有更近设置的文件 SHALL 使用 `false`
- **AND** 删除根目录中的该项后，这些文件 SHALL 恢复使用启动配置的 `true`

### Requirement: 按路径指定文件的初始环境

语言服务 SHALL 支持文件级字符串设置 `runtime.environment`。缺省或空字符串使用共享全局环境。非空值按当前文件可见的类型名解析为初始 `_ENV`，不得改动源码、占用局部变量名额或生成可跳转的虚构声明。裸名和显式环境访问 SHALL 使用相同的初始环境，保留局部遮蔽、闭包捕获和环境重绑。

#### Scenario: 一部分文件使用独立环境
- **GIVEN** 根目录在 `[**/manifest.lua]` 下指定 `runtime.environment` 为可见的类 `Sandbox`，该类声明 `publish` 接受一个字符串
- **WHEN** 在根目录或任意子目录的清单文件中以裸名访问该字段
- **THEN** 补全、悬浮、定义和调用签名 SHALL 来自该字段，传入整数 SHALL 报告 `type-param-mismatch`
- **AND** 未声明的裸名不得回退到共享全局环境，普通脚本不得从该环境获得全局声明
- **AND** 查找引用 SHALL 排除合成的环境声明，无法覆盖宿主环境的完整绑定时 SHALL 拒绝对该绑定及其直接字段的部分改名

#### Scenario: 写入独立环境中已声明的字段
- **GIVEN** 当前文件的初始环境或源码中的词法环境有明确的字段声明
- **WHEN** 以裸名或显式环境字段赋值
- **THEN** 两种写法 SHALL 使用相同的写入类型、只读和可空规则，裸名只读写入的诊断 SHALL 指向该名称
- **AND** 写入已有具名字段 SHALL 不报告 `lowercase-global` 或 `global-element`，仅命中宽泛索引或未声明的名称仍按原配置检查
- **AND** 局部变量遮蔽、环境重绑或闭包捕获使原声明不再确定适用时，裸名写入 SHALL NOT 强行套用原环境的字段类型

#### Scenario: 词法作用域和来源改变
- **WHEN** 嵌套函数捕获有明确类型的初始环境，或捕获源码中有明确类型和初始化来源的局部环境
- **THEN** 稳定的环境字段 SHALL 保留签名
- **AND** 显式局部环境遮蔽之前的绑定，初始环境被重新赋值后的读点 SHALL 按可达写入查询

#### Scenario: 目标文件看不到配置的环境类型
- **WHEN** 配置的类型名无法解析且依赖已就绪
- **THEN** 该文件开头 SHALL 产生一条包含配置项和类型名的 `cats-undefined-name`

### Requirement: 路径规则支持通配

方括号内的路径 SHALL 相对于配置所在目录匹配。`*`、`?` 在路径段内匹配，`**/` 匹配零至多层目录，普通方括号目录名按字面匹配。同一配置文件内 SHALL 先应用通配规则，再按已有顺序应用目录和精确文件规则。通配规则按规范化目标长度从短到长、同长按原路径字典序应用，且 SHALL NOT 扩大配置项的适用范围。

#### Scenario: 通配与单文件例外同时命中
- **GIVEN** 配置包含 `[**/manifest.lua]` 和 `[tools/manifest.lua]`，后者清空环境设置
- **WHEN** 查询 `manifest.lua`、`resources/[cars]/a/manifest.lua`、`tools/manifest.lua` 和 `client.lua`
- **THEN** 只有前两个文件 SHALL 使用通配规则指定的环境
- **AND** 通配路径 SHALL 匹配完整路径，名为 `manifest.lua` 的目录不得使其子文件自动命中
- **AND** 将通配规则改为 `[*.lua]` 时 SHALL 只匹配同层 Lua 文件

### Requirement: 配置项按作用范围参与合并

语言服务 SHALL 在合并每一层配置前，按配置项允许的来源与目标范围逐项判断。超出范围的设置 SHALL NOT 覆盖或清除已继承的值，也 SHALL NOT 影响同一配置块中其他有效项。有效项 SHALL 继续按该层的优先级和结构规则合并。

#### Scenario: 普通子目录只能覆盖允许按目录设置的项
- **GIVEN** 工作区未拆分，根配置指定 `Lua 5.4` 并启用诊断
- **WHEN** `server/.luarc.json` 将 `runtime.version` 设为 `Lua 5.5` 并关闭诊断
- **THEN** `server/db/query.lua` SHALL 使用 `Lua 5.4` 并关闭诊断，`client/main.lua` SHALL 使用 `Lua 5.4` 并启用诊断

### Requirement: Lua 版本由项目工作区统一确定

`Lua.runtime.version` SHALL 沿用基础配置和客户端工作区根配置的优先级。拆分后，子工作区根配置可覆盖继承的版本。客户端工作区根配置中的路径规则只有在目标目录规范化后恰好是已声明的项目工作区根目录时，才可为该工作区指定版本。普通目录、单个文件、共享源码和依赖库的配置 SHALL NOT 单独改变版本。

同一项目 Scope 的全部 Root SHALL 使用该工作区的 Lua 版本解析普通代码、检查版本兼容性并生成标准库声明。版本变更后，三者 SHALL 使用同一新版本。元编程块 SHALL 继续按 Lua 5.5 解析。

#### Scenario: 同一条目录规则在拆分工作区后才能改变版本
- **GIVEN** 项目使用 `Lua 5.4`，根配置在 `[./tools]` 中指定 `Lua 5.5` 并关闭诊断
- **WHEN** `tools/` 是普通目录
- **THEN** `tools/build.lua` SHALL 使用 `Lua 5.4` 并关闭诊断
- **WHEN** 根配置将 `workspace.folders` 设为 `[".", "./tools"]`
- **THEN** 工具工作区 SHALL 使用 `Lua 5.5` 并保持诊断关闭，主工作区 SHALL 仍使用 `Lua 5.4`

#### Scenario: 文件规则只能修改允许按文件设置的项
- **GIVEN** 工作区使用 `Lua 5.4` 并启用诊断
- **WHEN** 根配置在 `[./build.lua]` 中指定 `Lua 5.5` 并关闭诊断
- **THEN** `build.lua` SHALL 使用 `Lua 5.4` 并关闭诊断，其他文件 SHALL 继续使用 `Lua 5.4` 并启用诊断

#### Scenario: 同一份共享源码随挂载工作区使用不同版本
- **GIVEN** 服务端使用 `Lua 5.4`，客户端使用 `Lua 5.5`，两者通过 `workspace.shared` 挂载 `shared/`
- **WHEN** `shared/.luarc.json` 指定 `LuaJIT`
- **THEN** 对同一份 `shared/utils.lua`，服务端 SHALL 按 `Lua 5.4` 解析并提供对应的标准库，客户端 SHALL 按 `Lua 5.5` 解析并提供对应的标准库

### Requirement: 保留标准库成员的版本信息

语言服务 SHALL 保留标准库成员适用的运行时版本。默认补全 SHALL 只提供当前工作区可用的内置成员。仅在其他版本可用的成员 SHALL NOT 因保留版本信息而参与当前工作区的类型求值。

#### Scenario: 手动使用其他版本的标准库成员
- **GIVEN** 工作区使用 Lua 5.4 的默认标准库，项目没有为标准库表补充同名字段
- **WHEN** 用户请求 `table` 的成员补全
- **THEN** 默认内置候选 SHALL NOT 包含 Lua 5.5 引入的 `create`
- **WHEN** 用户手动引用 `table.create`
- **THEN** 语言服务 SHALL 以 `version-mismatch` 提示该成员在 Lua 5.5 中可用，SHALL NOT 为这次引用提供直接改写工作区运行时版本的快速修复

#### Scenario: 区分版本不符和未知名称
- **WHEN** 当前运行时缺少其他版本提供的标准库全局名或成员，用户直接读取或调用它
- **THEN** 语言服务 SHALL 默认在打开和未打开的文件中报告 Warning 级 `version-mismatch`，说明当前运行时和可用版本
- **AND** 同一读点 SHALL NOT 再报告 `undefined-global` 或 `type-undefined-field`，两类诊断可独立配置和抑制

#### Scenario: 同时兼容多个 Lua 版本
- **WHEN** 用户将标准库成员作为 `or` 的直接备选值、检查它是否存在，或在检查已经保证它存在的分支中使用它
- **THEN** 语言服务 SHALL NOT 为这些读点报告标准库版本不匹配
- **AND** 对调用结果使用回退、在缺失分支中调用或在保护范围之外直接引用时 SHALL 仍检查版本
- **AND** 该豁免 SHALL NOT 改变普通未定义名称或第三方库版本条件的检查

#### Scenario: 当前工作区已提供同名成员
- **WHEN** 项目提供当前版本缺少的同名成员，或当前工作区的有效标准库声明已提供该成员
- **THEN** 语言服务 SHALL 使用可见声明，SHALL NOT 因其他版本的记录提示版本不匹配

### Requirement: 工作区声明第三方库版本

`Lua.runtime.libraryVersions` SHALL 按库名保存当前工作区使用的版本字符串，与 `Lua.runtime.version` 具有相同的配置作用域。库作者 SHALL 能通过带库名的 `@version` 为声明指定版本条件。版本按点分隔的非负十进制整数逐段比较，缺失的末尾段按零处理。

#### Scenario: 版本不满足时保留声明
- **GIVEN** 工作区为 `love` 配置了版本 `11.3`，目标声明要求该库至少为 `11.4`
- **WHEN** 用户读取可唯一定位到该声明的符号
- **THEN** 语言服务 SHALL 在引用处报告 `version-mismatch`，说明库名、版本条件和当前版本
- **AND** 声明 SHALL 继续参与补全、类型查询和定义跳转，同名但来源不同的符号 SHALL NOT 继承该限制

#### Scenario: 按工作区判断同一个共享文件
- **GIVEN** 同一个文件引用要求 `love` 至少为 `11.4` 的声明
- **WHEN** 切换到配置为 `11.10`、`11.4.0` 或没有配置该库版本的工作区
- **THEN** 该引用 SHALL NOT 报告版本不匹配
- **AND** 普通子目录、单个文件和外部依赖内的设置 SHALL NOT 覆盖工作区选定的库版本

### Requirement: 项目工作区可按库或函数禁用或弃用内置声明

`Lua.runtime.builtin` SHALL 与 `Lua.runtime.version` 使用相同的工作区作用范围。语言服务 SHALL 保留现有库名和 `default`、`enable`、`disable` 配置值，并支持对整库或单个函数设置 `disable` 和 `deprecated`。这些设置 SHALL 仅作用于项目的内置运行时声明，SHALL NOT 限制公共工具类型、用户提供的同名声明或改变元编程沙盒的权限。

#### Scenario: 禁用模块库后自定义加载函数仍可使用模块工具类型
- **GIVEN** 项目禁用 `package`，自定义加载函数以 `Lua.ModName` 约束模块名，以 `Lua.Module<T>` 声明返回类型
- **WHEN** 用户编辑该函数的模块名实参，随后查询调用结果
- **THEN** 模块名补全、悬浮、定义跳转和模块首返回值推断 SHALL 仍然可用
- **AND** 内置的 `package` 表和 `require` 函数 SHALL 保持禁用

#### Scenario: 禁用基础库后其他库仍可使用字段回退
- **WHEN** 项目禁用 `basic` 并保留 `debug`
- **THEN** `debug.setmetatable` 的返回签名 SHALL 仍可引用公共类型 `Lua.WithMetatable`
- **AND** 内置全局函数 `setmetatable` SHALL 保持禁用

#### Scenario: 禁用整库和单个函数
- **GIVEN** 项目使用 Lua 5.4，没有同名用户声明
- **WHEN** 工作区将 `runtime.builtin` 设为 `{"debug": "disable", "os.execute": "disable"}`
- **THEN** 补全、悬浮和定义跳转 SHALL 不再提供 `debug` 库和 `os.execute` 的内置声明，`os.clock` SHALL 仍可用
- **WHEN** 项目自行声明 `os.execute`
- **THEN** 查询 SHALL 使用项目定义的签名和位置，撤销项目声明后 SHALL NOT 恢复被禁用的内置声明

#### Scenario: 弃用单个函数时保留类型和文档
- **GIVEN** 工作区启用弃用诊断，将 `os.exit` 设为 `deprecated`
- **WHEN** 项目引用内置的 `os.exit`
- **THEN** 该函数 SHALL 仍可补全，悬浮 SHALL 保留签名和文档，调用的返回类型 SHALL 仍为 `never`
- **AND** 使用处 SHALL 按弃用诊断规则报告，`os.clock` SHALL 不受该设置影响

#### Scenario: 弃用整库时保留其中的函数
- **GIVEN** 工作区启用弃用诊断，将 `os` 库设为 `deprecated`
- **WHEN** 项目使用内置的 `os.clock` 和 `os.time`
- **THEN** 两处使用均 SHALL 保留对应的函数签名和类型推断，并按弃用诊断规则报告

#### Scenario: 多个工作区同时首次加载同一套标准库
- **WHEN** 同一服务中的多个工作区并发请求版本、语言、编码、文档链接模式和内置声明策略均相同的标准库
- **THEN** 它们 SHALL 等待同一次生成完成，再读取同一份文件清单和可用版本信息
- **AND** 生成中的清单 SHALL NOT 作为完整结果使用。读写失败 SHALL NOT 阻止后续请求重试

#### Scenario: 同版本工作区采用不同的标准库
- **GIVEN** 服务端和客户端使用相同的 Lua 版本、语言和编码，共同挂载一份源码，只有服务端禁用 `os.execute`
- **WHEN** 分别在两个工作区查询共享源码中的 `os.execute`
- **THEN** 只有客户端 SHALL 提供该内置声明，结果 SHALL 与工作区加载和查询顺序无关
- **AND** 撤销服务端的限制后，两端 SHALL 都能使用默认声明

### Requirement: 拆分后的子工作区继承项目根目录的普通设置

当客户端工作区拆分为多个项目工作区时，各子工作区 SHALL 继续从客户端工作区根目录逐层继承符合各配置项作用范围的普通设置。子工作区的标量、映射和数组 SHALL 沿用目录配置的合并规则。一个子工作区的设置 SHALL NOT 改变兄弟工作区的有效配置。

#### Scenario: 服务端覆盖版本并追加禁用项，客户端沿用根配置
- **GIVEN** `project/` 拆分为 `server/` 和 `client/`，根目录的 `.luarc.json` 指定 `Lua 5.4` 并禁用 `unused-local`，没有其他设置干预
- **WHEN** `server/.luarc.json` 指定 `LuaJIT`，并将 `diagnostics.disable` 设为 `["unused-function"]`
- **THEN** `server/main.lua` SHALL 使用 `LuaJIT`，禁用列表 SHALL 为 `["unused-local", "unused-function"]`
- **AND** `client/main.lua` SHALL 使用 `Lua 5.4`，禁用列表 SHALL 为 `["unused-local"]`

#### Scenario: 根配置更新后保留子工作区的显式覆盖
- **GIVEN** 项目根目录为 `server/` 和 `client/` 指定 `Lua 5.4`，仅 `server/` 显式指定 `LuaJIT`
- **WHEN** 根目录将版本改为 `Lua 5.5`
- **THEN** `client/` SHALL 使用 `Lua 5.5`，`server/` SHALL 继续使用 `LuaJIT`
- **AND** 移除 `server/` 的版本设置后，`server/` SHALL 继承根目录最新的 `Lua 5.5`

### Requirement: 挂载方配置库的类型可见性

挂载库的项目 SHALL 能通过配置控制跨 Root 的类型可见性，无需库作者为此逐项标记类型声明。

#### Scenario: 库列表兼容数组和表
- **WHEN** 项目在 `workspace.library` 中使用原有路径数组
- **THEN** 挂载、继承、移除和路径解析 SHALL 保持原有行为
- **AND** 项目 SHALL 也能在同一配置项中改用表的形式声明库及其跨库类型可见性，无需修改库源码

#### Scenario: 编辑器设置保留字符串数组
- **WHEN** 生成 VS Code 设置与目录配置的 Schema
- **THEN** VS Code 的 `Lua.workspace.library` 和 `Lua.workspace.imports` SHALL 都是字符串数组，后者默认值 SHALL 为 `["*"]`
- **AND** 目录配置 SHALL 额外支持命名库表。显式空导入列表 SHALL 不受编辑器缺省星号影响

#### Scenario: 同一目录从路径数组切换到命名库
- **WHEN** 修改项目配置，为已有库命名、更换直接来源或撤销库名
- **THEN** 已打开文件的类型查询和定义跳转 SHALL 使用新的名称和范围，无需编辑 Lua 文件或重启服务

#### Scenario: 分别指定项目和命名库的导入来源
- **GIVEN** 项目使用表形式的 `workspace.library`，以库名为键，用路径字符串或含 `path` 的对象指定目录
- **WHEN** 项目通过 `workspace.imports` 指定自己的导入来源，并通过库条目的 `imports` 指定该库的导入来源
- **THEN** 两处列表中的名称 SHALL 指向提供公开类型的库。项目本身 SHALL 无需作为库条目登记
- **AND** 没有指定类型导入范围时 SHALL 保留既有的跨 Root 可见性。显式空列表 SHALL 只保留自身与当前启用的内置类型，显式文件导入仍然生效

#### Scenario: 单独排除命名库中的目录
- **GIVEN** 项目同时挂载库 A 和 B，仅在 A 的 `workspace.library` 对象条目中添加 `ignoreDir` 字符串数组
- **WHEN** 扫描项目内或外部的库、处理目录新增或确定已打开文件的归属
- **THEN** 服务端 SHALL 将条目规则追加到 A 已生效的 `workspace.ignoreDir` 之后，按 A 的根目录匹配。`/test` 只排除根下的同名项，`test` 匹配各层。项目和 B 的同名目录 SHALL 保持原有规则
- **AND** 对带规则的外部库，首次扫描 SHALL 纳入库根目录配置。重载后已打开文件 SHALL 按新规则重新确定归属
- **AND** 该设置 SHALL 与 `imports` 独立生效。路径数组、字符串简写、挂载继承范围和 VS Code 的数组设置 SHALL 保持原有行为

#### Scenario: 项目逐库指定直接导入的类型来源
- **GIVEN** 项目只导入 Game，并在挂载 Game 的条目中指定 Game 导入 Base
- **WHEN** 解析项目与各库中未显式导入的类型名
- **THEN** Game SHALL 能直接引用 Base 的公开类型。项目 SHALL NOT 经由 Game 自动获得 Base 的公开名称
- **AND** 各库 SHALL 依照挂载项目为其指定的来源独立解析，不继承项目自身的导入列表。库内配置 SHALL NOT 为项目或库增删类型依赖
- **AND** 仅限制名称的自动可见范围，已绑定的签名 SHALL 保留其参数与返回值的原始类型身份

#### Scenario: 两个项目使用相同声明和不同依赖范围
- **GIVEN** 两个独立项目挂载相同的库 A 和库 B，A 声明了一个独有的公开类型
- **WHEN** 一个项目配置 B 可直接引用 A 的类型，另一个项目配置 B 不可直接引用 A 的类型
- **THEN** B 中未显式导入的该类型名 SHALL 仅在前一个项目的分析上下文中绑定到 A 的声明
- **AND** 两个项目 SHALL 无需修改 A 或 B 的源码

### Requirement: 子工作区继承库列表并按声明目录解析路径

拆分后，各子工作区 SHALL 继承客户端工作区根目录的 `Lua.workspace.library`。子工作区根目录 SHALL 能按数组继承规则调整自己的挂载列表。普通子目录、路径规则和外部库的配置 SHALL NOT 改变挂载列表。

库列表中添加或移除的相对路径 SHALL 以声明该项的配置文件所在目录为基准。增删和去重 SHALL 比较规范化后的路径。展开上层列表时 SHALL NOT 以子工作区目录重新解析已继承的路径。

#### Scenario: 不同根目录声明相同的相对路径
- **GIVEN** `project/` 拆分为 `server/` 和 `client/`，`project/.luarc.json` 的库列表为 `["./lib"]`
- **WHEN** `server/.luarc.json` 的库列表也为 `["./lib"]`，`client/` 没有单独配置库
- **THEN** 服务端 SHALL 依次挂载 `project/lib/` 和 `project/server/lib/`，客户端 SHALL 仅挂载 `project/lib/`

#### Scenario: 子工作区重复添加或移除同一共享库
- **GIVEN** `project/.luarc.json` 的库列表为 `["./shared"]`，`server/` 和 `client/` 都继承该列表
- **WHEN** `server/.luarc.json` 的库列表为 `["../shared", "./lib"]`
- **THEN** 服务端 SHALL 只挂载一次 `project/shared/`，随后挂载 `project/server/lib/`
- **WHEN** 服务端将列表改为 `["- ../shared", "./lib"]`
- **THEN** 服务端 SHALL 只挂载 `project/server/lib/`，客户端 SHALL 仍挂载 `project/shared/`

#### Scenario: 普通子目录不能修改挂载列表
- **GIVEN** `server/` 是子工作区，已继承 `project/shared/`，`server/src/` 是普通目录
- **WHEN** `server/src/.luarc.json` 将库列表设为 `["- ...", "./other"]`
- **THEN** 服务端 SHALL 继续挂载 `project/shared/`，SHALL NOT 因此挂载 `project/server/src/other/`

### Requirement: 外部库路径变量

语言服务 SHALL 在合并 `Lua.workspace.library` 的添加、移除和去重项前展开路径变量。数组、命名库的路径简写和对象中的 `path` SHALL 采用同一规则。展开后仍为相对路径时 SHALL 沿用声明目录。此行为 SHALL NOT 改变其他路径设置或放宽 `${addons}` 的挂载限制。

#### Scenario: 机器相关的库路径
- **WHEN** 库路径使用 `${env:NAME}`、以 `$NAME` 开头或以独立的 `~` 路径段开头
- **THEN** 服务端 SHALL 分别读取进程环境变量或当前用户主目录。结果与后缀之间 SHALL 保留正确的路径分隔，根目录展开后仍应指向指定的子目录
- **AND** 找不到变量、值为空或无法确定主目录时 SHALL 跳过该项并记录警告。其他有效库仍可挂载

#### Scenario: 客户端工作区根与拆分项目
- **GIVEN** 客户端打开 `game` 并将其拆分为 `client` 和 `server`
- **WHEN** 子项目配置分别引用 `${workspaceFolder}/lib` 和 `./lib`
- **THEN** 前者 SHALL 从 `game` 解析，后者 SHALL 从子项目配置所在目录解析。子项目可按展开后的路径移除继承项

#### Scenario: 按客户端给出的文件夹名引用另一个根
- **WHEN** 库路径指定 `${workspaceFolder:Team SDK}/lua`
- **THEN** 服务端 SHALL 在客户端的所有工作区根中按显示名唯一匹配，支持自定义名称及尚未开始加载的根。拆分生成的子项目名 SHALL NOT 成为额外的工作区名称
- **AND** 名称缺失或重名时 SHALL 跳过该项并记录警告。客户端增加、移除或更名该工作区时 SHALL 更新引用该名称的项目，其他项目 SHALL NOT 因该引用重新挂载

### Requirement: Addon 通过库路径挂载

客户端可以向语言服务提供本机的 Addon 根目录。语言服务 SHALL 在 `Lua.workspace.library` 中按可用的 Addon 根目录展开 `${addons}` 路径前缀，沿用普通外部依赖库的挂载规则。语言服务 SHALL NOT 根据库路径或 `Lua.runtime.libraryVersions` 自动安装或更新 Addon。

#### Scenario: 两台机器使用相同的项目配置
- **GIVEN** 项目在 `workspace.library` 中声明 `${addons}/love2d/library`，两个客户端分别提供各自的 Addon 根目录
- **WHEN** 语言服务加载项目
- **THEN** 各自的工作区 SHALL 挂载本机根目录下的 `love2d/library`，项目配置无须存储任一机器的绝对路径
- **AND** 已配置的第三方库版本 SHALL 继续只影响声明的版本检查

### Requirement: Addon 声明包的维护分工

LuaLS 团队 SHALL 在 V4 迁移阶段统一维护目录内的全部 Addon 声明包，负责适配、修复与验收。后续 SHALL 按包逐步将维护工作交还社区。

#### Scenario: 不同来源的声明包迁移到 V4
- **WHEN** 声明由上游随库提供、由生成器产出，或由社区单独提供
- **THEN** LuaLS 团队 SHALL 负责目录所提供版本的 V4 兼容性，保留各包的来源信息
- **AND** 某个包交由社区接手后，其他尚未交接的包 SHALL 继续由 LuaLS 团队维护

#### Scenario: 修复宿主类型和历史接口
- **WHEN** Addon 缺少宿主类型、沿用原生语言的类型写法或包含历史接口
- **THEN** LuaLS 团队 SHALL 依据目标版本的 API 核对并维护相应声明，按 Lua 调用方实际接收和传入的值修正类型
- **AND** 可以限定在单文件内使用的内部类 SHOULD 标记为 `local`。仍需从其他文件按名引用的类 SHALL 保留其可见性
- **AND** 对需要保留的已废弃接口 SHOULD 标记 `@deprecated`，保留可核实的原因或替代方式

### Requirement: LuaLS 统一管理 Addon

LuaLS SHALL 提供可独立于编辑器使用的 Addon 搜索、安装、列举、更新和移除命令。VS Code 扩展 SHALL 复用 LuaLS 的管理能力提供界面。项目通过 `Lua.workspace.addons` 声明启用的 Addon。语言服务 SHALL 在打开项目或刷新配置时提示缺失的包，SHALL NOT 因读取项目配置而自动下载安装或更新包。

Addon 管理器 SHALL 仅向 LuaLS 提供 API 声明及其配套文档和分析设置。管理器 SHALL NOT 为用户程序分发、安装、更新或卸载 Lua 库实现、原生模块或其运行时依赖。

轻量版 LuaLS 随附的 Addon 内容 SHALL 仅包含目录索引。声明包按需安装，可独立于 LuaLS 更新。默认情况下项目 SHALL 只需记录启用的包名和选项，无需将声明内容复制到项目中。另行提供的全量离线版 LuaLS SHALL 自带与该服务器版本兼容的全部官方声明包。

#### Scenario: 独立发布官方声明包
- **WHEN** LuaLS 团队发布一批官方 Addon
- **THEN** 官方在线来源 SHALL 为 [LuaLS/LLS-Addons 的 GitHub Releases](https://github.com/LuaLS/LLS-Addons/releases)。每批 SHALL 提供一份完整目录索引和索引中各包独立的成品附件，声明包发布无需同时发布语言服务器
- **AND** 每份索引 SHALL 能确定各包选定修订所属的发布批次和下载位置。安装某包时 SHALL NOT 要求客户端下载整个仓库、访问各声明作者的上游仓库或自行应用迁移补丁

#### Scenario: 只有 LuaLS 维护的声明发生变化
- **GIVEN** 官方包的上游提交号没有变化，LuaLS 团队修改了其中的声明或配套配置并发布新批次
- **WHEN** 用户请求更新该包
- **THEN** LuaLS SHALL 能按官方发布的包内容识别更新，SHALL NOT 只比较上游提交号，也不得仅因同批次内的其他包发生变化而重新下载未变更的包

#### Scenario: 官方索引保留各包的历史兼容版本
- **GIVEN** 官方目录包含 FiveM 的新旧两份修订，新修订需要更高版本的 LuaLS，Penlight 的最新修订与两版 LuaLS 都兼容
- **WHEN** 旧版 LuaLS 需要安装缺包或更新这两个官方包
- **THEN** LuaLS SHALL 逐包选择当前有效索引中与自身兼容的最新修订，取得较早批次的 FiveM 和最新的 Penlight。索引 SHALL 保留选择历史兼容修订所需的信息及其下载位置
- **AND** 兼容判断 SHALL 使用语言服务器版本，SHALL NOT 根据项目设置的 Lua 运行时版本或 `Lua.runtime.libraryVersions` 选择声明包修订
- **AND** 若某包没有可用的兼容修订，LuaLS SHALL 指出具体包和兼容问题，不得将不兼容的修订当作可用包

#### Scenario: 两版 LuaLS 共用本机安装目录
- **GIVEN** 同一台机器上的两版 LuaLS 对某包分别需要较早和较新的兼容修订
- **WHEN** 新版更新该包，随后旧版再次打开项目或安装自己所需的兼容修订
- **THEN** 本机 SHALL 能同时保留并使用两份修订。新版的更新不得令旧版使用不兼容的声明，旧版的安装也不得将新版所用副本降级
- **AND** 选择不同修订 SHALL NOT 要求改写项目清单或在项目中记录版本。用户维护的 `path` 仍直接指向指定目录

#### Scenario: 自动淘汰已被完全替代的本机修订
- **GIVEN** 同一官方包的本机修订 1 和修订 2 支持相同的 LuaLS 版本，较新的修订 3 仅支持其中较新的 LuaLS
- **WHEN** 这些修订已在本机成功安装，修订 1 未被使用
- **THEN** LuaLS SHALL 自动淘汰修订 1，保留修订 2 和 3。即使执行更新的 LuaLS 仅需要修订 3，也不得使较早的 LuaLS 失去本机兼容副本
- **AND** 只有旧修订支持的每个 LuaLS 版本都能在本机选择同一个包的更新且可用的已安装修订时，旧修订才算被完全替代。无法确定覆盖范围时 SHALL 保留旧修订
- **AND** 新修订仅存在于在线目录、全量版随附数据或尚未成功安装时 SHALL NOT 视为已经替代。安装失败、刷新索引、项目停用或长期未访问均不能单独成为删除依据

#### Scenario: 旧修订仍被其他进程使用
- **GIVEN** 两个 LuaLS 进程同时使用同一份本机修订，另一个进程成功安装了可以完全替代它的新修订
- **WHEN** 其中一个使用者结束，另一个仍在使用旧修订
- **THEN** LuaLS SHALL 保留旧修订，允许剩余使用者继续读取。无法可靠确认使用状态时 SHALL 同样保留
- **WHEN** 所有使用者均已释放，后续再次执行自动清理
- **THEN** LuaLS SHALL 重新确认兼容覆盖和使用状态后再移除旧修订，避免在新使用者取得该修订后将其删除
- **AND** 自动清理 SHALL 仅处理 LuaLS 自己管理的本机已安装修订，SHALL NOT 清理全量版随附的文件、显式引用的本地来源或用户维护的目录

#### Scenario: 同一项目逐包选择声明来源
- **GIVEN** `Lua.workspace.addons` 显式启用 Penlight、LuaSocket 和 TeamSDK，`Lua.workspace.addonOptions` 按包名保存可选的 `path` 和 `features`
- **WHEN** Penlight 的 `path` 指向项目内的副本，TeamSDK 的 `path` 指向团队另行维护的目录，LuaSocket 未指定 `path`
- **THEN** LuaLS SHALL 分别从指定的两个目录和本机共享目录加载这些包。`path` 指向包含 `config.json` 的声明包根目录
- **AND** 只配置 `features` 的包 SHALL 继续使用本机共享目录。仅在 `addonOptions` 中出现的包 SHALL NOT 因此自动启用
- **AND** 已挂载的项目内声明 SHALL NOT 作为项目源码重复加载。定义跳转 SHALL 指向实际使用的文本文件

#### Scenario: 项目只保存实际加载的包目录
- **WHEN** 用户通过[安装命令](../command-line/spec.md#scenario-安装来源和目的地分开指定)选择声明来源和安装位置
- **THEN** 默认来源 SHALL 为 LuaLS 的包目录。使用默认共享安装时项目无需写入 `path`
- **AND** 仅传入 `--from` 引用现有声明包时，`path` SHALL 指向该来源。传入 `--path` 安装独立副本时，`path` SHALL 指向目的地，项目无需记录副本的原始来源

#### Scenario: 主动指定声明包的安装位置
- **WHEN** 用户在[点名安装时指定 `--path`](../command-line/spec.md#scenario-安装时指定路径和功能选项)，要求将声明包放入项目内的新目录或空目录
- **THEN** LuaLS SHALL 将点名的声明包以普通文本放入指定目录，成功后显式启用该包并记录它的 `path`。从此该副本由用户维护
- **AND** 只在项目配置中填写 `path` SHALL 直接使用该位置的声明包，SHALL NOT 触发复制或下载

#### Scenario: 用户维护指定路径的包
- **GIVEN** 一个已启用包的 `path` 指向用户维护的完整声明包，或多个项目引用同一份内部声明包
- **WHEN** LuaLS 加载声明、读取功能选项或管理项目的安装、更新和卸载
- **THEN** LuaLS SHALL 支持使用目录内的包清单、声明和附加设置，无需该包存在于官方目录或已安装到本机
- **AND** 管理命令 SHALL NOT 修改、更新或删除该目录内的文件。各个项目可以独立配置功能选项

#### Scenario: 在另一台机器上离线使用项目声明
- **GIVEN** 项目配置为某个包保存了相对路径 `./libs/penlight`，团队提交了展开的声明、清单及所需的直接依赖
- **WHEN** 队友将完整项目检出到另一处，在没有本机共享副本且未联网时打开该项目
- **THEN** LuaLS SHALL 从项目配置所在目录解析相对路径并使用检出的声明，定义跳转 SHALL 打开版本管理中的文本文件，无需先执行安装

#### Scenario: 用户指定的路径不可用
- **GIVEN** 已启用的包有显式 `path`，但该位置缺少有效的包，即使本机或官方目录存在同名包
- **WHEN** 用户打开项目、刷新配置、按清单补装或未指定 `--path` 直接启用该包
- **THEN** LuaLS SHALL 指出对应包和路径，SHALL NOT 改用同名本机副本或自动向该路径写入声明

#### Scenario: 只安装或更新一个包
- **GIVEN** 用户需要安装一个没有声明依赖的 Addon
- **WHEN** 用户显式安装该包或更新其本机副本
- **THEN** LuaLS SHALL 允许用户只取得该包的内容，无需下载其他声明包或升级语言服务器
- **AND** 本机的多个项目 SHALL 可以复用已安装的副本

#### Scenario: 轻量版与全量离线版的发布渠道
- **WHEN** 提供支持声明包管理的 LuaLS 发行物
- **THEN** 扩展市场 SHALL 只发布轻量版，随附 Addon 索引，不打入全部声明包
- **AND** 当前版本的全量离线版 LuaLS SHALL 通过[扩展仓库的 GitHub Release](https://github.com/LuaLS/vscode-lua/releases) 提供。同平台的轻量版和全量离线版 SHALL 使用相同的语言服务器版本
- **AND** 发行物下载入口 SHALL 与 LLS-Addons 仓库的官方声明目录及单包更新入口区分

#### Scenario: 全量离线版 LuaLS 自带适配本版本的全部声明包
- **GIVEN** 某次构建使用的官方索引中，FiveM 有新旧两份修订，新修订要求较新的 LuaLS，最新 Penlight 兼容两版 LuaLS
- **WHEN** 分别为这两个版本构建全量离线版 LuaLS
- **THEN** 每份发行物 SHALL 同时包含 LuaLS 本身、配套索引及构建时该版本能用的所有官方声明包。每个包只带一份当时最新的兼容修订，并保留匹配的直接依赖信息
- **AND** 较早版本 SHALL 自带较早的 FiveM，较新版本 SHALL 自带新版 FiveM，两者都带最新 Penlight。官方索引仍保留历史兼容版本，单份发行物无需收录同一个包的全部历史
- **AND** 运行时 SHALL 只从当前 LuaLS 安装目录读取其随附内容，无需用户另外下载、手动放置或导入声明归档。切换工作目录或在项目中放入同名文件 SHALL NOT 改变随附来源

#### Scenario: 在断网项目使用全量离线版 LuaLS
- **GIVEN** 用户取得全量离线版 LuaLS，其中自带 Penlight、LuaFileSystem 和其他声明包，项目只选择了 Penlight
- **WHEN** 用户打开项目且尚未安装这些声明
- **THEN** LuaLS SHALL 只提示缺少的声明，不自行解压或下载
- **WHEN** 用户按项目清单安装
- **THEN** LuaLS SHALL 只展开所缺的 Penlight 及其直接依赖 LuaFileSystem，无需联网即可加载声明。只将 Penlight 作为显式选择
- **AND** LuaLS SHALL NOT 因为其他包也随全量版分发就为项目解压或启用它们。再次安装时 SHALL 复用已解压且兼容的副本

#### Scenario: 带包名的安装和卸载同步修改项目清单
- **WHEN** 用户在项目中执行 `luals addon install penlight`
- **THEN** LuaLS SHALL 按该包的来源使用指定路径或补齐本机副本，并将包名加入 `Lua.workspace.addons`，已有条目不得重复
- **WHEN** 用户执行 `luals addon uninstall penlight`
- **THEN** LuaLS SHALL 只从当前项目的 `Lua.workspace.addons` 移除该包，保留该包在 `Lua.workspace.addonOptions` 中的 `path` 和 `features`，保留其他包的选择和选项

#### Scenario: 暂停使用后再次启用用户维护的包
- **GIVEN** 项目通过 `path` 引用 TeamSDK 并设置了功能选项，其他已启用的包都不依赖它
- **WHEN** 用户卸载 TeamSDK 并重新打开项目
- **THEN** LuaLS SHALL 停止加载它的声明和附加设置，SHALL NOT 仅因保留了选项而提示缺包
- **WHEN** 用户再次安装 TeamSDK，未提供新的路径或选项
- **THEN** LuaLS SHALL 沿用保留的来源和功能选项

#### Scenario: 安装并加载直接声明依赖
- **GIVEN** Penlight 的声明依赖 LuaFileSystem，用户只选择了 Penlight
- **WHEN** 用户安装 Penlight 或按项目清单补齐缺包
- **THEN** LuaLS SHALL 分别按各自的 `path` 选择来源，补齐缺少的本机包并记录启用来源。`Lua.workspace.addons` 只保存用户明确选择的 Penlight
- **AND** 加载项目时 SHALL 启用两个包。项目及其直接依赖所需的声明均已就绪时 SHALL 能离线使用
- **AND** 已有 Penlight 且其直接依赖未指定 `path`、本机也尚未安装该依赖时，打开项目 SHALL 仅提示缺失。用户执行 `luals addon install` 时 SHALL 只补齐该依赖

#### Scenario: 清理空声明包清单并继承根配置
- **WHEN** 项目从工作区根拆分，普通子目录或路径规则也写有声明包清单或选项
- **THEN** 仅工作区根和当前项目根 SHALL 提供有效的清单和选项，项目继承工作区根，普通子目录和路径规则不得改变挂载结果
- **WHEN** 停用最后一个显式包后本层清单不再含任何条目
- **THEN** 配置编辑器 SHALL 删除清单属性并保留路径、选项、注释和其他设置。如果还需排除根配置的包或保留其他继承操作，SHALL 保留相应条目

#### Scenario: 卸载时保留显式启用和多个包共用的依赖
- **GIVEN** `hc` 和 `love-nuklear` 都直接依赖 `love2d`
- **WHEN** 用户卸载其中一个包
- **THEN** LuaLS SHALL 保留另一个包和 `love2d` 的安装与启用状态
- **AND** 移除最后一个使用者后，显式启用的 `love2d` SHALL 保留。只有隐式依赖时 SHALL 撤回启用，并保留本机共享副本或用户维护的文件

#### Scenario: 本机共享包的卸载
- **GIVEN** 两个项目都启用了同一份本机安装的声明包
- **WHEN** 用户在一个项目中卸载该包
- **THEN** LuaLS SHALL 只撤回当前项目的选择，保留本机副本和另一项目的使用能力

#### Scenario: 无编辑器时按项目安装缺失的包
- **GIVEN** 项目配置列出了两个 Addon，其中一个已安装
- **WHEN** 用户在项目目录显式执行不带包名的 Addon 安装命令
- **THEN** LuaLS SHALL 用 `luals addon install` 只补齐尚未安装且未指定 `path` 的包，保留已安装包及项目清单，无需启动 VS Code
- **AND** 在相同环境中重新运行项目检查时 SHALL 可以使用两个包的声明

#### Scenario: 同一安装在不同项目分别启用
- **GIVEN** 编辑器打开的根目录拆分为服务端和客户端两个项目，只有客户端声明启用某个已安装的 Addon
- **WHEN** 用户刷新无关设置或重启语言服务
- **THEN** 仅客户端项目 SHALL 加载该 Addon 提供的库路径和附加设置
- **AND** 显式配置的项目设置 SHALL 优先于 Addon 提供的设置

#### Scenario: 停用不影响其他配置来源
- **GIVEN** Addon 提供的部分库路径或数组项也由用户或另一个已启用的 Addon 提供
- **WHEN** 项目停用该 Addon
- **THEN** 语言服务 SHALL 只撤回该 Addon 的配置贡献，保留其他来源提供的值

### Requirement: Addon 按项目选择可选功能

Addon SHALL 能在包清单中声明具名的可选功能。功能选项 SHALL 支持布尔值、枚举、字符串和数字。每项有默认值。布尔开关和枚举候选可以贡献附加声明目录和分析设置。LuaLS SHALL 提供不依赖编辑器的 CLI，允许用户列出选项、查看类型、默认值和当前项目的生效值，以及为当前项目设置选项或恢复默认值。编辑器界面 SHALL 复用相同的选择和解析规则。

#### Scenario: 包清单与项目选项分别保存
- **GIVEN** `Lua.workspace.addons` 是仅含显式包名的字符串数组，`Lua.workspace.addonOptions` 中每个包的 `features` 按选项名存放项目显式选择的值
- **WHEN** 项目为已启用的包或其直接依赖设置选项
- **THEN** 布尔选项的 `true` 表示显式启用，`false` 表示显式关闭。省略任意选项或恢复默认值 SHALL 采用该包的默认设置
- **AND** 仅修改或重置某个包的功能选项 SHALL NOT 改变该包的 `path`、自动把它加入显式包清单或改变其他项目使用的声明与选项

#### Scenario: 选项按声明的类型保存
- **GIVEN** 一个包声明了布尔选项、枚举、可自由填写的字符串和数字
- **WHEN** 用户为项目设置各项的值
- **THEN** LuaLS SHALL 保留各值的类型。枚举只接受声明的候选，字符串和数字不受预设候选列表限制
- **AND** 合法的 `false`、`0` 和空字符串 SHALL 与未指定选项区分。恢复默认后 SHALL 清除对应的显式选择，不改变其他选项

#### Scenario: 只校验选项类型、枚举候选和目标设置
- **GIVEN** 包为项目提供可选功能
- **WHEN** CLI 或编辑器解析项目选项
- **THEN** LuaLS SHALL 按声明的类型和枚举候选检查，映射到分析设置时 SHALL 复用目标设置已有的校验和转换。首版不引入包自定义的取值范围、长度或格式规则
- **AND** CLI 遇到无效输入时 SHALL 指出包、选项和原因并保留原配置。手工配置中的无效选项 SHALL 单独提示并回退到该项的默认值，其他有效选项仍生效

#### Scenario: 自定义值仅映射到预先声明的分析设置
- **GIVEN** 声明包将一个字符串选项或数字选项映射到明确的分析设置
- **WHEN** 用户为当前项目选择一个合法值
- **THEN** LuaLS SHALL 以选项的值和类型参与该包的设置合并。项目显式设置仍优先，撤回该包时 SHALL 保留其他来源
- **AND** 自由填写的值 SHALL NOT 用于指定或拼接附加声明目录，也不得作为代码执行。附加目录仅由布尔开关和预先列出的枚举候选选择
- **AND** 首版 SHALL NOT 新增供元编程直接读取 Addon 选项的接口

#### Scenario: 同一安装在两个项目选用不同声明
- **GIVEN** 两个项目启用了同一份 Penlight 声明包，全局声明是默认关闭的可选功能
- **WHEN** 用户通过 CLI 只为第一个项目启用全局声明
- **THEN** 只有第一个项目 SHALL 获得包提供的 36 个全局模块名
- **AND** 两个项目 SHALL 都能通过局部导入子模块或独立环境获得补全、签名和定义
- **AND** 恢复默认后，第一个项目 SHALL 撤回这组全局声明，保留基础声明

#### Scenario: 功能默认值和项目设置
- **GIVEN** 一个已启用的 Addon 有默认开启的功能，项目显式配置了该功能也提供的设置
- **WHEN** 用户通过 CLI 查看、停用再恢复该功能
- **THEN** CLI SHALL 区分项目显式关闭和沿用包的默认值
- **AND** 项目显式设置 SHALL 始终优先，其他来源提供的相同目录和设置 SHALL 保留

### Requirement: 外部库继承挂载它的工作区根配置

对通过 `Lua.workspace.library` 挂载的工作区外部目录，语言服务 SHALL 将库根目录视为工作区根目录的直接子目录来合并配置。库内各级目录 SHALL 能通过自己的配置调整允许按目录设置的项。语言服务 SHALL NOT 从库根目录向磁盘上的父目录继续查找配置。库内配置 SHALL NOT 更改工作区挂载列表。

#### Scenario: 库继承项目设置并补充自己的配置
- **GIVEN** 项目挂载 `../shared`，根配置将 `runtime.version` 设为 `Lua 5.5`，`diagnostics.globals` 为 `["Game"]`
- **WHEN** `shared/.luarc.json` 仅将 `diagnostics.globals` 设为 `["Shared"]`
- **THEN** `shared/utils.lua` SHALL 使用 `Lua 5.5` 和 `["Game", "Shared"]`，项目自身的全局白名单 SHALL 仍为 `["Game"]`
- **AND** 库在 `shared/sub/.luarc.jsonc` 中指定 `Lua 5.4` 时，`shared/sub/util.lua` 和 `shared/utils.lua` SHALL 仍使用 `Lua 5.5`

#### Scenario: 项目路径规则覆盖库内规则
- **GIVEN** 外部库自己的路径规则为 `utils.lua` 设置诊断等级，挂载项目的路径规则为同一文件的同一诊断设置不同等级
- **WHEN** 查询该工作区中 `utils.lua` 的有效配置
- **THEN** 项目的路径规则 SHALL 优先，移除项目规则后 SHALL 恢复库内规则的等级

#### Scenario: 两个工作区挂载同一外部库
- **GIVEN** 工作区 A 和 B 分别指定 `Lua 5.4` 和 `Lua 5.5`，共同挂载的外部库根配置指定 `LuaJIT`，库的磁盘父目录另有版本设置
- **WHEN** 两个工作区查询同一库文件的配置
- **THEN** A SHALL 使用 `Lua 5.4`，B SHALL 使用 `Lua 5.5`，结果与查询顺序无关
- **AND** A 改变根配置或撤销挂载后，B 的查询结果 SHALL 保持不变

### Requirement: 匹配文件的路径规则优先于普通目录设置

目录配置 SHALL 支持以方括号包围相对路径来指定配置块。路径以声明该块的配置文件所在目录为基准。语言服务 SHALL 在普通目录设置合并后应用匹配的路径规则，沿用标量覆盖、映射和数组继承规则。路径规则 SHALL NOT 扩大配置项的适用范围。

#### Scenario: 根配置为指定的子工作区设置运行版本
- **GIVEN** 根配置将 `workspace.folders` 设为 `["./server", "./client", "./server-tools"]`，默认使用 `Lua 5.4`，`server/.luarc.json` 的普通设置指定 `Lua 5.5`
- **WHEN** 根配置在 `[./server]` 中将 `runtime.version` 设为 `LuaJIT`
- **THEN** `server/main.lua` 和 `server/db/query.lua` SHALL 使用 `LuaJIT`，`client/main.lua` 和 `server-tools/main.lua` SHALL 仍使用 `Lua 5.4`
- **AND** 将该规则改写为 `[./server/]` 时结果 SHALL 保持不变，移除规则后服务端 SHALL 恢复使用 `Lua 5.5`

#### Scenario: 项目覆盖第三方库的普通目录设置
- **GIVEN** `thirdparty/.luarc.json` 将 `diagnostics.enable` 设为 `true` 并将 `runtime.unicodeName` 设为 `true`
- **WHEN** 项目根目录的 `.luarc.json` 在 `[./thirdparty/]` 中将 `diagnostics.enable` 设为 `false`
- **THEN** `thirdparty/lib/init.lua` SHALL 关闭诊断并保留 `runtime.unicodeName` 的值 `true`，`thirdparty-extra/init.lua` SHALL 不受此规则影响
- **AND** 移除该路径规则后，`thirdparty/lib/init.lua` SHALL 恢复库自身的诊断设置

#### Scenario: 项目只调整一个文件的诊断
- **GIVEN** `src/.luarc.jsonc` 在 `[./generated.lua]` 中将 `diagnostics.disable` 设为 `["unused-local"]`
- **WHEN** 查询 `src/generated.lua` 和 `src/sub/generated.lua` 的配置
- **THEN** 这条规则 SHALL 只对 `src/generated.lua` 生效

### Requirement: 重叠的路径规则按声明目录和目标范围依次合并

多个路径规则同时命中时，语言服务 SHALL 先按声明所在目录从内向外逐层合并。同一份配置内 SHALL 从较宽的目标目录到较窄的子目录依次合并，最后应用精确文件规则。结果 SHALL 与 JSON 对象中键的书写顺序无关。各规则未覆盖的配置项 SHALL 保留。

#### Scenario: 外层项目的目录规则覆盖库内的精确文件规则
- **GIVEN** `thirdparty/.luarc.json` 在 `[./other.lua]` 中启用诊断并将 `runtime.unicodeName` 设为 `true`
- **WHEN** 工作区根目录的 `.luarc.json` 在 `[./thirdparty/]` 中关闭诊断
- **THEN** `thirdparty/other.lua` SHALL 关闭诊断并保留 `runtime.unicodeName` 的值 `true`

#### Scenario: 同一配置内为子目录和单个文件设置例外
- **GIVEN** 同一份配置在 `[./thirdparty/]` 中关闭诊断，在 `[./thirdparty/core/]` 中启用诊断，在 `[./thirdparty/core/generated.lua]` 中关闭诊断
- **WHEN** 分别按正序和逆序书写这三个键
- **THEN** 两次查询中 `thirdparty/core/main.lua` SHALL 都启用诊断，`thirdparty/other.lua` 和 `thirdparty/core/generated.lua` SHALL 都关闭诊断

### Requirement: 映射中的空值撤销继承，默认值最后补齐

目录配置合并时，省略映射键 SHALL 保留上层的值，显式 `null` SHALL 删除该键在此前各层合并得到的值。后续目录 SHALL 能重新指定该键。所有显式配置合并完成后，只有缺失项 SHALL 回退到默认值。

#### Scenario: 删除一个映射键并在下级重新设置
- **GIVEN** 基础配置中某映射项为 `"a"`，根目录将它改为 `"b"`
- **WHEN** 子目录将该项设为 `null`，孙目录将其设为 `"c"`
- **THEN** 子目录该项 SHALL 按缺失处理，不再取 `"a"` 或 `"b"`，孙目录 SHALL 使用 `"c"`
- **AND** 移除子目录的 `null` 设置后，子目录 SHALL 重新继承 `"b"`

#### Scenario: 显式值不触发默认值回退
- **WHEN** 目录配置将 `window.progressBar` 设为 `false`，将 `runtime.path` 设为 `["- ..."]`
- **THEN** 合并结果 SHALL 保留 `false` 和空搜索路径数组，不得重新填入默认开关或搜索路径

### Requirement: 数组按结构继承上层的有效值

允许按目录配置的数组 SHALL 使用相同的合并规则。默认在本层数组开头展开此前目录设置和路径规则合并得到的数组。单独的 `"..."` SHALL 指定展开位置，`"- ..."` SHALL 屏蔽整个上层数组。没有先前目录值时，`"..."` SHALL 展开为空。

#### Scenario: 子目录默认追加或保留原值
- **GIVEN** 上层有效数组为 `["a", "b"]`
- **WHEN** 子目录配置 `["c"]` 或 `[]`
- **THEN** 结果 SHALL 分别为 `["a", "b", "c"]` 和 `["a", "b"]`

#### Scenario: 指定搜索路径的展开位置
- **GIVEN** 上层 `runtime.path` 为 `["?.lua", "?/init.lua"]`
- **WHEN** 子目录配置 `["server/?.lua", "...", "shared/?.lua"]`
- **THEN** 结果 SHALL 为 `["server/?.lua", "?.lua", "?/init.lua", "shared/?.lua"]`

#### Scenario: 整体替换或清空
- **GIVEN** 上层有效数组为 `["a", "b"]`
- **WHEN** 子目录配置 `["- ...", "c"]` 或 `["- ..."]`
- **THEN** 结果 SHALL 分别为 `["c"]` 和 `[]`

### Requirement: 用空格区分增删指令和普通值

仅当字符串以正号或负号紧跟一个普通空格（U+0020）开头时，合并器 SHALL 将其识别为增删指令。`"+ xxx"` SHALL 按字面量添加 `"xxx"`，`"- xxx"` SHALL 移除 `"xxx"`，其中 `"- ..."` 保留为屏蔽继承的指令。上层已经合并的值 SHALL NOT 在下层重新解释为指令。

#### Scenario: 非标准符号与增删指令共存
- **GIVEN** 上层 `runtime.nonstandardSymbol` 为 `["!", "-="]`
- **WHEN** 子目录配置 `["- -=", "+=", "+ *="]`
- **THEN** 结果 SHALL 为 `["!", "+=", "*="]`

#### Scenario: 字面量跨目录保留
- **GIVEN** 本层用 `["+ ...", "+ - x"]` 向空数组追加两个字符串
- **WHEN** 下级目录继承该数组并添加 `"y"`
- **THEN** 结果 SHALL 为 `["...", "- x", "y"]`

### Requirement: 数组不重复添加已有的值

普通添加、显式添加和展开上层数组 SHALL 遵循相同的去重规则。按展开顺序添加值时，如果结果中已有相同的值，合并器 SHALL 保留其当前位置，SHALL NOT 再次插入该值。

#### Scenario: 本层和父层都包含相同值
- **GIVEN** 上层有效数组为 `["a", "b"]`
- **WHEN** 子目录配置 `["a", "+ b", "c", "+ c"]`
- **THEN** 结果 SHALL 为 `["a", "b", "c"]`

#### Scenario: 先列出上层数组中的某一项
- **GIVEN** 上层有效数组为 `["a", "b", "c"]`
- **WHEN** 子目录配置 `["c", "..."]`
- **THEN** 结果 SHALL 为 `["c", "a", "b"]`，展开到上层的 `"c"` 时 SHALL 保留本层已经确定的位置

### Requirement: 精简公开设置并兼容已废弃的配置

已确认废弃的配置项 SHALL 从 VS Code 设置页隐藏。语言服务 SHALL 继续接受原有来源中的合法旧配置。配置项仅改名时 SHALL 沿用旧名映射规则。旧值是否影响行为 SHALL 遵循对应功能的兼容约定。

#### Scenario: 生成设置时隐藏废弃项
- **GIVEN** 旧版扩展清单已包含废弃的 `Lua.type.inferParamType`
- **WHEN** 运行 `--build-config` 更新该清单或生成新清单
- **THEN** 生成的 VS Code 设置页 SHALL NOT 展示该开关
- **AND** 中英文目录配置 Schema SHALL 继续接受旧键，标记其已废弃且不在补全中推荐

#### Scenario: 旧设置的兼容行为各自保留
- **GIVEN** 项目仍配置旧诊断分组和 `type.inferParamType`
- **WHEN** 加载或刷新配置
- **THEN** 旧诊断组的设置 SHALL 按诊断配置兼容规则参与选择
- **AND** 省略、开启或关闭旧参数推断开关 SHALL 得到相同的参数推断结果

#### Scenario: 旧推断预算只保留输入兼容
- **GIVEN** 已废弃的 `Lua.type.maxUnionVariants` 和 `Lua.type.inferTableSize` 仍出现在旧配置中
- **WHEN** 分别加载、修改或移除这两个键
- **THEN** 语言服务 SHALL 接受合法旧值，SHALL NOT 据此改变内核预算、类型推断或诊断结果
- **AND** VS Code 设置页 SHALL 隐藏这两个键，中英文目录配置 Schema SHALL 接受旧键并标为废弃且不推荐补全

#### Scenario: 废弃悬浮自动展开别名开关
- **WHEN** 用户省略 `Lua.hover.expandAlias` 或显式设为 `true` 或 `false`
- **THEN** 三种配置 SHALL 使用相同的透明别名和按需展开规则
- **AND** VS Code 设置页 SHALL 隐藏该开关，中英文目录配置 Schema SHALL 继续接受旧键，标记为废弃并停止推荐补全

#### Scenario: 已由新机制取代的旧配置
- **WHEN** 生成或更新 VS Code 设置清单及中英文目录配置 Schema
- **THEN** `type.checkTableShape`、`runtime.meta`、`runtime.plugin`、`runtime.pluginArgs`、`workspace.checkThirdParty`、`workspace.userThirdParty` 和 `docScriptPath` SHALL 遵循废弃键的隐藏和输入兼容规则
- **AND** 设置说明 SHALL 标明当前行为，有替代办法时给出迁移入口

#### Scenario: 在已有配置中区分废弃和暂未恢复的设置
- **WHEN** 生成扩展清单、设置译文和目录配置 Schema
- **THEN** VS Code 设置页 SHALL 不注册废弃键、改名前的旧键和暂未恢复的设置。目录配置 SHALL 接受已有值且不推荐补全这些键
- **AND** 中文描述 SHALL 分别以“（废弃）”或“（尚未恢复）”开头，英文分别使用“(Deprecated)”或“(Not yet restored)”
- **AND** `hover.enumsLimit` 的旧名说明 SHALL 指向 `hover.maxTypes`，新名称的说明 SHALL 不带废弃标记，两个名称的取值规则 SHALL 相同

#### Scenario: 暂未启用的设置
- **WHEN** 当前版本不支持拼写和命名检查
- **THEN** 设置页 SHALL 隐藏 `spell.dict`、`nameStyle.config`，目录配置 Schema SHALL 接受旧写法且不推荐这些键或空分类
- **AND** 暂缓功能的设置 SHALL NOT 标记为永久废弃

### Requirement: 配置项改名后长期兼容旧名

配置项改名时，语言服务 SHALL 维护旧名到当前名称的兼容映射。所有原本接受该项的配置来源 SHALL 继续接受旧名。配置补全和新生成的配置示例 SHALL 使用当前名称。

#### Scenario: 仅使用旧配置名
- **GIVEN** 配置项只发生改名，配置文件仍使用旧名
- **WHEN** 加载或刷新配置
- **THEN** 有效值、作用范围和继承行为 SHALL 与在同一位置使用当前名称一致
- **AND** 用户 SHALL 无需修改原有配置文件

### Requirement: 显式导入模块和可选的补全导入

语言服务 SHALL 按目标文档的模块路径设置匹配文件名及模块返回的具名类。未定义全局名的快捷修复 SHALL 独立于默认关闭的 `completion.autoRequire`。设置页和目录配置 SHALL 提供该开关和默认值为 `require` 的 `completion.requireFunction`。

#### Scenario: 未定义名称的快捷修复
- **GIVEN** 目标模块返回带 `@class` 的稳定局部绑定
- **WHEN** 读取与类名或文件名匹配的未定义全局名
- **THEN** 即使未开启补全导入，也 SHALL 提供以该名称绑定模块的快捷修复
- **AND** 不同来源 SHALL 分别显示能唯一解析到目标的模块路径，排除当前文件、未返回的内部类和重复导入

#### Scenario: 选择标有来源的候选
- **WHEN** 开启补全导入后输入裸名称并选择标有模块来源的候选
- **THEN** SHALL 一次补全名称并插入对应的局部导入，不再要求确认，编辑范围不得重叠
- **AND** 普通候选、字段访问、注释、字符串、已绑定的名称和私有环境 SHALL NOT 触发导入

#### Scenario: 使用自定义加载函数
- **WHEN** 通过快捷修复、补全或显式导入命令插入模块
- **THEN** SHALL 使用目标文档配置的加载函数名，跟随已有顶层导入区的括号和引号风格，保留首行解释器指令及换行符
- **AND** 无效函数名 SHALL NOT 写入文件，配置函数名本身 SHALL NOT 改变函数的运行时语义或类型推断

### Requirement: 补全和行内提示读取目标文档的配置

服务端 SHALL 按请求文档读取 `Lua.completion.showParams`、`Lua.completion.displayContext`、`Lua.hint.paramName`、`Lua.hint.arrayIndex` 和 `Lua.hint.semicolon`。行内提示 SHALL 遵循总开关及请求范围。

#### Scenario: 隐藏补全标签中的形参
- **WHEN** 用户关闭 `completion.showParams` 并补全局部函数、全局函数或方法
- **THEN** 标签 SHALL 只显示函数名，隐藏形参后等价的普通候选 SHALL 合并
- **AND** 名称过滤、标识符替换范围及 `completion.callSnippet` 决定的插入内容 SHALL 保持有效

#### Scenario: 请求函数源码预览
- **WHEN** `completion.displayContext` 为正数且候选有可用的 Lua 函数实现
- **THEN** 补全文档 SHALL 保留原有说明，并追加至多指定行数的源码，到函数末尾停止
- **AND** 值为 `0` 或来源是 meta 声明时 SHALL 省略源码

#### Scenario: 首次行内提示等待跨文件签名
- **GIVEN** 调用文件已打开，项目的配置或跨文件声明仍在加载
- **WHEN** 客户端请求 `textDocument/inlayHint` 且未声明 `workspace.inlayHint.refreshSupport`
- **THEN** 服务端 SHALL 等待所属项目就绪后读取签名和配置。等待中若文件被替换、关闭重开或客户端版本变化，SHALL 放弃旧请求的提示
- **AND** 支持刷新的客户端 MAY 在加载期间取得当前已知的提示。项目加载完成后服务端 SHALL 请求 `workspace/inlayHint/refresh`，允许客户端用完整索引重新查询

#### Scenario: 限制局部变量和形参的行内类型提示长度
- **WHEN** 当前文件启用了局部变量或形参的类型提示，并设置 `hint.maxTypeLength`
- **THEN** 标准行内提示和 `$/requestHint` SHALL 按 Unicode 码点限制整个类型标签的长度，计入冒号和空格。默认 `-1` 不限制。上限为 0、1、2 时无法显示前缀和类型，SHALL 省略类型提示
- **AND** 超限时 SHALL 将末尾替换为单个省略号，恰好等长的标签原样显示。标准行内提示的工具提示 SHALL 保留原始类型文本。参数名、数组下标、异步和分号提示不受影响

#### Scenario: 调用处的参数名提示
- **WHEN** 用户未配置 `hint.paramName` 或显式选择 `Literal`
- **THEN** 服务端 SHALL 只为数字、字符串、布尔值、`nil` 和表字面量提示对应的参数名，包括负数字面量及括号包裹的字面量
- **AND** 跳过变量、字段、下标、调用和运算表达式时 SHALL 保留后续实参对应的形参位置
- **AND** 显式选择 `All` 时 SHALL 也提示非字面量实参，仍省略与形参同名的直接变量，`Disable` SHALL 关闭参数名提示

#### Scenario: 提示隐式数组下标
- **WHEN** `hint.arrayIndex` 为 `Auto`
- **THEN** 数组包含四项以上隐式元素或混有显式键时，服务端 SHALL 从 1 开始给隐式元素编号。显式键 SHALL 不占用序号
- **AND** `Enable` SHALL 包含短数组，`Disable` SHALL 关闭下标提示

#### Scenario: 虚拟分号
- **WHEN** `hint.semicolon` 为 `SameLine`
- **THEN** 服务端 SHALL 只提示同一行相邻语句间缺少的分号
- **AND** `All` SHALL 包含行末和块末，`Disable` SHALL 关闭分号提示，已有分隔符的位置 SHALL 不重复提示

### Requirement: 格式化按当前文档的扩展语法生效

整篇、选区和回车格式化 SHALL 使用目标文档当前版本和配置对应的语法快照。内置格式化器 SHALL 保留已启用且能识别的扩展符号。文件存在未启用的扩展符号时，服务端 SHALL NOT 让原生格式化器改写该文件。独立的换行缩进补正仍由 `language.fixIndent` 控制。

#### Scenario: 整篇和选区格式化保留未修改的行
- **GIVEN** 格式化范围包含两段需要调整的内容，中间有未修改的行
- **WHEN** 客户端请求整篇或选区格式化
- **THEN** 服务端 SHALL 以原文坐标返回按位置排序且互不重叠的编辑，保留能对齐的未修改行，避免重写整篇文档
- **AND** 编辑边界 SHALL 遵循协商的位置编码，不得切开字符或 CRLF，选区内的偏移 SHALL 换算为文档位置
- **AND** 依次拼接保留的原文和各段新文本 SHALL 得到完整格式化结果，原文已符合格式时 SHALL 不返回编辑

#### Scenario: 多行方括号下标的缩进
- **GIVEN** 方括号下标内的键表达式另起一行
- **WHEN** 服务端格式化文档
- **THEN** 键表达式 SHALL 按请求指定的空格或制表符多缩进一级，嵌套下标逐层缩进
- **AND** 同行的键 SHALL NOT 因该规则增加缩进，再次格式化 SHALL 保持结果一致

#### Scenario: 输入换行时同时读取编辑器缩进和输入格式化选项
- **GIVEN** 编辑器发送带有 `insertSpaces` 和 `tabSize` 的格式化请求
- **WHEN** 回车触发对上一行的格式化
- **THEN** 该请求中的缩进方式和宽度 SHALL 与整篇和选区格式化一样优先于默认配置和 `.editorconfig` 中的缩进设置
- **AND** `typeFormat.config` 中的行格式化和表分隔符选项 SHALL 同时生效
- **AND** 关闭 `format.enable` 后 SHALL NOT 返回换行编辑

#### Scenario: 各文件的扩展符号相互独立
- **GIVEN** 两个目录的文件使用相同的可选字段、下标和方法访问
- **WHEN** 仅一个目录通过 `runtime.nonstandardSymbol` 开启 `?.`、`?[` 和 `?:`
- **THEN** 仅开启的目录 SHALL 得到保留这些符号的格式化结果，调用顺序 SHALL NOT 影响结果
- **AND** 切换配置后，下一次请求 SHALL 使用新配置。通过 LuaJIT 扩展开启的符号 SHALL 同样生效

#### Scenario: 双斜杠注释与整除
- **WHEN** 当前快照包含以 `//` 开始的行注释
- **THEN** 服务端 SHALL 跳过原生格式化，避免将注释内容改写成代码
- **AND** 普通整除、字符串或其他注释里的双斜杠 SHALL NOT 触发此保护

### Requirement: 编辑器默认配置

服务端、生成的 VS Code 配置和目录配置 Schema SHALL 使用同一套默认值。用户显式配置 SHALL 优先于默认值。

#### Scenario: 未指定运行时和编辑器提示
- **WHEN** 工作区未设置 `runtime.version`、`codeLens.enable`、`hint.enable` 和 `language.completeAnnotation`
- **THEN** 工作区 SHALL 使用 Lua 5.5 语法和标准库，默认开启 CodeLens 和行内提示，默认关闭注解回车续行

#### Scenario: 注解续行开关
- **WHEN** 支持语言配置的客户端打开 `language.completeAnnotation`
- **THEN** 服务端 SHALL 下发注解和文档注释的回车续行规则
- **WHEN** 关闭该项
- **THEN** 服务端 SHALL 撤回续行规则，保留自动闭合与缩进规则。此选项 SHALL NOT 改变注解候选补全
