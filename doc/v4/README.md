# LuaLS 4.0.0 破坏性变更与迁移

## 交给 AI 助手

在项目目录打开能读写本机文件的 AI 助手，按目标复制一段提示。使用未发布的本地源码时，把网址替换成本机的 `doc/v4/README.md` 路径。

**配置新环境**

```text
请帮我为当前工作区配置 LuaLS V4，参考 https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.md 和其中的配置指南。先确认编辑器、Lua 版本和依赖目录，保留已有设置，完成后验证服务能启动、补全和跳转能用。有问题请问我。
```

**从 V3 迁移**

```text
请帮我将当前工作区从 LuaLS V3 迁移到 V4，参考 https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.md 。先列出命中的变更，再更新启动路径、配置和诊断过滤器。只迁移确属标准库的旧类型名，保留项目自己的同名声明。遇到旧插件或无法等价迁移的行为请问我。完成后比较迁移前后的诊断并说明如何回退。
```

## 适用范围

从 3.19.4 升级的用户可以按下面的表检查项目。本文对应 4.0.0 预览代码，正式发布前还会核对扩展和各平台安装包。

**先让编辑器启动新程序，再迁移配置和诊断过滤器。** 需要新语法时，见[类型系统](type-system.md)和[配置指南](configuration.md)。

## 启动和工具

| 受影响的用法 | 4.0.0 的行为 | 迁移操作 |
| --- | --- | --- |
| 编辑器、脚本或容器直接启动 `lua-language-server` | Windows 包内为 `bin/luals.exe`，Linux、macOS 为 `bin/luals`。发布压缩包仍用 `lua-language-server-` 前缀 | 改启动路径、包装脚本和打包配方。解压到空目录，防止原路径仍启动旧程序。LSP 的 `serverInfo.name` 保持不变 |
| 用 `--configpath` 指向返回配置表的 Lua 脚本 | `--config-path` 读取 JSON 或 JSONC，不再执行配置脚本 | 先导出静态配置，再传入文件路径。推荐绝对路径，便于 CLI 和编辑器共用 |
| 依靠启动配置压过整个项目 | 启动配置逐项覆盖客户端基础设置，随后仍应用项目的目录配置和路径规则 | 把必须由项目决定的选项写入项目根 `.luarc.json`，检查子目录和路径规则 |
| 用 `--doc` 运行 `docScriptPath`，或直接解析旧导出结构 | 内置导出器根据 V4 声明生成 `doc.json` 和 `doc.md`，不加载旧自定义导出脚本 | 在新目录生成一次，核对下游读取的字段和链接。自定义步骤移到导出之后。`--doc-update` 仍可从文档读取项目路径 |
| 依赖旧版内部检查进程参数 | `--num-threads` 控制解析线程数，旧版 `--check-worker` 和 `--thread-id` 不再是分片入口 | 直接运行 `luals --check=<目录>`。CI 按 0 通过、1 发现诊断、2 命令或报告错误处理 |

复合选项推荐使用横线。`--checklevel`、`--check_format`、`--doc_update` 等旧拼写仍受支持，不需要全局替换。

## 工作区与扩展

| 受影响的用法 | 4.0.0 的行为 | 迁移操作 |
| --- | --- | --- |
| 在 VS Code 多根窗口中按文件夹设置 `Lua.*` | 客户端设置按窗口读取。目录配置可以区分项目 | 将文件夹差异放到各自的 `.luarc.json` 或 `.luarc.jsonc`。需要分开的项目可用 `workspace.folders` |
| 子目录中用新列表或空列表替换上层列表 | 数组默认继承、追加并去重。空数组保留上层内容 | 整表替换时以 `"- ..."` 起头。删除单项用 `"- 值"`。注意空格，见[数组示例](configuration.md#数组继承) |
| 只为某个文件或普通子目录更改 Lua 版本 | `runtime.version` 属于项目工作区，不能逐文件切换 | 拆分项目后在各项目根设版本，或从最外层根配置匹配子项目根 |
| 打开被项目忽略的文件，借此让它的全局声明对项目可见 | 这类文件使用独立的分析范围，打开文件不再把声明注入原项目 | 需要一起分析的文件应调整忽略规则，或作为共享源码或依赖库显式挂载 |
| 依赖内置 `meta/3rd`、`${3rd}`、自动识别或猜测 VS Code 安装目录 | 不再捆绑旧第三方库。服务端不按关键词自动启用 Addon，未取得根目录时也不猜本机存储路径 | 安装声明库后在 `workspace.library` 填写实际目录，或由客户端提供根目录并使用 `${addons}`。见 [Addon 接入](configuration.md#addon) |
| 使用 `runtime.plugin`、`runtime.pluginArgs`，或 Addon 携带的 `plugin.lua` | V4 保留配置输入，但不加载旧插件，不运行文档转换或 AST 钩子 | 仅补充 API 时提供声明文件。需要推导时评估元编程。依赖改写源文档的项目须另行预处理或暂留 V3，没有通用的一键替换 |

## 类型与诊断

| 受影响的用法 | 4.0.0 的行为 | 迁移操作 |
| --- | --- | --- |
| 把已有普通表传给要求某个类实例的接口 | 普通类检查类身份和继承。表构造时的上下文检查单独处理 | 只依赖字段的接口改用 `shape` 或表类型。需要类身份的接口保留原类，标明工厂返回类型。见[类型示例](type-system.md#类和普通表) |
| 注解直接引用标准库的 `stringlib`、`tablelib`、`mathlib`、`loadmode` 等旧名 | 标准库辅助类型收进 `Lua` 命名空间 | 分别改为 `Lua.StringLib`、`Lua.TableLib`、`Lua.MathLib`、`Lua.LoadMode`。仅改类型引用，运行时代码里的 `string`、`table`、`math` 无需改名 |
| 依靠 `type.checkTableShape` 或旧推断开关改变检查结果 | 类与表的规则由目标类型决定。`type.inferParamType`、`type.maxUnionVariants`、`type.inferTableSize` 不再调节推断 | 删掉过时开关，用显式注解固定对外契约 |
| CI、编辑器过滤器或脚本比较诊断 ID | 编译期错误带 `syntax-` 前缀，部分语义 ID 改名 | 外部消费者按新 ID 读取。语法旧名没有兼容映射，如 `expected-end` 改为 `syntax-expected-end` |
| 在配置或抑制注解中使用旧诊断组、已移除的 ID | 旧组设置保留兼容读取。`redundant-return` 已移除，失效的抑制注解可能引发 `unknown-diag-code` | 删除失效的抑制项。`redundant-return-value` 是另一条规则，仍有对应项。批量设置可用 `type-*` 等模式 |
| 依赖 `spell-check`、`name-style-check`、`codestyle-check` 的结果 | 本预览尚未接入这三项检查 | 若 CI 依赖这些检查，保留原检查流程。缺少报告不能算检查通过 |

### 预览版保留但尚未接入的设置

旧配置文件能够被读取，不保证每个选项都能改变编辑器行为。以下开关在本预览中没有对应的服务端控制逻辑。升级时请保留原配置副本，验收实际结果。

| 功能 | 暂时不能依赖的开关 |
| --- | --- |
| 悬浮 | `hover.enable`、`hover.viewString`、`hover.viewStringMax`、`hover.viewNumber`、`hover.previewFields`、`hover.enumsLimit`、`hover.expandAlias` |
| 补全和行内提示 | `completion.displayContext`、`completion.autoRequire`、`completion.showParams`、`hint.arrayIndex`、`hint.semicolon` |
| 诊断 | `diagnostics.unusedLocalExclude`、`spell.dict`、`nameStyle.config` |
| 第三方库和文档 | `workspace.checkThirdParty`、`workspace.userThirdParty`、`runtime.meta`、`docScriptPath` |

## 普通诊断 ID 对照

配置与诊断抑制注解可继续输入下列旧名。外部工具应使用当前输出名。此表对应[服务端兼容映射](../../script/config/compatibility.lua)，不涵盖统一加前缀的编译期错误。

| 旧 ID | 当前 ID |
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

## 升级后检查

1. 在编辑器的服务日志中确认实际启动路径，用同一个程序运行 `--version`，与安装根目录的 `VERSION` 核对。若输出 `<Unknown>`，检查是否遗漏了版本文件。
2. 从项目目录运行 `luals --check=. --check-format=json --check-out-path=check-v4.json`。对照原报告检查诊断 ID、范围和预期文件是否仍参与分析。
3. 从项目代码跳转到一个外部库声明，再打开一个被忽略的文件。确认声明可见范围符合预期。
4. 若项目共享配置，分别从每个子项目检查 Lua 版本、标准库提示和模块跳转。
