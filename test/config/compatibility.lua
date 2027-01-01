require 'config'
require 'scope'

local compatibility = require 'config.compatibility'
local template = require 'config.template'
local define = require 'feature.diagnostic.define'
local root = test.rootUri
local child = root / 'child'
local file = child / 'main.lua'
local rc = root / '.luarc.json'
local current = 'Lua.diagnostics.workspaceDelay'
local first = 'Lua.fixture.first'
local second = 'Lua.fixture.second'

do
    local config = ls.config.create(root)
    local keys = compatibility.keys
    keys[first] = second
    keys[second] = current
    local cleanup <close> = function ()
        keys[first] = nil
        keys[second] = nil
    end
    assert(template[first] == template[current])
    assert(rawget(template, first) == nil)
    assert(template['Lua.type.inferParamType'].deprecated)
    assert(template['Lua.hover.expandAlias'].deprecated)

    config:applyClientConfig {
        type = { checkTableShape = true },
        ['runtime.meta'] = 'legacy',
        ['Lua.docScriptPath'] = 'export.lua',
        completion = { autoRequire = false },
        spell = { dict = { 'example' } },
    }
    assert(config:get(file, 'Lua.type.checkTableShape') == true)
    assert(config:get(file, 'Lua.runtime.meta') == 'legacy')
    assert(config:get(file, 'Lua.docScriptPath') == 'export.lua')
    assert(config:get(file, 'Lua.completion.autoRequire') == false)
    assert(config:get(file, 'Lua.spell.dict')[1] == 'example')

    config:applyClientConfig { fixture = { first = 3.5 } }
    assert(config:get(file, current) == 3)
    config:applyClientConfig { [current] = 4, [second] = 5, [first] = 6 }
    assert(config:get(file, first) == 4)
    config:setClient(first, 7)
    assert(config:get(file, current) == 7)

    local override = ls.env.ROOT_URI / 'tmp' / ('config-{}-{}.json' % { os.time(), math.random(10000, 99999) })
    assert(ls.fs.write(override, '{"fixture.first":8}'))
    local remove <close> = function ()
        ls.fs.remove(override)
    end
    config:loadOverride(override)
    assert(config:get(file, current) == 8)
    assert(ls.fs.write(override, '{"fixture.first":9,"diagnostics.workspaceDelay":10}'))
    config:loadOverride(override)
    assert(config:get(file, current) == 10)

    local maxTypes = 'Lua.hover.maxTypes'
    local enumsLimit = 'Lua.hover.enumsLimit'
    assert(config:get(file, maxTypes) == 10)
    assert(config:get(file, 'Lua.hover.previewFields') == 20)
    config:applyClientConfig { hover = { enumsLimit = 3, expandAlias = false } }
    assert(config:get(file, maxTypes) == 3)
    assert(config:get(file, 'Lua.hover.expandAlias') == false)
    config:applyClientConfig { [maxTypes] = 4, [enumsLimit] = 5 }
    assert(config:get(file, enumsLimit) == 4)
    assert(ls.fs.write(override, '{"hover.enumsLimit":6}'))
    config:loadOverride(override)
    assert(config:get(file, maxTypes) == 6)
    assert(ls.fs.write(override, '{"hover":{"maxTypes":7,"enumsLimit":8}}'))
    config:loadOverride(override)
    assert(config:get(file, maxTypes) == 7)
    assert(config:applyRC(rc, {
        [enumsLimit] = 9,
        ['[child]'] = { [enumsLimit] = 11, [maxTypes] = -1 },
    }))
    assert(config:get(root, maxTypes) == 9)
    assert(config:get(file, maxTypes) == -1)
    assert(config:applyRC(rc, {
        [maxTypes] = 12, [enumsLimit] = 13,
        ['[child]'] = { [enumsLimit] = 14 },
    }))
    assert(config:get(root, maxTypes) == 12)
    assert(config:get(file, maxTypes) == 14)
    config:set(child, 'hover.enumsLimit', 15)
    assert(config:getRaw(child, maxTypes) == 15)
    config:set(child, maxTypes, nil)
    assert(config:removeRC(rc))
    assert(config:get(file, maxTypes) == 7)

    local function checkOldValues(parameter, variants, size)
        lt.assertEquals(config:get(file, 'Lua.type.inferParamType'), parameter)
        lt.assertEquals(config:get(file, 'Lua.type.maxUnionVariants'), variants)
        lt.assertEquals(config:get(file, 'Lua.type.inferTableSize'), size)
    end
    config:applyClientConfig { type = { inferParamType = false, maxUnionVariants = 12, inferTableSize = 13 } }
    checkOldValues(false, 12, 13)
    assert(ls.fs.write(override, '{"type":{"inferParamType":true,"maxUnionVariants":14,"inferTableSize":15}}'))
    config:loadOverride(override)
    checkOldValues(true, 14, 15)
    assert(config:applyRC(rc, { type = { inferParamType = false, maxUnionVariants = 16, inferTableSize = 17 } }))
    checkOldValues(false, 16, 17)
    assert(config:removeRC(rc))
    checkOldValues(true, 14, 15)

    local severity = 'Lua.diagnostics.severity'
    config:setClient(severity, { ['unused-local'] = 'Error', ['other'] = 'Hint' })
    assert(ls.fs.write(override, '{"diagnostics.severity":{"unused-*":"Warning"}}'))
    config:loadOverride(override)
    assert(config:getDiagnostic(file, severity, 'unused-local') == 'Warning')
    assert(config:getDiagnostic(file, severity, 'other') == nil)
    assert(ls.fs.write(override, '{"fixture.first":10}'))
    config:loadOverride(override)
    assert(config:getDiagnostic(file, severity, 'unused-local') == 'Error')

    assert(config:applyRC(rc, { [current] = 11, [first] = 12, ['[child]'] = { [second] = 13 } }))
    assert(config:get(root, current) == 11)
    assert(config:get(file, current) == 13)
    assert(config:applyRC(rc, { [first] = 14 }))
    assert(config:get(file, current) == 14)
    config:set(child, 'fixture.first', 15)
    assert(config:getRaw(child, second) == 15)
    assert(config:get(file, current) == 15)
    config:set(child, current, nil)
    assert(config:get(file, current) == 14)
    assert(config:removeRC(rc))
    assert(config:get(file, current) == 10)
end

do
    local config = ls.config.create(root)
    local severity = 'Lua.diagnostics.severity'
    local status = 'Lua.diagnostics.neededFileStatus'
    local disable = 'Lua.diagnostics.disable'
    local old = 'no-unknown'
    local id = define.canonicalName('cannot-infer-type')
    config:applyClientConfig {
        [severity] = { [id] = 'Error', [old] = 'Hint' },
        [status] = { [id] = 'Any' },
        [disable] = { id, old, 'code-after-break' },
    }
    assert(config:get(file, severity)[id] == 'Error')
    lt.assertEquals(config:get(file, disable), { id, define.canonicalName('unreachable-code') })
    config:applyRC(rc, {
        [severity] = { [old] = 'Information!' },
        [status] = { [old] = 'None!' },
        [disable] = { '- no-unknown', '- unreachable-code' },
    })
    assert(config:get(file, severity)[id] == 'Information!')
    assert(config:get(file, status)[id] == 'None!')
    lt.assertEquals(config:get(file, disable), {})
    config:applyRC(child / '.luarc.json', {
        [severity] = { [id] = ls.json.null, [old] = 'Error' },
        [status] = { [old] = ls.json.null },
        [disable] = { '+ no-unknown', 'cannot-infer-type' },
    })
    lt.assertEquals(config:get(file, severity), {})
    lt.assertEquals(config:get(file, status), {})
    lt.assertEquals(config:get(file, disable), { id })
    assert(config:get(root, severity)[id] == 'Information!')
end

do
    assert(define.matches('unused-*', 'unused-local'))
    assert(define.matches('my*event*', 'myproject-event'))
    assert(define.matches('*a**a', 'aa'))
    assert(not define.matches('*a*a', 'a'))
    assert(not define.matches('a*b', 'a-b-suffix'))
    assert(not define.matches('a.b*', 'a-b'))
    assert(define.matchesAny({ ['syntax-*'] = true }, 'syntax-expected-expression'))
    assert(not define.matchesAny({ ['syntax-*'] = true }, 'unused-local'))
    assert(define.matches('*', 'syntax-set-const'))
    assert(define.matches('*', 'unused-local'))
    assert(define.matches('no-unknown', 'cannot-infer-type'))

    local config = ls.config.create(root)
    local disable = 'Lua.diagnostics.disable'
    config:set(root, disable, { 'unused-*', 'syntax-*' })
    config:set(child, disable, { '- syntax-*', '+ myproject-*' })
    lt.assertEquals(config:get(file, disable), { 'unused-*', 'myproject-*' })
    lt.assertEquals(config:get(root, disable), { 'unused-*', 'syntax-*' })
end

do
    local project = root / 'diagnostic-config'
    local vendor = project / 'vendor'
    local source = vendor / 'a.lua'
    local scope <close> = ls.scope.create('diagnostic-config', project)
    local config = scope.config
    local severity = 'Lua.diagnostics.severity'
    local status = 'Lua.diagnostics.neededFileStatus'
    local level = ls.spec.DiagnosticSeverity
    local function check(name, expectedLevel, expectedStatus)
        lt.assertEquals(define.getSeverity(scope, source, name), expectedLevel)
        lt.assertEquals(define.getFileStatus(scope, source, name), expectedStatus)
    end

    for _, code in ipairs {
        'type-undefined-field', 'type-need-check-nil', 'type-assign-mismatch',
        'type-param-mismatch', 'type-return-mismatch', 'type-missing-return-value',
        'type-redundant-return-value', 'type-cast-local', 'type-cast-mismatch',
        'type-inject-field', 'type-not-indexable', 'type-not-callable', 'type-invalid-operator', 'duplicate-set-field',
    } do
        check(code, level.Warning, 'Any')
    end
    check('unused-local', level.Hint, 'Opened')
    for _, code in ipairs {
        'cats-missing-local-export', 'cats-missing-global', 'cats-incomplete-signature',
        'cats-missing-public-signature', 'cats-missing-internal-signature',
    } do
        check(code, level.Warning, 'None')
    end
    config:setClient(severity, { ['unused-local'] = 'Information' })
    config:set(project, severity, { ['unused-local'] = 'Error', ['unused-*'] = 'Warning' })
    config:set(project, status, { ['unused-local'] = 'Any' })
    check('unused-local', level.Error, 'Any')
    check('unused-function', level.Warning, 'Opened')
    config:set(vendor, severity, { ['unused-*'] = 'Hint', ['*-local'] = 'Error' })
    config:set(vendor, status, { ['unused-*'] = 'None', ['*-vararg'] = 'Any' })
    check('unused-local', level.Hint, 'None')
    check('unused-vararg', level.Hint, 'Any')
    config:set(vendor, status, { ['*-vararg'] = 'Any', ['unused-*'] = 'None' })
    check('unused-vararg', level.Hint, 'Any')
    config:set(vendor, status, { ['unused-*'] = 'None', ['unused-vararg'] = 'Opened', ['*-vararg'] = 'Any' })
    check('unused-vararg', level.Hint, 'Opened')
    lt.assertEquals(define.getSeverity(scope, project / 'main.lua', 'unused-local'), level.Error)
    config:set(vendor, severity, { ['myproject-*'] = 'Hint' })
    config:set(vendor, status, { ['myproject-*'] = 'Opened' })
    check('unused-local', level.Error, 'Any')
    check('myproject-invalid-event', level.Hint, 'Opened')
    check('myproject-invalid-path', level.Hint, 'Opened')
    config:set(vendor, severity, { ['unused-local'] = ls.json.null })
    config:set(vendor, status, { ['unused-local'] = ls.json.null })
    check('unused-local', level.Hint, 'Opened')
    check('unused-function', level.Warning, 'Opened')

    config:applyRC(vendor / '.luarc.json', {
        ['[./a.lua]'] = {
            [status] = { ['unused-local'] = 'Any' },
            [severity] = { ['unused-local'] = 'Error' },
        },
    })
    config:applyRC(project / '.luarc.json', {
        ['[./vendor/]'] = {
            [status] = { ['unused-*'] = 'Opened' },
            [severity] = { ['unused-*'] = 'Warning' },
        },
    })
    check('unused-local', level.Warning, 'Opened')
    config:removeRC(project / '.luarc.json')
    check('unused-local', level.Error, 'Any')
    config:removeRC(vendor / '.luarc.json')
    check('unused-local', level.Information, 'Opened')

    local oldSeverity = 'Lua.diagnostics.groupSeverity'
    local oldStatus = 'Lua.diagnostics.groupFileStatus'
    config:set(project, oldSeverity, { unused = 'Error', ['type-check'] = 'Information' })
    config:set(project, oldStatus, { unused = 'None', ['type-check'] = 'Any', luadoc = 'Any' })
    check('cats-missing-local-export', level.Warning, 'Any')
    check('cats-missing-global', level.Warning, 'Any')
    check('cats-incomplete-signature', level.Warning, 'Any')
    config:set(project, status, { ['doc-missing-*'] = 'None!', ['doc-incomplete-signature'] = 'None!' })
    check('cats-missing-local-export', level.Warning, 'Any')
    check('cats-incomplete-signature', level.Warning, 'Any')
    config:set(project, status, { ['cats-missing-*'] = 'None!', ['cats-incomplete-signature'] = 'None!' })
    check('cats-missing-local-export', level.Warning, 'None')
    check('cats-missing-global', level.Warning, 'None')
    check('cats-incomplete-signature', level.Warning, 'None')
    check('type-assign-mismatch', level.Information, 'Any')
    check('type-not-indexable', level.Information, 'Any')
    check('type-not-callable', level.Information, 'Any')
    check('type-invalid-operator', level.Information, 'Any')
    check('assign-type-mismatch', level.Information, 'Any')
    config:set(vendor, severity, { ['type-*'] = 'Hint' })
    config:set(vendor, status, { ['type-*'] = 'None' })
    check('type-assign-mismatch', level.Hint, 'None')
    check('assign-type-mismatch', level.Hint, 'None')
    config:set(vendor, severity, {
        ['assign-type-mismatch'] = 'Information',
        ['type-assign-mismatch'] = 'Error',
        ['type-*'] = 'Warning',
    })
    config:set(vendor, status, {
        ['type-*'] = 'None',
        ['type-assign-mismatch'] = 'Opened',
        ['assign-type-mismatch'] = 'Any',
    })
    check('type-assign-mismatch', level.Error, 'Opened')
    check('assign-type-mismatch', level.Error, 'Opened')
    config:set(vendor, severity, nil)
    config:set(vendor, status, nil)
    check('trailing-space', level.Error, 'None')
    check('unreachable-code', level.Error, 'None')
    check('code-after-break', level.Error, 'None')
    config:set(project, severity, { ['trailing-space'] = 'Warning!', ['unused-local'] = 'Warning' })
    config:set(project, status, { ['trailing-space'] = 'Any!', ['unused-local'] = 'Any' })
    check('trailing-space', level.Warning, 'Any')
    check('unused-local', level.Error, 'None')
    config:set(vendor, severity, { ['unused-*'] = 'Hint' })
    config:set(vendor, status, { ['unused-*'] = 'Opened' })
    check('unused-local', level.Hint, 'Opened')
    config:set(vendor, severity, nil)
    config:set(vendor, status, nil)
    config:set(vendor, oldSeverity, { unused = 'Fallback' })
    config:set(vendor, oldStatus, { unused = 'Fallback' })
    check('unused-local', level.Warning, 'Any')
end
