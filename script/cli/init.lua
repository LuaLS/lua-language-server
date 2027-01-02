local messages = require 'cli.messages'
local fs = require 'bee.filesystem'
local M = {}

local usage = [[Usage: luals [command] [options]

For setup or migration from V3, ask your AI assistant to start with this guide.
  English  https://github.com/LuaLS/lua-language-server/blob/main/doc/README.en.md
  中文     https://github.com/LuaLS/lua-language-server/blob/main/doc/README.md

  help, version                  Show this help or the server version
  addon <command>                Manage API declarations (addon --help)
  check <directory> [--json]     Check once from disk, without a session
  open <path> [--livetime 600] [--config file] [--new-session]
  status [path | '#id'] [--task id]
  diagnostic <path | '#id'> [--async | --jsonl]
  result <task>                  Read an asynchronous diagnostic
  hover | definition | references <file> <line> <character> (one-based)
  completion <file> <line> <character> [--input <text>] [--item <name>]
                                 List candidates at a one-based cursor position
  --input <text>                 Preview insertion without changing the file
  --item <name>                  Show details for a matching name or label
  symbols [query]                Search workspace symbols
  close <path | '#id'>           Close one CLI session
  kill [--session id]            Stop CLI sessions now, preserving editor sessions
  --session <id>                 Select a session, including an editor window
  --json                         Write a single JSON value

  --help                         Show this help and exit
  --version                      Print the server version
  --check=<directory>            Check a Lua workspace
    --check-level=<level>        Error, Warning (default), Information or Hint
    --check-format=<format>      pretty (default) or json
    --check-out-path=<file>      Write JSON to a file (default: <log-path>/check.json)
    --quiet                      Suppress normal output
    --num-threads=<number>       Number of parser workers (default: 2)
  --doc=<directory>              Export project declarations to doc.json and doc.md
    --doc-out-path=<directory>   Documentation directory (default: current directory)
    --doc-filter=<namespace>     Export this name and its dotted descendants
  --doc-update[=<directory>]     Regenerate docs using the project path in doc.json
  --visualize=<file>             Write the Lua syntax tree as Graphviz DOT
    --lua-ver=<version>          Lua 5.1 through Lua 5.5 or LuaJIT (default: Lua 5.5)
  --build-config[=<directory>]   Generate VS Code settings and luarc schemas
  --test[=<suite>]               Run tests in a source checkout

  --config-path=<file>           Load a base configuration
  --log-path=<directory>         Log and report directory
  --log-level=<level>            Logging threshold
  --meta-path=<directory>        Generated standard library directory
  --locale=<language>            Diagnostic language
  --mem-limit=<GB>               Lua heap limit for project commands and tests
  --socket=<port>                Connect to the LSP client's TCP listener at 127.0.0.1:<port>
  --listen-local=<id>            Listen on a local socket at <log-path>/unix/<id>

Use --name=value or --name value. Without arguments, start the interactive CLI in a terminal or LSP over pipes.]]

--- 处理一次性命令，返回退出码，未匹配时返回 nil 继续启动。
---@param args? table<string, ArgParser.Value>
---@return integer?
function M.run(args)
    if not args and not arg[1] and require 'cli.terminal'(true) then
        messages.select()
        return require 'cli.interactive'.run()
    end
    local command = not args and arg[1]
    args = args or require 'runtime.make-args'
    if command and command:sub(1, 2) ~= '--' then
        for i = 2, #arg do
            local language = arg[i]:match('^%-%-locale=(.+)$') or arg[i] == '--locale' and arg[i+1]
            if language and language:sub(1, 2) ~= '--' then
                ls.args.LOCALE = language
            end
        end
    end
    if command or args.HELP or args.CHECK or args.VISUALIZE or args.DOC or args.DOC_UPDATE or args.BUILD_CONFIG then
        messages.select(ls.args.LOCALE)
    end
    if command and command:sub(1, 2) ~= '--' then
        if command == 'help' then
            args.HELP = true
        elseif command == 'version' then
            args.VERSION = true
        elseif command == 'addon' then
            return require 'cli.addon'.run(arg)
        elseif command == 'check' then
            return require 'cli.check'.runCommand()
        else
            return require 'cli.session'.run()
        end
    end
    if args.SERVE_PATH ~= nil or args.SERVE_ID ~= nil then
        local path = args.SERVE_PATH
        if type(path) ~= 'string'
        or math.type(args.SERVE_ID) ~= 'integer' or args.SERVE_ID <= 0
        or math.type(args.LIVETIME) ~= 'integer' or args.LIVETIME <= 0
        or not (fs.is_directory(path) or fs.is_regular_file(path)) then
            io.stderr:write(messages.error('Use luals open <path> to start a background session.'), '\n')
            return 2
        end
        if require 'bee.platform'.os == 'windows' then
            local release = require 'luals.native'.releaseStdio
            if not release or not release() then return 2 end
        end
        return nil
    end
    if args.BUILD_CONFIG ~= nil and args.HELP then
        return require 'cli.build-config'.run('--help')
    end
    if args.HELP then
        print(messages.help(usage))
        return 0
    end
    if args.VERSION then
        local root = fs.absolute(fs.path(arg[0])):parent_path():string()
        print(require 'runtime.version'.getVersion(root))
        return 0
    end
    local handlers = {
        BUILD_CONFIG = 'cli.build-config',
        CHECK = 'cli.check',
        DOC = 'cli.doc',
        DOC_UPDATE = 'cli.doc',
        VISUALIZE = 'cli.visualize',
    }
    local handler
    for key, module in pairs(handlers) do
        if args[key] ~= nil then
            if handler or args.TEST then
                io.stderr:write(messages.error('Specify only one command at a time.'), '\n')
                return 2
            end
            handler = module
        end
    end
    if not handler then
        if args.SOCKET ~= nil and args.LISTEN_LOCAL ~= nil then
            io.stderr:write(messages.error('Specify only one of --socket and --listen-local.'), '\n')
            return 2
        end
        if args.SOCKET ~= nil
        and (math.type(args.SOCKET) ~= 'integer' or args.SOCKET < 1 or args.SOCKET > 65535) then
            io.stderr:write(messages.error('Usage: luals --socket=<port 1..65535>'), '\n')
            return 2
        end
        if args.LISTEN_LOCAL ~= nil
        and (math.type(args.LISTEN_LOCAL) ~= 'integer' or args.LISTEN_LOCAL <= 0) then
            io.stderr:write(messages.error('Usage: luals --listen-local=<positive integer>'), '\n')
            return 2
        end
        return nil
    end
    if handler == 'cli.build-config' then
        return require(handler).runCommand(arg)
    end
    local code, err = require(handler).run()
    if err then
        io.stderr:write(messages.error(err), '\n')
    end
    return code
end

return M
