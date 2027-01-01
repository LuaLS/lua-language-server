import { execFileSync } from 'node:child_process'
import { mkdirSync, appendFileSync, readFileSync, writeFileSync } from 'node:fs'
import { branch, mergeTranslation, title } from './locale-merge.mjs'
import { catalog, files, fill, parse, plan, render, validate } from './locale-sync.mjs'

const marker = '<!-- luals-locale-preview -->'
const repo = process.env.GITHUB_REPOSITORY
const token = process.env.GITHUB_TOKEN
const event = JSON.parse(readFileSync(process.env.GITHUB_EVENT_PATH))

function git(...args) {
    return execFileSync('git', args, { encoding: 'utf8', maxBuffer: 4 * 1024 * 1024 }).trimEnd()
}

async function api(path, method = 'GET', body, credential = token) {
    const response = await fetch('https://api.github.com/repos/' + repo + path, {
        method, headers: { Authorization: 'Bearer ' + credential, 'Content-Type': 'application/json' },
        body: body && JSON.stringify(body),
    })
    if (!response.ok) {
        const error = new Error('GitHub ' + method + ' ' + path + ' HTTP ' + response.status)
        error.status = response.status
        throw error
    }
    return response.json()
}

function read(ref) {
    const listing = git('ls-tree', '-r', '-l', ref, '--', ...files)
    const input = new Map()
    for (const line of listing.split('\n')) {
        if (!line) continue
        const match = /^100644 blob ([a-f0-9]{40})\s+(\d+)\t(.+)$/.exec(line)
        if (!match || !files.includes(match[3]) || Number(match[2]) > 1024 * 1024) throw new Error('Invalid locale blob')
        input.set(match[3], git('cat-file', 'blob', match[1]))
    }
    return catalog(input)
}

function summary(text) {
    appendFileSync(process.env.GITHUB_STEP_SUMMARY, text + '\n')
}

function escapePreview(value) {
    return value.slice(0, 240).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;')
        .replaceAll('@', '&#64;').replaceAll('\n', ' ')
}

async function preview() {
    const number = event.number
    if (!Number.isSafeInteger(number) || event.pull_request.base.ref !== 'main') throw new Error('Invalid pull request')
    git('fetch', '--no-tags', '--depth=1', 'origin', 'refs/pull/' + number + '/head')
    if (git('rev-parse', 'FETCH_HEAD') !== event.pull_request.head.sha) return
    const tasks = plan(read('FETCH_HEAD'), read('HEAD'))
    const sample = tasks.filter(item => item.text.length <= 2000).slice(0, 30)
    const results = await fill(sample)
    const rows = results.map(item => item.lang + '  ' + escapePreview(item.id) + '  →  ' + escapePreview(item.value))
    const body = [
        marker, '### LuaLS translation preview', '',
        'AI draft for ' + event.pull_request.head.sha.slice(0, 10) + '. Showing ' + results.length + ' of ' + tasks.length + ' pending translations.',
        'Existing human translations are kept. After merge, validated translations are squash-merged in a separate PR.',
        rows.length ? '<pre>' + rows.join('\n') + '</pre>' : '',
    ].join('\n')
    summary(body)
    const comments = await api('/issues/' + number + '/comments?per_page=100')
    const old = comments.find(c => c.user.login === 'github-actions[bot]' && c.body.startsWith(marker))
    if (old) await api('/issues/comments/' + old.id, 'PATCH', { body })
    else if (tasks.length) await api('/issues/' + number + '/comments', 'POST', { body })
    if (results.length !== sample.length) throw new Error('Some preview entries failed validation')
}

async function sync() {
    const base = git('rev-parse', 'HEAD')
    const main = 'refs/heads/main'
    if (process.env.GITHUB_REF !== main || !git('ls-remote', 'origin', main).startsWith(base)) return
    const current = read('HEAD')
    const tasks = plan(current)
    if (!tasks.length) return summary('All locales are up to date.')
    if (tasks.length > 5000 || tasks.some(t => t.text.length > 24000)) throw new Error('Translation budget exceeded')
    const ref = 'refs/heads/' + branch
    const last = git('ls-remote', 'origin', ref).split('\t')[0]
    let previous
    if (last) {
        git('fetch', '--no-tags', 'origin', ref)
        if (git('rev-parse', 'FETCH_HEAD') !== last ||
            git('show', '-s', '--format=%ae', last) !== '41898282+github-actions[bot]@users.noreply.github.com' ||
            git('diff', '--name-only', base + '...' + last).split('\n').some(file => file && !files.includes(file))) {
            throw new Error('The translation branch has other changes. Please review it first.')
        }
        previous = read(last)
    }
    const translations = await fill(tasks, previous)
    if (translations.length !== tasks.length) throw new Error('Translation validation failed. No branch was updated.')
    const changed = render(current, translations)
    for (const [file, text] of changed) {
        mkdirSync(file.slice(0, file.lastIndexOf('/')), { recursive: true })
        writeFileSync(file, text)
    }
    const updated = new Map(current)
    for (const [file, text] of changed) updated.set(file, parse(text, file))
    validate(updated)
    git('add', '--', ...changed.keys())
    const tree = git('write-tree')
    if (!git('ls-remote', 'origin', main).startsWith(base)) return
    const paths = git('diff', '--name-only', '--no-renames', base, tree).split('\n')
    if (paths.length !== changed.size || paths.some(path => !changed.has(path))) {
        throw new Error('Unexpected files in translation commit')
    }
    let head = last
    if (!last || git('rev-parse', last + '^{tree}') !== tree || git('merge-base', base, last) !== base) {
        const parents = ['-p', base]
        if (last && last !== base) parents.push('-p', last)
        head = git('-c', 'user.name=github-actions[bot]', '-c',
            'user.email=41898282+github-actions[bot]@users.noreply.github.com',
            'commit-tree', tree, ...parents, '-m', title)
        git('push', 'origin', head + ':' + ref)
    }
    const link = 'https://github.com/' + repo + '/compare/main...' + branch + '?expand=1'
    summary('Validated ' + translations.length + ' translations.')
    const prs = await api('/pulls?state=open&base=main&head=' + encodeURIComponent(repo.split('/')[0] + ':' + branch))
    if (prs.length > 1) throw new Error('Ambiguous translation PR')
    let pr = prs[0]
    if (!pr) {
        try {
            pr = await api('/pulls', 'POST', {
                base: 'main', head: branch, title,
                body: 'Generated with DeepSeek. This translation-only PR is squash-merged automatically after validation.',
            }, process.env.LOCALE_PR_TOKEN || token)
        } catch (err) {
            if (err.status !== 403) throw err
            summary('[Open the translation PR](' + link + ')')
            console.warn('::warning::PR creation was denied. The branch is ready. See the job summary.')
            return
        }
    }
    summary('[Translation PR](' + pr.html_url + ')')
    const sha = await mergeTranslation(api, repo, pr.number, base, head, prs.length === 0)
    summary('Squash-merged translation PR #' + pr.number + ' as ' + sha + '.')
}

if (process.env.GITHUB_EVENT_NAME === 'pull_request_target') await preview()
else await sync()
