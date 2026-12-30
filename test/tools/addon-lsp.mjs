import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { once } from 'node:events'
import { rm } from 'node:fs/promises'
import { existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { fileURLToPath, pathToFileURL } from 'node:url'

const binary = resolve('bin', process.platform === 'win32' ? 'luals.exe' : 'luals')
mkdirSync('tmp', { recursive: true })
const tmp = mkdtempSync(resolve('tmp', 'addon-lsp-'))
const cache = join(tmp, 'empty-cache')
const env = { ...process.env, LUALS_ADDON_DIR: cache, LUALS_SESSION_DIR: join(tmp, 'sessions') }
const root = join(tmp, 'game')
const client = join(root, 'client')
const server = join(root, 'server')
const source = join(tmp, 'team-sdk')
const copy = join(client, 'lib %23', 'team')
const save = (path, value) => {
    mkdirSync(dirname(path), { recursive: true })
    writeFileSync(path, typeof value === 'string' ? value : JSON.stringify(value))
}
const addon = (cwd, ...args) => {
    const p = spawnSync(binary, ['addon', ...args], { cwd, env, windowsHide: true, encoding: 'utf8', timeout: 10000 })
    assert.ifError(p.error)
    assert.equal(p.status, 0, p.stderr)
}
const text = 'print(TeamName, OptionalName, SharedName)\n'
function installShared(revision) {
    const sha256 = String(revision).repeat(64)
    const dir = join(cache, 'packages', 'MissingForTest', 'r' + revision + '-' + sha256)
    mkdirSync(join(dir, 'leases'), { recursive: true })
    save(join(dir, 'installed.json'), {
        name: 'MissingForTest', revision, sha256, minimum: '4.0.7', size: 1, release: 'test', dependencies: [],
    })
    save(join(dir, 'content/config.json'), {})
    const target = join(dir, 'content/library/type.lua')
    save(target, '---@meta\nSharedName = ' + revision + '\n')
    send('$/addons/changed', { revisions: { MissingForTest: revision } })
    return target
}
save(join(root, '.luarc.json'), { 'workspace.folders': ['client', 'server'] })
for (const dir of [client, server]) save(join(dir, 'test.lua'), text)
save(join(source, 'config.json'), {
    features: { globals: { type: 'boolean', default: false, library: ['features/globals'] } },
})
save(join(source, 'library/types.lua'), '---@meta\n---@type string\nTeamName = ""\n')
save(join(source, 'features/globals/optional.lua'), '---@meta\n---@type integer\nOptionalName = 0\n')
addon(client, 'install', 'TeamSDK', '--from', source, '--path', copy, '--option', 'globals=true', '--offline')
addon(server, 'install', 'TeamSDK', '--from', copy, '--offline')
const config = JSON.parse(readFileSync(join(server, '.luarc.json'), 'utf8'))
config['workspace.addons'].push('MissingForTest')
save(join(server, '.luarc.json'), config)
const proc = spawn(binary, ['--log-path=' + join(tmp, 'logs'), '--num-threads=2'], {
    cwd: root, env, windowsHide: true, stdio: ['pipe', 'pipe', 'pipe'],
})
const done = once(proc, 'close')
const replies = new Map()
const warnings = []
let serial = 0
let stderr = ''
let buffer = Buffer.alloc(0)
proc.stderr.on('data', chunk => { stderr += chunk })
proc.stdout.on('data', chunk => {
    buffer = Buffer.concat([buffer, chunk])
    while (true) {
        const end = buffer.indexOf('\r\n\r\n')
        if (end < 0) return
        const size = Number(buffer.toString('ascii', 0, end).match(/Content-Length: (\d+)/i)[1])
        if (buffer.length < end + 4 + size) return
        const msg = JSON.parse(buffer.subarray(end + 4, end + 4 + size))
        buffer = buffer.subarray(end + 4 + size)
        if (msg.id !== undefined && !msg.method) replies.set(msg.id, msg)
        if (msg.method === 'window/showMessage') warnings.push(msg.params.message)
    }
})
const send = (method, params, id) => {
    const body = JSON.stringify({ jsonrpc: '2.0', id, method, params })
    proc.stdin.write('Content-Length: ' + Buffer.byteLength(body) + '\r\n\r\n' + body)
}
const request = async (method, params) => {
    const id = ++serial
    send(method, params, id)
    const deadline = Date.now() + 12000
    while (!replies.has(id) && Date.now() < deadline && proc.exitCode === null) await delay(20)
    const reply = replies.get(id)
    assert.ok(reply, 'No reply to ' + method + ': ' + stderr)
    assert.ok(!reply.error, JSON.stringify(reply.error))
    return reply.result
}
const uri = dir => pathToFileURL(join(dir, 'test.lua')).href
async function definition(dir, name, expected) {
    const deadline = Date.now() + 9000
    const want = expected ? [resolve(copy, expected).toLowerCase()] : []
    let found
    do {
        const items = await request('textDocument/definition', {
            textDocument: { uri: uri(dir) }, position: { line: 0, character: text.indexOf(name) + 2 },
        })
        found = (items ?? []).map(location => resolve(fileURLToPath(location.uri ?? location.targetUri)).toLowerCase())
        if (JSON.stringify(found) === JSON.stringify(want)) return
        await delay(100)
    } while (Date.now() < deadline)
    assert.deepEqual(found, want, JSON.stringify({ name, dir, found, want, warnings, stderr }))
}
try {
    await request('initialize', { rootUri: pathToFileURL(root).href, capabilities: {} })
    send('initialized', {})
    for (const dir of [client, server]) {
        send('textDocument/didOpen', { textDocument: { uri: uri(dir), languageId: 'lua', version: 1, text } })
    }
    await definition(client, 'TeamName', 'library/types.lua')
    await definition(client, 'OptionalName', 'features/globals/optional.lua')
    await definition(server, 'TeamName', 'library/types.lua')
    await definition(server, 'OptionalName', null)
    assert.ok(warnings.some(message => /MissingForTest.*addon install/.test(message)), JSON.stringify(warnings))
    assert.ok(!existsSync(cache))
    await definition(server, 'SharedName', null)
    await definition(server, 'SharedName', installShared(1))
    await definition(server, 'SharedName', installShared(2))
    await definition(client, 'SharedName', null)
    addon(client, 'option', 'TeamSDK', 'globals', '--reset')
    await definition(client, 'OptionalName', null)
    await definition(client, 'TeamName', 'library/types.lua')
    addon(client, 'uninstall', 'TeamSDK')
    await definition(client, 'TeamName', null)
    await definition(server, 'TeamName', 'library/types.lua')
    addon(client, 'install', 'TeamSDK', '--offline')
    await definition(client, 'TeamName', 'library/types.lua')
    await request('shutdown', null)
    send('exit')
    assert.equal((await done)[0], 0, stderr)
    assert.doesNotMatch(stderr, /stack traceback/)
    console.log('addon LSP passed')
} finally {
    if (proc.exitCode === null) proc.kill()
    await done
    assert.equal(dirname(tmp), resolve('tmp'))
    await rm(tmp, { recursive: true, force: true, maxRetries: 8, retryDelay: 150 })
}
