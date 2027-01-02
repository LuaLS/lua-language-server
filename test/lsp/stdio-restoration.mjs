// Run from the server checkout with node test/lsp/stdio-restoration.mjs.
import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, renameSync, symlinkSync, unlinkSync, writeFileSync } from 'node:fs'
import { rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'

const binary = resolve('bin', process.platform === 'win32' ? 'luals.exe' : 'luals')
const uriOf = path => pathToFileURL(path).href.replace(/^file:\/\/\/([A-Za-z]):/, (_, drive) => 'file:///' + drive.toLowerCase() + '%3A')
const delay = ms => new Promise(resolve => setTimeout(resolve, ms))
const pos = (line, character) => ({ line, character })

function applyFormatting(source, edits) {
    if (!edits) return null
    const lines = source.split('\n')
    const offset = ({ line, character }) => lines.slice(0, line).reduce((n, s) => n + s.length + 1, 0) + character
    let result = ''
    let current = 0
    for (const { range, newText } of edits) {
        const start = offset(range.start)
        const end = offset(range.end)
        assert.ok(current <= start && start <= end && end <= source.length)
        result += source.slice(current, start) + newText
        current = end
    }
    return result + source.slice(current)
}

async function session(encoding, mode, scenario) {
    const temp = mkdtempSync(join(tmpdir(), 'luals-session-'))
    const root = join(temp, 'workspace')
    mkdirSync(root)
    const folder = mode === 'virtual' ? uriOf(root).replace('file://', 'craftos-pc://129') : uriOf(root)
    const uri = folder + '/disk.lua'
    const textDocument = { uri }
    // Open the consumer before the workspace index has published the other file.
    const refreshHints = mode === 'startup-refresh'
    const startup = mode === 'startup' || refreshHints
    const disk = startup
        ? 'local answer = ExternalAnswer\r\nreturn answer, paint("red")\r\n'
        : 'local x = "中文😀"; local answer = 42\r\nreturn answer\r\n'
    if (startup) {
        writeFileSync(join(root, 'globals.lua'), 'ExternalAnswer = 42\nfunction paint(color) return color end\n')
    }
    if (mode === 'pull') {
        writeFileSync(join(root, 'protected.lua'), Buffer.from('FXAP\x01\x00\xff\nBinaryPayloadWord = 42', 'latin1'))
    }
    if (mode === 'auto-import') {
        mkdirSync(join(root, 'src'))
        for (let i = 1; i <= 130; i++) {
            writeFileSync(join(root, 'src', 'Packet' + String(i).padStart(3, '0') + '.lua'), 'return {}')
        }
        writeFileSync(join(root, 'src', 'myclass.lua'), '---@class MyClass\nlocal M = {}\nreturn M\n')
        writeFileSync(join(root, '.luarc.json'), JSON.stringify({
            'completion.autoRequire': true, 'completion.requireFunction': 'import',
        }))
    }
    writeFileSync(join(root, 'disk.lua'), disk)
    if (mode === 'linked') {
        mkdirSync(join(root, 'lua', 'stream'), { recursive: true })
        writeFileSync(join(root, 'lua', 'stream', 'init.lua'), 'return 161')
        symlinkSync(join(root, 'lua', 'stream'), join(root, 'stream'), process.platform === 'win32' ? 'junction' : 'dir')
    }
    if (mode === 'links') {
        writeFileSync(join(root, 'player.lua'), [
            '---@class Player', 'local Player = {}', 'function Player:login() end',
        ].join('\n'))
        writeFileSync(join(root, 'api.lua'), [
            'local function helper() end', '---[登录😀](lua://Player.login) [内部](lua://helper)',
            'function OpenGame() end',
        ].join('\n'))
    }
    if (mode === 'meta-types') {
        writeFileSync(join(root, '.luarc.json'), JSON.stringify({ 'workspace.ignoreDir': ['generated/'] }))
        mkdirSync(join(root, 'generated', 'skills'), { recursive: true })
        writeFileSync(join(root, 'generated', 'skills', 'skill.type'), 'integer')
    }
    writeFileSync(join(root, 'example.lua'), 'function SharedGlobal() end\nreturn {}\n')
    mkdirSync(join(root, 'modules'))
    writeFileSync(join(root, 'modules', 'util.lua'), 'return {}\n')
    const second = join(temp, 'second')
    const library = join(temp, 'library')
    if (mode === 'meta-methods') {
        mkdirSync(library)
        writeFileSync(join(root, '.luarc.json'), JSON.stringify({ 'workspace.library': [library] }))
        writeFileSync(join(root, 'override.lua'), [
            '---@meta', 'math = {}', '--- Parse a word.', '---@param word string', '---@return string',
            'function math.abs(word) end',
        ].join('\n'))
        writeFileSync(join(library, 'addon.lua'), [
            '---@meta', '---@return string', 'function os.clock() end',
        ].join('\n'))
    }
    if (mode === 'preload') {
        mkdirSync(join(library, 'sample'), { recursive: true })
        writeFileSync(join(library, 'sample', 'addon.lua'), 'FromAddon = 7\n---@class AddonPoint\n---@class(local) AddonState')
        writeFileSync(join(root, '.luarc.json'), JSON.stringify({
            'workspace.maxPreload': 1,
            'workspace.preloadFileSize': 1,
            'workspace.library': ['${addons}/sample'],
        }))
        writeFileSync(join(root, '00-large.lua'), 'FromLarge = 8'.padEnd(1000))
        writeFileSync(join(root, '01-first.lua'), 'FromFirst = 9\n---@class PreloadedClass\n---@field _secret integer\n---@field public _visible integer\nPreloadedClass = {}')
        writeFileSync(join(root, '02-extra.lua'), 'FromExtra = 10')
    }
    if (mode === 'ignored') {
        mkdirSync(library)
        mkdirSync(join(root, 'vendor'))
        mkdirSync(second)
        writeFileSync(join(library, 'lib.lua'), 'LibraryOnly = true')
        writeFileSync(join(second, 'shared.lua'), 'SharedOnly = true')
        writeFileSync(join(root, '.luarc.json'), JSON.stringify({
            'workspace.ignoreDir': ['vendor'],
            'workspace.library': [library],
            'workspace.shared': [second],
            'runtime.version': 'Lua 5.4',
            'runtime.nonstandardSymbol': ['?.'],
            'runtime.builtin': { package: 'disable' },
            'diagnostics.ignoredFiles': 'Enable',
            '[./vendor/a.lua]': { 'diagnostics.ignoredFiles': 'Disable' },
        }))
    }
    if (mode === 'split') {
        for (const dir of ['server', 'client', 'shared']) mkdirSync(join(root, dir))
        mkdirSync(library)
        writeFileSync(join(library, '配置 1.lua'), 'return { id = 300 }')
        writeFileSync(join(root, 'config.lua'), 'return { id = 0 }')
        for (const [dir, id] of [['server', 100], ['client', 200]]) {
            writeFileSync(join(root, dir, 'config.lua'), 'return { id = ' + id + ' }')
            writeFileSync(join(root, dir, 'panel.lua'), [
                '---@class SplitPanel',
                'local Panel = {}',
                'function Panel:display() end',
                '---@type SplitPanel',
                'local instance',
                'instance:display()',
                '---@type CommonPanel',
                'local common',
                'common:sync()',
            ].join('\n'))
            writeFileSync(join(root, dir, 'call.lua'), [
                "local cfg = dofile('config.lua')",
                "local ext = dofile('配置 1.lua')",
                'return cfg.id, ext.id',
            ].join('\n'))
        }
        writeFileSync(join(root, '.luarc.jsonc'), JSON.stringify({
            'workspace.folders': ['./server', './client', './server/'],
            'workspace.shared': ['./shared'],
            'workspace.dofileRoots': ['../library'],
            '[./server]': { 'runtime.version': 'Lua 5.4' },
        }))
        writeFileSync(join(root, 'shared', 'panels.lua'), [
            '---@class SplitPanel',
            '---@field display fun(self: SplitPanel)',
            '',
            '---@class CommonPanel',
            'local Common = {}',
            'function Common:sync() end',
            '---@type SplitPanel',
            'local shared',
            'shared:display()',
        ].join('\n'))
        writeFileSync(join(root, 'server', 'types.lua'), '---@alias PlayerId integer\nGame = 101\nServerOnly = true\n')
        writeFileSync(join(root, 'client', 'types.lua'), '---@alias PlayerId string\nGame = 202\n')
        writeFileSync(join(root, 'shared', 'utils.lua'), '---@type PlayerId\nlocal id\nreturn Game, id, ServerOnly\n')
    }
    if (mode === 'multi') {
        mkdirSync(second)
        mkdirSync(library)
        writeFileSync(join(second, 'consumer.lua'), 'return SharedLibrary()')
        writeFileSync(join(library, 'shared.lua'), 'function SharedLibrary() return 123 end')
        for (const dir of [root, second]) {
            writeFileSync(join(dir, '.luarc.json'), JSON.stringify({ 'workspace.library': [library] }))
        }
    }
    if (mode === 'watch') {
        mkdirSync(join(root, 'nested'))
        writeFileSync(join(root, 'nested', 'shared.lua'), 'function NestedSymbol() end')
        writeFileSync(join(root, 'associated.luax'), 'function AssociatedSymbol() end')
        writeFileSync(join(root, 'wide.lua'), Buffer.from('function WideSymbol() end', 'utf16le'))
        writeFileSync(join(root, '.luarc.jsonc'), '{"runtime.fileEncoding":"utf16le"}')
    }
    const extended = mode === 'editing'
    const args = ['--mem-limit=2', '--logpath=' + temp]
    if (extended) {
        writeFileSync(join(root, 'override.jsonc'), '{"Lua.runtime.unicodeName":true}')
        mkdirSync(join(root, '原目录', '子目录'), { recursive: true })
        writeFileSync(join(root, '原目录', '子目录', '文件名.lua'), 'return 42')
        mkdirSync(library)
        writeFileSync(join(root, '.luarc.jsonc'), JSON.stringify({
            'runtime.unicodeName': false, 'window.progressBar': false,
            'workspace.library': [resolve('3rd/bee.lua/meta'), library],
        }))
        args.push('--configpath=override.jsonc')
    }
    const child = spawn(binary, args, { stdio: ['pipe', 'pipe', 'inherit'] })
    const closed = once(child, 'close')
    const events = []
    let actionIndex = 0
    const pending = new Map()
    let nextId = 0
    let buffer = Buffer.alloc(0)
    let timer
    let wake
    let replyConfig
    const send = message => {
        const body = JSON.stringify({ jsonrpc: '2.0', ...message })
        child.stdin.write('Content-Length: ' + Buffer.byteLength(body) + '\r\n\r\n' + body)
    }
    const notify = (method, params) => send({ method, params })
    function request(method, params) {
        const id = ++nextId
        const result = new Promise((resolve, reject) => {
            pending.set(id, { resolve, reject, method })
            send({ method, params, id })
        })
        result.id = id
        return result
    }
    const waitFor = (method, match) => new Promise(resolve => {
        wake = () => {
            const i = events.findIndex(e => e.method === method && match(e.params))
            if (i < 0) return
            wake = undefined
            resolve(events.splice(i, 1)[0].params)
        }
        wake()
    })
    function receive(m) {
        if (m.method) {
            events.push(m)
            if (m.method === 'workspace/configuration' && startup) {
                replyConfig = () => send({ id: m.id, result: [{}, {}] })
                wake?.()
                return
            }
            if (m.method === 'workspace/configuration' && mode === 'failure') {
                send({ id: m.id, error: { code: -32601, message: 'not available' } })
                return
            }
            if (m.method === 'window/showMessageRequest' && typeof actionIndex === 'function') {
                const ready = actionIndex
                actionIndex = 0
                ready(index => send({ id: m.id, result: m.params.actions[index] ?? null }))
                return
            }
            if (m.id != null) {
                const result = m.method === 'workspace/configuration' ? [{}, { '*.luax': 'lua' }]
                    : m.method === 'workspace/applyEdit' ? { applied: m.params.label !== 'lua.removeSpace' }
                    : m.method === 'window/showMessageRequest' ? m.params.actions[actionIndex] ?? null : null
                send({ id: m.id, result })
            }
            wake?.()
            return
        }
        if (m.error && m.id === null) {
            events.push({ method: 'rpcError', params: m.error })
            wake?.()
            return
        }
        const call = pending.get(m.id)
        pending.delete(m.id)
        if (m.error) call.reject(Object.assign(new Error(call.method + ' ' + JSON.stringify(m.error)), m.error))
        else call.resolve(m.result)
    }
    const failed = new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error('Timeout ' + JSON.stringify([...pending.values()]) + JSON.stringify(events.slice(-2)).slice(0, 500))), 20000)
        child.once('close', code => {
            if (code !== 0 || pending.size) reject(new Error('Server exited early ' + code))
        })
        child.on('error', reject)
        child.stdin.on('error', reject)
        child.stdout.on('data', chunk => {
            try {
                buffer = Buffer.concat([buffer, chunk])
                for (;;) {
                    const end = buffer.indexOf('\r\n\r\n')
                    if (end < 0) break
                    const length = Number(buffer.toString('ascii', 0, end).match(/Content-Length: (\d+)/i)[1])
                    if (buffer.length < end + 4 + length) break
                    receive(JSON.parse(buffer.toString('utf8', end + 4, end + 4 + length)))
                    buffer = buffer.subarray(end + 4 + length)
                }
            } catch (err) { reject(err) }
        })
    })
    async function run() {
        const start = performance.now()
        if (mode === 'failure') {
            child.stdin.write('content-length: 1\r\n\r\n{')
            await waitFor('rpcError', error => error.code === -32700)
        }
        await assert.rejects(request('textDocument/hover', {}), { code: -32002 })
        const rootUri = mode === 'single' ? null : mode === 'failure' ? pathToFileURL(root).href : folder
        const contentFormat = mode === 'meta-markdown' || mode === 'links' ? 'markdown' : 'plaintext'
        const capabilities = {
            general: { positionEncodings: [encoding] },
            workspace: {
                workspaceEdit: { documentChanges: true }, applyEdit: true, configuration: startup || ['watch', 'failure', 'multi', 'virtual'].includes(mode),
                didChangeConfiguration: { dynamicRegistration: extended },
                ...(refreshHints ? { inlayHint: { refreshSupport: true } } : {}),
                ...(mode === 'fault-pull' ? { diagnostics: { refreshSupport: true } } : {}),
            },
            textDocument: {
                hover: { contentFormat: [contentFormat] }, definition: { linkSupport: true },
                documentSymbol: { hierarchicalDocumentSymbolSupport: true },
                ...(mode === 'auto-import' ? { completion: { completionItem: {
                    labelDetailsSupport: true, resolveSupport: { properties: ['documentation'] },
                } } } : {}),
                ...(mode === 'callback-keyword' || mode === 'array-index' ? { completion: { completionItem: { snippetSupport: true } } } : {}),
                ...(['function-docs', 'meta-methods'].includes(mode) ? { signatureHelp: {
                    signatureInformation: { parameterInformation: { labelOffsetSupport: true } },
                }, completion: { completionItem: {
                    documentationFormat: ['markdown'], resolveSupport: { properties: ['detail', 'documentation'] },
                } } } : {}),
                ...(['pull', 'fault-pull', 'luajit-extensions', 'callback', 'case-rename'].includes(mode) ? { diagnostic: {} } : {}),
            },
        }
        const initializationOptions = mode === 'preload' ? { addonsPath: library } : extended ? { statusBar: true, languageConfiguration: true, fixIndents: true, useSemanticByRange: true, codeLensViewReferences: true } : undefined
        const workspaceFolders = mode === 'multi' ? [{ uri: folder, name: 'first' }, { uri: uriOf(second), name: 'second' }]
            : mode === 'ignored' ? [{ uri: folder, name: 'workspace' }] : undefined
        const locale = mode.startsWith('fault-') || mode === 'meta-markdown' ? 'zh-CN' : undefined
        const clientInfo = mode === 'multi' ? { name: 'Visual Studio Code - Insiders' } : undefined
        const init = await request('initialize', { processId: process.pid, capabilities, rootUri,
            initializationOptions: mode === 'ignored' ? { statusBar: true } : initializationOptions, workspaceFolders, locale, clientInfo })
        if (extended) {
            assert.equal(init.capabilities.semanticTokensProvider.full, undefined)
            assert.equal(init.capabilities.semanticTokensProvider.range, true)
        }
        assert.equal(init.capabilities.positionEncoding, encoding)
        if (mode === 'selection') assert.equal(init.capabilities.selectionRangeProvider, true)
        assert.equal(init.capabilities.workspace.workspaceFolders.supported, true)
        if (mode === 'watch') {
            const fileOps = init.capabilities.workspace.fileOperations
            for (const op of ['didCreate', 'didRename', 'didDelete']) {
                assert.ok(fileOps[op].filters.some(filter => filter.scheme === 'file' && filter.pattern.glob === '**/*'))
            }
        }
        notify('$/cancelRequest', { id: -99 })
        notify('$/cancelRequest', { id: nextId })
        await assert.rejects(request('initialize', {}), { code: -32600 })
        notify('initialized', {})
        await assert.rejects(request('missing/method', {}), { code: -32601 })
        notify('textDocument/didOpen', { textDocument: { uri, version: 1, languageId: 'lua', text: disk } })
        const at = { textDocument, position: pos(1, 10) }
        if (mode === 'virtual') {
            const config = await waitFor('workspace/configuration', () => true)
            assert.equal(config.items[0].scopeUri, uri)
        }
        if (mode === 'multi') {
            for (const _ of workspaceFolders) {
                const config = await waitFor('workspace/configuration', () => true)
                assert.deepEqual(config.items, [
                    { section: 'Lua' }, { section: 'files.associations' }, { section: 'editor.acceptSuggestionOnEnter' },
                ])
            }
        }
        if (startup) {
            const config = await waitFor('workspace/configuration', () => true)
            assert.deepEqual(config.items, [
                { scopeUri: folder, section: 'Lua' },
                { scopeUri: folder, section: 'files.associations' },
                { scopeUri: folder, section: 'editor.acceptSuggestionOnEnter' },
            ])
            const canceled = request('textDocument/hover', at)
            notify('$/cancelRequest', { id: canceled.id })
            await assert.rejects(canceled, { code: -32800 })
            const requestHints = () => request('textDocument/inlayHint', {
                textDocument, range: { start: pos(0, 0), end: pos(2, 0) },
            })
            const staleHints = refreshHints ? null : requestHints()
            const stale = request('textDocument/hover', at)
            notify('textDocument/didChange', { textDocument: { uri, version: 2 }, contentChanges: [{ text: disk + '\n' }] })
            let firstHints = requestHints()
            const first = request('textDocument/hover', at)
            const results = await request('textDocument/completion', at)
            assert.ok((results.items ?? results).some(item => item.label === 'answer'))
            assert.ok(pending.has(first.id), 'Hover should wait for the workspace index')
            if (refreshHints) {
                await firstHints
                replyConfig()
                await waitFor('workspace/inlayHint/refresh', () => true)
                firstHints = requestHints()
            } else {
                assert.ok(pending.has(firstHints.id), 'Hints should wait for cross-file signatures without refresh support')
                replyConfig()
                assert.equal(await staleHints, null)
            }
            const color = (await firstHints).find(hint => hint.label[0]?.value === 'color:')
            assert.deepEqual(color?.position, pos(1, 21))
            assert.equal(color.label[0].location.uri, folder + '/globals.lua')
            assert.equal(await stale, null)
            assert.match((await first).contents.value, /42/)
        }
        const hover = await request('textDocument/hover', at)
        assert.equal(hover.contents.kind, contentFormat)
        assert.match(hover.contents.value, /42/)
        const [link] = await request('textDocument/definition', at)
        assert.equal(link.targetUri, uri)
        const prefix = disk.slice(0, disk.indexOf('answer'))
        assert.equal(link.targetSelectionRange.start.character, encoding === 'utf-8' ? Buffer.byteLength(prefix) : prefix.length)
        assert.deepEqual(link.originSelectionRange.start, pos(1, 7))
        console.log(mode, encoding, 'first hover + definition', Math.round(performance.now() - start), 'ms')
        if (mode !== 'watch' && mode !== 'failure') assert.ok(!events.some(e => e.method === 'workspace/configuration'))
        assert.ok(!events.some(e => e.method === 'window/workDoneProgress/create'))
        if (!extended && mode !== 'ignored') assert.ok(!events.some(e => e.method === '$/status/show'))
        const change = (text, version) => notify('textDocument/didChange', { textDocument: { uri, version }, contentChanges: [{ text }] })
        await scenario({ legend: init.capabilities.semanticTokensProvider.legend, choose: index => { actionIndex = index }, request, notify, events, waitFor, change, uri, folder, textDocument, root, disk, second, library, pid: child.pid })
        notify('textDocument/didClose', { textDocument })
        if (mode === 'single') {
            assert.equal(await request('textDocument/hover', at), null)
            child.stdin.end()
        } else {
            await request('shutdown', null)
            await assert.rejects(request('textDocument/hover', at), { code: -32600 })
            notify('exit')
        }
        assert.equal((await closed)[0], 0)
        const watcher = readdirSync(temp).find(f => f.endsWith('.log.watch'))
        assert.ok(watcher, mode)
        const history = readFileSync(join(temp, watcher), 'utf8')
        assert.match(history, /begin textDocument\/hover/)
        assert.match(history, /watchdog stopped/)
        for (const name of readdirSync(temp).filter(f => f.endsWith('.log'))) {
            const errors = readFileSync(join(temp, name), 'utf8').split('\n').filter(line => line.includes('[error]'))
            assert.deepEqual(errors.slice(0, 3), [], mode + ' ' + name + ' ' + errors[0])
        }
    }
    try {
        await Promise.race([run(), failed])
    } finally {
        clearTimeout(timer)
        if (child.exitCode === null) child.kill()
        await closed
        await rm(temp, { recursive: true, force: true, maxRetries: 8, retryDelay: 150 })
    }
}

await session('utf-16', 'preload', async ({ request, notify, change, folder, root, library, textDocument }) => {
    change("return FromFirst,\nFromLarge,\nFromExtra,\nFromAddon,\nrequire '02-extra'", 2)
    async function definition(line) {
        const links = await request('textDocument/definition', { textDocument, position: pos(line, line === 4 ? 12 : line ? 2 : 9) })
        return links?.[0]?.targetUri
    }
    assert.equal(await definition(0), folder + '/01-first.lua')
    assert.equal(await definition(3), uriOf(join(library, 'sample', 'addon.lua')))
    for (const [line, name] of [[1, '00-large.lua'], [2, '02-extra.lua']]) {
        const uri = folder + '/' + name
        const text = readFileSync(join(root, name), 'utf8')
        assert.equal(await definition(line), undefined)
        if (line === 2) assert.equal(await definition(4), undefined)
        notify('textDocument/didOpen', { textDocument: { uri, version: 1, languageId: 'lua', text } })
        const hover = await request('textDocument/hover', { textDocument: { uri }, position: pos(0, 3) })
        assert.ok(hover?.contents.value.includes(name === '00-large.lua' ? 'FromLarge' : 'FromExtra'))
        assert.equal(await definition(line), uri)
        if (line === 2) assert.equal(await definition(4), uri)
        notify('textDocument/didClose', { textDocument: { uri } })
        assert.equal(await definition(line), undefined)
        if (line === 2) assert.equal(await definition(4), undefined)
    }
    assert.equal(await definition(0), folder + '/01-first.lua')
    async function expectLarge(selected) {
        for (let i = 0; i < 60; ++i) {
            if (Boolean(await definition(1)) === selected && Boolean(await definition(0)) !== selected) return
            await delay(30)
        }
        assert.fail('stale preload selection after file resize')
    }
    writeFileSync(join(root, '00-large.lua'), 'FromLarge = 8')
    await expectLarge(true)
    writeFileSync(join(root, '00-large.lua'), 'FromLarge = 8'.padEnd(1000))
    await expectLarge(false)
    change('---@type PreloadedClass\nlocal obj\nreturn obj._secret, FromExtra', 3)
    const configPath = join(root, '.luarc.json')
    const config = JSON.parse(readFileSync(configPath, 'utf8'))
    async function expectSettings(hidden, extra) {
        for (let i = 0; i < 60; ++i) {
            const result = await request('textDocument/completion', { textDocument, position: pos(2, 11) })
            const names = (result?.items ?? result ?? []).map(item => item.label)
            const links = await request('textDocument/definition', { textDocument, position: pos(2, 23) })
            if (names.includes('_visible') && names.includes('_secret') === !hidden
                && Boolean(links?.length) === extra) return
            await delay(30)
        }
        assert.fail('stale member visibility or preload limit after configuration reload')
    }
    await expectSettings(false, false)
    writeFileSync(configPath, JSON.stringify({ ...config, 'workspace.maxPreload': 2, 'doc.privateName': ['_*'] }))
    await expectSettings(true, true)
    writeFileSync(configPath, JSON.stringify(config))
    await expectSettings(false, false)
    change("---@import Base 'addon.lua' { AddonState as S }\n---@type S\nlocal state\n---@type AddonPoint\nlocal point", 4)
    async function expectImports(localType, publicType) {
        const addon = uriOf(join(library, 'sample', 'addon.lua'))
        for (let i = 0; i < 60; ++i) {
            const targets = []
            for (const line of [1, 3]) {
                const links = await request('textDocument/definition', { textDocument, position: pos(line, 9) })
                targets.push(links?.[0]?.targetUri)
            }
            if (targets[0] === (localType ? addon : undefined)
                && targets[1] === (publicType ? addon : undefined)) return
            await delay(30)
        }
        assert.fail('stale type imports after configuration reload')
    }
    await expectImports(false, true)
    const named = { ...config, 'workspace.library': { Base: config['workspace.library'][0] } }
    writeFileSync(configPath, JSON.stringify({ ...named, 'workspace.imports': [] }))
    await expectImports(true, false)
    writeFileSync(configPath, JSON.stringify({ ...named, 'workspace.imports': ['Base'] }))
    await expectImports(true, true)
    writeFileSync(configPath, JSON.stringify(config))
    await expectImports(false, true)
    console.log('preload, addon definitions and visibility reload passed')
})

await session('utf-16', 'startup', async ({ request, textDocument, folder }) => {
    const [definition] = await request('textDocument/definition', { textDocument, position: pos(0, 18) })
    assert.equal(definition.targetUri, folder + '/globals.lua')
})

await session('utf-16', 'startup-refresh', async () => {})

await session('utf-16', 'virtual', async () => {})

await session('utf-8', 'single', async ({ change, waitFor, uri }) => {
    change('local bad = )', 2)
    await waitFor('textDocument/publishDiagnostics', p => p.uri === uri && p.version === 2 && p.diagnostics.length)
    change('local function f(...)\n    return 1\nend', 3)
    const { diagnostics } = await waitFor('textDocument/publishDiagnostics', p =>
        p.uri === uri && p.version === 3 && p.diagnostics.length >= 2)
    const fn = diagnostics.find(d => d.code === 'unused-function')
    const vararg = diagnostics.find(d => d.code === 'unused-vararg')
    assert.deepEqual(fn.tags, [1])
    assert.deepEqual(fn.range, { start: pos(0, 0), end: pos(2, 3) })
    assert.deepEqual(vararg.tags, [1])
    assert.deepEqual(vararg.range, { start: pos(0, 17), end: pos(0, 20) })
    change('FXAP\x01\x00\nBinaryPayloadWord = 1', 4)
    await waitFor('textDocument/publishDiagnostics', p => p.uri === uri && p.version === 4 && !p.diagnostics.length)
    change('local bad = )', 5)
    await waitFor('textDocument/publishDiagnostics', p => p.uri === uri && p.version === 5 && p.diagnostics.length)
})
await session('utf-16', 'auto-import', async ({ request, notify, change, textDocument }) => {
    const header = 'local a = import("src.a")\r\nlocal b = import("src.b")\r\n'
    const added = 'local MyClass = import("src.myclass")\r\n'
    const body = 'MyClass.run()'
    change(header + body, 2)
    const range = { start: pos(2, 0), end: pos(2, 7) }
    const actions = await request('textDocument/codeAction', {
        textDocument, range, context: { only: ['quickfix'], diagnostics: [{ code: 'undefined-global', range }] },
    })
    const fix = actions.find(item => item.title.includes('src.myclass'))
    const inserted = { range: { start: pos(2, 0), end: pos(2, 0) }, newText: added }
    assert.deepEqual(fix.edit.documentChanges[0].edits, [inserted])
    const line = 'local value = My'
    change(header + line, 3)
    async function candidate(character) {
        const result = await request('textDocument/completion', { textDocument, position: pos(2, character) })
        return (result.items ?? result).find(item => item.filterText === 'MyClass')
    }
    assert.ok(await candidate(line.length))
    const cursor = pos(2, line.length)
    notify('textDocument/didChange', {
        textDocument: { ...textDocument, version: 4 },
        contentChanges: [{ range: { start: cursor, end: cursor }, text: 'Cl' }],
    })
    const item = await candidate(line.length + 2)
    assert.ok(item.label.includes('src.myclass'))
    assert.deepEqual(item.additionalTextEdits, [inserted])
    assert.deepEqual(item.textEdit, { range: { start: pos(2, line.length - 2), end: pos(2, line.length + 2) }, newText: 'MyClass' })
    assert.equal(item.command, undefined)
    change(header + added + body, 5)
    const definition = await request('textDocument/definition', { textDocument, position: pos(3, 3) })
    assert.deepEqual(definition[0].targetSelectionRange.start, pos(2, 6))
    const suggest = async (prefix, version, triggerKind) => {
        const source = 'local x = ' + prefix
        change(source, version)
        return request('textDocument/completion', {
            textDocument, position: pos(0, source.length), context: { triggerKind },
        })
    }
    const wide = await suggest('Packet', 6, 1)
    assert.equal(wide.isIncomplete, true)
    assert.equal(wide.items.filter(i => i.filterText?.startsWith('Packet')).length, 128)
    const narrow = await suggest('Packet130', 7, 3)
    assert.ok(narrow.items.some(i => i.filterText === 'Packet130'))
})

await session('utf-16', 'pull', async ({ request, change, textDocument }) => {
    let version = 1
    const actions = async (source, line, character, only, end = pos(line, character)) => {
        change(source, ++version)
        return await request('textDocument/codeAction', {
            textDocument, range: { start: pos(line, character), end }, context: { diagnostics: [], only },
        })
    }
    const source = 'do\r\n\tlocal function echo(x)\r\n\t\treturn x\r\n\tend\r\nend'
    const [action] = await actions(source, 1, 17, ['refactor'])
    assert.equal(action.kind, 'refactor.rewrite')
    const [changes] = action.edit.documentChanges
    assert.equal(changes.textDocument.version, version)
    const [edit] = changes.edits
    assert.deepEqual(edit.range, { start: pos(1, 1), end: pos(1, 1) })
    assert.equal(edit.newText, '---@generic T\r\n\t---@param x T\r\n\t---@return T\r\n\t')
    const annotated = source.replace('local function', edit.newText + 'local function')
    assert.deepEqual(await actions(annotated, 4, 17), [])
    const diagnostics = await request('textDocument/diagnostic', { textDocument })
    assert.deepEqual(diagnostics.items.filter(d => d.code.startsWith('cats-')), [])
    assert.deepEqual(await actions(source, 1, 17, ['quickfix']), [])
    assert.deepEqual(await actions(source, 2, 6), [])
    assert.deepEqual(await actions(source, 1, 17, undefined, pos(2, 4)), [])
    for (const text of [
        'local function empty() end',
        'local x, y = function(x) end, 2',
        'consume(function(x) end)',
        'local n = 1; local function test(x) end',
        'local function incomplete(x',
    ]) {
        assert.deepEqual(await actions(text, 0, text.indexOf('function') + 2), [])
    }
    for (const doc of ['---@param x string', '---@return string', '---@type fun(x: string)', '---@overload fun(x: string)']) {
        assert.deepEqual(await actions(doc + '\nlocal function f(x) end', 1, 15), [])
    }
    const [method] = await actions('local t = {}\nfunction t:show(x, ...) end', 1, 10, ['refactor.rewrite'])
    assert.equal(method.edit.documentChanges[0].edits[0].newText, '---@param x any\n---@param ... any\n')
    const [projected] = await actions('local function read(t) return t.name end', 0, 15)
    assert.equal(projected.edit.documentChanges[0].edits[0].newText,
        "---@generic T\n---@param t T\n---@return T['name']\n")
    const [multi] = await actions('local function pair(a,b) return a,b end', 0, 16)
    assert.equal(multi.edit.documentChanges[0].edits[0].newText,
        '---@generic T, T2\n---@param a T\n---@param b T2\n---@return T\n---@return T2\n')
    const [assigned] = await actions('local f = function(p) end', 0, 6)
    assert.equal(assigned.edit.documentChanges[0].edits[0].newText, '---@param p any\n')

    const block = 'if y then\n    x = 3\nelse\n    x = 4\nend'
    const short = 'x = y and 3 or 4'
    const header = 'local x, y\n'
    const [collapse] = await actions(header + block, 2, 5, ['refactor'])
    assert.equal(collapse.kind, 'refactor.rewrite')
    const [replacement] = collapse.edit.documentChanges[0].edits
    assert.deepEqual(replacement.range, { start: pos(1, 0), end: pos(5, 3) })
    assert.equal(replacement.newText, short)
    const [expand] = await actions(header + short, 1, 9, ['refactor.rewrite'])
    const [expanded] = expand.edit.documentChanges[0].edits
    assert.deepEqual(expanded.range, { start: pos(1, 0), end: pos(1, short.length) })
    assert.equal(expanded.newText, block)
    assert.deepEqual(await actions(header + block, 3, 2, ['quickfix']), [])
    assert.deepEqual(await actions(header + block, 0, 3), [])
    const [tabs] = await actions('do\r\n\tlocal x, y\r\n\tx = y and 0 or nil\r\nend', 2, 1)
    assert.equal(tabs.edit.documentChanges[0].edits[0].newText,
        'if y then\r\n\t\tx = 0\r\n\telse\r\n\t\tx = nil\r\n\tend')
    const [priority] = await actions(header + "if y or x then x = '' else x = false end", 1, 2)
    assert.equal(priority.edit.documentChanges[0].edits[0].newText, "x = (y or x) and '' or false")
    const nested = 'local function set(y)\n    local x\n    if y then\n        if x then x = 0 else x = y or 3 end\n    end\nend'
    const [inside] = await actions(nested, 3, 24)
    assert.equal(inside.edit.documentChanges[0].edits[0].newText, 'x = x and 0 or (y or 3)')
    const [zero] = await actions(header + 'if y then x = 0 else x = nil end', 1, 24)
    assert.equal(zero.edit.documentChanges[0].edits[0].newText, 'x = y and 0 or nil')
    const [literal] = await actions(header + 'x = y and true or false', 1, 0, undefined, pos(1, 23))
    assert.equal(literal.edit.documentChanges[0].edits[0].newText, 'if y then\n    x = true\nelse\n    x = false\nend')
    assert.deepEqual(await actions(header + block + '\nprint(x)', 1, 0, undefined, pos(6, 4)), [])
    for (const statement of [
        'if y then x = false else x = true end',
        'if y then x = 1 else x = f end\n(print)(x)',
        'if y then x = 1 else x = f end\n-- next\n(print)(x)',
        'if y then x = 1 else x = f end -- keep me',
        'if y then z = 1 else z = 2 end',
        'if y then x = 1 else x = 2 end; print(x)',
        'x = y and 0 or',
        'x = y and 0 or 2 -- injected',
        'if y then x = nil else x = true end',
        'if y then x = f() else x = 0 end',
        'x = y and false or 4',
        'x = y and nil or 4',
        'x = y and x or 4',
        'if y then x, y = 1, 2 else x = 3 end',
        'if y then x = 1 else y = 3 end',
        'if y then x = 1 else x = 3, 4 end',
        'if y then x = 1 else x = 3',
        'if y then x = 1 elseif x then x = 3 else x = 2 end',
        'if y then x = 1 else local x = 3 end',
        'if y then x = 1\n    print(x)\nelse x = 3 end',
        'if y then x = 1 -- keep me\nelse x = 3 end',
        'x = y and -- keep me\n    1 or 2',
        'local z = y and 1 or 2',
        'z = y and 1 or 2',
        'x.z = y and 1 or 2',
    ]) {
        assert.deepEqual(await actions(header + statement, 1, 1), [], statement)
    }
})

await session('utf-16', 'color-formats', async ({ request, change, textDocument }) => {
    const valid = [
        '8034EB80', '#34EB8080', 'rgba(52, 235, 128, .5)', 'rgb(52, 235, 128)',
        '#34EB80', '34eb80', 'RGBA(52,235,128,0)', '#ff002244',
    ]
    const invalid = ['#01234', 'rgb(0,1,256)', 'rgba(0,0,0,2)', 'rgb(1,2,3,4)', 'rgba(1,2,3)',
        'rgba(0,0,0,.)', 'rgb(1,2,3)extra', 'color #ffffff', '#1234567', '0x234567',
        'rgb(0,0,0' + ' '.repeat(32000)]
    const scan = async (values, version) => {
        const source = values.map(value => `print("猫🙂", '${value}')`)
        change(source.join('\n'), version)
        const colors = await request('textDocument/documentColor', { textDocument })
        for (const { range } of colors) {
            const { line, character } = range.start
            assert.equal(source[line].slice(character, range.end.character), values[line])
        }
        return colors
    }
    const present = async ({ range, color }) => {
        const forms = await request('textDocument/colorPresentation', { textDocument, range, color })
        for (const { label, textEdit } of forms) {
            assert.deepEqual(textEdit, { newText: label, range })
        }
        const labels = forms.map(form => form.label)
        assert.equal(labels.length, new Set(labels).size)
        return labels
    }
    const colors = await scan([...valid, ...invalid], 2)
    assert.equal(colors.length, valid.length)
    assert.deepEqual(colors[0].color, colors[1].color)
    assert.deepEqual(colors[7].color, { red: 1, green: 0, blue: 34 / 255, alpha: 68 / 255 })
    assert.equal(colors[6].color.alpha, 0)
    const original = ['8034EB80', '#34EB8080', 'rgba(52, 235, 128, 0.5)', 'rgb(52, 235, 128)',
        '#34EB80', '34EB80', 'rgba(52, 235, 128, 0)', '#FF002244']
    for (const [i, color] of colors.entries()) assert.equal((await present(color))[0], original[i])
    const opaque = await present(colors[4])
    assert.deepEqual(opaque.sort(), [
        '#34EB80', '#34EB80FF', '34EB80', 'FF34EB80', 'rgb(52, 235, 128)', 'rgba(52, 235, 128, 1)',
    ].sort())
    const translucent = await present(colors[2])
    assert.deepEqual(translucent.sort(), ['8034EB80', '#34EB8080', 'rgba(52, 235, 128, 0.5)'].sort())
    for (const [index, label] of [[3, original[2]], [4, original[1]], [5, original[0]]]) {
        const changed = { ...colors[index], color: colors[2].color }
        assert.equal((await present(changed))[0], label)
    }
    const again = await scan([...opaque, ...translucent], 3)
    assert.equal(again.length, opaque.length + translucent.length)
    for (const [i, { color }] of again.entries()) {
        const expected = i < opaque.length ? colors[4].color : colors[2].color
        for (const channel of ['red', 'green', 'blue', 'alpha']) {
            assert.ok(Math.abs(color[channel] - expected[channel]) <= 0.5 / 255)
        }
    }
})

await session('utf-16', 'pull', async ({ request, change, textDocument, folder }) => {
    const protectedFile = { uri: folder + '/protected.lua' }
    const report = await request('textDocument/diagnostic', { textDocument: protectedFile })
    assert.deepEqual(report.items, [])
    const code = 'type-assumed-initialized'
    const lines = [
        '#!/usr/bin/env lua',
        '---@param callback fun()',
        '---@return string',
        'local function create(callback) end',
        'do',
        '    local timer',
        '    timer = create(function () return timer:lower() end)',
        'end',
    ]
    const check = async (source, version) => {
        change(source, version)
        return (await request('textDocument/diagnostic', { textDocument })).items
    }
    const actions = (diag, only = 'quickfix') => request('textDocument/codeAction', {
        textDocument, range: diag.range, context: { only: [only], diagnostics: [diag, diag] },
    })
    const edit = action => action.edit.documentChanges[0].edits[0]
    const source = lines.join('\r\n')
    const items = await check(source, 2)
    const hint = items.find(d => d.code === code)
    assert.equal(hint.message, 'LuaLS assumes `timer` is initialized when the closure runs.')
    assert.equal(hint.severity, 4)
    assert.equal(hint.tags, undefined)
    assert.deepEqual(hint.range, { start: pos(5, 10), end: pos(5, 15) })
    const cursor = { start: pos(5, 11), end: pos(5, 11) }
    for (const context of [{}, { only: ['source'] }, { diagnostics: [] }]) {
        const items = await request('textDocument/codeAction', { textDocument, range: cursor, context })
        assert.equal(items?.length ?? 0, 0)
    }
    const fixes = await actions(hint)
    assert.equal(fixes.length, 2)
    for (const action of fixes) {
        assert.equal(action.kind, 'quickfix')
        assert.equal(action.edit.documentChanges[0].textDocument.version, 2)
        assert.deepEqual(action.diagnostics, [hint])
    }
    const [line, file] = fixes.map(edit)
    assert.deepEqual(line, { range: { start: pos(5, 0), end: pos(5, 0) }, newText: '    ---@diagnostic disable-next-line: ' + code + '\r\n' })
    assert.deepEqual(file, { range: { start: pos(1, 0), end: pos(1, 0) }, newText: '---@diagnostic disable: ' + code + '\r\n' })
    assert.equal((await actions({ ...hint, source: 'Other' }))?.length ?? 0, 0)
    assert.equal((await actions({ ...hint, code: 'bad\ncode' }))?.length ?? 0, 0)
    assert.equal((await actions(hint, 'refactor'))?.length ?? 0, 0)
    const apply = ({ range, newText }) => lines.map((s, i) => i === range.start.line ? newText + s : s).join('\r\n')
    for (const [i, fix] of [line, file].entries()) {
        const updated = await check(apply(fix), 3 + i)
        assert.ok(!updated.some(d => [code, 'type-need-check-nil', 'unknown-diag-code'].includes(d.code)))
        const hover = await request('textDocument/hover', { textDocument, position: pos(7, 39) })
        assert.match(hover.contents.value, /string/)
        assert.doesNotMatch(hover.contents.value, /nil/)
    }
    const previous = '---@diagnostic disable-next-line: unused-local'
    const globals = await check(previous + '\nlocal x = UnknownGlobal', 5)
    const diag = globals.find(d => d.code === 'undefined-global')
    const [extend, top] = (await actions(diag)).map(edit)
    const end = pos(0, previous.length)
    assert.deepEqual(extend, { range: { start: end, end }, newText: ', undefined-global' })
    assert.equal(top.newText, '---@diagnostic disable: undefined-global\n')
    assert.deepEqual(await check(previous + extend.newText + '\nlocal x = UnknownGlobal', 6), [])
    const pair = ['FirstMissing()', 'SecondMissing()']
    const unknowns = (await check(pair.join('\n'), 7)).filter(d => d.code === 'undefined-global')
    assert.equal(unknowns.length, 2)
    const all = await request('textDocument/codeAction', {
        textDocument, range: { start: pos(0, 0), end: pos(1, pair[1].length) },
        context: { only: ['quickfix'], diagnostics: unknowns },
    })
    assert.equal(all.length, 3)
    const suppress = all.map(edit).find(e => e.range.start.line === 1)
    const one = await check(pair[0] + '\n' + suppress.newText + pair[1], 8)
    assert.deepEqual(one.map(d => d.range.start.line), [0])
    assert.deepEqual(await check(top.newText + pair.join('\n'), 9), [])
    const bad = 'local broken = )'
    const syntax = (await check(bad, 10)).find(d => d.code.startsWith('syntax-'))
    const [hideSyntax] = (await actions(syntax)).map(edit)
    assert.equal(hideSyntax.newText, '---@diagnostic disable-next-line: ' + syntax.code + '\n')
    assert.ok(!(await check(hideSyntax.newText + bad, 11)).some(d => d.code === syntax.code))
    const multiline = 'local text = [[first\nsecond]]; Missing(text)'
    const inside = (await check(multiline, 12)).find(d => d.code === 'undefined-global')
    assert.deepEqual((await actions(inside)).map(edit), [top])
    assert.deepEqual((await check('return BinaryPayloadWord', 13)).map(d => d.code), ['undefined-global'])
    assert.deepEqual(await check('\x1bLua\x54\x00BinaryPayloadWord = 42', 14), [])
    assert.deepEqual(await check('local s = "a\x00b"\nreturn s', 15), [])
    assert.ok((await check('local broken = )', 16)).some(d => d.code.startsWith('syntax-')))
    console.log('binary resources, forward locals and diagnostic quick fixes passed')
})

await session('utf-16', 'pull', async ({ request, notify, events, textDocument, folder, root }) => {
    mkdirSync(join(root, 'nested'))
    const added = { uri: folder + '/nested', name: 'nested' }
    const folders = (added, removed) => notify('workspace/didChangeWorkspaceFolders', { event: { added, removed } })
    folders([added], [])
    const start = performance.now()
    const pending = request('workspace/diagnostic', { previousResultIds: [] })
    notify('$/cancelRequest', { id: pending.id })
    await assert.rejects(pending, { code: -32800 })
    console.log('cancel', Math.round(performance.now() - start), 'ms')
    folders([], [added])
    const result = await request('textDocument/diagnostic', { textDocument })
    assert.equal(result.kind, 'full')
    const previousResultId = result.resultId
    assert.equal((await request('textDocument/diagnostic', { textDocument, previousResultId })).kind, 'unchanged')
    const partialResultToken = 'batch'
    const report = await request('workspace/diagnostic', { previousResultIds: [], partialResultToken })
    assert.deepEqual(report.items, [])
    assert.ok(events.some(e => e.params?.token === partialResultToken && e.params.value.items.some(i => i.uri === textDocument.uri)))
    assert.ok(!events.some(e => e.method === 'textDocument/publishDiagnostics'))
})

const source = "---@class Thing\n---@field field string\nlocal obj = { field = 'abc', color = '#AABBCC' }\n---@param value integer\nfunction obj:show(value, ...)\n    local answer = value\n    return answer\nend\nlocal function test(arg) ---@async\n    return obj:show(arg, 2)\nend\nlocal z = test(1)\nreturn obj.field\n"

async function editing({ request, notify, change, uri, folder, textDocument, waitFor, root, library }) {
    const doc = (method, params = {}) => request('textDocument/' + method, { textDocument, ...params })
    const run = (command, arg = {}) => request('workspace/executeCommand', { command: 'lua.' + command, arguments: [{ uri, ...arg }] })
    const all = { start: pos(0, 0), end: pos(13, 0) }
    const at = (line, column) => ({ position: pos(line, column) })
    const register = await waitFor('client/registerCapability', p => p.registrations[0]?.method === 'workspace/didChangeConfiguration')
    assert.ok(register.registrations[0].id)
    await waitFor('$/status/show', () => true)
    const { tooltip } = await waitFor('$/status/report', p => p.tooltip.includes('utf-8'))
    const memoryLines = tooltip.split('\n').filter(line => line.endsWith(' MiB'))
    assert.equal(memoryLines.length, 1, tooltip)
    assert.match(memoryLines[0], /^内存占用：\d+ MiB$/)
    assert.match(tooltip, /^文件数量：\d+\/\d+$/m)
    assert.doesNotMatch(tooltip, /主线程|工作线程|文档数量|语法树数量/)
    const roots = tooltip.split('\n').filter(line => line.startsWith('  - ')).map(line => line.slice(4))
    assert.ok(roots.includes(root), tooltip)
    const bundled = uriOf(library).startsWith(uriOf(resolve('.')) + '/')
    assert.ok(roots.includes(bundled ? 'library' : library), tooltip)
    assert.ok(roots.includes('bee.lua'), tooltip)
    assert.match(tooltip, /^  - Lua 5\.\d (?:zh-cn|en-us) utf-8 web$/m)
    const withoutContinuation = p => p.id === 'lua' && p.configuration.onEnterRules.every(rule => !rule.action.appendText)
    await waitFor('$/languageConfiguration', withoutContinuation)
    assert.equal(await run('getConfig', { key: 'Lua.language.completeAnnotation' }), false)
    notify('workspace/didChangeConfiguration', { settings: { Lua: { language: { completeAnnotation: true } } } })
    const { configuration } = await waitFor('$/languageConfiguration', p => p.id === 'lua' && p.configuration.onEnterRules.some(rule => rule.action.appendText))
    const continuation = line => configuration.onEnterRules.find(rule => new RegExp(rule.beforeText).test(line))?.action.appendText
    assert.equal(continuation('    ---@param x string'), '---@')
    assert.equal(continuation('--- docs'), '--- ')
    assert.equal(continuation('-- comment'), undefined)
    assert.equal(await run('getConfig', { key: 'Lua.codeLens.enable' }), true)
    assert.equal(await run('getConfig', { key: 'Lua.hint.enable' }), true)
    assert.equal(await run('getConfig', { key: 'Lua.hint.maxTypeLength' }), -1)
    assert.equal(await run('getConfig', { key: 'Lua.hint.paramName' }), 'Literal')
    assert.equal(await run('getConfig', { key: 'Lua.runtime.unicodeName' }), false)
    assert.equal(await run('getConfig', { key: 'Lua.window.progressBar' }), false)
    notify('workspace/didChangeConfiguration', { settings: { Lua: {
        hint: { setType: true, maxTypeLength: 9 }, language: { completeAnnotation: false }, diagnostics: { workspaceDelay: 10 },
    } } })
    await waitFor('$/languageConfiguration', withoutContinuation)
    await request('workspace/symbol', { query: 'answer' })
    change(source, 2)
    const symbols = await doc('documentSymbol')
    assert.ok(symbols.find(s => s.name === 'obj:show').children.some(s => s.name === 'answer'))
    assert.equal((await request('workspace/symbol', { query: 'TEST' }))[0].name, 'test')
    assert.ok((await request('workspace/symbol', { query: 'J:SH' })).some(s => s.name === 'obj:show'))
    assert.ok((await request('workspace/symbol', { query: '' })).some(s => s.name === 'obj:show'))
    assert.equal((await request('workspace/symbol', { query: 'obj.*show' })).length, 0)
    const folds = await doc('foldingRange')
    assert.ok(folds.some(f => f.kind === 'comment'))
    assert.ok(folds.some(f => f.startLine === 4 && f.endLine === 7))
    const [color] = await doc('documentColor')
    color.color.red = 1
    const [presentation] = await doc('colorPresentation', color)
    assert.deepEqual(presentation.textEdit, { newText: '#FFBBCC', range: color.range })
    const full = (await doc('semanticTokens/full')).data
    const partial = (await doc('semanticTokens/range', { range: { start: pos(4, 0), end: pos(5, 0) } })).data
    assert.ok(full.length > partial.length && partial.length >= 15)
    assert.equal(partial[0], 4)
    for (let i = 0; i < full.length; i += 5) {
        assert.ok(full[i] >= 0 && full[i+1] >= 0 && full[i+2] > 0)
        if (i > 0 && !full[i]) assert.ok(full[i+1] >= full[i-3])
    }
    const help = await doc('signatureHelp', at(9, 24))
    assert.equal(help.activeParameter, 1)
    assert.match(help.signatures[0].label, /show\(value: integer, \.\.\./)
    const hints = await doc('inlayHint', { range: all })
    assert.ok(!hints.some(h => h.kind === 2 && h.position.line === 9))
    const parameter = hints.find(h => h.kind === 2 && h.position.line === 11)
    assert.equal(parameter.label[0].value, 'arg:')
    assert.equal(parameter.label[0].location.uri, uri)
    assert.deepEqual(await request('inlayHint/resolve', parameter), parameter)
    assert.ok(hints.some(h => h.kind === 1 && h.label === ': integer'))
    assert.ok(hints.some(h => h.kind === 1 && h.label === ': functi…' && h.tooltip === 'function'))
    const awaiting = hints.find(h => h.label === 'await')
    assert.deepEqual(awaiting.position, pos(11, 10))
    assert.equal(awaiting.paddingRight, true)
    assert.equal(awaiting.kind, undefined)
    const legacy = await request('$/requestHint', { textDocument, range: all })
    assert.ok(!legacy.some(h => h.text === 'value:'))
    assert.ok(legacy.some(h => h.text === 'arg:'))
    assert.ok(legacy.some(h => h.kind === 1 && h.text === ': functi…'))
    assert.deepEqual(legacy.find(h => h.kind === 0), { text: 'await ', kind: 0, pos: awaiting.position })
    assert.equal((await request('$/psi/view', { uri })).data.name, 'chunk')
    assert.equal((await request('$/psi/select', { uri, position: pos(1, 0) })).data, 16)
    await request('$/status/click', {})
    assert.equal((await doc('prepareRename', at(4, 21))).placeholder, 'value')
    for (const [line, col, count] of [[4, 21, 3], [2, 15, 3], [4, 14, 2], [5, 11, 2]]) {
        const [change] = (await doc('rename', { ...at(line, col), newName: 'changed' })).documentChanges
        assert.equal(change.textDocument.version, 2)
        assert.equal(change.edits.length, count)
    }
    await assert.rejects(doc('rename', { ...at(4, 14), newName: 'end' }), { code: -32602 })
    await assert.rejects(doc('rename', { ...at(2, 15), newName: 'color' }), { code: -32602 })
    assert.equal((await doc('references', { ...at(5, 11), context: { includeDeclaration: false } })).length, 1)
    assert.ok((await doc('documentHighlight', at(5, 11))).length >= 2)
    assert.equal((await doc('typeDefinition', at(2, 8)))[0].range.start.line, 0)
    await doc('declaration', at(12, 12))
    await doc('implementation', at(9, 17))
    const lenses = await doc('codeLens')
    const resolved = await request('codeLens/resolve', lenses[1])
    assert.equal(resolved.command.arguments[2].length, 1)
    assert.equal(resolved.command.command, 'lua.showReferences')
    change('local x = 1  ', 3)
    await assert.rejects(request('codeLens/resolve', lenses[1]), { code: -32801 })
    const trailing = { start: pos(0, 11), end: pos(0, 13) }
    const [quick] = await doc('codeAction', {
        range: trailing, context: { only: ['quickfix'], diagnostics: [{ code: 'trailing-space', range: trailing }] },
    })
    assert.equal(quick.edit.documentChanges[0].edits[0].newText, '')
    assert.equal((await run('removeSpace')).applied, false)
    await assert.rejects(run('unknown'), { code: -32602 })
    for (const [id, command, text, expected] of [
        [4, 'solve', 'a + b or 0', '(b or 0)'], [5, 'jsonToLua', '{"x":123}', '{ x = 123 }'],
    ]) {
        change(text, id)
        const range = { start: pos(0, 0), end: pos(0, text.length) }
        const [action] = await doc('codeAction', { range, context: { only: ['refactor'], diagnostics: [] } })
        assert.equal(action.edit.documentChanges[0].edits[0].newText, expected)
        assert.equal((await run(command, { range })).applied, true)
    }
    assert.equal((await run('autoRequire', { name: 'example', target: folder + '/example.lua' })).applied, true)
    change("local m=require 'example'\nlocal s='example'\nlocal function require(s) end\nrequire 'example'", 6)
    notify('workspace/didRenameFiles', { files: [{ oldUri: folder + '/example.lua', newUri: folder + '/renamed.lua' }] })
    const edit = await waitFor('workspace/applyEdit', p => p.label === '更新模块路径')
    assert.deepEqual(edit.edit.documentChanges[0].edits, [{ newText: 'renamed', range: { start: pos(0, 17), end: pos(0, 24) } }])
    const options = { tabSize: 4, insertSpaces: true }
    const unformatted = 'local  中文=1\r\nlocal   a=2\r\n'
    change(unformatted, 7)
    assert.equal(applyFormatting(unformatted, await doc('formatting', { options })), 'local 中文 = 1\r\nlocal a = 2\r\n')
    const range = { start: pos(1, 0), end: pos(2, 0) }
    assert.equal(applyFormatting(unformatted, await doc('rangeFormatting', { range, options })), 'local  中文=1\r\nlocal a = 2\r\n')
    change('if true then\n', 8)
    assert.equal((await doc('onTypeFormatting', { options, ch: '\n', ...at(1, 0) }))[0].newText, '    ')
    change('local function add(a,b) end\nadd(add(1,2), ', 9)
    assert.equal((await doc('signatureHelp', at(1, 14))).activeParameter, 1)
    await request('$/api/report', { root: 'DemoApi', classes: [{ name: 'Item', fields: [{ name: 'count', typeName: 'integer' }] }] })
    change('---@type Item\nlocal a\nreturn a.count', 10)
    assert.match((await doc('hover', at(2, 11))).contents.value, /integer/)
    await assert.rejects(request('$/api/report', { root: 'bad name', classes: [] }), { code: -32602 })
    change('---@alias MyAlias string\n---@type MyAlias\nlocal x\n---@generic MyAlias\n---@param a MyAlias\nlocal function f(a) return a end', 11)
    assert.equal((await doc('rename', { ...at(0, 12), newName: 'NewAlias' })).documentChanges[0].edits.length, 2)
    change("local m=require 'modules.util'\nreturn SharedGlobal()", 12)
    const references = (await doc('rename', { ...at(1, 10), newName: 'RenamedGlobal' })).documentChanges
    assert.equal(references.length, 2)
    assert.ok(references.some(change => change.textDocument.uri === folder + '/example.lua'))
    notify('workspace/didRenameFiles', { files: [{ oldUri: folder + '/modules', newUri: folder + '/shared' }] })
    const directory = await waitFor('workspace/applyEdit', p => p.label === '更新模块路径')
    assert.equal(directory.edit.documentChanges[0].edits[0].newText, 'shared.util')
    change('local t = {}\nfunction t.f(receiver, x) end\nt:f(1)', 13)
    const method = (await doc('signatureHelp', at(2, 5))).signatures[0]
    assert.equal(method.parameters.length, 1)
    assert.match(method.parameters[0].label, /^x: .+$/)
    assert.ok(method.label.includes('(' + method.parameters[0].label + ')'))
    change('local t = {}\nfunction t:bar(a, b) end\nt.bar(t, 42, 1)', 14)
    assert.equal((await doc('signatureHelp', at(2, 14))).activeParameter, 2)
    change('if true then  end', 15)
    const start = pos(0, 13)
    notify('textDocument/didChange', {
        textDocument: { uri, version: 16 },
        contentChanges: [{ range: { start, end: start }, text: '\n    \n' }],
    })
    const indent = await waitFor('workspace/applyEdit', p => p.label === 'Fix Indent')
    assert.equal(indent.edit.documentChanges[0].edits.length, 2)
    await run('setConfig', { key: 'Lua.window.statusBar', value: false })
    await waitFor('$/status/hide', () => true)
    notify('textDocument/didSave', { textDocument })
    change([
        '---@param path Lua.RequireName',
        'local function include(path) end',
        "include '原目录.子目录.文件名'",
        "local x = require '原目录.子目录.文件名'",
        "local s = '原目录.子目录.文件名'",
    ].join('\n'), 17)
    notify('workspace/didRenameFiles', { files: [{
        oldUri: uriOf(join(root, '原目录')), newUri: uriOf(join(root, '新目录')),
    }] })
    const moved = await waitFor('workspace/applyEdit', p => p.label === '更新模块路径')
    assert.deepEqual(moved.edit.documentChanges[0].edits, [
        { newText: '新目录.子目录.文件名', range: { start: pos(2, 9), end: pos(2, 20) } },
        { newText: '新目录.子目录.文件名', range: { start: pos(3, 19), end: pos(3, 30) } },
    ])
    console.log('editing and private protocols passed')
}
await session('utf-16', 'editing', editing)

for (const encoding of ['utf-8', 'utf-16']) {
    await session(encoding, 'selection', async ({ request, change, textDocument }) => {
        const select = positions => request('textDocument/selectionRange', { textDocument, positions })
        const lines = ['local title = "你好😀example"', 'Object.property = true', 'local f = function () return true end']
        const size = s => encoding === 'utf-8' ? Buffer.byteLength(s) : s.length
        const inside = pos(0, size('local title = "你好😀ex'))
        change(lines.join('\r\n'), 2)
        const rows = await select([pos(1, 10), inside, pos(2, 25), inside])
        assert.equal(rows.length, 4)
        assert.deepEqual(rows[0].range, { start: pos(1, 7), end: pos(1, 15) })
        assert.deepEqual(rows[0].parent.range, { start: pos(1, 0), end: pos(1, 15) })
        assert.deepEqual(rows[1].range, { start: pos(0, 15), end: pos(0, size(lines[0]) - 1) })
        assert.deepEqual(rows[1].parent.range, { start: pos(0, 14), end: pos(0, size(lines[0])) })
        assert.deepEqual(rows[2].range, { start: pos(2, 10), end: pos(2, lines[2].length) })
        assert.deepEqual(rows[3], rows[1])
        change("local t = 'updated'", 3)
        const [updated] = await select([pos(0, 13)])
        assert.deepEqual(updated.range, { start: pos(0, 11), end: pos(0, 18) })
        change('', 4)
        const [empty] = await select([pos(0, 0)])
        assert.deepEqual(empty.range, { start: pos(0, 0), end: pos(0, 0) })
    })
}

await session('utf-16', 'symbols', async ({ request, notify, change, textDocument }) => {
    const search = query => request('workspace/symbol', { query })
    const outline = () => request('textDocument/documentSymbol', { textDocument })
    const lines = [
        '---@alias (local) Demo.Index<T> T',
        '---@enum (key) Demo.Mode',
        'local Mode = { Active = 1 }',
        'local Registry = { nested = { leaf = 1 }, ping = function() end }',
        'function Registry . spaced() end',
        'function Registry:close() end',
        'Registry["note"] = 1',
        'Registry.sub = { ["read"] = function() end }',
        'local A, B = {}, ({ ok = 1 })',
        'Registry[key] = { hidden = 1 }',
        'Registry["one.key"] = 1',
        'Registry["\\x65scaped"] = 1',
    ]
    change(lines.join('\n'), 2)
    const tree = await outline()
    assert.ok(tree.some(s => s.name === 'Registry.spaced'))
    assert.equal(tree.find(s => s.name === 'Demo.Index').kind, 5)
    assert.equal(tree.find(s => s.name === 'Demo.Mode').kind, 10)
    const nested = tree.find(s => s.name === 'Registry').children.find(s => s.name === 'Registry.nested')
    const leaf = nested.children.find(s => s.name === 'Registry.nested.leaf')
    assert.deepEqual(leaf.selectionRange.start, pos(3, lines[3].indexOf('leaf')))
    assert.deepEqual(leaf.selectionRange.end, pos(3, lines[3].indexOf('leaf') + 4))
    assert.deepEqual((await search('registry.NESTED.leaf'))[0].location.range, leaf.selectionRange)
    for (const name of ['Registry.ping', 'Registry.spaced', 'Registry.note', 'Registry.sub.read', 'Registry.escaped', 'Demo.Index', 'Demo.Mode', 'B.ok']) {
        assert.deepEqual((await search(name)).map(s => s.name), [name])
    }
    assert.equal((await search('Registry.close'))[0].name, 'Registry:close')
    assert.equal((await search('Registry["note"]'))[0].name, 'Registry.note')
    assert.equal((await search('Registry.one.key')).length, 0)
    assert.equal((await search('Registry.hidden')).length, 0)
    assert.equal((await search('A.ok')).length, 0)
    assert.equal((await search('Registry.*')).length, 0)

    const many = Array.from({ length: 1050 }, (_, i) => 'Item' + i + ' = 0')
    change([...many, 'Item = 0'].join('\n'), 3)
    assert.equal((await outline()).length, 1051)
    assert.equal((await search('')).length, 200)
    const hits = await search('item')
    assert.equal(hits.length, 1000)
    assert.equal(hits[0].name, 'Item')
    assert.equal(hits[999].name, 'Item998')
    const canceled = search('item')
    notify('$/cancelRequest', { id: canceled.id })
    await assert.rejects(canceled, { code: -32800 })
    assert.deepEqual((await search('item1049')).map(s => s.name), ['Item1049'])
    assert.equal((await search('Registry.ping')).length, 0)
    const comments = async () => (await request('textDocument/foldingRange', { textDocument }))
        .filter(fold => fold.kind === 'comment').map(fold => [fold.startLine, fold.endLine])
    change('---@alias hey table\n---@alias ho string\n---@alias hi integer', 4)
    assert.deepEqual(await comments(), [])
    change([
        '-- First line', '-- Second line',
        '---@alias A string',
        '---@alias B', '---| "one"', '---| "two"',
        '---@alias C integer',
        '---@alias D', '---| "a"', '---| "b"',
        '---@param x D', '---@return integer',
        'local function convert(x) return 1 end',
        '-- one', '', '-- two',
    ].join('\r\n'), 5)
    assert.deepEqual(await comments(), [[0, 1], [3, 5], [7, 9], [10, 11]])
    const head = ['--[[ API', '- Description', '--]]', 'function f() -- Used by me']
    change([...head, '    -- More detail', '    return 1', 'end'].join('\r\n'), 6)
    assert.deepEqual(await comments(), [[0, 2]])
    const folds = await request('textDocument/foldingRange', { textDocument })
    assert.ok(folds.some(fold => fold.startLine === 3 && fold.endLine === 6))
    change([...head, '    -- First', '    -- Second', '    return 1', 'end'].join('\n'), 7)
    assert.deepEqual(await comments(), [[0, 2], [4, 5]])
    console.log('qualified document symbols and bounded workspace searches passed')
})

await session('utf-16', 'failure', async ({ request }) => {
    assert.equal((await request('workspace/symbol', { query: 'SharedGlobal' })).length, 1)
    await assert.rejects(request('textDocument/hover', {}), { code: -32602 })
})


for (const encoding of ['utf-8', 'utf-16']) {
    await session(encoding, 'annotation-tokens', async ({ request, notify, change, textDocument, legend }) => {
        const lines = [
            '---@class (shape) Point', '---@field (readonly) x number', '---@field (get) name string',
            '---@field (set) name string', '---@version demo >=1.2.3', '---@alias Box<T> T',
            '---@overload fun<T>(value: T, ...: string): T', 'local function test() end',
            'local a = "中文😀" ---@type string',
            '---@alias Mode', '--- 说明文字比候选本身更长 😀', '---|> "r"', '---| "w" 写入',
            '--- @param x number', '---@',
            '--[[@@@alias Wrapped<T>',
            '@value',
            'local function shadow(T, lua)',
            '    return T, lua',
            'end',
            'return T or lua.value(1)',
            '@hover',
            'return lua.text or T',
            ']]',
            'local outside = T or lua',
            '---@meta app.clock # 时钟😀',
            '---@meta app.clock#clock',
            '---@meta _\t仅声明',
            '---@meta # no module',
            '---@meta',
            '---@meta app.clock',
            '---@meta lib.name -- description',
            '---@meta -- no name',
            '---@meta @see Other',
            '---@meta app.clock   ',
        ]
        change(lines.join('\n'), 2)
        const tokens = async (range, target = textDocument, sourceLines = lines) => {
            const method = 'textDocument/semanticTokens/' + (range ? 'range' : 'full')
            const { data } = await request(method, { textDocument: target, range })
            const result = []
            let line = 0, start = 0, end = 0
            for (let i = 0; i < data.length; i += 5) {
                line += data[i]
                start = (data[i] ? 0 : start) + data[i + 1]
                assert.ok(data[i] || start >= end)
                end = start + data[i + 2]
                const source = encoding === 'utf-8' ? Buffer.from(sourceLines[line]) : sourceLines[line]
                result.push([line, source.slice(start, end).toString(), legend.tokenTypes[data[i + 3]], data[i + 4]])
            }
            return result
        }
        const full = await tokens()
        const documentation = 1 << legend.tokenModifiers.indexOf('documentation')
        const global = 1 << legend.tokenModifiers.indexOf('global')
        for (const [line, word, kind, mod = 0] of [
            [0, '---', 'comment'], [0, '@class', 'keyword', documentation],
            [0, 'shape', 'keyword'], [0, 'Point', 'class', 1],
            [1, 'readonly', 'keyword'], [1, 'x', 'property', 1], [2, 'get', 'keyword'], [3, 'set', 'keyword'],
            [4, '@version', 'keyword', documentation], [4, 'demo', 'type'], [4, '>=', 'operator'], [4, '1.2.3', 'number'],
            [5, 'Box', 'class', 1], [6, 'T', 'typeParameter', 1], [6, 'value', 'parameter', 1],
            [6, '...', 'operator'], [8, '@type', 'keyword', documentation], [8, 'string', 'type'],
            [13, '--- ', 'comment'], [13, '@param', 'keyword', documentation],
            [14, '---', 'comment'], [14, '@', 'keyword', documentation],
            [15, 'T', 'typeParameter', 1], [18, 'T', 'parameter'], [18, 'lua', 'parameter'],
            [20, 'T', 'typeParameter'], [20, 'lua', 'variable'],
            [22, 'T', 'variable', global], [22, 'lua', 'variable'],
            [24, 'T', 'variable', global], [24, 'lua', 'variable', global],
        ]) {
            assert.ok(full.some(t => t[0] === line && t[1] === word && t[2] === kind && t[3] === mod),
                word + ' missing from ' + JSON.stringify(full))
        }
        const meta = full.filter(([line, word]) => line >= 25 && line <= 34 && word !== '---' && word !== '@meta')
        assert.deepEqual(meta, [
            [25, 'app.clock', 'namespace', 0], [25, '# 时钟😀', 'comment', 0],
            [26, 'app.clock', 'namespace', 0], [26, '#clock', 'comment', 0],
            [27, '_', 'namespace', 0], [27, '仅声明', 'comment', 0],
            [28, '# no module', 'comment', 0],
            [30, 'app.clock', 'namespace', 0],
            [31, 'lib.name', 'namespace', 0], [31, '-- description', 'comment', 0],
            [32, '-- no name', 'comment', 0], [33, '@see Other', 'comment', 0],
            [34, 'app.clock', 'namespace', 0],
        ])
        assert.deepEqual(await tokens({ start: pos(25, 9), end: pos(25, 18) }), [meta[0]])
        const metaTail = { start: pos(25, 19), end: pos(26, 0) }
        assert.deepEqual(await tokens(metaTail), [meta[1]])
        const choices = full.filter(t => t[0] >= 10 && t[0] < 13)
        assert.ok(choices.some(t => t[0] === 10 && t[2] === 'comment' && t[1].includes('😀')))
        assert.ok(choices.some(t => t[0] === 11 && t[1] === '"r"' && t[2] === 'string'))
        assert.ok(choices.some(t => t[0] === 12 && t[1] === '写入' && t[2] === 'comment'))
        assert.deepEqual(await tokens({ start: pos(10, 0), end: pos(13, 0) }), choices)
        assert.deepEqual(await tokens({ start: pos(0, 3), end: pos(0, 9) }), [[0, '@class', 'keyword', documentation]])
        assert.deepEqual(await tokens({ start: pos(0, 4), end: pos(0, 9) }), [])
        assert.deepEqual(await tokens({ start: pos(20, 0), end: pos(21, 0) }), full.filter(t => t[0] === 20))
        const range = { start: pos(1, 0), end: pos(7, 0) }
        assert.deepEqual(await tokens(range), full.filter(t => t[0] >= 1 && t[0] < 7))
        assert.deepEqual(await tokens({ start: pos(4, lines[4].indexOf('1.2.3')), end: pos(5, 0) }), [[4, '1.2.3', 'number', 0]])
        notify('workspace/didChangeConfiguration', { settings: { Lua: { semantic: { annotation: false } } } })
        await request('workspace/symbol', { query: 'test' })
        assert.deepEqual(await tokens(range), [])
        assert.deepEqual(await tokens({ start: pos(25, 0), end: pos(26, 0) }), [])

        const sample = [
            'local f = function(arg) return arg end',
            'f(1)',
            'print(f)',
            'local t = { field = f, direct = function() end, size = 1, nested = { call = f } }',
            'function t:run() return self.field end',
            'local method = t.run',
            'method(t)',
            'CustomGlobal = f',
            'print(CustomGlobal, _ENV)',
            'local constant <const> = 42',
            'local resource <close> = nil',
            'print(constant, resource)',
            '---@class Point',
            'local Point = {}',
            '---@type fun(): boolean',
            'local callback',
            'print(callback)',
            'local changing = f',
            'changing = 1',
            'print(changing)',
            '---@alias Box<T> { item: T }',
            '---@alias Mode "open" | "closed"',
            '---@diagnostic disable-next-line: unused-local',
            'local unused',
            '---@operator add(number): Point',
            '---@module "example"',
            'local loaded',
            'if true and not false then print("中😀\\n") else print(3.2) end',
            'for i = 1, 2 do print(i + 1) end',
            'for k in pairs(t) do print(k) end',
            '::again:: goto again',
            '--[[@@@function loadSkill()',
            'local offset = 1',
            'return offset',
            ']]',
            '--[[local hidden = 3]]',
            'local after = 1',
            '---@type function',
            'local bare',
            '---@alias Callback fun(): integer',
            '---@type Callback | false',
            'local aliased',
            'local fromFile = SharedGlobal',
            'local bad = "中文😀\\q"',
            'local incomplete < > = 1',
            '---@class Container<T>: Point',
            '---@field values T',
            'local Container = {}',
            '---@type async fun(v: self): number # text',
            'local asyncCallback',
            'global function runIt() end',
            'local obj = { run = f }',
            'local ref = obj?.run',
            'obj?:run()',
            'obj.value += 1',
            'repeat obj.value = 1 until true',
            '-- 中文😀',
            '--[[@@@alias Label string',
            '@hover',
            'local found = lua.findModules(lua.text)',
            'return found',
            '@completion',
            'local choices = lua.completeModules(lua.prefix)',
            'return choices',
            ']]',
            '--[[@@@function named(x: integer): integer',
            'return x',
            ']]',
            'local foo = [[--[[@@@function hidden()',
            'return 2',
            ']]',
            'local shadow = print',
            'local print = 1',
            'local x = print',
            'local _ENV = { test = 1 }',
            'local y = test',
            '---@cast y +string',
            'local multi = 3 - -- comment',
            '    1',
            'local function functionName() end',
            'function functionOther() end',
            '---@type (fun(): integer) | false',
            'local optional',
            'local handlers = { maybe = optional, plain = false }',
            'local unfinished = { pending = }',
        ]
        lines.splice(0, lines.length, ...sample)
        change(lines.join('\n'), 3)
        const configure = async semantic => {
            notify('workspace/didChangeConfiguration', { settings: { Lua: { semantic } } })
            await request('workspace/symbol', { query: 'Point' })
        }
        await configure({ keyword: true, annotation: true })
        const colored = await tokens()
        const expect = (line, word, type, modifier) => {
            const item = colored.find(t => t[0] === line && t[1] === word && t[2] === type)
            assert.ok(item, JSON.stringify({ line, word, type, actual: colored.filter(t => t[0] === line) }))
            if (modifier) {
                const bit = legend.tokenModifiers.indexOf(modifier)
                assert.ok(bit >= 0 && (item[3] & (1 << bit)), word + ' missing ' + modifier)
            }
        }
        expect(0, 'f', 'function', 'declaration')
        expect(0, 'arg', 'parameter', 'declaration')
        expect(1, 'f', 'function')
        expect(2, 'f', 'function')
        for (const name of ['field', 'direct', 'call']) expect(3, name, 'method', 'declaration')
        for (const name of ['size', 'nested']) expect(3, name, 'property', 'declaration')
        expect(83, 'maybe', 'method', 'declaration')
        expect(83, 'plain', 'property', 'declaration')
        expect(84, 'pending', 'property', 'declaration')
        expect(2, 'print', 'function', 'defaultLibrary')
        expect(4, 'self', 'variable', 'definition')
        expect(4, 'run', 'method', 'declaration')
        expect(5, 'run', 'method')
        expect(5, 'method', 'function', 'declaration')
        expect(7, 'CustomGlobal', 'function', 'global')
        expect(8, 'CustomGlobal', 'function', 'global')
        expect(8, '_ENV', 'variable', 'readonly')
        expect(9, 'constant', 'variable', 'readonly')
        expect(11, 'constant', 'variable', 'readonly')
        expect(11, 'resource', 'variable', 'abstract')
        expect(13, 'Point', 'class')
        expect(16, 'callback', 'function')
        expect(17, 'changing', 'function')
        expect(18, 'changing', 'variable', 'modification')
        expect(19, 'changing', 'variable')
        expect(20, 'T', 'typeParameter', 'declaration')
        expect(20, 'T', 'type', 'modification')
        expect(21, '"open"', 'string', 'static')
        expect(22, '@diagnostic', 'keyword', 'documentation')
        expect(22, 'disable-next-line', 'keyword')
        expect(22, 'unused-local', 'event', 'static')
        expect(24, 'add', 'operator')
        expect(25, '"example"', 'string', 'defaultLibrary')
        expect(0, 'local', 'keyword', 'declaration')
        expect(0, 'function', 'keyword')
        expect(9, 'const', 'typeParameter')
        expect(10, 'nil', 'keyword', 'readonly')
        expect(27, 'and', 'operator')
        expect(27, 'not', 'operator')
        expect(27, 'false', 'keyword', 'readonly')
        expect(27, '\\n', 'string', 'modification')
        expect(27, '3.2', 'number')
        for (const word of ['if', 'then', 'else', 'end']) expect(27, word, 'keyword')
        expect(28, 'for', 'keyword')
        expect(28, '1', 'number', 'static')
        expect(28, '+', 'operator')
        expect(29, 'in', 'keyword')
        expect(30, 'again', 'struct', 'declaration')
        expect(31, 'loadSkill', 'function', 'declaration')
        expect(32, 'offset', 'variable', 'declaration')
        expect(33, 'offset', 'variable')
        expect(33, 'return', 'keyword')
        assert.ok(!colored.some(t => t[0] === 35 && t[1] === 'hidden'))
        expect(36, 'after', 'variable', 'declaration')
        expect(38, 'bare', 'function')
        expect(41, 'aliased', 'function')
        expect(42, 'SharedGlobal', 'function', 'global')
        expect(42, 'fromFile', 'function')
        expect(43, '\\q', 'string', 'deprecated')
        expect(44, 'incomplete', 'variable')
        expect(45, 'Point', 'class')
        expect(46, 'T', 'type', 'modification')
        expect(48, 'async', 'keyword', 'async')
        expect(48, 'self', 'type', 'readonly')
        expect(48, 'text', 'comment')
        expect(50, 'global', 'keyword', 'declaration')
        expect(50, 'runIt', 'function', 'global')
        expect(52, 'run', 'method')
        expect(53, 'run', 'method')
        expect(54, 'value', 'property', 'modification')
        expect(55, 'until', 'keyword')
        expect(56, '-- 中文😀', 'comment')
        expect(59, 'found', 'variable', 'declaration')
        expect(60, 'found', 'variable')
        expect(62, 'choices', 'variable', 'declaration')
        expect(63, 'choices', 'variable')
        expect(65, 'x', 'parameter', 'declaration')
        expect(66, 'x', 'parameter')
        expect(69, 'return 2', 'string')
        expect(71, 'print', 'function', 'defaultLibrary')
        expect(73, 'print', 'variable')
        expect(75, 'test', 'variable')
        expect(76, 'y', 'variable')
        expect(77, '-', 'operator')
        expect(79, 'functionName', 'function', 'declaration')
        expect(80, 'functionOther', 'function', 'declaration')
        for (const line of [59, 62]) {
            assert.ok(colored.some(t => t[0] === line && t[1] === 'lua' && t[2] === 'variable' && t[3] === 0))
        }
        assert.equal(colored.filter(t => t[0] === 79 && t[1] === 'function').length, 1)
        for (const i of [73, 75]) {
            const libraryOrGlobal = (1 << legend.tokenModifiers.indexOf('defaultLibrary')) | (1 << legend.tokenModifiers.indexOf('global'))
            assert.ok(colored.every(t => t[0] !== i || !(t[3] & libraryOrGlobal)))
        }
        for (const [a, b] of [[3, 11], [20, 24], [27, 30], [32, 34], [59, 64], [66, 67], [69, 71]]) {
            assert.deepEqual(await tokens({start: pos(a, 0), end: pos(b, 0)}), colored.filter(t => a <= t[0] && t[0] < b))
        }
        await configure({ variable: false, keyword: false, annotation: true })
        const annotations = await tokens()
        assert.ok(annotations.some(t => t[1] === 'unused-local'))
        assert.ok(!annotations.some(t => t[1] === 'offset' || t[1] === 'f' || t[1] === 'else'))
        await configure({ variable: true, annotation: true, keyword: false })
        const example = textDocument.uri.replace(/disk\.lua$/, 'example.lua')
        notify('textDocument/didOpen', { textDocument: { uri: example, languageId: 'lua', version: 1, text: 'SharedGlobal = 1' } })
        await request('textDocument/documentSymbol', { textDocument: { uri: example } })
        const refreshed = await tokens({ start: pos(42, 0), end: pos(43, 0) })
        assert.equal(refreshed.find(t => t[1] === 'fromFile')?.[2], 'variable')
        notify('textDocument/didClose', { textDocument: { uri: example } })
        const large = 'do local cb = function() end cb() end\n'.repeat(500)
        change(large, 4)
        await request('textDocument/foldingRange', { textDocument })
        const canceled = request('textDocument/semanticTokens/full', { textDocument })
        notify('$/cancelRequest', { id: canceled.id })
        await assert.rejects(canceled, { code: -32800 })
        const pending = request('textDocument/semanticTokens/full', { textDocument })
        change('local replaced = 1', 5)
        const stale = await pending
        assert.ok(!stale || !stale.data.length)
        lines.splice(0, lines.length, 'local replaced = 1')
        assert.deepEqual(await tokens(), [[0, 'replaced', 'variable', 1]])

        lines.splice(0, lines.length, '---@type Is<string, number>', 'local x')
        change(lines.join('\n'), 6)
        const [definition] = await request('textDocument/definition', { textDocument, position: pos(0, 10) })
        const builtin = { uri: definition.targetUri }
        assert.match(builtin.uri, /\/tools\.lua$/)
        const text = readFileSync(new URL(builtin.uri), 'utf8')
        const builtinLines = text.split(/\r?\n/)
        const builtinTokens = range => tokens(range, builtin, builtinLines)
        notify('textDocument/didOpen', { textDocument: { ...builtin, languageId: 'lua', version: 1, text } })
        const position = definition.targetSelectionRange.start
        const aliasRange = { start: pos(position.line, 0), end: pos(position.line + 1, 0) }
        const alias = await builtinTokens(aliasRange)
        assert.ok(alias.some(t => t[1] === '@alias' && t[2] === 'keyword' && t[3] === documentation))
        assert.ok(alias.some(t => t[1] === 'Is' && t[2] === 'class'))
        const builtinFull = await builtinTokens()
        assert.deepEqual(alias, builtinFull.filter(t => t[0] === position.line))
        const sliceHeader = builtinLines.findIndex(line => line.includes(' Slice<T:'))
        assert.ok(sliceHeader >= 0)
        const sliceEnd = builtinLines.indexOf(']]', sliceHeader)
        const slice = builtinFull.filter(t => t[0] > sliceHeader && t[0] < sliceEnd)
        for (const name of ['T', 'Start', 'End']) {
            assert.ok(slice.some(t => t[1] === name && t[2] === 'typeParameter' && t[3] === 0), name)
        }
        assert.ok(slice.some(t => t[1] === 'lua' && t[2] === 'variable' && t[3] === 0))
        const line = builtinLines.findIndex((s, i) => i > sliceHeader && i < sliceEnd && s.includes('T:slice('))
        assert.ok(line > sliceHeader)
        const query = (method, token, shift = 0, row = line) => {
            const start = builtinLines[row].indexOf(token)
            assert.ok(start >= 0, token)
            return request('textDocument/' + method, { textDocument: builtin, position: pos(row, start + shift) })
        }
        const convert = builtinLines.findIndex((s, i) => i > sliceHeader && i < sliceEnd && s.includes('math.tointeger'))
        const integer = await query('hover', 'tointeger', 2, convert)
        assert.match(integer.contents.value, /math\.tointeger\(x: any\)[\s\S]*integer/)
        const conversion = await query('signatureHelp', 'Start:literal', 0, convert)
        assert.ok(conversion.signatures[0].documentation)
        const partial = builtinLines.findIndex(s => s.includes(' Partial<T:'))
        const loop = builtinLines.findIndex((s, i) => i > partial && s.includes('for field in T:fields()'))
        assert.ok(partial > 0 && loop > partial)
        for (const row of [loop, loop + 1]) {
            const hover = await query('hover', 'field', 2, row)
            assert.match(hover.contents.value, /field: Field[\s\S]*optional: function/)
        }
        const [field] = await query('definition', 'field', 1, loop + 1)
        assert.equal(field.targetUri, builtin.uri)
        assert.deepEqual(field.targetSelectionRange.start, pos(loop, builtinLines[loop].indexOf('field')))
        assert.match((await query('hover', 'lua.type')).contents.value, /lua: AliasValue[\s\S]*type: function/)
        assert.match((await query('hover', 'T:slice')).contents.value, /T: Node[\s\S]*slice: function/)
        const [parameter] = await query('definition', 'T:slice')
        assert.equal(parameter.targetUri, builtin.uri)
        assert.equal(parameter.targetSelectionRange.start.line, sliceHeader)
        for (const [name, pattern] of [['slice', /first: integer/], ['type', /name: string/]]) {
            const hover = (await query('hover', name)).contents.value
            const results = await query('completion', name)
            const item = (results.items ?? results).find(item => item.label === name)
            assert.match(item.detail, pattern)
            const note = item.documentation.value ?? item.documentation
            assert.ok(note && hover.includes(note))
            const [link] = await query('definition', name)
            assert.match(link.targetUri, /^file:/)
            const source = readFileSync(new URL(link.targetUri), 'utf8').split(/\r?\n/)
            const { start, end } = link.targetSelectionRange
            assert.equal(source[start.line].slice(start.character, end.character), name)
            assert.ok(source[start.line].startsWith('function '))
        }
        const help = await query('signatureHelp', 'last)')
        assert.equal(help.activeParameter, 1)
        assert.match(help.signatures[0].label, /last\?: integer/)
        assert.ok(help.signatures[0].documentation)
        assert.ok(builtinFull.some(t => t[2] === 'variable'))
        assert.ok(!builtinFull.some(t => t[1] === 'return' && t[2] === 'keyword'))
        await configure({ variable: false, annotation: false, keyword: true })
        assert.deepEqual(await builtinTokens(aliasRange), [])
        const keywords = await builtinTokens()
        assert.ok(keywords.some(t => t[1] === 'return' && t[2] === 'keyword'))
        assert.ok(!keywords.some(t => t[2] === 'variable'))
        await configure({ enable: false })
        assert.deepEqual(await tokens(), [])
        assert.deepEqual(await builtinTokens(), [])
        notify('textDocument/didClose', { textDocument: builtin })
    })
}

await session('utf-16', 'links', async ({ request, folder, change, textDocument }) => {
    await request('workspace/symbol', { query: 'OpenGame' })
    const api = folder + '/api.lua'
    const player = folder + '/player.lua'
    const prefix = '---[登录😀](lua://'
    change('local function helper() end\nOpenGame()', 2)
    const hover = await request('textDocument/hover', { textDocument, position: pos(1, 2) })
    assert.ok(hover.contents.value.includes('[登录😀](' + player + '#3)'), hover.contents.value)
    assert.ok(hover.contents.value.includes('[内部](' + api + '#1)'), hover.contents.value)
    const [link] = await request('textDocument/definition', {
        textDocument: { uri: api }, position: pos(1, prefix.length + 9),
    })
    assert.equal(link.targetUri, player)
    assert.deepEqual(link.targetSelectionRange.start, pos(2, 16))
    assert.deepEqual(link.originSelectionRange.start, pos(1, prefix.length))
    for (const [index, part] of ['', 'Player.', 'Player.lo'].entries()) {
        change(prefix + part, index + 3)
        const position = pos(0, prefix.length + part.length)
        const context = part ? { triggerKind: 1 } : { triggerKind: 2, triggerCharacter: '/' }
        const results = await request('textDocument/completion', { textDocument, position, context })
        const label = part ? 'Player.login' : 'Player'
        const item = (results.items ?? results).find(i => i.label === label)
        assert.ok(item)
        assert.equal(item.textEdit.newText, label)
        assert.deepEqual(item.textEdit.range, { start: pos(0, prefix.length), end: position })
    }
    const context = { triggerKind: 2, triggerCharacter: '/' }
    const path = "dofile('modules/"
    change(path + "')", 6)
    const files = await request('textDocument/completion', { textDocument, position: pos(0, path.length), context })
    assert.ok((files.items ?? files).some(item => item.label === 'modules/util.lua'))
    change('return 42 /', 7)
    const division = await request('textDocument/completion', { textDocument, position: pos(0, 11), context })
    assert.deepEqual(division?.items ?? division ?? [], [])
})

await session('utf-16', 'compound-assignment', async ({ request, notify, change, textDocument }) => {
    notify('workspace/didChangeConfiguration', { settings: { Lua: { runtime: { nonstandardSymbol: ['+='] } } } })
    await request('workspace/symbol', { query: 'test' })
    change('local n = 1\nn += 2\nreturn n', 2)
    const [link] = await request('textDocument/definition', { textDocument, position: pos(1, 0) })
    assert.deepEqual(link.targetSelectionRange.start, pos(0, 6))
    const hover = async () => (await request('textDocument/hover', { textDocument, position: pos(2, 7) })).contents.value
    assert.match(await hover(), /\b3\b/)
    change('local n = 1\nn += 4\nreturn n', 3)
    assert.match(await hover(), /\b5\b/)
})

await session('utf-16', 'array-index', async ({ request, change, textDocument }) => {
    const receiver = 'context.snippets[ft]'
    const code = receiver + '[#]'
    for (const [version, tail] of [[2, ''], [3, ' = item']]) {
        change('local context = {}\ncontext.snippets = {}\n' + code + tail, version)
        const position = pos(2, code.length - 1)
        const context = { triggerKind: 2, triggerCharacter: '#' }
        const result = await request('textDocument/completion', { textDocument, position, context })
        const label = '#' + receiver + '+1]'
        const item = (result?.items ?? result ?? []).find(item => item.label === label)
        assert.equal(item?.kind, 15)
        assert.deepEqual(item.textEdit.range, { start: pos(2, code.length - 2), end: pos(2, code.length) })
        assert.equal(item.textEdit.newText, label + (tail ? '' : ' = '))
    }
})

await session('utf-16', 'callback-keyword', async ({ request, change, textDocument }) => {
    const head = '---@param cb fun(text: string)\nlocal function use(cb) end\n'
    let version = 1
    const complete = async (word, rest = '') => {
        change(head + 'use(' + word + rest + ')\n', ++version)
        const position = pos(2, 4 + word.length)
        const result = await request('textDocument/completion', { textDocument, position })
        return (result?.items ?? result ?? []).find(item => item.label === 'fun(text: string)')
    }
    for (const word of ['', 'fun', 'func', 'functio', 'function']) {
        const item = await complete(word)
        assert.equal(item?.filterText, 'function')
        assert.deepEqual(item.textEdit.range, { start: pos(2, 4), end: pos(2, 4 + word.length) })
        assert.equal(item.textEdit.newText, 'function (${1:text})\n\t$0\nend')
    }
    assert.equal(await complete('function', '(text) end'), undefined)
    assert.equal(await complete('funcs'), undefined)
})

await session('utf-16', 'callback', async ({ request, notify, change, textDocument }) => {
    const doc = (method, position) => request('textDocument/' + method, { textDocument, position })
    const first = "---@overload fun(tag: 'a', cb: fun(e: { id: integer, age: number }))"
    const second = "---@overload fun(tag: 'b', cb: fun(e: { id: string, text: string }))"
    change([
        first, second, 'local function on(...) end',
        '---@param n integer', 'local function take(n) end',
        "on('a', function(e)", '    take(e.id)', 'end',
    ].join('\n'), 2)
    const check = async (version, tag) => {
        if (version > 2) {
            notify('textDocument/didChange', {
                textDocument: { ...textDocument, version },
                contentChanges: [{ range: { start: pos(5, 4), end: pos(5, 5) }, text: tag }],
            })
        }
        const numeric = tag === 'a'
        const diagnostics = async () => {
            const { items } = await doc('diagnostic')
            assert.deepEqual(items.filter(i => i.code === 'type-param-mismatch').map(i => i.range.start),
                numeric ? [] : [pos(6, 9)])
        }
        if (!numeric) await diagnostics()
        const at = pos(6, 11)
        const hover = await doc('hover', at)
        assert.match(hover.contents.value, numeric ? /integer/ : /string/)
        const [definition] = await doc('definition', at)
        assert.deepEqual(definition.targetSelectionRange.start,
            numeric ? pos(0, first.indexOf('id:')) : pos(1, second.indexOf('id:')))
        const result = await doc('completion', at)
        const labels = (result.items ?? result).map(item => item.label)
        assert.ok(labels.includes('id'))
        assert.ok(labels.includes(numeric ? 'age' : 'text'))
        assert.ok(!labels.includes(numeric ? 'text' : 'age'))
        if (numeric) await diagnostics()
    }
    await check(2, 'a')
    await check(3, 'b')
    await check(4, 'a')

    const method = [
        '---@class Parent', '---@field id integer', 'local Parent = {}',
        '---@generic T', '---@param self T', '---@param callback fun(value: T)',
        '---@param n integer', '---@return T', 'function Parent:work(callback, n) end',
        '---@class Child: Parent', '---@field flag boolean', 'local Child = {}',
    ]
    for (const [index, owner] of ['Child', 'Parent', 'Child'].entries()) {
        const call = 'local result = ' + owner + ':work(function(input)'
        change([...method, call, '    return input.id', 'end, 1)', 'return result'].join('\n'), 5 + index)
        const hover = async position => (await doc('hover', position)).contents.value
        assert.ok((await hover(pos(12, call.indexOf('input')))).includes('input: ' + owner))
        assert.ok((await hover(pos(15, 7))).includes('result: ' + owner))
        const at = pos(13, 17)
        const completion = await doc('completion', at)
        const fields = (completion.items ?? completion).map(item => item.label)
        assert.ok(fields.includes('id'))
        assert.equal(fields.includes('flag'), owner === 'Child')
        const [definition] = await doc('definition', at)
        assert.deepEqual(definition.targetSelectionRange.start, pos(1, 10))
        const help = await doc('signatureHelp', pos(14, 5))
        assert.equal(help.activeParameter, 1)
        assert.equal(help.signatures[0].parameters.length, 2)
        assert.ok(help.signatures[0].label.includes('-> ' + owner))
        assert.deepEqual((await doc('diagnostic')).items.filter(item => item.code.startsWith('type-')), [])
    }
})

for (const encoding of ['utf-8', 'utf-16']) {
    await session(encoding, 'format-edits', async ({ request, change, textDocument }) => {
        const options = { insertSpaces: true, tabSize: 4 }
        const format = range => request(range ? 'textDocument/rangeFormatting' : 'textDocument/formatting', {
            textDocument, options, range
        })
        const chinese = "local s = '🐈中文'"
        const start = encoding === 'utf-8' ? Buffer.byteLength(chinese) : chinese.length
        const text = chinese + "..'a'\r\n-- keep this range\r\nprint(s)\r\nlocal b=2\r\n"
        change(text, 2)
        const edits = await format()
        assert.deepEqual(edits, [
            { range: { start: pos(0, start), end: pos(0, start + 2) }, newText: ' .. ' },
            { range: { start: pos(3, 7), end: pos(3, 8) }, newText: ' = ' }
        ])
        change('local h=1\nlocal n=2\n-- keep\nlocal x=3\nlocal t=4\n', 3)
        const range = { start: pos(1, 0), end: pos(4, 0) }
        assert.deepEqual(await format(range), [
            { range: { start: pos(1, 7), end: pos(1, 8) }, newText: ' = ' },
            { range: { start: pos(3, 7), end: pos(3, 8) }, newText: ' = ' }
        ])
    })
}

await session('utf-16', 'index-indent', async ({ change, request, textDocument }) => {
    let version = 1
    const format = async (text, insertSpaces = true, tabSize = 4) => {
        change(text, ++version)
        const edits = await request('textDocument/formatting', { textDocument, options: { insertSpaces, tabSize } })
        return applyFormatting(text, edits)
    }
    const source = 'local v = t[\nkey(1)\n]\n'
    const expected = 'local v = t[\n    key(1)\n]\n'
    assert.equal(await format(source), expected)
    assert.equal(await format(expected), null)
    assert.equal(await format(source, false, 2), 'local v = t[\n\tkey(1)\n]\n')
    const nested = 'local v = t[\n  keys[\n    id\n  ]\n]\n'
    assert.equal(await format(nested.replaceAll('  ', ''), true, 2), nested)
    assert.equal(await format(nested, true, 2), null)
    assert.equal(await format('local v = t[key(1)].other\n'), null)
})

await session('utf-16', 'on-type-indent', async ({ request, notify, change, textDocument, root }) => {
    let version = 1
    const format = async (insertSpaces, tabSize, code = 'if true then\n\tprint(1)\n\nend') => {
        change(code, ++version)
        const edits = await request('textDocument/onTypeFormatting', {
            textDocument, ch: '\n', position: pos(2, 0), options: { insertSpaces, tabSize },
        })
        return edits?.[0].newText
    }
    const configure = async Lua => {
        notify('workspace/didChangeConfiguration', { settings: { Lua } })
        await request('workspace/symbol', { query: 'test' })
    }
    assert.equal(await format(false, 2), '\tprint(1)\n')
    assert.equal(await format(true, 2), '  print(1)\n')
    assert.equal(await format(true, 4), '    print(1)\n')
    const field = 'local a = {\n\tfoo = 42\n\n}\n'
    assert.equal(await format(false, 2, field), '\tfoo = 42,\n')
    await configure({ typeFormat: { config: { auto_complete_table_sep: 'false' } } })
    assert.equal(await format(false, 2, field), '\tfoo = 42\n')
    assert.equal(await format(false, 2), '\tprint(1)\n')
    assert.equal(await format(true, 6), '      print(1)\n')
    await configure({ typeFormat: { config: { format_line: 'false' } } })
    assert.equal(await format(false, 2), undefined)
    await configure({ format: { enable: false } })
    assert.equal(await format(true, 2), undefined)
    await configure({ format: { defaultConfig: { indent_style: 'tab' } } })
    assert.equal(await format(true, 2), '  print(1)\n')
    await configure({})
    assert.equal(await format(true, 2), '  print(1)\n')
    writeFileSync(join(root, '.editorconfig'), 'root=true\n[*.lua]\nindent_style = tab\ntab_width = 2\n')
    assert.equal(await format(true, 2), '  print(1)\n')
    unlinkSync(join(root, '.editorconfig'))
    assert.equal(await format(true, 2), '  print(1)\n')
})

await session('utf-16', 'luajit-extensions', async ({ request, notify, change: update, textDocument }) => {
    let source
    const change = (text, version) => {
        source = text
        update(text, version)
    }
    const configure = async runtime => {
        notify('workspace/didChangeConfiguration', { settings: { Lua: { runtime } } })
        await request('workspace/symbol', { query: 'test' })
    }
    const diagnostics = async () => (await request('textDocument/diagnostic', { textDocument })).items
        .filter(item => item.code.startsWith('syntax-'))
    change('const n = 1_024\nlocal result = n ~>> 1\nreturn result', 2)
    await configure({ version: 'LuaJIT' })
    assert.ok((await diagnostics()).length)
    await configure({ version: 'LuaJIT', enableLuaJITExtensions: true })
    assert.deepEqual(await diagnostics(), [])
    const [link] = await request('textDocument/definition', { textDocument, position: pos(1, 15) })
    assert.deepEqual(link.targetSelectionRange.start, pos(0, 6))
    const hover = await request('textDocument/hover', { textDocument, position: pos(2, 7) })
    assert.match(hover.contents.value, /\b512\b/)
    await configure({ version: 'LuaJIT', enableLuaJITExtensions: false })
    assert.ok((await diagnostics()).length)
    change([
        '---@param value string|cdata|userdata',
        'local function inspect(value)',
        "    if type(value) == 'string' then return value end",
        "    if type(value) == 'cdata' then return value end",
        '    return value',
        'end',
    ].join('\n'), 3)
    for (const [line, column, expected] of [[2, 43, 'string'], [3, 42, 'cdata'], [4, 11, 'userdata']]) {
        const info = await request('textDocument/hover', { textDocument, position: pos(line, column) })
        assert.equal(info.contents.value.match(/value: ([^\r\n]+)/)?.[1], expected, info.contents.value)
    }
    change('return 1_024', 4)
    assert.ok((await diagnostics()).length)
    await configure({ version: 'Lua 5.4', nonstandardSymbol: ['number_underscore'] })
    assert.deepEqual(await diagnostics(), [])

    change('local obj = false\nlocal a = obj?.id\nlocal b = obj.id', 5)
    await configure({ optionalChainMode: 'falsy' })
    assert.ok((await diagnostics()).some(item => item.code === 'syntax-nonstandard-symbol'))
    for (const [optionalChainMode, expected] of [[undefined, [1, 2]], ['falsy', [2]], ['nil', [1, 2]]]) {
        await configure({ nonstandardSymbol: ['?.'], optionalChainMode })
        const { items } = await request('textDocument/diagnostic', { textDocument })
        assert.ok(!items.some(item => item.code.startsWith('syntax-')))
        assert.deepEqual(items.filter(item => item.code === 'type-not-indexable')
            .map(item => item.range.start.line), expected)
    }

    const options = { tabSize: 2, insertSpaces: true }
    const format = async (method = 'formatting', params = {}) => {
        const edits = await request('textDocument/' + method, { textDocument, options, ...params })
        return method === 'onTypeFormatting' ? edits : applyFormatting(source, edits)
    }
    change('local  s=obj?.name\r\nlocal  x=obj?[1]?:get()\r\n', 6)
    assert.equal(await format(), null)
    await configure({ nonstandardSymbol: ['?.', '?[', '?:'] })
    const first = 'local s = obj?.name\r\n'
    const second = 'local x = obj?[1]?:get()\r\n'
    assert.equal(await format(), first + second)
    const range = { start: pos(1, 0), end: pos(2, 0) }
    assert.equal(await format('rangeFormatting', { range }), 'local  s=obj?.name\r\n' + second)
    change('local  s=obj?.name\n', 7)
    const line = await format('onTypeFormatting', { position: pos(1, 0), ch: '\n' })
    assert.equal(line?.[0].newText.trimEnd(), first.trimEnd())
    await configure({ nonstandardSymbol: [] })
    assert.equal(await format(), null)
    await configure({ version: 'LuaJIT', enableLuaJITExtensions: true })
    assert.equal((await format()).trimEnd(), first.trimEnd())

    await configure({ nonstandardSymbol: ['//'] })
    change('local  n=1// keep these words\n', 8)
    assert.equal(await format(), null)
    assert.equal(await format('onTypeFormatting', { position: pos(1, 0), ch: '\n' }), null)
    change('local  url="https://example.org"\n', 9)
    assert.equal((await format()).trimEnd(), 'local url = "https://example.org"')
    await configure({ nonstandardSymbol: ['+='] })
    change('local  n=7//2\nn+=1\n', 10)
    assert.equal((await format()).replaceAll('\r', ''), 'local n = 7 // 2\nn += 1\n')

    await configure({ version: 'Lua 5.5' })
    change('global n=1\nfunction f(...args) return  args end\n', 11)
    assert.equal((await format()).replaceAll('\r', ''), 'global n = 1\nfunction f(...args) return args end\n')

    change('local  count=1\n# 123 "generated.file"\nreturn count', 12)
    assert.ok((await diagnostics()).length)
    await configure({ version: 'LuaJIT', enableLuaJITExtensions: true })
    assert.deepEqual(await diagnostics(), [])
    const [physical] = await request('textDocument/definition', { textDocument, position: pos(2, 8) })
    assert.equal(physical.targetUri, textDocument.uri)
    assert.deepEqual(physical.targetSelectionRange.start, pos(0, 7))
    assert.equal(await format(), null)
    assert.equal(await format('rangeFormatting', { range }), null)
    await configure({ version: 'Lua 5.4', nonstandardSymbol: ['line_directive'] })
    assert.deepEqual(await diagnostics(), [])
    change('# 100 "unrelated.file"\nlocal x = )', 13)
    assert.equal((await diagnostics())[0].range.start.line, 1)
    change('local  n=#"ok"\n', 14)
    assert.equal((await format()).trimEnd(), 'local n = #"ok"')

    change('local n = -7 // 2\nreturn n', 15)
    for (const [nonstandardSymbol, expected, codes] of [
        [[], -4, ['syntax-unsupported-version-symbol']],
        [['floor_division'], -4, []],
        [['floor_division', '//'], -7, []],
        [['//', 'floor_division'], -7, []],
        [['//'], -7, []],
        [[], -4, ['syntax-unsupported-version-symbol']],
    ]) {
        await configure({ version: 'LuaJIT', enableLuaJITExtensions: true, nonstandardSymbol })
        assert.deepEqual((await diagnostics()).map(item => item.code), codes)
        const info = await request('textDocument/hover', { textDocument, position: pos(1, 7) })
        assert.equal(info.contents.value.match(/n: (-?\d+)/)?.[1], String(expected), info.contents.value)
    }
})

await session('utf-16', 'function-docs', async ({ request, change, textDocument }) => {
    const code = `--- Double a value.
---@param value integer # The input.
---@return integer
local function double(value) return 2*value end
local n = double(42)
local s = string.format("%d", n)
print(s)
local fmt = string.form
--- Only once.
---@overload fun(x: number): number
---@overload fun(x: string): string
local function echo(x) return x end
local alias = echo
local function empty() end
empty()`
    const query = (method, line, column) => request('textDocument/' + method, { textDocument, position: pos(line, column) })
    const hover = async (line, column) => (await query('hover', line, column)).contents.value
    change(code, 2)
    assert.match(await hover(4, 12), /Double a value\./)
    const help = (await query('signatureHelp', 4, 17)).signatures[0]
    assert.equal(help.documentation, 'Double a value.')
    assert.equal(help.parameters[0].documentation, 'The input.')
    assert.equal(help.label.slice(...help.parameters[0].label), 'value: integer')
    assert.match(await hover(5, 19), /pdf-string\.format/)
    assert.match(await hover(6, 1), /pdf-print/)
    assert.match((await query('signatureHelp', 5, 24)).signatures[0].documentation, /pdf-string\.format/)
    assert.equal((await hover(12, 15)).split('Only once.').length, 2)
    assert.equal((await query('signatureHelp', 14, 6)).signatures[0].documentation, undefined)
    const list = await query('completion', 7, 'local fmt = string.form'.length)
    const item = (list.items ?? list).find(item => item.label.startsWith('format'))
    assert.equal(item.documentation, undefined)
    assert.match((await request('completionItem/resolve', item)).documentation.value, /pdf-string\.format/)
    change(code.replace('Double a value.', 'Edited.'), 3)
    assert.match(await hover(4, 12), /Edited\./)
    assert.equal((await request('completionItem/resolve', item)).documentation, undefined)

    const call = "place('x', 1, 's')"
    change([
        "---@param icon '🎯, point?: integer' | 'x'",
        '---@param point? integer # Position.',
        '---@param ... string',
        'local function place(icon, point, ...) end',
        call,
    ].join('\n'), 4)
    const signature = (await query('signatureHelp', 4, call.indexOf('1'))).signatures[0]
    const parts = signature.parameters.map(p => signature.label.slice(...p.label))
    assert.equal(signature.activeParameter, 1)
    assert.ok(parts[0].includes('🎯, point?: integer'))
    assert.equal(parts[1], 'point?: integer')
    assert.equal(signature.parameters[1].label[0], signature.label.lastIndexOf(parts[1]))
    assert.equal(signature.parameters[1].documentation, 'Position.')
    assert.equal(parts[2], '...: string')

    const eventCall = "game:event('物品-获得🎯', function () end)"
    change([
        '---@class Game',
        "---@field event fun(self: self, event: 'start', callback: fun())",
        "---@field event fun(self: self, event: '物品-获得🎯', callback: fun())",
        'local game = {}',
        'function game:event(event, callback) end',
        eventCall,
    ].join('\n'), 5)
    const events = await query('signatureHelp', 5, eventCall.indexOf('function'))
    const event = events.signatures[events.activeSignature]
    assert.deepEqual(events.signatures.map(s => s.label.slice(...s.parameters[0].label)), [
        "event: 'start'", "event: '物品-获得🎯'",
    ])
    assert.equal(events.activeSignature, 1)
    assert.equal(event.activeParameter, 1)
    assert.equal(event.label.slice(...event.parameters[1].label), 'callback: function')

    const partial = "game:event('物品-获得🎯', "
    for (const [version, description] of [[6, 'Before.'], [7, 'After.']]) {
        change([
            '--- ' + description,
            '---@class Game',
            "---@field event fun(self: self, event: 'start', callback: fun())",
            "---@field event fun(self: self, event: '物品-获得🎯', callback: fun())",
            'local game = {}',
            partial,
            'missing.flag = true',
        ].join('\n'), version)
        const help = await query('signatureHelp', 5, partial.length)
        assert.equal(help.activeSignature, 1)
        assert.equal(help.activeParameter, 1)
        assert.deepEqual(help.signatures.map(s => s.documentation), [description, description])
        const active = help.signatures[help.activeSignature]
        assert.equal(active.label.slice(...active.parameters[1].label), 'callback: function')
    }
    change([
        '---@alias Left {common: string, extra: integer}',
        '---@alias Right {common: string, alt: boolean}',
        '---@type Left | Right',
        'local obj',
        'print(obj.extra)',
    ].join('\n'), 8)
    const fields = await query('completion', 4, 'print(obj.'.length)
    const candidates = fields.items ?? fields
    assert.deepEqual(candidates.map(item => item.label), ['common', 'alt', 'extra'])
    assert.ok(candidates[0].sortText < candidates[1].sortText)
    assert.equal(candidates[2].detail, undefined)
    const extra = await request('completionItem/resolve', candidates[2])
    assert.match(extra.detail, /integer \| nil .*Left/)
    assert.match(extra.documentation.value, /Left/)
    assert.match(await hover(4, 12), /Left/)
})

await session('utf-16', 'meta-methods', async ({ request, change, textDocument, folder, library }) => {
    const lines = [
        'local alias = math',
        'local direct = math.abs("x")',
        'local indirect = alias.abs("x")',
        '---@type Lua.MathLib', 'local typed',
        'local internal = typed.abs(1)',
        'local clock = os.clock()',
        'local candidate = alias.ab',
    ]
    change(lines.join('\n'), 2)
    const query = (method, line, marker, extra = {}) => request('textDocument/' + method, {
        textDocument, position: pos(line, marker ? lines[line].indexOf(marker) + 1 : lines[line].length), ...extra,
    })
    const owner = folder + '/override.lua'
    for (const line of [1, 2]) {
        const result = await query('signatureHelp', line, '(')
        assert.equal(result.signatures.length, 1)
        assert.match(result.signatures[0].label, /word: string/)
        assert.match((await query('hover', line, line === 1 ? 'direct' : 'indirect')).contents.value, /string/)
        for (const method of ['definition', 'implementation']) {
            const links = await query(method, line, 'abs')
            assert.deepEqual(links.map(link => link.targetUri ?? link.uri), [owner])
        }
        const refs = await query('references', line, 'abs', { context: { includeDeclaration: false } })
        assert.deepEqual(refs.map(r => r.range.start.line).sort(), [1, 2])
        const { documentChanges } = await query('rename', line, 'abs', { newName: 'parseWord' })
        const counts = new Map(documentChanges.map(d => [d.textDocument.uri, d.edits.length]))
        assert.deepEqual(counts, new Map([[owner, 1], [textDocument.uri, 2]]))
    }
    const [standard] = await query('definition', 5, 'abs')
    assert.match(standard.targetUri, /\/math\.lua$/)
    const [external] = await query('definition', 6, 'clock(')
    assert.equal(external.targetUri, uriOf(join(library, 'addon.lua')))
    const list = await query('completion', 7)
    const candidate = (list.items ?? list).find(item => item.label.startsWith('abs'))
    const detail = await request('completionItem/resolve', candidate)
    assert.match(detail.documentation.value, /Parse a word\./)
})

await session('utf-16', 'meta-types', async ({ request, change, textDocument, root }) => {
    const path = join(root, 'generated', 'skills', 'skill.type')
    change(`-- preview
---@type Skill
local skill
return skill
--[[@@@hover preview
if offset == 0 then return loadSkill() end
]]
--[[@@@function loadSkill()
return workspace:readDiskBytes('generated/skills/skill.type')
]]
--[[@@@alias(transparent) Skill
return lua.type(loadSkill())
]]
`, 2)
    const hover = async (line, column) => {
        const result = await request('textDocument/hover', { textDocument, position: pos(line, column) })
        return result?.contents.value ?? ''
    }
    assert.match(await hover(0, 0), /integer/)
    assert.match(await hover(3, 8), /integer/)
    writeFileSync(path, 'boolean')
    for (let i = 0; i < 60; i++) {
        const value = await hover(3, 8)
        if (value.includes('boolean')) {
            assert.ok(!value.includes('integer'))
            console.log('resource-backed type refreshed without editing Lua')
            return
        }
        await delay(30)
    }
    assert.fail('Stale resource-backed type: ' + await hover(3, 8))
})

for (const mode of ['meta-plain', 'meta-markdown']) {
    await session('utf-16', mode, async ({ request, change, textDocument, root, disk }) => {
        const path = join(root, 'labels.json')
        const target = 'https://www.lua.org/manual/5.4/#pdf-print'
        change(disk + `
--[[@@@hover external-label {
    links = { manual = '${target}' },
}
cache.label = cache.label or workspace:readServerText('labels.json') or 'NoResource'
return markdown.concat(cache.label, ' ', markdown.link('manual', markdown.links.manual))
]]
`, 2)
        async function expect(marker) {
            let value
            for (let i = 0; i < 60; i++) {
                const result = await request('textDocument/hover', { textDocument, position: pos(1, 10) })
                value = result?.contents.value
                if (value?.includes(marker)) return value
                await delay(30)
            }
            assert.fail('Expected ' + marker + ' in ' + value)
        }
        await expect('NoResource')
        const raw = 'ExampleMarker ![img](https://example.invalid/marker) [x](command:ignored)'
        writeFileSync(path, '\uFEFF' + raw)
        const value = await expect('ExampleMarker')
        const lenses = await request('textDocument/codeLens', { textDocument })
        const titles = lenses.map(lens => lens.command?.title)
        if (mode === 'meta-markdown') {
            assert.ok(titles.some(title => /初始化 · 执行次数 1 \| CPU 耗时 .*（平均 .*） \| 真实时间 .*（平均 .*）/.test(title)))
            assert.ok(titles.some(title => /回调 · 执行次数 [1-9]\d* \| CPU 耗时 .*（平均 .*） \| 真实时间 .*（平均 .*）/.test(title)))
        } else {
            assert.ok(titles.some(title => /Initialization · Executions 1 \| CPU time .* \| Wall time /.test(title)))
            assert.ok(titles.some(title => /Callback · Executions [1-9]\d* \| CPU time .* \| Wall time /.test(title)))
        }
        if (mode === 'meta-plain') {
            assert.ok(value.includes(raw + ' manual'))
            assert.ok(!value.includes(target))
        } else {
            assert.ok(!value.includes('![') && !value.includes('https://example.invalid') && !value.includes('command:'))
            assert.ok(value.includes('[manual](<' + target + '>)'))
        }
        assert.ok(!value.includes('\uFEFF'))
        writeFileSync(path, 'UpdatedMarker')
        assert.ok(!(await expect('UpdatedMarker')).includes('ExampleMarker'))
        unlinkSync(path)
        await expect('NoResource')
        change(disk, 3)
        const clean = await request('textDocument/hover', { textDocument, position: pos(1, 10) })
        assert.ok(!clean.contents.value.includes('NoResource'))
        console.log(mode, 'resource invalidation, rendering and withdrawal passed')
    })
}

if (process.platform === 'linux' || process.platform === 'win32') {
    await session('utf-16', 'linked', async ({ change, request, notify, root, folder, textDocument }) => {
        change("local a = require 'stream'\nlocal b = require 'lua.stream'\nreturn a, b", 2)
        const hover = async column => {
            const h = await request('textDocument/hover', { textDocument, position: pos(2, column) })
            return h?.contents.value.match(/local [ab]: (\w+)/)?.[1]
        }
        const check = async (a, b) => {
            let values
            for (let i = 0; i < 100; i++) {
                values = [await hover(7), await hover(10)]
                if (values[0] === a && values[1] === b) return
                await delay(40)
            }
            assert.deepEqual(values, [a, b])
        }
        const target = join(root, 'lua', 'stream', 'init.lua')
        const alias = { uri: folder + '/stream/init.lua' }
        await check('161', '161')
        writeFileSync(target, 'return 328')
        await check('328', '328')
        unlinkSync(target)
        await check('any', 'any')
        writeFileSync(target, 'return 446')
        await check('446', '446')
        notify('textDocument/didOpen', { textDocument: { ...alias, version: 1, languageId: 'lua', text: 'return 777' } })
        await check('777', '446')
        writeFileSync(target, 'return 506')
        await check('777', '506')
        notify('textDocument/didClose', { textDocument: alias })
        await check('506', '506')
        const other = join(root, '..', 'other')
        mkdirSync(other)
        writeFileSync(join(other, 'init.lua'), 'return 809')
        if (process.platform === 'win32') {
            unlinkSync(join(root, 'stream'))
            symlinkSync(other, join(root, 'stream'), 'junction')
        } else {
            symlinkSync(other, join(root, 'next'), 'dir')
            renameSync(join(root, 'next'), join(root, 'stream'))
        }
        await check('809', '506')
        writeFileSync(join(other, 'init.lua'), 'return 464')
        await check('464', '506')
    })
}

await session('utf-16', 'watch', async ({ request, notify, root, folder, uri, textDocument }) => {
    const symbols = query => request('workspace/symbol', { query })
    const run = async (name, n, expectedUri) => {
        for (let i = 0; i < 100; ++i) {
            const list = await symbols(name)
            if (list.length === n && (!expectedUri || list[0]?.location.uri === expectedUri)) return list
            await delay(30)
        }
        assert.fail('symbol mismatch for ' + name + ' expected ' + n + ' got ' + JSON.stringify(await symbols(name)))
    }
    await run('WideSymbol', 1)
    unlinkSync(join(root, '.luarc.jsonc'))
    await run('AssociatedSymbol', 1)
    await run('NestedSymbol', 1)
    const nested = { name: 'nested', uri: folder + '/nested' }
    const folders = (added, removed) => notify('workspace/didChangeWorkspaceFolders', { event: { added, removed } })
    folders([nested], [])
    await run('NestedSymbol', 1)
    writeFileSync(join(root, 'nested', 'shared.lua'), 'function ChangedNested() end')
    await run('ChangedNested', 1)
    folders([], [nested])
    await run('ChangedNested', 1)
    writeFileSync(join(root, 'fresh.lua'), 'function CreatedSymbol() end')
    await run('CreatedSymbol', 1)
    renameSync(join(root, 'fresh.lua'), join(root, 'moved.lua'))
    await run('CreatedSymbol', 1, folder + '/moved.lua')
    unlinkSync(join(root, 'moved.lua'))
    await run('CreatedSymbol', 0)

    mkdirSync(join(root, 'parent', 'child'), { recursive: true })
    writeFileSync(join(root, 'parent', 'child', 'deep.lua'), 'function BeforeMove() end')
    await run('BeforeMove', 1)
    renameSync(join(root, 'parent'), join(root, 'relocated'))
    const relocated = folder + '/relocated/child/deep.lua'
    await run('BeforeMove', 1, relocated)
    writeFileSync(join(root, 'relocated', 'child', 'deep.lua'), 'function AfterMove() end')
    await run('AfterMove', 1, relocated)
    await run('BeforeMove', 0)

    const added = { uri: folder + '/created.lua' }
    const moved = { uri: folder + '/renamed.lua' }
    const text = 'function SavedSymbol() end'
    writeFileSync(join(root, 'created.lua'), text)
    notify('textDocument/didOpen', { textDocument: { ...added, languageId: 'lua', version: 1, text } })
    notify('textDocument/didSave', { textDocument: added })
    notify('textDocument/didClose', { textDocument: added })
    notify('workspace/didCreateFiles', { files: [added] })
    await run('SavedSymbol', 1, added.uri)
    renameSync(join(root, 'created.lua'), join(root, 'renamed.lua'))
    notify('workspace/didRenameFiles', { files: [{ oldUri: added.uri, newUri: moved.uri }] })
    await run('SavedSymbol', 1, moved.uri)
    unlinkSync(join(root, 'renamed.lua'))
    notify('workspace/didDeleteFiles', { files: [moved] })
    await run('SavedSymbol', 0)

    writeFileSync(join(root, '.luarc.json'), '{"workspace.ignoreDir":["nested"]}')
    await run('ChangedNested', 0)
    unlinkSync(join(root, '.luarc.json'))
    await run('ChangedNested', 1)
    writeFileSync(join(root, 'disk.lua'), 'local onlyOnDisk = 0')
    await delay(100)
    assert.match((await request('textDocument/hover', { textDocument, position: pos(1, 8) })).contents.value, /42/)
    notify('textDocument/didClose', { textDocument })
    await run('onlyOnDisk', 1)
    console.log('watch, overlap, association, encoding and reload passed')
})

await session('utf-16', 'case-rename', async ({ request, notify, root, folder, textDocument }) => {
    const insensitive = process.platform === 'win32' || process.platform === 'darwin'
    const renamed = { uri: folder + '/Disk.lua' }
    if (insensitive) {
        renameSync(join(root, 'disk.lua'), join(root, 'Disk.lua'))
        notify('textDocument/didClose', { textDocument })
    }
    const text = '---@class CaseRename\n---@field Y string\nlocal x = { Y = "a" }\nreturn x\n'
    notify('textDocument/didOpen', { textDocument: { ...renamed, languageId: 'lua', version: 1, text } })
    const at = { textDocument: renamed, position: pos(3, 7) }
    assert.match((await request('textDocument/hover', at))?.contents.value ?? '', /CaseRename/)
    const [link] = await request('textDocument/definition', at)
    assert.equal(link.targetUri.toLowerCase(), renamed.uri.toLowerCase())
    assert.equal(link.targetSelectionRange.start.line, 2)
    const changed = text.replace('CaseRename', 'ChangedCase')
    notify('textDocument/didChange', { textDocument: { ...renamed, version: 2 }, contentChanges: [{ text: changed }] })
    assert.match((await request('textDocument/hover', at)).contents.value, /ChangedCase/)
    const previous = await request('textDocument/diagnostic', { textDocument: renamed })
    assert.deepEqual(previous.items, [])
    const report = await request('workspace/diagnostic', { previousResultIds: [{ uri: renamed.uri, value: previous.resultId }] })
    const matches = report.items.filter(item => item.uri.toLowerCase() === renamed.uri.toLowerCase())
    assert.equal(matches.length, insensitive ? 1 : 2)
    assert.ok(matches.some(item => item.kind === 'unchanged'))
    if (!insensitive) {
        const other = await request('textDocument/hover', { textDocument, position: pos(1, 8) })
        assert.match(other.contents.value, /42/)
    }
    notify('textDocument/didClose', { textDocument: renamed })
})

await session('utf-8', 'schedule', async ({ request, notify, change, uri, folder, textDocument, waitFor, events }) => {
    const settings = mode => notify('workspace/didChangeConfiguration', {
        settings: { Lua: { diagnostics: { workspaceEvent: mode, workspaceDelay: 30, workspaceRate: 80 } } },
    })
    settings('OnSave')
    await request('workspace/symbol', { query: 'answer' })
    const other = folder + '/consumer.lua'
    const diagnostic = (target, check) => waitFor('textDocument/publishDiagnostics', p => p.uri === target && check(p))
    const missing = p => p.diagnostics.some(d => d.code === 'undefined-global')
    notify('textDocument/didOpen', { textDocument: { uri: other, version: 1, languageId: 'lua', text: 'return StageGlobal' } })
    await diagnostic(other, missing)
    change('StageGlobal = 7', 2)
    await delay(420)
    assert.ok(!events.some(e => e.params?.uri === other && e.params.diagnostics?.length === 0))
    const saved = performance.now()
    notify('textDocument/didSave', { textDocument })
    await diagnostic(other, p => !p.diagnostics.length)
    console.log('save to dependent clear', Math.round(performance.now() - saved), 'ms')
    settings('OnChange')
    await request('workspace/symbol', { query: 'StageGlobal' })
    const start = performance.now()
    change('local bad = )\nreturn MissingGlobal', 3)
    await diagnostic(uri, p => p.version === 3 && p.diagnostics.length)
    const syntax = performance.now()
    await diagnostic(uri, p => p.version === 3 && missing(p))
    const semantic = performance.now()
    await diagnostic(other, missing)
    console.log('syntax', Math.round(syntax - start), 'ms, complete with debounce', Math.round(semantic - start), 'ms')
    settings('None')
    await request('workspace/symbol', { query: 'answer' })
    const completion = performance.now()
    change('local t = { alpha = 42 }\nt.', 4)
    const items = await request('textDocument/completion', { textDocument, position: pos(1, 2), context: { triggerKind: 2, triggerCharacter: '.' } })
    assert.ok(items.some(i => i.label === 'alpha'))
    console.log('completion', Math.round(performance.now() - completion), 'ms')
    notify('textDocument/didClose', { textDocument: { uri: other } })
    await diagnostic(other, p => p.diagnostics.length === 0)
})

await session('utf-16', 'ignored', async ({ request, folder, events, notify, waitFor, change, uri, root }) => {
    const a = folder + '/vendor/a.lua'
    const b = folder + '/vendor/b.lua'
    const outside = uriOf(join(root, '..', 'outside.lua'))
    const open = (uri, text) => notify('textDocument/didOpen', { textDocument: { uri, version: 1, languageId: 'lua', text } })
    const close = uri => notify('textDocument/didClose', { textDocument: { uri } })
    const config = (uri, key) => request('workspace/executeCommand', { command: 'lua.getConfig', arguments: [{ uri, key: 'Lua.' + key }] })
    const query = (uri, method, line, character) => request('textDocument/' + method, { textDocument: { uri }, position: pos(line, character) })
    const lookup = (uri, line) => query(uri, 'definition', line, 9)
    const source = (name, other, value) => [
        '---@class ' + name + 'Type', name + ' = { member = true }',
        'local result = ' + name + '.member', 'local x = ' + other,
        'local y = SharedGlobal', 'local z = LibraryOnly', 'local w = SharedOnly',
        'local p = package', '---@type Partial<' + name + 'Type>', 'local optional',
        'local answer = ' + value, '---@type ' + other + 'Type', 'local missing', 'return answer',
    ].join('\n')
    const check = async (file, value) => {
        assert.ok((await query(file, 'hover', 13, 9)).contents.value.includes(String(value)))
        const list = await query(file, 'completion', 2, 'local result = LocalOne.me'.length)
        assert.ok((list.items ?? list).some(item => item.label === 'member'))
        assert.equal((await query(file, 'definition', 2, 17))[0].targetUri, file)
        for (const line of [3, 4, 5, 6, 7]) assert.equal(await query(file, 'definition', line, 12), null)
        assert.ok((await query(file, 'definition', 8, 11))?.length)
        assert.equal(await query(file, 'definition', 11, 11), null)
    }
    const status = async names => {
        const { tooltip } = await waitFor('$/status/report', p => ['a.lua', 'b.lua', 'outside.lua'].every(
            name => p.tooltip.includes(name) === names.includes(name)))
        assert.equal(tooltip.match(/^\d+\. 独立文件$/gm)?.length ?? 0, names.length ? 1 : 0)
        assert.match(tooltip, /^1\. workspace$/m)
        events.splice(0)
    }
    open(a, source('LocalOne', 'LocalTwo', 41))
    open(b, source('LocalTwo', 'LocalOne', 52))
    open(outside, 'return SharedGlobal')
    change('local a = LocalOne\nreturn LocalTwo', 2)
    await check(a, 41)
    await check(b, 52)
    assert.equal(await config(a, 'runtime.version'), 'Lua 5.4')
    assert.ok((await config(b, 'runtime.nonstandardSymbol')).includes('?.'))
    assert.equal(await config(a, 'diagnostics.ignoredFiles'), 'Disable')
    assert.equal(await config(b, 'diagnostics.ignoredFiles'), 'Enable')
    assert.equal(await config(outside, 'runtime.version'), 'Lua 5.5')
    assert.equal(await lookup(outside, 0), null)
    assert.equal(await query(uri, 'definition', 0, 12), null)
    assert.equal(await lookup(uri, 1), null)
    await status(['a.lua', 'b.lua', 'outside.lua'])
    notify('textDocument/didChange', { textDocument: { uri: a, version: 2 }, contentChanges: [{ text: source('LocalOne', 'LocalTwo', 63) }] })
    await check(a, 63)
    await check(b, 52)
    assert.equal(await query(uri, 'definition', 0, 12), null)
    close(a)
    await status(['b.lua', 'outside.lua'])
    await check(b, 52)
    close(outside)
    await status(['b.lua'])
    const rc = join(root, '.luarc.json')
    const original = readFileSync(rc, 'utf8')
    writeFileSync(rc, '{}')
    await status([])
    assert.equal((await lookup(uri, 1))[0].targetUri, b)
    writeFileSync(rc, original)
    await status(['b.lua'])
    assert.equal(await lookup(uri, 1), null)
    await check(b, 52)
    close(b)
    await status([])
})

await session('utf-16', 'split', async ({ request, folder, library, second, events, choose, notify, waitFor }) => {
    await request('workspace/symbol', { query: 'Game' })
    for (const [dir, id] of [['server', 100], ['client', 200]]) {
        const textDocument = { uri: folder + '/' + dir + '/call.lua' }
        const doc = (method, position) => request('textDocument/' + method, { textDocument, position })
        const localPath = textDocument.uri.replace('call.lua', 'config.lua')
        const external = uriOf(join(library, '配置 1.lua'))
        for (const [line, target] of [[0, localPath], [1, external]]) {
            const at = pos(line, 21)
            assert.deepEqual((await doc('definition', at)).map(link => link.targetUri), [target])
            const description = (await doc('hover', at)).contents.value
            assert.ok(description.includes(line ? '配置 1.lua' : 'config.lua'), description)
            assert.ok(description.includes(line ? '/library' : '/' + dir), description)
            const completion = await doc('completion', at)
            const label = line ? '配置 1.lua' : 'config.lua'
            assert.ok((completion.items ?? completion).some(item => item.label === label))
        }
        assert.ok((await doc('hover', pos(2, 12))).contents.value.includes(String(id)))
        assert.ok((await doc('hover', pos(2, 20))).contents.value.includes('300'))
    }
    const uri = folder + '/shared/utils.lua'
    const text = '---@type PlayerId\nlocal id\nreturn Game, id, ServerOnly\n'
    notify('textDocument/didOpen', { textDocument: { uri, version: 1, languageId: 'lua', text } })
    const unknown = p => p.diagnostics.some(d => d.code === 'undefined-global' && d.message.includes('ServerOnly'))
    const run = (command, arg = {}) => request('workspace/executeCommand', { command: 'lua.' + command, arguments: [{ uri, ...arg }] })
    const contexts = await run('workspaceContexts')
    assert.deepEqual(contexts.map(c => c.name), ['server', 'client'])
    assert.equal(await run('getConfig', { key: 'Lua.runtime.version' }), 'Lua 5.4')
    const lookup = () => request('textDocument/definition', { textDocument: { uri }, position: pos(2, 8) })
    assert.equal((await lookup())[0].targetUri, folder + '/server/types.lua')
    assert.equal(await run('selectWorkspace', { workspace: folder + '/client' }), true)
    assert.equal(await run('getConfig', { key: 'Lua.runtime.version' }), 'Lua 5.5')
    assert.equal((await lookup())[0].targetUri, folder + '/client/types.lua')
    await waitFor('textDocument/publishDiagnostics', p => p.uri === uri && unknown(p))
    events.splice(0)
    assert.equal(await run('selectWorkspace', { workspace: folder + '/server' }), true)
    await waitFor('textDocument/publishDiagnostics', p => p.uri === uri && !unknown(p))
    const edit = await request('textDocument/rename', { textDocument: { uri }, position: pos(0, 11), newName: 'MemberId' })
    assert.deepEqual(edit.documentChanges.map(c => c.textDocument.uri).sort(), [
        folder + '/client/types.lua', folder + '/server/types.lua', uri,
    ])
    const panelServer = folder + '/server/panel.lua'
    const panelClient = folder + '/client/panel.lua'
    const panels = folder + '/shared/panels.lua'
    const renamePanel = (uri, line, column) => request('textDocument/rename', {
        textDocument: { uri }, position: pos(line, column), newName: 'refresh',
    })
    const panelEdits = result => result.documentChanges.map(c => [c.textDocument.uri, c.edits.length]).sort()
    const prompts = () => events.filter(e => e.method === 'window/showMessageRequest').length
    const before = prompts()
    choose(0)
    assert.deepEqual(panelEdits(await renamePanel(panelServer, 8, 8)), [
        [panelClient, 1], [panelServer, 1], [panels, 1],
    ])
    assert.equal(prompts(), before)
    assert.deepEqual(panelEdits(await renamePanel(panelServer, 5, 10)), [[panelServer, 2]])
    assert.equal(prompts(), before + 1)
    assert.deepEqual(panelEdits(await renamePanel(panels, 8, 9)), [
        [panelClient, 2], [panelServer, 2], [panels, 2],
    ])
    assert.equal(prompts(), before + 1)
    const server = folder + '/server/types.lua'
    const client = folder + '/client/types.lua'
    for (const [index, files] of [[0, [server]], [1, [server, uri]], [2, [server, client, uri]], [-1, null]]) {
        choose(index)
        const result = await request('textDocument/rename', { textDocument: { uri: server }, position: pos(1, 2), newName: 'World' })
        const prompt = events.findLast(e => e.method === 'window/showMessageRequest')
        assert.deepEqual(prompt?.params.actions.map(a => a.title), ['只改server', 'server与shared', '全部'])
        if (files) {
            assert.deepEqual(result.documentChanges.map(c => c.textDocument.uri).sort(), files.sort())
            for (const change of result.documentChanges) assert.equal(change.edits.length, 1)
        } else assert.equal(result, null)
    }
    const rename = () => request('textDocument/rename', { textDocument: { uri: server }, position: pos(1, 2), newName: 'World' })
    const staleRename = async change => {
        const prompt = new Promise(resolve => choose(resolve))
        const result = assert.rejects(rename(), { code: -32801 })
        const reply = await prompt
        await change()
        reply(2)
        await result
    }
    await staleRename(async () => {
        notify('textDocument/didClose', { textDocument: { uri } })
        notify('textDocument/didOpen', { textDocument: { uri, version: 1, languageId: 'lua', text } })
        assert.equal((await lookup())[0].targetUri, server)
    })
    const insert = pos(2, 7)
    await staleRename(async () => {
        notify('textDocument/didChange', {
            textDocument: { uri, version: 2 },
            contentChanges: [{ range: { start: insert, end: insert }, text: '  ' }],
        })
        assert.equal((await request('textDocument/definition', { textDocument: { uri }, position: pos(2, 10) }))[0].targetUri, server)
    })
    choose(2)
    const fresh = (await rename()).documentChanges.find(change => change.textDocument.uri === uri)
    assert.equal(fresh.textDocument.version, 2)
    assert.deepEqual(fresh.edits[0].range.start, pos(2, 9))
    mkdirSync(second)
    writeFileSync(join(second, '.luarc.json'), JSON.stringify({ 'workspace.shared': ['../workspace/shared'] }))
    writeFileSync(join(second, 'types.lua'), 'Game = 303\n')
    const extra = { name: 'extra', uri: uriOf(second) }
    await staleRename(async () => {
        notify('workspace/didChangeWorkspaceFolders', { event: { added: [extra], removed: [] } })
        await request('workspace/symbol', { query: 'Game' })
        const groups = await run('workspaceContexts')
        assert.equal(groups.length, 3)
    })
    choose(2)
    const complete = await rename()
    assert.ok(complete.documentChanges.some(change => change.textDocument.uri === extra.uri + '/types.lua'))
    await staleRename(async () => {
        notify('workspace/didChangeWorkspaceFolders', { event: { added: [], removed: [{ name: 'fixture', uri: folder }] } })
        await request('workspace/symbol', { query: 'Game' })
    })
    console.log('split workspace configuration, shared context and rename passed')
})

await session('utf-16', 'multi', async ({ request, notify, folder, second, library, textDocument }) => {
    const consumer = { uri: uriOf(second) + '/consumer.lua' }
    const lookup = () => request('textDocument/definition', { textDocument: consumer, position: pos(0, 11) })
    const waitReady = () => request('workspace/symbol', { query: 'SharedLibrary' })
    await waitReady()
    const target = uriOf(library) + '/shared.lua'
    assert.equal((await lookup())[0].targetUri, target)
    notify('workspace/didChangeWorkspaceFolders', { event: { added: [], removed: [{ name: 'first', uri: folder }] } })
    await waitReady()
    assert.equal((await lookup())[0].targetUri, target)
    assert.match((await request('textDocument/hover', { textDocument, position: pos(1, 8) })).contents.value, /42/)
    writeFileSync(join(second, '.luarc.json'), '{"workspace.library":[]}')
    for (let i = 0; i < 50 && (await lookup())?.length; ++i) await delay(40)
    assert.equal(await lookup(), null)
    console.log('multiple roots, retained open file and shared library removal passed')
})

for (const mode of ['fault-push', 'fault-pull']) {
    await session('utf-16', mode, async ({ uri, textDocument, notify, request, waitFor }) => {
        const text = [
            'local n = 42',
            '--[[@@@hover first', 'error("first error")', ']]',
            '--[[@@@hover second', 'error("second error")', ']]',
            'return n, MissingValue',
        ].join('\n')
        notify('textDocument/didChange', { textDocument: { uri, version: 2 }, contentChanges: [{ text }] })
        const trigger = () => request('textDocument/hover', { textDocument, position: pos(7, 7) })
        const faults = items => items.filter(item => item.code === 'metaprogram')
        async function read(count) {
            const ready = items => faults(items).length === count && items.some(d => d.code === 'undefined-global')
            let items
            if (mode === 'fault-pull') {
                items = (await request('textDocument/diagnostic', { textDocument })).items
                while (!ready(items)) {
                    await waitFor('workspace/diagnostic/refresh', () => true)
                    items = (await request('textDocument/diagnostic', { textDocument })).items
                }
            } else {
                const report = await waitFor('textDocument/publishDiagnostics', p => p.uri === uri && p.version === 2 && ready(p.diagnostics))
                items = report.diagnostics
            }
            assert.match(items.find(d => d.code === 'undefined-global').message, /未定义的全局变量/)
            assert.equal(faults(items).length, count)
            return faults(items)
        }
        await trigger()
        const both = await read(2)
        assert.deepEqual(both.map(d => d.range.start.line).sort(), [2, 5])
        async function clear(diag, name) {
            const actions = await request('textDocument/codeAction', {
                textDocument, range: diag.range, context: { only: ['quickfix'], diagnostics: [diag] },
            })
            const action = actions.find(a => a.command?.command === name)
            assert.ok(action)
            assert.equal(await request('workspace/executeCommand', action.command), true)
        }
        await clear(both[0], 'lua.clearMetaprogramError')
        const [remaining] = await read(1)
        assert.equal(remaining.message, both[1].message)
        await clear(remaining, 'lua.clearMetaprogramErrors')
        await read(0)
        await trigger()
        await read(2)
        console.log(mode + ' localized diagnostics and runtime error actions passed')
    })
}
