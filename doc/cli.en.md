# CLI and sessions

[中文](cli.md) · [V4 guide](README.en.md) · [Command reference](#command-and-argument-reference) · [Addons](#manage-declaration-packages)

Run `luals` without arguments for LSP over stdio. Use `luals help` for commands and `luals version` for the local server version.

## LSP connections

Choose one transport. CLI sessions select their own address and need neither option.

| Command | Who listens first | What LuaLS does |
| --- | --- | --- |
| `luals` | No port needed | Reads requests from stdin and writes replies to stdout |
| `luals --socket=5000` | The editor listens on `127.0.0.1:5000` | Connects to that TCP port, as in V3 |
| `luals --listen-local=42` | LuaLS listens at `<log-path>/unix/42` | Waits for a client on the local socket |

`--socket` only connects to the loopback address. Pass the port the editor is listening on, from 1 to 65535. LuaLS exits with an error if the connection fails or times out. The positive integer in `--listen-local` names a file. Use `--log-path` to set the log directory. The two options are mutually exclusive.

Local sockets need a directory that supports Unix domain sockets. If a Windows mount under WSL cannot bind the socket, set `--log-path` to a directory on the Linux file system. If the file already exists, choose a different ID.

## Manage declaration packages

`luals addon` supplies API declarations to editors and project checks. Install the Lua modules and native dependencies your program needs separately.

```sh
luals addon search bee
luals addon install bee
luals addon list
luals addon install
```

`search` reads the local index. Omit the query to see all packages. Installing by name adds the package to [`workspace.addons`](configuration.en.md#addons) and installs its direct dependencies. `list` shows explicit selections, who needs each dependency, and the shared revision or local path in use. Teammates and CI can run `install` without a name to restore missing packages. This leaves existing copies and project settings unchanged. Opening a project only warns about missing packages. If an installation or update leaves the project config unchanged, reload the project to pick up the new files.

Commands search upwards for `.luarc.json`, falling back to `.luarc.jsonc` in each directory. If neither exists, a project edit creates a config in the current directory. With `workspace.folders`, commands select the innermost containing project. Use `--project ./client` when outside all listed projects. Relative command arguments always start at the terminal's current directory. Saved paths are relative to the configuration file when possible.

### Choose a source and destination

```sh
luals addon install bee --path ./libs/bee
luals addon install TeamSDK --from ../TeamSDK --option globals=true
luals addon install TeamSDK --from ../TeamSDK --path ./libs/TeamSDK
```

- By default, projects share an installation on this computer. Use `--path` to copy a complete package into a new or empty directory for version control. Only the named package is copied. Its dependencies keep their own sources.
- `--from` references a local package directory containing `config.json` and `library/`. This works for private packages. With both flags, the project uses only the copy at the destination.
- You maintain any specified directory. If it goes missing, LuaLS reports the path and keeps your source selection. `luals addon uninstall bee` removes the explicit selection and keeps files, paths and options. Dependencies still in use remain active.

### Project options

These examples assume the local TeamSDK package declares a boolean `globals` option that defaults to `false`.

```sh
luals addon option TeamSDK
luals addon option TeamSDK globals
luals addon option TeamSDK globals true
luals addon option TeamSDK globals --reset
```

Changes affect only the selected project. Options accept booleans, enums, numbers or strings according to the package manifest. `--reset` restores the package default. Use `--value=--reset` for the literal string `--reset` or `--value=` for an empty string. During installation, repeat `--option key=value` as needed. Only the first equals sign separates the key from the value.

### Updates and offline use

```sh
luals addon refresh
luals addon update bee
luals addon update
luals addon install --offline
luals addon update --offline
```

Installation first reuses a compatible local copy, then checks the current full LuaLS installation for a bundled package. Otherwise it downloads the exact asset in the local index from [LLS-Addons Releases](https://github.com/LuaLS/LLS-Addons/releases). Online operations require system `curl` and the corresponding published assets. If Windows `curl` reports `0x80092012`, LuaLS retries with Windows PowerShell over HTTPS with certificate revocation checking enabled. `refresh` updates only the index.

`update` checks online first. Give a name to update just that package, or omit it to update shared packages used by the current project. If the server is unreachable, LuaLS checks for a newer bundled revision. It keeps newer installed copies and leaves user-maintained directories alone. Compatibility depends on the LuaLS version, independently of the project's Lua version.

Add `--offline` to `install` or `update` to prevent all network access, including dependency downloads. For disconnected machines, use a full LuaLS build for your platform from the [server releases](https://github.com/LuaLS/lua-language-server/releases) (`-full.zip` or `-full.tar.gz`) or reference local packages with `--from`.

## Check a folder on disk

```sh
luals check . --json
```

`check` reads a folder once and exits. It ignores unsaved editor text. By default it reports errors and warnings. Exit code 0 means no matching diagnostics, 1 means diagnostics were found, and 2 means the command failed. The existing `--check=.`, `--check-level`, `--check-format=json` and `--check-out-path` options still work. The old JSON report goes to a file. The new `--json` option writes to stdout.

## Reuse a workspace

This example assumes a local `settings.json` and a query position at line 12, column 7 of `src/main.lua`. If you have no separate configuration file, use `luals open .` for the first command.

```sh
luals open . --livetime 600 --config settings.json
luals status
luals hover src/main.lua 12 7
luals definition src/main.lua 12 7
luals references src/main.lua 12 7
luals symbols Player
luals diagnostic src/main.lua
luals diagnostic .
```

`open` takes a folder or one file. The config file and idle limit are optional. A new CLI session exits after 600 idle seconds by default. Indexing and queries keep it alive. Reading status does not reset the timer. Queries can wait for indexing after `open` returns.

Repeat `open` to reuse a session. Use `luals open . --new-session` for a separate config or a disk-only view. Each instance keeps its own index in memory. A folder diagnostic can open a folder. A single file needs an existing session. Position queries need a loaded file. Lines and characters start at 1. Use the session's `encoding` for characters. CLI sessions use UTF-16. LSP ranges in JSON start at 0. Diagnostic ranges use UTF-16.

## Query completions

`completion` uses the same rules as the editor. Use an indexed file and a one-based cursor position. The list shows each label and its short type when available.

```sh
luals completion src/main.lua 12 7
luals completion src/main.lua 12 1 --input "y3.game."
luals completion src/main.lua 12 1 --input "y3.game." --item clear_table --session 3 --json
```

The second example assumes line 12 is blank. `--input` inserts text at the cursor in a temporary copy. It keeps the text after the cursor and asks for completions at the end of the insertion. The file and editor buffer stay unchanged. An editor session uses the unsaved text in that window.

Use `--item` with a full label or function name to see signatures and documentation. Several overloads can match. With `--json`, `result` is an array. It is empty when nothing matches.

## Choose a window and version

```sh
luals status --json
luals status --session 3
luals hover src/main.lua 12 7 --session 3
luals diagnostic '#3'
```

Each window keeps its server version, settings and unsaved text. Updating one window leaves other windows running. Status lists sessions with local query support, their IDs, client names, server versions, protocols, process IDs, workspaces, idle times and progress. Servers that predate this interface are invisible to the CLI.

A path picks a session with the same server version and protocol. CLI sessions have priority. For a tie, use an ID. If only other versions match, select one explicitly or start a new session. The selected server runs the query. An incompatible protocol gives an error. Results flag unsaved editor text. Closing a window retires its ID.

`1` and `001` are paths. Quote `'#3'` in PowerShell to select a session. Use `./#3` for a folder named `#3`.

## Memory

`luals status --json` returns a separate `memory` object per session. All sizes are in bytes.

- `threads` lists Lua heaps by VM. The main heap (`master`) is read on demand. Workers report at startup and after messages. Temporary diagnostic workers report during a job and leave the list on exit.
- `luaBytes` sums those samples. Samples can come from different times.
- `residentBytes` measures resident memory (working set on Windows). `privateBytes` measures private committed memory on Windows. Unavailable fields are omitted.

Process metrics include native allocations and overlap with Lua heap usage. Do not add them together. A window with several workspaces reports one set of numbers for its entire session.

## Automation and long jobs

```sh
luals diagnostic . --json
luals diagnostic . --jsonl
luals diagnostic . --async --json
luals status --task 42 --json
luals result 42 --json
```

`--json` writes one JSON value. In text mode progress goes to stderr only when both output streams are terminals. `--jsonl` writes one event per line. Expect `progress`, `diagnostic` and a final `done`, or `error` on failure. Session commands return 0 on success and 2 on failure. Use `check` for an exit code based on diagnostics.

Replace 42 with the task ID from `--async`. Each session runs one CLI diagnostic at a time and keeps the last eight completed tasks until it closes. Diagnostics process pending file notifications first. Editor buffers take priority over disk.

## Close sessions

```sh
luals close --session 3
luals kill --session 4
luals kill
```

`close` also accepts a path. `kill` skips the idle wait. By default it stops CLI sessions in the current user's session directory. It can interrupt running jobs. Both commands leave editor windows running. For isolated tests set `LUALS_SESSION_DIR` to the same short, private directory in all participating processes.

## Command and argument reference

[Help, version and connections](#help-version-and-connections) · [Check options](#check-options) · [Project options](#project-options) · [Session IDs and output](#session-ids-and-output) · [Open and inspect sessions](#open-and-inspect-sessions) · [Position and symbol queries](#position-and-symbol-queries) · [Diagnostics and asynchronous results](#diagnostics-and-asynchronous-results) · [Stop CLI sessions](#stop-cli-sessions) · [Documentation, syntax trees and developer tools](#documentation-syntax-trees-and-developer-tools)

Use `check` to make a CI job fail on diagnostics. To inspect unsaved changes, find the editor window with `status`, then run `diagnostic` or a position query. Use `open` to index a project without an editor.

Replace values in angle brackets. Square brackets mark optional parts. Omit the brackets themselves. Relative paths start in the current working directory. Quote paths with spaces. Use `--name value` or `--name=value` for options with values. Pass flags on their own to enable them.

### Help, version and connections

Running `luals` alone uses standard input and output. Choose at most one socket mode. See [LSP connections](#lsp-connections).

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
| `--locale <language>` | Diagnostic language. Use `zh-cn`, `en-us` or `auto`. | `auto` uses the client language, falling back to English |
| `--num-threads <n>` | Positive integer giving the number of parser workers. | 2 workers for one-off project commands |
| `--mem-limit <GB>` | Positive limit for the Lua heap in project commands and tests. Process memory can be higher. | `10` |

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
| `symbols [query]` | Search workspace symbols by text. | Use an empty query |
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
| `--doc-update[=<dir>]` | Read the original project path from `doc.json` in this output directory and regenerate both files there. | Look for `doc.json` in the current directory |
| `--visualize <file>` | Read a Lua source file and write its syntax tree to stdout as Graphviz DOT. | File required |
| `--lua-ver <version>` | Parser version for `--visualize`. Choose `Lua 5.1` through `Lua 5.5` or `LuaJIT`. | `Lua 5.5` |
| `--build-config[=<dir>]` | Generate extension settings, English and Chinese translations and both folder schemas. Add `--help` for usage. | `tmp/config/` under the current directory |
| `--test[=<suite>]` | Run tests in a source checkout. Pass a suite or subsuite such as `lsp.progress`. Use `--mem-limit` to set the Lua heap limit. | Run all enabled suites |

```sh
luals --doc . --doc-out-path out/api
luals --doc-update=out/api
luals --visualize src/main.lua --lua-ver "Lua 5.4" > tree.dot
luals --build-config=out/settings
luals --test=lsp.progress
```
