ls.capability.register('exit', function (server)
    server.releaseSession?()
    ls.watch.stop()
    if server.options?.transport == 'socket' then
        server.transport.io:close()
    end
    if server.status == 'shutdown' then
        os.exit(0)
    else
        os.exit(1)
    end
end, { needInitialized = false, validAfterShutdown = true })
