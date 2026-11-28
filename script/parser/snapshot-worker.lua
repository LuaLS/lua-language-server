local snapshot = require 'parser.snapshot'

local function resolve(method, input)
    assert(method == 'parse')
    return snapshot.parse(input.text, input.options)
end

return { resolve = resolve }
