import assert from 'node:assert/strict'
import { mkdirSync, mkdtempSync, rmdirSync, unlinkSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { test } from 'node:test'

const user = { type: 'User' }
const url = 'https://github.com/example/project/pull/1#issuecomment-2'
const code = ['```lua', 'local x = 1', '```'].join('\r\n')

async function replay(t, body, translate) {
    mkdirSync('tmp', { recursive: true })
    const dir = mkdtempSync('tmp/translate-')
    const event = join(dir, 'event.json')
    writeFileSync(event, JSON.stringify({
        action: 'created', issue: { number: 1 }, sender: user,
        comment: { user, html_url: url, body },
    }))
    const previous = process.env
    process.env = { ...previous, GITHUB_EVENT_PATH: event, GITHUB_REPOSITORY: 'example/project',
        GITHUB_TOKEN: 'test', DEEPSEEK_CHAT_TOKEN: 'test' }
    t.after(() => {
        process.env = previous
        unlinkSync(event)
        rmdirSync(dir)
    })

    const posts = []
    const fetch = t.mock.method(globalThis, 'fetch', async (endpoint, request) => {
        const data = JSON.parse(request.body)
        if (endpoint === 'https://api.deepseek.com/chat/completions') {
            const content = JSON.stringify({ translation: translate(data.messages[1].content) })
            return Response.json({ choices: [{ finish_reason: 'stop', message: { content } }] })
        }
        assert.equal(endpoint, 'https://api.github.com/repos/example/project/issues/1/comments')
        posts.push(data.body)
        return Response.json({})
    })
    await import('./translate.mjs?event=' + encodeURIComponent(event))
    assert.equal(fetch.mock.callCount(), posts.length + 1)
    return posts
}

test('skip an English comment echoed with LF instead of CRLF', async t => {
    const source = 'Example\r\n\r\n' + code + '\r\n\r\nSee `x`.'
    assert.deepEqual(await replay(t, source, text => text.replaceAll('\r\n', '\n')), [])
})

test('skip an English comment echoed with CRLF instead of LF', async t => {
    assert.deepEqual(await replay(t, 'One\nTwo', text => text.replaceAll('\n', '\r\n')), [])
})

test('post translated prose with the original code block intact', async t => {
    const posts = await replay(t, '示例\r\n\r\n' + code, text =>
        text.replace('示例', 'Example').replaceAll('\r\n', '\n'))
    assert.deepEqual(posts, ['**Sumneko Lua translate bot** · [Original](' + url + ')\n\nExample\n\n' + code])
})
