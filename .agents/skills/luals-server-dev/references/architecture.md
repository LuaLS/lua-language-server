# 架构总览

## 启动流程
- `main.lua` 负责设置 GC、加载 `luals` 与 `master`，然后根据参数进入 `test.lua` 或启动 language server。
- `script/luals.lua` 负责创建全局 `ls` 表，并挂载核心工具、async/event-loop、JSON 模块与 inspect 能力。
- `script/master.lua` 负责设置 master 线程名、初始化 runtime 状态、配置日志并定时输出状态信息。
- `script/language-server/language-server.lua` 负责创建 server、启动 transport、分发任务并维护生命周期状态。

## 主要分层
- `script/parser/`：lexer、parser、AST 构建。语法和 LuaCats 解析改动通常放这里。
- `script/node/`：语义类型节点系统与 runtime helper。新增 node 模块必须在 `script/node/init.lua` 注册。
- `script/vm/`：virtual file、coder pipeline、contribute 系统以及类型执行相关逻辑。
- `script/scope/`：workspace/document 的归属、reload 生命周期和 scope 级服务。
- `script/feature/`：面向用户的语言特性，如 completion、definition 等 LSP 功能。
- `script/language-server/`：LSP transport 接入、client capability 协商、请求分发。
- `script/config/`：项目和 workspace 配置。
- `script/file/`、`script/filesystem/`、`script/runtime/`、`script/tools/`：底层平台、运行时与工具基础设施。

## 数据流
1. 文件内容先由 scope/document 管理层追踪。
2. parser 将源码编译成 AST。
3. `VirtualFile` 用文档 AST 调 `Coder:makeFromAst`，或经 `Coder:makeFromFile` 交给 worker 解析并生成 middle code。worker 只返回代码和错误，不传 AST 或 Node 实例。
4. `Coder:run(vfile)` 在主线程以该 scope 的 runtime 执行 middle code，填充节点映射，登记赋值、引用与清理动作。feature 通过 VM/VirtualFile 查询语义节点，而不是解释生成代码。
5. Node 负责类型和取值运算；失效通过 `Node.RefModule` 传给 runtime。`withEval` 管理协程内求值上下文，外层锁退出时批量刷新，不能在锁内旁路清缓存。
6. feature 消费 VM/Node；LSP capability 适配请求、坐标与协议结果。

## 重要边界
- parser 改动应停留在 parser/AST 模块，不要把语法逻辑塞进 feature。
- 新的语义值类型应放在 `script/node/`，并通过公开的 Node 接口暴露能力。
- 当前实验分支已无 tracer/flow metadata，也无 `Variable.staticValue`。赋值记录和 `assignValue` 不是按读点计算的流值；`Node.Narrow` / `Node.Ternary` 仍能做普通类型运算，不等于跨语句收窄。
- 流式 `@cast`、分支可达性、尾调用 `noreturn` 等历史实现可查 facts 和版本历史；显式 `@noreturn` 仍可用。规划中的流图由 coder 提供绑定、读写和控制流信息，复用 Node 值运算；它尚不是可调用 API。
- LSP 协议路由属于 `script/language-server/`，具体功能行为属于 `script/feature/`。

## 类型语义约定

下文带旧 tracer、walker、`traceCallEqual` 或 `appendRef` 的链路是删除前的历史记录，用于复用语义约束和反例，不是当前实现入口。内联 `@as` 的解析与当次读取覆盖也要分别验证，不能由 AST 存在推定语义已接通。
- **数组默认无 nil 元素**：`T[]` 等价于 `{ [integer]: T }`——用整数下标取值得到 `T`（不是 `T | nil`），
  只有显式写成 `T?[]`（元素类型是 `T?`）才需要 nil 检查。`Node.Array:get` 返回 `head` 即是此约定，
  不要在数组下标路径上补 nil。
- **下标不是合法类型时按数组处理**：`T[...]` 里 `...` 解析不出类型（如 C# 生成工具写出的 `float[*,*]`）时，
  `parseCatIndex` 产出 `CatArray`（即 `{[integer]: T}`），错误照常上报，但**不得**产出 `index = nil`
  的 `CatIndex`（coder 会 `compile(nil)`，导致整个文件编译失败、静默不进索引）。
- **未知调用的多返回值每个位置都是 `any`**：`local a, b, c = f()` 里 `f` 是 `any`（或 `---@return table`
  模块上的未知字段）时，`matchedFuncs` 为空，`Node.FCall:select` 必须在任意位置都返回 `returns`（`any`），
  不能走 `Node:select` 基类（那里非 list 值只有位置 1 存在，其余给 `never`）。
  回归：`test/coder/multi-return.lua`；新 VM 对未知调用的读点按未完成处理，见 `test/vm/coder.lua`。
- **右值不够时，多余的变量是 `nil`**：`local a, b = 1` 里 `b` 为 `nil`（coder 侧给 `rt.NIL` 赋值，
  见 `script/vm/coder/state.lua` 的 `localdef`）。注意 `local x`（完全没有初始值）仍走旧路径（不赋任何值），
  读它会把后续赋值并入（`local x; X0 = x; x = 10; x = 5` → `5 | 10`），这是另一处待修语义。
  回归：`test/vm/coder.lua`；旧用例见 Git 提交 `3450753ff` 的 `test/coder/multi-return.lua`。
- **按返回值相等反推实参类型时，不得比实参自己的类型更宽**：`if get(uri, key) == 'x'` 这类比较会用
  被调函数的形参类型反推实参（`traceCallEqual` + `Node.Narrow:asCall`）。反推值只是「形参要求什么」，
  不能成为实参的读值：形参注解可选（`uri?`）时会把实参染成 `uri | nil`，实参已确定不是 nil 时同理
  （`if not args then return end` 之后）。`traceCallEqual` 里因此有两道约束——反推结果必须能 cast 到实参
  自己的类型（`getExpectValue`），且实参「确定不是 nil」时要按同名去掉反推结果里的 nil。
  回归：`test/coder/narrow-branch.lua`。注意 `Node.FCall` 的 `link`/`traceCallTruthy` 走同一套语义，
  改动需一起考虑（`type(x) == 'string'` 一族的收窄依赖这里的反推，`test/coder/flow.lua` 已钉住）。
- **跳转语句结尾的分支按「不落到 if 之后」处理**：`goto` / `break` / `continue` 结尾的 if 分支
  不会顺序执行 if 之后的代码，守卫后的收窄必须保留（`if not x then goto CONTINUE end` 之后的 `x` 是 `T`）。
  链路：parser 在块尾记 `block.exits`（`script/parser/ast/block.lua`）→ coder 给该分支打 `'exit'` 标记
  （`script/vm/coder/block.lua`，与 `'return'` 同族）→ tracer 的 `traceIfChild` 认 `'exit'` 为
  `terminated`，合并时只取该分支的 `otherSide`（`script/node/tracer.lua`）。
  回归：`test/coder/goto-narrow.lua`、`test/feature/diagnostic/param-type-mismatch.lua`（末尾两个用例）。
  已知残留：这类分支的 `otherSide` 反推在「两个变量比较」（`def == src`）和部分字段比较上会给出
  与变量自身声明不相容的值（`{ uri: uri }` / `never`），目标工程因此新增 5 处误报（`auto-require.lua:123`、
  `duplicate-set-field.lua:68/88/89`、`luadoc.lua:1973`），待做「收窄结果必须与变量自己的类型相容」的统一约束。
- **无界返回（`return ...` / `table.unpack(x)`）的 List 语义**：`Node.List` 用「一个值 + `max = false`」
  表示「任意位置都存在、读值不加 `| NIL`」，用「多个值 + `min`」表示「只有前 `min` 个保证有」
  （`script/node/list.lua` 的 `select`/`makeViews`）。因此 `FCall.returns` 拼装调用返回值时，
  **末位元素与已有最后一项相同时不要重复追加**，否则单值无界 list 变成两个值，第 2 位起就成了 `T | nil`
  （目标工程 `script/core/command/exportDocument.lua:13` 的 `any | nil` 误报即此）。
  回归：`test/node/fcall.lua`、`test/node/vararg.lua`；细节与反面实验见 `facts/returns.md`。
- **字段反推不得把基值算成 `never`**：`Node:narrowByField` 对类/实例基值按「字段类型能否 cast 到比较值」
  二选一，字段声明比比较值宽时（`type: string` 对 `type == 'getlocal'`）会返回 `(NEVER, self)`，
  基变量的读值随即变成 `never`（随后所有字段/实参检查都失去意义）。落地做法：
  `M:narrowByField` 前置一条守卫——**传入的 `value` 已是 `never` 时不做任何收窄**（返回 `(self, NEVER)`）。
  不加宽整体判据的原因：那会打破「全局变量的真值收窄」（`_ENV` 那一级被写成 `_G` 而非 `never`，
  `test/feature/hover/manually.lua` 会挂）。
  回归：`test/node/narrow.lua`；完整背景与被暴露出来的 6 处待分诊项见 `facts/narrowing.md` F3。
- **内联 cast `--[[@as T]]` 是「当次读取的类型覆盖」，不是变量收窄**：`f(x--[[@as T]])` 里读值变 `T`，
  但后续读同一个变量仍是原值。链路：parser `Ast:parseInlineCast` 把类型写在 `exp.catAs` 上（必须在
  `parseTerm` 链循环的 `skipSpace` **之前**判断，`skipSpace` 会吃掉注释）→ coder `T:appendRef` 紧跟 ref 发一条
  `{'cast', id, nil, typeKey, nil, alias}` → walker `W:traceCast` 带 alias 时只写回该读取点、**不写回收窄栈**。
  `---@cast x T` 语句式则相反：没有 alias，按变量收窄在 flow 里生效。
  细节与踩坑（`moveTo` 的偏移、测试要用 `[==[`、严格 `coder.map`）见 `facts/casts.md`。
  回归：`test/vm/evaluation.lua`、`test/parser/ast/exp.lua`、`test/feature/diagnostic/param-type-mismatch.lua`（末尾 4 例）；旧 coder 用例见 Git 提交 `84529a120`。

## 核心入口文件
- `main.lua`
- `script/luals.lua`
- `script/master.lua`
- `script/language-server/language-server.lua`
- `script/parser/compile.lua`
- `script/node/init.lua`
- `script/vm/init.lua`
- `test.lua`
