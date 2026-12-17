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

for name, unit in pairs(template) do
    if name:match '^Lua%.' then
        local key = name:sub(5)
        local id = 'config.' .. key
        local def = rc.definitions[name]
        assert(def and en[id] and zh[id], name)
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
assert(props['Lua.type.inferParamType'].deprecationMessage)
assert(rc.definitions['Lua.type.inferParamType'].deprecated)
assert(json.isObject(props['Lua.format.defaultConfig'].default))
assert(not json.isObject(props['Lua.workspace.shared'].default))
lt.assertEquals(props['Lua.runtime.pluginArgs'].anyOf[1].items.type, 'string')
lt.assertEquals(props['Lua.nameStyle.config'].additionalProperties.anyOf[2].items.additionalProperties.type, 'string')
lt.assertEquals(rc.definitions['Lua.workspace.checkThirdParty'].anyOf[2].type, 'boolean')
assert(props['Lua.diagnostics.severity'].properties['cannot-infer-type'])
assert(not props['Lua.diagnostics.severity'].properties['no-unknown'])
lt.assertEquals(rc.definitions['Lua.diagnostics.severity'].additionalProperties.anyOf[2].type, 'null')
local rule = rc.definitions.rule
assert(rule.properties['diagnostics.enable'])
assert(not rule.properties['workspace.shared'])
assert(not rule.properties.workspace.properties.folders)
assert(not rule.properties.workspace.properties.library)
local symbols = rc.definitions['Lua.runtime.nonstandardSymbol'].items.enum
for _, token in ipairs { '...', '- ...', '+=', '+ +=', '- +=' } do
    assert(ls.util.arrayHas(symbols, token))
end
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
                {"title": "Lua", "properties": {"Lua.runtime.version": {}, "other.setting": {"type": "string"}}},
                {"title": "Workspace", "properties": {"Lua.workspace.library": {"scope": "resource"}}}
            ]
        }
    }]],
    ['package.nls.json'] = '{"extension.title": "Keep"}',
})
local updated = json.decode(merged['package.json'])
local groups = updated.contributes.configuration
lt.assertEquals(updated.name, 'extension')
lt.assertEquals(updated.contributes.commands[1].command, 'keep')
lt.assertEquals(groups[1].properties['other.setting'].type, 'string')
lt.assertEquals(groups[2].properties['Lua.workspace.library'].scope, 'window')
lt.assertEquals(groups[2].properties['Lua.workspace.shared'].scope, 'window')
assert(not groups[1].properties['Lua.workspace.library'])
lt.assertEquals(json.decode(merged['package.nls.json'])['extension.title'], 'Keep')
lt.assertEquals(builder.build(merged), merged)
assert(not builder.build { ['package.json'] = '{' })
assert(not builder.build { ['package.json'] = '{"contributes":{"configuration":false}}' })
assert(not builder.build { ['package.nls.json'] = '[]' })
