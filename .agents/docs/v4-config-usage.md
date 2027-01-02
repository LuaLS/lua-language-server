# V4 配置使用情况（2026-12-17）

对照服务端 `80f999baf` 和本地 V3 参照 `1d3993bad`。除编辑器通用键外，表内省略 `Lua.` 前缀。[命名建议](./v4-config-names.md)另行维护。本次盘点没有移除配置或修改默认值。后续变更和测量见[实施复核](#实施复核)。

## 结论

[服务端模板](../../script/config/template.lua#L211)共 99 项，其中 95 项属于 LuaLS，4 项来自编辑器。用本仓库的 `--build-config` 在空目录生成扩展清单和中英文目录配置 Schema，逐键对照结果如下。

| 服务端状态 | LuaLS 键 | 编辑器键 | 生成到 VS Code 设置 | 生成到目录配置 Schema |
| --- | ---: | ---: | ---: | ---: |
| 找到功能读取点 | 56 | 2 | 55 | 56 |
| 通过旧诊断组兼容层读取 | 2 | 0 | 0 | 2 |
| 未找到专用读取点 | 37 | 2 | 37 | 37 |
| 合计 | 95 | 4 | 92 | 95 |

生成的 92 项设置中，有 **31 项**曾由 V3 服务端读取，V4 暂未接入且未标废弃。另有 5 项可能由客户端使用，1 项已明确废弃。设置页统计以新生成的清单为准，未检查外部扩展仓库或已安装扩展的实际清单。

## 31 项曾由 V3 服务端读取的普通配置

| 功能 | 设置 | 当前情况 |
| --- | --- | --- |
| 悬浮 | `hover.enable`、`hover.viewString`、`hover.viewStringMax`、`hover.viewNumber`、`hover.previewFields`、`hover.enumsLimit`、`hover.expandAlias` | 七项都没有读取点。[悬浮请求](../../script/language-server/capability/language-features/hover.lua#L3)直接调用特性，关闭总开关也不会阻止服务端返回悬浮。 |
| 补全 | `completion.displayContext`、`completion.autoRequire`、`completion.showParams` | [自动导入命令](../../script/language-server/capability/language-features/actions.lua#L138)仍在，命令存在不能证明补全开关生效。 |
| 行内提示 | `hint.arrayIndex`、`hint.semicolon` | [提示生成](../../script/feature/calls.lua#L141)读取参数名、类型和异步选项，没有这两项。 |
| 诊断 | `diagnostics.unusedLocalExclude` | 未找到按该配置排除未使用局部变量的路径。 |
| 预加载 | `workspace.maxPreload`、`workspace.preloadFileSize` | 已确认[保留两个上限](./v4-design.md#自动预加载限制)，盘点时服务端尚未读取这两个键。 |
| 第三方库 | `workspace.checkThirdParty`、`workspace.userThirdParty`、`addonRepositoryPath` | 盘点时旧版检测策略、额外配置目录和 Addon 根目录读取均未接入。后续已接入 Addon 根目录。参见 [Addon 设计](./v4-design.md#addon-与库路径)。 |
| 生成目录 | `runtime.meta` | [生成目录](../../script/scope/meta-builder.lua#L41)由生成器决定，修改旧模板字符串无效。 |
| 插件 | `runtime.plugin`、`runtime.pluginArgs` | [V4 暂缓插件系统](./v4-design.md#扩展范围)。保留配置入口不代表会加载插件。 |
| 类型检查 | `type.checkTableShape` | 现有结构检查按类型规则执行，未接入此开关。 |
| 推断预算 | `type.maxUnionVariants`、`type.inferTableSize` | 盘点时未读取，后续确认[由内核管理预算](./v4-design.md#内核管理推断预算)。两个旧键的废弃标记和生成清单已在[实施复核](#实施复核)更新。 |
| 可见性 | `doc.privateName`、`doc.protectedName`、`doc.packageName`、`doc.regengine` | 盘点时尚未按名称判断权限。已确认在[性能开销可接受时保留](./v4-design.md#按命名约定补充成员可见性)，显式权限优先。 |
| 文档导出 | `docScriptPath` | [当前 CLI](../../script/cli/doc.lua)没有读取旧版自定义脚本路径。 |
| 附加检查 | `spell.dict`、`nameStyle.config` | 拼写和命名风格检查在[待办](./v4-tasks.md#lsp-与配置)中暂缓。 |

## 其余未读取的配置

| 范围 | 设置 | 判断 |
| --- | --- | --- |
| 客户端启动 | `misc.parameters`、`misc.executablePath` | 影响进程启动的设置应由启动方核对。 |
| 扩展管理 | `addonManager.enable`、`addonManager.repositoryPath`、`addonManager.repositoryBranch` | V3 和 V4 服务端均未找到功能读取点。与旧版服务端的 `addonRepositoryPath` 分开处理。 |
| 废弃 | `type.inferParamType` | 参数推断[统一启用](./v4-design.md#稳定推断统一启用)。设置页和目录配置都标记废弃，[兼容回归](../../test/feature/diagnostic/compatibility.lua#L198)核对旧输入。 |
| 编辑器通用键 | `files.exclude`、`editor.semanticHighlighting.enabled` | 模板接纳这两项，但未找到服务端使用它们决定文件排除或高亮的读取点。客户端仍可能自行使用。 |

## 间接生效和部分生效

- `diagnostics.groupSeverity` 和 `diagnostics.groupFileStatus` 已从生成的 VS Code 设置清单移除。目录配置仍接纳旧值，通过[旧组映射](../../script/config/diagnostic.lua#L3)和[逐层选择](../../script/config/config.lua#L486)影响诊断。见[兼容测试](../../test/config/compatibility.lua#L180)。
- `workspace.folders` 只在目录配置中提供。它参与工作区拆分，未生成到 VS Code 设置符合[配置规格](../../openspec/specs/configuration-inheritance/spec.md#requirement-vs-code-的-lua-设置以窗口为单位)。
- [单词补全](../../script/feature/completion/word.lua)在语义候选为空时回退。`completion.showWord` 的 `Fallback` 和 `Enable` 等效，`Disable` 关闭回退。`completion.workspaceWord` 控制是否从[同一作用域](../../script/scope/word-index.lua)的其他文档取词。
- [诊断比较参数](../../script/feature/diagnostic/init.lua#L127)已接入 `type.castNumberToInteger`、`type.weakUnionCheck` 和 `type.weakNilCheck`。切换整数检查会改变未知数值的传参诊断，[同一位置的悬浮结果保持不变](../../test/feature/diagnostic/closed-table.lua#L65)。这三项属于检查严格度，与上面的推断预算分开处理。

## 功能读取点

下表覆盖 58 项，每个键给出一个读取位置。读取只表明当前实现使用了该配置，不保证旧版每个选项和边界行为均已恢复。

| 分组 | 设置与读取位置 |
| --- | --- |
| `runtime` | [`version`](../../script/scope/scope.lua#L436)、[`path`](../../script/scope/require-path.lua#L134)、[`pathStrict`](../../script/scope/require-path.lua#L135)、[`unicodeName`](../../script/scope/scope.lua#L444)、[`nonstandardSymbol`](../../script/scope/scope.lua#L448)、[`fileEncoding`](../../script/scope/load.lua#L24)、[`libraryVersions`](../../script/feature/diagnostic/providers/version-mismatch.lua#L114)、[`builtin`](../../script/scope/load.lua#L552) |
| `diagnostics` | [`enable`](../../script/feature/diagnostic/init.lua#L70)、[`globals`](../../script/feature/diagnostic/providers/global-element.lua#L13)、[`globalsRegex`](../../script/feature/diagnostic/providers/global-element.lua#L16)、[`disable`](../../script/feature/diagnostic/init.lua#L113)、[`severity`](../../script/feature/diagnostic/define.lua#L350)、[`neededFileStatus`](../../script/feature/diagnostic/define.lua#L363)、[`enableScheme`](../../script/feature/diagnostic/init.lua#L74)、[`workspaceEvent`](../../script/feature/diagnostic/scope.lua#L34)、[`workspaceDelay`](../../script/feature/diagnostic/init.lua#L385)、[`workspaceRate`](../../script/feature/diagnostic/scope.lua#L137)、[`libraryFiles`](../../script/feature/diagnostic/init.lua#L93)、[`ignoredFiles`](../../script/feature/diagnostic/init.lua#L96) |
| `workspace` | [`ignoreDir`](../../script/scope/load.lua#L75)、[`ignoreSubmodules`](../../script/scope/load.lua#L122)、[`useGitIgnore`](../../script/scope/load.lua#L108)、[`library`](../../script/scope/load.lua#L556)、[`shared`](../../script/scope/load.lua#L557)、[`folders`](../../script/cli/project.lua#L7) |
| `completion` | [`enable`](../../script/language-server/capability/language-features/completion.lua#L32)、[`callSnippet`](../../script/feature/completion.lua#L639)、[`keywordSnippet`](../../script/feature/completion.lua#L118)、[`workspaceWord`](../../script/feature/completion/word.lua)、[`showWord`](../../script/feature/completion/word.lua)、[`requireSeparator`](../../script/scope/require-path.lua#L136)、[`postfix`](../../script/feature/completion/postfix.lua#L64) |
| `signatureHelp` | [`enable`](../../script/language-server/capability/language-features/calls.lua#L12) |
| `semantic` | [`enable`](../../script/language-server/capability/language-features/outline.lua#L153)、[`variable`](../../script/feature/outline.lua#L165)、[`annotation`](../../script/feature/outline.lua#L166)、[`keyword`](../../script/feature/outline.lua#L167) |
| `hint` | [`enable`](../../script/language-server/capability/language-features/calls.lua#L22)、[`paramType`](../../script/feature/calls.lua#L143)、[`setType`](../../script/feature/calls.lua#L142)、[`paramName`](../../script/feature/calls.lua#L141)、[`await`](../../script/feature/calls.lua#L144)、[`awaitPropagate`](../../script/feature/calls.lua#L145) |
| `window` | [`statusBar`](../../script/language-server/status.lua#L81)、[`progressBar`](../../script/language-server/progress.lua#L27) |
| `codeLens` | [`enable`](../../script/language-server/capability/language-features/actions.lua#L247)、[`metaprogram`](../../script/language-server/capability/language-features/actions.lua#L238) |
| `format` | [`enable`](../../script/language-server/capability/language-features/formatting.lua#L40)、[`defaultConfig`](../../script/language-server/capability/language-features/formatting.lua#L15) |
| `typeFormat` | [`config`](../../script/language-server/capability/language-features/formatting.lua#L53) |
| `language` | [`fixIndent`](../../script/language-server/capability/document-synchronization/did-change-text-document.lua#L23)、[`completeAnnotation`](../../script/language-server/status.lua#L132) |
| `type` | [`castNumberToInteger`](../../script/feature/diagnostic/init.lua#L129)、[`weakUnionCheck`](../../script/feature/diagnostic/init.lua#L130)、[`weakNilCheck`](../../script/feature/diagnostic/init.lua#L131) |
| `files` | [`associations`](../../script/scope/scope.lua#L503) |
| `editor` | [`acceptSuggestionOnEnter`](../../script/language-server/capability/language-features/completion.lua#L38) |

## 核对方法

1. 以模板为全集，在当前仓库的服务端、命令行、内置 meta 和构建工具里查找完整键名与短名，再追踪动态取键和功能调用。排除模板注册、译文、Schema、通用配置读写命令和测试本身。对于缺少读取点的 LuaLS 键，逐项对照 V3 的 `script/` 和 `main.lua`。
2. 分别核对生成的 `package.json`、`luarc.schema.json`、`luarc.zh-cn.schema.json`，检查是否导出和是否标废弃。生成器规则见[设置清单](../../script/cli/config-schema.lua#L43)和[目录配置](../../script/cli/config-schema.lua#L210)。
3. 复跑 `tools.configuration`、`config`、`feature.diagnostic.compatibility`、`feature.diagnostic.closed-table`。这些测试覆盖配置生成、继承、兼容映射与部分诊断语义。其余按静态读取路径分类，未对全部键逐一做运行时开关对照。

## 实施复核

以下结果对应 2026-12-17 的实施批次。上表保留盘点时的分类和数量。

- 从空目录生成的 VS Code 清单包含 89 个设置。更新旧清单时也移除已废弃项。中英文目录配置 Schema 对 `diagnostics.groupSeverity`、`diagnostics.groupFileStatus`、`type.inferParamType`、`type.maxUnionVariants` 和 `type.inferTableSize` 保留输入验证，标记废弃且不建议补全。前两项继续参与兼容选择。后三项的取值不影响推断。[生成回归](../../test/tools/configuration.lua)和[来源回归](../../test/config/compatibility.lua)覆盖这些差异。
- [项目扫描](../../script/scope/preload.lua)接入数量和大小上限。[Addon](../../test/project/addons.lua)沿用库挂载，支持客户端提供的根目录及旧路径。关键词识别保持关闭。客户端安装和管理 Addon 仍由扩展负责。
- [成员可见性](../../script/vm/member-names.lua)保留四个配置。显式权限优先，命名规则按声明位置读取。[进程内回归](../../test/feature/diagnostic/member-names.lua)和 [stdio 会话](../../test/lsp/stdio-restoration.mjs)覆盖工作区隔离、配置重载、超限文件的打开与关闭、文件大小跨越边界及模块路径撤销。

### 性能与内存复核

Windows 本机使用仓库自带宿主，目录检查串行执行，内存上限 2 GiB。固定样本取自 `e0c513be4` 的 `script` 和 `main.lua`，共 300 个文件、2,706,129 字节。沿用仓库配置，移除工作区忽略目录和库挂载，分别替换 `doc` 中的命名规则。单前缀为 `_*`，多模式组在该前缀前加入 64 个不命中的前缀，Lua 模式用对应的行首匹配。测试没有加载外部 bee 类型声明。普通 CLI 检查在各组均报告相同的 24 条诊断，逐条核对了路径、范围、代码、级别和消息。项目快照套件使用自己的诊断范围，各组均为项目 96 条、标准库 0 条。

下表是交错运行的 `project.snapshot` 结果。左侧复用基线提交里的 VM 文件，右侧使用本批 VM，宿主和样本不变。加载含标准库，诊断按需触发求值，内存为诊断后完整 GC 的 Lua 堆。

| 命名规则 | 加载墙钟，秒，前 → 后 | 诊断墙钟，秒，前 → 后 | Lua 堆，MiB，前 → 后 |
| --- | ---: | ---: | ---: |
| 无 | 1.226 → 1.329 | 11.439 → 11.551 | 116.44 → 116.49 |
| 单前缀 | 1.296 → 1.744 | 12.797 → 13.304 | 116.44 → 116.63 |
| 65 条 glob | 1.361 → 1.420 | 12.304 → 11.808 | 116.45 → 116.99 |
| 65 条 Lua 模式 | 1.406 → 1.306 | 12.120 → 11.839 | 116.45 → 116.96 |

另一次顺序运行中，诊断墙钟依次为 12.114、12.085、17.308 和 17.921 秒。多模式的两次高值在交错复测中没有重现。固定样本的 CLI 检查正反各一轮，墙钟分别为 14.06 至 14.37、14.18 至 14.51、15.18 至 15.98、15.29 至 16.49 秒，峰值工作集约为源码的 75.8 至 78.1 倍。加载与诊断时间有波动，样本不足以给出固定的性能变化比例。常用单前缀的额外常驻 Lua 堆低于 0.2 MiB。

80 个类各声明 100 个字段，字段名在类间重复，十分之一以下划线开头。复用已解析语法树，测量登记声明及外部实例补全。下表为三次进程内测量的中位数，单位为毫秒，计时粒度约 1 毫秒。重复列为 100 次调用合计。

| 命名规则 | 登记，前 → 后 | 首次补全，前 → 后 | 重复补全，前 → 后 |
| --- | ---: | ---: | ---: |
| 无 | 5 → 6 | 1 → 1 | 72 → 71 |
| 单前缀 | 5 → 8 | 1 → 1 | 78 → 82 |
| 65 条 glob | 5 → 16 | 1 → 1 | 72 → 75 |
| 65 条 Lua 模式 | 5 → 14 | 1 → 1 | 68 → 72 |

单次规模实验将等长的整数字面量联合逆序比较，计时排除构建联合的成本。数组有固定尾部字符串，其余元素为整数 1，计时从建好绑定图后的第一次动态下标读取开始。

| 输入 | 原耗时，毫秒 | 加预算后，毫秒 | 结果 |
| --- | ---: | ---: | --- |
| 联合 64 × 64 | 2 | 1 | 相容 |
| 联合 128 × 128 | 6 | 3 | 未确定 |
| 联合 512 × 512 | 92 | 3 | 未确定 |
| 联合 1,024 × 1,024 | 370 | 4 | 未确定 |
| 数组 512 项 | 2 | 2 | 包含尾部字符串 |
| 数组 1,024 项 | 5 | 1 | 动态读取未完成，固定下标精确 |
| 数组 4,096 项 | 23 | 2 | 动态读取未完成，固定下标精确 |

4,096 项数组动态读取前后的 Lua 堆增量从约 1,364 KiB 降至 97 KiB，包含未回收的临时分配。联合比较期间观察到的堆增量均不足 1 KiB。[预算测试](../../test/vm/budget.lua)覆盖提前确定、尾部匹配、复用比较上下文和查询顺序。

本仓库完整 `--check=.` 使用原有库挂载，修改前 444 个文件、零诊断，墙钟 20.83 秒。修改后 450 个文件、零诊断，墙钟 21.17 秒，进程 CPU 22.27 秒。峰值工作集按 75 毫秒间隔采集，约 262.0 MiB，按 4,267,743 字节项目源码计为 64.4 倍。分子含宿主、线程、标准库和外部库，分母只计项目源码。

### 编辑器配置复核（2026-12-21）

上表最初列出的 13 项悬浮、补全、行内提示和局部变量排除配置中，12 项已接入，包含改名后继续接受旧键的 `hover.maxTypes`。`hover.expandAlias` 已废弃，旧值不再影响展示。[补全导入](../../script/feature/module-import.lua)已接入 `completion.autoRequire` 和 `completion.requireFunction`。行为与默认值见[配置手册](../../doc/configuration.md#悬浮补全和提示)。

[兼容用例](../../test/config/compatibility.lua)覆盖客户端、启动配置、目录规则的旧名读取与新名优先。[生成用例](../../test/tools/configuration-cli.mjs)同时验证新建和更新设置清单，以及中英文目录配置 Schema。

### 隐藏无效设置（2026-12-21）

核对当前配置模板、服务端读取点和上层 V4 扩展清单。对照生成前后的清单，设置页减少以下十项，其余设置的定义不变。保留 `misc.parameters`、`misc.executablePath` 和三项 `addonManager` 客户端配置。

- 废弃并保留输入兼容的七项为 `type.checkTableShape`、`runtime.meta`、`runtime.plugin`、`runtime.pluginArgs`、`workspace.checkThirdParty`、`workspace.userThirdParty` 和 `docScriptPath`。
- `spell.dict`、`nameStyle.config` 暂未接入，不推荐也不标记为废弃。旧目录配置仍可写这些键，`spell` 与 `nameStyle` 不单独推荐空分类。
- [配置兼容测试](../../test/config/compatibility.lua)核对加载，[生成器测试](../../test/tools/configuration.lua)核对 Schema，[CLI 测试](../../test/tools/configuration-cli.mjs)核对新建和更新清单。扩展仓库使用 `npm run sync` 同步。
