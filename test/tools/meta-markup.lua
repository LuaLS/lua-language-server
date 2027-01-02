local markup = require 'metaprogram.markup'
local render = markup.render
local manual = 'https://www.lua.org/manual/5.4/'
local links = {
    api = manual .. '#pdf-print',
    chapter = manual .. '#3.1',
    query = manual .. '?a=1&b=2',
    command = 'command:extension.lua.doc',
    http = 'http://example.org',
    injected = manual .. '>) ![x](<https://example.org',
    newline = manual .. '\n',
}
local md = markup.environment(links)

local raw = '`*`\r\n![](https://example.org)\n![img][id]\n[id]: https://example.org\n<img src="x"> www.example.org a@example.org'
local escaped = assert(render(raw))
assert(render(md.text(raw)) == escaped)
assert(render(raw, true) == raw)
assert(render(md.text(raw), true) == raw)
assert(not escaped:find('[!%[%]<:%.@`*]'))
assert(render(md.concat(raw, md.bold('说明'))) == escaped .. '**说明**')
assert(render(md.concat(md.text(raw), md.bold('说明')), true) == raw .. '说明')

local target = md.links.api
local api = links.api
links.api = manual .. '?secret'
target.url = links.api
local link = md.link('print', target)
link.url = links.api
assert(render(link) == '[print](<' .. api .. '>)')
assert(render(md.link('章节', md.links.chapter)) == '[章节](<' .. links.chapter .. '>)')
assert(render(md.link('query', md.links.query)) == '[query](<' .. manual .. '?a=1&amp;b=2>)')
assert(render(md.concat('!', link)) == '&#33;[print](<' .. api .. '>)')
assert(render(md.link('](command:x)', target)) == '[&#93;&#40;command&#58;x&#41;](<' .. api .. '>)')
assert(render(link, true) == 'print')
assert(not md.links.command and not md.links.http and not md.links.injected and not md.links.newline)
assert(not md.link('x', api))
assert(not md.link('x', { url = api }))
assert(not md.link('x', markup.environment(links).links.api))
assert(not md.link('x', nil))
assert(not render(target))
assert(not render({ kind = 'link', value = 'x', extra = api }))
local forged = setmetatable({}, {
    __index = error,
    __pairs = error,
    __len = error,
    __tostring = error,
})
assert(not md.concat(link, forged))
assert(not md.text(forged))
assert(not md.link('x', forged))
assert(not render(forged))

local code = '  ```\r\n````\r![x](https://example.org)\n'
local block = md.block(code, 'lua')
local doc = md.concat(md.concat('a', block), link)
assert(render(doc) == 'a\n\n`````lua\n  ```\n````\n![x](https://example.org)\n\n`````\n\n' .. assert(render(link)))
assert(render(doc, true) == 'a\n\n' .. code .. '\n\nprint')
assert(render(md.code('a\rb')) == '```\na\nb\n```')
assert(render(md.code('```a`')) == '```` ```a` ````')
assert(render(md.concat(md.code('a'), '', md.code('b'))) == '`a`&#8203;`b`')
assert(not md.block('x', 'lua\n```'))
assert(render(md.concat('    ', md.code('x'))) == '&#32;   `x`')

for _, searcher in ipairs { '', '?.lua', '`?/init.lua`', 'line1\r\nline2' } do
    local item = markup.module { uri = 'file:///pack.lua', path = 'pack.lua', searcher = '/' .. searcher }
    local expected = assert(render(md.code(searcher)))
    assert(render(item) == '* [pack.lua](file:///pack.lua) （搜索路径：' .. expected .. '）')
    assert(render(item, true) == 'pack.lua （搜索路径：' .. searcher .. '）')
end
