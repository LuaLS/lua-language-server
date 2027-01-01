for _, language in ipairs(require 'runtime.locales'.names) do
    local root = ls.env.ROOT_PATH .. '/locale/' .. language
    local translations = dofile(root .. '/script.lua')
    for name, message in pairs(require 'feature.diagnostic.syntax-messages') do
        local text = translations[message]
        assert(text and text ~= '' and text ~= 'Unknown syntax error.', language .. '/' .. name)
        lt.assertEquals(ls.locale.get(message, language), text)
    end
    local meta = dofile(root .. '/meta.lua')
    assert(meta.HOVER_VIEW_DOCUMENTS and meta.HOVER_VIEW_DOCUMENTS ~= '')
    for _, version in ipairs { '51', '52', '53', '54', '55', 'JIT' } do
        for _, prefix in ipairs { 'HOVER_DOCUMENT_LUA', 'HOVER_NATIVE_DOCUMENT_LUA' } do
            local key = prefix .. version
            local template = assert(meta[key], language .. '/' .. key)
            local rendered, count = template:gsub('{}', 'pdf-print')
            lt.assertEquals(count, 1, key)
            lt.assertEquals(ls.locale.get(key, language) % { 'pdf-print' }, rendered)
        end
    end
end

for input, expected in pairs {
    ['zh-Hant'] = 'zh-tw', ['zh_HK'] = 'zh-tw', ['zh-TW'] = 'zh-tw', ['zh-Hans-TW'] = 'zh-cn',
    ['zh-Hant-HK'] = 'zh-tw', ja = 'ja-jp', ['ja_JP.UTF-8'] = 'ja-jp',
    ['pt-BR'] = 'pt-br', ['es-MX'] = 'es-419', es = 'es-419', fr = 'en-us',
} do
    lt.assertEquals(ls.locale.resolve(input), expected)
end

local argsLocale = ls.args.LOCALE
ls.args.LOCALE = 'auto'
ls.locale.select('zh-CN')
lt.assertEquals(ls.locale.get('config.runtime'), '运行环境')
lt.assertEquals(ls.locale.get('config.runtime.path'), '查找 Lua 模块时使用的路径模板。\n例如，`{}` 中的 `?` 会替换为模块路径。')
lt.assertEquals(~'Undefined global `{}`.' % { 'foo' }, '未定义的全局变量 `foo`。')
lt.assertEquals(ls.locale.get('unknown.key'), 'unknown.key')
ls.locale.select('../../zh-cn')
lt.assertEquals(ls.locale.get('config.runtime'), 'Runtime')
ls.args.LOCALE = 'zh_CN'
ls.locale.select('en-US')
lt.assertEquals(ls.locale.get('config.runtime'), '运行环境')
ls.args.LOCALE = 'en-us'
ls.locale.select('zh-CN')
lt.assertEquals(ls.locale.get('config.runtime'), 'Runtime')
ls.args.LOCALE = argsLocale
ls.locale.select()

local organize = assert(loadfile(ls.env.ROOT_PATH .. '/tools/locale.lua'))('locale-tool')
local files = assert(organize {
    ['en-us'] = [==[
return {
    ['config.runtime'] = 'Runtime',
    ['message'] = '{name} is at {line}',
    ['config.runtime.path'] = [=[Paths: {}

{name} "quoted" C:\lua]=],
}
]==],
    ['zh-cn'] = [[return { ['config.runtime'] = '运行环境', ['message'] = '第 {line} 行的 {name}' }]],
})
local entries = assert(load(files['zh-cn'], 'locale', 't', {}))()
lt.assertEquals(entries['config.runtime'], '运行环境')
lt.assertEquals(entries.message % { name = 'item', line = 5 }, '第 5 行的 item')
lt.assertEquals(entries['config.runtime.path'], 'Paths: {}\n\n{name} "quoted" C:\\lua')
assert(files['zh-cn']:find('TODO', 1, true))
lt.assertEquals(organize(files), files)

local migrated = assert(organize {
    ['en-us'] = [==[
config.runtime =
'Runtime'

config.runtime.path =
[=[Path
{}]=]
]==],
})
local legacyEntries = assert(load(migrated['en-us'], 'locale', 't', {}))()
lt.assertEquals(legacyEntries['config.runtime'], 'Runtime')
lt.assertEquals(legacyEntries['config.runtime.path'], 'Path\n{}')
assert(not organize { ['en-us'] = 'return { bad = 1 }' })
