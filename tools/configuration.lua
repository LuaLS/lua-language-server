local moduleName = ...
if moduleName ~= 'tools.configuration' and arg[0]:match('[/\\]configuration%.lua$') then
    return dofile((arg[0]:gsub('configuration%.lua$', 'build-config.lua')))
end

return require 'cli.configuration'
