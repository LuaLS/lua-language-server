import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { once } from 'node:events'
import { mkdirSync, mkdtempSync, readFileSync, rmSync, unlinkSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { pathToFileURL } from 'node:url'

const exe = resolve('bin', process.platform === 'win32' ? 'luals.exe' : 'luals')
mkdirSync('tmp', { recursive: true })
const cwd = mkdtempSync(resolve('tmp/s-'))
const env = { ...process.env, LUALS_SESSION_DIR: join(cwd, 'run') }
const opts = { env, cwd, windowsHide: true, timeout: 15000, encoding: 'utf8' }
const version = readFileSync('VERSION', 'utf8').trim()
const root = join(cwd, '1')
const file = join(root, 'a.lua')
const disk = "local value = 'disk'\nprint(value)\n"
for (const name of ['1', '001', '#1']) mkdirSync(join(cwd, name))
writeFileSync(file, disk)
const editors = []

function run(args, code = 0) {
    const out = spawnSync(exe, args, opts)
    assert.equal(out.status, code, JSON.stringify({ args, stdout: out.stdout, stderr: out.stderr, error: out.error }))
    assert.equal(out.stderr, '')
    assert.ok(!out.stdout.includes('\rChecking'))
    return out.stdout
}

const json = (...args) => JSON.parse(run([...args, '--json']))
const failure = (...args) => JSON.parse(run([...args, '--json'], 2)).error
const hover = (...args) => json('hover', file, '2', '7', ...args)
const byId = id => ['--session', String(id)]
async function open(path) {
    const p = spawn(exe, ['open', path, '--json'], opts)
    let out = ''
    p.stdout.on('data', block => { out += block })
    const [code] = await once(p, 'close')
    assert.equal(code, 0, out)
    return JSON.parse(out)
}

async function waitFor(get) {
    const end = Date.now() + 6500
    while (Date.now() < end) {
        const result = get()
        if (result) return result
        await delay(40)
    }
    assert.fail('Timed out waiting for session state')
}

function checkMemory(session) {
    const { threads, luaBytes, residentBytes, privateBytes } = session.memory
    const heaps = Object.values(threads)
    assert.ok(heaps.every(bytes => Number.isSafeInteger(bytes) && bytes > 0))
    assert.equal(heaps.reduce((a, b) => a + b, 0), luaBytes)
    assert.ok(threads.master > 0 && threads.master < luaBytes)
    for (const group of ['afs-reader', 'afs-writer', 'snapshot']) {
        assert.ok(Object.keys(threads).some(name => name.startsWith(group + '-')), group)
    }
    if (!session.managed) {
        for (const stream of ['stdio-r', 'stdio-w']) {
            assert.ok(Object.keys(threads).some(name => name.startsWith(stream + '-')), stream)
        }
    }
    if (['win32', 'darwin', 'linux'].includes(process.platform)) assert.ok(residentBytes > 0)
    if (process.platform === 'win32') assert.ok(privateBytes > 0)
}

function interactive() {
    const folder = 'interactive project'
    mkdirSync(join(cwd, folder))
    writeFileSync(join(cwd, folder, 'main.lua'), disk)
    const args = ['-e', "package.loaded['cli.terminal']=function() return true end", resolve('main.lua')]
    const input = [
        '', 'help', 'invalid', 'open "unfinished', 'open "interactive project"',
        "hover 'interactive project/main.lua' 2 7", 'check "interactive project" --json',
        'version', 'exit', 'invalid',
    ].join('\n')
    const out = spawnSync(exe, args, { ...opts, input })
    assert.equal(out.status, 0, out.stderr)
    assert.match(out.stdout, /Usage: luals/)
    assert.match(out.stdout, /'disk'/)
    assert.match(out.stdout, /"count":0/)
    assert.ok(out.stdout.includes('> ' + version))
    assert.equal(out.stderr.match(/Unknown command/g)?.length, 1)
    assert.match(out.stderr, /Unclosed quote/)
    assert.equal(json('close', folder).stopped.length, 1)
    const eof = spawnSync(exe, args, { ...opts, input: 'version\n' })
    assert.equal(eof.status, 0, eof.stderr)
    assert.ok(eof.stdout.includes('> ' + version))
}

async function cli() {
    assert.deepEqual(json('status').sessions, [])
    assert.match(failure('diagnostic', file), /luals open/)
    assert.match(failure('hover', file, '2', '7'), /luals open/)
    const [a, b, c] = await Promise.all([open('1'), open(root), open('./1')])
    assert.equal(a.id, b.id)
    assert.equal(a.id, c.id)
    assert.equal(json('status').sessions.length, 1)
    assert.equal(json('status', '#' + a.id).sessions[0].id, a.id)
    assert.equal(json('open', file).id, a.id)
    assert.equal(json('diagnostic', ...byId(a.id)).count, 0)
    assert.equal(json('diagnostic', '#' + a.id).files, 1)
    checkMemory(json('status', '#' + a.id).sessions[0])
    const summary = run(['status']).split('\n').find(line => line.includes('Lua memory'))
    assert.match(summary, /Lua memory \d+\.\d MiB/)
    assert.doesNotMatch(summary, /\b(main|workers)\b/)
    assert.match(hover().result.contents.value, /disk/)
    const complete = (...args) => json('completion', file, '3', '1', ...args)
    const input = ['--input', 'local y3 = { game = { title = value, code = 32 } }\ny3.game.']
    const members = complete(...input)
    assert.deepEqual(members.result.map(r => r.label), ['code', 'title'])
    assert.equal(members.result[0].type, '32')
    assert.ok(members.result.every(r => !r.documentation && !r.data))
    const selected = complete(...input, '--item', 'title')
    assert.equal(selected.result.length, 1)
    assert.match(selected.result[0].documentation, /disk/)
    assert.deepEqual(complete(...input, '--item', 'not_here').result, [])
    assert.match(run(['completion', file, '3', '1', ...input]), /code\s+32/)
    assert.match(run(['completion', file, '3', '1', ...input, '--item=title']), /disk/)
    assert.match(failure('completion', file, '3', '1', '--input'), /--input/)
    assert.match(failure('completion', file, '3', '1', '--item'), /--item/)
    assert.ok(complete('--input', 'va').result.some(r => r.label === 'value'))
    assert.ok(!complete('--input', 'y3').result.some(r => r.label === 'y3'))
    assert.ok(json('completion', file, '2', '10', '--item', 'value').result.length)
    assert.equal(readFileSync(file, 'utf8'), disk)
    assert.match(hover().result.contents.value, /disk/)
    assert.ok(json('definition', file, '2', '7').result.length)
    assert.equal(json('references', file, '2', '7').result.length, 2)
    assert.ok(json('symbols', 'value', ...byId(a.id)).result.length)
    assert.deepEqual(run(['diagnostic', file, '--jsonl']).trim().split('\n').map(s => JSON.parse(s).type), ['progress', 'progress', 'done'])
    writeFileSync(file, disk + 'UnknownFromDisk()\n')
    const stream = run(['diagnostic', '1', '--jsonl']).trim().split('\n').map(s => JSON.parse(s))
    assert.ok(stream.some(e => e.type === 'diagnostic' && e.diagnostic.message.includes('UnknownFromDisk')))
    assert.equal(stream.at(-1).count, 1)
    assert.equal(JSON.parse(run(['check', '1', '--json'], 1)).count, 1)
    assert.match(run(['diagnostic', file]), /UnknownFromDisk/)
    const task = String(json('diagnostic', file, '--async').task)
    await waitFor(() => json('status', '--task', task).sessions[0].task.state === 'done')
    assert.equal(json('result', task).count, 1)
    for (let i = 0; i < 8; i++) {
        const next = json('diagnostic', file, '--async')
        await waitFor(() => json('status', '--task', String(next.task)).sessions[0].task.state === 'done')
    }
    assert.match(failure('result', task), /Task/)
    assert.match(failure('result', '987654'), /Task/)
    writeFileSync(file, disk)
    assert.equal(json('diagnostic', file).count, 0)
    writeFileSync(join(cwd, 'config.json'), JSON.stringify({ 'diagnostics.disable': ['undefined-global'] }))
    writeFileSync(file, disk + 'UnknownFromConfig()\n')
    assert.match(failure('open', '1', '--config', 'config.json'), /new-session/)
    const duplicate = json('open', '1', '--new-session', '--config', 'config.json')
    assert.equal(json('diagnostic', ...byId(duplicate.id)).count, 0)
    assert.equal(json('diagnostic', ...byId(a.id)).count, 1)
    assert.ok(duplicate.id > a.id)
    assert.match(failure('open', '1'), /Multiple/)
    assert.equal(json('status').sessions.length, 2)
    assert.deepEqual(json('close', '#' + duplicate.id).stopped, [duplicate.id])
    assert.match(failure('status', '#' + duplicate.id), /available/)
    const other = json('diagnostic', '001').session
    const hash = json('open', './#1').id
    assert.equal(new Set([a.id, other, hash]).size, 3)
    assert.equal(json('status', '001').sessions[0].id, other)
    assert.deepEqual(json('kill', ...byId(other)).stopped, [other])
    assert.deepEqual(json('kill').stopped, [a.id, hash])
    assert.deepEqual(json('kill').stopped, [])
    assert.match(failure('result', task), /Task/)
    writeFileSync(file, disk)
    const single = json('open', file, '--livetime', '1')
    assert.ok(single.id > hash)
    assert.equal(json('diagnostic', file).count, 0)
    writeFileSync(file, disk + 'UnknownFromSingle()\n')
    assert.equal(json('diagnostic', file).count, 1)
    unlinkSync(file)
    const failed = String(json('diagnostic', ...byId(single.id), '--async').task)
    await waitFor(() => json('status', '--task', failed).sessions[0].task.state === 'failed')
    assert.match(failure('result', failed), /Cannot read/)
    await waitFor(() => !json('status').sessions.length)
    writeFileSync(file, disk)
    console.log('CLI session reuse, streaming, tasks, fresh disk reads, shutdown and expiry passed')
}

function completionPreview() {
    const preview = join(cwd, 'preview')
    mkdirSync(preview)
    const main = join(preview, 'main.lua')
    const source = "local y3 = { game = require 'game' }\n\nreturn y3.game"
    writeFileSync(main, source)
    writeFileSync(join(preview, 'game.lua'), [
        '---@class Game', 'local game = {}', '---Start the game.',
        '---@param id integer', 'function game.start(id) end', 'return game',
    ].join('\n'))
    const session = json('open', preview)
    const args = ['completion', main, '2', '1', ...byId(session.id)]
    const list = json(...args, '--input', 'y3.game.').result
    assert.ok(list.some(row => row.label.startsWith('start') && row.type === 'function'), JSON.stringify(list))
    const found = json(...args, '--input=y3.game.st', '--item', 'start').result
    assert.ok(found.length && found.every(r => /Start the game\./.test(r.documentation)))
    assert.ok(json(...args, '--input', 'y3.', '--item', 'game').result.some(r => r.type === 'Game'))
    assert.deepEqual(json(...args, '--input', 'y3.game.missing', '--item', 'missing').result, [])
    assert.match(failure('completion', main, '300', '1'), /outside/)
    assert.equal(readFileSync(main, 'utf8'), source)
    json('close', ...byId(session.id))
    console.log('Completion preview with nested modules and filtered signatures passed')
}

async function moduleReports() {
    const dir = join(cwd, 'modules')
    mkdirSync(join(dir, 'sample'), { recursive: true })
    writeFileSync(join(dir, 'sample', 'init.lua'), 'return {}\n')
    const a = join(dir, 'a.lua')
    const b = join(dir, 'b.lua')
    writeFileSync(a, "return require 'sample'\n")
    writeFileSync(b, "return require 'sample.init'\n")
    const moduleConflicts = report => Object.entries(report.diagnostics).flatMap(([uri, items]) =>
        items.filter(d => d.code === 'different-requires').map(() => uri)).sort()
    const checked = JSON.parse(run(['check', dir, '--check-level=Hint', '--json'], 1))
    const expected = moduleConflicts(checked)
    assert.deepEqual(expected.map(uri => uri.split('/').pop()), ['a.lua', 'b.lua'])
    const id = json('open', dir).id
    const events = run(['diagnostic', ...byId(id), '--jsonl']).trim().split('\n').map(s => JSON.parse(s))
    const conflicts = events.filter(e => e.type === 'diagnostic' && e.diagnostic.code === 'different-requires')
    assert.deepEqual(conflicts.map(e => e.uri).sort(), expected)
    assert.equal(events.at(-1).type, 'done')
    assert.ok(!events.some(e => e.diagnostic?.moduleTarget))
    // Keep the parser busy after the file watcher has finished reading the new text.
    const padding = ';'.repeat(32768) + '\n'
    async function afterWrite(name, marker) {
        writeFileSync(b, padding + marker + "()\nreturn require '" + name + "'\n")
        // The OS can batch successive file notifications. Check both files in the first report for this edit.
        const current = await waitFor(() => {
            const report = json('diagnostic', ...byId(id))
            return report.diagnostics[expected[1]]?.some(d => d.message.includes(marker)) && report
        })
        return moduleConflicts(current)
    }
    assert.deepEqual(await afterWrite('sample', 'DiskShortName'), [])
    assert.deepEqual(await afterWrite('sample.init', 'DiskFullName'), expected)
    assert.deepEqual(json('close', '#' + id).stopped, [id])
}

async function editor(name, text, legacy) {
    const args = ['--log-path=' + join(cwd, text)]
    if (legacy) {
        const setup = legacy === 'incompatible' ? "require('service.registry').protocol = 99" : ''
        args.unshift('-e', "package.preload['runtime.version']=function() " + setup + " return {getVersion=function() return '4.0.0-old' end} end", resolve('main.lua'))
    }
    const proc = spawn(exe, args, { env, cwd, windowsHide: true, stdio: ['pipe', 'pipe', 'inherit'] })
    const closed = once(proc, 'close')
    const send = (method, params, id) => {
        const body = JSON.stringify({ jsonrpc: '2.0', id, method, params })
        proc.stdin.write('Content-Length: ' + Buffer.byteLength(body) + '\r\n\r\n' + body)
    }
    editors.push(async () => {
        if (proc.exitCode === null) {
            send('shutdown', null, 3)
            send('exit')
        }
        await closed
    })
    let buffer = Buffer.alloc(0)
    const replies = new Map()
    proc.stdout.on('data', data => {
        buffer = Buffer.concat([buffer, data])
        while (true) {
            const end = buffer.indexOf('\r\n\r\n')
            if (end < 0) return
            const length = Number(buffer.toString('ascii', 0, end).match(/Content-Length: (\d+)/i)[1])
            if (buffer.length < end + 4 + length) return
            const response = JSON.parse(buffer.subarray(end + 4, end + 4 + length))
            buffer = buffer.subarray(end + 4 + length)
            if (response.id) replies.set(response.id, response)
        }
    })
    const uri = pathToFileURL(file).href
    const capabilities = { textDocument: { completion: { completionItem: {
        labelDetailsSupport: true, documentationFormat: ['markdown'],
        resolveSupport: { properties: ['detail', 'documentation'] },
    } } } }
    send('initialize', { rootUri: pathToFileURL(root).href, clientInfo: name ? { name, version: '1.0' } : undefined, capabilities }, 1)
    const init = await waitFor(() => replies.get(1))
    assert.equal(init.result.serverInfo.version, legacy ? '4.0.0-old' : version)
    assert.equal(init.result.capabilities.experimental.luals.help, 'luals help')
    send('initialized', {})
    send('textDocument/didOpen', { textDocument: { uri, version: 1, languageId: 'lua', text: disk } })
    send('textDocument/didChange', { textDocument: { uri, version: 2 }, contentChanges: [{ text: disk.replace('disk', text) + 'BufferOnly()\n' }] })
    send('textDocument/hover', { textDocument: { uri }, position: { line: 1, character: 6 } }, 2)
    const result = await waitFor(() => replies.get(2))
    assert.ok(result.result.contents.value.includes(text))
    const session = json('status').sessions.find(s => s.pid === proc.pid)
    if (text === 'latest') {
        send('textDocument/completion', {
            textDocument: { uri }, position: { line: 1, character: 9 }, context: { triggerKind: 1 },
        }, 4)
        const list = (await waitFor(() => replies.get(4))).result
        const candidate = list.find(row => row.label === 'value')
        assert.ok(candidate.data && !candidate.documentation)
        let preview
        for (const input of ['v', 'va', 'val', 'valu', 'value']) {
            preview = json('completion', file, '3', '1', '--input', input, '--item', 'value', ...byId(session.id))
            assert.equal(preview.unsaved, true)
            assert.ok(preview.result[0].documentation.includes(text))
        }
        send('completionItem/resolve', candidate, 5)
        const resolved = (await waitFor(() => replies.get(5))).result
        assert.equal(resolved.documentation.value, preview.result[0].documentation)
        assert.equal(resolved.detail, preview.result[0].detail)
    }
    return session
}

async function windows() {
    const a = await editor('VS Code', 'oldOne', true)
    const b = await editor('VS Code', 'oldTwo', true)
    assert.match(failure('open', root), /versions/)
    assert.equal(json('status').sessions.length, 2)
    const c = await editor(undefined, 'latest', false)
    assert.equal(c.client, 'LSP')
    for (const item of json('status').sessions) checkMemory(item)
    assert.equal(json('open', root).id, c.id)
    assert.equal(hover().session, c.id)
    for (const [session, text] of [[a, 'oldOne'], [b, 'oldTwo'], [c, 'latest']]) {
        const data = hover(...byId(session.id))
        assert.ok(data.result.contents.value.includes(text))
        assert.equal(data.unsaved, true)
        assert.equal(data.version, session.version)
        assert.match(failure('kill', ...byId(session.id)), /editor/)
    }
    assert.equal(json('diagnostic', file).count, 1)
    assert.equal(json('check', root).count, 0)
    const isolated = json('open', root, '--new-session')
    assert.equal(hover().session, isolated.id)
    assert.equal(json('diagnostic', file).count, 0)
    assert.deepEqual(json('kill').stopped, [isolated.id])
    assert.equal(json('status').sessions.length, 3)
    assert.equal(hover().session, c.id)
    const inactive = await editor('VS Code', 'alsoCurrent', false)
    assert.ok(inactive.id > c.id)
    assert.match(failure('hover', file, '2', '7'), /Multiple/)
    assert.equal(hover(...byId(c.id)).session, c.id)
    const incompatible = await editor('VS Code', 'futureProtocol', 'incompatible')
    assert.equal(incompatible.protocol, 99)
    assert.match(failure('hover', file, '2', '7', ...byId(incompatible.id)), /Incompatible/)
    assert.equal(hover(...byId(c.id)).session, c.id)
    console.log('Three LSP sessions, mixed versions, incompatible protocol, unsaved buffers and editor protection passed')
}

try {
    assert.equal(run([]), '')
    interactive()
    await cli()
    await moduleReports()
    completionPreview()
    await windows()
} finally {
    try { json('kill') } finally {
        await Promise.all(editors.map(close => close()))
        rmSync(cwd, { recursive: true, force: true, maxRetries: 5 })
    }
}
