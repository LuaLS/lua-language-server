# Command line and background sessions

[Guide](README.en.md) · [Configuration](configuration.en.md) · [Command and argument reference](#command-and-argument-reference) · [中文](cli.md)

## Quick start

Open a terminal in your project root and run this command to check the entire project.

```sh
luals check .
```

`.` means the current directory. The examples assume `luals` is on your path. If you downloaded a standalone server, you can use the full path to the executable instead.

| Task | Command |
| --- | --- |
| [Enter interactive mode](#interactive-mode) | Run `luals` in a terminal |
| [Check saved files](#check-a-folder-on-disk) | `luals check .` |
| [Query a project repeatedly](#reuse-a-workspace) | `luals open .` |
| [Get completions at the cursor](#query-completions) | `luals completion main.lua 2 14` |
| [Check an editor workspace including unsaved changes](#choose-a-window-and-version) | `luals status` · `luals diagnostic --session 3` |
| [Run diagnostics in the background](#automation-and-long-jobs) | `luals diagnostic . --async` |
| [Install an addon](#manage-declaration-packages) | `luals addon install bee` |
| [Start LuaLS from an editor](#lsp-connections) | Run `luals` through pipes |
| [Show help and version](#help-version-and-connections) | `luals help` · `luals version` |

## Interactive mode

Run `luals` in a terminal and enter commands at the `>` prompt. You can omit the leading `luals` on each line.

```text
> open .
> status
> diagnostic .
> close .
> exit
```

Type `help` to list commands. Quote paths containing spaces, as in `open "my project"`.

💡 `exit` leaves interactive mode. Your [background sessions](#reuse-a-workspace) remain available until they time out.

## Check a folder on disk

`check` reads saved files and exits when the check finishes. It reports errors and warnings by default.

```sh
luals check . --check-level Error           # Report errors only
luals check . --json                        # Write JSON to stdout
luals check . --check-out-path report.json  # Save the report to a file
```

In CI, use the exit code to determine the result.

| Exit code | Meaning |
| --- | --- |
| `0` | Check passed |
| `1` | Diagnostics met the specified severity threshold |
| `2` | Command failed |

💡 Pass `--config-path` to use a [local configuration file](configuration.en.md#first-steps). Project settings take precedence.

```sh
luals check . --config-path settings.json
```

## Reuse a workspace

Use `open` to start a background session. LuaLS keeps the project index for subsequent queries.

Suppose `main.lua` contains these two lines.

```lua
local player = { score = 100 }
print(player.score)
```

On line 2, `score` starts at column 14. Lines and columns both start at 1.

```sh
luals open .                    # Open the current project
luals hover main.lua 2 14       # Show type and documentation, including (field) player.score: 100
luals definition main.lua 2 14  # Definition at line 1, column 18
luals references main.lua 2 14  # List the definition on line 1 and reference on line 2
luals diagnostic main.lua       # Check this file
luals diagnostic .              # Check the entire project
```

Indexing may still be in progress when `open` returns. Run the next command whenever you're ready. The query will wait for the index.

💡 `diagnostic` checks code in a session. A successful command exits with `0` even if it finds issues. Use [`check`](#check-a-folder-on-disk) to make CI fail on diagnostics.

## Query completions

In the same `main.lua`, line 2, column 14 is just after `player.`.

```sh
luals completion main.lua 2 14  # The suggestions include score
```

Use `--input` to try out some text and `--item` to inspect a suggestion. Assuming line 3 is empty, these commands temporarily insert `player.` at its start.

```sh
luals completion main.lua 3 1 --input "player."               # List the fields of player
luals completion main.lua 3 1 --input "player." --item score  # (field) player.score: 100
```

💡 `--input` applies only to the current query. It leaves both the file on disk and the editor buffer untouched.

## Choose a window and version

Each editor window has its own session. Run `status` to see session IDs, server versions and project paths. Select a window with `--session`.

For example, suppose you changed `score` in the editor and want to check its type before saving. The window's session ID is 3.

```sh
luals status
luals hover main.lua 2 14 --session 3  # Use the latest code in the window
luals diagnostic --session 3           # Check every workspace in the window
```

For path queries, LuaLS prefers sessions with matching versions and protocols, giving CLI sessions priority among matches. If several windows qualify, select one with `--session`. The selected server runs the query.

### Start an independent session

By default, running `open` again reuses an existing session. Use `--new-session` to check files on disk separately or try another configuration.

```sh
luals open . --new-session --config settings.json
```

Each independent session keeps its own index. CLI sessions expire after 600 idle seconds by default. Set `--livetime` when creating a session to change this. Checking status leaves the idle timer running.

## Automation and long jobs

Scripts can read a complete result with `--json` or stream progress and diagnostics with `--jsonl`.

```sh
luals diagnostic . --json   # Output one JSON object
luals diagnostic . --jsonl  # Output one JSON event per line
```

| Event | Contents |
| --- | --- |
| `progress` | Current progress |
| `diagnostic` | Diagnostic details |
| `done` | Check complete |
| `error` | Reason for failure |

### Retrieve results later

Pass `--async` to get a task ID immediately. Suppose the ID is 42.

```sh
luals diagnostic . --async --json  # Submit a task
luals status --task 42 --json      # Check progress
luals result 42 --json             # Get running while in progress and the report when complete
```

💡 `--session` selects a window or background session. `--task` selects a diagnostic task. Each session runs one CLI diagnostic task at a time and keeps the last eight completed results. Retrieve results before closing the session.

## Memory

Run `luals status --json` to inspect each session's `memory` in bytes. Workspaces in one window share a process, so figures apply to the whole session.

| Field | Meaning |
| --- | --- |
| `threads` | Heap size of each Lua VM |
| `luaBytes` | Sum of entries in `threads` |
| `residentBytes` | Resident process memory (working set on Windows) |
| `privateBytes` | Private committed memory on Windows |

💡 Process memory includes Lua heaps. Thread samples may come from different times. LuaLS omits fields unavailable on the platform.

## Close sessions

CLI sessions expire when idle. To release memory sooner, close a session by path or ID.

```sh
luals close .            # Close the CLI session managing the current directory
luals close --session 3  # Close CLI session 3
```

⚠️ `luals kill` immediately stops all CLI sessions in the current user's session directory and may interrupt queries. To stop just one, specify its ID with `--session`. The editor manages its own windows.

## Manage declaration packages

Declaration packages (addons) describe a library's APIs so LuaLS can offer completions, hover documentation and diagnostics.

⚠️ Install the Lua modules and native dependencies your program needs at runtime separately.

### Install an addon

For example, if your project uses `bee`, run these commands in the project root.

```sh
luals addon search bee   # Search the local index for bee
luals addon install bee  # Install the addon and enable it for this project
luals addon list         # List project addons, dependencies and sources
```

`install bee` adds `bee` to [`workspace.addons`](configuration.en.md#addons) in the project configuration and installs its direct dependencies.

Once you commit the configuration, teammates and CI can run this command to install missing packages while preserving installed versions and project settings.

```sh
luals addon install
```

💡 If the project is already open in an editor, reload it after installing or updating addons so LuaLS picks up the files.

### Choose a project

LuaLS searches upwards from the current directory for `.luarc.json` or `.luarc.jsonc`. On first install, it creates a configuration file in the current directory if needed.

In a [virtual workspace](configuration.en.md#virtual-workspaces), LuaLS selects the innermost project containing the current directory. You can also specify a subproject from the workspace root.

```sh
luals addon install bee --project ./client  # Enable bee only for the client
```

### Choose a source and destination

Projects share locally installed packages by default. You can also reference a local directory or copy a package into the project.

#### Reference a local addon

Use `--from` to reference an addon maintained by your team. Here `TeamSDK` sits beside the project and contains `config.json` and `library/`.

```sh
luals addon install TeamSDK --from ../TeamSDK
```

💡 Command paths are relative to the current working directory. LuaLS saves them relative to the configuration file.

#### Copy an addon into the project

To commit the declarations alongside your code, use `--path` to copy a package to a new or empty directory.

```sh
luals addon install bee --path ./libs/bee
```

Combine `--from` and `--path` to copy `TeamSDK` into your project and use the copy.

```sh
luals addon install TeamSDK --from ../TeamSDK --path ./libs/TeamSDK
```

`--path` copies only the specified package. You can choose a source for each direct dependency separately.

### Addon options

Some packages offer optional features. For example, `TeamSDK` uses `globals` to control global declarations.

```sh
luals addon option TeamSDK                  # List options
luals addon option TeamSDK globals          # Show the current value
luals addon option TeamSDK globals true     # Enable it for this project
luals addon option TeamSDK globals --reset  # Restore the package default
```

You can also set options during installation. Repeat `--option` to set several.

```sh
luals addon install TeamSDK --from ../TeamSDK --option globals=true
```

### Updates and offline use

```sh
luals addon refresh     # Refresh only the local addon index
luals addon update bee  # Update the shared copy of bee
luals addon update      # Update all shared packages used by this project
```

LuaLS looks for a compatible local version first, then checks the addons bundled with the full distribution, then downloads from [LLS-Addons Releases](https://github.com/LuaLS/LLS-Addons/releases). Compatibility depends on the LuaLS version. Downloads require `curl` on your system.

For offline use, get the full distribution (`-full.zip` or `-full.tar.gz`) from the [server releases](https://github.com/LuaLS/lua-language-server/releases) or [reference a local addon](#reference-a-local-addon).

```sh
luals addon install --offline  # Install missing packages and dependencies from local sources
luals addon update --offline   # Update shared copies from newer bundled packages
```

💡 You maintain directories referenced with `--from` and copies created with `--path` yourself.

### Disable an addon

```sh
luals addon uninstall bee
```

This removes `bee` from the current project's `workspace.addons` and keeps its files, paths and options. LuaLS still loads it if another package depends on it.

## LSP connections

When an editor starts `luals` with piped input and output, LuaLS waits for LSP requests immediately.

Pick the command that matches your client's connection method.

| Startup command | Connection |
| --- | --- |
| `luals` | Read requests from stdin and write responses to stdout |
| `luals --socket=5000` | The editor listens on `127.0.0.1:5000` and LuaLS connects to it |
| `luals --listen-local=42` | LuaLS listens on `<log-directory>/unix/42` for the editor to connect |

The number after `--listen-local` becomes the socket file name. Set the log directory with `--log-path`.

💡 In WSL, put the log directory on a Linux file system that supports Unix domain sockets when using `--listen-local`.

## Command and argument reference

[Help, version and connections](#help-version-and-connections) · [Check options](#check-options) · [Project options](#project-options) · [Addon commands](#addon-commands) · [Session IDs and output](#session-ids-and-output) · [Open and inspect sessions](#open-and-inspect-sessions) · [Position and symbol queries](#position-and-symbol-queries) · [Diagnostics and asynchronous results](#diagnostics-and-asynchronous-results) · [Stop CLI sessions](#stop-cli-sessions) · [Documentation, syntax trees and developer tools](#documentation-syntax-trees-and-developer-tools)

Replace values in angle brackets. Square brackets mark optional parts. Omit the brackets themselves. Relative paths start in the current working directory. Quote paths with spaces. Use `--name value` or `--name=value` for options with values. Pass flags on their own to enable them.

### Help, version and connections

With no arguments, `luals` starts interactive mode in a terminal and uses stdio for piped LSP connections. Choose at most one socket mode. See [LSP connections](#lsp-connections).

| Syntax | Meaning and allowed values | If omitted |
| --- | --- | --- |
| `help` or `--help` | Show commands and startup options. Takes no arguments. | Skip help |
| `version` or `--version` | Print the version of this installation. Use `status` for running windows. | Skip version output |
| `--socket <port>` | Connect to `127.0.0.1` on an integer port from 1 to 65535. | No outgoing TCP connection |
| `--listen-local <id>` | Listen under `unix/` in the log folder. A positive integer names the socket. | No local listener |

### Check options

`luals check <directory> [--json]` and `luals --check=<directory>` run the same checks. In the subcommand form, put the folder immediately after `check`. Both forms accept [project options](#project-options). Only the subcommand accepts `--json`.

| Syntax | Meaning and allowed values | If omitted |
| --- | --- | --- |
| `<directory>` | An existing project folder on disk. Use `.` for the current folder. | Required |
| `--check-level <level>` | Include this level and more severe diagnostics. In descending order, use `Error`, `Warning`, `Information` or `Hint`. | `Warning` |
| `--json` | Write a single JSON object to stdout with `files`, `count` and `diagnostics` grouped by URI. | Text or a report as requested below |
| `--check-format <format>` | Use `pretty` for readable text or `json` to write diagnostics grouped by URI to a file. | Text by default. With an output path, print only a summary. |
| `--check-out-path <file>` | Set the JSON report file. Supplying a path also requests the report. | Only `--check-format json` creates `check.json` in the log folder |
| `--quiet` | Suppress text and summary output. Requested JSON and exit codes are unchanged. | Show normal output |

Combine the two outputs to keep a report and read the totals. This command counts errors only, saves a report in the current folder and sends JSON to stdout.

```sh
luals check . --check-level Error --check-out-path report.json --json
```

### Project options

These options apply to `check`, `--check`, `--doc` and `--doc-update`. LSP startup also accepts configuration, logging, library directory and language options. Session commands use the selected server’s settings. Pass `--config` to `open` for a new session.

| Syntax | Meaning and allowed values | If omitted |
| --- | --- | --- |
| `--config-path <file>` | Use an existing file for base settings. The `check` subcommand also accepts `--config <file>`. | No extra base file. Project settings still apply. |
| `--log-path <dir>` | Directory for logs and the default check report. | `log/` under the server root |
| `--log-level <level>` | Minimum log level. In ascending order, use `verb`, `trace`, `debug`, `info`, `warn`, `error` or `fatal`. | `debug` |
| `--meta-path <dir>` | Root folder for generated standard library declarations. | `meta/` under the server root |
| `--locale <language>` | Diagnostic and CLI language. Supports `en-us`, `zh-cn`, `zh-tw`, `ja-jp`, `es-419` and `pt-br`. | `auto` follows the LSP client. Terminal prompts check `LC_ALL`, `LC_MESSAGES` and `LANG` in order, then use English |
| `--num-threads <n>` | Positive integer giving the number of parser workers. | 2 workers for one-off project commands |
| `--mem-limit <GB>` | Positive limit for the Lua heap in project commands and tests. Process memory can be higher. | `10` |

### Addon commands

Each command below starts with `luals addon`. See [Manage declaration packages](#manage-declaration-packages) for examples.

| Syntax | Purpose |
| --- | --- |
| `search [text]` | Search the local index. Omit the keyword to list every package. |
| `list [--json]` | Show project packages and direct dependencies. JSON output includes directories, projects and options. |
| `install [name]` | Enable the named package or omit its name to install missing project packages. |
| `install <name> --from <directory>` | [Reference a local addon](#reference-a-local-addon). |
| `install <name> --path <directory>` | Copy the package to the specified directory. Can be combined with `--from`. |
| `install <name> --option <key>=<value>` | Set a project option. Repeat for multiple options. |
| `option <name> [key [value]]` | List, inspect or change options. |
| `option <name> <key> --reset` | Restore the default. Use `--value=--reset` to store the text `--reset` or `--value=` for an empty string. |
| `uninstall <name>` | Disable the package in this project. |
| `update [name]` | Update a shared package or all shared packages used by this project. |
| `refresh` | Refresh the official index. |
| `--offline` | Use only local resources when installing or updating. |
| `--project <directory>` | Select the target project. Editors can also pass `--workspace <root>` to specify a workspace. |

### Session IDs and output

All session commands below accept `--json` for a single JSON value instead of the default text. Use `--session <id>` with a positive session ID from `status`. For `status`, `diagnostic`, `close` and `kill`, you can also give a quoted target such as `'#3'` in place of `--session`. Do not give the ID twice. In the tables, `…` stands for the command’s positional arguments.

### Open and inspect sessions

`open` always needs a path. When reusing a session, any explicit config file or idle timeout must match the running session. Use `--new-session` for a different configuration.

| Syntax | Meaning and allowed values | If omitted |
| --- | --- | --- |
| `open <path>` | Index an existing directory or file. Prefer a matching session. | Path required |
| `open … --livetime <seconds>` | Positive integer idle timeout in seconds. | `600` for a new session. Reuse keeps the current timeout. |
| `open … --config <file>` | Path to an existing base configuration file. | Use project settings or keep the existing session’s config. |
| `open … --new-session` | Create a separate index even if the path is managed. Conflicts with `--session`. | Prefer reuse |
| `open … --session <id>` | Reuse only the selected session managing this path. | Select by path |
| `status [path]` | Filter by existing file or directory. Show versions, workspaces, memory and progress. | List all discoverable sessions |
| `status --session <id>` | Inspect a single session, optionally filtered by path or task. | No session ID filter |
| `status --task <id>` | Inspect progress using the positive task ID returned by `diagnostic --async`. | No task filter |

### Position and symbol queries

The first four commands require all three arguments. `<file>` must exist and be indexed. `<line>` and `<character>` are positive, one-based line and cursor positions. Count columns in the session encoding. A tab counts as one position. In UTF-16, `😀` counts as two.

| Syntax | Meaning and allowed values | If omitted |
| --- | --- | --- |
| `hover <file> <line> <character>` | Show the type and documentation at the cursor. | All three required |
| `definition <file> <line> <character>` | Find definition locations. | All three required |
| `references <file> <line> <character>` | Find references, including the declaration. | All three required |
| `completion <file> <line> <character>` | List completion candidates at the cursor. | All three required |
| `completion … --input <text>` | Preview a nonempty insertion and query at its end. Use `--input=…` for text starting with `--`. | Use the original text |
| `completion … --item <name>` | Supply a nonempty full label or function name to get matching details. | List candidate summaries |
| `symbols [query]` | Search workspace symbols by name, including dotted paths. Exact matches come first, with up to 1,000 results in total. | An empty query returns up to 200 results |
| `--session <id>` | Choose a session for any of the five commands. A file must belong to that session. | Select by file, or by the current directory for `symbols` |

### Diagnostics and asynchronous results

A session ID identifies a server. A task ID identifies one asynchronous diagnostic run. The numbers can coincide. Use `status --task` for progress and `result` for the result.

| Syntax | Meaning and allowed values | If omitted |
| --- | --- | --- |
| `diagnostic [path]` | Check a file or folder. A folder can start a session. A single file needs an existing session. | A session ID is required. Check the whole session. |
| `diagnostic … --session <id>` | Select a session. Add a path inside it to narrow the scope. | Supply a path or `'#id'` |
| `diagnostic … --async` | Return a task ID immediately. Can be combined with `--json`. | Wait for completion |
| `diagnostic … --jsonl` | Stream one JSON event per line. Conflicts with `--async` and `--json`. | Text or `--json` |
| `result <task>` | Pass a positive task ID. Get `running` while pending or the report once complete. Accepts `--json` and rejects `--session`. | Task ID required |

### Stop CLI sessions

Both commands can interrupt active queries. Close editor sessions in the editor.

| Syntax | Meaning and allowed values | If omitted |
| --- | --- | --- |
| `close [path] [--session <id>]` | Select a single session by existing file, folder or ID. If given together, both must match. | Supply a path or an ID |
| `kill [--session <id>]` | Stop a specific CLI session immediately. File paths are not accepted. | Stop all CLI sessions in the session directory |

### Documentation, syntax trees and developer tools

Run each example separately. Run the last example from the root of the LuaLS source checkout. Documentation and configuration tools can update existing files. Start with an empty output folder when experimenting.

| Syntax | Meaning and allowed values | If omitted |
| --- | --- | --- |
| `--doc <directory>` | Export declarations and fields from an existing project directory to `doc.json` and `doc.md`. | Project directory required |
| `--doc-out-path <dir>` | Choose an output directory for `--doc`. LuaLS creates it if needed. | Current directory |
| `--doc-filter <namespace>` | Include only sections with that exact name or a dotted descendant. For example, `App` includes `App.Tools` and excludes `Apple`. | All sections for `--doc`. The saved filter for `--doc-update`. |
| `--doc-update[=<dir>]` | Read the original project path from `doc.json` in this output directory and regenerate both files there. | Look for `doc.json` in the current directory |
| `--visualize <file>` | Read a Lua source file and write its syntax tree to stdout as Graphviz DOT. | File required |
| `--lua-ver <version>` | Parser version for `--visualize`. Choose `Lua 5.1` through `Lua 5.5` or `LuaJIT`. | `Lua 5.5` |
| `--build-config[=<dir>]` | Generate extension settings, UI translations and folder schemas in six languages. Add `--help` for usage. | `tmp/config/` under the current directory |
| `--test[=<suite>]` | Run tests in a source checkout. Pass a suite or subsuite such as `lsp.progress`. Use `--mem-limit` to set the Lua heap limit. | Run all enabled suites |

In `doc.json`, a class member’s `className` identifies its declaring class when known. If `Child` inherits `Parent.save`, this field is `Parent`. It becomes `Child` when the child overrides the method. Global variable definitions, global field writes and class members with a single source have a boolean `deprecated` flag for `@deprecated`. Unresolved metadata is omitted.

For exported functions, the definition or field includes a `tags` array with one entry per [`@tag`](types/metaprogramming.en.md#tagging-functions), in source order. For example, `---@tag API.Warns Check the path` yields `{"name":"API.Warns","text":"Check the path"}`. Repeated names are preserved. A tag without arguments has an empty `text` string. Inherited methods keep the original declaration’s tags. The array is omitted when there are no tags or no single declaration can be identified.

```sh
luals --doc . --doc-out-path out/api
luals --doc-update=out/api
luals --doc . --doc-filter App.Tools --doc-out-path out/tools
luals --doc-update=out/tools
luals --visualize src/main.lua --lua-ver "Lua 5.4" > tree.dot
luals --build-config=out/settings
luals --test=lsp.progress
```
