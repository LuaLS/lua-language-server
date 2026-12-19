# LuaLS V4 性能研究交接 · 2026-12-19

**分工**　性能研究交给接手的 Agent。本会话继续做功能、误报和编辑器体验。功能侧的进度见[服务端交接](v4-handoff-2026-12-19.md)。本次只整理已有实测，没有追加跑分。

**起点**　`server` 仓库的 `4.0.0` 分支。压缩后的代码基线为 `8b4635885def11101e23f3ec8d7a26db2c04a97a`，其源码树与原来的 `75a2b6395` 完全相同。紧随其后的交接提交只改文档，也可以直接用于复现。本文和历史报告中的旧提交号用于追溯实验，未随压缩后的分支推送。原机保留 `codex/backup-4.0.0-9b17612b8`。

建议在独立检出中固定基线与候选版本，分别记录 Git 提交、未提交差异、宿主和样本。不要在功能工作区切分支或替换正在使用的宿主。两边若同时改动 VM、诊断或补全，交付独立提交和行为对照，由功能侧核对后合并。

**目标**　补全端到端尽量在 100 ms 内。优先减少常驻和峰值内存，同时缩短工作区诊断。首次全局诊断可以慢一些。保留当前诊断规则、元编程、文件可见性和编辑撤销语义。用户此前已搁置增量诊断。这里的研究方向均未定案。

## 建议第一轮

1. 先用固定副本重现 `regular-96` 的负载，再用独立进程分别验证 `y3.timer`、`LOCAL_PLAYER`、`y3.player` 的首次补全。稳定输入时的补全已较快，这三个位置会暴露按需建图和跨文件求值的成本。
2. 若研究内存，分别记录首诊中同时存活的快照、展开图和辅助 VM，以及首诊结束释放临时线程后的工作集。可先验证能否减少同时展开的图，再评估冷数据回收。只在首诊后卸载数据无法降低已产生的首诊峰值。
3. 新方案先在隔离副本做同输入、同语义对照。选一个主要假设，给出收益、额外开销、反例与撤回方式。遇到现有架构瓶颈，可以评估边界更大的方案。不要让功能分支依赖实验补丁。

## 现在的数字

Windows x64，i7-13700K，24 个逻辑处理器，64 GiB。独立 stdio LSP 进程，串行跑各组，未清系统文件缓存。下表取自 `045d96f04` 这轮的[单文件与工作区对照](v4-perf-20261219.md#单文件与工作区同时请求诊断)和[一万文件对照](v4-10k-20261219.md#单文件诊断与工作区首诊同时到达)。每行各一轮，结果目录相对于原检出的 `tmp/round1219/`。后续 `75a2b6395` 单独验证了[旧编号重拉](v4-10k-20261219.md#工作区报告重拉)，没有在该提交重跑整张表。接手时先重建自己的基线。

| 结果目录 | 场景 | 首悬 / 单文件 / 工作区秒 | 补全次数 | P95 / 最慢 ms | 峰值 / 空闲工作集 MiB | 峰值 / 空闲相对源码 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| `regular-96` | DM44 固定副本，工作区 | 1.45 / — / 18.60 | 96 | 43.56 / 83.70 | 547 / 309 | 52.7× / 29.7× |
| `sim-dm-new` | 固定副本，两份报告 | 1.40 / 6.76 / 19.90 | 210 | 51.21 / 74.70 | 552 / 298 | 53.2× / 28.7× |
| `regular-original` | DM44 原工程，工作区 | 1.37 / — / 19.82 | 209 | 41.90 / 70.86 | 537 / 309 | 51.7× / 29.7× |
| `sim-original` | 原工程，两份报告 | 1.40 / 7.17 / 21.33 | 226 | 47.87 / 66.94 | 523 / 310 | 50.3× / 29.9× |
| `sim-tiny-new` | 一万小文件，两份报告 | 4.09 / 4.39 / 11.63 | 122 | 7.98 / 34.99 | 675 / 388 | 84.6× / 48.6× |
| `sim-huge-new` | 一万大文件，两份报告 | 11.70 / 16.84 / 51.96 | 552 | 7.57 / 49.42 | 2,273 / 1,466 | 24.8× / 16.0× |

- 首悬包括启动和准备。两份诊断都从首次悬浮返回计时，彼此重叠，不能相加。双请求先打开入口并拉单文件，约 30 ms 后再拉工作区。忙时每约 90 ms 发起一批补全，含协议往返和 JSON 解码。固定次数与持续到首诊结束是两种负载。
- 进程工作集含所有线程。Windows 历史峰值工作集与约每 75 ms 采样的私有内存峰值分列。空闲值取回收完成后、唤醒请求前的样本。倍率分母只计项目 Lua 源码字节。主 VM 的 GC 日志、所有 Lua 堆总和、进程工作集口径不同。CPU 秒从进程启动累计，和墙钟分开报。
- **刚打开文档时，部分位置的首次补全仍超过 100 ms。** [六处逐点复测](v4-perf-20261219.md#打开文档后的首次补全)中，无单文件请求时 `y3.timer` 为 202.62 → 8.14 ms，`LOCAL_PLAYER` 为 124.64 → 42.19 ms，`y3.player` 为 118.96 → 48.58 ms，箭头两侧是同一进程在该位置的第一、二次补全。计时器返回值推断涉及七份 API 声明，玩家查询涉及大型事件声明。提前建图原型仍见约 106 ms，未合入。每个组合只测了一次首次请求。
- 一万小文件重拉带 10,013 个旧编号时，三次拉取期间各自最慢补全从 172.88 / 135.11 / 152.75 降至 59.57 / 39.30 / 50.88 ms。对应 `edge-tiny-0` 与 `edge-fast-tiny`。这些数字只反映重拉期间的补全。

## 复现入口

### 准备

从待测 `server` 根目录运行。先读 [AGENTS.md](../../AGENTS.md) 和[开发指南](../skills/luals-server-dev/SKILL.md)。Windows 使用 PowerShell 7、Node.js、Python 3 和当前仓库的 `bin\luals.exe`。新检出按 [make.bat](../../make.bat) 构建。只改 Lua 脚本时可沿用同一宿主。改了运行时、C++ 或构建参数则给两个版本分别构建，记录配置与哈希。

### 在另一台电脑还原输入

通过私有渠道取得 `LuaLS-V4-Perf-DM44-20261219.zip`（3,004,114 字节）。它包含 DM44 固定副本、复现脚本和合成工程生成工具，不含服务端代码或二进制。包内已省略工作区忽略的两份本机调试记录。压缩包及解压内容只在本地使用，不提交、不公开。以下命令从新检出的 `server` 根目录运行，已有同名文件时请先检查，避免覆盖其他实验。

```powershell
$archive = 'D:\Downloads\LuaLS-V4-Perf-DM44-20261219.zip'
if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -eq '6210C2578C374AA8CDED158C687E7FC852FB3FB0018509BC38D7716E3A5489A4') {
    Expand-Archive -LiteralPath $archive -DestinationPath .
} else {
    Write-Error 'Archive checksum mismatch'
}
```

解压后见 `tmp/README-DM44.md` 和 `tmp/SHA256SUMS-DM44.txt`。各测试脚本的参数不依赖原机盘符。在原机另开检出且未解压时，可将下方的 `$source` 设为 `D:\github\vscode-lua-4\server`，只读原始样本并复制所需工具。PowerShell 变量在以下片段间沿用。每轮使用新结果目录。一次只跑一个扫描进程，避免与功能侧的全量测试或扫描重叠。

```powershell
$source = $PWD.Path
$lab = Join-Path $source 'tmp\round1219'
$fixed = Join-Path $source 'tmp\dm44-errors-4\sandbox\global_script'
$tag = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
git rev-parse HEAD
git status -sb
Get-FileHash -LiteralPath .\bin\luals.exe -Algorithm SHA256
Get-Item -LiteralPath "$fixed\game2\game\_index.lua", "$lab\head.mjs", "$lab\sample.ps1"
Get-Item Env:LUALS_BIN, Env:LS_FILE -ErrorAction SilentlyContinue
```

本机交接时宿主 SHA-256 为 `E2787127E91A06941B184A9D5B2B9B390BA25DD991CA522EB99D27F94ADB0A77`。DM44 脚本允许 `LUALS_BIN`、`LS_FILE` 覆盖宿主和打开文件。常规对照在无覆盖的终端执行。脚本以当前目录解析 `bin/luals.exe` 和 `tmp/round1219`，采样脚本也从当前目录找。新检出先复制所需脚本，原检出无需复制。

```powershell
$localLab = Join-Path $PWD 'tmp\round1219'
if ($localLab -ne $lab) {
    New-Item -ItemType Directory -Path $localLab -Force | Out-Null
    foreach ($name in 'bench.mjs','opendiag.mjs','head.mjs','edges.mjs','sample.ps1') {
        $dest = Join-Path $localLab $name
        if (!(Test-Path -LiteralPath $dest)) {
            Copy-Item -LiteralPath (Join-Path $lab $name) -Destination $dest
        }
    }
}
```

### DM44 固定副本

下面是独立命令，按需要逐条执行。`bench.mjs` 和 `opendiag.mjs` 的三个数字依次是忙时补全次数上限、空闲等待毫秒、每批请求数。`4000` 表示给足上限，工作区报告返回时提前停止。每次重跑先更新 `$tag`，避免覆盖历史数据。

```powershell
node "$localLab\bench.mjs" "base-$tag" $fixed 96 11500 1
node "$localLab\opendiag.mjs" "opened-$tag" $fixed 4000 11500 1
node "$localLab\head.mjs" "timer-$tag" $fixed 5 without
node "$localLab\head.mjs" "timer-single-$tag" $fixed 5 single
```

`head.mjs` 的最后两个参数改为位置编号与模式。每次单独启动进程，等初次悬浮后打开 `game2/game/_index.lua`，立即在指定位置连发两次顺序补全。`single` 同时拉一次单文件诊断，`without` 省略该请求。脚本会在补全后取消仍在等待的单文件请求。这里没有等待工作区首诊。

| 编号 | 对象 | 目标候选 | 文件及 1 起始行号 |
| ---: | --- | --- | --- |
| 0 | `y3.ltimer` | `loop` | `game2/ts_lib/manager/ApiManager2.lua` 199 |
| 1 | `LOCAL_PLAYER` | `id` | 同上 198 |
| 2 | `ac.rpc` | `register` | 同上 28 |
| 3 | `log` | `debug` | 同上 83 |
| 4 | `y3.player` | `get_by_id` | 同上 48 |
| 5 | `y3.timer` | `loop_frame` | `game2/ts_lib/lualib_extend/bezier_trajectory.lua` 252 |

输出在 `$localLab\<运行名>`。`head.mjs` 看 `result.json` 的 `calls`，每行依次为阶段、位置编号、开始毫秒、耗时毫秒、候选数、目标是否命中、排序后的候选名称摘要。两次均须命中且摘要一致，脚本不会据此自动失败。完整回放另看 `rows.json`、`captures.json`、`hovers.json`、`memory.json` 和 `ram.tsv`。同时诊断时单文件返回耗时见控制台 `single ready`，结果见 `single.json`。

### 一万文件和没有 DM44 的机器

完整 DM44 包已展开合成工具，直接使用 `pwsh -NoProfile -File .\tmp\round1219\perf-kit\run.ps1 -Dataset Small -Opened` 即可。若只拿到合成工程小包，再按下面的命令解压和运行。

本机复测包 `tmp/round1219/luals-v4-perf-kit.zip` 的 SHA-256 为 `D9ACF2BE23C672A0F9AA9E35D6EA625C3CC9E098327AA1E92A104C657A319D7B`。包内只有说明和五个脚本，自动生成合成工程。新机器只需另带该 ZIP 和已构建的仓库即可跑合成组，仍需上面的运行环境。若在另一台机器上将 ZIP 放在当前仓库的 `tmp/` 下，把下面的第一行换为 `$zip = '.\tmp\luals-v4-perf-kit.zip'` 即可，无需运行 DM44 相关命令。不要把业务源码、原始日志或结果包随代码发布。

```powershell
$zip = Join-Path $lab 'luals-v4-perf-kit.zip'
Get-FileHash -LiteralPath $zip -Algorithm SHA256
Expand-Archive -LiteralPath $zip -DestinationPath .\tmp
pwsh -NoProfile -File .\tmp\perf-kit\run.ps1
pwsh -NoProfile -File .\tmp\perf-kit\run.ps1 -Dataset Small -Opened
pwsh -NoProfile -File .\tmp\perf-kit\run.ps1 -Dataset Large -Opened
```

ZIP 自带 `perf-kit/` 顶层目录。仅首次解压，目标已存在时先核对内容。默认 Smoke 生成 100 份源码。Small、Medium、Large 各 10,000 份，分别为 8,361,178、19,498,678、96,124,678 字节。`-Opened` 测双请求，`-Edit` 测内存文档编辑，两开关互斥。脚本旁 `out/` 保存每次独立结果。合成工程显式设置 `workspace.maxPreload` 为 10,020，产品默认仍为 5,000。首次读盘与复跑分开记。

## 怎样判断结果可用

| 输入 | 项目源码 | 另计内置 | 交接时的预期 |
| --- | ---: | ---: | --- |
| DM44 固定试改副本 | 1,157 份，10,884,637 字节 | 13 份 | 1,170 份报告，787 Warning、365 Hint |
| DM44 原工程 `F:\DM44\game-local\client\global_script` | 1,158 份，10,890,538 字节 | 13 份 | 1,171 份报告，1,527 Warning、403 Hint，仅作只读交叉检查 |
| 一万文件三组 | 各 10,000 份 | 13 份 | 各 10,013 份报告，`p000` 至 `p099` 的 `m98.lua` 各一条 `undefined-global` |

1. 固定副本的 `result.json` 中 `hash` 应为 `5da65a398ac7b94711cddbb98d883aedee6ed341208801cecbc3e5f4998a97e8`。这是脚本按相对路径、位置、等级、诊断码和消息排序后对 JSON 计算的摘要。旧的 46 条警告早于严格判空，1,153 条总诊断早于 `729a58d06` 的不可达修复。若功能分支前进或样本变化，应在相同源码、宿主和输入上重新做无优化对照，逐项解释差异。
2. DM44 完整回放核对 `busy.missing`、`idle.missing`、`checks`、`changed` 均为 0，`errors` 为空。再对照六处候选详情及悬浮。检查 `busy.slow` 和单次最大值，合成包另记 `over100`。退出码成功不代表无遗漏或满足时延目标。
3. 涉及缓存、分批或并发时，按[取消与编辑](v4-perf-20261219.md#取消与编辑)复核。分别取消单文件或工作区，确认另一方完成。编辑后旧请求撤回、重试产生预期诊断、撤销后恢复原报告。重拉时同一路径的不同编码不能重复，已删除文件只清空一次。保留[代码回归](../../test/feature/diagnostic/pull.lua)。
4. 交回时注明基线与候选提交、样本、启动参数、次数、首悬、单文件及工作区墙钟、CPU 秒、补全 P50 / P95 / 最大值 / 超 100 ms 次数、工作集峰值及空闲值、源码倍率和结果一致性。建议交替复测，保留各轮原始数据。单 VM 的 `--test project.snapshot`、CLI、独立 LSP 和共享主机分组比较。

## 现有实现从哪里读

| 路径 | 已经接入的行为 |
| --- | --- |
| [解析线程](../../script/parser/worker.lua) · [建图调度](../../script/scope/graph-batch.lua) · [图移交](../../script/vm/graph-transfer.lua) | 优先处理大文件，按需展开部分小图。只读数据走[快照列](../../make/snapshot-column.cpp)与[绑定图列](../../make/graph-column.cpp)。 |
| [首诊分工](../../script/feature/diagnostic/parallel.lua) · [临时 VM](../../script/feature/diagnostic/worker.lua) · [批次](../../script/feature/diagnostic/batch.lua) | 主线程与临时诊断线程分摊首诊。`045d96f04` 复用临时线程提前交付模块引用。按代次、配置和文档版本验收，已有打开文件可单独刷新。后续全量复查在主线程分批执行。 |
| [成员补全](../../script/feature/completion.lua) · [字段解析](../../script/vm/field.lua) · [绑定](../../script/vm/ast.lua) | `a30d0eac2` 等改动已按写入来源过滤无关文件，在单次补全中复用继承路径。元编程、索引签名和不确定来源仍需完整查询。 |
| [空闲调度](../../script/language-server/idle.lua) · [图缓存](../../script/vm/graph-cache.lua) · [原生模块](../../make/native.cpp) | `8c532f5b7` 将空闲压缩与回收分段，让出给前台。辅助线程每 128 文件尝试释放求值，首次成功后完整回收，此后堆增长 35% 再完整回收。两处调度独立。 |
| [诊断拉取](../../script/language-server/capability/language-features/diagnostic.lua) | `75a2b6395` 分批建立旧编号索引，已知且完全相同的 URI 可直接复用。 |

## 值得先读的反例

这些是各自版本和样本上的观察，不限制新架构的选择。复用旧结论前先看对应报告的测量边界。

- **按需加载。** [原文重解析](v4-10k-20261219.md#只保留原文唤醒时重新解析)在一万大文件中只唤醒 9 份，DM44 全休眠需恢复 92 份，最慢补全 564.24 ms。只休眠 8 KiB 以内的文件测到 63.79 ms，仍缺更广的编辑和访问样本。另见[大型 meta](v4-dm44-meta-cache.md)与[图压缩](v4-dm44-cold-graphs.md)。
- **磁盘缓存。** [小文件解析缓存](v4-10k-20261219.md#数据能写入磁盘吗)占源码约 5.8 倍。全命中首悬 5.04 → 3.60 秒，首诊 11.12 → 11.74 秒，未计进程外校验。未上线。仅用本机可信输入，缓存损坏、改版、选项改变和等长改写都应能重建。
- **多 VM 与调度。** [并发请求](v4-10k-20261219.md#请求能并行吗)在 DM44 的 1 → 4 VM 回放中吞吐从 82.5 到 103.6 请求/秒，峰值从 210 到 500 MiB。另见[拆分单次请求](v4-request-parallel.md)、[ltask 分片](v4-ltask-diagnostics.md)与[调度对照](v4-scheduling.md)。此前只换调度库未看到净收益。
- **跨 VM 共享。** [求值缓存重叠](v4-eval-sharing.md)、[原生只读表与委托求值](v4-native-sharing.md)、[共享快照](v4-shared-storage.md)分别测了计算重复、消息往返和存储。辅助 VM 的 Lua 堆下降未必能降低整个进程的峰值。
- **编辑后重建辅助 VM。** [复查实验](v4-perf-20261219.md#编辑后再次全量检查)将约 28 秒缩短到 17 至 18 秒，峰值多出 121 至 153 MiB。主线继续保留首诊的一次性并行策略。
