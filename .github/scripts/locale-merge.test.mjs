import assert from 'node:assert/strict'
import test from 'node:test'
import { branch, mergeTranslation } from './locale-merge.mjs'

const repo = 'example/test'
const origin = { full_name: repo }
const valid = {
    state: 'open', draft: false, mergeable: true,
    user: { login: 'github-actions[bot]' },
    head: { repo: origin, ref: branch, sha: 'verified' },
    base: { repo: origin, ref: 'main', sha: 'original' },
}

test('only squash the verified commit of an eligible translation PR', async () => {
    const api = async (path, method, body) => {
        if (!method) {
            assert.equal(path, '/pulls/9')
            return valid
        }
        assert.equal(path, '/pulls/9/merge')
        assert.equal(method, 'PUT')
        assert.equal(body.sha, valid.head.sha)
        assert.equal(body.merge_method, 'squash')
        return { merged: true, sha: 'merged' }
    }
    assert.equal(await mergeTranslation(api, repo, 9, 'original', 'verified', false), 'merged')
})

test('reject unrelated PRs, changed revisions, drafts and branch protection failures', async () => {
    for (const change of [
        { user: { login: 'human' } },
        { head: { ...valid.head, sha: 'moved' } },
        { head: { ...valid.head, ref: 'contributor' } },
        { head: { ...valid.head, repo: { full_name: 'fork/test' } } },
        { base: { ...valid.base, sha: 'changed' } },
        { base: { ...valid.base, ref: 'master' } },
        { base: { ...valid.base, repo: null } },
        { state: 'closed' }, { draft: true }, { mergeable: false }, { mergeable_state: 'blocked' },
    ]) {
        const api = async (_path, method) => {
            assert.equal(method, undefined)
            return { ...valid, ...change }
        }
        await assert.rejects(mergeTranslation(api, repo, 9, 'original', 'verified', false), /Skipping merge|not mergeable/)
    }
})

test('a rejected or unconfirmed merge never reports success or retries with a different SHA', async () => {
    for (const status of [403, 405, 409, 200]) {
        let attempts = 0
        const api = async (_path, method) => {
            if (!method) return valid
            attempts++
            if (status !== 200) throw new Error('HTTP ' + status)
            return { merged: false }
        }
        await assert.rejects(mergeTranslation(api, repo, 9, 'original', 'verified', false), /HTTP|did not confirm/)
        assert.equal(attempts, 1)
    }
})
