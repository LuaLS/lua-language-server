# 生成 LuaLS 配置

使用语言服务的命令行入口生成扩展设置与目录配置 Schema。以下示例在 server 仓库根目录执行。

```powershell
bin\lua-language-server.exe --build-config
```

默认输出到当前目录下的 `tmp/config/`。可用 `--build-config=tmp/extension` 或 `--build-config "tmp/my extension"` 指定输出目录。目标目录中已有的扩展清单和译文会原地更新，建议运行后检查差异。生成成功退出码为 0，参数错误、清单解析失败或无法写入时返回非零退出码。用 `--build-config --help` 查看用法。

仓库内的 `tools/build-config.lua` 和 `tools/configuration.lua` 保留原调用方式，与 CLI 共用[生成逻辑](../script/cli/build-config.lua)。

| 产物 | 用途 |
| --- | --- |
| `package.json` | 生成或更新 `contributes.configuration` 下的 Lua 设置。已有的配置分组、其他设置及命令会保留。空目录中只生成配置部分，不能单独用于打包扩展。 |
| `package.nls.json`、`package.nls.zh-cn.json` | 默认英文和简体中文的设置说明，保留扩展其余译文。 |
| `luarc.schema.json`、`luarc.zh-cn.schema.json` | 用于 `.luarc.json` 和 `.luarc.jsonc` 的英文和简体中文 Schema。可以通过 `$schema` 引用其中一份。 |

VS Code 的 Lua 设置统一使用 `window` 作用域。各项目或目录的差异写进目录配置。只有根配置可以用 `workspace.folders` 划分工作区。Schema 支持嵌套键、点分键、路径规则、数组继承操作及用 `null` 撤销映射项。目录与项目根的实际归属由服务端判断。

配置的类型、枚举和默认值来自[配置模板](../script/config/template.lua)。说明来自[英文](../locale/en-us/setting.lua)和[简体中文](../locale/zh-cn/setting.lua)资源。配置改名时维护[兼容映射](../script/config/compatibility.lua)。修改后运行 `bin\lua-language-server.exe --test tools.configuration` 和 `node test/tools/configuration-cli.mjs`，再执行生成命令。
