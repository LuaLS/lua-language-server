local platform = require 'bee.platform'
local subprocess = require 'bee.subprocess'
local native = require 'luals.native'
local time = require 'bee.time'
local thread = require 'bee.thread'
local registry = require 'service.registry'
local ipc = require 'service.ipc'
local M = {}

local function launch(root, request)
    local id, reason = registry.nextId(root, 'session')
    if not id then return nil, reason end
    local windows = platform.os == 'windows'
    if windows and not native.releaseStdio
    or not windows and not native.spawnDetached then
        return nil, 'Rebuild the LuaLS executable to enable detached sessions.'
    end
    local logPath = root .. '/logs/' .. id
    local exe, pathError = require 'bee.sys'.exe_path()
    if not exe then return nil, pathError end
    local args = {
        '--serve-path=' .. request.path,
        '--serve-id=' .. id,
        '--livetime=' .. (request.livetime or 600),
        '--log-path=' .. logPath,
        request.config and '--config-path=' .. request.config or nil,
    }
    local child, pid
    if windows then
        child, reason = subprocess.spawn {
            exe, args, detached = true, console = 'disable', hideWindow = true,
        }
        if not child then return nil, tostring(reason) end
        pid = child:get_id()
    else
        pid = native.spawnDetached(exe:string(), table.unpack(args))
        if not pid then return nil, 'Cannot launch the background session.' end
    end
    local function running()
        if child then return child:is_running() end
        return native.processAlive(pid)
    end
    local deadline = time.monotonic() + 15000
    repeat
        if not running() then
            child?:wait()
            return nil, 'Session failed to start. See ' .. logPath .. '/service.log'
        end
        local session = ipc.request(root, id, { command = 'status' }, nil, 1000)
        if session and session.pid == pid then
            child?:detach()
            return session
        end
        thread.sleep(20)
    until time.monotonic() >= deadline
    child?:detach()
    return nil, 'Timed out starting session #' .. id
end

local function sessions(root, request)
    local probe = {
        command = 'status', path = request.path, task = request.task, memory = request.command == 'status',
    }
    local ids = request.session and { request.session } or registry.list(root)
    local found = {}
    for _, id in ipairs(ids) do
        local item, err = ipc.request(root, id, probe, nil, 2000)
        if item then
            if (not request.path or item.matches) and (not request.task or item.task) then
                found[#found+1] = item
            end
        elseif request.session or err?:find('Timed out', 1, true) then
            return nil, err
        end
    end
    if #found == 0 then
        if request.task then return nil, 'Task is not available: ' .. request.task end
        if request.session then return nil, 'Target does not belong to session #' .. request.session end
    end
    return found
end

local function choose(root, request)
    if request.new then return launch(root, request) end
    local items, err = sessions(root, request)
    if not items then return nil, err end
    if #items == 0 then
        if request.command == 'open' or request.command == 'diagnostic' and request.path and not request.file then
            return launch(root, request)
        end
        return nil, 'No matching session. Run luals open <path> first.'
    end
    local best, tied, score
    for _, item in ipairs(items) do
        local priority = item.managed and 2 or 1
        if item.version ~= ls.env.version or item.protocol ~= registry.protocol then priority = 0 end
        if not score or priority > score then
            best, score, tied = item, priority, false
        elseif priority == score then
            tied = true
        end
    end
    if score == 0 and not request.session and not request.task then
        return nil, 'Only other LuaLS versions match. Use luals status, then --session <id> or open --new-session.'
    end
    if tied then return nil, 'Multiple matching sessions. Use luals status and --session <id>.' end
    if not best then return nil, 'No matching session.' end
    if best.protocol ~= registry.protocol then return nil, 'Incompatible LuaLS protocol for session #' .. best.id end
    return best
end

local function shutdown(root, items, request)
    local stopped = {}
    for _, session in ipairs(items) do
        if session.managed and session.protocol ~= registry.protocol then
            return nil, 'Incompatible protocol for #' .. session.id
        end
    end
    for _, session in ipairs(items) do
        if session.managed then
            local ack, err = ipc.request(root, session.id, request, nil, 3000)
            if not ack then return nil, err end
            stopped[#stopped+1] = session.id
        elseif request.session or request.command == 'close' then
            return nil, 'Editor sessions must be closed in the editor.'
        end
    end
    local deadline = time.monotonic() + 3000
    for _, id in ipairs(stopped) do
        while ipc.request(root, id, { command = 'status' }, nil, 500) do
            if time.monotonic() >= deadline then return nil, 'Session is still closing: #' .. id end
            thread.sleep(10)
        end
    end
    return { stopped = stopped }
end

local function selectSession(root, request)
    if request.command == 'open' or request.command == 'diagnostic' and request.path and not request.file then
        local lock <close>, reason = registry.lock(root, 'open')
        if not lock then return nil, reason end
        return choose(root, request)
    end
    return choose(root, request)
end

--- 发现并选择会话，必要时只为显式打开或目录诊断启动后台。
---@param request table
---@param emit fun(event: table)
---@return table?
---@return string?
function M.run(request, emit)
    local root, reason = registry.root()
    if not root then return nil, reason end
    request.protocol = registry.protocol
    if request.command == 'status' or request.command == 'kill' then
        local items, err = sessions(root, request)
        if not items then return nil, err end
        if request.command == 'kill' then return shutdown(root, items, request) end
        return { sessions = items }
    end
    local session, err = selectSession(root, request)
    if not session then return nil, err end
    if request.command == 'close' then return shutdown(root, { session }, request) end
    local result, failure = ipc.request(root, session.id, request, emit)
    if result then
        result.session = session.id
        result.client = session.client
        result.version = session.version
        result.managed = session.managed
    end
    return result, failure
end

return M
