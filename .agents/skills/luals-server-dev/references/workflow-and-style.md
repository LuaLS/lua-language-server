# 工作流与风格

## 验证命令
从 server 根目录运行。

```powershell
bin\lua-language-server.exe --test
bin\lua-language-server.exe --test parser
bin\lua-language-server.exe --test vm
bin\lua-language-server.exe --test vm.coder
bin\lua-language-server.exe --test feature.completion-vm
bin\lua-language-server.exe --test feature.completion-postfix
```

## 测试工作流
- 协议层用例放在 `test/lsp/`，用 `test.lsp.harness.invoke` 直接调用已注册的 handler。测试文档可沿用 `test.catch(text, '?')` 的 `<?…?>` 光标标记；断言 LSP 返回体及坐标。不启动语言服务器、客户端或消息传输，也不覆盖初始化和路由状态。悬浮用例可用 `--test lsp.hover` 单独运行。
- 先跑最小相关 suite，只有需要时再扩大验证范围。
- AST、基础语义和流分析分开验收。同一份 Lua 源码可以复用，但 AST 套件只断言语法结构和位置，基础语义套件只断言绑定和不依赖流事实的类型，流分析套件单独断言各读取点在不同路径上的类型。要验证流分析前的类型，直接测基础语义入口，不用已经应用流事实的求值入口，也不为测试新增生产开关。只有验证跨层交互时才写集成测试。
- **测试按依赖顺序接入和注册**：从 AST 到类型系统与基础求值，再到流分析与收窄；从 feature 测试起不强制这个顺序。既有旧回归已完成对账；新增回归按现行模块的职责归属，不为对照历史行为恢复旧内部接口。
- 测试尽可能简洁，每条用例只验证目标行为。测试功能时直接调用对应接口（如 `ls.feature.hover`），能同步准备数据就不用 worker、协程或 LSP 请求。多线程和 LSP 协议各自独立测试，只有明确要验证跨层交互时才组合。
- 优先沿用相邻用例风格，用小型 helper 封装重复准备和底层断言，让输入源码与预期并列。多行 Lua 源码用长字符串，只有验证换行字节时才显式构造 CRLF。必要时可用简短中文注释示意抽象内存结构。
- 参考 [VM 迁移回归](../../../../test/vm/coder.lua)：按行为分组，多语句样例每行一条语句，不压成分号串。简单用例让源码和预期直接出现在同一调用里；需要额外准备的用 `do` 隔离，按准备、执行、断言的顺序写。共用状态只留给本来就要验证更新、缓存等时序的用例。
- 让断言直接写出要区分的结果（如求值得到 `nil` 和未完成求值），避免用一个组合 `assert` 混在一起。确需检查内部结构时，用有语义的名字逐步定位，不嵌套多层索引；整理涉及源码位置的用例时，保留原来的光标或节点边界。
- **诊断测试采用显式白名单**：每个关注的诊断码都要明确断言是否出现；应出现的码还要绑定到预期源码位置，应排除的码要明确列出。未指定的诊断码一律忽略，不把“没有其他诊断”作为默认要求。
- 能本地验证就不发真实网络请求。新增回归用例时，在不覆盖用户更改的前提下，确认它在未修复状态确实失败。
- 常驻测试只保留简化、抽象的用例。真实项目片段先缩成能独立触发同一语义的最小例子，再加入套件；去掉业务名称、无关分支和依赖。多个独立语义拆开验证，不直接搬入项目代码。
- parser 改动优先在 `test/parser/` 增加测试。
- 语义值、求值和流收窄回归根据归属放到 `test/vm/`。
- 面向 LSP 行为的改动，优先在 `test/feature/` 补测试。
- 活动 completion 测试使用 `test/feature/init.lua` 的 `TEST_FRAME`。测试过滤器必须实际匹配已注册的套件，仅加载父入口不算命中。
- **feature 测试夹具默认不加载标准库**：用例需要 `string`/`table`/`math`/`ipairs`/`select` 等声明时，优先用 `--!include <name>` 导入 `test/include.lua` 中的夹具，或在用例内声明。测试用例尽量用抽象、通用代码，避免依赖具体标准库实现。

## 调试工作流
- 测试失败先看断言和堆栈。若用例记录了 `LAST_CODE`，测试入口会将最后处理的源码写入 `tmp/LAST_CODE`；它不是旧 Coder 的中间代码。
- 临时日志和诊断产物统一留在 `tmp/`。
- 临时调试脚本/文件必须放在 `tmp/` 下，测试完毕后清理；不要散落在 `test/` 或 `script/` 目录。
- **新增文件可以，但尽量不要删除文件**（`del`/`rm` 会被拦截，需用户手动确认）；尽量复用已有文件或就地修改。
- 如果使用 debugger，启动新会话前先停掉旧会话，用完后及时断开。

## MCP 会话失联

- 2026-12-12 用户反馈：当前版本 VS Code 有旧会话中 MCP 随机失效的问题，新建会话后才能正常使用。
- 若此前能调用的 MCP 突然失联，立即停止当前任务，不反复重试、不自行改配置或换工具绕过；提醒用户新建并切换会话。
- 停下时用仍可用的本地文件工具，在当前会话目录生成交接文件并提供链接。交接包含：目标工作区、用户目标与已确认范围、已完成改动及提交、未提交改动（区分用户已有改动）、验证结果与未验证项、失联工具及报错、下一步操作。不要写入凭据等敏感信息。
- 交接完成后等待用户切换；若本地文件工具也不可用，明确说明无法落盘，并在回复中提供交接内容，不声称已生成文件。

## Windows 本机 Tracy 性能采集

默认关闭。需要当前 Windows x64 服务构建产生的 `build/bin/lua-language-server.lib` 和项目自带的 Lua 5.5 头文件。从 server 根目录执行以下命令。

```powershell
pwsh -NoProfile -File make/build-tracy.ps1
node test/lsp/stdio-completion.mjs --tracy
```

脚本使用 MSVC，将 [Tracy v0.15.0](https://github.com/wolfpld/tracy/releases/tag/v0.15.0) 的固定版本取到 `tmp/tracy-src`，编译 `make/luatracy.cpp` 和上游客户端，生成 `bin/luatracy.dll`。源码副本和 DLL 不提交。重新编译前退出启用追踪的服务。

给需要观察的一个服务添加 `--tracy` 启动参数。启动日志中应有 `Tracy enabled`，无法加载时记录警告并继续提供语言服务。仅监听本机，关闭广播和系统采样。使用相同版本的 Tracy Profiler 连接 127.0.0.1，也可以将官方 Windows 压缩包解压到 `tmp/tracy-win` 后运行命令行工具。

```powershell
tmp/tracy-win/tracy-capture.exe -a 127.0.0.1 -s 30 -o tmp/completion.tracy
tmp/tracy-win/tracy-csvexport.exe tmp/completion.tracy
```

采集按需开启，先连接再复现。区分 `snapshot.request` 和已有任务的 `snapshot.wait`。检查解析线程的 `parser.parse`、主线程的 `snapshot.publish`、`vm.bind`、`vm.flow`、`completion.fields`、`completion.candidates`、`completion.response` 和诊断 provider。同步区间可能嵌套，耗时不能直接相加。协议往返时间由客户端单独测量。

## VS Code 问题面板与 LuaLS 日志

1. 用 VS Code Operator MCP 的 `vscodeOperator_readProblems` 读取「问题」面板。`workspacePath` 填当前工作区绝对路径，`minSeverity` 传 `information`（含 error、warning、information，不含 hint）。修复前后都用同一工作区复查。若多个 VS Code 窗口打开同一路径，`workspacePath` 无法区分窗口；不要混用结果。
2. 怀疑 LuaLS 缓存陈旧时，用 `vscodeOperator_executeCommand` 在同一个 `workspacePath` 执行 `lua.startServer`。命令成功只表示重启命令已执行；刚重启时面板暂时为 0，不代表全局诊断完成。
3. 从 VS Code「输出」→「Lua」找日志路径，或直接读取本机日志。没有验证过用 MCP 读取「Lua」输出通道的办法。以当前扩展实际启动的 LuaLS 为准：默认从 `log\service.log` 启动，有 `--logpath` 时用指定目录。v4 初始化后按首个工作区 URI 切换文件，可从启动日志的 Log path 查看路径。并行窗口要直接核对各自工作区日志中的初始化消息。明确指定 `--logfile` 时不自动切换。用启动时间、版本和初始化参数里的工作区 URI 确认是本轮日志，不读其他窗口的日志或测试用的 `test.log`。
4. **v3**：主日志初始化时的 `Log path:` 会指向工作区专用日志。找到本轮同一 URI 的 `Diagnostics scope [...], files count:[...]` 和随后的 `Diagnostics scope [...] finished, takes [...] sec.`，确认期间没有 `Cancel workspace diagnostics` 或 `Break workspace diagnostics`（取消也可能写 `finished`）。`Preload finish` 只表示预加载完成。**当前 v4**：`[Scope] Finished loading` 只表示加载和索引完成，诊断任务没有 v3 的 `finished` 日志；不能把两者当成同一个标记。冷启动的 push 模式可从本轮日志按 URI 去重统计 publishDiagnostics，包含空数组，和本轮工作区进度中的文件总数核对。任务被取消也会发送进度结束通知，不能单凭该通知或问题面板为零判断扫描完成。并行运行 test-project 时，若进度提前结束，检查标准库生成目录是否被其他进程改写，尤其是文档链接模式不同的情况。没有独立完成证据时，要说明未确认完成。
5. 确认诊断完成后再用 `vscodeOperator_readProblems` 复查。命令行 `project.snapshot` 是独立测量，不替代这一步。

## 批量扫描与内存护栏

命令行快照扫描（`--test project.snapshot --test-project=<path> --mem-limit=2`）在测试模式运行已接入的工作区诊断。
扫描复用工作区根的忽略规则和解析配置，用正式 builder 生成并加载标准库，再加载配置库并同步解析、发布项目快照；三类根使用同一 Scope VM，不启动 LSP 传输。标准库的文件数、字节数、语法错误和含生成的墙钟耗时单独列出，错误位置写入测试日志；生成和加载计入总加载耗时。诊断按需求值，按根类别分别统计数量，并输出诊断 CPU 和墙钟耗时、各阶段 GC 后堆内存。只有默认夹具额外做逐节点求值并断言跨文件返回值。与 v3 比较前必须统一文件集合、配置及诊断覆盖。

逐条分诊时，在 server 根目录运行（将 `<实际路径>` 换成待扫描项目的绝对路径）：

```powershell
bin\lua-language-server.exe --test project.snapshot "--test-project=<实际路径>" --mem-limit=2 --loglevel=verb
```

在 `log/test.log` 中查找「工作区诊断明细」，每个有诊断的文件记录 URI 和 `ls.inspect` 格式的完整诊断列表，其中 `start` / `finish` 是源码字节偏移。指定 `--logpath` 后改读该目录的 `test.log`。终端继续显示汇总；只为取明细不另启 LSP、不添加临时探针。

单个文件的单个诊断 provider 耗时超过 0.1 秒时，记录 `warn` 日志，包含耗时、provider 来源和文件 URI；不打印终端计时明细。2026-12-11 用户确认保留这类阈值日志，工作区诊断 30.761 秒暂可接受，先处理高性价比的诊断问题；最终性能目标见 [V4 任务清单](../../../docs/v4-tasks.md#早期验收与性能基线)。

当前 builder 的 `DISABLE()` 还是空操作。非 LuaJIT 配置也会生成 `ffi.lua` 和 `string.buffer.lua`，其中带 `*` 后缀的类型名各触发一处 LuaCats 语法错误；扫描会报告并计入标准库语法错误数。

旧引擎扫描器已退役，下文涉及旧引擎的测量为历史记录。
Lua 堆上限由 `ls.args.MEM_LIMIT`（默认 10GB）控制，护栏实现是 `script/tools/mem-guard.lua`：

- `mem-guard.enable(memLimitGB)`：已有钩子（如调试器）或已启用则直接返回 `false`，不抢占；
  否则装一个**指令级（字节码）钩子**，每 10 万条指令查一次 `collectgarbage('count')`，
  超限打印 `[MEMORY GUARD] (<state>) ... force exit` 并 `os.exit(1)`；`isEnabled()` 可查询是否已启用。
- **钩子只对设置它的线程生效**：协程不会自动继承（实测主线程计数钩子调用 602 次，同一钩子在协程内 0 次）。
  因此 `enable()` 同时包装 `coroutine.create` / `coroutine.wrap`，给每个新建协程显式
  `debug.sethook(co, hook, mask, count)`；回归用例见 `test/tools/memory-guard.lua`。
- **两个 Lua 状态都要装**：master 在 `test.lua` 里用 `ls.args.MEM_LIMIT` 调用；`bee.thread` 工作线程是
  独立状态（worker 里跑 coder 编译），由 `script/async/worker.lua` 在测试模式把 `memLimit` 传进 worker 选项，
  `script/async/worker-init.lua` 用同一个模块装钩子（每个 worker 各自启用一份）。
- 实测：600 行的 `CS.lua` 前缀在 `--mem-limit=0.5` 下会在 master 状态触发护栏，触发时进程 RSS ≈ 550MB
  （≈ 堆 + 50MB），因此用 `--mem-limit` 能有效阻止吃满机器。
- **测试入口的错误处理**：`test.lua` 的 bootstrap（装护栏、require 测试文件）整体包在 `xpcall` 里，
  保证后面的 `ls.await.sleep` / `ls.eventLoop.stop()` / `os.exit` 一定执行。
  历史坑：入口早期抛错（如调用了已删除的函数）会让 `eventLoop.stop()` 永不执行，进程挂住不退出，
  表现为「测试跑了几十分钟还没结束」。

- **批量扫描一律显式传 `--mem-limit=2`**：默认 10GB 远超机器承受范围，加载型爆炸会先吃光机器才触发。
- **不要并发跑多个扫描/测试进程**：上限叠加（2026-09-18 实测两个 meta 扫描并发 → 机器内存耗尽）；
  重试前先用 `Get-CimInstance Win32_Process -Filter "Name='lua-language-server.exe'"` 确认没有残留 `--test` 进程。
- 以下旧引擎扫描命令仅供历史资料对照，当前分支没有对应测试入口，不要执行：
- 需要观察峰值时用看门狗：启动扫描进程后轮询其 WorkingSet，超阈值自动 kill 并打印峰值。
  本仓库 `tmp/` 下留有这轮用的脚本（`scan-guard.ps1` / `variant-scan.ps1` / `prefix-sweep.ps1` / `cs-shrink.ps1`），
  但 `tmp/` 不入库，脚本被清掉时按下面对应做法重建。
- 加 `--test project.external` 可只加载不跑诊断，用来区分「加载/索引」与「诊断」两个阶段的消耗。
- 缩小/定位体积：按行数前缀扫描找跃变点（每次截前 N 行写成一个文件扫一遍，比较峰值），
  或对前缀做二分找最小复现。
- 判定「是否爆炸」不要用中文标记匹配（PowerShell 5.1 读无 BOM 的 `.ps1` 会把中文字面量读成乱码，
  导致恒真）；用 ASCII 标记（如看门狗输出的 `killed=True`）。
- 判断膨胀发生在哪个阶段：`log/test.log` 里的 `Index ... took` / `Run coder ... took` 区分
  coder 编译与执行；`--test project.external` 只加载不跑诊断。**parser 侧的重复劳动看 `#ast.comments`**
  （注释节点数应与注释行数同阶；`skipComment` 已按起始位置去重，见 `script/parser/ast/ast.lua`）。

看门狗核心（PowerShell，`$Project` 为待扫目录）：

```powershell
$p = Start-Process -FilePath 'bin\lua-language-server.exe' -PassThru -NoNewWindow `
     -ArgumentList @('--test', 'project.snapshot', "--test-project=$Project", '--mem-limit=2')
$peak = 0
while (-not $p.HasExited) {
    $ws = (Get-Process -Id $p.Id).WorkingSet64 / 1MB
    if ($ws -gt $peak) { $peak = $ws }
    if ($ws -gt 2000) { Stop-Process -Id $p.Id -Force; Write-Host "killed peak=$([int]$peak)MB"; break }
    Start-Sleep -Milliseconds 400
}
```

## 风格约定
- Lua 文件一律使用 4 个空格缩进，不用制表符，测试文件也一样。
- 多行长字符串在不引起歧义、不改变关键内容时，起始定界符后换行，结束定界符另起一行，不额外插入空白内容行。若字符串用于验证文件结尾、换行或字节位置，优先保留测试所需的原始字节。
- 行宽尽量接近仓库限制 120。
- 先看同层实现，不拿第三方库或待迁移代码当风格模板。参考 `script/async/worker.lua` 的连续导入、`script/scope/require-path.lua` 的数组追加与方法链，以及 `script/feature/completion/luacats.lua` 的条件布局。
- 连续且职责相同的导入、赋值和表字段就近对齐 `=`，不跨空行对齐；状态表字段较多时逐项换行，短小的记录可写在一行。数组追加沿用 `items[#items+1] = value`。
- 项目中多条件 `if` 的对齐格式是有意设计的：续行运算符与 `if` 同级，条件表达式起始列对齐。例如：

```lua
if  condA
and condB
and condC then
    ...
end

if condA
or condB
or condC then
    ...
end
```

- 短条件写在同一行；较长的条件按顶层 `and` / `or` 分行，续行放在原条件的缩进层级，保留原来的短路顺序和分组。
- 非 `if` 条件的赋值右侧若以 `and` / `or` 链接，续行表达式应与上一行右侧表达式起始列对齐，不沿赋值左侧或多余缩进错位。

```lua
local receiverId = param.document:findSnapshotNode(offset, 'read')
               or param.document:findSnapshotNode(offset, 'field')
               or param.document:findSnapshotNode(offset, 'method')
```
- 延续 `script/class.lua` 中已有的 class 写法，包括 `Class` 和 `New` 的使用方式。
- 不在业务逻辑中直接调用 `setmetatable` 实现继承。简单的父表查找用命名清楚的薄封装；有独立状态或初始化语义的对象优先用 `Class`，在 `__init` 中初始化。
- `M` 只用于承载类方法：一个文件只声明一个类时可以用 `local M = Class '类名'`；涉及多个类时用能区分类的名字。不要把普通模块的导出表命名为 `M`，需要返回导出表时用 `API`。
- 子系统对外接口优先注册到 `ls` 下的命名空间。由子系统的 `init.lua` 声明命名空间并统一加载各贡献文件，贡献文件直接写入接口；参考 `script/scope/init.lua` 和 `script/scope/load.lua`。仅供少数模块使用的内部工具仍可返回 `API`，不必挂到全局。
- 函数（包括局部函数和回调）都应标注实际的参数与返回值类型；没有参数或返回值就不加对应标签。只有几行且行为、类型都一眼可见的内部薄封装可以省略。对外接口仍要有一句话说明和完整的参数、返回值注解。
- 避免大范围纯格式化改动。
- 普通代码注释、长期接口说明及必要 LuaDoc 的规则见 [AGENTS.md 的代码约定](../../../../AGENTS.md#代码约定)。
- 可选链：本工程支持 `?.` `?:` `?[` `?(` 写法（bee.lua 以 `BEE_OPTCHAIN` 编译），可省略判空；但 `script/tools/` 目录不允许使用。
- 改完用诊断检查确认本轮范围内没有遗留的 lint 问题、Error、Warning 或不带 `Unnecessary` 标签的 Information。不处理 Hint，也不处理带 `Unnecessary` 标签的 Information；这是让编辑器淡化代码的 LSP 标签（`DiagnosticTag.Unnecessary = 1`）。

## 实际约束
- 日常功能开发不要运行 `PreCompile` 或 `Compile` 任务。
- worker-thread 边界只能传递可序列化的 plain data。
- completion 相关逻辑优先复用 VM 推导出的类型信息，不要回退成大段原始文本重扫。
- 改动尽量聚焦在拥有该职责的子系统内。

## 旧 Coder 的 `makeRegistry` 错误（历史参考）

以下是退役引擎的排查记录，不适用于当前快照 AST 和 VM。

`script/vm/coder/coder.lua` 中的 `makeRegistry.__newindex` 实施了严格的键唯一性检查。
向同一 key 写第二次时会立即 `error('Key already exists: ' .. k)`。
**这是有意设计的，不要去绕过或削弱这个检测。**

### 错误来源

当 **parser** 对同一源文件位置调用了两次 `parseCat()`，就会产生两个不同的 cat/catid 对象，
但它们的 `uniqueKey`（`kind@startRow:startCol-finishRow:finishCol`）相同。
coder 分别编译这两个对象时，双方都会尝试写入同一 registry key，触发上述错误。

### 诊断方式

1. 看 `tmp/LAST_CODE`，查找重复出现的 `r["catid@row:col-row:col"] = ...` 行。
2. 统计重复次数——常见模式是函数前多个 `---@return` 注解中有行内注释（`-- comment`）时，
   后续注解的 cat 呈 1、2、4 指数倍出现。

### 正确的修复方向

**在 parser 层去重，不要在 coder 层屏蔽。**

已采用的方案（见 `script/parser/ast/cats/cat.lua` 末尾的 `parseCat` 函数）：
在将 cat 节点追加到 `curBlock.cats` 之前，检查是否已有相同 `start` 位置的 cat；
若存在则跳过追加，防止重复节点进入 `mergeStatesAndCats` 并最终出现在 `block.childs` 中。

```lua
-- parseCat() 末尾：
local isDuplicate = false
local catStart = cat.start
for i = 1, #cats do
    if cats[i].start == catStart then
        isDuplicate = true
        break
    end
end
if not isDuplicate then
    cats[#cats+1] = cat
end
```

**绝对不要**用以下方式"修复"此问题：
- 修改 `compile()` 用 `source.uniqueKey` 替代对象引用做已编译检查（会导致真正的重复编译被静默忽略）。
- 在 `catstatereturn` 或其他 provider 里加条件跳过重复写入（掩盖根因）。
- 弱化 `makeRegistry.__newindex` 的检查（破坏设计意图）。

回归测试位于 `test/coder/block.lua`（"Bug 3 回归测试" 注释块）。
