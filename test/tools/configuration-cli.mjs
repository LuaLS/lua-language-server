import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'

const executable = resolve('bin', process.platform === 'win32' ? 'lua-language-server.exe' : 'lua-language-server')
mkdirSync('tmp', { recursive: true })
const cwd = mkdtempSync(resolve('tmp', 'cli-config-'))
const output = join(cwd, 'tmp', 'config')
const names = ['luarc.schema.json', 'luarc.zh-cn.schema.json', 'package.json', 'package.nls.json', 'package.nls.zh-cn.json']

function run(args, expected = 0) {
    const result = spawnSync(executable, args, { cwd, encoding: 'utf8', timeout: 10000 })
    assert.ifError(result.error)
    assert.equal(result.status, expected, result.stderr)
    assert.doesNotMatch(result.stderr, /stack traceback/)
    if (expected === 0) assert.equal(result.stderr, '')
    return result
}

try {
    assert.match(run(['--build-config', '--help']).stdout, /^Usage: lua-language-server --build-config/)
    assert.match(run(['--build-config='], 1).stderr, /Usage/)
    assert.match(run(['--build-config', 'extra', 'argument'], 1).stderr, /Usage/)
    assert.match(run(['--build-config=extra', 'argument'], 1).stderr, /Usage/)
    assert.deepEqual(readdirSync(cwd), [])

    run(['--build-config'])
    assert.deepEqual(readdirSync(output).sort(), names)
    const manifest = JSON.parse(readFileSync(join(output, 'package.json'), 'utf8'))
    assert.equal(manifest.contributes.configuration.properties['Lua.runtime.version'].scope, 'window')
    const target = 'extension settings'
    for (const args of [
        ['--build-config=' + target],
        ['--build_config=' + target],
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
    assert.equal(JSON.parse(readFileSync(file, 'utf8')).name, 'keep')
    writeFileSync(file, '{')
    assert.match(run(['--build-config', target], 1).stderr, /package\.json/)
    assert.equal(readFileSync(file, 'utf8'), '{')
    assert.ok(run(['--build-config', file], 1).stderr.length > 0)
    assert.equal(existsSync(join(cwd, 'log')), false)
    console.log('Configuration CLI and script entry points passed')
} finally {
    rmSync(cwd, { recursive: true, force: true })
}
