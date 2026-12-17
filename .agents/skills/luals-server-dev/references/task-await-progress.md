# Task / Await / Progress 并发系统

记录 server 内协作式并发模型的职责划分与关键语义。改 LSP 请求处理、长耗时任务、进度条、取消逻辑前先读。

## 分层

| 层 | 文件 | 全局 | 职责 |
|---|---|---|---|
| Await | `script/tools/await.lua` | `ls.await` | 协程原语与计步让出，提供 sleep / yield / call / step |
| Task | `script/tools/task.lua` | `ls.task` | 独立任务与取消；由 `script/luals.lua` 注入唤醒器、定时器和错误处理器 |
| Progress | `script/language-server/progress.lua` | `ls.progress` | VSCode 进度条（master `script/progress.lua` 的移植） |

## 请求处理模型

- 每个 LSP 请求 = 一个 Task：`language-server.lua` 的 `resolveTask` → `executeSync` → `tools.await` 新协程。`execute` 是兼容别名，`executeAsync` 在下轮启动。
- 请求协程挂起后，transport listen 循环继续收下一条消息。**长循环里没有让出点 = 后续请求全部排队**。
- 全局 `ls.server` 在 `main.lua` 赋值；server → client 通知经 `ls.server.client`（判空，测试 mock 环境无完整字段）。

## Await 语义

- `sleep(time)`：`time > 0` 走 `ls.timer.wait`，`time <= 0` 走 `ls.eventLoop.addDelayQueue`。
- `sleep(0)` = 让出一个调度 tick。不可让出上下文（同步代码）调用时经 errorHandler 记日志并直接返回——**业务层不要自行包 `coroutine.isyieldable()` 守卫**，`Task:delay` 已在 task 层内承担。
- `yield(callback)`：callback 同步执行；resume 同步到达时走 fast-path 不真正挂起。
- 所有恢复侧（sleep waker、yield resume）带 `coroutine.status(co) ~= 'suspended'` 守卫——协程死后迟到事件静默跳过，不会出现 dead-resume 报错。
- `ls.await.step(interval)` 返回独立计步闭包，扫描通常用 500。默认每次消耗一步，也可传入整数步数。达到间隔时最多让出一轮，保留余数，非正步数不消耗。耗时不稳定的查询继续使用时间检查。不可让出时不触发休眠。

## Task 语义与取消

- `getCurrentTask()`：`execute` 时把当前协程注册进 taskMap，业务层由此拿 task；拿不到（测试等同步上下文）用可选链短路：`ls.task.getCurrentTask()?:delay()`。
- `Task:delay()`：即 `sleep(0)`，长循环让出点。跨 vfile 扫描按文件粒度让出，**先快照列表再迭代**——让出期间其他任务可能往 map 插键，直接 `pairs` 迭代中让出有 `invalid key to 'next'` 风险。单文件内的 pairs 迭代不要中途让出。
- `resolve/reject` 只决定结果，执行体退出时自动收口；无执行体时立即收口。不要在执行体内用 `<close>` 持有任务自身。等待者在下一轮恢复，晚注册回调只接收匹配的结果。
- `cancel` 才终止任务，挂起协程立即关闭，自取消让出后关闭。独占子任务使用 `awaitChild`，父任务提前退出时取消子任务。换代在 VM 完成发布后通知，诊断先取消其他旧任务，再取消当前任务。工作区先取得快照再登记；每个 provider 前让出，重查询间与每 500 次高频检查处协作让出。
- 已知的 close 后副作用：挂起点相关事件（如 `waitReady` 的 onDidLoad）之后触发时被恢复侧守卫拦下，静默无害。

## Progress 语义

- `ls.progress.create(uri, title, delay)`：`delay` 秒后才真正显示（防闪条）；50ms report 节流；`ls.timer.loop(0.1)` 驱动全局刷新。
- LSP 协议：`window/workDoneProgress/create` request + `$/progress` begin/report/end notify。
- 配置门控 `Lua.window.progressBar`（模板默认 true），走 `ls.scope.find(uri)` → `scope.config:get`。
- `__close` 定义在 class 表上（实例 metatable 即 class 表）→ 支持 `local prog <close> = ...`，异常路径也保证发 `end`。
- `onCancel` 注册后 begin 报文 `cancellable = true`；取消链路：VSCode 取消按钮 → `window/workDoneProgress/cancel` → `ls.progress.cancel(token)` → `task:cancel` → 协程 close → `<close>` 自动发 `end`。
- `window/workDoneProgress/cancel` 注册独立成 capability 文件：progress 类保持纯 API，部分测试环境没有 capability 链。

## 已知陷阱

1. **`<close>` 不能放在 `ls.await.yield(callback)` 的 callback 闭包里**：callback 同步 return 时 TBC 立即关闭，进度条永远不会显示。应放在 `task:execute` 协程内，随协程生命周期关闭（正常结束与取消路径都覆盖）。
2. **取消时机与 'end' 通知**：`coroutine.close` 会立即触发 `<close>`，不需要等当前文件处理完。
3. **feature 层引用 `ls.progress` 时**：真实环境由 `language-server/init.lua` 加载；测试环境按需预载，Task 已由宿主初始化。
4. **长任务接入 Progress**：在执行体内创建 progress，`onCancel` 取消当前任务；消费者传播取消原因，不能交付成功的空结果。

## 测试注意

- 从同步测试上下文调用 async feature：`await-in-sync` 用 disable 注解压制；真正会挂起的 `yield`（如 `fetchAll`）需要 TEST_FRAME 回调这类可让出上下文。
- mock `ls.server` 时（参考 `test/feature/diagnostic/push.lua` 的 `withMockServer`），progress 的 `getClient` 判空逻辑保证不会炸。
