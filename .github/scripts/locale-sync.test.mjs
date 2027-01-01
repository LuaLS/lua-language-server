import assert from 'node:assert/strict'
import test from 'node:test'
import { catalog, fill, parse, plan, render, validate } from './locale-sync.mjs'
import { protect, translate } from './locale-translate.mjs'

const file = 'locale/zh-cn/script.lua'
const content = (message, suffix = '') => 'return {\n    ["hello"] = "' + message + '",' + suffix + '\n}\n'
const identity = async (batch, target) => Object.fromEntries(Object.entries(batch).map(([i, text]) => [i, target + ' ' + text]))

test('PR data is never evaluated, duplicated or allowed to hide code', () => {
    assert.throws(() => parse('return {\n    ["ok"] = dofile("x"),\n}', file))
    assert.throws(() => parse('return {\n    ["ok"] = "x", os.exit()\n}', file))
    assert.throws(() => parse(content('ok').replace('}', '    ["hello"] = "again",\n}'), file))
    assert.throws(() => parse('return {\n    ["ok"] = "\\u0000",\n}', file))
})

test('protect examples, links, command names and repeated placeholders', async () => {
    const source = " Use `a.b` {} {} {count} luals addon --help https://lua.org\n```lua\nprint(1)\n```\n"
    const value = protect(source)
    assert.equal(value.restore(value.masked), source)
    const link = '[docs](https://lua.org/manual)'
    assert.equal(protect(link).restore(protect(link).masked), link)
    assert.equal(value.restore(value.masked.replace('⟦1⟧', '⟦0⟧')), undefined)
    assert.equal(value.restore(value.masked + ' https://fake.invalid'), undefined)
    assert.equal(value.restore(value.masked + '\nline'), undefined)
    let attempts = 0
    const result = await translate([{ id: 'test', text: source }], 'ja-jp', async batch => {
        attempts++
        return attempts === 1 ? { 0: 'No tokens' } : batch
    })
    assert.equal(attempts, 2)
    assert.equal(result.get('test'), source)
})

test('any source language can supply a new key, retries reuse drafts and protect human corrections', async () => {
    const en = 'locale/en-us/script.lua'
    const initial = new Map([[file, content('你好')], [en, content('Old', ' -- TODO: need translate!')]])
    const current = catalog(initial)
    const tasks = plan(current, catalog(new Map()))
    assert.equal(tasks.length, 5)
    const translations = await fill(tasks, undefined, identity)
    const merged = new Map([...initial, ...render(current, translations)])
    const done = catalog(merged)
    assert.deepEqual(plan(done), [])
    assert.deepEqual(await fill(tasks, done, () => assert.fail('cache miss')), translations)
    merged.set(en, merged.get(en).replace('en-us 你好', 'Hello'))
    merged.set(file, content('早上好'))
    const updated = catalog(merged)
    const stale = plan(updated, done)
    assert.equal(stale.length, 4)
    assert.ok(stale.every(t => t.text === '早上好' && t.lang !== 'en-us'))
    assert.throws(() => render(updated, translations), /manual translation/)
    assert.equal(plan(updated, updated).length, 0)
})

test('untrusted translation values remain escaped literals', async () => {
    const current = catalog(new Map([[file, content('你好')]]))
    const tasks = plan(current)
    const items = await fill(tasks, undefined, async () => ({ 0: 'quote", error(), "x' }))
    const result = render(current, items)
    for (const [name, text] of result) assert.equal(parse(text, name).rows.get('hello').text, 'quote", error(), "x')
})

test('refuse to publish translations that add code or change protected spans', async () => {
    const current = catalog(new Map([[file, content('你好')]]))
    const tasks = plan(current)
    for (const value of ['quote", os.exit(), "x', 'hello {}', 'hello https://bad.invalid/', 'new\nline']) {
        assert.throws(() => render(current, [{ ...tasks[0], value }]), /protected content/)
    }
})

test('missing keys or incompatible manual placeholders block automatic merges', async () => {
    const initial = new Map([[file, content('你好 {}')]])
    const current = catalog(initial)
    assert.throws(() => validate(current), /Mismatched locale keys/)
    const complete = new Map([...initial, ...render(current, await fill(plan(current), undefined, identity))])
    assert.doesNotThrow(() => validate(catalog(complete)))
    complete.set('locale/ja-jp/script.lua', content('こんにちは'))
    assert.throws(() => validate(catalog(complete)), /invalid placeholders/)
})
