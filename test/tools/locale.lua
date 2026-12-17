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
    ['config.runtime.path'] = [=[Paths: {}

{name} "quoted" C:\lua]=],
}
]==],
    ['zh-cn'] = [[return { ['config.runtime'] = '运行环境' }]],
})
local entries = assert(load(files['zh-cn'], 'locale', 't', {}))()
lt.assertEquals(entries['config.runtime'], '运行环境')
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
