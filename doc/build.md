# 构建与测试 LuaLS

[文档目录](README.md) · [安装预编译版本](../README.md#install) · [命令行参考](cli.md) · [English](build.en.md)

第一次从源码构建 LuaLS，可以从下面的[准备工作](#准备工作)开始。已经构建过，只改了 Lua 脚本，可以直接[运行测试](#运行测试)。

## 咒语

```text
请帮我从源码构建 LuaLS V4，参考 https://github.com/LuaLS/lua-language-server/blob/main/doc/build.md ，构建后运行测试，告诉我测试结果和可执行文件的位置。有问题请问我。
```

## 准备工作

下面的命令都在仓库根目录执行。

构建脚本会用到 Git 和 Ninja。各平台还需要准备以下编译工具。

| 系统 | 编译工具 |
| --- | --- |
| Windows | Visual Studio，安装时勾选「使用 C++ 的桌面开发」 |
| Linux | GCC 和 G++ |
| macOS | Xcode 命令行工具 |

在 Windows ARM64 设备上，请同时安装 Visual Studio 的 MSVC ARM64 编译工具。已安装 LuaMake 后，可在仓库根目录运行 `luamake -platform win32-arm64` 构建原生宿主。

## 构建 Lua 宿主

LuaLS 用自己的 Lua 宿主运行服务端脚本。构建脚本会初始化 Git 子模块，编译仓库自带的 [LuaMake](https://github.com/actboy168/luamake)，再构建宿主并运行 bee.lua 和 LuaLS 的测试。

⚠️ Windows 下，[构建脚本](../make.bat)会在需要时把仓库里的 `3rd\luamake` 目录加入当前用户的 `PATH`。

| 系统 | 首次构建 | 查看构建出的版本 |
| --- | --- | --- |
| Windows | `.\make.bat` | `.\bin\luals.exe --version` |
| Linux 和 macOS | [`./make.sh`](../make.sh) | `./bin/luals --version` |

💡 如果已经可以在终端直接运行 `luamake`，也可以用下面两条命令构建。

```sh
git submodule update --init --recursive
luamake
```

## 运行测试

要用 LuaMake 按需构建并运行 bee.lua 和 LuaLS 两套测试，在仓库根目录执行 `luamake unit-test`。这是 [LuaLS 的默认构建目标](../make.lua)。`luamake test` 是 LuaMake 自带的命令，会用它自己的 Lua 环境运行 `test.lua`，可能找不到 LuaLS 的模块。

用 `--test` 运行全部已启用的 LuaLS 测试。想单独测试某个模块，可以在后面加上测试套件名。

| 想测试什么 | Windows | Linux 和 macOS |
| --- | --- | --- |
| 全部 | `.\bin\luals.exe --test` | `./bin/luals --test` |
| 虚拟机 | `.\bin\luals.exe --test vm` | `./bin/luals --test vm` |

测试[命令行和编辑器会话](cli.md#复用工作区)时，先安装 Node.js，再执行下面的命令。

```sh
node test/tools/session.mjs
```

### 写第一个回归测试

先把问题缩成一个能复现的例子，放在同类测试旁边。例如，[悬浮测试](../test/feature/hover.lua)里有这样一个用例。

```lua
TEST_HOVER([[
local <?x?> = 1
]], 'local x: 1')
```

[`TEST_HOVER`](../test/feature/init.lua) 会去掉 `<?` 和 `?>`，在标记的位置请求悬浮。第二个参数是字符串时，它只比对第一条标签。要检查说明文字，可以像[候选说明测试](../test/feature/hover/choices.lua)那样传入回调，检查 `result.value`。

| 步骤 | Windows | Linux 和 macOS |
| --- | --- | --- |
| 悬浮测试 | `.\bin\luals.exe --test feature.hover` | `./bin/luals --test feature.hover` |
| 候选说明测试及其父模块 | `.\bin\luals.exe --test feature.hover.choices` | `./bin/luals --test feature.hover.choices` |

先确认新用例能复现问题，再修改实现，重跑同一套测试。提交前再跑一次完整的 `--test`。

如果新建了测试文件，在所属模块里用 `test.require` 注册它。可以从[测试入口](../test.lua)沿注册关系找到[功能测试入口](../test/feature/init.lua)。运行命令时省略模块名开头的 `test.`。

## 性能选项

### Lua 5.5 性能补丁

[默认构建](../make.lua)会根据平台和构建模式选择优化。补丁应用在构建目录里的源码副本上。

| 构建方式 | 启用的优化 |
| --- | --- |
| Windows x64 发布版 | [Lua 5.5 性能补丁](../make/lua55-perf.patch)和[小对象池](../make/lua55-pool.patch) |
| Linux 和 macOS x64 发布版 | Lua 5.5 性能补丁 |
| 调试版、启用 AddressSanitizer 的构建或其他架构 | 跳过这两项优化 |

要关闭这两项优化，给 LuaMake 加上 `-noperf`。

```sh
luamake -noperf
```

### 使用 PGO 构建 Windows x64 版本

使用 MSVC 时，可以让编译器根据运行测试时采集的数据优化宿主。在 PowerShell 中运行 [PGO 脚本](../make/pgo.ps1)。

```powershell
pwsh -File ./make/pgo.ps1
```

脚本先运行 VM 测试采集数据，再重新编译并运行全部 LuaLS 测试。通过后，`bin/` 目录里会多出一个 `luals-pgo.exe`，可以和原来的 `luals.exe` 对比。

💡 脚本默认使用仓库自带的 LuaMake，也可以用 `-LuaMake` 指定其他 LuaMake 可执行文件的路径。

## 生成编辑器设置和配置 Schema

修改配置项后，可以用 `--build-config` 生成 VS Code 设置、译文和[目录配置](configuration.md#从一份目录配置开始)使用的 JSON Schema。

| Windows | Linux 和 macOS |
| --- | --- |
| `.\bin\luals.exe --build-config` | `./bin/luals --build-config` |

默认生成的文件位于 `tmp/config/`。

| 文件 | 内容 |
| --- | --- |
| `package.json` | VS Code 扩展的配置项 |
| `package.nls.json`、`package.nls.zh-cn.json` | 英文和简体中文说明 |
| `luarc.schema.json`、`luarc.zh-cn.schema.json` | 用于校验 `.luarc.json` 和 `.luarc.jsonc` 的英文和简体中文 Schema |

⚠️ 用 `--build-config=<目录>` 指定已有的扩展目录时，会[原地更新扩展清单和译文](../tools/README.md)。提交前请检查改动。
