local catch = require 'test.catch'

local prefix = '---@type table<string, table<integer, Item?>?>\r\nlocal '
local text, marks = catch(prefix .. '<?result?> = <!items!>[<??>]', '!?')
lt.assertEquals(text, prefix .. 'result = items[]')
lt.assertEquals(#marks['?'], 2)
lt.assertEquals(marks['?'][1], { #prefix, #prefix + 6 })
lt.assertEquals(marks['?'][2], { #prefix + 15, #prefix + 15 })
lt.assertEquals(marks['!'][1], { #prefix + 9, #prefix + 14 })

local raw, empty = catch('?>!>', '!?')
lt.assertEquals(raw, '?>!>')
lt.assertEquals(#empty['?'], 0)
lt.assertEquals(#empty['!'], 0)
