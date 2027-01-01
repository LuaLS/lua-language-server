import { setTimeout as delay } from 'node:timers/promises'

export const branch = 'automation/locale'
export const title = '【AI】chore(locale): 同步多语言译文'

export async function mergeTranslation(api, repo, number, base, head, created) {
    if (!Number.isSafeInteger(number) || number <= 0) throw new Error('Invalid translation PR number')
    const path = '/pulls/' + number
    for (let attempt = 0; attempt < 5; attempt++) {
        if (attempt) await delay(1000)
        const pr = await api(path)
        if (pr.state !== 'open' || pr.draft !== false
            || pr.base?.repo?.full_name !== repo || pr.base.ref !== 'main' || pr.base.sha !== base
            || pr.head?.repo?.full_name !== repo || pr.head.ref !== branch || pr.head.sha !== head
            || (!created && pr.user?.login !== 'github-actions[bot]')) {
            throw new Error('Translation PR identity or commit changed. Skipping merge.')
        }
        if (pr.mergeable === null) continue
        if (pr.mergeable !== true || pr.mergeable_state === 'blocked') break
        const result = await api(path + '/merge', 'PUT', {
            merge_method: 'squash',
            sha: head,
            commit_title: title + ' (#' + number + ')',
            commit_message: 'Generated from the validated LuaLS translation catalog.',
        })
        if (!result.merged || !result.sha) throw new Error('GitHub did not confirm the translation merge')
        return result.sha
    }
    throw new Error('Translation PR is not mergeable. Check conflicts or branch rules.')
}
