# GitHub 上的 30 个开放 PR（2026-12-31）

[服务端 PR 列表](https://github.com/LuaLS/lua-language-server/pulls)的分诊快照。唯一面向 `main` 的是 [#3523](https://github.com/LuaLS/lua-language-server/pull/3523)，其余 29 个都面向 `master`。以下建议供维护者决策，尚未回复、关闭或合并任何 PR。若在 V4 独立实现，保留原作者、PR 链接和用例来源。V3 是否回补另行决定。

| 结论 | 数量 | 建议 |
| --- | ---: | --- |
| 有具体修复点 | 10 | 优先处理构建、工作区漏扫和异步漏报。仅 [#3523](https://github.com/LuaLS/lua-language-server/pull/3523) 具备直接按当前分支评估的条件。 |
| V4 已覆盖核心需求 | 9 | 先核对验收边界，向作者提供版本、验证方式或等价写法。 |
| 需要设计取舍或暂缓 | 11 | 区分缺少的功能、已经暂缓的功能和工具链选择。 |

## 审查范围

- 核对 30 份说明、改动文件和关联问题，按 PR 累加 219 个文件差异，含重复路径、测试、锁文件和翻译。重点检查行为、可迁移范围和反例。未执行贡献者分支代码，未逐行审计所有第三方依赖或生成物。
- 比较发布标签 [4.0.9-preview](https://github.com/LuaLS/lua-language-server/tree/4.0.9-preview)（`4651d9da5`）与本地 `03e65d816` 的服务端源码。两者使用同一个 Windows 宿主，宿主构建源码及子模块指针在两端相同。没有验证各平台成品包。
- 每版依次通过 stdio 载入 20 组工作区样例，获取工作区诊断、93 次悬浮、9 次补全和 6 次跳转。另测虚拟 URI 和自动导入命令。两版诊断一致，108 次查询中只有 [#3436](https://github.com/LuaLS/lua-language-server/pull/3436) 的三组字面量初值对照有变化，共 6 处悬浮。诊断按需显式启用，未把默认关闭当成通过。
- 5 个草稿、9 个有合并冲突。GitHub 最近一次提交的检查汇总为 10 个成功、12 个失败、8 个没有结果。其中 8 个失败汇总仅见取消和成功的检查，另 4 个实际失败涉及 [#3502](https://github.com/LuaLS/lua-language-server/pull/3502)、[#3499](https://github.com/LuaLS/lua-language-server/pull/3499) 的 Linux 构建、[#3487](https://github.com/LuaLS/lua-language-server/pull/3487) 的更新记录和 [#3450](https://github.com/LuaLS/lua-language-server/pull/3450) 的 Code Review。表中冲突均相对原目标分支。
- 使用仓库宿主分别通过 `parser.snapshot`、`vm.generic-class-call`、`vm.generic-class-argument`、`vm.operator`、`vm.iterator-union`、`project.ignore`、`feature.meta-exports` 和 `feature.diagnostic.forwarded-async`。下文的新增复现只在临时工作区验证，未加入正式回归。

## 有具体修复点的 10 个 PR

按建议处理顺序排列。前 3 个分别影响安装、项目内容是否可见和异步调用的正确性。

| PR 与作者 | 内容 | V4 核对结果 | 建议 |
| --- | --- | --- | --- |
| [#3523](https://github.com/LuaLS/lua-language-server/pull/3523) DrKJeff16 `e5fbee76` | GCC 16 编译失败 | 比对 `3rd/EmmyLuaCodeStyle` 的 `777089b6` 与 `de28a269`，实际仅 `SymSpell.h` 一处头文件变更。增加的 `cstdint` 对应 [#3525](https://github.com/LuaLS/lua-language-server/issues/3525) 缺少的 `uint32_t`。六项编译检查通过，本机未用 GCC 16 复编。 | 优先确认 GCC 16 环境，按原 PR 处理。与更换格式化器的 [#3448](https://github.com/LuaLS/lua-language-server/pull/3448) 分开。 |
| [#3513](https://github.com/LuaLS/lua-language-server/pull/3513) Mohamed-El-Mouhib `df1b6951` | 忽略规则漏扫子目录 | 复现 [#3503](https://github.com/LuaLS/lua-language-server/issues/3503)。无规则时三个文件都在，使用下文规则后仅剩根文件。单独测试字面逗号和花括号时也发现误匹配。 | 在 V4 [目录扫描](../../script/tools/glob.lua)中修复目录类型查询、例外规则和字面字符，补初始扫描及后续文件变更用例。 |
| [#3476](https://github.com/LuaLS/lua-language-server/pull/3476) ybai08 `97607d5e` | 函数类型别名丢失异步标记 | 复现 [#3469](https://github.com/LuaLS/lua-language-server/issues/3469) 的具名局部函数变体。直接声明异步函数类型、带别名的变量和记录字段都能报告 `await-in-sync`。具名局部函数套上别名则丢失异步标记，普通别名也能复现。 | 查具名函数应用类型注解的入口，核对悬浮和同步调用诊断。避免只改泛型实例化。 |
| [#3450](https://github.com/LuaLS/lua-language-server/pull/3450) tomlau10 `4ddf7716` · 冲突 | 匿名函数跳转重复 | 复现 [#2451](https://github.com/LuaLS/lua-language-server/issues/2451)。全局表字段、局部表字段、局部变量三个同文件调用都同时返回名字和右侧函数体两个目标。 | 把[跨文件重写去重规则](../../openspec/specs/ast-snapshot/spec.md#scenario-共享全局表函数的跨文件重写)扩展到同一赋值。保留不同写入位置。 |
| [#3475](https://github.com/LuaLS/lua-language-server/pull/3475) ybai08 `bb4027ab` | 软关键字后的注释 | [#3474](https://github.com/LuaLS/lua-language-server/issues/3474) 的循环语句后接行注释或块注释均通过。同名变量直接赋值也通过，但变量和等号间插入单行或跨行块注释时产生错误的循环外语句及语法诊断。 | 检查 [isContinue](../../script/parser/init.lua) 对注释后记号的判断，保留换行边界、调用和变量用法。 |
| [#3521](https://github.com/LuaLS/lua-language-server/pull/3521) Boulea7 `1968e31b` | 未使用函数的名称排除 | 复现 [#3515](https://github.com/LuaLS/lua-language-server/issues/3515)。开启 `unused-function` 并配置 `test_*` 后，普通局部变量免报，同名局部函数仍报。配置前后无变化。 | 让[局部函数检查](../../script/feature/diagnostic/providers/unused-function.lua)复用[变量检查](../../script/feature/diagnostic/providers/unused-local.lua)的名称匹配。V4 已记录直接引用，无需移植 V3 的整张调用图。 |
| [#3436](https://github.com/LuaLS/lua-language-server/pull/3436) RomanSpector `0aa71250` · 冲突 | 循环后的字符串类型丢失 | [#2236](https://github.com/LuaLS/lua-language-server/issues/2236) 的除法和 [#2494](https://github.com/LuaLS/lua-language-server/issues/2494) 的嵌套累加已有数值类型。[#2374](https://github.com/LuaLS/lua-language-server/issues/2374) 仍能用函数返回的字符串作为初值复现。原 PR 的几组整数变量改写为字符串还触发现行赋值诊断。 | 围绕合法的同类型循环赋值补回归，分别验证循环内外和查询顺序。保留明确的赋值错误。 |
| [#3430](https://github.com/LuaLS/lua-language-server/pull/3430) lamia-zamia `cdd1b98a` · 冲突 | 重载实参错误位置 | 第一个实参已确定时，补全只给该类型的两个字段名。传入另一分支的字段名会报错，但错误指向第一个实参。联合接收者能补全两组字段，调用检查仍会拒绝。 | 优先让确定前缀参与报错位置选择。联合实参的安全规则单独讨论，避免放宽所有重载。 |
| [#3487](https://github.com/LuaLS/lua-language-server/pull/3487) jonathandw743 `0ecf020a` | LuaJIT FFI 全局变量误标为函数 | [内置声明](../../meta/template/ffi.lua)将所有 C 库字符串键标成函数。LuaJIT 下取变量名与函数名均显示 `function`。只检查了声明，无需加载真实 C 库。 | 评估把未声明符号回退为 `any`，保留已有明确符号声明。代价是未知函数也失去函数提示。 |
| [#3494](https://github.com/LuaLS/lua-language-server/pull/3494) Companion `99877cc0` | 仍有无效的标准库示例 | [#3480](https://github.com/LuaLS/lua-language-server/issues/3480)、[#3481](https://github.com/LuaLS/lua-language-server/issues/3481)、[#3482](https://github.com/LuaLS/lua-language-server/issues/3482)、[#3484](https://github.com/LuaLS/lua-language-server/issues/3484) 涉及的 V3 枚举、旧配置文案和拼写大多已改写或移除。[#3483](https://github.com/LuaLS/lua-language-server/issues/3483) 中 `table.clear` 示例末尾的句点仍在[英文](../../locale/en-us/meta.lua)和[中文](../../locale/zh-cn/meta.lua)两处。 | 只迁移仍存在的文案修正。该 PR 未处理 [#3483](https://github.com/LuaLS/lua-language-server/issues/3483) 中关于 `rawset` 和 `tonumber` 的措辞，不据此关闭整条 Issue。 |

## V4 已覆盖核心需求的 9 个 PR

| PR 与作者 | 内容 | V4 核对结果 | 建议 |
| --- | --- | --- | --- |
| [#3507](https://github.com/LuaLS/lua-language-server/pull/3507) NathanSnail `bdee1f0f` | 可调用类作迭代器 | 普通类、泛型类和可空类型实参的循环首值均为 `string`。单返回迭代器的第二个变量为 `nil`，没有调用能力的类为 `any`。 | 核心推断已具备。说明 V4 对缺位和未知类型的表示差异。 |
| [#3506](https://github.com/LuaLS/lua-language-server/pull/3506) NathanSnail `8348b7b3` | 泛型表构造式字段补全 | 给 `Range<number>` 的构造式输入前缀 m，仅出现 `max`、`min` 两个属性。 | 可提供 V4 复测结果。编辑未完成时的临时语法或赋值提示另计。 |
| [#3502](https://github.com/LuaLS/lua-language-server/pull/3502) net-sky `c8ecbba9` · 冲突 | 长虚拟 URI 卡顿 | [#3501](https://github.com/LuaLS/lua-language-server/issues/3501) 的虚拟文档模式，十万字符的两次打开至悬浮返回，预览源码 79 / 81 ms，本地 74 / 91 ms。四次都能取得常量 42。[URI 归一化](../../script/tools/uri.lua)会原样返回非文件 URI。 | V4 未复现旧卡顿。数据仅为本机小样本，不承诺延迟上限，也不引入旧补丁的 4096 字符截断条件。 |
| [#3499](https://github.com/LuaLS/lua-language-server/pull/3499) Rathoz `605f357e` | 命令行重复诊断 | 旧的 `check_worker.lua` 已退出当前路径。[check](../../script/cli/check.lua) 遍历到 [Scan:visit](../../script/feature/diagnostic/scan.lua) 后收集一次，结束时交付暂存结果。本地新旧 CLI 参数均对两个错误文件各报一条。 | 可说明原调用链已替换。输出端本身也有去重，故以收集入口的源码核对为主。 |
| [#3496](https://github.com/LuaLS/lua-language-server/pull/3496) svilenmarkov `475ab2d2` | 泛型类实例转发 | 工厂结果存入局部变量后再返回，调用方仍为 `Box<string>`，字段为 `string`，没有未知分支。 | 主场景已覆盖。 |
| [#3489](https://github.com/LuaLS/lua-language-server/pull/3489) NathanSnail `f44c0e82` | 泛型类上的泛型方法 | 分别使用字段函数声明和类方法声明，接收者的整数类型和另一解析器的字符串类型都进入结果元组，后续解析保留可空性。 | 与 [#3490](https://github.com/LuaLS/lua-language-server/pull/3490) 一起反馈，保留两位类型参数来自不同位置的样例。 |
| [#3490](https://github.com/LuaLS/lua-language-server/pull/3490) NathanSnail `03032041` | 泛型运算符 | 依赖 [#3489](https://github.com/LuaLS/lua-language-server/pull/3489)。基本加法、链式组合、普通类乘法、可空和联合返回、可空操作数、联合操作数两种次序、可空泛型结果都得到对应类型。字符串常量保留字面量。 | 主要场景已经覆盖，现有 V4 无需移植旧编译器。 |
| [#3488](https://github.com/LuaLS/lua-language-server/pull/3488) danbopes `0ddf9e12` | 同一属性读写类型不同 | [#1298](https://github.com/LuaLS/lua-language-server/issues/1298)、[#2874](https://github.com/LuaLS/lua-language-server/issues/2874) 的需求可用 V4 的 [get / set](../../openspec/specs/class-fields/spec.md#requirement-类字段可分别声明读取类型和写入类型)。交换声明顺序均仅补全一次，接受字符串，拒绝布尔值，读回仍是类。 | 给出迁移示例。原 PR 的 `read / write` 拼法以及单边声明的双向回退与 V4 有区别。[#1901](https://github.com/LuaLS/lua-language-server/issues/1901) 的只读、只写需求独立核对。 |
| [#3323](https://github.com/LuaLS/lua-language-server/pull/3323) sevenc-nanashi `3a4e05a2` · 草稿 | 项目内相对库路径 | [#2905](https://github.com/LuaLS/lua-language-server/issues/2905) 使用相对路径 `./lib`。分别关闭和开启库诊断，项目文件始终报告未定义全局，库文件只在启用时报告。两次都能从项目读到库内的全局常量。 | 可反馈复测结果。与 [#3225](https://github.com/LuaLS/lua-language-server/pull/3225) 的按库排除子目录是不同问题。 |

## 需要设计取舍或暂缓的 11 个 PR

| PR 与作者 | 内容 | V4 核对结果 | 建议 |
| --- | --- | --- | --- |
| [#3225](https://github.com/LuaLS/lua-language-server/pull/3225) tomlau10 `6a5b5596` | 按库忽略目录 | 实测库内、库外两种布局。`ignoreDir` 指向单个库下的测试目录时，该目录仍出现诊断，另一个库与项目的同名目录也在。对应[讨论 3213](https://github.com/LuaLS/lua-language-server/discussions/3213)。 | 建议优先讨论。定义绝对路径、相对配置来源及同名目录隔离，和 [#3513](https://github.com/LuaLS/lua-language-server/pull/3513) 共享扫描测试，避免改变全局 glob 含义。 |
| [#3303](https://github.com/LuaLS/lua-language-server/pull/3303) NathanSnail `e82df044` · 草稿 · 冲突 | 未知运算诊断 | 数字或字符串被调用、布尔值相加，以及漏掉连接符导致字符串被调用的例子，V4 都没报对应错误。旧补丁根据表达式结果是否未知来决定诊断。 | 建议先检查能证明不可调用或不支持该运算的类型。保留未知、可调用类和运算符扩展。是否加入新诊断需确认。 |
| [#3192](https://github.com/LuaLS/lua-language-server/pull/3192) jakitliang `72741f6f` · 草稿 · 冲突 | 查询实际元表 | 显式设置元表与提供 `__metatable` 保护值的两个样例均只得到可空表。[标准库声明](../../meta/template/basic.lua)未保留返回元表的具体类型。 | V4 已独立实现[元表查询与运算](../../test/vm/metatable.lua)，覆盖原 PR 的公开元表和保护值用例。设置函数的返回类型保留元表，普通成员仍按原表和 `__index` 查询。 |
| [#3517](https://github.com/LuaLS/lua-language-server/pull/3517) haithium `bac7f302` | 参数及字段的行内默认值 | [#2349](https://github.com/LuaLS/lua-language-server/issues/2349)。V4 的整数参数后写默认值，省略调用实参仍报缺参，悬浮没有默认值，错误的字段默认值也未被校验。原 PR 横跨 44 个文件，涵盖可选性、类型检查、继承、重载和展示。 | 先定默认值是否允许省略、显式空值的含义和可接受的表达式。与已有的默认候选排序分开。 |
| [#3258](https://github.com/LuaLS/lua-language-server/pull/3258) tommaisey `bc8c58c4` · 冲突 | 枚举与别名候选的 Markdown 悬浮 | 测试带格式、链接和默认标记的候选。函数或形参上的悬浮能显示类型，未呈现 PR 预期的逐项 Markdown 说明。 | 建议先确认哪些悬浮入口展示候选、默认标记、长列表折叠及文字转义。 |
| [#3149](https://github.com/LuaLS/lua-language-server/pull/3149) jpeletier `e40a933f` | 用实参类型名进行泛型捕获 | 字符串实参可以捕获前后缀并跳到目标方法。传入类表或工厂结果时，V4 仍按字符串校验，结果为 `any` 且跳转无目标。 | 当前[反引号语义](../../openspec/specs/ast-snapshot/spec.md#scenario-反引号泛型形参从字符串读值绑定类型名)用于字符串。需区分类对象与实例、别名及多个可能类型，不能默默改掉现有参数契约。 |
| [#3302](https://github.com/LuaLS/lua-language-server/pull/3302) NathanSnail `87170053` · 草稿 | 导出字段的文档检查 | 开启 `cats-missing-local-export` 后，返回的模块表上三种未写说明的函数均有提示。未导出的局部表无提示。只写一行说明时未逐项追问参数和返回注解。原 PR 对未返回的表也有检查。 | 现有[导出检查](../../test/feature/meta-exports.lua)覆盖主要需求。是否把内部表也当成导出，以及是否强制完整签名，需要分别决定。 |
| [#3300](https://github.com/LuaLS/lua-language-server/pull/3300) NathanSnail `2c574f1d` · 草稿 · 冲突 | 局部函数的文档检查 | 普通内部函数没有完整注解时，现有文档规则没有全面报告。原 PR 提供独立且默认关闭的规则。 | 与 [#3302](https://github.com/LuaLS/lua-language-server/pull/3302) 及 `cats-incomplete-signature` 一起评估，避免同一处重复提示。 |
| [#3491](https://github.com/LuaLS/lua-language-server/pull/3491) svilenmarkov `e6e37923` | 自定义加载函数与导入位置 | 在配置了 `import` 和保留默认设置的两个项目中，分别执行 `lua.autoRequire`。两版都请求在文件开头写入固定的 `require`。该命令由[编辑逻辑](../../script/feature/edits.lua)处理，补全自动导入[已暂缓](v4-design.md#补全自动导入)。 | 命令和补全触发应分开处理。旧补丁按名称子串寻找插入点，恢复时还要考虑注释、同名变量和连续输入。 |
| [#3448](https://github.com/LuaLS/lua-language-server/pull/3448) CppCXY `0d29c44f` | 引进 Rust 并更换格式化器 | 同时引入 Cargo、原生动态库、构建矩阵变化和新格式化器。旧补丁只接了整文档格式化。当前 [V4 格式化](../../script/language-server/capability/language-features/formatting.lua)还使用范围、键入、默认配置和逐级 EditorConfig。 | 单独评估工具链与功能对齐，需验证扩展语法和全部目标平台。无需用它解决 [#3525](https://github.com/LuaLS/lua-language-server/issues/3525)。 |
| [#3067](https://github.com/LuaLS/lua-language-server/pull/3067) vivekweb2013 `0c256d72` · 冲突 | Linux ARM64 musl 包 | [#3066](https://github.com/LuaLS/lua-language-server/issues/3066) 仍有平台缺口。当前[构建矩阵](../../.github/workflows/build.yml)有 Linux ARM64，未单列 musl。旧补丁把宿主根目录挂到容器，改写运行器的 Node 目录。 | 不建议沿用该工作流。若支持，使用独立容器或原生环境构建，在目标环境运行并单独命名制品。 |

## 复测要点

### 子目录漏扫和字面文件名

在根目录使用下列 `.gitignore`，放入 `root.lua`、`sub/keep.lua`、`sub/deep/keep.lua` 和 `blocked/drop.lua`。预期前三个可见，两个版本都只加载根文件。去掉规则后同样的子目录能正常加载。

```gitignore
*
!*/
!*.lua
blocked/
```

另一个独立样例只写 `literal{a,b}.lua` 和 `literal,comma.lua`。字面同名文件仍被加载，`literala.lua` 和 `literalb.lua` 却被排除。检查 [glob 的目录类型查询](../../script/tools/glob.lua#L412)和 [Scope 提供的文件系统接口](../../script/scope/load.lua#L95)，前者拼接相对路径，后者接收 URI。扫描与后续 `check` 的祖先规则也应分别验证。

### 函数别名与异步检查

启用 `await-in-sync`。下面的同步调用在两版均漏报。将别名替换为直接的异步函数类型即可报告，移到变量声明上也能报告。

```lua
---@alias Task<T> async fun(): T
---@type Task<string>
local function run() return "ok" end

local function sync()
    run()
end
```

### 循环中的字符串拼接

两版在初始化处都得到 `string`，在循环内和循环后都退成 `any`。单独把初值改成已标注为字符串的形参，结果相同。仅把初值改成字符串字面量，本地两个读点都得到 `string~`，发布标签仍是 `any`。分别用常量和形参作循环上限，结果不变。各样例的诊断均未因猜测结果而变化。

```lua
---@param n number
---@param count integer
local function pad(n, count)
    local s = tostring(n)
    for _ = 1, count do s = "0" .. s end
    return s
end
```

### 属性读写的 V4 写法

```lua
---@class Force
---@class Entity
---@field (get) force Force
---@field (set) force Force|string
---@type Entity
local entity
entity.force = "player"
local current = entity.force -- Force
entity.force = false        -- 写入类型不匹配
```

### 重载的诊断位置

补全第二个参数时只出现生命值字段。传入法力值字段时，错误落在第一个实参。同样的声明换成联合接收者后，补全能提供两组字段，传入各组独有字段都会在接收者处报错。

```lua
---@class A.Component
---@class B.Component
---@overload fun(c: A.Component, field: "hp"|"max_hp")
---@overload fun(c: B.Component, field: "mana"|"cooldown")
local function setValue(...) end

---@type A.Component
local a
setValue(a, "mana")
```

## V4 实施复核

以上保留分诊时的结果。[十项修复点](#有具体修复点的-10-个-pr)在服务端仓库独立验收，作者和原始改动链接见表格。没有修改 GitHub 上的 PR 或 Issue。

- #3523 采用 DrKJeff16 提议的 EmmyLuaCodeStyle `de28a269`。本机用 MSVC 检查 SymSpell 的三个编译单元，未运行 GCC 16。
- #3513、#3475、#3521 分别以 `project.ignore`、`parser.snapshot`、`feature.diagnostic-vm` 验证目录例外、块注释及名称排除。
- #3476、#3430 以诊断和悬浮回归验证别名签名、重载定位和联合实参策略。`type.weakUnionCheck` 默认关闭，选项开启时只要求部分成员匹配。
- #3450 的三个直接赋值调用点各剩一个目标。先声明再赋值仍有两处。#3436 的确定字符串初值可在循环内外提供推测，双向查询结果一致。
- #3487 未声明的 FFI 符号回退到 `any`。#3494 只修复中英文 `table.clear` 示例的多余句点，未处理其他措辞。

### 后续处理 [#3225](https://github.com/LuaLS/lua-language-server/pull/3225)

按 tomlau10 提供的多库场景，在 V4 的[命名库条目](../../doc/configuration.md)中增加 `ignoreDir`，保留全局 `workspace.ignoreDir` 的匹配方式。用户需要在对应库的对象条目中填写规则。`project.ignore` 验证了扫描、新目录与打开文件的归属。LSP 回放中，项目、两个项目内库及两个外部库共保留预期的 13 个文件。两个外部库分别从自己的 `.luarc.json`、`.luarc.jsonc` 叠加目录规则。

### 后续处理 [#3303](https://github.com/LuaLS/lua-language-server/pull/3303)

按 NathanSnail 提供的案例补上调用目标和运算符两类诊断。遗漏连接符时，字符串实参会被解析成一次调用，标记被调用的字符串。运算使用 V4 的 `@operator` 声明及运行时规则。`test/feature/diagnostic/operations.lua` 覆盖两类位置、基础类型扩展、隐式转换、返回 `never` 的声明以及严格和宽松的联合检查。

### 后续处理 [#3517](https://github.com/LuaLS/lua-language-server/pull/3517)

按 haithium 在 [#2349](https://github.com/LuaLS/lua-language-server/issues/2349) 相关 PR 中给出的场景，V4 支持 [具名形参默认值](../../doc/types/function.md#可选参数)。省略与显式传入空值等价，函数体和回调需要处理空值。原样例里的两处缺参诊断消失，悬浮显示默认值 42。未补返回注解时仍报告缺少返回值文档。类字段、行内记录字段、默认值类型检查和继承不在本次范围内。

### 后续处理 [#3258](https://github.com/LuaLS/lua-language-server/pull/3258)

按 tommaisey 的场景恢复 V3 函数悬浮里的参数和返回值候选，保留没有逐项说明的字面量联合。V4 用 Markdown 展示说明、链接、默认补全与可组合标记，形参、变量、别名和枚举也可查看。长列表沿用 `hover.maxTypes` 和详情级别。`test/feature/hover/choices.lua` 覆盖跨文件、变参、重复值和声明更新，`test/lsp/hover.lua` 核对展开与收起。

### 后续处理 [#3149](https://github.com/LuaLS/lua-language-server/pull/3149)

保留反引号泛型的字符串形参语义。对 jpeletier 的 ECS 示例，已验证通过泛型父类关联组件和实例，或用透明计算别名按命名规则取得实例类型。两种方式均可在判空后跳转到字段。直接传入类表时丢失父类实参的问题由 VM 修复，`test/vm/generic-class-argument.lua` 和 `test/feature/generic-class-call.lua` 覆盖。另测到裸泛型附加父类约束时，传入类表与显式实例仍可能得到不同结果，和本次按泛型父类位置提取实参分开处理。

补充验证了带类约束的泛型。检查约束时读取原表绑定的类，计算别名可以使用具体子类名。Windows 发布包 `4.0.10-preview` 已能使用静态字段上的无约束计算别名示例。直接从类表提取泛型父类实参和保留受约束的子类名两项修复尚待发布。

### 后续处理 [#3302](https://github.com/LuaLS/lua-language-server/pull/3302) 和 [#3300](https://github.com/LuaLS/lua-language-server/pull/3300)

按 NathanSnail 的方法、赋值和局部函数用例增加两条可独立启用的[签名文档诊断](../../doc/configuration.md#检查函数文档)。保留原来只检查实际公开导出的规则，内部表方法和受限成员由内部检查负责。两条严格检查默认关闭，同时修复旧规则遗漏分支返回值的问题。

### 后续处理 [#3491](https://github.com/LuaLS/lua-language-server/pull/3491)

暂缓恢复自动导入，PR 保持开放。已[向作者询问](https://github.com/LuaLS/lua-language-server/pull/3491#issuecomment-8273376156)手动触发能否满足需求。`4.0.10-preview` 和本地回放均确认，模块名跳转及自定义加载函数的返回类型正常，但 `lua.autoRequire` 仍在文件开头插入固定的 `require` 调用。
