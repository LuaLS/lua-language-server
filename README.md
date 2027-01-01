# Lua Language Server

[![Build on main](https://github.com/LuaLS/lua-language-server/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/LuaLS/lua-language-server/actions/workflows/build.yml?query=branch%3Amain)
[![Stable release](https://img.shields.io/github/v/release/LuaLS/lua-language-server?label=stable)](https://github.com/LuaLS/lua-language-server/releases/latest)
[![Preview release](https://img.shields.io/github/v/release/LuaLS/lua-language-server?include_prereleases&filter=*-preview&label=preview)](https://github.com/LuaLS/lua-language-server/releases)
[![GitHub downloads](https://img.shields.io/github/downloads/LuaLS/lua-language-server/total?label=GitHub%20downloads)](https://github.com/LuaLS/lua-language-server/releases)

LuaLS brings code completion, type checking, navigation and refactoring to Lua projects in VS Code, Neovim and other [LSP editors](https://microsoft.github.io/language-server-protocol/implementors/tools/). It supports Lua 5.1 through 5.5 and LuaJIT.

**[V3 stable](https://luals.github.io/)** · **[V4 preview guide](doc/README.en.md)** · **[V4 中文手册](doc/README.md)** · [Changelog](changelog.md)

## Install

| Setup | V3 stable | V4 preview |
| --- | --- | --- |
| VS Code | Install the [Lua extension](https://marketplace.visualstudio.com/items?itemName=sumneko.lua). | In VS Code, find `sumneko.lua` in Extensions. Open the **Install** dropdown and select [Install Pre-Release Version](https://code.visualstudio.com/docs/configure/extensions/extension-marketplace#_install-a-pre-release-extension-version). |
| Neovim and other editors | Follow the [V3 setup instructions](https://luals.github.io/#install) or download the [stable server](https://github.com/LuaLS/lua-language-server/releases/latest). | Download the [standalone pre-release](https://github.com/LuaLS/lua-language-server/releases) for your OS and CPU. |
| Existing projects | [V3 wiki](https://luals.github.io/wiki/) · [FAQ](https://luals.github.io/wiki/faq/) | [Migration guide](doc/migration.en.md) · [Preview limits](doc/migration.en.md#preview-limits) |

### Standalone previews

1. Choose the regular archive for on-demand downloads or `-full.zip` / `-full.tar.gz` for offline declarations. VS Code users can also install a [full VSIX](https://github.com/LuaLS/vscode-lua/releases).
2. Extract the entire archive into a new directory. Keep your V3 installation if you plan to switch back.
3. Point your editor at `bin/luals.exe` on Windows or `bin/luals` on Linux and macOS. V4 renames the executable from `lua-language-server` to `luals`. Editors use [LSP over stdio](doc/cli.en.md#lsp-connections). Running `luals` in a terminal starts [interactive mode](doc/cli.en.md#interactive-mode).

## Try V4

Open a folder in your editor and save this example as `main.lua`.

```lua
---@param mode 'fast' | 'safe'
local function start(mode)
    print(mode)
end

start('safe')
```

Delete `safe` on the last line and request completion between the quotes. LuaLS suggests `fast` and `safe`. Enter `slow` to see a type mismatch. Use **Go to Definition** on `start` to see which values the parameter accepts.

### Command line

Add the standalone server's `bin` directory to your `PATH` or use the full path to the executable. Run these commands from your project directory.

```sh
luals version
luals check .
luals check . --json
```

`check` reads saved files. By default it reports errors and warnings. The exit code is `0` for a clean check, `1` for findings and `2` if the check failed. Use [CLI sessions](doc/cli.en.md#reuse-a-workspace) to query completions, definitions and references without reloading the project.

### Declaration packages

Use **Lua: Manage Declaration Packages…** in VS Code or the [Addon CLI](doc/cli.en.md#manage-declaration-packages) to give LuaLS the types and API signatures of libraries you use.

```sh
luals addon search penlight
luals addon install penlight
luals addon list
```

Installing Penlight adds it to `workspace.addons` and brings in the LuaFileSystem declarations. Install the runtime libraries separately. Teammates can run `luals addon install` to restore missing packages. With a full build, add `--offline` to install from the bundled archives.

## Features

- **Edit and navigate** with completion, hover, Go to Definition, Find All References, rename and formatting.
- **Catch syntax and type errors** with [configurable diagnostics](doc/configuration.en.md#diagnostics). In hover text, `~` marks an [type guess](doc/types/README.en.md#type-guesses).
- **Describe APIs** with [LuaCats annotations](doc/types/README.en.md#annotation-reference), [generics and utility types](doc/types/generic.en.md) and [metaprogramming](doc/types/metaprogramming.en.md).
- **Configure a project** in [`.luarc.json`](doc/configuration.en.md#first-steps). Use [virtual workspaces](doc/configuration.en.md#virtual-workspaces) to give a client and server separate globals, libraries and Lua versions in one editor window.
- **Generate API documentation** in Markdown and JSON with [`luals --doc`](doc/cli.en.md#documentation-syntax-trees-and-developer-tools).

## Contributing

[Build and test LuaLS](doc/build.en.md) · [构建与测试](doc/build.md) · [Report an issue or request a feature](https://github.com/LuaLS/lua-language-server/issues) · [Discussions](https://github.com/LuaLS/lua-language-server/discussions) · [Pull requests](https://github.com/LuaLS/lua-language-server/pulls)

V4 supports [English, Simplified Chinese, Traditional Chinese, Japanese, Latin American Spanish and Brazilian Portuguese](locale/). [Contribute translations in your own language](locale/README.md). See the [translation history](https://github.com/LuaLS/lua-language-server/commits/main/locale).

The community also provides an [asdf plugin](https://github.com/bellini666/asdf-lua-language-server).

## Privacy

LuaLS removed opt-in telemetry in version 3.6.5. See the [privacy policy](https://luals.github.io/privacy#language-server).

## Contributors

[![LuaLS contributors](https://contrib.rocks/image?repo=LuaLS/lua-language-server)](https://github.com/LuaLS/lua-language-server/graphs/contributors)

## Credits

LuaLS and its development tools use the following projects.

* [bee.lua](https://github.com/actboy168/bee.lua)
* [ltask](https://github.com/cloudwu/ltask) for the standalone [cross-project scheduling experiment](.agents/docs/v4-trial-2026-12-16.md#跨项目语义并行实验)
* [luamake](https://github.com/actboy168/luamake)
* [Zig](https://ziglang.org/) via [ziglang](https://pypi.org/project/ziglang/) for Linux release builds, including the [LLVM runtimes](https://github.com/llvm/llvm-project) and [musl](https://musl.libc.org/) for static builds
* [curl](https://curl.se/) for downloading declaration packages
* [Python](https://www.python.org/) for building declaration packages
* [LPegLabel](https://github.com/sqmedeiros/lpeglabel)
* [LuaParser](https://github.com/LuaLS/LuaParser)
* [Tracy](https://github.com/wolfpld/tracy) for optional performance profiling
* [ScreenToGif](https://github.com/NickeManarin/ScreenToGif)
* [vscode-languageclient](https://github.com/microsoft/vscode-languageserver-node)
* [lua.tmbundle](https://github.com/textmate/lua.tmbundle)
* [EmmyLua](https://emmylua.github.io)
* [lua-glob](https://github.com/sumneko/lua-glob)
* [utility](https://github.com/sumneko/utility)
* [vscode-lua-doc](https://github.com/LuaLS/vscode-lua-doc)
* [json.lua](https://github.com/actboy168/json.lua)
* [yyjson](https://github.com/ibireme/yyjson)
* [EmmyLuaCodeStyle](https://github.com/CppCXY/EmmyLuaCodeStyle)
* [DeepSeek API](https://api-docs.deepseek.com/) for translating GitHub issues and comments
* [DeepSeek Code Review](https://github.com/hustcer/deepseek-review) for pull requests
* [inspect.lua](https://github.com/kikito/inspect.lua)
