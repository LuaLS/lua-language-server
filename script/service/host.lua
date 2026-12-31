local time = require 'bee.time'
local registry = require 'service.registry'
local ipc = require 'service.ipc'
local queries = require 'service.queries'
local M = {}

local function idle(host)
    if host.active > 0 then return 0 end
    local seconds = host.server:getIdleTime()
    return math.floor(math.min(seconds, (time.monotonic() - host.last) / 1000))
end

local function status(host, request)
    local server = host.server
    local uri = request.path and ls.uri.encode(request.path)
    local matches = not uri or ls.scope.find(uri) ~= nil
    local workspaces = {}
    for _, scope in ipairs(server.scopes) do
        local root = scope.clientRoot or scope.uri
        if uri and (uri == root or ls.uri.relativePath(uri, root)) then
            matches = true
        end
        workspaces[#workspaces+1] = {
            path = ls.uri.decode(scope.uri),
            root = ls.uri.decode(root),
            ready = scope.ready == true,
            indexed = scope.indexStatus?.indexed or (scope.ready and #scope.uris or 0),
            files = scope.indexStatus?.found or (scope.ready and #scope.uris or 0),
            diagnostic = scope.diagnosticStatus,
        }
    end
    local info = server.client.params.clientInfo
    return {
        id = host.id, pid = require 'bee.subprocess'.get_id(),
        managed = host.managed, client = info?.name or 'LSP', clientVersion = info?.version,
        version = ls.env.version, protocol = registry.protocol,
        workspaces = workspaces, matches = matches, idle = idle(host),
        livetime = ls.args.LIVETIME, config = ls.args.CONFIGPATH,
        diagnostic = host.progress,
        task = request.task and host.tasks[request.task]?.status,
        encoding = server.positionEncoding,
        memory = request.memory and require 'tools.memory'.snapshot() or nil,
    }
end

local function stop(host)
    host.release()
    ls.eventLoop.stop()
end

local function activity(host)
    host.active = host.active + 1
    return ls.gc.node(function ()
        host.active = host.active - 1
        host.last = time.monotonic()
    end)
end

local function diagnose(host, request, emit) ---@async
    local progress = { current = 0, total = 0, state = 'running' }
    local task
    if request.async then
        local id, reason = registry.nextId(host.root, 'task')
        if not id then return nil, reason end
        progress.id = id
        task = { status = progress }
        host.tasks[id] = task
    end
    host.progress = progress
    local function run() ---@async
        local running <close> = activity(host)
        ls.await.background()
        ls.await.sleep(0.001)
        local ok, result, err = xpcall(queries.diagnostic, debug.traceback, host.server, request, progress, emit)
        if not ok then
            log.error(result)
            result, err = nil, 'Diagnostic failed.'
        end
        progress.state = result and 'done' or 'failed'
        progress.error = err
        if task then
            task.result = result
            local completed = host.completed
            completed[#completed+1] = progress.id
            if #completed > 8 then
                host.tasks[table.remove(completed, 1)] = nil
            end
        end
        return result, err
    end
    if task then
        ls.await.call(run)
        return { task = progress.id, state = progress.state }
    end
    return run()
end

local function dispatch(host, request, emit) ---@async
    local command = request.command
    if command == 'status' then return status(host, request) end
    if request.protocol ~= registry.protocol then
        return nil, 'Incompatible LuaLS session protocol.'
    end
    if command == 'kill' or command == 'close' then
        if not host.managed then return nil, 'Editor sessions must be closed in the editor.' end
        if not host.closing then
            host.closing = true
            ls.timer.wait(0.01, function () stop(host) end)
        end
        return { stopped = host.id }
    end
    if host.closing then return nil, 'Session is closing.' end
    local busy <close> = activity(host)
    if command == 'open' then
        if request.config and request.config ~= ls.args.CONFIGPATH
        or request.livetime and request.livetime ~= ls.args.LIVETIME then
            return nil, 'Session options differ. Use --new-session for a separate instance.'
        end
        return status(host, request)
    end
    if command == 'result' then
        local task = host.tasks[request.task]
        if not task then return nil, 'Task is no longer available.' end
        if task.status.error then return nil, task.status.error end
        return task.result or { task = request.task, state = 'running' }
    end
    if command == 'diagnostic' then
        if host.progress?.state == 'running' then return nil, 'A diagnostic is already running in this session.' end
        return diagnose(host, request, emit)
    end
    return queries.query(host.server, request)
end

--- 为当前语言服务建立只属于本次会话的本地查询入口。
---@param server LanguageServer
---@return boolean
---@return string?
function M.attach(server)
    local root, reason = registry.root()
    if not root then return false, reason end
    local id = ls.args.SERVE_ID
    if not id then id, reason = registry.nextId(root, 'session') end
    if not id then return false, reason end
    ---@class Service.Host
    ---@field closing? boolean
    ---@field progress? { state: string, total: integer, current: integer, id?: integer, error?: string }
    local host = {
        root = root, id = id, server = server, managed = ls.args.SERVE_PATH ~= nil,
        last = time.monotonic(), active = 0, tasks = {}, completed = {},
    }
    local close, err = ipc.listen(registry.address(root, id), function (request, emit) ---@async
        return dispatch(host, request, emit)
    end)
    if not close then return false, err end
    local timer
    host.release = function ()
        timer?:remove()
        close()
        server.releaseSession = nil
    end
    server.releaseSession = host.release
    local lifetime = ls.args.LIVETIME
    if host.managed and lifetime then
        timer = ls.timer.loop(1, function ()
            if idle(host) >= lifetime then stop(host) end
        end)
    end
    return true
end

--- 使用语言服务的工作区与文档管理启动无编辑器会话。
---@param server LanguageServer
---@return boolean
---@return string?
function M.start(server)
    local path = ls.args.SERVE_PATH
    if not path then return false, 'Missing session path.' end
    local uri = ls.uri.encode(path)
    local single = require 'bee.filesystem'.is_regular_file(path)
    ---@type LSP.InitializeParams
    local params = { clientInfo = { name = 'CLI' }, capabilities = { textDocument = { diagnostic = {} } } }
    if not single then params.workspaceFolders = { { uri = uri, name = path } } end
    server:startIdleGC()
    server:initializing(params)
    server:initialized()
    if single then
        local text = ls.util.loadFile(path)
        if not text then return false, 'Cannot read ' .. path end
        ls.file.setServerText(uri, text)
        ls.file.setClientText(uri, text, 1)
        server:addFolder(uri, uri, true)
    end
    if #server.scopes == 0 then return false, 'No valid workspace.' end
    return M.attach(server)
end

return M
