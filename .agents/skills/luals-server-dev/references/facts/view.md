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

- 断言：函数体的控制关键字不展示函数签名。可解析 Markdown 的客户端能在输入成员前缀后查看签名、文档和类字段。相同声明的重复签名折叠，参数类型不同的重载仍分别保留。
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
