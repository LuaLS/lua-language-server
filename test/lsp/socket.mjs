import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { createServer } from 'node:net'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

const binary = resolve('bin', process.platform === 'win32' ? 'luals.exe' : 'luals')

function frame(message) {
    const body = Buffer.from(JSON.stringify({ jsonrpc: '2.0', ...message }))
    return Buffer.concat([Buffer.from('Content-Length: ' + body.length + '\r\n\r\n'), body])
}

async function* messages(peer) {
    let buffer = Buffer.alloc(0)
    for await (const bytes of peer) {
        buffer = Buffer.concat([buffer, bytes])
        while (true) {
            const index = buffer.indexOf('\r\n\r\n')
            if (index < 0) break
            const length = Number(buffer.toString('ascii', 0, index).match(/Content-Length: (\d+)/i)[1])
            const end = index + 4 + length
            if (buffer.length < end) break
            yield JSON.parse(buffer.toString('utf8', index + 4, end))
            buffer = buffer.subarray(end)
        }
    }
}

async function testTcp(mode) {
    const root = mkdtempSync(join(tmpdir(), 'lsp-'))
    const listener = createServer()
    listener.listen(0, '127.0.0.1')
    await once(listener, 'listening')
    const port = listener.address().port
    const accept = once(listener, 'connection')
    if (mode === 'refused') await new Promise(resolve => listener.close(resolve))
    const args = mode === 'disconnect' ? ['--socket', String(port)] : ['--socket=' + port]
    const child = spawn(binary, [...args, '--log-path=' + root], {
        env: { ...process.env, LUALS_SESSION_DIR: join(root, 'sessions') },
        stdio: ['ignore', 'pipe', 'pipe'], timeout: 12000, windowsHide: true,
    })
    let stderr = ''
    let stdout = ''
    child.stderr.on('data', b => { stderr += b })
    child.stdout.on('data', b => { stdout += b })
    const done = once(child, 'close')
    let peer
    try {
        if (mode === 'refused') {
            assert.equal((await done)[0], 1, stderr)
            assert.match(stderr, new RegExp('127\\.0\\.0\\.1:' + port))
        } else {
            const result = await Promise.race([accept, done.then(() => null)])
            assert.ok(result, 'No TCP connection: ' + stderr)
            peer = result[0]
            assert.equal(peer.remoteAddress, '127.0.0.1')
            listener.close()
            const incoming = messages(peer)
            const next = async () => {
                const item = await incoming.next()
                assert.ok(!item.done, 'Unexpected EOF: ' + stderr)
                return item.value
            }
            const reply = async id => {
                for (;;) {
                    const message = await next()
                    if (message.method) continue
                    assert.ok(message.id === id, 'Unexpected response ID')
                    return message
                }
            }
            const init = frame({ id: 1, method: 'initialize', params: {
                capabilities: {}, initializationOptions: { padding: '测'.repeat(25000) },
            } })
            peer.write(init.subarray(0, 8))
            peer.write(init.subarray(8))
            assert.equal((await next()).method, '$/hello')
            assert.ok((await reply(1)).result.serverInfo)
            if (mode === 'disconnect') {
                peer.end('Content-Length: 512\r\n\r\n{')
            } else {
                const id = '回'.repeat(33000)
                peer.write(Buffer.concat([
                    frame({ method: 'initialized', params: {} }),
                    frame({ method: 'test/unknown', id }),
                    frame({ method: 'shutdown', id: 2 }),
                ]))
                assert.equal((await reply(id)).error.code, -32601)
                assert.ok('result' in await reply(2))
                peer.end(frame({ method: 'exit' }))
            }
            assert.equal((await done)[0], 0, stderr)
            assert.equal(stderr, '')
        }
        assert.equal(stdout, '')
        assert.doesNotMatch(stderr, /stack traceback/)
        assert.ok(!existsSync(join(root, 'unix', String(port))))
        console.log('TCP socket', mode, 'passed')
    } finally {
        peer?.destroy()
        if (listener.listening) listener.close()
        if (child.exitCode === null) child.kill()
        await done
        rmSync(root, { recursive: true, force: true })
    }
}

for (const mode of ['exit', 'disconnect', 'refused']) await testTcp(mode)

async function testOccupiedPath() {
    const root = mkdtempSync(join(tmpdir(), 'lsp-'))
    const path = join(root, 'unix', '70000')
    try {
        mkdirSync(join(root, 'unix'))
        writeFileSync(path, 'occupied')
        const child = spawn(binary, ['--listen-local', '70000', '--log-path=' + root],
            { stdio: ['ignore', 'ignore', 'pipe'], timeout: 8000, windowsHide: true })
        let error = ''
        child.stderr.on('data', b => { error += b })
        assert.equal((await once(child, 'close'))[0], 1)
        assert.match(error, /Cannot bind local socket/)
        assert.equal(readFileSync(path, 'utf8'), 'occupied')
        console.log('occupied local path protected')
    } finally {
        rmSync(root, { recursive: true, force: true })
    }
}
await testOccupiedPath()

for (const mode of ['exit', 'disconnect']) {
    const root = mkdtempSync(join(tmpdir(), 'lsp-'))
    const server = spawn(binary, ['--listen-local=17423', '--logpath=' + root], {
        env: { ...process.env, LUALS_SESSION_DIR: join(root, 'sessions') },
        stdio: 'inherit', timeout: 8000, windowsHide: true,
    })
    const done = once(server, 'close')
    const client = spawn(binary, ['test/lsp/socket-client.lua', join(root, 'unix', '17423').replaceAll('\\', '/'), mode],
        { stdio: 'inherit', timeout: 7000 })
    try {
        assert.equal((await once(client, 'close'))[0], 0)
        assert.equal((await done)[0], 0)
        assert.ok(!existsSync(join(root, 'unix', '17423')))
        console.log('local socket', mode, 'passed')
    } finally {
        if (server.exitCode === null) server.kill()
        await done
        rmSync(root, { recursive: true, force: true })
    }
}
