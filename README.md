# lua-language-server

![build](https://img.shields.io/github/actions/workflow/status/LuaLS/lua-language-server/.github%2Fworkflows%2Fbuild.yml)
![Version (including pre-releases)](https://img.shields.io/visual-studio-marketplace/v/sumneko.lua)
![Installs](https://img.shields.io/visual-studio-marketplace/i/sumneko.lua)
![Downloads](https://img.shields.io/visual-studio-marketplace/d/sumneko.lua)


***Lua development just got a whole lot better*** 🧠

The Lua language server provides various language features for Lua to make development easier and faster. With nearly a million installs in Visual Studio Code, it is the most popular extension for Lua language support.

**4.0.0 preview** · [Setup and migration](doc/README.en.md) · [Configuration](doc/configuration.en.md) · [Type system](doc/type-system.en.md) · [Metaprogramming](doc/metaprogramming.en.md) · [中文手册](doc/README.md)

The [website](https://luals.github.io) documents the 3.x release. Check the preview guides above for changes in 4.0.0.

## Features

- ⚙️ Supports `Lua 5.5`, `Lua 5.4`, `Lua 5.3`, `Lua 5.2`, `Lua 5.1`, and `LuaJIT`
- 📄 Over 20 supported [annotations](https://luals.github.io/wiki/annotations/) for documenting your code
- ↪ Go to definition
- 🦺 Dynamic [type checking](https://luals.github.io/wiki/type-checking/)
- 🔍 Find references
- ⚠️ [Diagnostics/Warnings](https://luals.github.io/wiki/diagnostics/)
- 🕵️ [Syntax checking](https://luals.github.io/wiki/syntax-errors/)
- 📝 Element renaming
- 🗨️ Hover to view details on variables, functions, and more
- 🖊️ Autocompletion
- 📚 Support for [libraries](https://luals.github.io/wiki/settings/#workspacelibrary)
- 💅 [Code formatting](https://luals.github.io/wiki/formatter/)
- 🧰 [Generic types and utility types](doc/type-system.en.md)
- 📖 [Documentation Generation](https://luals.github.io/wiki/export-docs/)

## Install
The language server can be installed for use in Visual Studio Code, NeoVim, and any [other clients](https://microsoft.github.io/language-server-protocol/implementors/tools/) that support the [Language Server Protocol](https://microsoft.github.io/language-server-protocol/).

See [installation instructions on our website](https://luals.github.io/#install).

[![Install in VS Code](https://img.shields.io/badge/VS%20Code-Install-blue?style=for-the-badge&logo=visualstudiocode "Install in VS Code")](https://luals.github.io/#vscode-install)
[![Install for NeoVim](https://img.shields.io/badge/NeoVim-Install-blue?style=for-the-badge&logo=neovim "Install for NeoVim")](https://luals.github.io/#neovim-install)
[![Other](https://img.shields.io/badge/Other-Install-blue?style=for-the-badge&logo=windowsterminal "Install for command line")](https://luals.github.io/#other-install)

### Standalone previews

Download a **Pre-release** from [LuaLS releases](https://github.com/LuaLS/lua-language-server/releases). Choose the ZIP for Windows or the tar.gz for Linux and macOS. The regular archive downloads declaration packages on demand. Choose the archive ending in `-full.zip` or `-full.tar.gz` to install declarations offline.

Extract the entire archive into a new directory. Point your editor at `bin/luals.exe` on Windows or `bin/luals` on Linux and macOS. See the [V4 migration guide](doc/README.en.md) before switching projects. The [latest stable release](https://github.com/LuaLS/lua-language-server/releases/latest) remains available separately.

### Building the Lua host

Run `luamake` from the repository root with submodules initialized. Release builds for x64 on Windows, Linux and macOS apply the [Lua 5.5 performance patch](make/lua55-perf.patch) to a build-local source copy. Windows x64 also uses a [small allocation pool](make/lua55-pool.patch). Run `luamake -noperf` to disable both optimizations. Debug builds, AddressSanitizer builds and other architectures skip them automatically.

For an optional profile-guided build on Windows x64 with MSVC, run `pwsh -File ./make/pgo.ps1`. The script uses the bundled LuaMake by default. Pass `-LuaMake` to select another executable. It trains on the VM tests and runs the full suite before writing `bin/luals-pgo.exe` alongside the default executable.

### Server version

[VERSION](VERSION) contains the server version on a single line, without a leading `v`. Keep this file next to `main.lua` when packaging the server. For a release, commit the target version before tagging that commit. Use a tag such as `4.0.9-preview` for a preview with `4.0.9` in `VERSION`. Use the plain version for a stable release. CI also accepts a leading `v`. CI checks the tag and the output of `luals --version` before uploading packages.

### Command line

The executable is `bin/luals.exe` on Windows and `bin/luals` on Linux and macOS. Run `luals --help` for the available commands and `luals --version` for the server version.

```sh
luals --check=. --check-level=Warning
luals --check=. --check-format=json --check-out-path=check.json --quiet
luals --doc=. --doc-out-path=docs
luals --doc-update=docs
luals --visualize=example.lua --lua-ver="Lua 5.4" > ast.dot
```

`--check` checks project and shared sources. It loads dependencies and the standard library for analysis. Diagnostics restricted to open files also run on the selected sources. Choose `Error`, `Warning` (default), `Information` or `Hint` as the minimum severity. A successful check returns 0, findings return 1 and command or report errors return 2. The JSON report maps file URIs to diagnostics with zero-based UTF-16 ranges. Its default location is `check.json` in the log directory. `--num-threads` controls parser workers.

`--doc` exports project declarations to `doc.json` and `doc.md`. `--doc-update` uses the project path saved in `doc.json`. `--visualize` writes Graphviz DOT for a Lua syntax tree to standard output.

Use hyphens in new command lines. Legacy spellings such as `--checklevel`, `--check_format` and `--doc_update` still work.

### Generate editor settings and JSON schemas

Run `luals --build-config` to generate VS Code settings, English and Simplified Chinese translations, and JSON schemas for `.luarc.json` and `.luarc.jsonc` in `tmp/config/`. Use `--build-config=<directory>` to [update an existing extension manifest](tools/README.md) in place.

### Community Install Methods
The install methods below are maintained by community members.

[asdf plugin](https://github.com/bellini666/asdf-lua-language-server)

## Links
- [Changelog](https://github.com/LuaLS/lua-language-server/blob/4.0.0/changelog.md)
- [Wiki](https://luals.github.io/wiki)
- [FAQ](https://luals.github.io/wiki/faq)
- [Report an issue][issues]
- [Suggest a feature][issues]
- [Discuss](https://github.com/LuaLS/lua-language-server/discussions)

> If you find any mistakes, please [report it][issues] or open a [pull request][pulls] if you have a fix of your own ❤️
>
> 如果你发现了任何错误，请[告诉我][issues]或使用[Pull Requests][pulls]来直接修复。❤️

[issues]: https://github.com/LuaLS/lua-language-server/issues
[pulls]: https://github.com/LuaLS/lua-language-server/pulls

## Available Languages

- `en-us` 🇺🇸
- `zh-cn` 🇨🇳
- `zh-tw` 🇹🇼
- `pt-br` 🇧🇷


> **Note**
> All translations are provided and collaborated on by the community. If you find an inappropriate or harmful translation, [please report it immediately](https://github.com/LuaLS/lua-language-server/issues).

Are you able to [provide a translation](https://luals.github.io/wiki/translations)? It would be greatly appreciated!

Thank you to [all contributors of translations](https://github.com/LuaLS/lua-language-server/commits/master/locale)!


## Privacy
The language server had **opt-in** telemetry that collected usage data and sent it to the development team to help improve the extension. Read our [privacy policy](https://luals.github.io/privacy#language-server) to learn more. Telemetry was removed in `v3.6.5` and is no longer part of the language server.


## Contributors
![GitHub Contributors Image](https://contrib.rocks/image?repo=sumneko/lua-language-server)

## Credits
Software that the language server (or the development of it) uses:

* [bee.lua](https://github.com/actboy168/bee.lua)
* [ltask](https://github.com/cloudwu/ltask) for the standalone [cross-project scheduling experiment](.agents/docs/v4-trial-2026-12-16.md#跨项目语义并行实验)
* [luamake](https://github.com/actboy168/luamake)
* [curl](https://curl.se/) for downloading declaration packages
* [Python](https://www.python.org/) for building declaration packages
* [LPegLabel](https://github.com/sqmedeiros/lpeglabel)
* [LuaParser](https://github.com/LuaLS/LuaParser)
* [Tracy](https://github.com/wolfpld/tracy) for optional performance profiling
* [ScreenToGif](https://github.com/NickeManarin/ScreenToGif)
* [vscode-languageclient](https://github.com/microsoft/vscode-languageserver-node)
* [lua.tmbundle](https://github.com/textmate/lua.tmbundle)
* [EmmyLua](https://emmylua.github.io)
* [lua-glob](https://github.com/LuaLS/lua-glob)
* [utility](https://github.com/LuaLS/utility)
* [vscode-lua-doc](https://github.com/actboy168/vscode-lua-doc)
* [json.lua](https://github.com/actboy168/json.lua)
* [yyjson](https://github.com/ibireme/yyjson)
* [EmmyLuaCodeStyle](https://github.com/CppCXY/EmmyLuaCodeStyle)
* [DeepSeek API](https://api-docs.deepseek.com/) for translating GitHub issues and comments
* [DeepSeek Code Review](https://github.com/hustcer/deepseek-review) for pull requests
* [inspect.lua](https://github.com/kikito/inspect.lua)
