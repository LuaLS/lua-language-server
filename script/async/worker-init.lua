return function (options)
    local channel = require 'bee.channel'
    local time    = require 'bee.time'
    local thread  = require 'bee.thread'
    local async   = require 'bee.async'

    require 'luals'

    ls.threadName = options.name
    thread.setname(options.name)

    local logChannel = assert(channel.query('log'), 'log channel not found')

    ---@type Log
    ---@diagnostic disable-next-line: lowercase-global
    log = New 'Log' {
        clock = function ()
            return time.monotonic() / 1000.0
        end,
        time  = function ()
            return time.time() // 1000
        end,
        level = options.logLevel,
        print = function (timeStamp, level, sourceStr, message)
            logChannel:push(options.name, timeStamp, level, sourceStr, message)
            return true
        end,
    }

    if options.tracy then
        ls.tracy = require 'tools.tracy' (options.root)
    end
    log.info('Worker ready!')

    xpcall(function ()
        if not options.debugger then
            return
        end
        local dbg = require 'debugger'
        if options.debugger.attach then
            dbg:attach {}
        else
            dbg:start(options.debugger.address)
            if options.debugger.wait then
                dbg:event 'wait'
            end
        end
    end, log.warn)

    local requestChannel  = assert(channel.query(options.name .. '-request'), options.name .. '-request channel not found')
    local responseChannel = assert(channel.query(options.name .. '-response'), options.name .. '-response channel not found')

    if options.memLimit then
        require 'tools.mem-guard'.enable(options.memLimit)
    end

    local module = require(options.entry)
    local release <close> = function ()
        responseChannel:push(false)
    end
    responseChannel:push(false, collectgarbage('count'))

    local function resolve(request)
        log.verb('Recieved request:', request.method)
        local method = request.method
        local params = request.params
        local result = table.pack(module.resolve(method, params))
        log.verb('Resolved result:', request.method)
        return result
    end

    local events <close> = assert(async.create(16))
    local fd = requestChannel:fd() --[[@as bee.socket.fd]]
    assert(events:associate(fd))
    while true do
        assert(events:submit_poll(fd, true))
        for _, _, status in events:wait() do
            if status ~= async.SUCCESS then
                return
            end
            while true do
                local ok, request = requestChannel:pop()
                if not ok then break end
                local suc, result = xpcall(resolve, log.error, request)
                local heap = collectgarbage('count')
                if not request.id then
                    responseChannel:push(false, heap)
                elseif suc then
                    responseChannel:push({ id = request.id, result = result }, heap)
                else
                    responseChannel:push({ id = request.id, error = result }, heap)
                end
            end
        end
    end
end
