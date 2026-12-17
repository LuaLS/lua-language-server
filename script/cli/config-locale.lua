local _, source = ...
local root = source:match('^(.*)script[/\\]cli[/\\]') or ''

return {
    ['en-us'] = dofile(root .. 'locale/en-us/setting.lua'),
    ['zh-cn'] = dofile(root .. 'locale/zh-cn/setting.lua'),
}
