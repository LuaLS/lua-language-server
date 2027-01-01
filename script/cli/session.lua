local messages = require 'cli.messages'
local fs = require 'bee.filesystem'
local M = {}

local options = {
    status = { session = true, task = true },
    open = { livetime = true, config = true, ['new-session'] = true, session = true },
    diagnostic = { session = true, jsonl = true, async = true },
    hover = { session = true },
    completion = { session = true, input = true, item = true },
    definition = { session = true },
    references = { session = true },
    symbols = { session = true },
    close = { session = true },
    kill = { session = true },
    result = {},
}
local flags = { json = true, jsonl = true, async = true, ['new-session'] = true }
local function positive(word)
    local value = word and word:match('^%d+$') and tonumber(word)
    if math.type(value) == 'integer' and value > 0 then return value end
    return nil
end

--- 判断命令是否由后台会话处理。
---@param command string
---@return boolean
function M.hasCommand(command)
    return options[command] ~= nil
end

local function parse()
    local command = arg[1]
    local allowed = options[command]
    if not allowed then return nil, 'Unknown command. See luals help.' end
    local positional, req = {}, { command = command }
    local i = 2
    while arg[i] do
        local word = arg[i]
        local key, value = word:match('^%-%-([^=]+)=?(.*)$')
        if not key then
            positional[#positional+1] = word
        elseif key ~= 'json' and key ~= 'locale' and not allowed[key] then
            return nil, 'Unexpected option: ' .. word
        elseif flags[key] then
            if value ~= '' then return nil, 'Unexpected value for --' .. key end
            req[key == 'new-session' and 'new' or key] = true
        else
            local inline = word:find('=', 1, true)
            if value == '' and not inline then
                i = i + 1
                value = arg[i]
            end
            if key == 'locale' then
                if not value or value == '' or value:sub(1, 2) == '--' then return nil, 'Missing value for --locale' end
                messages.select(value)
            elseif key == 'input' or key == 'item' then
                if not value or value == '' or not inline and value:sub(1, 2) == '--' then
                    return nil, 'Expected text for --' .. key
                end
                req[key] = value
            elseif key == 'config' then
                if not value or not fs.is_regular_file(value) then return nil, 'Expected a file for --config.' end
                req.config = fs.canonical(fs.path(value)):string()
            else
                req[key] = positive(value)
                if not req[key] then return nil, 'Expected a positive integer for --' .. key end
            end
        end
        i = i + 1
    end
    if req.jsonl and (req.json or req.async) then return nil, '--jsonl conflicts with --json and --async.' end
    local target = positional[1]
    local location = command == 'hover' or command == 'definition' or command == 'references'
                  or command == 'completion'
    if #positional > (location and 3 or 1) then return nil, 'Too many arguments.' end
    if command == 'result' then
        req.task = positive(target)
        if not req.task then return nil, 'Usage: luals result <task>' end
        return req
    end
    if command == 'symbols' then
        req.query = target or ''
        if req.session then return req end
        target = '.'
    end
    if location then
        req.line, req.character = positive(positional[2]), positive(positional[3])
        if not req.line or not req.character then return nil, 'Expected <file> <line> <character> (one-based).' end
    end
    if target and target:match('^#%d+$') and not location and command ~= 'open' then
        if req.session then return nil, 'Specify a session only once.' end
        req.session = positive(target:sub(2))
        if not req.session then return nil, 'Invalid session number.' end
        target = nil
    end
    if req.new and req.session then return nil, '--new-session conflicts with --session.' end
    if target then
        if command == 'kill' then return nil, 'Usage: luals kill [--session <id>]' end
        req.file = fs.is_regular_file(target)
        if not req.file and (location or not fs.is_directory(target)) then
            return nil, 'Path not found: ' .. target
        end
        req.path = fs.canonical(fs.path(target)):string()
    elseif command == 'open' or not req.session and command ~= 'status' and command ~= 'kill' then
        return nil, 'Expected a path or --session <id>. See luals help.'
    end
    return req
end

local function showProgress(progress)
    if not progress then return end
    print('  {}diagnostic {} {}/{}' % {
        progress.id and 'Task ' .. progress.id .. '  ' or '', progress.state, progress.current, progress.total,
    })
end

local function showSession(item)
    print('#{}  {}{}  LuaLS {}  protocol {}  PID {}  idle {}s' % {
        item.id, item.client, item.clientVersion and ' ' .. item.clientVersion or '',
        item.version, item.protocol, item.pid, item.idle,
    })
    local memory = item.memory
    if memory then
        local line = '  Lua memory {%.1f} MiB' % { memory.luaBytes / 1048576 }
        if memory.residentBytes then line = line .. '  resident {%.1f} MiB' % { memory.residentBytes / 1048576 } end
        if memory.privateBytes then line = line .. '  private commit {%.1f} MiB' % { memory.privateBytes / 1048576 } end
        print(line)
    end
    for _, workspace in ipairs(item.workspaces) do
        print('  {}  {} {}/{}' % {
            workspace.path, workspace.ready and 'ready' or 'indexing', workspace.indexed, workspace.files,
        })
        showProgress(workspace.diagnostic)
    end
    showProgress(item.task or item.diagnostic)
end

local function showLocations(items)
    for _, item in ipairs(items) do
        local location = item.location or item
        local start = location.range?.start or location.targetSelectionRange?.start
        local uri = location.uri or location.targetUri
        if not start or not uri then
            print(ls.json.beautify(item))
        else
            print('{}:{}:{}{}' % {
                ls.uri.decode(uri), start.line + 1, start.character + 1, item.name and '  ' .. item.name or '',
            })
        end
    end
end

local function showCompletions(items)
    for _, item in ipairs(items) do
        print(item.type and '{}  {}' % { item.label, item.type } or item.label)
        if item.documentation then
            print(item.documentation)
        elseif item.detail and item.detail ~= item.type then
            print(item.detail)
        end
    end
end

local function pretty(result, command)
    if result.sessions then
        if #result.sessions == 0 then print(messages.get('No active LuaLS sessions.')) end
        for _, item in ipairs(result.sessions) do showSession(item) end
    elseif result.workspaces then
        showSession(result)
    elseif result.stopped then
        print(messages.get('Stopped {} CLI sessions.') % { #result.stopped })
    else
        print('#{}  {}  LuaLS {}{}' % { result.session, result.client, result.version,
            result.unsaved and '  (includes unsaved editor text)' or '' })
        if result.task then
            print(messages.get('Task {}  {}') % { result.task, result.state })
        elseif result.diagnostics then
            require 'cli.check'.pretty(result.diagnostics)
            print(messages.get('Checked {} files, {} diagnostics') % { result.files, result.count })
        elseif result.result?.contents?.value then
            print(result.result?.contents?.value)
        elseif result.result?[1] then
            if command == 'completion' then
                showCompletions(result.result)
            else
                showLocations(result.result)
            end
        else
            print(messages.get('No result.'))
        end
    end
end

local function output(data)
    io.stdout:write(ls.json.encode(data), '\n')
    io.stdout:flush()
end

--- 解析会话命令并将机器输出和交互式进度分流。
---@return integer
function M.run()
    local req, reason = parse()
    local json = ls.util.arrayHas(arg, '--json')
    local jsonl = ls.util.arrayHas(arg, '--jsonl') and not json
    local result
    if req then
        require 'runtime.make-env'
        req.interactive = not json and not jsonl and not req.async and req.command == 'diagnostic' and require 'cli.terminal'(false)
        result, reason = require 'service.client'.run(req, function (event)
            if jsonl then
                output(event)
            elseif req.interactive then
                io.stderr:write('\r', messages.get('Checking {}/{}') % { event.current, event.total }, '    ')
                io.stderr:flush()
            end
        end)
        if req.interactive then io.stderr:write('\r                                 \r') end
    end
    if not result then
        reason = reason or 'Session request failed.'
        if json or jsonl then
            output { type = 'error', error = reason }
        else
            io.stderr:write(messages.error(reason), '\n')
        end
        return 2
    end
    if jsonl then
        result.type = 'done'
        output(result)
    elseif json then
        output(result)
    else
        pretty(result, req.command)
    end
    return 0
end

return M
