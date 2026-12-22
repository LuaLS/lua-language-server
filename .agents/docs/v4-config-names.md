# V4 配置命名盘点（2026-12-15）

[长期兼容规则](./v4-design.md#v4-命名与长期兼容)已确认。下文是改名建议，当前仍使用原键。表内省略 `Lua.` 前缀。

[LuaLS #1404](https://github.com/LuaLS/lua-language-server/issues/1404) 同时讨论了配置名、诊断 ID 和语法错误码。[维护者的回复](https://github.com/LuaLS/lua-language-server/issues/1404#issuecomment-1312447979)提到可以保持向后兼容。此次只核对配置部分，优先处理容易让用户填错值、误判适用范围的名称。

## 待核对的术语

2026-12-18 备忘。评估配置中的 `inline` 是否应改为 `inlay`。先核对扩展设置、生成的配置说明和翻译各自使用的名称。服务端[当前配置](../../script/config/template.lua#L381)为 `Lua.hint.*`，对应 [`textDocument/inlayHint`](../../script/language-server/capability/language-features/calls.lua#L57)。区分行内提示、行内补全和调试时的行内值。若涉及公开配置键改名，按长期兼容规则保留映射。本项尚未决定改名。

2026-12-22 服务端核对。[配置模板](../../script/config/template.lua#L383)中的公开键为 `Lua.hint.*`，[英文说明](../../locale/en-us/setting.lua#L63)已使用 “inlay hints”，[中文说明](../../locale/zh-cn/setting.lua#L63)为“行内提示”。[协议注册](../../script/language-server/capability/language-features/calls.lua#L91)使用 `textDocument/inlayHint`。这部分没有要从 `inline` 迁移的键。扩展中行内补全、调试行内值的用词另行核对。

## 建议优先讨论

| 现名 | 建议名 | 依据 |
| --- | --- | --- |
| `diagnostics.globalsRegex` | `diagnostics.globalNamePatterns` | [全局名检查](../../script/feature/diagnostic/providers/undefined-global.lua#L54)用 Lua 字符串模式。名称中的 Regex 容易让人套用正则表达式语法。说明中应明确写出 Lua 模式，保留现有匹配规则。 |
| `workspace.ignoreDir` | `workspace.ignorePatterns` | [工作区扫描](../../script/scope/load.lua#L74)把这些条目交给 gitignore 匹配器，文件和目录都能排除。 |
| `hint.setType` | `hint.localType` | [类型提示](../../script/feature/calls.lua#L142)分别处理局部声明和形参。与 `hint.paramType` 配对，避免让人期待每次重新赋值都显示提示。[旧文档](https://github.com/LuaLS/lua-language-server/blob/454e527de89dc6d7fa88a9f9a4373211a70461dd/doc/zh-cn/config.md#L1520)的范围更宽，若恢复赋值提示需重评。 |
| `diagnostics.neededFileStatus` | `diagnostics.fileStatus` | [按诊断 ID 指定检查范围](../../script/feature/diagnostic/define.lua#L368)，与 `groupFileStatus` 对应。保留原有取值、分组优先级、感叹号和[逐项继承](../../openspec/specs/diagnostic-configuration/spec.md#requirement-目录间的诊断映射按诊断-id-继承)。 |

## 结合当前行为取舍

- **模块搜索与库挂载。** [后续反馈](https://github.com/LuaLS/lua-language-server/issues/1404#issuecomment-1844776290)指出 `runtime.path` 与 `workspace.library` 容易混淆。前者用模板把[模块名解析为文件路径](../../script/scope/require-path.lua#L134)，可与 `runtime.pathStrict` 成对考虑 `runtime.requirePath` 和 `runtime.requirePathStrict`。后者[挂载外部依赖目录](../../script/scope/load.lua#L533)，和 `workspace.shared`、`workspace.folders` 分工明确，单改复数收益小。`completion.requireSeparator` 也参与实际模块查找，调整分组时可以一起评估 `runtime.requireSeparator`。
- **诊断开关。** [#1364](https://github.com/LuaLS/lua-language-server/issues/1364)讨论的合并或删除涉及行为。保留 `disable`、`severity`、`groupSeverity`、`groupFileStatus` 的独立含义。#1404 写作 `diagnostics.ignoreFiles`，当前键为 `diagnostics.ignoredFiles`。它与 `libraryFiles` 都有[启用、仅打开、禁用三种取值](../../script/config/template.lua#L313)，建议保留，避免改成像布尔开关的动词。提案里的拼写不能单独证明旧版本曾接受它。
- **协议过滤。** `diagnostics.enableScheme` 可考虑 `diagnostics.enabledSchemes`，表示允许诊断的 URI 协议列表。[旧文档](https://github.com/LuaLS/lua-language-server/blob/454e527de89dc6d7fa88a9f9a4373211a70461dd/doc/zh-cn/config.md#L361)的 `diagnostics.disableScheme` 列出排除项，旧模板默认排除 `git`，当前模板默认仅允许 `file`。直接把旧数组改名会反转含义。历史迁移需单独评估，见提交 `783e54c36`、`5cb5c38da` 和[当前过滤逻辑](../../script/feature/diagnostic/init.lua#L71)。
- **工作区调度。** `diagnostics.workspaceDelay` 可考虑 `workspaceDelayMs`，保留工作区范围和[负值控制调度](../../script/feature/diagnostic/scope.lua#L35)的语义。`workspaceRate` 按百分比[调整文件间等待](../../script/feature/diagnostic/scope.lua#L118)，文档需说明它不能保证固定的 CPU 占用率。
- **输入时格式化。** `typeFormat.config` 可考虑 `format.onType`，与 `format.defaultConfig` 放在一起，减少对“类型格式化”的误解。[当前入口](../../script/language-server/capability/language-features/formatting.lua#L53)在输入换行时使用它。

## 先核对功能，再定名

- 依据[旧配置说明](https://github.com/LuaLS/lua-language-server/blob/454e527de89dc6d7fa88a9f9a4373211a70461dd/doc/zh-cn/config.md#L71)，`completion.displayContext` 控制预览行数，`hover.enumsLimit` 控制显示的类型数量，`hover.previewFields` 控制预览字段数。恢复相同语义时可考虑 `completion.previewLines`、`hover.maxTypes`、`hover.maxFields`。只把 preview 换成 peek 仍看不出值是数量。
- [预加载限制](https://github.com/LuaLS/lua-language-server/blob/454e527de89dc6d7fa88a9f9a4373211a70461dd/doc/zh-cn/config.md#L2243)中 `workspace.maxPreload` 是文件数，`workspace.preloadFileSize` 是单文件大小。建议保留预加载范围，如 `maxPreloadFiles`。大小限制需先核对实际单位，避免误解为所有打开文件的硬上限。
- `workspace.checkThirdParty` 描述检测与应用策略，`workspace.userThirdParty` 提供配置目录。参考 [#1384](https://github.com/LuaLS/lua-language-server/issues/1384) 和[独立库的反例](https://github.com/LuaLS/lua-language-server/issues/1404#issuecomment-1201421006)，可考虑 `thirdPartyPolicy` 和 `thirdPartyConfigDirs`。改名时新旧键都要纳入[工作区信任检查](./v4-tasks.md#第三方库配置的工作区信任)。
- `doc.regengine` 的枚举是 `glob` 和 `lua`，可考虑 `doc.patternSyntax`。`addonRepositoryPath` 和 `addonManager.repositoryPath` 名称相近，核对客户端的实际用途后再判断能否兼容。
- [稳定推断](./v4-design.md#稳定推断统一启用)已废弃 `type.inferParamType`。其他类型项需区分[诊断严格度和推断预算](./v4-design.md#类型检查严格度与推断)。[插件系统暂缓](./v4-handoff-2026-12-15.md#L26)，保留模板项不代表恢复插件加载。#1404 提及的 `runtime.special` 已[废弃](./v4-design.md#自定义函数的调用行为)，不为它新增别名。

## 模板覆盖范围

以下为当时的直接引用统计。最新的[配置使用盘点](./v4-config-usage.md)另行核对了动态取键、兼容层和生成清单。

以 `51213181a` 的[服务端模板](../../script/config/template.lua#L211)为准，共 94 项。逐项在 `script/` 其余受 Git 管理的 Lua 文件中查找带引号的完整键名，54 项有直接引用，40 项未找到。这里的引用包括配置处理和特性读取。动态组装的键、客户端使用和功能是否完整需要另行核实。未命中不能作为删除依据。编辑器提供的 `files.*`、`editor.*` 不在 LuaLS 改名范围内。

| 分组 | 有直接引用 | 未找到直接引用 |
| --- | --- | --- |
| `runtime` | `version`、`path`、`pathStrict`、`unicodeName`、`nonstandardSymbol`、`fileEncoding`、`builtin` | `meta`、`plugin`、`pluginArgs` |
| `diagnostics` | `enable`、`globals`、`globalsRegex`、`disable`、`severity`、`neededFileStatus`、`groupSeverity`、`groupFileStatus`、`enableScheme`、`workspaceEvent`、`workspaceDelay`、`workspaceRate`、`libraryFiles`、`ignoredFiles` | `unusedLocalExclude` |
| `workspace` | `ignoreDir`、`ignoreSubmodules`、`useGitIgnore`、`library`、`shared`、`folders` | `maxPreload`、`preloadFileSize`、`checkThirdParty`、`userThirdParty` |
| `completion` | `enable`、`callSnippet`、`keywordSnippet`、`workspaceWord`、`showWord`、`requireSeparator`、`postfix` | `displayContext`、`autoRequire`、`showParams` |
| `signatureHelp` | `enable` | — |
| `hover` | — | `enable`、`viewString`、`viewStringMax`、`viewNumber`、`previewFields`、`enumsLimit`、`expandAlias` |
| `semantic` | `enable`、`variable`、`annotation`、`keyword` | — |
| `hint` | `enable`、`paramType`、`setType`、`paramName`、`await`、`awaitPropagate` | `arrayIndex`、`semicolon` |
| `window` | `statusBar`、`progressBar` | — |
| `codeLens` | `enable`、`metaprogram` | — |
| `format` | `enable`、`defaultConfig` | — |
| `typeFormat` | `config` | — |
| `spell` | — | `dict` |
| `nameStyle` | — | `config` |
| `misc` | — | `parameters`、`executablePath` |
| `language` | `fixIndent`、`completeAnnotation` | — |
| `type` | — | `castNumberToInteger`、`weakUnionCheck`、`maxUnionVariants`、`weakNilCheck`、`inferParamType`、`checkTableShape`、`inferTableSize` |
| `doc` | — | `privateName`、`protectedName`、`packageName`、`regengine` |
| 根级 | — | `docScriptPath`、`addonRepositoryPath` |
| `addonManager` | — | `enable`、`repositoryPath`、`repositoryBranch` |

## 已实施的诊断 ID 迁移

以下为 2026-12-16 的现行[兼容映射](../../script/config/compatibility.lua)。旧普通诊断名仍可用于配置和抑制，补全、快速修复与协议输出采用现名。编译期错误统一使用 `syntax-`，不兼容旧的语法错误码。已移除的 `redundant-return` 不再参与检查。

`diagnostics.disable`、`diagnostics.severity` 和 `diagnostics.neededFileStatus` 支持星号通配。先按配置来源选取命中层，同层精确 ID 优先，多个模式按非星号字符数降序、模式字典序升序选择。旧分组输入按[原成员表](../../script/config/diagnostic.lua)兼容。源码注解省略名称时保留编译期错误，显式 `*` 包含编译期错误。

| 旧 ID | 现 ID |
| --- | --- |
| `assign-type-mismatch` | `type-assign-mismatch` |
| `param-type-mismatch` | `type-param-mismatch` |
| `return-type-mismatch` | `type-return-mismatch` |
| `cast-type-mismatch` | `type-cast-mismatch` |
| `cast-local-type` | `type-cast-local` |
| `undefined-field` | `type-undefined-field` |
| `need-check-nil` | `type-need-check-nil` |
| `inject-field` | `type-inject-field` |
| `missing-fields` | `type-missing-fields` |
| `missing-return-value` | `type-missing-return-value` |
| `redundant-return-value` | `type-redundant-return-value` |
| `duplicate-doc-param` | `doc-duplicate-param` |
| `duplicate-doc-field` | `doc-duplicate-field` |
| `duplicate-doc-alias` | `doc-duplicate-alias` |
| `undefined-doc-name` | `doc-undefined-name` |
| `undefined-doc-class` | `doc-undefined-class` |
| `undefined-doc-param` | `doc-undefined-param` |
| `circle-doc-class` | `doc-circle-class` |
| `incomplete-signature-doc` | `doc-incomplete-signature` |
| `missing-global-doc` | `doc-missing-global` |
| `unknown-cast-variable` | `doc-unknown-cast-variable` |
| `unknown-operator` | `doc-unknown-operator` |
| `invalid-operator` | `doc-invalid-operator` |
| `invalid-format-tag` | `doc-invalid-format-tag` |
| `invalid-format` | `type-invalid-format` |
| `missing-local-export-doc` | `doc-missing-local-export` |
| `no-unknown` | `cannot-infer-type` |
| `code-after-break` | `unreachable-code` |
