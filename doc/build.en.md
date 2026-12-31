# Build and test LuaLS

[Guide](README.en.md) · [Install a prebuilt version](../README.md#install) · [CLI](cli.en.md) · [中文](build.md)

For your first build, start with the [prerequisites](#prerequisites). If you have already built LuaLS and only changed Lua scripts, skip to [running tests](#run-tests).

## Spells

```text
Please build LuaLS V4 from source using https://github.com/LuaLS/lua-language-server/blob/main/doc/build.en.md and run the tests. Tell me the results and where to find the executable. Ask me if you have questions.
```

## Prerequisites

Run all commands from the repository root.

The build scripts use Git and Ninja. Install the compiler tools for your platform as well.

| Platform | Build tools |
| --- | --- |
| Windows | Visual Studio with the Desktop development with C++ workload |
| Linux | GCC and G++ |
| macOS | Xcode Command Line Tools |

## Build the Lua host

LuaLS runs its server scripts with its own Lua host. The build scripts initialize Git submodules, compile the bundled [LuaMake](https://github.com/actboy168/luamake), build the host and run the bee.lua and LuaLS tests.

⚠️ On Windows the [build script](../make.bat) adds the repository's `3rd\luamake` directory to the current user's `PATH` if necessary.

| Platform | First build | Check the version |
| --- | --- | --- |
| Windows | `.\make.bat` | `.\bin\luals.exe --version` |
| Linux and macOS | [`./make.sh`](../make.sh) | `./bin/luals --version` |

💡 If `luamake` is already on your path, you can also build with these two commands.

```sh
git submodule update --init --recursive
luamake
```

## Run tests

Use `--test` to run all enabled LuaLS tests. Add a suite name to test a specific module.

| Suite | Windows | Linux and macOS |
| --- | --- | --- |
| All | `.\bin\luals.exe --test` | `./bin/luals --test` |
| Virtual machine | `.\bin\luals.exe --test vm` | `./bin/luals --test vm` |

To test [CLI and editor sessions](cli.en.md#reuse-a-workspace), install Node.js and run the following command.

```sh
node test/tools/session.mjs
```

## Performance options

### Lua 5.5 performance patch

The [default build](../make.lua) selects optimizations by platform and build mode. It patches a copy of the source in the build directory.

| Build | Optimizations |
| --- | --- |
| Windows x64 release | [Lua 5.5 performance patch](../make/lua55-perf.patch) and [small object pool](../make/lua55-pool.patch) |
| Linux and macOS x64 release | Lua 5.5 performance patch |
| Debug, AddressSanitizer or other architectures | Both disabled |

Pass `-noperf` to LuaMake to disable both optimizations.

```sh
luamake -noperf
```

### Build with PGO on Windows x64

MSVC can optimize the host using profiles collected during tests. Run the [PGO script](../make/pgo.ps1) in PowerShell.

```powershell
pwsh -File ./make/pgo.ps1
```

The script collects data from the VM tests, rebuilds and runs the full LuaLS test suite. After a successful run, compare `luals-pgo.exe` with the original `luals.exe` in `bin/`.

💡 The script uses the bundled LuaMake by default. Pass `-LuaMake` to specify another LuaMake executable.

## Generate editor settings and configuration schemas

After changing settings, run `--build-config` to generate VS Code settings, translations and JSON schemas for [directory configuration](configuration.en.md#first-steps).

| Windows | Linux and macOS |
| --- | --- |
| `.\bin\luals.exe --build-config` | `./bin/luals --build-config` |

By default, the generated files go in `tmp/config/`.

| File | Contents |
| --- | --- |
| `package.json` | VS Code extension settings |
| `package.nls.json`, `package.nls.zh-cn.json` | English and Simplified Chinese descriptions |
| `luarc.schema.json`, `luarc.zh-cn.schema.json` | English and Simplified Chinese schemas for validating `.luarc.json` and `.luarc.jsonc` |

⚠️ Pointing `--build-config=<directory>` at an existing extension [updates its manifest and translations in place](../tools/README.md). Review the changes before committing.
