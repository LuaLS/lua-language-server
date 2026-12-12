import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

const binary = resolve('bin', process.platform === 'win32' ? 'lua-language-server.exe' : 'lua-language-server')
for (const mode of ['exit', 'disconnect']) {
    const root = mkdtempSync(join(tmpdir(), 'lsp-'))
    const server = spawn(binary, ['--socket=17423', '--logpath=' + root], { stdio: 'inherit', timeout: 8000 })
    const done = once(server, 'close')
    const client = spawn(binary, ['test/lsp/socket-client.lua', join(root, 'unix', '17423').replaceAll('\\', '/'), mode],
        { stdio: 'inherit', timeout: 7000 })
    try {
        assert.equal((await once(client, 'close'))[0], 0)
        assert.equal((await done)[0], 0)
        console.log('socket', mode, 'passed')
    } finally {
        if (server.exitCode === null) server.kill()
        await done
        rmSync(root, { recursive: true, force: true })
    }
}
