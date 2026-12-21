# CLI and sessions

[中文](cli.md) · [V4 guide](README.en.md)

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

## Check a folder on disk

```sh
luals check . --json
```

`check` reads a folder once and exits. It ignores unsaved editor text. By default it reports errors and warnings. Exit code 0 means no matching diagnostics, 1 means diagnostics were found, and 2 means the command failed. The existing `--check=.`, `--check-level`, `--check-format=json` and `--check-out-path` options still work. The old JSON report goes to a file. The new `--json` option writes to stdout.

## Reuse a workspace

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
