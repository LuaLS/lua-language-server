local messages = require 'cli.messages'
local fs = require 'bee.filesystem'
local subprocess = require 'bee.subprocess'
local session = require 'cli.session'
local M = {}

local commands = { help = true, version = true, check = true, addon = true }
local tools = {
    help = true, version = true, check = true, doc = true,
    ['doc-update'] = true, visualize = true, ['build-config'] = true, test = true,
}

local function split(line)
    local words, word = {}, {}
    local quote
    local i = 1
    while i <= #line do
        local c = line:sub(i, i)
        if c == quote then
            quote = nil
        elseif not quote and (c == '"' or c == "'") then
            quote = c
            word[#word+1] = ''
        elseif not quote and c:match('%s') then
            if #word > 0 then
                words[#words+1] = table.concat(word)
                word = {}
            end
        else
            word[#word+1] = c
        end
        i = i + 1
    end
    if quote then return nil, 'Unclosed quote.' end
    if #word > 0 then words[#words+1] = table.concat(word) end
    return words
end

local function execute(exe, words)
    local command = words[1]
    local tool = command:match('^%-%-([^=]+)')
    if not commands[command] and not session.hasCommand(command) and not tools[tool] then
        io.stderr:write(messages.get("Unknown command. Type 'help' for a list of commands."), "\n")
        return
    end
    local child, reason = subprocess.spawn { exe, words, stdout = io.stdout, stderr = io.stderr }
    if not child then
        io.stderr:write(reason or messages.get('Unable to start LuaLS.'), '\n')
        return
    end
    child:wait()
end

--- 逐行执行终端输入的命令，退出时保留后台会话。
---@return integer
function M.run()
    local exe, reason = require 'bee.sys'.exe_path()
    if not exe then
        io.stderr:write(reason or messages.get('Unable to locate LuaLS.'), '\n')
        return 2
    end
    local root = fs.absolute(fs.path(arg[0])):parent_path():string()
    print('LuaLS ' .. require 'runtime.version'.getVersion(root))
    print(messages.get("Type 'help' for commands or 'exit' to quit."))
    while true do
        io.write('> ')
        io.flush()
        local line = io.read('l')
        if not line then
            print()
            return 0
        end
        local words, err = split(line)
        if not words then
            io.stderr:write(messages.error(err), '\n')
        elseif words[1] == 'exit' and #words == 1 then
            return 0
        elseif words[1] then
            execute(exe, words)
        end
    end
end

return M
