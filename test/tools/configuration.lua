local builder = require 'tools.build-config'
local template = require 'config.template'
local schema = require 'tools.config-schema'
local compatibility = require 'config.compatibility'
local json = ls.json

local files = assert(builder.build {})
lt.assertEquals(builder.build(files), files)
local manifest = json.decode(files['package.json'])
local props = manifest.contributes.configuration.properties
local en = json.decode(files['package.nls.json'])
local zh = json.decode(files['package.nls.zh-cn.json'])
local rc = json.decode(files['luarc.schema.json'])
local cn = json.decode(files['luarc.zh-cn.schema.json'])

local libraryVersions = 'Lua.runtime.libraryVersions'
lt.assertEquals(props[libraryVersions].type, 'object')
lt.assertEquals(props[libraryVersions].additionalProperties.type, 'string')
lt.assertEquals(rc.definitions[libraryVersions].additionalProperties.anyOf, { { type = 'string' }, { type = 'null' } })

for name, unit in pairs(template) do
    if unit.deprecated or unit.inactive then
        assert(not props[name], name)
        local key = name:sub(5)
        local sectionName, field = key:match('^([^.]+)%.(.+)$')
        local pattern = key:gsub('%.', '\\.')
        local ref = { ['$ref'] = '#/definitions/' .. name }
        for _, localized in ipairs { rc, cn } do
            local definition = localized.definitions[name]
            lt.assertEquals(definition.deprecated, unit.deprecated)
            assert(definition.doNotSuggest and definition.description, name)
            local prefix = localized == cn
                and (unit.deprecated and '（废弃）' or '（尚未恢复）')
                or (unit.deprecated and '(Deprecated)' or '(Not yet restored)')
            assert(ls.util.stringStartWith(definition.description, prefix), name)
            lt.assertEquals(definition.description, (localized == cn and zh or en)['config.' .. key])
            if unit.deprecated then
                lt.assertEquals(definition.deprecationMessage, definition.description)
            else
                assert(not definition.deprecationMessage, name)
            end
            for _, object in ipairs { localized, localized.definitions.rule } do
                assert(not object.properties[key])
                lt.assertEquals(object.patternProperties['^' .. pattern .. '$'], ref)
                lt.assertEquals(object.patternProperties['^Lua$'].patternProperties['^' .. pattern .. '$'], ref)
                lt.assertEquals(object.patternProperties['^Lua\\.' .. pattern .. '$'], ref)
                if sectionName then
                    local section = object.properties[sectionName] or object.patternProperties['^' .. sectionName .. '$']
                    assert(not section.properties[field])
                    lt.assertEquals(section.patternProperties['^' .. field .. '$'], ref)
                end
            end
        end
    elseif name:match '^Lua%.' then
        local key = name:sub(5)
        local id = 'config.' .. key
        local def = rc.definitions[name]
        assert(def and en[id] and zh[id], name)
        assert(not zh[id]:match '^（废弃）' and not zh[id]:match '^（尚未恢复）', name)
        assert(not en[id]:match '^%(Deprecated%)' and not en[id]:match '^%(Not yet restored%)', name)
        lt.assertEquals(def.description, en[id])
        lt.assertEquals(cn.definitions[name].description, zh[id])
        lt.assertEquals(rc.properties[key]['$ref'], '#/definitions/' .. name)
        assert(def.scope == nil)
        local group, field = key:match '^([^.]+)%.(.+)$'
        if group then
            lt.assertEquals(rc.properties[group].properties[field], rc.properties[key])
        end
        if key ~= 'workspace.folders' then
            lt.assertEquals(props[name].scope, 'window')
            lt.assertEquals(props[name].markdownDescription, '%' .. id .. '%')
            if unit.name == 'Hash' and not next(unit.default) then
                lt.assertEquals(json.encode(props[name].default), '{}')
            else
                lt.assertEquals(props[name].default, unit.default)
            end
        end
    else
        assert(not props[name])
    end
end

for id in files['package.json']:gmatch '%%(config%.[^%%"]+)%%' do
    assert(en[id] and zh[id], id)
end
assert(not files['luarc.schema.json']:find('%%config%.'))
assert(not files['luarc.zh-cn.schema.json']:find('%%config%.'))
assert(not props['Lua.workspace.folders'])
lt.assertEquals(props['Lua.workspace.addons'].items.type, 'string')
lt.assertEquals(props['Lua.workspace.addonOptions'].additionalProperties.properties.path.type, 'string')
lt.assertEquals(props['Lua.workspace.addonOptions'].additionalProperties.properties.features.type, 'object')
lt.assertEquals(props['Lua.workspace.imports'].default, { '*' })
lt.assertEquals(props['Lua.workspace.imports'].items.type, 'string')
lt.assertEquals(props['Lua.workspace.library'].type, 'array')
local libraryEntry = rc.definitions['Lua.workspace.library'].anyOf[2].additionalProperties.anyOf[2].properties
lt.assertEquals(libraryEntry.path.type, 'string')
lt.assertEquals(libraryEntry.ignoreDir.type, 'array')
lt.assertEquals(libraryEntry.ignoreDir.items.type, 'string')
for _, field in ipairs { 'inferParamType', 'maxUnionVariants', 'inferTableSize' } do
    local name = 'Lua.type.' .. field
    assert(not props[name])
    assert(rc.definitions[name].deprecated)
end
for _, settings in ipairs { props, rc.definitions, cn.definitions } do
    lt.assertEquals(settings['Lua.hint.paramName'].default, 'Literal')
    lt.assertEquals(settings['Lua.hint.maxTypeLength'].default, -1)
end
assert(json.isObject(props['Lua.format.defaultConfig'].default))
assert(not json.isObject(props['Lua.workspace.shared'].default))
lt.assertEquals(rc.definitions['Lua.runtime.pluginArgs'].anyOf[1].items.type, 'string')
assert(not rc.properties.nameStyle and not rc.properties.spell)
lt.assertEquals(rc.definitions['Lua.nameStyle.config'].additionalProperties.anyOf[1].anyOf[2].items.additionalProperties.type, 'string')
lt.assertEquals(rc.definitions['Lua.workspace.checkThirdParty'].anyOf[2].type, 'boolean')
assert(props['Lua.diagnostics.severity'].properties['cannot-infer-type'])
assert(not props['Lua.diagnostics.severity'].properties['no-unknown'])
for _, properties in ipairs { props, rc.definitions, cn.definitions } do
    local disable = properties['Lua.diagnostics.disable'].items.anyOf
    lt.assertEquals(disable[2].type, 'string')
    local names = ls.util.arrayToHash(disable[1].enum)
    for _, code in ipairs {
        'syntax-expected-expression', 'syntax-expected-end', 'syntax-break-outside-loop',
        'syntax-invalid-string-escape', 'syntax-set-const',
    } do
        assert(names[code], code)
    end
    for _, old in ipairs { 'miss-exp', 'miss-end', 'break-outside', 'err-esc', 'set-const', 'SET_CONST' } do
        assert(not names[old], old)
    end
    for old in pairs(compatibility.codes) do
        local current = compatibility.resolve(compatibility.codes, old)
        assert(not names[old] and names[current], old)
        for _, key in ipairs { 'Lua.diagnostics.severity', 'Lua.diagnostics.neededFileStatus' } do
            local choices = properties[key].properties
            assert(not choices[old] and choices[current], old)
        end
    end
end
for _, name in ipairs { 'package.json', 'luarc.schema.json', 'luarc.zh-cn.schema.json' } do
    assert(not files[name]:find('"redundant-return"', 1, true), name)
    assert(files[name]:find('"type-redundant-return-value"', 1, true), name)
end
lt.assertEquals(rc.definitions['Lua.diagnostics.severity'].additionalProperties.anyOf[2].type, 'null')
local rule = rc.definitions.rule
assert(rule.properties['diagnostics.enable'])
assert(not rule.properties['workspace.shared'])
assert(not rule.properties.workspace.properties.folders)
assert(not rule.properties.workspace.properties.library)
assert(not rule.properties.workspace.properties.dofileRoots)
lt.assertEquals(rc.definitions['Lua.workspace.dofileRoots'].type, 'array')
local jitSwitch = 'Lua.runtime.enableLuaJITExtensions'
lt.assertEquals(props[jitSwitch].default, false)
lt.assertEquals(rc.definitions[jitSwitch].default, false)
local environment = 'Lua.runtime.environment'
lt.assertEquals(props[environment].default, '')
lt.assertEquals(rc.definitions[environment].default, '')
assert(rule.properties['runtime.environment'])
local chainMode = 'Lua.runtime.optionalChainMode'
for _, setting in ipairs { props[chainMode], rc.definitions[chainMode] } do
    lt.assertEquals(setting.default, 'nil')
    lt.assertEquals(setting.enum, { 'nil', 'falsy' })
end
local symbols = rc.definitions['Lua.runtime.nonstandardSymbol'].items.enum
for _, token in ipairs {
    '...', '- ...', '+=', '+ +=', '- +=', 'in', '?.', '?.:', '?.(', '?.[', '??', 'ternary',
    '~>>', '~>>=', '..=', '~=', 'const', '->', 'number_underscore', 'line_directive', 'floor_division',
} do
    assert(ls.util.arrayHas(symbols, token))
end
assert(ls.util.arrayHas(props['Lua.runtime.nonstandardSymbol'].items.enum, 'floor_division'))
assert(not ls.util.arrayHas(props['Lua.runtime.nonstandardSymbol'].items.enum, '...'))

do
    local key = 'Lua.fixture.old'
    compatibility.keys[key] = 'Lua.runtime.version'
    local cleanup <close> = function ()
        compatibility.keys[key] = nil
    end
    local legacy = schema.luarc(en)
    assert(not legacy.properties['fixture.old'])
    lt.assertEquals(legacy.patternProperties['^fixture\\.old$'], legacy.properties['runtime.version'])
end

local merged = assert(builder.build {
    ['package.json'] = [[{
        "name": "extension",
        "contributes": {
            "commands": [{"command": "keep"}],
            "configuration": [
                {"title": "Lua", "properties": {"Lua.runtime.version": {}, "Lua.diagnostics.groupSeverity": {}, "Lua.type.inferParamType": {}, "Lua.type.maxUnionVariants": {}, "Lua.type.inferTableSize": {}, "other.setting": {"type": "string"}}},
                {"title": "Workspace", "properties": {"Lua.workspace.library": {"scope": "resource"}, "Lua.diagnostics.groupFileStatus": {}}}
            ]
        }
    }]],
    ['package.nls.json'] = '{"extension.title": "Keep"}',
})
local updated = json.decode(merged['package.json'])
local groups = updated.contributes.configuration
for _, group in ipairs(groups) do
    assert(not group.properties['Lua.diagnostics.groupSeverity'])
    assert(not group.properties['Lua.diagnostics.groupFileStatus'])
    assert(not group.properties['Lua.type.inferParamType'])
    assert(not group.properties['Lua.type.maxUnionVariants'])
    assert(not group.properties['Lua.type.inferTableSize'])
end
lt.assertEquals(updated.name, 'extension')
lt.assertEquals(updated.contributes.commands[1].command, 'keep')
lt.assertEquals(groups[1].properties['other.setting'].type, 'string')
lt.assertEquals(groups[2].properties['Lua.workspace.library'].scope, 'window')
lt.assertEquals(groups[2].properties['Lua.workspace.shared'].scope, 'window')
lt.assertEquals(groups[2].properties['Lua.workspace.dofileRoots'].scope, 'window')
assert(not groups[1].properties['Lua.workspace.library'])
lt.assertEquals(json.decode(merged['package.nls.json'])['extension.title'], 'Keep')
lt.assertEquals(builder.build(merged), merged)
assert(not builder.build { ['package.json'] = '{' })
assert(not builder.build { ['package.json'] = '{"contributes":{"configuration":false}}' })
assert(not builder.build { ['package.nls.json'] = '[]' })
