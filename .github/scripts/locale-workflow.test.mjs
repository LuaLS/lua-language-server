import { test } from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, writeFileSync, readFileSync, rmSync } from 'node:fs'
import { resolve, join } from 'node:path'

test('preview, reuse and squash consecutive translation PRs in an isolated local repository', t => {
    const root = resolve('tmp')
    mkdirSync(root, { recursive: true })
    const dir = mkdtempSync(join(root, 'locale-workflow-'))
    t.after(() => {
        assert.equal(resolve(dir, '..'), root)
        rmSync(dir, { recursive: true, force: true, maxRetries: 3 })
    })
    const env = { ...process.env, GITHUB_REPOSITORY: 'example/test', GITHUB_REF: 'refs/heads/main',
        GITHUB_TOKEN: 'fixture', LOCALE_PR_TOKEN: '', DEEPSEEK_CHAT_TOKEN: 'fixture', GITHUB_EVENT_PATH: join(dir, 'event.json'),
        GITHUB_STEP_SUMMARY: join(dir, 'summary'), GITHUB_EVENT_NAME: 'push' }
    const opts = { cwd: dir, env, encoding: 'utf8', stdio: 'pipe' }
    const git = (...args) => execFileSync('git', args, opts).trim()
    const command = resolve('.github/scripts/locale-workflow.mjs')
    const run = () => execFileSync(process.execPath, ['--import', './fixture.mjs', command], opts)
    const file = 'locale/zh-cn/script.lua'
    const write = (path, text) => writeFileSync(join(dir, path), text)
    const add = text => {
        write(file, 'return {\n    ["test"] = "' + text + '",\n}\n')
        git('add', 'locale')
        git('commit', '-m', 'manual')
    }
    git('init', '-b', 'main')
    git('config', 'user.name', 'Test')
    git('config', 'user.email', 'test@example.test')
    git('init', '--bare', 'remote.git')
    git('remote', 'add', 'origin', './remote.git')
    for (const lang of ['en-us', 'zh-cn', 'zh-tw', 'ja-jp', 'es-419', 'pt-br']) mkdirSync(join(dir, 'locale', lang), { recursive: true })
    write('fixture.mjs', `
        import { appendFileSync } from 'node:fs'
        import { execFileSync } from 'node:child_process'
        import assert from 'node:assert/strict'
        const git = (...args) => execFileSync('git', [
            '--git-dir=remote.git', '-c', 'user.name=Test', '-c', 'user.email=test@example.test', ...args
        ], { encoding: 'utf8' }).trim()
        const pr = { number: 9, html_url: 'https://example.invalid/pr' }
        global.fetch = async (url, options) => {
            appendFileSync('requests', options.method + ' ' + url + '\\n')
            const body = JSON.parse(options.body || '{}')
            if (url.startsWith('https://api.github.com/')) {
                const expected = url.endsWith('/pulls') && !process.env.DENIED ? 'locale-only' : 'fixture'
                if (options.headers.Authorization !== 'Bearer ' + expected) throw new Error('Unexpected credential scope')
            }
            if (url.startsWith('https://api.deepseek.com/')) {
                return Response.json({ choices: [{ finish_reason: 'stop', message: { content: body.messages[1].content } }] })
            }
            if (url.endsWith('/pulls')) {
                if (process.env.DENIED) return new Response('', { status: 403 })
                return Response.json(pr)
            }
            if (url.endsWith('/pulls/9')) {
                const repo = { full_name: 'example/test' }
                return Response.json({ ...pr, state: 'open', draft: false, mergeable: true,
                    user: { login: 'github-actions[bot]' },
                    head: { repo, ref: 'automation/locale', sha: git('rev-parse', 'automation/locale') },
                    base: { repo, ref: 'main', sha: git('rev-parse', 'main') } })
            }
            if (url.endsWith('/pulls/9/merge')) {
                assert.equal(options.method, 'PUT')
                assert.equal(body.merge_method, 'squash')
                assert.equal(body.sha, git('rev-parse', 'automation/locale'))
                const parent = git('rev-parse', 'main')
                const tree = git('rev-parse', body.sha + '^{tree}')
                const sha = git('commit-tree', tree, '-p', parent, '-m', body.commit_title)
                git('update-ref', 'refs/heads/main', sha, parent)
                return Response.json({ merged: true, sha })
            }
            if (options.method === 'POST' && url.includes('/comments')) appendFileSync('comment', body.body)
            return Response.json(process.env.OPEN ? [pr] : [])
        }
    `)
    add('old')
    git('push', 'origin', 'main')
    add('new @someone <tag>')
    const head = git('rev-parse', 'HEAD')
    git('push', 'origin', 'HEAD:refs/pull/9/head')
    git('checkout', '--detach', 'HEAD~1')
    write('event.json', JSON.stringify({ number: 9, pull_request: { head: { sha: head }, base: { ref: 'main' } } }))
    env.GITHUB_EVENT_NAME = 'pull_request_target'
    run()
    const comment = readFileSync(join(dir, 'comment'), 'utf8')
    assert.match(comment, /Showing 5 of 5/)
    assert.doesNotMatch(comment, /@someone|<tag>/)
    git('fetch', '--unshallow', 'origin', 'refs/pull/9/head')
    git('checkout', 'main')
    git('push', 'origin', 'main')
    env.GITHUB_EVENT_NAME = 'push'
    env.DENIED = '1'
    write('unrelated.txt', 'unrelated')
    git('add', 'unrelated.txt')
    write('requests', '')
    assert.throws(run, /Unexpected files in translation commit/)
    assert.equal(git('ls-remote', 'origin', 'refs/heads/automation/locale'), '')
    assert.doesNotMatch(readFileSync(join(dir, 'requests'), 'utf8'), /api\.github\.com/)
    git('read-tree', 'HEAD')
    run()
    assert.match(readFileSync(join(dir, 'summary'), 'utf8'), /compare\/main\.\.\.automation\/locale/)
    const branch = 'refs/heads/automation/locale'
    const first = git('ls-remote', 'origin', branch)
    assert.ok(first)
    delete env.DENIED
    env.LOCALE_PR_TOKEN = 'locale-only'
    write('requests', '')
    run()
    assert.equal(git('ls-remote', 'origin', branch), first)
    assert.doesNotMatch(readFileSync(join(dir, 'requests'), 'utf8'), /deepseek/)
    assert.match(readFileSync(join(dir, 'summary'), 'utf8'), /example.invalid\/pr/)
    const verifySquash = () => {
        git('fetch', 'origin', 'main')
        assert.equal(git('rev-parse', 'origin/main^'), git('rev-parse', 'HEAD'))
        assert.equal(git('rev-list', '--count', 'HEAD..origin/main'), '1')
        assert.equal(git('rev-parse', 'origin/main^{tree}'), git('rev-parse', 'origin/automation/locale^{tree}'))
        assert.equal(git('write-tree'), git('rev-parse', 'origin/main^{tree}'))
        git('update-ref', 'refs/heads/main', git('rev-parse', 'origin/main'))
        write('requests', '')
        run()
        assert.doesNotMatch(readFileSync(join(dir, 'requests'), 'utf8'), /deepseek|PUT|POST/)
    }
    verifySquash()
    env.OPEN = '1'
    add('another')
    git('push', 'origin', 'main')
    run()
    assert.notEqual(git('ls-remote', 'origin', branch), first)
    assert.match(readFileSync(join(dir, 'summary'), 'utf8'), /Squash-merged translation PR #9/)
    assert.doesNotMatch(readFileSync(join(dir, 'requests'), 'utf8'), /POST .*\/pulls\s/)
    verifySquash()
    assert.equal(git('rev-parse', 'HEAD'), git('ls-remote', 'origin', 'refs/heads/main').split('\t')[0])
})
