---@async
ls.capability.register('$/status/refresh', function (server, params, task)
    server:refreshStatusReporting()
end)
