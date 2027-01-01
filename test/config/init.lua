require 'config'
require 'scope'

local template = require 'config.template'
local snapshot = require 'parser'

do
    -- 配置模板：默认值、校验器与加载器
    assert(template['Lua.runtime.version'].default == 'Lua 5.5')
    assert(template['Lua.runtime.version']:checker 'Lua 5.1')
    assert(not template['Lua.runtime.version']:checker 'Lua 4.0')

    assert(template['Lua.runtime.path']:checker { '?.lua' })
    assert(template['Lua.runtime.path']:loader { '?/init.lua' }[1] == '?/init.lua')

    local nss = template['Lua.runtime.nonstandardSymbol']
    assert(nss:loader { '?' }[1] == nil)
    assert(nss:loader { '?.' }[1] == '?.')
    assert(nss:loader { '//', 'continue' }[2] == 'continue')

    assert(template['Lua.runtime.builtin'].default.basic == 'default')
    assert(template['Lua.runtime.builtin']:checker { basic = 'enable' })
    assert(not template['Lua.runtime.builtin']:checker { basic = 'maybe' })

    local severity = template['Lua.diagnostics.severity']
    assert(severity:checker { ['unused-local'] = 'Error' })
    assert(not severity:checker { ['unused-local'] = 'Fatal' })
    assert(severity:checker(42) == false)
    assert(severity:loader { ['unused-local'] = 'Warning!' }['unused-local'] == 'Warning!')

    assert(template['Lua.diagnostics.groupSeverity']:checker { unused = 'Fallback' })
    assert(not template['Lua.diagnostics.groupSeverity']:checker { unused = 'Whatever' })

    assert(template['Lua.hint.enable'].default == true)
    assert(template['Lua.hint.paramName'].default == 'Literal')
    assert(template['Lua.codeLens.enable'].default == true)
    assert(template['Lua.language.completeAnnotation'].default == false)
    assert(template['Lua.diagnostics.workspaceDelay'].default == 3000)
    assert(template['Lua.diagnostics.workspaceDelay']:loader(3.5) == 3)
    assert(template['files.exclude'].default['**/.git'] == true)
    local config = ls.config.create(test.rootUri)
    config:setClient('files.exclude', 'configuredByTheme')
    lt.assertEquals(config:get(test.rootUri, 'files.exclude'), template['files.exclude'].default)
    local exclude = template['files.exclude']
    assert(not exclude:checker('configuredByTheme'))
    assert(exclude:loader('configuredByTheme') == nil)
    assert(exclude:checker({ ['**/tmp'] = false }))
    assert(exclude:loader({ ['**/tmp'] = false })['**/tmp'] == false)
    assert(exclude:loader({ '**/build' })['**/build'] == true)
    assert(template['Lua.workspace.checkThirdParty']:checker 'Ask')
    assert(template['Lua.workspace.checkThirdParty']:checker(true))
    assert(template['editor.acceptSuggestionOnEnter'].default == 'on')
end

do
    local config = ls.config.create(test.rootUri)
    local rc = test.rootUri .. '/.luarc.json'
    local key = 'Lua.runtime.environment'
    local rules = {
        ['[**/fxmanifest.lua]'] = { ['runtime.environment'] = 'Manifest' },
        ['[resources/[cars]/*.lua]'] = { ['runtime.environment'] = 'Cars' },
        ['[resources/[cars]/client.lua]'] = { ['runtime.environment'] = '' },
        ['[*.test.lua]'] = { ['runtime.environment'] = 'Test' },
        ['[my scripts/demo?.lua]'] = { ['runtime.environment'] = 'Demo' },
    }
    assert(config:applyRC(rc, rules))
    assert(not config:applyRC(rc, rules))
    local function check(path, expected)
        lt.assertEquals(config:get(ls.uri.normalize(test.rootUri .. '/' .. path), key), expected)
    end
    check('fxmanifest.lua', 'Manifest')
    check('resources/[trucks]/demo/fxmanifest.lua', 'Manifest')
    check('resources/[cars]/test.lua', 'Cars')
    check('resources/[cars]/client.lua', '')
    check('x.test.lua', 'Test')
    check('sub/x.test.lua', '')
    check('resources/[cars]/sub/x.lua', '')
    check('resources/c/test.lua', '')
    check('otherfxmanifest.lua', '')
    check('my scripts/demo1.lua', 'Demo')
    check('my scripts/demo12.lua', '')
    check('fxmanifest.lua/main.lua', '')
    assert(config:applyRC(rc, {}))
    check('fxmanifest.lua', '')
end

local config = ls.config.create(test.rootUri)

do
    -- 作用域配置的继承、校验与回退
    assert(config:get(test.fileUri, 'Lua.runtime.version') == 'Lua 5.5')
    assert(config:get(test.fileUri, 'Lua.completion.showWord') == 'Fallback')
    lt.assertEquals(config:get(test.fileUri, 'Lua.workspace.ignoreDir'), { '.vscode', 'CVS' })
    assert(config:get(test.fileUri, 'Lua.completion.workspaceWord') == true)
    assert(config:get(test.fileUri, 'Lua.hint.enable') == true)
    assert(config:get(test.fileUri, 'Lua.codeLens.enable') == true)
    assert(config:get('', 'Lua.runtime.path')[2] == '?/init.lua')
    local noUri ---@type Uri?
    assert(config:get(noUri, 'Lua.completion.requireSeparator') == '.')
    assert(config:get('file:///other/place.lua', 'Lua.runtime.version') == nil)

    config:set(test.rootUri, 'Lua.runtime.version', 'Lua 5.1')
    assert(config:get(test.fileUri, 'Lua.runtime.version') == 'Lua 5.1')

    config:set(test.rootUri, 'Lua.runtime.version', 'Lua 4.0')
    assert(config:get(test.fileUri, 'Lua.runtime.version') == 'Lua 5.5')

    config:set(test.rootUri, 'Lua.diagnostics.workspaceDelay', 3.5)
    assert(config:get(test.fileUri, 'Lua.diagnostics.workspaceDelay') == 3)

    config:set(test.rootUri, 'Lua.runtime.nonstandardSymbol', { '?', '?.' })
    assert(config:get(test.fileUri, 'Lua.runtime.nonstandardSymbol')[1] == '?.')

    config:set(test.rootUri, 'Lua.runtime.nonstandardSymbol', nil)
    assert(#config:get(test.fileUri, 'Lua.runtime.nonstandardSymbol') == 0)

    local subUri = test.rootUri .. '/sub/file.lua'
    config:set(test.rootUri, 'Lua.completion.showWord', 'Disable')
    config:set(test.rootUri .. '/sub', 'Lua.completion.showWord', 'Enable')
    assert(config:get(subUri, 'Lua.completion.showWord') == 'Enable')
    assert(config:get(test.rootUri .. '/other.lua', 'Lua.completion.showWord') == 'Disable')

    config:set(test.rootUri .. '/sub', 'Lua.completion.showWord', 'Bad')
    assert(config:get(subUri, 'Lua.completion.showWord') == 'Fallback')

    config:set(test.rootUri, 'Lua.completion.showWord', nil)
    assert(config:get(subUri, 'Lua.completion.showWord') == 'Fallback')

    config:set(test.rootUri, 'Lua.diagnostics.workspaceDelay', nil)
    config:set(test.rootUri, 'Lua.runtime.version', nil)
end

do
    -- 客户端配置与 .luarc.json 的优先级
    config:applyClientConfig {
        runtime = {
            version = 'Lua 5.1',
            nonstandardSymbol = { '?.' },
        },
        completion = {
            showWord = 'BadValue',
        },
    }

    assert(config:get(test.fileUri, 'Lua.runtime.version') == 'Lua 5.1')
    assert(config:get(test.fileUri, 'Lua.runtime.nonstandardSymbol')[1] == '?.')
    assert(config:get(test.fileUri, 'Lua.completion.showWord') == 'Fallback')

    config:set(test.rootUri, 'Lua.runtime.version', 'Lua 5.3')
    assert(config:get(test.fileUri, 'Lua.runtime.version') == 'Lua 5.3')

    config:applyClientConfig {
        runtime = {
            version = 'Lua 5.2',
        },
    }

    assert(config:get(test.fileUri, 'Lua.runtime.version') == 'Lua 5.3')
    assert(config:get(test.fileUri, 'Lua.runtime.nonstandardSymbol')[1] == nil)

    config:applyClientConfig {
        diagnostics = {
            enable = false,
        },
    }

    assert(config:get(test.fileUri, 'Lua.diagnostics.enable') == false)
    assert(config:get(test.rootUri, 'Lua.runtime.version') == 'Lua 5.3')
end

do
    local rcUri = test.rootUri .. '/.luarc.json'

    assert(config:applyRC(rcUri, {
        runtime = {
            version = 'Lua 5.2',
        },
    }) == true)
    assert(config:get(test.fileUri, 'Lua.runtime.version') == 'Lua 5.2')

    assert(config:applyRC(rcUri, {
        runtime = {
            version = 'Lua 5.2',
        },
    }) == false)

    assert(config:applyRC(rcUri, {
        runtime = {
            version = 'Lua 5.3',
        },
    }) == true)

    assert(config:applyRC(rcUri, {
        diagnostics = {
            enable = false,
        },
    }) == true)
    assert(config:get(test.fileUri, 'Lua.runtime.version') == 'Lua 5.5')
    assert(config:get(test.fileUri, 'Lua.diagnostics.enable') == false)

    assert(config:removeRC(rcUri) == true)
    assert(config:get(test.fileUri, 'Lua.diagnostics.enable') == false)
    assert(config:removeRC(rcUri) == false)
end

local scope <close> = ls.scope.create('config-test', test.rootUri)

do
    -- 编译选项来自运行时版本、JIT 与非标准符号配置
    assert(scope:makeCompileOptions(test.fileUri) == nil)
    assert(snapshot.parse('', scope:makeCompileOptions(test.fileUri)).version == 'Lua 5.5')

    scope.config:set(test.rootUri, 'Lua.runtime.version', 'LuaJIT')
    local options = scope:makeCompileOptions(test.fileUri)
    assert(options and options.version == 'Lua 5.1' and options.jit == true)
    scope.config:set(test.rootUri, 'Lua.runtime.version', nil)

    scope.config:set(test.rootUri, 'Lua.runtime.version', 'Lua 5.3')
    options = scope:makeCompileOptions(test.fileUri)
    assert(options and options.version == 'Lua 5.3' and options.jit == nil)
    scope.config:set(test.rootUri, 'Lua.runtime.version', nil)

    scope.config:set(test.rootUri, 'Lua.runtime.version', 'Lua 5.4')
    options = scope:makeCompileOptions(test.fileUri)
    assert(options and options.version == 'Lua 5.4' and options.jit == nil)
    scope.config:set(test.rootUri, 'Lua.runtime.version', nil)

    scope.config:set(test.rootUri, 'Lua.runtime.unicodeName', true)
    options = scope:makeCompileOptions(test.fileUri)
    assert(options and options.unicodeName == true and options.version == nil)
    scope.config:set(test.rootUri, 'Lua.runtime.unicodeName', nil)
end

do
    -- 没有文档模板时客户端与命令行共享相同内容，有模板时按链接模式隔离。
    local server, get = ls.server, ls.locale.get
    local builder = New 'MetaBuilder' ('Lua 5.5', 'auto', 'utf-8')
    local plain = builder:getCacheKey()
    local options = { viewDocument = false }
    ls.server = { client = { params = { initializationOptions = options } } } --[[@as LanguageServer]]
    ls.locale.get = function (key)
        return key
    end
    local fallback = builder:getCacheKey()
    local missing = builder:createViewDocument('assert')
    local templates = {
        HOVER_DOCUMENT_LUA55 = 'web/{}',
        HOVER_NATIVE_DOCUMENT_LUA55 = 'native/{}',
        HOVER_VIEW_DOCUMENTS = 'Docs',
    }
    ls.locale.get = function (key)
        return templates[key] or get(key)
    end
    local web = builder:getCacheKey()
    local link = builder:createViewDocument('assert')
    options.viewDocument = true
    local native = builder:getCacheKey()
    local text = builder:convertLink('$type.')
    ls.server, ls.locale.get = server, get
    lt.assertEquals(fallback, plain)
    lt.assertEquals(missing, nil)
    lt.assertEquals(plain, 'Lua 5.5 ' .. builder.language .. ' utf-8')
    lt.assertEquals(web, plain .. ' web')
    lt.assertEquals(native, plain .. ' native')
    lt.assertEquals(link, '[Docs](web/pdf-assert)')
    lt.assertEquals(text, '[type](native/pdf-type).')
end

do
    local resources = {}
    for _, language in ipairs { 'en-us', 'zh-cn' } do
        resources[language] = dofile(ls.env.ROOT_PATH .. '/locale/' .. language .. '/meta.lua')
    end
    for _, file in ipairs(assert(ls.afs.getChilds(ls.env.ROOT_URI / 'meta' / 'template'))) do
        local templateText = assert(ls.fs.read(file))
        for key in templateText:gmatch "%-%-%-#DES%u*%s*%(?%s*'([^']+)'" do
            for language, entries in pairs(resources) do
                assert(type(entries[key]) == 'string' and entries[key] ~= '', language .. '/' .. key)
            end
        end
    end
    local server, language = ls.server, ls.args.LOCALE
    local options = { viewDocument = false }
    ls.server = { client = { params = { initializationOptions = options } } } --[[@as LanguageServer]]
    ls.args.LOCALE = 'auto'
    ls.locale.select('zh-CN')
    local zh = New 'MetaBuilder' ('Lua 5.3', 'auto', 'utf-8')
    ls.locale.select('en-US')
    local en = New 'MetaBuilder' ('Lua 5.3', 'auto', 'utf-8')
    local source = "---#DES 'print'\n---#DESTAIL 'cgopt.collect'"
    local chinese, english = zh:compileFile(source), en:compileFile(source)
    assert(chinese:find('接收任意数量的参数', 1, true))
    assert(chinese:find('[查看文档](https://cloudwu.github.io/lua53doc/manual.html#pdf-print)', 1, true))
    assert(english:find('Receives any number of arguments', 1, true))
    assert(english:find('[View documentation](https://www.lua.org/manual/5.3/manual.html#pdf-print)', 1, true))
    assert(english:find('Performs a full garbage-collection cycle.', 1, true))
    options.viewDocument = true
    assert(zh:createViewDocument('print'):find('zh-cn/53/manual.html/pdf-print', 1, true))
    assert(en:createViewDocument('print'):find('en-us/53/manual.html/pdf-print', 1, true))
    local buffer = assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/string.buffer.lua'))
    local enBuffer = New 'MetaBuilder' ('LuaJIT', 'en-us', 'utf-8'):compileFile(buffer)
    local zhBuffer = New 'MetaBuilder' ('LuaJIT', 'zh-cn', 'utf-8'):compileFile(buffer)
    assert(enBuffer:find('Creates a new buffer object.', 1, true))
    assert(zhBuffer:find('创建新的缓冲区对象。', 1, true))
    assert(zhBuffer:find('可写空间的字节数', 1, true))
    assert(not zhBuffer:find('pdf-string.buffer', 1, true))
    lt.assertEquals(zhBuffer:gsub('%-%-%-[^\n]*', ''), (enBuffer:gsub('%-%-%-[^\n]*', '')))
    ls.server = server
    local builder = require 'scope.meta-builder'
    local zhDir = builder.compile('Lua 5.5', 'zh_CN', 'utf-8')
    local enDir = builder.compile('Lua 5.5', 'auto', 'utf-8')
    assert(zhDir ~= enDir)
    local zhBasic = assert(ls.fs.read(zhDir / 'basic.lua'))
    assert(zhBasic:find('接收任意数量的参数', 1, true))
    local enBasic = assert(ls.fs.read(enDir / 'basic.lua'))
    assert(enBasic:find('Receives any number of arguments', 1, true))
    ls.args.LOCALE = 'zh-cn'
    ls.locale.select('en-US')
    lt.assertEquals(builder.compile('Lua 5.5', 'auto', 'utf-8'), zhDir)
    ls.args.LOCALE = language
    ls.locale.select()
end

do
    local builder = require 'scope.meta-builder'
    local version = ls.env.version
    local dir = builder.compile('Lua 5.4', 'zh-cn', 'utf-8')
    ls.env.version = '0.0.0-test'
    local older = builder.compile('Lua 5.4', 'zh-cn', 'utf-8')
    ls.env.version = version
    assert(dir ~= older)
    assert(builder.generated[dir] and builder.generated[older])
    assert(ls.fs.read(older / 'basic.lua'))
    lt.assertEquals(builder.compile('Lua 5.4', 'zh-cn', 'utf-8'), dir)
end

do
    -- 运行时版本决定自动补全使用的标准库目录
    scope.config:set(test.rootUri, 'Lua.runtime.version', 'Lua 5.3')
    scope:buildRoots({})
    local metaRoot
    for _, root in ipairs(scope.roots) do
        if root.kind == 'builtin' then
            metaRoot = root
        end
    end
    local metaPath = metaRoot and tostring(ls.uri.decode(metaRoot.uri)) or 'no meta root'
    assert(metaRoot and ls.util.stringEndWith(metaPath, 'Lua 5.3 ' .. ls.locale.resolve() .. ' utf-8'), metaPath)
    scope.roots = {}
    scope.config:set(test.rootUri, 'Lua.runtime.version', nil)

    scope.config:set(test.rootUri, 'Lua.runtime.version', 'Lua 5.5')
    scope:buildRoots({})
    local lua55Root
    for _, root in ipairs(scope.roots) do
        if root.kind == 'builtin' then
            lua55Root = root
        end
    end
    local lua55Path = lua55Root and tostring(ls.uri.decode(lua55Root.uri)) or 'no meta root'
    assert(lua55Root and ls.util.stringEndWith(lua55Path, 'Lua 5.5 ' .. ls.locale.resolve() .. ' utf-8'), lua55Path)
    scope.roots = {}
    scope.config:set(test.rootUri, 'Lua.runtime.version', nil)
end

do
    -- 名称合法性：旧 `isLegalName` 断言迁到解析器的版本门控与 Unicode 名称配置
    ---@param code string
    ---@param options? LuaParser.CompileOptions
    ---@return string[]
    local function errorCodes(code, options)
        local codes = {}
        for index, problem in ipairs(snapshot.parse(code, options).errors) do
            codes[index] = problem.code
        end
        return codes
    end

    lt.assertEquals(#errorCodes('local abc = 1'), 0)
    lt.assertEquals(#errorCodes('local goto = 1'), 1)
    lt.assertEquals(#errorCodes('local goto = 1', { version = 'Lua 5.1' }), 0)
    lt.assertEquals(#errorCodes('local goto = 1', { version = 'Lua 5.1', jit = true }), 0)
    lt.assertEquals(#errorCodes('local global = 1'), 0)
    lt.assertEquals(#errorCodes('local continue = 1'), 0)

    local unicode = errorCodes('local 中文字段 = 1')
    lt.assertEquals(#unicode, 1)
    lt.assertEquals(unicode[1], 'unicode-name')
    lt.assertEquals(#errorCodes('local 中文字段 = 1', { unicodeName = true }), 0)
end

do
    local root = 'file:///project'
    local server = root / 'server'
    local file = server / 'sub/mod.lua'
    local config = ls.config.create(server)
    config:setRoots(root, { 'file:///shared' })
    config:applyClientConfig { ['runtime.path'] = { 'client' }, ['diagnostics.enable'] = true }
    config.overrides = { ['Lua.runtime.path'] = { 'base' }, ['Lua.diagnostics.enable'] = true }
    config:applyRC(root / '.luarc.json', {
        ['diagnostics.disable'] = { 'one', 'two' },
        ['diagnostics.severity'] = { ['unused-local'] = 'Warning', ['undefined-global'] = 'Error' },
        ['runtime.path'] = { 'head', '...', 'head', '+ ...', '+ - x' },
        ['runtime.nonstandardSymbol'] = { '+=', '-=', '!=' },
        ['workspace.library'] = { './lib', '../shared' },
        ['workspace.dofileRoots'] = { './scripts' },
        ['runtime.libraryVersions'] = { love = '11.4', sdk = '1.0' },
        ['[./server/]'] = {
            ['runtime.version'] = 'Lua 5.5',
            ['runtime.libraryVersions'] = { love = '11.10' },
        },
        ['[./server/sub/mod.lua]'] = { ['diagnostics.enable'] = false },
        ['[./server/sub]'] = { ['diagnostics.enable'] = true },
    })
    config:applyRC(server / '.luarc.jsonc', {
        ['runtime.version'] = 'Lua 5.4',
        ['runtime.path'] = { 'tail' },
        ['runtime.nonstandardSymbol'] = { '- !=', '- -=' },
        ['diagnostics.disable'] = { '- one', 'three' },
        ['diagnostics.severity'] = { ['unused-local'] = ls.json.null },
        ['workspace.library'] = { './lib', '../../shared' },
        ['workspace.dofileRoots'] = { './scripts', '../scripts' },
        ['[./sub/mod.lua]'] = { ['diagnostics.enable'] = true },
    })
    config:applyRC(server / 'sub/.luarc.json', {
        ['runtime.libraryVersions'] = { love = '12.0' },
        ['runtime.version'] = 'Lua 5.1',
        ['workspace.library'] = { '- ...' },
        ['[./mod.lua]'] = { ['runtime.version'] = 'Lua 5.3' },
    })
    lt.assertEquals(config.configMap[root].rules[1].target, server)
    lt.assertEquals(config:get(file, 'Lua.runtime.version'), 'Lua 5.5')
    lt.assertEquals(config:get(file, 'Lua.runtime.libraryVersions'), { love = '11.10', sdk = '1.0' })
    lt.assertEquals(config:get(file, 'Lua.diagnostics.enable'), false)
    lt.assertEquals(config:get(file, 'Lua.runtime.path'), { 'head', '...', '- x', 'tail' })
    lt.assertEquals(config:get(file, 'Lua.runtime.nonstandardSymbol'), { '+=' })
    lt.assertEquals(config:get(file, 'Lua.diagnostics.disable'), { 'two', 'three' })
    lt.assertEquals(config:get(file, 'Lua.diagnostics.severity'), { ['undefined-global'] = 'Error' })
    lt.assertEquals(config:get(file, 'Lua.workspace.library'), { root / 'lib', 'file:///shared', server / 'lib' })
    lt.assertEquals(config:get(file, 'Lua.workspace.dofileRoots'), { root / 'scripts', server / 'scripts' })
    config:applyRC('file:///shared/.luarc.json', {
        ['runtime.version'] = 'Lua 5.1',
        ['diagnostics.disable'] = { '- ...', 'external' },
    })
    lt.assertEquals(config:get('file:///shared/a.lua', 'Lua.runtime.version'), 'Lua 5.5')
    lt.assertEquals(config:get('file:///shared/a.lua', 'Lua.runtime.libraryVersions').love, '11.10')
    lt.assertEquals(config:get('file:///shared/a.lua', 'Lua.diagnostics.disable'), { 'external' })
    lt.assertEquals(config:get('file:///shared-more/a.lua', 'Lua.diagnostics.disable'), nil)
    config:removeRC(server / '.luarc.jsonc')
    lt.assertEquals(config:get(file, 'Lua.diagnostics.disable'), { 'one', 'two' })
    lt.assertEquals(config:get(file, 'Lua.diagnostics.severity')['unused-local'], 'Warning')
end

do
    local root = 'file:///import-config'
    local sub = root / 'app'
    local config = ls.config.create(sub)
    config:setRoots(root, {})
    config:applyClientConfig { ['workspace.imports'] = { '*' } }
    config:applyRC(root / '.luarc.json', {
        ['workspace.library'] = { Base = './api', Game = './game', Old = './old' },
    })
    config:applyRC(sub / '.luarc.json', {
        ['workspace.library'] = { Game = { path = 'lib', imports = { 'Base' }, ignoreDir = { '/test', 1, 'docs' } }, Old = ls.json.null },
        ['workspace.imports'] = {},
    })
    lt.assertEquals(config:get(sub, 'Lua.workspace.imports'), {})
    lt.assertEquals(config:get(sub, 'Lua.workspace.library'), { root / 'api', sub / 'lib' })
    lt.assertEquals(config:getLibraryBindings(), {
        Base = { path = root / 'api' },
        Game = { path = sub / 'lib', imports = { 'Base' }, ignoreDir = { '/test', 'docs' } },
    })
    config:removeRC(sub / '.luarc.json')
    lt.assertEquals(config:get(sub, 'Lua.workspace.imports'), { '*' })
    lt.assertEquals(config:get(sub, 'Lua.workspace.library'), { root / 'api', root / 'game', root / 'old' })
    lt.assertEquals(config:getLibraryBindings().Game.ignoreDir, nil)
end

do
    local root = 'file:///fallback'
    local sub = root / 'lib'
    local file = sub / 'a.lua'
    local other = root / 'b.lua'
    local config = ls.config.create(root)
    local path = 'Lua.runtime.path'
    local severity = 'Lua.diagnostics.severity'
    local libraries = 'Lua.workspace.library'
    config:applyClientConfig {
        [path] = { 'client/?.lua' },
        [severity] = { ['unused-function'] = 'Information' },
        [libraries] = { 'client-lib' },
        ['diagnostics.groupSeverity'] = { unused = 'Error' },
        ['diagnostics.enable'] = false,
        ['runtime.unicodeName'] = true,
    }
    config.overrides = {
        [path] = { 'base/?.lua' },
        [severity] = { ['unused-vararg'] = 'Warning' },
        ['Lua.runtime.unicodeName'] = false,
    }
    config:applyRC(sub / '.luarc.json', {
        [libraries] = { 'ignored' },
        ['[./a.lua]'] = {
            [path] = { '...', 'lib/?.lua' },
            [severity] = { ['unused-local'] = 'Hint' },
        },
    })
    lt.assertEquals(config:get(other, path), { 'base/?.lua' })
    lt.assertEquals(config:get(other, severity), { ['unused-vararg'] = 'Warning' })
    lt.assertEquals(config:get(file, path), { 'lib/?.lua' })
    lt.assertEquals(config:get(file, severity), { ['unused-local'] = 'Hint' })
    lt.assertEquals(config:getDiagnostic(file, severity, 'unused-vararg'), nil)
    lt.assertEquals(config:getDiagnostic(file, severity, 'unused-local', 'unused'), 'Hint')
    lt.assertEquals(config:get(file, 'Lua.diagnostics.enable'), false)
    lt.assertEquals(config:get(file, 'Lua.runtime.unicodeName'), false)
    lt.assertEquals(config:get(file, libraries), { root / 'client-lib' })
    config:applyRC(root / '.luarc.json', { [path] = { 'src/?.lua' }, [severity] = { ['unused-label'] = 'Error' } })
    lt.assertEquals(config:get(file, path), { 'src/?.lua', 'lib/?.lua' })
    lt.assertEquals(config:get(file, severity), { ['unused-local'] = 'Hint', ['unused-label'] = 'Error' })
    config:removeRC(sub / '.luarc.json')
    config:applyRC(root / '.luarc.json', { [path] = {}, [severity] = {}, [libraries] = {} })
    lt.assertEquals(config:get(file, path), {})
    lt.assertEquals(config:get(file, severity), {})
    lt.assertEquals(config:getDiagnostic(file, severity, 'unused-vararg'), nil)
    lt.assertEquals(config:get(file, libraries), {})
    config:setClient(libraries, { 'updated-lib' })
    lt.assertEquals(config:get(file, libraries), {})
    config:removeRC(root / '.luarc.json')
    lt.assertEquals(config:get(file, path), { 'base/?.lua' })
    lt.assertEquals(config:get(file, libraries), { root / 'updated-lib' })
    lt.assertEquals(config:getDiagnostic(file, severity, 'unused-vararg'), 'Warning')
end

do
    local builder = require 'scope.meta-builder'
    local policy = {
        debug = 'disable',
        ['os.execute'] = 'disable',
        ['os.exit'] = 'deprecated',
        math = 'deprecated',
        ['math.floor'] = 'disable',
        ['math.ceil'] = 'enable',
    }
    ---@async
    local function compile()
        local dir = builder.compile('Lua 5.5', 'auto', 'utf-8', policy)
        local files = builder.generated[dir]
        return { dir = dir, files = files, count = files and #files, unavailable = builder.unavailable[dir] }
    end
    local results = ls.await.waitAll { compile, compile }
    local restricted = results[1][2].dir
    for _, result in ipairs(results) do
        local loaded = result[2]
        assert(result[1] and loaded.dir == restricted)
        assert(loaded.files and loaded.files == builder.generated[restricted])
        lt.assertEquals(loaded.count, #builder.generated[restricted])
        assert(loaded.unavailable and loaded.unavailable == builder.unavailable[restricted])
    end
    local ordinary = builder.compile('Lua 5.5', 'auto', 'utf-8')
    assert(restricted ~= ordinary)
    local mathText = assert(ls.fs.read(restricted / 'math.lua'))
    assert(mathText:find('%-%-%-@deprecated%s+function math%.abs'))
    assert(not mathText:find('function math.floor', 1, true))
    assert(mathText:find('function math.ceil', 1, true))
    assert(not mathText:find('%-%-%-@deprecated%s+function math%.ceil'))
    local osText = assert(ls.fs.read(restricted / 'os.lua'))
    assert(not osText:find('function os.execute', 1, true))
    assert(osText:find('function os.clock', 1, true))
    assert(osText:find('%-%-%-@deprecated%s+function os%.exit'))
    assert(osText:find('%-%-%-@return never%s+%-%-%-@deprecated%s+function os%.exit'))
    local restrictedDebug = assert(ls.fs.read(restricted / 'debug.lua'))
    assert(not restrictedDebug:find('function debug', 1, true))
    local ordinaryOS = assert(ls.fs.read(ordinary / 'os.lua'))
    assert(ordinaryOS:find('function os.execute', 1, true))
end

test.require 'test.config.compatibility'

do
    local root = 'file:///library%20project'
    local sub = root / 'client'
    local sdk = 'file:///team%20sdk'
    local config = ls.config.create(sub)
    config:setRoots(root, {})
    config.workspaceFolderNames = { [root] = 'Game', [sdk] = 'SDK tools' }
    config:applyRC(root / '.luarc.json', {
        ['workspace.library'] = {
            '${workspaceFolder}/shared', './shared',
            '${workspaceFolder:SDK tools}/api',
            '${env:LUALS_TEST_UNDEFINED_LIBRARY_4217}/absent',
            '$LUALS_TEST_UNDEFINED_LIBRARY_4217/absent',
            '${workspaceFolder:missing}/absent',
        },
    })
    config:applyRC(sub / '.luarc.json', {
        ['workspace.library'] = { '- ${workspaceFolder}/shared', './lib', '${workspaceFolder}/common' },
    })
    lt.assertEquals(config:get(sub, 'Lua.workspace.library'), { sdk / 'api', sub / 'lib', root / 'common' })
    config:applyRC(sub / '.luarc.json', {
        ['workspace.library'] = {
            Simple = '${workspaceFolder}/lib',
            Named = { path = '${workspaceFolder:SDK tools}/sub/../lib', imports = { 'Simple' }, ignoreDir = { 'test' } },
            Missing = '${workspaceFolder:client}/lib',
        },
    })
    lt.assertEquals(config:getLibraryBindings(), {
        Simple = { path = root / 'lib' },
        Named = { path = sdk / 'lib', imports = { 'Simple' }, ignoreDir = { 'test' } },
    })
    config.workspaceFolderNames['file:///duplicate'] = 'SDK tools'
    config:setRoots(root, {})
    lt.assertEquals(config:getLibraryBindings().Named, nil)
    lt.assertEquals(config:get(sub, 'Lua.workspace.library'), { root / 'shared', root / 'lib' })
end

do
    local root = 'file:///env-library'
    local config = ls.config.create(root)
    local name = os.getenv('HOME') and 'HOME' or 'USERPROFILE'
    local home = os.getenv(name)
    if home and home ~= '' then
        config:applyClientConfig {
            ['workspace.library'] = {
                '~', '~/sdk', '~\\sdk', '${env:' .. name .. '}/sdk', '$' .. name .. '/sdk',
                '$' .. name .. '/extra', '${env:' .. name .. '}/meta', './local',
            },
        }
        local base = ls.uri.encode(home:gsub('[/\\]+$', ''))
        lt.assertEquals(config:get(root, 'Lua.workspace.library'), { base, base / 'sdk', base / 'extra', base / 'meta', root / 'local' })
    end
end

do
    local root = 'file:///'
    local config = ls.config.create(root)
    config.workspaceFolderNames = { ['file:///tools%20%23%251/'] = 'tools' }
    config:applyClientConfig {
        ['workspace.library'] = { '${workspaceFolder}/lib', '${workspaceFolder:tools}\\sdk', '${addons}/demo/library' },
        ['workspace.shared'] = { '${workspaceFolder}/shared' },
    }
    lt.assertEquals(config:get(root, 'Lua.workspace.library'), {
        'file:///lib', 'file:///tools%20%23%251/sdk', '${addons}/demo/library',
    })
    lt.assertEquals(config:get(root, 'Lua.workspace.shared'), { '${workspaceFolder}/shared' })
end
