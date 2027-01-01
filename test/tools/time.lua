local time = require 'bee.time'

do
    ls.util.withDuration(function ()
        for _ = 1, 1000000 do
            local _ = os.clock()
        end
    end, function (duration)
        print(test.message('{} average: {%.2f} ns') % { 'os.clock', duration * 1000 })
    end)
end

do
    ls.util.withDuration(function ()
        for _ = 1, 1000000 do
            local _ = time.monotonic()
        end
    end, function (duration)
        print(test.message('{} average: {%.2f} ns') % { 'time.monotonic', duration * 1000 })
    end)
end

do
    ls.util.withDuration(function ()
        for _ = 1, 1000000 do
            local _ = time.thread()
        end
    end, function (duration)
        print(test.message('{} average: {%.2f} ns') % { 'time.thread', duration * 1000 })
    end)
end
