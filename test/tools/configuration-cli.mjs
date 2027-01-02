import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'

const executable = resolve('bin', process.platform === 'win32' ? 'luals.exe' : 'luals')
mkdirSync('tmp', { recursive: true })
const cwd = mkdtempSync(resolve('tmp', 'cli-config-'))
const output = join(cwd, 'tmp', 'config')
const names = ['package.json', ...['', '.zh-cn', '.zh-tw', '.es-419', '.pt-br', '.ja-jp'].flatMap(suffix =>
    ['luarc' + suffix + '.schema.json', 'package.nls' + suffix + '.json'])].sort()

function run(args, expected = 0, workingDirectory = cwd) {
    const result = spawnSync(executable, args, { cwd: workingDirectory, encoding: 'utf8', timeout: 10000 })
    assert.ifError(result.error)
    assert.equal(result.status, expected, result.stderr)
    assert.doesNotMatch(result.stderr, /stack traceback/)
    if (expected === 0) assert.equal(result.stderr, '')
    return result
}

try {
    const success = run(['--test', 'tools.locale', '--locale=en-US'], 0, resolve()).stdout
    assert.match(success, /Test filter: test\.tools\.locale/)
    assert.match(success, /\[test\.tools\.locale\] Running tests/)
    assert.match(success, /All tests passed\./)
    const summary = run(['--test', 'project.snapshot', '--locale=en-US'], 0, resolve()).stdout
    assert.match(summary, /Workspace diagnostics: \d+ in project/)
    assert.match(summary, /Lua heap after GC \(MiB\)/)
    assert.doesNotMatch(summary, /[\u4e00-\u9fff]/)
    const multilingual = run(['--test', 'feature.meta-editor', '--locale=ja'], 0, resolve()).stdout
    assert.match(multilingual, /すべてのテストに合格しました。/)
    const failure = run(['--locale', 'ja', '--test', 'missing-suite'], 1, resolve()).stdout
    assert.match(failure, /「test\.missing-suite」に一致するテストがありません/)
    assert.doesNotMatch(failure, /stack traceback|测试失败/)
    assert.match(run(['--help', '--locale=zh-TW']).stdout, /管理 API 宣告套件 \(addon --help\)/)
    assert.match(run(['addon', 'help', '--locale', 'ja']).stdout, /--json +エディター/)
    assert.match(run(['status', '--locale=es-MX', '--task'], 2).stderr, /entero positivo para --task/)
    assert.equal(JSON.parse(run(['status', '--locale=es-MX', '--json', '--task'], 2).stdout).error, 'Expected a positive integer for --task')
    assert.match(run(['--build-config', '--help']).stdout, /^Usage: luals --build-config/)
    assert.match(run(['--build-config='], 1).stderr, /Usage/)
    assert.match(run(['--build-config', 'extra', 'argument'], 1).stderr, /Usage/)
    assert.match(run(['--build-config=extra', 'argument'], 1).stderr, /Usage/)
    assert.match(run(['--log-path=logs', '--build-config='], 1).stderr, /Usage/)
    for (const other of ['--check=.', '--doc=.', '--test']) {
        assert.match(run([other, '--build-config=extra'], 2).stderr, /only one command/)
        assert.match(run(['--build-config=extra', other], 2).stderr, /only one command/)
    }
    assert.deepEqual(readdirSync(cwd), [])
    for (const name of ['001', 'false']) {
        run(['--log-path=logs', '--build-config', name])
        assert.deepEqual(readdirSync(join(cwd, name)).sort(), names)
    }

    run(['--build-config'])
    assert.deepEqual(readdirSync(output).sort(), names)
    const manifest = JSON.parse(readFileSync(join(output, 'package.json'), 'utf8'))
    const properties = manifest.contributes.configuration.properties
    assert.equal(properties['Lua.runtime.version'].scope, 'window')
    assert.equal(properties['Lua.type.strictClassCheck'].default, false)
    assert.equal(properties['Lua.type.strictClassCheck'].type, 'boolean')
    assert.equal(properties['Lua.hover.maxTypes'].default, 10)
    assert.equal(properties['Lua.hover.previewFields'].default, 20)
    const deprecated = [
        'Lua.hover.expandAlias', 'Lua.type.checkTableShape', 'Lua.runtime.meta',
        'Lua.runtime.plugin', 'Lua.runtime.pluginArgs', 'Lua.docScriptPath',
        'Lua.workspace.checkThirdParty', 'Lua.workspace.userThirdParty',
    ]
    assert.equal(properties['Lua.completion.autoRequire'].default, false)
    assert.equal(properties['Lua.completion.requireFunction'].default, 'require')
    const inactive = ['Lua.spell.dict', 'Lua.nameStyle.config']
    const legacy = ['Lua.hover.enumsLimit', ...deprecated, ...inactive]
    for (const key of legacy) assert.equal(properties[key], undefined)
    for (const suffix of ['', '.zh-cn']) {
        const read = file => JSON.parse(readFileSync(join(output, file), 'utf8'))
        const settings = read('package.nls' + suffix + '.json')
        const schema = read('luarc' + suffix + '.schema.json')
        const strictClass = schema.definitions['Lua.type.strictClassCheck']
        assert.equal(strictClass.default, false)
        assert.ok(settings['config.type.strictClassCheck'])
        assert.equal(strictClass.description, settings['config.type.strictClassCheck'])
        for (const field of ['maxTypes', 'previewFields', 'viewString', 'viewStringMax', 'viewNumber', 'expandAlias']) {
            const message = settings['config.hover.' + field]
            assert.ok(message)
            assert.equal(schema.definitions['Lua.hover.' + field].description, message)
        }
        for (const name of [...deprecated, ...inactive]) {
            const def = schema.definitions[name]
            assert.equal(def.deprecated, deprecated.includes(name) || undefined, name)
            assert.equal(def.doNotSuggest, true, name)
            assert.equal(def.description, settings['config.' + name.slice(4)])
        }
        const oldName = schema.definitions['Lua.hover.enumsLimit']
        assert.equal(oldName.description, settings['config.hover.enumsLimit'])
        assert.match(oldName.description, suffix ? /^（废弃）/ : /^\(Deprecated\)/)
        assert.match(oldName.description, /hover\.maxTypes/)
        assert.deepEqual(oldName, { ...schema.definitions['Lua.hover.maxTypes'], description: oldName.description, doNotSuggest: true })
        assert.match(schema.definitions['Lua.type.checkTableShape'].description, /shape/)
        assert.match(schema.definitions['Lua.runtime.meta'].description, /--meta-path/)
        for (const group of ['nameStyle', 'spell']) {
            assert.equal(schema.properties[group], undefined)
            assert.ok(schema.patternProperties['^Lua$'].patternProperties['^' + group + '$'])
        }
        for (const object of [schema, schema.definitions.rule]) {
            const hover = object.properties.hover
            assert.equal(hover.properties.expandAlias, undefined)
            assert.equal(hover.properties.enumsLimit, undefined)
            assert.equal(hover.patternProperties['^enumsLimit$'].$ref, '#/definitions/Lua.hover.enumsLimit')
            assert.deepEqual(object.patternProperties['^hover\\.enumsLimit$'], hover.patternProperties['^enumsLimit$'])
        }
        for (const key of ['docScriptPath', 'workspace.checkThirdParty', 'workspace.userThirdParty']) {
            const message = settings['config.' + key]
            assert.match(message, key === 'docScriptPath' ? /--doc/ : /workspace\.library/)
            assert.equal(schema.definitions['Lua.' + key].description, message)
        }
    }
    const target = 'extension settings'
    for (const args of [
        ['--build-config=' + target],
        ['--build_config=' + target],
        ['--log-path=logs', '--build-config=' + target],
        ['--locale', 'en-us', '--build_config', target, '--log-path=logs'],
        ['--build-config', target],
        [resolve('tools/build-config.lua'), target],
        [resolve('tools/configuration.lua'), target],
    ]) {
        const result = run(args)
        assert.match(result.stdout, /luarc\.schema\.json/)
        for (const name of names) {
            assert.deepEqual(readFileSync(join(cwd, target, name)), readFileSync(join(output, name)))
        }
    }
    const file = join(cwd, target, 'package.json')
    writeFileSync(file, '{"name":"keep"}')
    run(['--build-config', target])
    const minimal = JSON.parse(readFileSync(file, 'utf8'))
    assert.equal(minimal.name, 'keep')
    for (const key of legacy) properties[key] = {}
    writeFileSync(file, JSON.stringify(manifest))
    run(['--build-config', target])
    const updated = JSON.parse(readFileSync(file, 'utf8'))
    for (const key of legacy) assert.equal(updated.contributes.configuration.properties[key], undefined)
    writeFileSync(file, '{')
    assert.match(run(['--build-config', target], 1).stderr, /package\.json/)
    assert.equal(readFileSync(file, 'utf8'), '{')
    assert.ok(run(['--build-config', file], 1).stderr.length > 0)
    assert.equal(existsSync(join(cwd, 'log')), false)
    console.log('Configuration CLI and script entry points passed')
} finally {
    rmSync(cwd, { recursive: true, force: true })
}
