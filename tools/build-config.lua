local standalone = ... ~= 'tools.build-config'
if standalone then
    local root = arg[0]:match('^(.*[/\\])tools[/\\]') or './'
    package.path = root .. 'script/?.lua;' .. root .. 'script/?/init.lua;' .. root .. 'script/tools/?.lua;' .. root .. 'script/tools/?/init.lua;' .. package.path
    require 'luals'
end

local builder = require 'cli.build-config'
if not standalone then
    return builder
end

os.exit(builder.run(arg[1], arg[2]), true)
