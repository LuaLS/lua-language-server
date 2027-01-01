local messages = require 'cli.messages'
local files = require 'addon.files'
local M = {}

local usage = [=[Usage: luals addon <command> [options]

  search [text]                   Search the local official index
  list [--json]                   Show project packages and direct dependencies
    --json                        Include catalog, projects and options for editors
  install [name] [--offline]      Enable a package or restore the project
    --from <directory>            Reference a local package
    --path <directory>            Copy it to a new or empty directory
    --option <key>=<value>        Set a package option (repeatable)
  uninstall <name>                Disable in this project, keeping files and options
  option <name> [key [value]]     Show or set options
    --value=<text> | --reset      Pass literal text or remove the override
  update [name] [--offline]       Update managed packages
  refresh                         Refresh only the official index

Use --project <directory> to select a project. Editors can also pass --workspace <root> to restrict the selection to that workspace's projects.
Paths are relative to the current directory. Installing without a name does not edit the project. Omit --path to use a shared copy or reference --from.
Only API declarations are installed, not runtime libraries.]=]

---@class Addon.Command
---@field action string
---@field name? string
---@field key? string
---@field value? string
---@field reset? boolean
---@field project? string
---@field workspace? string
---@field from? string
---@field path? string
---@field offline? boolean
---@field json? boolean
---@field options table<string, string>

local commands = {
    search    = { 0, 1 },
    list      = { 0, 0, project = true, json = true },
    install   = { 0, 1, project = true, from = true, path = true, option = true, offline = true },
    uninstall = { 1, 1, project = true },
    option    = { 1, 3, project = true, reset = true, value = true },
    update    = { 0, 1, project = true, offline = true },
    refresh   = { 0, 0 },
}

---@param argv string[]
---@return Addon.Command?
---@return string?
local function parse(argv)
    local action = argv[2]
    local cmd = commands[action]
    if not cmd then return nil, 'Unknown addon command: ' .. action end
    local pos = {}
    ---@type Addon.Command
    local args = { action = action, options = {} }
    local i = 3
    while i <= #argv do
        local token = argv[i]
        if token:sub(1, 2) ~= '--' then
            pos[#pos+1] = token
        else
            local key, value = token:match('^%-%-([^=]+)=(.*)$')
            key = key or token:sub(3)
            local allowed = key == 'locale' or cmd[key] or key == 'workspace' and cmd.project
            if not allowed or args[key] ~= nil then return nil, 'Unexpected argument: ' .. token end
            if key == 'reset' or key == 'offline' or key == 'json' then
                if value then return nil, 'Unexpected value for --' .. key end
                args[key] = true
            else
                if not value then
                    i = i + 1
                    value = argv[i]
                    if value and value:sub(1, 2) == '--' then value = nil end
                end
                if not value or value == '' and key ~= 'value' then return nil, 'Missing value for --' .. key end
                if key == 'locale' then
                    messages.select(value)
                elseif key == 'option' then
                    local id, raw = value:match('^([^=]+)=(.*)$')
                    if not id or not files.name(id) then return nil, 'Expected --option <key>=<value>' end
                    if args.options[id] ~= nil then return nil, 'Repeated --option ' .. id end
                    args.options[id] = raw
                else
                    args[key] = value
                end
            end
        end
        i = i + 1
    end
    if #pos < cmd[1] or #pos > cmd[2] then return nil, 'Wrong number of arguments for ' .. action end
    if action ~= 'search' and pos[1] and not files.name(pos[1]) then return nil, 'Invalid package name: ' .. pos[1] end
    if not pos[1] and (args.from or args.path or next(args.options)) then
        return nil, '--from, --path and --option require a package name'
    end
    if args.workspace and not args.project then return nil, '--workspace requires --project.' end
    for _, key in ipairs { 'from', 'path', 'project', 'workspace' } do
        if args[key] and args[key]:find('^%a[%w+%.%-]*://') then return nil, 'Expected a local directory for --' .. key end
    end
    if pos[2] and not files.name(pos[2]) then return nil, 'Invalid option name: ' .. pos[2] end
    if (args.value or args.reset) and (not pos[2] or pos[3] or args.value and args.reset) then
        return nil, 'Provide an option name and only one of value, --value or --reset'
    end
    args.name, args.key, args.value = pos[1], pos[2], args.value or pos[3]
    return args
end

local function execute(args)
    require 'runtime.make-env'
    require 'filesystem.sync'
    require 'config'
    return require 'addon.manager'.run(args, print, function (message)
        io.stderr:write('addon: ', messages.error(message), '\n')
    end)
end

--- 解析声明包子命令并返回进程退出码。
---@param argv string[]
---@return integer
function M.run(argv)
    if not argv[2] or argv[2] == 'help' or argv[2] == '--help' or argv[3] == '--help' then
        print(messages.help(usage))
        return 0
    end
    local args, err = parse(argv)
    if not args then
        io.stderr:write('addon: ', messages.error(err or 'Invalid argument.'), '\n', messages.get('Run luals addon --help for usage.'), '\n')
        return 2
    end
    local ok, result, reason = pcall(execute, args)
    if not ok then
        io.stderr:write('addon: ', tostring(result), '\n')
        return 1
    end
    if reason then io.stderr:write('addon: ', messages.error(reason), '\n') end
    return result and 0 or 1
end

return M
