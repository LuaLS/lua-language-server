import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'

const binary = resolve('bin', process.platform === 'win32' ? 'luals.exe' : 'luals')
mkdirSync('tmp', { recursive: true })
const cwd = mkdtempSync(resolve('tmp', 'cli-'))
const root = 'sample project'
const save = (file, text) => writeFileSync(join(cwd, file), text)
const load = file => readFileSync(join(cwd, file), 'utf8')
const report = () => JSON.parse(load('checks.json'))

function run(args, status = 0) {
    const result = spawnSync(binary, args, { cwd, timeout: 20000, encoding: 'utf8' })
    assert.ifError(result.error)
    assert.equal(result.status, status, JSON.stringify({ args, stderr: result.stderr, stdout: result.stdout.slice(0, 500) }))
    assert.doesNotMatch(result.stderr, /stack traceback/)
    if (status === 2) assert.ok(result.stderr)
    else assert.equal(result.stderr, '')
    return result.stdout
}

try {
    const help = run(['--help'])
    assert.match(help, /setup or migration from V3/)
    for (const name of ['README.md', 'README.en.md']) {
        assert.ok(help.includes('https://github.com/LuaLS/lua-language-server/blob/main/doc/' + name))
    }
    for (const flag of ['--build-config', '--check-level', '--check-format', '--check-out-path', '--visualize', '--lua-ver', '--doc-filter']) {
        assert.ok(help.includes(flag), flag)
    }
    assert.match(help, /--socket=.*TCP.*127\.0\.0\.1/)
    assert.match(help, /--listen-local=.*local socket.*unix\//)
    for (const value of ['', '=abc', '=true', '=0', '=-2', '=1.2']) {
        run(['--socket' + value], 2)
        run(['--listen-local' + value], 2)
    }
    run(['--socket=65536'], 2)
    run(['--socket=17423', '--listen-local=17423'], 2)
    const version = run(['--version']).trimEnd()
    assert.match(version, /^\d+\.\d+\.\d+/)
    assert.equal(version, readFileSync('VERSION', 'utf8').trimEnd())
    for (const args of [['--check'], ['--check', ''], ['--doc', ''], ['--check=no-file'], ['--check=.', '--check-level=wrong'],
        ['--check=.', '--check-format=unknown'], ['--visualize'], ['--visualize=missing.lua']]) run(args, 2)

    for (const folder of ['skip', 'server', 'client', 'shared']) mkdirSync(join(cwd, root, folder), { recursive: true })
    const check = ['--check', root, '--logpath=logs', '--metapath=meta', '--mem-limit=2']
    const file = root + '/server/main.lua'
    const prefix = 'print("中文😀", '
    save(file, prefix + 'Missing)\nlocal unused = 1\n')
    save(root + '/.luarc.jsonc', '{"workspace.ignoreDir":["skip"], "[./client]":{"diagnostics.enable":false}}')
    save(root + '/skip/bad.lua', 'local =\n')
    save(root + '/client/main.lua', 'print(Unknown)\n')
    assert.match(run(check, 1), /main\.lua:1:\d+: Warning \[undefined-global\]/)
    assert.equal(run([...check, '--check-out-path=checks.json', '--quiet'], 1), '')
    const [uri] = Object.keys(report())
    assert.ok(uri.endsWith('/server/main.lua'))
    assert.equal(Object.keys(report()).length, 1)
    assert.deepEqual(report()[uri].map(d => d.code), ['undefined-global'])
    assert.deepEqual(report()[uri][0].range.start, { line: 0, character: prefix.length })
    run([...check, '--check_format=json', '--checklevel=Hint', '--num_threads=1'], 1)
    assert.ok(JSON.parse(load('logs/check.json'))[uri].some(d => d.code === 'unused-local'))
    run([...check, '--check-level', 'Error', '--check_out_path', 'checks.json'])
    assert.deepEqual(report(), {})
    save('base.json', '{"diagnostics.disable":["undefined-global"]}')
    run([...check, '--config-path=base.json'])
    run(['--check=' + root, '--configpath=base.json', '--log-path=logs', '--meta-path=meta', '--num-threads=2'])
    run([...check, '--doc=api'], 2)
    run([...check, '--config-path=no-file'], 2)
    run([...check, '--check-out-path=' + root], 2)
    run([...check, '--mem-limit=oops'], 2)
    run([...check, '--num-threads=0'], 2)
    save(file, 'local =\n')
    run([...check, '--check-level=Error', '--check-format=json', '--check-out-path=checks.json'], 1)
    assert.equal(report()[uri][0].severity, 1)
    save(file, 'local a = "quoted \\"text\\""\nreturn a\n')
    const dot = run(['--visualize', file, '--lua-ver=Lua 5.5'])
    assert.match(dot, /^digraph AST \{/)
    assert.match(dot, /n\d+ -> n\d+/)
    assert.equal(run(['--visualize=' + file, '--lua_ver=Lua 5.5']), dot)
    run(['--visualize=' + file, '--lua-ver=wrong'], 2)

    save(root + '/.luarc.jsonc', '{"workspace.folders":["server","client"],"workspace.shared":["shared"]}')
    save(root + '/orphan.lua', 'local =\n')
    save(file, 'ServerOnly = Shared\n')
    save(root + '/shared/lib.lua', 'Shared = 1\nprint(Missing)\n')
    save(root + '/client/main.lua', 'print(Shared, ServerOnly)\n')
    run([...check, '--check-out-path=checks.json'], 1)
    const results = report()
    assert.deepEqual(Object.keys(results).map(uri => uri.split('/').slice(-2).join('/')).sort(), ['client/main.lua', 'shared/lib.lua'])
    for (const list of Object.values(results)) assert.deepEqual(list.map(d => d.code), ['undefined-global'])
    mkdirSync(join(cwd, 'api'))
    const api = [
        '--- A user profile.',
        '---@class Profile',
        '---@field id integer',
        'local Profile = {}',
        '--- See [Lookup](lua://Lookup)',
        '---@see Lookup',
        'function Profile:save() end',
        'function Profile.blank() end',
        '--- @see Lookup',
        '--- Uses [Lookup](lua://Lookup)',
        'function Profile.read() end',
        '---@alias Status string|integer',
        '--- Looks up a user.',
        '---@param id integer',
        '---@return string',
        'function Lookup(id) return tostring(id) end',
        '---@class Vector2f',
        '---@operator unm: Vector2f',
        '---@operator add(Vector2f | number): Vector2f',
        '---@operator mul(number): Vector2f',
        '---@operator mul(number, Vector2f): Vector2f',
        'Vector2f = {}',
        '---@class Scale',
        '--- @operator unm: Scale',
        'local Scale = {}',
        '---@enum Level',
        '---Available levels.',
        'local Level = {',
        '    low = 1, --Low level.',
        '    high = 2, --High level.',
        '    unknown = 0,',
        '    --- Not attached.',
        '',
        '    other = 3,',
        '    --- Quoted key.',
        '    ["odd-key"] = -1,',
        '}',
        '---@enum (key) LevelKey',
        '---可用的键。',
        'LevelKey = {',
        '    low = 1, -- 低',
        '    high = 2, -- 高',
        '}',
        'local Hidden = 1',
        'Hidden = 2',
        'App = {}',
        'function App.start() end',
    ].join('\n')
    save('api/example.lua', api)
    run(['--doc=api', '--doc-out-path', 'api docs'])
    const docs = JSON.parse(load('api docs/doc.json'))
    const named = name => docs.find(d => d.name === name)
    const method = name => named('Profile').fields.find(f => f.name === name)
    assert.equal(method('save')?.desc, 'See [Lookup](lua://Lookup)')
    assert.ok(method('save').rawdesc.includes('@see Lookup'))
    assert.ok(method('read').rawdesc.includes('lua://Lookup'))
    assert.ok(method('read').rawdesc.includes('@see Lookup'))
    assert.equal(method('blank').desc, undefined)
    assert.ok(load('api docs/doc.md').includes('See [Lookup](lua://Lookup)'))
    assert.ok(named('Profile')?.fields.some(f => f.name === 'id' && f.extends.view === 'integer'), JSON.stringify(named('Profile')))
    assert.ok(named('Profile').fields.some(f => f.name === 'save'))
    assert.match(named('Status').defines[0].extends.view, /integer/)
    assert.ok(named('App')?.fields.some(f => f.name === 'start'), JSON.stringify(named('App')))
    const operators = named('Vector2f').operators
    assert.deepEqual(operators.map(op => op.name), ['unm', 'add', 'mul', 'mul'])
    assert.ok(operators.every(op => op.type === 'doc.operator' && op.file === 'example.lua'))
    assert.equal(operators[0].extends.returns[0].view, 'Vector2f')
    assert.match(operators[1].extends.args[0].view, /number/)
    assert.equal(operators[3].extends.args.length, 2)
    assert.deepEqual(operators[1].start, [api.split('\n').findIndex(line => line.includes('@operator add')), 4])
    assert.equal(operators[0].rawdesc, '---@operator unm: Vector2f')
    assert.equal(named('Scale').operators.length, 1)
    assert.equal(named('Scale').operators[0].rawdesc, '--- @operator unm: Scale')
    assert.equal(named('Profile').operators, undefined)
    const level = named('Level')
    const enumField = (section, name) => section.fields.find(field => field.name === name)
    assert.equal(level.desc, 'Available levels.')
    assert.equal(level.defines[0].type, 'doc.alias')
    assert.match(level.defines[0].extends.view, /1/)
    const at = api.split('\n').indexOf('---@enum Level')
    assert.deepEqual(level.defines[0].start, [at, 9])
    assert.deepEqual(level.defines[0].finish, [at, 14])
    assert.equal(enumField(level, 'low').desc, 'Low level.')
    assert.equal(enumField(level, 'low').rawdesc, '--Low level.')
    assert.deepEqual(enumField(level, 'low').start, [at + 3, 4])
    assert.equal(enumField(level, 'high').desc, 'High level.')
    assert.equal(enumField(level, 'high').extends.view, '2')
    assert.equal(enumField(level, 'unknown').desc, undefined)
    assert.equal(enumField(level, 'other').desc, undefined)
    assert.equal(enumField(level, 'odd-key').desc, 'Quoted key.')
    const keyLevel = docs.find(d => d.name === 'LevelKey' && d.type === 'global.type')
    assert.ok(docs.some(d => d.name === 'LevelKey' && d.type === 'global.variable'))
    assert.equal(keyLevel.desc, '可用的键。')
    assert.equal(enumField(keyLevel, 'low').desc, '低')
    assert.equal(enumField(keyLevel, 'low').extends.view, "'low'")
    assert.equal(enumField(keyLevel, 'high').desc, '高')
    const md = load('api docs/doc.md')
    assert.ok(md.includes('Available levels.'))
    assert.ok(md.includes('High level.'))
    assert.match(md, /---@operator add\(Vector2f \| number\): Vector2f/)
    assert.equal(md.match(/---@operator mul/g).length, 2)
    run(['--doc-update=api docs'])
    assert.deepEqual(JSON.parse(load('api docs/doc.json')), docs)
    assert.equal(load('api docs/doc.md'), md)
    assert.ok(!named('Hidden'))
    assert.equal(named('Lookup')?.desc, 'Looks up a user.')
    const fn = named('Lookup').defines[0]
    assert.equal(fn.file, 'example.lua')
    assert.equal(fn.extends.args[0].name, 'id')
    assert.equal(fn.extends.returns[0].view, 'string')
    assert.ok(docs.some(d => d.type === 'luals.config' && d.DOC))
    assert.match(load('api docs/doc.md'), /# Lookup/)
    save('api/example.lua', 'NewGlobal = true\n')
    run(['--doc_update=api docs'])
    assert.match(load('api docs/doc.md'), /# NewGlobal/)
    assert.doesNotMatch(load('api docs/doc.md'), /# Lookup/)
    run(['--doc', 'api', '--doc_out_path=legacy'])
    assert.equal(load('api docs/doc.json'), load('legacy/doc.json'))
    run(['--doc-update=missing'], 2)
    const parent = [
        '---@class Parent',
        '---@field id integer',
        '---@deprecated',
        '---@field obsolete string',
        '---@field current string',
        '---@deprecated',
        '---@field parse fun(s: string)',
        '---@field parse fun(n: number)',
        'local Parent = {}',
        '--- Prefer read.',
        '---@deprecated',
        '---@tag MyLib.Warns keep  two spaces',
        '---@tag MyLib.Internal',
        '---@tag MyLib.Warns 第三条',
        'function Parent:old() end',
        '---@deprecated',
        '---@tag MyLib.Parent save',
        'function Parent:save() end',
        '---@deprecated',
        '---@tag MyLib.Mixed first',
        'function Parent:mixed() end',
        'function Parent:mixed() end',
        '---@deprecated',
        '---@tag MyLib.Old',
        'function OldGlobal() end',
        'API = {}',
        '---@deprecated',
        '---@tag MyLib.API old',
        'function API.old() end',
        '---@deprecated',
        '---@tag MyLib.API assignment',
        'API.oldAlias = function() end',
        '--- This comment mentions @deprecated and @tag MyLib.Mention.',
        'function API.current() end',
        'API.alias = OldGlobal',
        '---@tag MyLib.Load global',
        'Load = function() end',
        '---@tag MyLib.Call bracket',
        'API["call"] = function() end',
        '---@tag MyLib.Unbound',
        'Value = 1',
    ].join('\n')
    const child = [
        '---@class Child: Parent',
        'local Child = {}',
        'function Child:save() end',
    ].join('\n')
    save('api/example.lua', parent)
    save('api/child.lua', child)
    run(['--doc', 'api', '--doc-out-path', 'origins'])
    const origins = JSON.parse(load('origins/doc.json'))
    const origin = name => origins.find(section => section.name === name)
    const member = (owner, name) => origin(owner).fields.find(field => field.name === name)
    assert.equal(origin('OldGlobal').defines[0].deprecated, true)
    const tags = [
        { name: 'MyLib.Warns', text: 'keep  two spaces' },
        { name: 'MyLib.Internal', text: '' },
        { name: 'MyLib.Warns', text: '第三条' },
    ]
    for (const name of ['Parent', 'Child']) {
        assert.deepEqual(member(name, 'old').tags, tags)
        assert.equal(member(name, 'mixed').tags, undefined)
    }
    assert.equal(member('Child', 'save').tags, undefined)
    assert.deepEqual(member('Parent', 'save').tags, [{ name: 'MyLib.Parent', text: 'save' }])
    assert.deepEqual(origin('OldGlobal').defines[0].tags, [{ name: 'MyLib.Old', text: '' }])
    assert.deepEqual(member('API', 'old').tags, [{ name: 'MyLib.API', text: 'old' }])
    assert.deepEqual(member('API', 'oldAlias').tags, [{ name: 'MyLib.API', text: 'assignment' }])
    assert.equal(member('API', 'current').tags, undefined)
    assert.equal(member('API', 'alias').tags, undefined)
    assert.deepEqual(origin('Load').defines[0].tags, [{ name: 'MyLib.Load', text: 'global' }])
    assert.deepEqual(member('API', 'call').tags, [{ name: 'MyLib.Call', text: 'bracket' }])
    assert.equal(origin('Value').defines[0].tags, undefined)
    assert.equal(member('API', 'old').deprecated, true)
    assert.equal(member('API', 'oldAlias').deprecated, true)
    assert.equal(member('API', 'current').deprecated, false)
    for (const name of ['Parent', 'Child']) {
        assert.equal(member(name, 'id').className, 'Parent')
        assert.equal(member(name, 'mixed').className, 'Parent')
        assert.equal(member(name, 'mixed').deprecated, undefined)
        assert.equal(member(name, 'parse').className, 'Parent')
        assert.equal(member(name, 'parse').deprecated, undefined)
        assert.equal(member(name, 'obsolete').deprecated, true)
        assert.equal(member(name, 'current').deprecated, false)
        assert.equal(member(name, 'old').deprecated, true)
        assert.equal(member(name, 'old').className, 'Parent')
        assert.equal(member(name, 'old').desc, 'Prefer read.')
        assert.equal(member(name, 'save').className, name)
        assert.equal(member(name, 'save').deprecated, name === 'Parent')
    }
    run(['--doc-update=origins', '--doc-filter=Child'])
    const childOnly = JSON.parse(load('origins/doc.json')).find(s => s.name === 'Child')
    assert.deepEqual(childOnly, origin('Child'))
    save('api/child.lua', '')
    const namespaced = [
        'App = {}',
        'function App.start() end',
        '---@class App.Tools',
        '---@field run fun()',
        '---@alias App.Tools.Mode string',
        '---@alias App.ToolsExtra integer',
        '---@alias AppXTools.Mode number',
        '---@class Apple',
        'HiddenApp = {}',
    ].join('\n')
    save('api/example.lua', namespaced)
    const filtered = () => JSON.parse(load('filtered/doc.json'))
    const names = () => filtered().filter(section => section.type !== 'luals.config').map(section => section.name).sort()
    run(['--doc', 'api', '--doc-filter=App', '--doc-out-path', 'filtered'])
    assert.deepEqual(names(), ['App', 'App.Tools', 'App.Tools.Mode', 'App.ToolsExtra'])
    assert.ok(filtered().find(s => s.name === 'App').fields.some(f => f.name === 'start'))
    assert.match(load('filtered/doc.md'), /^# App\.Tools\.Mode$/m)
    assert.doesNotMatch(load('filtered/doc.md'), /Apple|AppXTools|HiddenApp/)
    run(['--doc-update=filtered', '--doc-filter', 'App.Tools'])
    assert.deepEqual(names(), ['App.Tools', 'App.Tools.Mode'])
    save('api/example.lua', namespaced + '\n---@alias App.Tools.Extra boolean\n')
    run(['--doc-update=filtered'])
    assert.deepEqual(names(), ['App.Tools', 'App.Tools.Extra', 'App.Tools.Mode'])
    assert.match(load('filtered/doc.md'), /^# App\.Tools\.Extra$/m)
    assert.doesNotMatch(load('filtered/doc.md'), /^# App$|App\.ToolsExtra|Apple|AppXTools/m)
    const previous = load('filtered/doc.json')
    for (const arg of ['--doc-filter', '--doc-filter=', '--doc-filter=App..Tools', '--doc-filter=.App', '--doc-filter=App.']) {
        run(['--doc-update=filtered', arg], 2)
        assert.equal(load('filtered/doc.json'), previous)
    }
    run(['--doc=api', '--doc-filter=Missing', '--doc-out-path=filtered'])
    assert.deepEqual(names(), [])
    assert.equal(load('filtered/doc.md').trim(), '')
    assert.equal(filtered()[0].type, 'luals.config')
    console.log('CLI help, version, diagnostics, DOT and documentation passed')
} finally {
    rmSync(cwd, { recursive: true, force: true })
}
