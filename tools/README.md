# 生成 LuaLS 配置

使用语言服务的命令行入口生成扩展设置与目录配置 Schema。以下示例在 server 仓库根目录执行。

```powershell
bin\luals.exe --build-config
```

默认输出到当前目录下的 `tmp/config/`。可用 `--build-config=tmp/extension` 或 `--build-config "tmp/my extension"` 指定输出目录。目标目录中已有的扩展清单和译文会原地更新，建议运行后检查差异。生成成功退出码为 0，参数错误、清单解析失败或无法写入时返回非零退出码。用 `--build-config --help` 查看用法。

仓库内的 `tools/build-config.lua` 和 `tools/configuration.lua` 保留原调用方式，与 CLI 共用[生成逻辑](../script/cli/build-config.lua)。

| 产物 | 用途 |
| --- | --- |
| `package.json` | 生成或更新 `contributes.configuration` 下的 Lua 设置。已有的配置分组、其他设置及命令会保留。空目录中只生成配置部分，不能单独用于打包扩展。 |
| `package.nls.json`、`package.nls.zh-cn.json` | 默认英文和简体中文的设置说明，保留扩展其余译文。 |
| `luarc.schema.json`、`luarc.zh-cn.schema.json` | 用于 `.luarc.json` 和 `.luarc.jsonc` 的英文和简体中文 Schema。可以通过 `$schema` 引用其中一份。 |

VS Code 的 Lua 设置统一使用 `window` 作用域。各项目或目录的差异写进目录配置。只有根配置可以用 `workspace.folders` 划分工作区。Schema 支持嵌套键、点分键、路径规则、数组继承操作及用 `null` 撤销映射项。目录与项目根的实际归属由服务端判断。

配置的类型、枚举和默认值来自[配置模板](../script/config/template.lua)。说明来自[英文](../locale/en-us/setting.lua)和[简体中文](../locale/zh-cn/setting.lua)资源。配置改名时维护[兼容映射](../script/config/compatibility.lua)。修改后运行 `bin\luals.exe --test tools.configuration` 和 `node test/tools/configuration-cli.mjs`，再执行生成命令。

## 构建 Addon 声明包

[打包脚本](package-addons.py) 使用 Python 3 标准库，读取已展开的声明目录。每个包至少包含 `config.json` 和 `library/`。正式构建使用 [LLS-Addons](https://github.com/LuaLS/LLS-Addons) 迁移后的目录及配套 `v4/manifest.json`，以便核对内容摘要和直接依赖。发布前逐包核对转载许可、署名、生成来源和直接依赖。正式发布只使用放行项的清单和文件。首批[许可核对表](../.agents/docs/v4-addon-licenses.md)记录了取舍，已发布源码可以按[标签内的说明](https://github.com/LuaLS/LLS-Addons/blob/v4-addons-1/v4/README.md)重建。不要将这个目录当作 Lua 运行时包仓库。

```sh
python tools/package-addons.py --source tmp/expanded --manifest tmp/approved/manifest.json --output tmp/release --release v4-addons-N --minimum 4.0.7
```

输出包括 `index.json` 和以包名命名的 ZIP 附件。打包只收集声明、清单、可选声明目录和包根的说明与许可文件。Penlight 的 36 个可选全局模块在打包时独立存放。回放配置、插件和其他工程文件不进入附件。

- `--release` 与 GitHub Release 的标签相同。附件发布到 `LuaLS/LLS-Addons`，最新正式 Release 的 `index.json` 是刷新入口。已发布的标签和附件保持不变。
- 后续构建用 `--previous path/to/index.json` 携带已发布的历史。`--minimum` 表示这批声明要求的最低 LuaLS 版本。可只给 `--source` 放入本批要调整的包。未提供的包保留原记录。内容和最低版本相同时沿用原修订和下载位置。
- 轻量版使用配套的 `script/addon/index.json`。全量版在干净的服务器暂存目录准备好 `VERSION`、可执行文件和脚本后，用以下命令装入对应声明。历史附件可放在 `tmp/release/<原发布标签>/<包名>.zip`，脚本会校验 SHA-256。每包最多选取一个兼容修订。

```sh
python tools/package-addons.py --output tmp/release --bundle tmp/staging
```

默认只使用本地缓存。服务端发布工作流把对应提交的 `script/addon/index.json` 复制到缓存根目录，再加 `--download` 补齐缺失的官方归档。下载地址由索引内的批次和包名确定，写入缓存前核对大小和 SHA-256。两份服务端压缩包共用提交中的目录和搜索数据，全量版额外包含 `addons/`。

用户只需要 [`luals addon install`](../doc/cli.md#管理声明包)。构建时的 `--bundle` 是维护者工具参数。全量版随附的归档在安装目录的 `addons/` 下，按需展开。可用环境变量 `LUALS_ADDON_DIR` 为测试进程选择独立的共享安装目录。此变量不影响随附文件和官方下载地址。

### 声明包清单

`dependencies` 列出直接依赖的包名。`settings` 提供项目可覆盖的分析设置，支持路径规则。原有 `Lua.workspace.library` 中的 `${addons}/<包名>/library` 会识别为直接依赖。其他项目库路径应写入项目自己的配置。`features` 中每项都声明类型和默认值。

```json
{
  "dependencies": ["luafilesystem"],
  "settings": { "Lua.runtime.version": "Lua 5.4" },
  "features": {
    "globals": {
      "type": "boolean",
      "default": false,
      "library": ["features/globals"]
    },
    "realm": {
      "type": "enum",
      "default": "server",
      "values": ["client", "server"],
      "cases": {
        "client": { "library": ["features/client"] },
        "server": { "settings": { "Lua.diagnostics.globals": ["Server"] } }
      }
    },
    "api": {
      "type": "string",
      "default": "2.0",
      "setting": "Lua.runtime.libraryVersions.game"
    },
    "limit": {
      "type": "number",
      "default": 500,
      "setting": "Lua.workspace.preloadFileSize"
    }
  }
}
```

`library` 为相对于包根的目录数组，基础目录默认为 `["library"]`。布尔选项上的 `library` 和 `settings` 在开启时生效。`cases` 按选中的布尔或枚举值贡献预先声明的目录与设置。字符串和数字通过 `setting` 映射到固定的分析设置，沿用目标设置的校验和转换，不拼接文件路径，也不执行输入。

### 验收命令

```sh
bin/luals --test project.addon-manager
node test/tools/addon.mjs
node test/tools/addon-lsp.mjs
```

第一组核对索引选择、解压、直接依赖和项目配置层。第二组在隔离目录回放官方索引和多个批次的附件，覆盖离线、并发占用、配置编辑与失败保护。第三组启动真实 stdio 语言服务，验证多项目、缺包提示、定义跳转和动态撤回。Windows 使用 `bin\luals.exe`。
