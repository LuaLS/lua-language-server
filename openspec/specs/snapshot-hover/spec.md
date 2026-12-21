# 快照悬浮

## Purpose

让依赖文档更新后，悬浮能够展示当前快照求得的类型，并保持请求文档上的位置与范围正确；在不启动客户端时也可以验收协议处理结果。

## Requirements

### Requirement: 悬浮展示当前的抽象类型

对支持求值的读取节点，悬浮 SHALL 展示 VM 抽象类型名，而不是将抽象类型对象显示为普通 `table`。

#### Scenario: 跨文件类型换代
- **WHEN** 读取节点所在文件不变，其依赖文件发布更新快照并改变读取类型
- **THEN** 悬浮 SHALL 显示新类型，并以请求的坐标编码继续指向原读取节点

#### Scenario: 函数体内的关键字
- **WHEN** 用户悬浮在函数体内的 `if`、`then` 或 `end` 上
- **THEN** 悬浮 SHALL NOT 显示外层函数的签名。函数头与函数体内有独立语义的标识符 SHALL 继续展示各自的信息

### Requirement: 签名帮助高亮完整形参

签名帮助 SHALL 使用签名中完整的形参文本定位高亮范围，包括可选标记、变参标记和类型，不包含分隔相邻形参的逗号和空格。参数说明 SHALL 仍按原形参名查找。

#### Scenario: 签名帮助区分字面量重载
- **GIVEN** 同一个函数有多个重载，其中部分形参声明为字符串、数字或布尔字面量
- **WHEN** 用户在调用中请求签名帮助
- **THEN** 各重载 SHALL 在形参类型处显示声明的字面量，宽类型形参 SHALL 保留原类型
- **AND** 活动签名 SHALL 仍按调用匹配结果选定。高亮范围 SHALL 按包含字面量的签名计算

#### Scenario: 客户端支持参数范围
- **WHEN** 客户端声明 `labelOffsetSupport` 且当前形参为 `point: Point`
- **THEN** 服务 SHALL 返回该形参在签名中的 UTF-16 起止偏移，左闭右开
- **AND** 嵌套回调中的同名形参或逗号 SHALL NOT 改变该范围

#### Scenario: 客户端仅支持参数文本
- **WHEN** 客户端没有声明 `labelOffsetSupport`
- **THEN** 服务 SHALL 将签名中对应的完整形参子串作为参数标签

### Requirement: 补全列表与候选详情

语言服务 SHALL 为支持 `labelDetails` 的客户端提供可确定的简短类型。函数候选的 `labelDetails.description` SHALL 展示 `function`。`detail` SHALL 保留函数名和形参，SHALL NOT 附加返回值行。支持 Markdown 的客户端选中候选时 SHALL 能在文档正文中查看完整签名和可用的说明。

#### Scenario: 函数返回一个或多个值
- **WHEN** 客户端请求函数补全并解析选中的候选
- **THEN** 服务 SHALL 保持列表中的函数类型，签名标题中不展示返回值
- **AND** Markdown 正文 SHALL 保留与悬浮一致的返回值信息

#### Scenario: 输入成员前缀后查看详情
- **WHEN** 客户端支持标签详情和 Markdown 文档解析，用户在点号或冒号之后继续输入成员名
- **THEN** 服务 SHALL 支持按当前前缀刷新候选。选中函数后 SHALL 展示对应签名与文档正文，选中类值后 SHALL 能查看按名称排列的字段
- **AND** 同一函数的重载产生相同标签和相同插入内容时 SHALL 合并为一项，标签或插入内容不同时 SHALL 分别保留
- **AND** 普通表字段在读点前有确定的覆盖写入时 SHALL 使用更新后的值。客户端未声明标签详情支持时 SHALL 不发送额外的类型标签

#### Scenario: 事件重载仅字面量不同
- **GIVEN** 一个方法按事件名字面量声明多个重载，形参名和插入内容相同
- **WHEN** 用户补全方法名
- **THEN** 列表 SHALL 只展示一项相同的普通候选。调用片段 SHALL 按实际插入文本去重
- **AND** 详情与悬浮 SHALL 折叠显示相同且没有新说明的签名。参数补全和调用匹配 SHALL 保留各个字面量

#### Scenario: 在同一列表内切换候选
- **GIVEN** 客户端已取得补全列表，用户没有改变补全位置和接收者
- **WHEN** 后台发布快照后，用户切换选中项或回到之前的选中项
- **THEN** 服务 SHALL 按当前可见声明提供成员、局部名和全局名的详情，包括带参数的函数候选。原有插入内容和编辑范围 SHALL 保持不变
- **AND** 服务 SHALL NOT 把旧快照的节点编号或求值结果用于新快照。候选不再可见时 SHALL NOT 返回失效的详情

#### Scenario: 客户端在输入全局名时沿用第一批候选
- **GIVEN** 客户端收到首个字符的全局名候选，并在继续输入时自行筛选列表
- **WHEN** 同一单词的快照在选中候选前发布，客户端仍用原候选请求详情
- **THEN** 服务 SHALL 按当前可见声明提供该全局名的类型和文档，保留原候选的编辑范围及插入内容
- **AND** 声明被撤回、输入转到其他位置或成员访问、配置改变或文件重新打开时，服务 SHALL NOT 返回旧的详情

#### Scenario: 预览变量与模块字段
- **WHEN** 能显示 Markdown 详情的客户端选中局部、全局或成员候选
- **THEN** 服务 SHALL 按悬浮的展示规则提供类型、签名、文档和类字段，保留配置要求的源码预览
- **AND** 补全 SHALL 优先展示声明的类名。透明别名可解析时 SHALL 展开到导出类型或普通别名，无法展开时 SHALL 显示 `any`
- **AND** 其他文件的局部变量和形参 SHALL NOT 作为全局语义候选出现

#### Scenario: 类字段使用透明泛型别名
- **WHEN** 用户查看类的悬浮、展开更多字段或解析补全详情
- **THEN** 可见字段 SHALL 像单独查看该成员一样展开透明别名，保留普通别名的名称，无法展开的透明别名 SHALL 显示 `any`
- **AND** 预览 SHALL 只对当前层级显示的字段执行展示展开，遇到递归别名时 SHALL 终止

### Requirement: 单词补全只在语义候选为空时回退

服务 SHALL 先完成语义补全。仅在没有候选且存在非空标识符前缀时，才允许在普通代码中提供匹配的单词。`completion.showWord` 的 `Fallback` 与兼容值 `Enable` 都遵守此规则。`Disable` 关闭单词补全。

#### Scenario: 当前文件与工作区单词
- **WHEN** 补全位置没有语义候选且允许单词补全
- **THEN** 服务 SHALL 从当前文档取词，`completion.workspaceWord` 为真时还可包含同一作用域下其他文档的单词
- **AND** 候选 SHALL 去重，排除与输入前缀完全相同的词，文件修改或移除后 SHALL 撤回失效的单词

### Requirement: 悬浮按名称排列具名字段

悬浮展示记录、嵌套记录和类的成员时 SHALL 按成员名排序。展示顺序 SHALL NOT 改变类型中保存的字段顺序、元组位置或读写优先级。

#### Scenario: 字段来源不同
- **WHEN** 类的字段分别来自继承、声明和后续写入
- **THEN** 悬浮 SHALL 在合并可见成员后统一按名称排列，同名成员仍使用语义查询确定的类型

#### Scenario: 记录包含嵌套记录
- **WHEN** 记录及其子记录中的字段均按逆序声明
- **THEN** 悬浮 SHALL 在每一层分别按名称排列，保留各字段的可选标记

### Requirement: 悬浮字段预览数量与逐级展开

悬浮 SHALL 按请求文档的 `Lua.hover.previewFields` 控制首屏字段数，默认显示最多 20 个。预览 SHALL 在合并、去重和排序后截取字段，并在截断时显示剩余数量。字段预览上限 SHALL NOT 限制类型本身或成员补全。

#### Scenario: 默认预览和逐级展开
- **GIVEN** 一张表有 27 个可见字段，未显式配置预览数量
- **WHEN** 客户端首次请求悬浮
- **THEN** 悬浮 SHALL 展示排序后的前 20 个字段，并提示还有 7 个字段
- **AND** 支持逐级展开的客户端请求更多详情时，悬浮 SHALL 保持已有字段的顺序并追加后续字段。收起到初始级别时 SHALL 恢复首屏预览

#### Scenario: 只有下一档有新增内容时才允许展开
- **GIVEN** 首屏上限为 20，悬浮只有一组可预览字段
- **WHEN** 合并、去重并过滤不可见字段后恰有 20 个字段
- **THEN** 悬浮 SHALL NOT 提示可以继续展开
- **WHEN** 第 21 个可见字段因数量上限被截断
- **THEN** 悬浮 SHALL 允许继续展开。全部可见内容展示完后 SHALL NOT 再提示可以展开
- **AND** 判断下一档是否有新增内容 SHALL NOT 要求预先求出最大层级

#### Scenario: 独立请求指定的悬浮层级
- **WHEN** 客户端在 `textDocument/hover` 请求中传入整数 `level`
- **THEN** 服务端 SHALL 按指定的绝对层级生成悬浮，无需之前的请求。省略 `level` 时 SHALL 使用第 1 级
- **AND** 在文档、配置和语义快照相同的情况下，直接请求某一级与逐级展开到该级 SHALL 得到相同的预览

#### Scenario: 关闭预览或取消数量上限
- **WHEN** `Lua.hover.previewFields` 为 `0`
- **THEN** 悬浮 SHALL 保留类型信息并省略字段预览
- **WHEN** `Lua.hover.previewFields` 为 `-1`
- **THEN** 悬浮 SHALL 不按字段数量截断预览

### Requirement: 悬浮按数量限制联合类型预览

悬浮 SHALL 按请求文档的 `Lua.hover.maxTypes` 限制联合类型首屏展示的非 `nil` 成员数量，默认值为 10，`-1` 表示不限制数量。旧配置名 `Lua.hover.enumsLimit` SHALL 按配置改名兼容规则生效。此限制 SHALL NOT 改变类型推断、补全或诊断。

#### Scenario: 截断时保留可空信息
- **GIVEN** 联合中有 12 个非空成员和 `nil`，使用默认上限
- **WHEN** 用户查看悬浮
- **THEN** 首屏 SHALL 显示 10 个非空成员并保留 `nil`，提示还有 2 个成员
- **AND** 用户 SHALL 能通过已有的逐级展开机制查看剩余成员。全部展示后，该联合 SHALL NOT 再触发展开提示

#### Scenario: 字符串字面量与空值分别计数
- **GIVEN** 联合同时包含字符串字面量 `"nil"` 和空值 `nil`
- **WHEN** 计算预览数量
- **THEN** 字符串字面量 SHALL 占用一个名额，空值 SHALL 始终展示且不占名额

### Requirement: 悬浮按需展示普通别名的底层类型

悬浮 SHALL 自动展开透明别名，在遇到普通别名时保留其名称。用户请求更多详情时，悬浮 SHALL 保留原有类型行并追加普通别名的展开结果。直接查看注解中的别名引用时 SHALL 展示展开结果，无需先手动展开。

#### Scenario: 透明别名无法展开
- **GIVEN** 已绑定的透明别名无法计算出类型，例如模块没有导出值、自定义别名没有给出结果或别名之间形成循环
- **WHEN** 用户查看变量、字段、调用签名或补全候选
- **THEN** 展示 SHALL 将无法展开的成员显示为 `any`，保留联合中的其他成员和已确定的 `nil` 或 `false`
- **AND** 展示回退 SHALL NOT 改写语义求值结果、类型定义跳转目标或尚未代入实参的泛型声明
- **AND** 模块补上返回值后，原调用处 SHALL 显示导出类型

#### Scenario: 透明别名指向普通别名
- **GIVEN** 普通别名 `UserId` 的底层类型为 `integer`，透明别名 `Resolved` 指向 `UserId`
- **WHEN** 用户查看标注为 `Resolved` 的变量
- **THEN** 初始悬浮 SHALL 显示 `UserId`
- **AND** 逐级展开时 SHALL 保留 `UserId` 并追加其底层类型 `integer`。收起后 SHALL 恢复初始展示

### Requirement: 文档注释中的 Lua 符号链接

语言服务 SHALL 支持文档注释中的 Markdown 符号链接 `[显示文本](lua://符号名)`。链接目标补全、悬浮文档中的链接和源文件中的定义跳转 SHALL 按注释所在作用域解析同一符号。

#### Scenario: 编写符号链接
- **WHEN** 用户在文档注释的 `lua://` 后输入符号名或类成员名的前缀
- **THEN** 补全 SHALL 提供匹配的可见符号，选中候选时 SHALL 保留链接的显示文本

#### Scenario: 从悬浮文档和注释跳到同一声明
- **GIVEN** 文档注释包含 `[登录](lua://Player.login)`，其中 `Player.login` 有唯一可见定义
- **WHEN** 用户查看附有该文档的符号的悬浮说明
- **THEN** 悬浮 SHALL 保留“登录”作为可点击文本，链接指向该成员定义
- **AND** 在注释原文的 `Player.login` 上请求定义 SHALL 定位到同一成员

### Requirement: 悬浮开关与字面量预览

服务端 SHALL 使用请求文档的 `Lua.hover.enable`、`Lua.hover.viewString`、`Lua.hover.viewStringMax` 和 `Lua.hover.viewNumber`，并在下一次请求时应用更新后的配置。

#### Scenario: 关闭悬浮后重新启用
- **WHEN** 文档的 `Lua.hover.enable` 为 `false`
- **THEN** 该文档的悬浮请求 SHALL 返回空结果
- **WHEN** 在同一文档重新启用悬浮
- **THEN** 后续请求 SHALL 恢复展示

#### Scenario: 字符串预览在字符边界截断
- **WHEN** 短字符串包含转义序列且允许预览
- **THEN** 悬浮 SHALL 展示解码内容，按 UTF-8 字节数截断，保留完整字符并转义非法字节
- **AND** 关闭预览时 SHALL 仍显示原有的长度信息

#### Scenario: 数字预览
- **WHEN** 悬浮在十六进制或科学计数法的数字上
- **THEN** 启用数字预览时 SHALL 显示对应的十进制值，关闭时 SHALL 省略该预览

### Requirement: 悬浮详情级别与旧设置

服务端 SHALL 只对提供 `level` 的客户端附加 `maxLevel`。多个可展开部分的下一档只要能显示新内容，响应 SHALL 允许继续展开。`Lua.hover.expandAlias` 仅保留读取兼容。

#### Scenario: 别名展开后仍有内容可展开
- **GIVEN** 普通别名的记录字段数超过首屏上限
- **WHEN** 用户从变量的初始悬浮展开一次
- **THEN** 悬浮 SHALL 增加别名底层记录的首屏，下一档 SHALL 继续展开其余字段
- **AND** `hover.expandAlias` 缺省、为真或为假时，结果 SHALL 相同

#### Scenario: 参数和返回值携带联合
- **WHEN** 函数的形参或返回值含超过 `hover.maxTypes` 个非空成员的联合
- **THEN** 悬浮 SHALL 显示各自的剩余数量，展开后 SHALL 保留可空信息
- **AND** 补全详情和参数提示 SHALL 保留完整签名
