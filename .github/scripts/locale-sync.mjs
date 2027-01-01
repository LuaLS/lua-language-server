import { createHash } from 'node:crypto'
import { sameStructure, translate } from './locale-translate.mjs'

export const languages = ['en-us', 'zh-cn', 'zh-tw', 'ja-jp', 'es-419', 'pt-br']
export const groups = ['script', 'meta', 'setting', 'client', 'cli']
export const files = groups.flatMap(group => languages.map(lang => path(lang, group)))

function path(lang, group) {
    return 'locale/' + lang + '/' + group + '.lua'
}

function hash(value) {
    return createHash('sha256').update(value).digest('hex').slice(0, 16)
}

const entry = /^\s*\[("(?:[^"\\]|\\["\\nrt])*")\]\s*=\s*("(?:[^"\\]|\\["\\nrt])*"),\s*(?:--\s*(.*))?$/u
const generated = /^AI:([a-z-]+|es-419):([a-f0-9]{16}):([a-f0-9]{16})$/

export function parse(content, file) {
    const lines = content.replaceAll('\r\n', '\n').trimEnd().split('\n')
    if (lines[0].trim() !== 'return {' || lines.at(-1).trim() !== '}') throw new Error('Invalid locale table in ' + file)
    const rows = new Map()
    for (let index = 1; index < lines.length - 1; index++) {
        const line = lines[index]
        if (!line.trim() || line.trimStart().startsWith('--')) continue
        const match = entry.exec(line)
        if (!match) throw new Error('Expected a string pair in ' + file + ' at line ' + (index + 1))
        const key = JSON.parse(match[1])
        const text = JSON.parse(match[2])
        if (!key || rows.has(key)) throw new Error('Invalid or duplicate key in ' + file + ' at line ' + (index + 1))
        const signature = match[3]?.match(generated)
        const auto = signature && languages.includes(signature[1]) && signature[3] === hash(text)
        rows.set(key, { index, text, todo: !text || /^TODO\b/.test(match[3]), source: auto ? signature[1] : null,
            original: auto ? signature[2] : null })
    }
    return { lines, rows }
}

export function catalog(input) {
    return new Map(files.map(file => [file, parse(input.get(file) ?? 'return {\n}', file)]))
}

function manual(row) {
    return row && !row.todo && !row.source
}

export function plan(current, base) {
    const tasks = []
    for (const group of groups) {
        const get = (lang, key, data = current) => data.get(path(lang, group)).rows.get(key)
        const keys = new Set(languages.flatMap(lang => [...current.get(path(lang, group)).rows.keys()]))
        for (const key of keys) {
            const authors = languages.filter(lang => manual(get(lang, key)))
            const changed = base && authors.filter(lang => get(lang, key).text !== get(lang, key, base)?.text)
            if (!authors.length || changed?.length === 0) continue
            for (const lang of languages) {
                const row = get(lang, key)
                if (manual(row)) continue
                const source = authors.includes(row?.source) ? row.source : changed?.[0] ?? authors[0]
                const text = get(source, key).text
                if (row?.source === source && row.original === hash(text)) continue
                tasks.push({ id: group + '/' + key, key, file: path(lang, group), lang, source, text })
            }
        }
    }
    return tasks
}

export async function fill(tasks, previous, send) {
    const results = []
    for (const lang of languages) {
        const pending = []
        for (const task of tasks) {
            if (task.lang !== lang) continue
            const old = previous?.get(task.file)?.rows.get(task.key)
            if (old?.source === task.source && old.original === hash(task.text) && sameStructure(task.text, old.text)) {
                results.push({ ...task, value: old.text })
            } else {
                pending.push(task)
            }
        }
        if (!pending.length) continue
        const values = await translate(pending, lang, send)
        for (const task of pending) {
            const value = values.get(task.id)
            if (value) results.push({ ...task, value })
        }
    }
    return results
}

export function validate(current) {
    for (const group of groups) {
        const english = current.get(path('en-us', group)).rows
        const slots = value => JSON.stringify((value.match(/\{[^{}\r\n]*\}/g) ?? []).sort())
        for (const lang of languages) {
            const file = path(lang, group)
            const rows = current.get(file).rows
            if (rows.size !== english.size) throw new Error('Mismatched locale keys in ' + file)
            for (const [key, expected] of english) {
                const row = rows.get(key)
                if (!row || row.todo || !row.text.trim() || slots(row.text) !== slots(expected.text)) {
                    throw new Error('Missing translation or invalid placeholders in ' + file)
                }
            }
        }
    }
    if (plan(current).length) throw new Error('Missing translations after generation')
}

export function render(current, translations) {
    const output = new Map()
    for (const { file, key, source, text, value } of translations) {
        const { lines, rows } = current.get(file)
        const row = rows.get(key)
        if (manual(row)) throw new Error('Refusing to overwrite a manual translation')
        if (!sameStructure(text, value)) throw new Error('Translation changed protected content in ' + file)
        const updated = output.get(file) ?? [...lines]
        const signature = ' -- AI:' + source + ':' + hash(text) + ':' + hash(value)
        const line = '    [' + JSON.stringify(key) + '] = ' + JSON.stringify(value) + ',' + signature
        if (row) updated[row.index] = line
        else updated.splice(-1, 0, line)
        output.set(file, updated)
    }
    return new Map([...output].map(([file, lines]) => [file, lines.join('\n') + '\n']))
}
