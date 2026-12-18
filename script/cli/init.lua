local fs = require 'bee.filesystem'
local M = {}

local usage = [[Usage: luals [command] [options]

For setup or migration from V3, ask your AI assistant to start with this guide.
  English  https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.en.md
  中文     https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.md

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
  --doc-update[=<directory>]     Regenerate docs using the project path in doc.json
  --visualize=<file>             Write the Lua syntax tree as Graphviz DOT
    --lua-ver=<version>          Lua 5.1 through Lua 5.5 or LuaJIT (default: Lua 5.4)
  --build-config[=<directory>]   Generate VS Code settings and luarc schemas
  --test[=<suite>]               Run tests in a source checkout

  --config-path=<file>           Load a base configuration
  --log-path=<directory>         Log and report directory
  --log-level=<level>            Logging threshold
  --meta-path=<directory>        Generated standard library directory
  --locale=<language>            Diagnostic language
  --mem-limit=<GB>               Lua heap limit for project commands and tests
  --socket=<id>                  Listen on a local socket at <log-path>/unix/<id>

Use --name=value or --name value. Without a command the server starts over stdio.]]

--- 处理一次性命令，返回退出码，未匹配时返回 nil 继续启动。
---@param args? table<string, ArgParser.Value>
---@return integer?
function M.run(args)
    args = args or require 'runtime.make-args'
    if args.BUILD_CONFIG ~= nil and args.HELP then
        return require 'cli.build-config'.run('--help')
    end
    if args.HELP then
        print(usage)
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
                io.stderr:write('Specify only one command at a time.\n')
                return 2
            end
            handler = module
        end
    end
    if not handler then
        if args.SOCKET ~= nil
        and (math.type(args.SOCKET) ~= 'integer' or args.SOCKET <= 0) then
            io.stderr:write('Usage: luals --socket=<positive integer>\n')
            return 2
        end
        return nil
    end
    if handler == 'cli.build-config' then
        return require(handler).runCommand(arg)
    end
    local code, err = require(handler).run()
    if err then
        io.stderr:write(err, '\n')
    end
    return code
end

return M
