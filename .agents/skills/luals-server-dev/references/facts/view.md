# 事实台账：视图渲染（`script/node/view.lua` / `Node.*:onView`）

格式：断言（可判定的一句话）/ 证据（测试或目标工程坐标）/ 代码 / 状态。
状态取值：成立 / 未满足(open) / 已废弃。

## 同一输入序列中的字段补全（2026-12-19）

- 断言：同一有效补全视图、接收者和触发符可以复用成员来源。旧名称必须是绑定图中的读点，不能是写入目标。词内位置变化时按最新文本确定前缀与整个词尾，数字键需要连同点号一起替换。
- 反例：复用语义快照仍会为每次输入枚举全部成员。直接复用候选则会保留旧范围和已消费的详情。把名称替换都当作读取会沿用被删除的赋值和函数声明。仅按当前文档版本复用会错过其他文件对类的修改。
- 证据：`test/lsp/completion.lua` 覆盖原词替换、表构造内的读取、UTF-16、数字键过滤、冒号调用、切换接收者、赋值与方法声明、延迟解析和其他文件变更。实测见[连续输入的成员列表](../../../../docs/v4-parallel-diagnostics-20261219.md#连续输入的成员列表)。
- 代码：`script/scope/completion-view.lua` 确认读点，`script/feature/completion.lua` 在视图内保存成员来源，`script/language-server/capability/language-features/completion-resolve.lua` 拒绝未经验证的替换。

## 枚举声明名与元组签名（2026-12-18）

- 断言：两种枚举的声明名悬浮显示 `(enum)`，类型仍按键或值取联合。固定元组形参显示各槽类型并占一个位置。唯一普通函数声明中的元组求值失败时，可用原文提示并标记 `-- unresolved`，不改变调用求值。
- 证据：`test/feature/hover.lua` 覆盖普通别名和没有表的枚举声明，`test/vm/type-value.lua` 核对两种联合。`test/feature/partial-signature.lua` 核对活动参数、嵌套元组、重赋值、多处定义和提示前后的求值结果。`test/lsp/stdio-completion.mjs` 核对名称范围和增量修改后标记的消失与恢复。
- 代码：`script/feature/hover.lua`、`script/feature/hover/providers.lua`、`script/feature/calls.lua`、`script/vm/signature.lua`。
- 状态：成立。

## Lua 字符串的非法 UTF-8 字节（2026-12-18）

- 断言：字符串变量悬浮、类字段和枚举候选中的非法字节以三位十进制 Lua 转义显示。正常中文和表情保持原文。原有的反斜杠和引号先按字面量规则转义，避免把新增的转义再次转义。字符串值和字段查找仍使用原始字节。
- 证据：`test/vm/evaluation.lua` 把两种引号下的显示结果重新解析，覆盖孤立续字节、截断序列、代理项、越界编码、紧随数字和已有反斜杠。`test/lsp/stdio-completion.mjs` 严格解码每条响应，核对变量和类字段悬浮、枚举候选、已有引号内的插入文本及字段过滤文本。修复前严格解码报 `ERR_ENCODING_INVALID_ENCODED_DATA`。
- 代码：`script/utility.lua`、`script/vm/value.lua`、`script/feature/hover/providers.lua`、`script/feature/completion.lua`、`script/feature/completion/string.lua`。
- 状态：成立。

## 源码节点的原文和字符串范围（2026-12-14）

- 断言：解码值中的字节区间可映射回字面量原文。转义产生多个字节时，选中其中一部分也覆盖整个原始转义。变量实参保留调用处的变量名及范围。
- 证据：`test/feature/source-node.lua` 覆盖十进制、十六进制、Unicode 转义、连续空白转义、长字符串、未闭合输入和越界。中文和 emoji 后的转义占位符在 UTF-8 和 UTF-16 下分别定位到第 17 和第 13 列（零基）。`test/feature/definition/init.lua` 验证变量读点和字符串值可以分别取得。
- 代码：`script/parser/lexer.lua` 复用单次转义解码，`script/feature/source-node.lua` 按需构造范围映射，`script/feature/helper.lua` 向 Custom Alias 回调提供源码节点。
- 状态：成立。

## VM hover 的普通表结构展开

- 断言：悬浮普通表值时按字段结构展示：空表 `{}`，单个字段单行 `{ a: true }`，多个字段多行且每行 `key: value,`；数字键排在字符串键之前并升序，标识符形态的字符串键不加方括号。嵌套表值仍显示 `table`，字符串沿用 `"..."` 引号。
- 证据：`test/feature/hover.lua` 的空表、三字段记录、单字段记录与数字键数组用例。
- 代码：`script/feature/hover.lua` 的 `viewTableStructure` 与 `viewType`。
- 状态：成立（2026-12-03）。

## V1 位置环被跳过时，字段在视图里显示成 `...`（诊断消息会藏住真正失败的那个字段）（未满足）

- 断言（未满足）：表类型的视图在渲染字段时，若某个 `field.location` 已被访问过
  （`checkSkip` 判环），该字段被整条跳过、只在末尾补一个 `...`。于是诊断消息里的实参类型
  看起来像「少了这些字段」，而真实的失败原因（某个字段的值类型）被 `...` 遮住，误导定位。
  应当：让 `...` 只表示「开放结构 / 未知键」，或者至少不让**已存在**的字段因判环而消失
- 证据：目标工程 `script/json-edit.lua:405` 的 `return-type-mismatch` 消息
  （消息里显示 `{ d: ..., v: any, ... }`，看似缺 `s`/`f`，但插桩 `Node.Table:onCanBeCast` 显示
  失败键是 **`f`**：`act` = `statusPos` 那串带 `nil` 的并集、`exp = integer`；
  合并本身没错，插桩 `Node.Table:addChilds` 打出的合并键集 `{d,s,v,f}` 是齐全的）
- 代码：`script/node/table.lua:727-746`（`checkSkip`：`field.location` 重复即 `skipped = true`）、
  `:811-813`（`skipped` → `kv[#kv+1] = '...'`）
- 试过：无（本轮只定位，未改视图——改它会牵动大量 view 断言，需单独一轮基线比对）
- 状态：未满足（open，2026-09-29 记；与 `narrowing.md` F26 同一轮发现）

## 交互查询的候选声明和部分返回值（2026-12-13）

- 断言：常规求值失败时，悬浮和签名帮助可以展示共享全局表静态路径上的唯一候选函数，标记为 `[candidate]`。多个来源冲突时放弃。显式 `any`、无返回值与未知返回槽分开展示。中间槽未知时保留其后的位置，尾部调用结果未知时保留前缀。
- 证据：`test/feature/partial-signature.lua` 对照查询前后的原签名、调用结果与诊断，并替换跨文件来源验证冲突和恢复。另见 `test/feature/hover.lua` 的 wrap。
- 代码：`script/vm/ast.lua` 的 getCandidateSignature 和 `script/vm/signature.lua` 的 signatureForDisplay。占位只进入展示副本。
- 状态：成立。

## 函数头范围与补全详情（2026-12-18）

- 断言：函数体的控制关键字不展示函数签名。可解析 Markdown 的客户端能在输入成员前缀后查看签名、文档和类字段。相同声明的重复签名折叠。当时参数类型不同的重载仍分别列出，后续按标签和插入内容合并，见下文。
- 证据：`test/feature/hover.lua`、`test/lsp/completion.lua`、`test/feature/completion-vm.lua`。在 DM44 的 Insiders 窗口输入成员前缀，确认候选右侧类型、函数中文说明、接受补全和随后的参数提示。CLI 对同一会话的控制关键字查询无悬浮结果。
- 代码：`script/feature/hover.lua`、`script/feature/documentation.lua`、`script/feature/completion/metadata.lua`、`script/language-server/capability/language-features/completion-resolve.lua`。
- 状态：定向测试和编辑器复查通过。

## 说明段落与类调用签名（2026-12-19）

- `test/feature/hover/class-call.lua` 区分工厂原型、实例、交集函数、调用操作符和继承重载。工厂实例不再展示返回实例的构造重载。真正可调用的实例仍有签名。相同标签和说明只显示一次。
- DM44 清理副本 stdio LSP 对照了 ApiManager2.lua 的 198、199 行和 bezier_trajectory.lua 的 252 行。LOCAL_PLAYER 的类型为 Player，预览不再列出私有的 LOCAL_PLAYER，原型仍有构造签名。Markdown 在说明文字与分隔线之间留空行，单行和多行说明都不会成为 Setext 标题。纯文本没有新增 Markdown 分隔线。

## 保存原型方法再包装（2026-12-19）

- 基线 `e50f2b141`。[类工厂](../../../../../test/vm/class-factory.lua)跨文件保存点调用的期望返回值为整数，修改前为 `any`。[字段跳转](../../../../../test/feature/definition/field.lua)在保存处原先指向本文件稍后才定义的函数。修改后保存点跳至原实现，覆盖后跳至新实现。
- 同一 VM 中替换原实现的返回注解，外层返回值从整数变为布尔值。无注解的包装参数保留自己的名称及 `any`。显式使用 `@type $old` 后恢复原参数名和字符串类型。固定字符串下标、连续覆盖、反向文件名顺序和延迟执行的读取均已覆盖。
- DM44 副本中 `game2/ts_lib/lualib_extend/particle.lua` 第 4 行的 `create`，CLI 跳转从本文件第 7 行改为 `y3/object/runtime_object/particle.lua` 第 70 行。原函数和保存的函数均有 `Particle.Param.Create` 参数，包装函数的参数仍为 `any`。三者都返回 `Particle`。技能第 111 行仍跳至包装函数，第 118 行的粒子字段从可空类型变为 `Particle`。

## 悬浮层级与补全预览（2026-12-21）

- [悬浮协议用例](../../../../../test/lsp/hover.lua)使用倒序表。在第 1 级，20 个字段的 `maxLevel` 为 1，21 个字段的 `maxLevel` 为 2。第 2 级显示全部 21 个，回到第 1 级时重新省略最后一个。未携带级别时正文与第 1 级一致。
- 联合中有 12 个非空成员和空值。默认显示 10 个非空成员，字符串 `"nil"` 占一个位置，空值另行保留。数组成员限制为 1 时，原先仍显示三个数字，调整后首屏保留第一个数字和空值，下一档显示全部。
- [重载补全](../../../../../test/feature/completion-vm.lua)中两条重载与实现的形参数量相同。初次实现只显示两行注解。通过绑定图关联回函数声明后，配置预览一行时另显示完整的单行函数。
- 在 VS Code Insiders 的 server 窗口，用 Operator 查询 `script/feature/calls.lua` 的 `semicolonHints` 形参。`LuaParser.Ast` 有 22 个字段，用户显式设置 `Lua.hover.previewFields` 为 10，实机显示前 10 个和 `...(+12)`。更新 V4 扩展清单并重载后，`lua.getConfig` 返回的联合预览上限由 5 变为 10。生成清单中的字段默认值为 20。

## 补全详情与单词回退（2026-12-21）

- 断言：全局索引中的名字不一定有可见的全局声明。DM44 的 `forceY3AbilityId` 是参数，`y3AbilityID` 是局部变量。修复前在 `global_main.lua` 输入 `y3` 会得到两个没有类型和详情的字段，以及显示为 `table` 的 `y3`。复测仅返回类型为 `Y3` 的 `y3`。没有语义候选时，`forceY3Abil` 能跨文件补出 `forceY3AbilityId`，种类为 `Text`。
- 证据：`test/lsp/completion.lua`、`test/feature/completion-vm.lua`、`test/feature/definition/init.lua`、`test/lsp/stdio-completion.mjs`。DM44 按原工程的点号模块名规则，在内存中打开 `global_main.lua`，依次请求补全、选中候选、查询 Hover。`y3` 的 76 个成员均有类型。`config` 为 `Config`，`const` 为 `y3.Const`。这两个字段、全局 `y3` 和赋值左侧 `debug` 的 Markdown 详情与同处悬浮逐字相同。把分隔符改成斜杠时，点号模块名无法解析，当时显示 `Lua.Module`，后续回退规则见下文。
- 性能：同一台 Windows x64 机器单次对照，启动约 4.5 秒后首次列出 76 个成员，改前 316 毫秒、改后 299 毫秒，均超过 100 毫秒。后续同类查询约 15 至 28 毫秒。首次跨文件单词查询从构建全量词表时的 258 毫秒降到按前缀收集时的 66 毫秒，再查约 13 毫秒。以上为单次观测，不作稳定加速比。
- 代码：`script/feature/completion.lua`、`script/feature/completion/metadata.lua`、`script/feature/hover/providers.lua`、`script/scope/word-index.lua`。
- 状态：定向测试与真实协议复测通过。冷启动期间首次列出所有成员的延迟仍需关注。

## 同一函数的重载补全去重（2026-12-21）

- 证据：在 DM44 客户端 `global_main.lua` 第 64 行第 1 列用 CLI 模拟输入 `y3.game:event`。合并前后共 229 项和 16 项，原有 16 种标签均保留。`event(event, callback)` 从 184 项降为 1 项。继续输入左括号和单引号后，仍得到 218 个事件名。
- 反例：单独的字段声明不会经过实现方法的调用片段生成路径。`test/lsp/completion.lua` 同时声明字面量重载和同名方法，验证普通候选、详情和参数位置。`test/feature/completion-vm.lua` 验证不同参数列表、插入片段、继承重载、点号和冒号两种调用。
- 状态：成立。

## 切换补全候选与模拟输入（2026-12-21）

- 证据：DM44 客户端在 `global_main.lua` 内存文档请求 `y3.`，保留同一批 76 项。修复前首项有详情，停顿 400 毫秒后切换到 `area`、`await` 或回到 `ability` 都丢失详情。修复后这几项和 `aes` 均返回对应类型和 Markdown。`test/lsp/completion.lua` 与 `test/lsp/stdio-completion.mjs` 覆盖手动发布和空闲发布。
- 反例：模拟查询仅复制其他文件的 AST 时，能列出 `y3` 的字段，但模块返回类型显示为 `any`。同步只读快照的版本状态后，`test/tools/session.mjs` 中的跨文件模块恢复类名和函数文档。
- 复测：在 Insiders 的 DM44 会话原文件第 64 行第 1 列临时输入 `y3.game.`，得到 357 项。`--item clear_table` 返回标签、完整签名和中文说明。`y3.config.` 得到 10 项，临时查询前后的文件哈希与原位置悬浮内容均相同。
- 状态：成立。

## 全局名首批补全详情（2026-12-21）

- 证据：DM44 客户端在 `global_main.lua` 内存文档输入 `y`，首批列表含 161 项，`y3` 的类型标签为 `Y3`。输入 `3` 后用原候选立即请求详情，修复前首次缺少类型和文档，删除重输后正常。停顿 400 毫秒再取原候选也能复现。
- 复测：`test/lsp/completion.lua` 控制快照发布位置，覆盖同一词内继续输入、转入成员访问、跨文件声明更新和撤回。`test/lsp/stdio-completion.mjs` 用悬浮触发快照发布，原候选的 Markdown 与悬浮逐字相同，关闭文件后原候选失效。
- 反例：首批标签存在不能证明选中时仍能取到详情。DM44 中在列表返回前后输入第二个字符，立即选中和停顿后选中均得到 `Y3` 及类字段。
- 状态：成立。

## 类字段预览中的透明别名（2026-12-21）

- 证据：在 DM44 客户端的 Insiders 会话中，对 `global_main.lua` 第 60 行第 5 列请求悬浮，`Y3` 的字段列表中 `ability`、`aes`、`area` 等仍显示 `Lua.Module` 及模块名。同一行第 9 列单独查询 `config` 已得到 `Config` 和类字段。
- 代码：`script/feature/hover/providers.lua` 的 `appendClass` 和 `script/feature/hover/preview.lua` 的 `compact`。上一轮验证了候选详情与悬浮正文一致，未逐项校验类预览内的字段类型。
- 复测：`test/lsp/hover.lua` 覆盖可见字段、普通别名、透明泛型和递归记录。DM44 客户端使用同一份 `global_main.lua` 内存文本，启动 4.5 秒后查 `y3`。首屏 20 项中模块别名由 19 项降到 2 项，展开后由 71 项降到 4 项。`ability`、`aes`、`config` 在悬浮与补全正文中分别为 `Ability`、`AES`、`Config`。`damage_instance`、`force`、`heal_instance`、`json` 单独悬浮时也没有解析出导出类型，仍保留模块名。
- 耗时：本机一次改前首屏 28 毫秒，改后两次为 99、105 毫秒。首次展开全部字段约 213、258 毫秒，回到首屏约 5 毫秒。只在截取后按可见字段展开。这些数值是协议请求抽样，不代表延迟上限。
- 状态：成立。

## 透明别名无法展开（2026-12-21）

- 证据：`test/vm/type-value.lua`、`test/feature/definition/init.lua`、`test/lsp/hover.lua`。禁用自定义求值、未返回类型或别名相互引用时，透明别名显示 `any`。类型跳转仍可找到原声明。模块补上返回值后，同一调用处由 `any` 恢复为 `ExportContract`。
- 反例：明确的 `nil` 和 `false`、普通别名、可展开记录的递归边界以及未实例化签名中的 `Lua.Module<T>` 均保留原有显示。语义展开失败时仍返回未完成。
- 复测：DM44 客户端同一份 `global_main.lua` 内存文本中，`y3` 首屏和展开后的 `Lua.Module` 数量分别由 2 和 4 降到 0。`damage_instance`、`force`、`heal_instance`、`json` 的字段预览、单独悬浮、补全标签和详情都显示 `any`。`ability`、`aes` 和 `config` 仍分别显示 `Ability`、`AES` 和 `Config`。
- 状态：成立。

## 函数补全与签名帮助（2026-12-21）

- 断言：函数补全的列表类型和详情标题不包含返回值，正文保留悬浮中的完整签名。签名帮助高亮完整形参，保留参数说明。
- 证据：在 DM44 客户端工作区通过 stdio 查询 `GameAPI.api_get_collider_collision_category`，改前列表为 `→ integer`，改后为 `function`，详情标题止于右括号，正文和悬浮内容一致，均保留整数返回值。
- 证据：`y3/object/editable_object/unit.lua` 第 335 行的 `create_unit` 在调用第三个参数时，原标签为 `point`。支持偏移的客户端收到 `[66, 78)`，对应 `point: Point`，活动参数仍为 2，参数说明为“点”。
- 代码：`script/feature/completion/metadata.lua`、`script/vm/signature.lua`、`script/feature/calls.lua`、`script/language-server/capability/language-features/calls.lua`。
- 状态：成立。

## 字面量重载的签名帮助（2026-12-21）

- 证据：在 DM44 客户端工作区以 stdio 查询 `y3.game:event`。改前 218 个重载只有 11 种签名文本，改后有 218 种。“物品-获得”“游戏-初始化”“游戏-结束”分别选中各自的声明，光标移到第二个实参时高亮 `callback: function`。
- 反例：`test/feature/partial-signature.lua` 中宽签名仍显示 `string` 和 `boolean`，字面量签名保留 `false` 和 `0`。`test/lsp/completion.lua` 中同名方法仍只补全一项。
- 代码：`script/feature/calls.lua`、`test/lsp/stdio-restoration.mjs`。
- 状态：成立。
