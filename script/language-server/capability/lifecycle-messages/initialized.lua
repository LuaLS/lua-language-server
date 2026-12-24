ls.capability.register('initialized', function (server, params, task)

    server:initialized()
end, { needInitialized = false })
