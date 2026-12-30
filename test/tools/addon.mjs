import assert from 'node:assert/strict'
import { once } from 'node:events'
import { rm } from 'node:fs/promises'
import { spawn, spawnSync } from 'node:child_process'
import {
    copyFileSync, cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync,
    renameSync, writeFileSync,
} from 'node:fs'
import { basename, dirname, join, normalize, resolve } from 'node:path'
import { createHash } from 'node:crypto'

const windows = process.platform === 'win32'
const binary = resolve('bin', windows ? 'luals.exe' : 'luals')
mkdirSync('tmp', { recursive: true })
const tmp = mkdtempSync(resolve('tmp', 'addon-'))
const stage = join(tmp, 'server')
const host = join(stage, 'bin', basename(binary))
const assets = join(tmp, 'releases')
const cache = join(tmp, 'cache')
const src = join(tmp, 'packages')
const game = join(tmp, 'game')
const project = join(game, 'client')
const rc = join(project, '.luarc.json')
const requests = join(assets, 'requests.txt')
const env = { ...process.env, LUALS_ADDON_DIR: cache, LUALS_ADDON_TEST_ASSETS: assets }
delete env.LUALS_ADDON_TEST_REMOTE
const holders = new Set()
const read = path => readFileSync(path, 'utf8')
const json = path => JSON.parse(read(path))
const write = (path, value) => {
    mkdirSync(dirname(path), { recursive: true })
    writeFileSync(path, typeof value === 'string' || Buffer.isBuffer(value) ? value : JSON.stringify(value))
}
const clear = () => write(requests, '')
const requested = () => read(requests).trim().split('\n').filter(Boolean).map(url => {
    assert.ok(url.startsWith('https://github.com/LuaLS/LLS-Addons/releases/'), url)
    return url.split('/releases/')[1]
})
const run = (args, status = 0, cwd = project, exe = host, extra = {}) => {
    const p = spawnSync(exe, args, {
        cwd, env: { ...env, ...extra }, encoding: 'utf8', timeout: 25000, windowsHide: true,
    })
    assert.ifError(p.error)
    assert.equal(p.status, status, JSON.stringify({ args, cwd, stdout: p.stdout, stderr: p.stderr }))
    assert.doesNotMatch(p.stderr, /stack traceback|attempt to (?:index|call)|\.lua:\d+:/)
    return args[0] === 'addon' && args.includes('--json') && status === 0 ? p.stdout : p.stdout + p.stderr
}
const addon = (args, ...opts) => run(['addon', ...args], ...opts)
const listJson = (...args) => JSON.parse(addon(['list', '--json', ...args]))
const check = (cwd, errors) => {
    const result = JSON.parse(run(['check', '.', '--json'], errors ? 1 : 0, cwd, binary))
    assert.equal(result.count, errors)
    return result
}
const build = args => {
    const p = spawnSync(windows ? 'python' : 'python3', ['tools/package-addons.py', ...args],
        { encoding: 'utf8', timeout: 15000, windowsHide: true })
    assert.ifError(p.error)
    assert.equal(p.status, 0, p.stderr)
}
const version = text => write(join(stage, 'VERSION'), text + '\n')
const bundle = tag => {
    const folder = join(stage, 'addons')
    if (existsSync(folder)) renameSync(folder, join(tmp, 'prior-' + tag))
    build(['--output', join(assets, tag), '--bundle', stage])
}
const publish = (tag, minimum, previous, source = src) => {
    build(['--source', source, '--release', tag, '--minimum', minimum, '--output', join(assets, tag),
        ...(previous ? ['--previous', join(assets, previous, 'index.json')] : [])])
}
const installed = name => {
    const base = join(cache, 'packages', name)
    if (!existsSync(base)) return []
    return readdirSync(base).filter(s => /^r\d+-/.test(s)).map(s => json(join(base, s, 'installed.json')).revision).sort()
}
const files = (name, config, text, source = src) => {
    write(join(source, name, 'config.json'), config)
    write(join(source, name, 'library', 'types.lua'), '---@meta\n' + text + '\n')
}
const hold = async name => {
    const worker = spawn(host, ['hold', name], { cwd: project, env, windowsHide: true })
    holders.add(worker)
    const closed = once(worker, 'close')
    worker.stderr.pipe(process.stderr)
    const path = await Promise.race([
        once(worker.stdout, 'data').then(([data]) => data.toString().trim()),
        closed.then(() => { throw new Error('could not hold revision') }),
    ])
    assert.ok(existsSync(path))
    return async () => {
        worker.stdin.end('\n')
        assert.equal((await closed)[0], 0)
        holders.delete(worker)
    }
}

function prepare() {
    mkdirSync(join(stage, 'bin'), { recursive: true })
    cpSync('script', join(stage, 'script'), { recursive: true })
    copyFileSync(binary, host)
    for (const file of readdirSync('bin')) {
        if (/\.(?:dll|so|dylib)$/.test(file)) copyFileSync(join('bin', file), join(stage, 'bin', file))
    }
    copyFileSync('make/bootstrap.lua', join(stage, 'bin/main.lua'))
    copyFileSync('test/tools/addon-host.lua', join(stage, 'main.lua'))
    version('4.0.7')
    mkdirSync(join(project, 'src'), { recursive: true })
    mkdirSync(join(game, 'server'))
    write(join(game, '.luarc.jsonc'), '// split\n{"workspace.folders":["server", "client"]} // keep\n')
    clear()
    const config = {
        name: 'Alpha SDK',
        description: 'Example command interface', tags: ['commands'],
        dependencies: ['dep'],
        features: {
            globals: { type: 'boolean', default: false, library: ['features/globals'] },
            realm: { type: 'enum', default: 'server', values: ['client', 'server'],
                cases: { client: { settings: { 'Lua.diagnostics.globals': ['ClientAccess'] } } } },
            label: { type: 'string', default: 'base', setting: 'runtime.libraryVersions.api' },
            limit: { type: 'number', default: 12, setting: 'workspace.maxPreload' },
            mode: { type: 'string', default: 'nil', setting: 'runtime.optionalChainMode' },
        },
    }
    const alpha = (rev, source) => files('alpha', config, '---@type integer\nApiLevel = ' + rev + '\nfunction AlphaCommand() end', source)
    alpha(1)
    write(join(src, 'alpha/features/globals/global.lua'), '---@meta\n---@type integer\nOptionalAccess = 1\n')
    write(join(src, 'alpha/LICENSE'), 'fixture\n')
    files('dep', { features: { shared: { type: 'boolean', default: true } } }, '---@type string\nSharedText = ""')
    files('second', { dependencies: ['dep'] }, 'SecondAPI = {}')
    files('outside', {}, 'OtherAPI = {}')
    publish('first', '4.0.7')
    copyFileSync(join(assets, 'first/index.json'), join(stage, 'script/addon/index.json'))
    alpha(2)
    files('outside', {}, 'OtherAPI = { changed = true }')
    publish('second', '4.0.7', 'first')
    const partial = join(tmp, 'partial')
    cpSync(join(src, 'alpha'), join(partial, 'alpha'), { recursive: true })
    alpha(3, partial)
    publish('third', '4.1.0', 'second', partial)
    const index = json(join(assets, 'third/index.json'))
    assert.equal(index.packages.alpha.length, 3)
    assert.equal(index.packages.dep.length, 1)
    assert.equal(index.packages.outside.length, 2)
}

function localSources() {
    assert.match(addon(['--help']), /--option/)
    assert.match(addon(['search', 'sdk']), /alpha \[r1\]/)
    assert.match(addon(['search', 'sdk', '--json'], 2), /--json/)
    const split = listJson('--project', game)
    assert.equal(split.format, 1)
    assert.deepEqual(split.projects.map(normalize).sort(), [project, join(game, 'server')].sort())
    assert.equal(split.project, undefined)
    assert.deepEqual(split.packages, [])
    assert.deepEqual(listJson().config, {})
    const splitRoot = join(tmp, 'split')
    const nested = join(splitRoot, 'nested')
    const nestedConfig = join(nested, '.luarc.json')
    write(join(splitRoot, '.luarc.json'), { 'workspace.folders': ['nested', '../game'], 'workspace.addons': ['alpha'] })
    write(nestedConfig, { 'workspace.folders': ['inner'], 'workspace.addons': ['- alpha', '...'], unrelated: 'private' })
    const scope = ['--workspace', splitRoot, '--project', nested]
    assert.deepEqual(listJson('--project', splitRoot).projects.map(normalize), [nested])
    const inherited = listJson(...scope)
    assert.equal(normalize(inherited.project), nested)
    assert.deepEqual(inherited.config, { 'workspace.addons': ['- alpha', '...'] })
    assert.equal(inherited.packages.find(p => p.name === 'alpha').explicit, true)
    assert.deepEqual(inherited.packages.find(p => p.name === 'alpha').afterToggle, ['...', '- alpha'])
    addon(['uninstall', 'alpha', ...scope])
    assert.equal(listJson(...scope).packages.find(p => p.name === 'alpha').explicit, false)
    assert.equal(json(nestedConfig).unrelated, 'private')
    assert.match(addon(['uninstall', 'alpha', '--workspace', splitRoot, '--project', game], 1), /Not a project/)
    assert.match(addon(['list', '--workspace', splitRoot], 2), /requires --project/)
    for (const args of [['install'], ['install', 'alpha'], ['uninstall', 'alpha'], ['option', 'alpha', 'globals', 'true']]) {
        assert.match(addon(args, 1, game), /--project/)
    }
    assert.equal(existsSync(rc), false)
    assert.equal(existsSync(cache), false)
    assert.match(addon(['install', 'alpha', '--offline'], 1), /full LuaLS.*vscode-lua\/releases/)
    assert.match(addon(['install', 'alpha', '--from', join(src, 'alpha'), '--offline'], 1), /dep \(required by alpha\)/)
    assert.equal(existsSync(rc), false)
    assert.match(addon(['install', 'alpha', '--from', 'https://example.org/'], 2), /local directory/)
    assert.match(addon(['install', '--path', 'lib'], 2), /package name/)
    assert.match(addon(['install', '../bad'], 2), /Invalid package/)
    assert.match(addon(['clean', 'alpha'], 2), /Unknown addon command/)
    assert.match(addon(['install', 'alpha', '--offline', '--option', 'bad'], 2), /--option/)
    assert.match(addon(['install', 'unknown'], 1), /addon refresh/)
    const sub = join(project, 'src')
    const team = join(tmp, 'Team SDK')
    files('Team SDK', { settings: { 'Lua.diagnostics.globals': ['TeamValue'] } }, 'TeamName = {}', tmp)
    write(join(team, 'README.md'), 'Keep this file')
    write(join(team, '.git/config'), 'private metadata')
    addon(['install', 'TeamSDK', '--from', '../../../Team SDK'], 0, sub)
    assert.equal(json(rc)['workspace.addonOptions'].TeamSDK.path, '../../Team SDK')
    assert.deepEqual(json(rc)['workspace.addons'], ['TeamSDK'])
    assert.equal(existsSync(join(sub, '.luarc.json')), false)
    assert.equal(existsSync(join(game, '.luarc.json')), false)
    const original = read(rc)
    write(join(project, 'app.lua'), 'print(TeamName, TeamValue)\n')
    check(project, 0)
    write(join(team, 'library/types.lua'), '---@meta\nRenamedTeam = {}\n')
    check(project, 1)
    write(join(team, 'library/types.lua'), '---@meta\nTeamName = {}\n')
    check(project, 0)
    addon(['install', 'TeamSDK', '--path', team], 1)
    assert.equal(read(rc), original)
    addon(['install', 'TeamSDK', '--from', '../missing'], 1)
    addon(['install', 'TeamSDK', '--from', team, '--path', team], 1)
    addon(['install', 'TeamSDK', '--from', team, '--path', join(team, 'inside')], 1)
    assert.equal(read(rc), original)
    const local = join(sub, 'lib space', 'TeamSDK')
    mkdirSync(local, { recursive: true })
    addon(['install', 'TeamSDK', '--from', team, '--path', './lib space/TeamSDK', '--project', '..'], 0, sub)
    assert.equal(json(rc)['workspace.addonOptions'].TeamSDK.path, './src/lib space/TeamSDK')
    assert.equal(read(join(local, 'README.md')), 'Keep this file')
    assert.equal(existsSync(join(local, '.git/config')), false)
    const relocated = join(tmp, 'relocated')
    cpSync(project, relocated, { recursive: true })
    write(join(relocated, 'app.lua'), 'print(TeamName, TeamValue)\n')
    assert.equal(check(relocated, 0).files, 1)
    addon(['install', '--offline'], 0, relocated)
    write(join(team, 'library/types.lua'), '---@meta\nTeamReplaced = {}\n')
    write(join(project, 'app.lua'), 'print(TeamName, TeamValue)\n')
    assert.equal(check(project, 0).files, 1)
    addon(['update', 'TeamSDK'])
    addon(['uninstall', 'TeamSDK'])
    assert.equal(check(project, 2).files, 1)
    assert.equal(read(join(local, 'README.md')), 'Keep this file')
    addon(['install', 'TeamSDK'])
    check(project, 0)
    addon(['uninstall', 'TeamSDK'])
    assert.deepEqual(requested(), [])
}

function onlineInstall() {
    env.LUALS_ADDON_TEST_REMOTE = 'second'
    assert.match(addon(['install', 'alpha', '--option', 'label=001', '--option', 'globals=true',
        '--option=realm=client', '--option', 'limit=0']), /dep .*required by alpha/)
    assert.deepEqual(requested(), ['download/first/alpha.zip', 'download/first/dep.zip'])
    assert.deepEqual(installed('alpha'), [1])
    assert.match(addon(['list']), /alpha \[explicit\] shared r1/)
    assert.deepEqual(json(rc)['workspace.addons'], ['alpha'])
    const selections = () => json(rc)['workspace.addonOptions']
    assert.deepEqual(selections().alpha.features, { globals: true, label: '001', limit: 0, realm: 'client' })
    assert.equal(selections().alpha.path, undefined)
    write(join(project, 'app.lua'), 'print(ApiLevel, SharedText, OptionalAccess, ClientAccess)\n')
    assert.equal(check(project, 0).files, 1)
    const before = read(rc)
    clear()
    addon(['install', '--offline'])
    addon(['install'])
    assert.equal(read(rc), before)
    assert.deepEqual(requested(), [])
    addon(['install', 'alpha', '--option', 'label=yes', '--option', 'realm=invalid', '--path', 'unchanged'], 1)
    addon(['option', 'alpha', 'mode', 'not-a-mode'], 1)
    addon(['option', 'alpha', 'limit', 'invalid'], 1)
    addon(['option', 'alpha', 'globals', 'TRUE'], 1)
    addon(['option', 'alpha', 'missing', 'true'], 1)
    assert.equal(read(rc), before)
    assert.equal(existsSync(join(project, 'unchanged')), false)
    assert.match(addon(['option', 'alpha', 'globals']), /default=false explicit=true effective=true/)
    for (const value of ['true', '001', 'a=b', '--reset', '']) {
        addon(['option', 'alpha', 'label', '--value=' + value])
        assert.equal(selections().alpha.features.label, value)
    }
    addon(['install', 'alpha', '--option', 'label=map=main', '--option', 'globals=false'])
    assert.equal(selections().alpha.features.label, 'map=main')
    assert.equal(selections().alpha.features.globals, false)
    assert.deepEqual(json(rc)['workspace.addons'], ['alpha'])
    check(project, 1)
    addon(['option', 'alpha', 'globals', '--reset'])
    assert.ok(!('globals' in selections().alpha.features))
    assert.match(addon(['option', 'alpha', 'globals']), /explicit=<unset> effective=false/)
    addon(['option', 'dep', 'shared', 'false'])
    assert.equal(selections().dep.features.shared, false)
    assert.deepEqual(json(rc)['workspace.addons'], ['alpha'])
    const report = listJson()
    assert.equal(report.format, 1)
    assert.deepEqual(report.projects.map(normalize), [project])
    assert.equal(normalize(report.project), project)
    assert.equal(normalize(report.path), rc)
    assert.deepEqual(report.config, json(rc))
    assert.deepEqual(report.warnings, [])
    const alpha = report.packages.find(pkg => pkg.name === 'alpha')
    assert.equal(alpha.explicit, true)
    assert.deepEqual(alpha.parents, [])
    assert.deepEqual(alpha.dependencies, ['dep'])
    assert.equal(alpha.installed, true)
    assert.equal(alpha.path, undefined)
    assert.equal(alpha.revision, 1)
    const realm = alpha.features.find(feature => feature.key === 'realm')
    assert.equal(realm.type, 'enum')
    assert.deepEqual(realm.values, ['client', 'server'])
    assert.equal(realm.effective, 'client')
    assert.equal(alpha.features.find(feature => feature.key === 'limit').effective, 0)
    const dep = report.packages.find(pkg => pkg.name === 'dep')
    assert.equal(dep.explicit, false)
    assert.deepEqual(dep.parents, ['alpha'])
    assert.deepEqual(dep.features, [
        { key: 'shared', type: 'boolean', default: true, explicit: false, effective: false },
    ])
    addon(['install', 'second'])
    addon(['install', 'dep'])
    addon(['uninstall', 'dep'])
    assert.match(addon(['list']), /dep \[dependency, required by alpha, second\]/)
    addon(['uninstall', 'second'])
    assert.match(addon(['list']), /dep \[dependency, required by alpha\]/)
    assert.deepEqual(requested(), ['download/first/second.zip'])
}

async function revisions() {
    clear()
    const prior = read(rc)
    const indexPath = join(cache, 'index.json')
    addon(['refresh'], 0, game)
    assert.deepEqual(requested(), ['latest/download/index.json'])
    const alpha = listJson().packages.find(pkg => pkg.name === 'alpha')
    assert.equal(alpha.revision, 1)
    assert.equal(alpha.available, 2)
    assert.deepEqual(installed('alpha'), [1])
    assert.equal(read(rc), prior)
    const good = read(indexPath)
    write(join(assets, 'bad/index.json'), { format: 1, packages: { '/../unsafe': [] } })
    env.LUALS_ADDON_TEST_REMOTE = 'bad'
    assert.match(addon(['refresh'], 1), /Invalid official/)
    assert.equal(read(indexPath), good)
    env.LUALS_ADDON_TEST_REMOTE = 'second'
    clear()
    addon(['install', 'alpha'])
    assert.deepEqual(installed('alpha'), [1])
    assert.deepEqual(requested(), [])
    const attachment = join(assets, 'second/alpha.zip')
    const original = readFileSync(attachment)
    write(attachment, Buffer.alloc(original.length))
    assert.match(addon(['update', 'alpha'], 1), /SHA-256/)
    write(attachment, Buffer.alloc(original.length + 1))
    assert.match(addon(['update', 'alpha'], 1), /size limit/)
    assert.deepEqual(installed('alpha'), [1])
    assert.equal(read(rc), prior)
    write(attachment, original)
    clear()
    const release1 = await hold('alpha')
    const release2 = await hold('alpha')
    addon(['update', 'alpha'])
    assert.deepEqual(requested(), ['latest/download/index.json', 'download/second/alpha.zip'])
    assert.deepEqual(installed('alpha'), [1, 2])
    await release1()
    addon(['update', 'alpha', '--offline'])
    assert.deepEqual(installed('alpha'), [1, 2])
    await release2()
    addon(['update', 'alpha', '--offline'])
    assert.deepEqual(installed('alpha'), [2])
    assert.equal(read(rc), prior)
    clear()
    env.LUALS_ADDON_TEST_REMOTE = 'third'
    addon(['update'])
    assert.deepEqual(requested(), ['latest/download/index.json'])
    assert.deepEqual(installed('outside'), [])
    version('4.1.0-preview')
    clear()
    addon(['update', 'alpha'])
    assert.deepEqual(requested(), ['latest/download/index.json', 'download/third/alpha.zip'])
    assert.deepEqual(installed('alpha'), [2, 3])
    assert.match(addon(['search', 'alpha']), /\[r3\]/)
    version('4.0.7')
    assert.match(addon(['search', 'alpha']), /\[r2\]/)
    clear()
    addon(['install', 'alpha', '--path', 'libs/alpha', '--offline'])
    assert.match(read(join(project, 'libs/alpha/library/types.lua')), /ApiLevel = 2/)
    assert.ok(!existsSync(join(project, 'libs/dep')))
    assert.equal(json(rc)['workspace.addonOptions'].alpha.features.label, 'map=main')
    const modified = '---@meta\nApiLevel = 100\n'
    write(join(project, 'libs/alpha/library/types.lua'), modified)
    addon(['update', 'alpha'])
    assert.equal(read(join(project, 'libs/alpha/library/types.lua')), modified)
    assert.deepEqual(requested(), [])
    addon(['uninstall', 'alpha'])
    assert.ok(!Object.hasOwn(json(rc), 'workspace.addons'))
    assert.equal(json(rc)['workspace.addonOptions'].alpha.path, './libs/alpha')
    assert.equal(json(rc)['workspace.addonOptions'].dep.features.shared, false)
    assert.equal(check(project, 4).files, 1)
    renameSync(join(project, 'libs/alpha'), join(tmp, 'moved'))
    assert.match(addon(['install', 'alpha'], 1), /libs[\\/]alpha/)
    assert.deepEqual(requested(), [])
    assert.deepEqual(installed('alpha'), [2, 3])
}

function historicInstall() {
    const fresh = join(tmp, 'fresh')
    const isolated = { LUALS_ADDON_DIR: join(tmp, 'fresh-data') }
    const conf = join(fresh, '.luarc.json')
    write(conf, {
        'runtime.version': 'Lua 5.1',
        'runtime.libraryVersions': { alpha: '9.9.9' },
        'workspace.addons': ['alpha'],
    })
    const initial = read(conf)
    const exec = args => addon(args, 0, fresh, host, isolated)
    clear()
    const report = JSON.parse(exec(['list', '--json']))
    assert.deepEqual(report.config, { 'workspace.addons': ['alpha'] })
    const alpha = report.packages.find(pkg => pkg.name === 'alpha')
    assert.equal(alpha.explicit, true)
    assert.equal(alpha.installed, false)
    assert.equal(alpha.available, 1)
    assert.ok(alpha.error)
    assert.equal(read(conf), initial)
    assert.equal(existsSync(isolated.LUALS_ADDON_DIR), false)
    assert.deepEqual(requested(), [])
    exec(['refresh'])
    exec(['install'])
    assert.equal(read(conf), initial)
    assert.deepEqual(requested(), ['latest/download/index.json', 'download/second/alpha.zip', 'download/first/dep.zip'])
    clear()
    const missing = join(tmp, 'only-dep')
    write(join(missing, '.luarc.json'), {
        'workspace.addons': ['alpha'],
        'workspace.addonOptions': { alpha: { path: '../packages/alpha' } },
    })
    const only = { LUALS_ADDON_DIR: join(tmp, 'only-dep-data') }
    addon(['install'], 0, missing, host, only)
    assert.deepEqual(requested(), ['download/first/dep.zip'])
    clear()
    addon(['install', 'alpha', '--from', '../packages/alpha', '--path', './copy'], 0, missing, host, only)
    assert.deepEqual(requested(), [])
    assert.ok(existsSync(join(missing, 'copy/config.json')))
    assert.ok(!existsSync(join(missing, 'dep')))
    const shared = join(tmp, 'unrelated')
    write(join(shared, '.luarc.json'), { 'workspace.addons': ['outside'] })
    addon(['install'], 0, shared)
    assert.deepEqual(installed('outside'), [2])
    clear()
    addon(['update'], 0, fresh, host, isolated)
    assert.deepEqual(requested(), ['latest/download/index.json'])
    assert.deepEqual(installed('outside'), [2])
}

function offline() {
    delete env.LUALS_ADDON_TEST_REMOTE
    env.LUALS_ADDON_DIR = join(tmp, 'clean')
    const other = join(tmp, 'other')
    write(join(other, '.luarc.json'), { 'workspace.addons': ['alpha'] })
    clear()
    bundle('first')
    const uninstalled = listJson('--project', other).packages.find(p => p.name === 'alpha')
    assert.equal(uninstalled.installed, false)
    assert.equal(uninstalled.description, 'Example command interface')
    assert.deepEqual(uninstalled.tags, ['commands'])
    assert.match(uninstalled.apis, /AlphaCommand/)
    assert.equal(uninstalled.features.find(f => f.key === 'globals').effective, false)
    for (const term of ['#commands', 'alphacommand', 'command interface']) {
        assert.match(addon(['search', term]), /alpha \[r1\]/)
    }
    assert.deepEqual(requested(), [])
    const root = join(stage, 'addons')
    const source = join(root, 'alpha.zip')
    mkdirSync(join(other, 'addons'), { recursive: true })
    write(join(other, 'addons/alpha.zip'), 'wrong working directory')
    const orig = readFileSync(source)
    write(source, Buffer.alloc(orig.length))
    assert.match(addon(['install', '--offline'], 1, other), /SHA-256/)
    write(source, orig)
    assert.match(addon(['install', 'unknown', '--offline'], 1, other), /does not include/)
    addon(['install', '--offline'], 0, other)
    bundle('second')
    const third = join(tmp, 'third')
    mkdirSync(third)
    addon(['install', 'alpha', '--project', third], 0, other)
    addon(['install', 'alpha', '--path', 'copy'], 0, third)
    assert.match(read(join(third, 'copy/library/types.lua')), /ApiLevel = 1/)
    assert.deepEqual(requested(), [])
    addon(['update', 'alpha'], 0, other)
    assert.deepEqual(requested(), ['latest/download/index.json'])
    clear()
    addon(['update', '--offline'], 0, other)
    addon(['install', 'alpha', '--path', 'copy', '--offline'], 0, other)
    assert.match(read(join(other, 'copy/library/types.lua')), /ApiLevel = 2/)
    assert.deepEqual(requested(), [])
    version('4.0.6')
    assert.match(addon(['install', 'second', '--offline'], 1, other), /compatible revision.*4\.0\.6/)
    version('4.0.7')
    const corrupt = join(root, 'outside.zip')
    const data = readFileSync(corrupt)
    const index = join(stage, 'script/addon/index.json')
    const info = json(index)
    for (const offset of [data.indexOf('library/'), data.lastIndexOf('library/')]) {
        assert.ok(offset >= 0)
        data.write('../hack/', offset)
    }
    info.packages.outside.at(-1).sha256 = createHash('sha256').update(data).digest('hex')
    write(index, info)
    write(corrupt, data)
    assert.match(addon(['install', 'outside', '--offline'], 1, other), /Invalid declaration archive/)
    assert.deepEqual(requested(), [])
}

function editing() {
    const dir = join(tmp, 'editing')
    const conf = join(dir, '.luarc.jsonc')
    const team = join(tmp, 'Team SDK')
    write(conf, '\uFEFF{\r\n  // keep\r\n  "workspace": { "addons": [ /* keep here */ ] },\r\n  "diagnostics.enable": false\r\n} // tail\r\n')
    const sub = join(dir, 'source')
    mkdirSync(sub)
    addon(['install', 'TeamSDK', '--from', team], 0, sub)
    assert.ok(!existsSync(join(dir, '.luarc.json')))
    assert.match(read(conf), /^\uFEFF\{\r\n  \/\/ keep/)
    assert.match(read(conf), /\/\* keep here \*\//)
    assert.match(read(conf), /"diagnostics.enable": false\r\n} \/\/ tail\r\n$/)
    assert.match(read(conf), /"path": "\.\.\/Team SDK"/)
    const preview = listJson('--project', dir).packages.find(p => p.name === 'TeamSDK')
    assert.deepEqual(preview.afterToggle, [])
    addon(['uninstall', 'TeamSDK'], 0, sub)
    assert.doesNotMatch(read(conf), /"addons"/)
    assert.match(read(conf), /"path": "\.\.\/Team SDK"/)
    assert.match(read(conf), /\/\* keep here \*\//)
    const strict = join(dir, '.luarc.json')
    write(strict, '{"workspace.addons":["a","b","c"]}')
    for (const name of ['b', 'c', 'a']) {
        addon(['uninstall', name], 0, sub)
        assert.ok(!json(strict)['workspace.addons']?.includes(name))
    }
    assert.deepEqual(json(strict), {})
    write(strict, { Lua: { workspace: { addons: ['+ alpha', 'alpha'], maxPreload: 42 } } })
    addon(['uninstall', 'alpha'], 0, sub)
    assert.deepEqual(json(strict), { Lua: { workspace: { maxPreload: 42 } } })
    const nested = join(game, 'client/nested')
    mkdirSync(nested)
    write(join(game, '.luarc.jsonc'), { 'workspace.folders': ['client/nested', 'client', 'server'] })
    addon(['install', 'TeamSDK', '--from', team], 0, nested)
    assert.deepEqual(json(join(nested, '.luarc.json'))['workspace.addons'], ['TeamSDK'])
    const parent = join(tmp, 'inherited')
    const child = join(parent, 'child')
    mkdirSync(child, { recursive: true })
    write(join(parent, '.luarc.json'), {
        'workspace.folders': ['child'], 'workspace.addons': ['alpha'],
        'workspace.addonOptions': { alpha: { path: '../packages/alpha', features: { globals: true } } },
    })
    const inherited = read(join(parent, '.luarc.json'))
    assert.match(addon(['option', 'alpha', 'globals'], 0, child), /effective=true/)
    addon(['option', 'alpha', 'globals', '--reset'], 0, child)
    assert.match(addon(['option', 'alpha', 'globals'], 0, child), /effective=false/)
    addon(['uninstall', 'alpha'], 0, child)
    assert.deepEqual(json(join(child, '.luarc.json'))['workspace.addons'], ['- alpha'])
    assert.equal(read(join(parent, '.luarc.json')), inherited)
    const manual = join(tmp, 'manual')
    write(join(manual, '.luarc.json'), {
        'workspace.addons': ['alpha'],
        'workspace.addonOptions': {
            alpha: { features: { globals: 'invalid', realm: 'client', mode: 'bad' } },
        },
    })
    const list = addon(['option', 'alpha'], 0, manual)
    assert.match(list, /alpha\.globals: expected boolean/)
    assert.match(list, /alpha\.mode: invalid value/)
    assert.match(list, /alpha\.realm .*effective="client"/)
    assert.match(list, /alpha\.globals .*effective=false/)
}

try {
    prepare()
    localSources()
    onlineInstall()
    await revisions()
    historicInstall()
    offline()
    editing()
    console.log('addon CLI passed')
} finally {
    for (const worker of holders) {
        worker.stdin.end('\n')
        worker.kill()
    }
    assert.equal(dirname(tmp), resolve('tmp'))
    await rm(tmp, { recursive: true, force: true, maxRetries: 8, retryDelay: 150 })
}
