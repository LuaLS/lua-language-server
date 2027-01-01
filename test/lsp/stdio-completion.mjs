// Run from the server checkout with node test/lsp/stdio-completion.mjs.
import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'

const temp = mkdtempSync(join(tmpdir(), 'luals-stdio-'))
const root = join(temp, 'workspace')
mkdirSync(root)
const disk = '---Variable docs.\nlocal selection = 42\nMissingWhenOpened()\nreturn selection\n'
writeFileSync(join(root, 'disk.lua'), disk)
const folder = pathToFileURL(root).href.replace(/^file:\/\/\/([A-Za-z]):/, (_, drive) => 'file:///' + drive.toLowerCase() + '%3A')
const uri = folder + '/disk.lua'
const textDocument = { uri }
const binary = process.platform === 'win32' ? 'luals.exe' : 'luals'
const args = ['--mem-limit=2', '--logpath=' + temp]
const trace = process.argv.includes('--tracy')
if (trace) args.push('--tracy')
const child = spawn(resolve('bin', binary), args, { stdio: ['pipe', 'pipe', 'inherit'] })
const closed = once(child, 'close')
let nextId = 0
let buffer = Buffer.alloc(0)
let postfix = '%'
let acceptSuggestionOnEnter
let waiting
const pending = new Map()
const utf8 = new TextDecoder('utf-8', { fatal: true })
const events = []
function frame(message) {
    const body = JSON.stringify({ jsonrpc: '2.0', ...message })
    return 'Content-Length: ' + Buffer.byteLength(body) + '\r\n\r\n' + body
}
function send(message) {
    child.stdin.write(frame(message))
}
function request(method, params) {
    return new Promise((resolve, reject) => {
        const id = ++nextId
        pending.set(id, { resolve, reject })
        send({ id, method, params })
    })
}
function notify(method, params) {
    send({ method, params })
}
function receive(message) {
    const { id, method, params, result, error } = message
    if (!method) {
        const call = pending.get(id)
        pending.delete(id)
        if (error) call.reject(new Error(JSON.stringify(error)))
        else call.resolve(result)
        return
    }
    if (id != null) {
        const config = { diagnostics: { neededFileStatus: { 'undefined-global': 'Opened' } }, completion: { postfix, requireSeparator: '/' } }
        const settings = { Lua: config, 'files.associations': {}, 'editor.acceptSuggestionOnEnter': acceptSuggestionOnEnter }
        let result = null
        if (method === 'workspace/configuration') {
            result = acceptSuggestionOnEnter === undefined ? [config] : params.items.map(item => settings[item.section])
        }
        send({ id, result })
    }
    if (method === 'textDocument/publishDiagnostics' || method.startsWith('client/')) {
        events.push({ method, params })
        waiting?.()
    }
}
function waitFor(method, matches) {
    return new Promise(resolve => {
        waiting = () => {
            const index = events.findIndex(event => event.method === method && matches(event.params))
            if (index < 0) return
            waiting = undefined
            resolve(events.splice(index, 1)[0].params)
        }
        waiting()
    })
}
function diagnostics(opened) {
    return waitFor('textDocument/publishDiagnostics', p => p.uri === uri &&
        p.diagnostics.some(d => d.code === 'undefined-global') === opened)
}
function open(version, text) {
    notify('textDocument/didOpen', { textDocument: { uri, version, languageId: 'lua', text } })
}
function changeFrame(version, start, end, text) {
    const range = { start: { line: 1, character: start }, end: { line: 1, character: end } }
    return frame({
        method: 'textDocument/didChange',
        params: { textDocument: { uri, version }, contentChanges: [{ range, text }] },
    })
}
async function hover(expected) {
    const result = await request('textDocument/hover', { textDocument, position: { line: 3, character: 9 } })
    assert.ok(result?.contents.value.includes(expected), JSON.stringify(result))
}
async function run() {
    const result = await request('initialize', {
        processId: process.pid, rootUri: folder, workspaceFolders: [{ name: 'fixture', uri: folder }],
        capabilities: {
            workspace: { configuration: true },
            textDocument: { publishDiagnostics: {}, completion: {
                dynamicRegistration: true, completionItem: {
                    snippetSupport: true, documentationFormat: ['markdown'], labelDetailsSupport: true,
                    resolveSupport: { properties: ['detail', 'documentation'] },
                },
            } },
        },
    })
    const version = readFileSync('VERSION', 'utf8').trimEnd()
    assert.equal(result.serverInfo.version, version)
    assert.equal(result.capabilities.completionProvider, undefined)
    assert.equal(result.capabilities.textDocumentSync.save, true)
    notify('initialized', {})
    const registration = await waitFor('client/registerCapability', p => p.registrations[0].method === 'textDocument/completion')
    const options = registration.registrations[0].registerOptions
    assert.equal(options.resolveProvider, true)
    for (const trigger of ['%', '/', '@', '-', '+', '{']) assert.ok(options.triggerCharacters.includes(trigger))
    await diagnostics(false)
    open(20, disk)
    await diagnostics(true)
    const items = await request('textDocument/completion', {
        textDocument, position: { line: 3, character: 10 }, context: { triggerKind: 1 },
    })
    const item = items.find(x => x.label === 'selection')
    assert.ok(item.data && !item.detail && !item.documentation)
    assert.equal(item.labelDetails.description, '42')
    const details = await request('completionItem/resolve', item)
    assert.equal(details.detail, '42')
    assert.deepEqual(details.documentation, { kind: 'markdown', value: '```lua\nlocal selection: 42\n```\nVariable docs.' })
    assert.deepEqual(await request('completionItem/resolve', item), details)
    // Split a UTF-8 character across writes and deliver the next edit in the same chunk.
    const first = Buffer.from('Content-Type: application/vscode-jsonrpc; charset=utf-8\r\n' + changeFrame(21, 18, 20, '5 -- 注释'))
    const split = first.indexOf('注') + 1
    child.stdin.write(first.subarray(0, split))
    await new Promise(resolve => setImmediate(resolve))
    child.stdin.write(Buffer.concat([first.subarray(split), Buffer.from(changeFrame(22, 19, 19, '5'))]))
    await hover('55')
    assert.deepEqual(await request('completionItem/resolve', item), item)
    events.length = 0
    notify('textDocument/didClose', { textDocument })
    await diagnostics(false)
    await hover('42')
    open(1, disk.replace('42', '60'))
    await hover('60')
    child.stdin.write(changeFrame(2, 18, 20, '63'))
    await hover('63')

    // Keep documentation available while the client filters a single word.
    function editWord(version, first, last, text) {
        const range = { start: { line: 3, character: first }, end: { line: 3, character: last } }
        notify('textDocument/didChange', { textDocument: { uri, version }, contentChanges: [{ range, text }] })
    }
    async function selectionAt(character) {
        const list = await request('textDocument/completion', {
            textDocument, position: { line: 3, character }, context: { triggerKind: 1 },
        })
        const found = list.find(x => x.label === 'selection')
        assert.ok(found?.data)
        return found
    }
    editWord(3, 10, 16, '')
    await hover('sel')
    editWord(4, 10, 10, 'e')
    const growing = await selectionAt(11)
    editWord(5, 11, 11, 'c')
    const resolved = await request('completionItem/resolve', growing)
    assert.equal(resolved.detail, '63')
    assert.equal(resolved.documentation.value, '```lua\nlocal selection: 63\n```\nVariable docs.')
    notify('textDocument/didSave', { textDocument })
    await hover('selec')
    assert.deepEqual(await request('completionItem/resolve', growing), resolved)
    editWord(6, 12, 12, 't')
    const idle = await selectionAt(13)
    editWord(7, 13, 13, 'ion')
    await new Promise(resolve => setTimeout(resolve, 650))
    const afterIdle = await request('completionItem/resolve', idle)
    assert.equal(afterIdle.detail, resolved.detail)
    assert.deepEqual(afterIdle.documentation, resolved.documentation)
    assert.deepEqual(afterIdle.textEdit, idle.textEdit)
    await hover('63')
    // Same-line whitespace moves declaration, reference and diagnostic ranges independently.
    function indent(version, line) {
        const start = { line, character: 0 }
        notify('textDocument/didChange', {
            textDocument: { uri, version }, contentChanges: [{ range: { start, end: start }, text: '  ' }],
        })
    }
    indent(8, 1)
    indent(9, 2)
    indent(10, 3)
    const shifted = { textDocument, position: { line: 3, character: 11 } }
    const moved = await request('textDocument/hover', shifted)
    assert.ok(moved.contents.value.includes('63'))
    assert.deepEqual(moved.range.start, { line: 3, character: 9 })
    const definitions = await request('textDocument/definition', shifted)
    assert.deepEqual(definitions[0].range.start, { line: 1, character: 8 })
    await waitFor('textDocument/publishDiagnostics', p => p.uri === uri &&
        p.diagnostics.some(d => d.code === 'undefined-global' && d.range.start.character === 2))
    notify('textDocument/didClose', { textDocument })
    // A client filters the first list locally even after the word's snapshot is published.
    open(1, '---Module docs.\n---@class ModuleRoot\n---@field id integer\ny3 = {}\nreturn ')
    const atName = character => ({ textDocument, position: { line: 4, character } })
    const typeLetter = (version, character, text) => {
        const start = atName(character).position
        notify('textDocument/didChange', {
            textDocument: { uri, version }, contentChanges: [{ range: { start, end: start }, text }],
        })
    }
    await request('textDocument/hover', atName(7))
    typeLetter(2, 7, 'y')
    const globals = await request('textDocument/completion', { ...atName(8), context: { triggerKind: 1 } })
    const moduleItem = globals.find(x => x.label === 'y3')
    assert.equal(moduleItem.labelDetails.description, 'ModuleRoot')
    typeLetter(3, 8, '3')
    const moduleHover = await request('textDocument/hover', atName(8))
    const moduleDetails = await request('completionItem/resolve', moduleItem)
    assert.equal(moduleDetails.detail, 'ModuleRoot')
    assert.match(moduleDetails.documentation.value, /Module docs\./)
    assert.match(moduleDetails.documentation.value, /id: integer/)
    assert.deepEqual(moduleDetails.documentation, moduleHover.contents)
    notify('textDocument/didClose', { textDocument })
    assert.deepEqual(await request('completionItem/resolve', moduleItem), moduleItem)
    // Resolve another item from the same list after the idle snapshot, then move back.
    open(1, 'local api = { alpha = 10, beta = 20 }\nreturn api')
    const atMember = character => ({ line: 1, character })
    await request('textDocument/hover', { textDocument, position: atMember(8) })
    notify('textDocument/didChange', {
        textDocument: { uri, version: 2 },
        contentChanges: [{ range: { start: atMember(10), end: atMember(10) }, text: '.' }],
    })
    const choices = await request('textDocument/completion', {
        textDocument, position: atMember(11), context: { triggerKind: 2, triggerCharacter: '.' },
    })
    const pick = name => request('completionItem/resolve', choices.items.find(x => x.label === name))
    const alpha = await pick('alpha')
    assert.match(alpha.documentation.value, /alpha: 10/)
    await new Promise(resolve => setTimeout(resolve, 500))
    assert.match((await pick('beta')).documentation.value, /beta: 20/)
    assert.deepEqual(await pick('alpha'), alpha)
    notify('textDocument/didClose', { textDocument })
    // Reuse the original call while the callback prefix grows and shrinks.
    const setup = [
        '---@generic T', '---@param list T[]', '---@param comp fun(a: T, b: T): boolean',
        'local function sort(list, comp) end', '---@type integer[]', 'local ids',
    ]
    for (const [call, close] of [['sort(ids, ', ')'], ['sort(ids,\n    ', '']]) {
        open(1, [...setup, call + close].join('\n'))
        const line = setup.length + call.split('\n').length - 1
        const at = length => ({ line, character: call.split('\n').at(-1).length + length })
        async function comparator(prefix) {
            const list = await request('textDocument/completion', {
                textDocument, position: at(prefix.length), context: { triggerKind: 1 },
            })
            const matches = list.filter(x => x.label === 'fun(a: integer, b: integer):boolean')
            assert.equal(matches.length, 1, 'callback prefix ' + prefix)
            assert.deepEqual(matches[0].textEdit, {
                range: { start: at(0), end: at(prefix.length) },
                newText: 'function (${1:a}, ${2:b})\n\t$0\nend',
            })
        }
        await comparator('')
        let prefix = ''
        let version = 1
        for (const next of ['f', 'fu', 'fun', 'fu', 'fun']) {
            const start = Math.min(prefix.length, next.length)
            notify('textDocument/didChange', {
                textDocument: { uri, version: ++version },
                contentChanges: [{ range: { start: at(start), end: at(prefix.length) }, text: next.slice(start) }],
            })
            prefix = next
            await comparator(prefix)
        }
        notify('textDocument/didClose', { textDocument })
    }
    const raw = '中\\xC27文\\\\194'
    const escaped = '中\\1947文\\\\194'
    open(1, [
        'local value = "' + raw + '"',
        '---@enum(key) Key',
        'local keys = { ["' + raw + '"] = 1 }',
        '---@param key Key',
        'local function f(key) end',
        'f()',
        "f('')",
        '---@class ByteKeys',
        'local obj = { ["\\xC2"] = true, ["中文"] = 1 }',
        'obj.',
    ].join('\n'))
    const query = (method, line, character) => request('textDocument/' + method, { textDocument, position: { line, character } })
    const value = await query('hover', 0, 7)
    assert.ok(value.contents.value.includes("'" + escaped + "'"), value.contents.value)
    const enumName = await query('hover', 1, 15)
    assert.ok(enumName.contents.value.includes('(enum) Key'), enumName.contents.value)
    assert.deepEqual(enumName.range, { start: { line: 1, character: 14 }, end: { line: 1, character: 17 } })
    const key = (await query('completion', 5, 2)).find(item => item.kind === 20)
    assert.equal(key.label, '"' + escaped + '"')
    assert.equal(key.textEdit.newText, key.label)
    const quoted = (await query('completion', 6, 3)).find(item => item.kind === 20)
    assert.equal(quoted.label, "'" + escaped + "'")
    assert.equal(quoted.textEdit.newText, escaped)
    const object = await query('hover', 8, 7)
    assert.ok(object.contents.value.includes('\\194'), object.contents.value)
    assert.ok(object.contents.value.includes('中文'), object.contents.value)
    const fields = await query('completion', 9, 4)
    assert.ok(fields.some(item => item.label.includes('中文')))
    const field = fields.find(item => item.label === "'\\194'")
    assert.equal(field.textEdit.newText, "['\\194']")
    assert.equal(field.filterText, '\\194')
    notify('textDocument/didClose', { textDocument })
    const tuple = '---@param pair [table<any>, string]'
    open(1, ['', tuple, 'local function f(pair) end', 'f()'].join('\n'))
    const signature = async () => (await query('signatureHelp', 3, 2)).signatures[0].label
    const recovered = 'function f(pair: any)'
    assert.equal(await signature(), recovered)
    const keyOffset = tuple.indexOf('any')
    child.stdin.write(changeFrame(2, keyOffset, keyOffset, 'integer, '))
    assert.equal(await signature(), 'function f(pair: [{ [integer]: any }, string])')
    child.stdin.write(changeFrame(3, keyOffset, keyOffset + 'integer, '.length, ''))
    assert.equal(await signature(), recovered)
    notify('textDocument/didClose', { textDocument })
    const constrained = '---@param pair [IntOnly<string>, string]'
    open(1, ['---@alias IntOnly<T: integer> T', constrained, 'local function f(pair) end', 'f()'].join('\n'))
    const unresolved = 'function f(pair: [IntOnly<string>, string]) -- unresolved'
    assert.equal(await signature(), unresolved)
    const typeOffset = constrained.indexOf('string')
    child.stdin.write(changeFrame(2, typeOffset, typeOffset + 'string'.length, 'integer'))
    assert.equal(await signature(), 'function f(pair: [IntOnly<integer>, string])')
    child.stdin.write(changeFrame(3, typeOffset, typeOffset + 'integer'.length, 'string'))
    assert.equal(await signature(), unresolved)
    notify('textDocument/didClose', { textDocument })
    open(100, "return string.match('abc', '(%a+)()')")
    const [definition] = await request('textDocument/definition', { textDocument, position: { line: 0, character: 16 } })
    const builtin = { uri: definition.targetUri ?? definition.uri }
    const position = (definition.targetSelectionRange ?? definition.range).start
    assert.match(builtin.uri, /\/string\.lua$/)
    const builtinText = readFileSync(new URL(builtin.uri), 'utf8')
    notify('textDocument/didOpen', { textDocument: { ...builtin, languageId: 'lua', version: 1, text: builtinText } })
    const builtinHover = await request('textDocument/hover', { textDocument: builtin, position })
    assert.match(builtinHover.contents.value, /function string\.match[<(]/)
    assert.deepEqual(builtinHover.range.start, position)
    notify('textDocument/didClose', { textDocument: builtin })
    const tools = { uri: new URL('tools-lua.lua', builtin.uri).href }
    const toolsText = readFileSync(new URL(tools.uri), 'utf8')
    const toolLines = toolsText.split(/\r?\n/)
    const aliasLine = name => {
        const line = toolLines.findIndex(text => text.startsWith('--[[@@@ alias') && text.includes(' ' + name + '<'))
        assert.ok(line >= 0, 'Missing alias ' + name)
        return line
    }
    const lensAt = async name => {
        const line = aliasLine(name)
        const lenses = await request('textDocument/codeLens', { textDocument: tools })
        const found = lenses?.filter(item => item.range.start.line === line && item.command)
        assert.equal(found?.length, 1, JSON.stringify({ name, lenses }))
        return found[0].command.title
    }
    const header = aliasLine('Lua.StringBytes')
    const usage = { line: header + 1, character: toolLines[header + 1].indexOf('S:literal') }
    const parameter = { textDocument: tools, position: usage }
    for (const version of [1, 2]) {
        notify('textDocument/didOpen', { textDocument: { ...tools, languageId: 'lua', version, text: toolsText } })
        assert.match(await lensAt('Lua.StringBytes'), /Executions 0 \| CPU time 0 ms \| Wall time 0 ms/)
        const paramHover = await request('textDocument/hover', parameter)
        assert.match(paramHover.contents.value, /S: Node/)
        const [target] = await request('textDocument/definition', parameter)
        assert.deepEqual(target.range.start, { line: header, character: toolLines[header].indexOf('<S') + 1 })
        const methods = await request('textDocument/completion', {
            textDocument: tools, position: { line: usage.line, character: usage.character + 2 },
            context: { triggerKind: 2, triggerCharacter: ':' },
        })
        assert.ok(methods.items.some(item => item.label === 'literal'))
        if (version === 1) await query('hover', 0, 16)
        assert.match(await lensAt('Lua.PatternCaptures'), /Executions [1-9]\d* \| CPU time .* \| Wall time /)
        notify('textDocument/didClose', { textDocument: tools })
    }
    notify('textDocument/didClose', { textDocument })
    const optionsDoc = { uri: folder + '/options.lua' }
    const source = [
        '---@class Options',
        '---@field page number',
        '---@field active boolean',
        '---@param opts Options',
        'local function acceptOptions(opts) end',
        'acceptOptions({})',
    ]
    notify('textDocument/didOpen', { textDocument: {
        ...optionsDoc, version: 1, languageId: 'lua', text: source.join('\n'),
    } })
    const optionFields = async context => {
        const response = await request('textDocument/completion', {
            textDocument: optionsDoc, position: { line: 5, character: 'acceptOptions({'.length }, context,
        })
        return (response?.items ?? response ?? []).map(item => item.label).sort()
    }
    const brace = { triggerKind: 2, triggerCharacter: '{' }
    assert.deepEqual(await optionFields(brace), [])
    assert.deepEqual(await optionFields({ triggerKind: 1 }), ['active', 'page'])
    acceptSuggestionOnEnter = 'off'
    postfix = '!'
    notify('workspace/didChangeConfiguration', { settings: {} })
    const removed = await waitFor('client/unregisterCapability', p => p.unregisterations[0].method === 'textDocument/completion')
    assert.equal(removed.unregisterations[0].id, registration.registrations[0].id)
    const updated = await waitFor('client/registerCapability', p => p.registrations[0].method === 'textDocument/completion')
    const triggers = updated.registrations[0].registerOptions.triggerCharacters
    assert.ok(triggers.includes('!') && !triggers.includes('%'))
    assert.deepEqual(await optionFields(brace), ['active', 'page'])
    notify('textDocument/didClose', { textDocument: optionsDoc })
    await request('shutdown', null)
    notify('exit')
    const [code] = await closed
    assert.equal(code, 0)
    const startup = readFileSync(join(temp, 'service.log'), 'utf8')
    assert.equal(startup.match(/VERSION:\s+(\S+)/)?.[1], version)
    assert.equal(startup.includes('Tracy enabled'), trace)
}
let timer
const failed = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error('LSP timeout, last events: ' + JSON.stringify(events.slice(-3)))), 30000)
    child.once('close', code => {
        if (code !== 0 || pending.size) reject(new Error('Unexpected server exit ' + code))
    })
    child.on('error', reject)
    child.stdin.on('error', reject)
    child.stdout.on('data', bytes => {
        try {
            buffer = Buffer.concat([buffer, bytes])
            for (;;) {
                const end = buffer.indexOf('\r\n\r\n')
                if (end < 0) return
                const length = Number(buffer.toString('ascii', 0, end).match(/Content-Length: (\d+)/i)[1])
                if (buffer.length < end + 4 + length) return
                receive(JSON.parse(utf8.decode(buffer.subarray(end + 4, end + 4 + length))))
                buffer = buffer.subarray(end + 4 + length)
            }
        } catch (error) {
            reject(error)
        }
    })
})
try {
    await Promise.race([run(), failed])
    console.log('stdio lifecycle and completion passed')
} finally {
    clearTimeout(timer)
    if (child.exitCode === null) child.kill()
    await closed.catch(() => {})
    rmSync(temp, { recursive: true, force: true })
}
