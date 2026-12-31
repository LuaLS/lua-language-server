local parser = require 'parser'
local classField = require 'vm.class-field'
local converter = require 'tools.position-converter'
local host = require 'metaprogram.host'
local M = {}

---@class Meta.ApiDocument
---@field uri Uri
---@field ast LuaParser.Ast
---@field text string
---@field notes table<integer, string>
---@field file { uri: Uri }
---@field positionConverter PositionConverter

---@type table<string, Meta.ApiDocument>
local localized = {}
---@type table<Uri, Meta.ApiDocument>
local sources = {}

---@param uri Uri
---@param text string
---@return Meta.ApiDocument
local function document(uri, text)
    local ast = parser.parse(text, { version = 'Lua 5.5' })
    ---@type Meta.ApiDocument
    local doc = {
        uri = uri, text = text, file = { uri = uri },
        ast = ast, notes = require 'feature.documentation'.fieldNotes(ast),
        positionConverter = converter.parse(text),
    }
    sources[uri] = doc
    return doc
end

local function directory()
    local version = ls.env.version == '<Unknown>' and 'unversioned' or ls.env.version
    return ls.env.META_URI / version / 'metaprogram'
end

local policy = setmetatable({ basic = 'default' }, {
    __index = function (_, name)
        local owner, key = name:match('^(%w+)%.(.+)$')
        if host.common[name] or host.fields[owner]?[key] then return 'default' end
        return 'disable'
    end,
})

---@type table<string, table<Uri, Meta.ApiDocument>>
local libraries = {}

local function standardDocuments()
    local builder = New 'MetaBuilder' ('Lua 5.5', ls.locale.resolve(), 'utf-8')
    local key = builder:getCacheKey()
    if libraries[key] then return libraries[key] end
    local documents = {}
    builder.builtin = policy
    local function compile(name)
        builder.library = name
        local filename = name .. '.lua'
        local text = builder:compileFile(assert(ls.fs.read(ls.env.ROOT_URI / 'meta' / 'template' / filename)))
        local uri = directory() / key / filename
        if ls.fs.read(uri) == text or ls.fs.write(uri, text) then
            documents[uri] = document(uri, text)
        end
    end
    compile('basic')
    for name in pairs(host.fields) do compile(name) end
    libraries[key] = documents
    return documents
end

--- 取得当前语言的元编程声明快照。
---@return Meta.ApiDocument
function M.source()
    local language = ls.locale.resolve()
    if localized[language] then return localized[language] end
    local template = ls.env.ROOT_URI / 'meta' / 'metaprogram.lua'
    local text = assert(ls.fs.read(template))
    local uri = template
    if language ~= 'en-us' then
        local translated = text:gsub('(%-%-%- )([^\r\n]+)', function (prefix, note)
            return prefix .. ls.locale.get(note, language)
        end):gsub('( # )([^\r\n]+)', function (prefix, note)
            return prefix .. ls.locale.get(note, language)
        end)
        local path = directory() / language / 'api.lua'
        if ls.fs.read(path) == translated or ls.fs.write(path, translated) then
            uri, text = path, translated
        end
    end
    local doc = document(uri, text)
    localized[language] = doc
    return doc
end

--- 取得元编程声明文件的只读文本和位置转换信息。
---@param uri Uri
---@return Meta.ApiDocument?
function M.document(uri)
    return sources[uri]
end

---@class Meta.Library
---@field vm VM
---@field source Meta.ApiDocument
---@field documents table<Uri, Meta.ApiDocument>
---@field standard table<string, VM.RecordField>
---@field types table<string, VM.Type>
---@field members table<string, table<string, VM.RecordField>>
---@field environments table<string, VM.Type>
---@field legacy? table<string, VM.RecordField>
local library = {}
library.__index = library

--- 将宿主声明加载到独立的编辑 VM 中。
---@param vm VM
---@return Meta.Library
function M.install(vm)
    local doc = M.source()
    local documents = { [doc.uri] = doc }
    for uri, source in pairs(standardDocuments()) do
        documents[uri] = source
    end
    local root = { kind = 'builtin', priority = -100, uri = doc.uri }
    local resolve = vm.resolveTypeRoot
    vm.resolveTypeRoot = function (uri)
        if documents[uri] then return root end
        return resolve?(uri)
    end
    for uri, source in pairs(documents) do
        vm:publish(uri, source.ast)
    end
    return setmetatable({
        vm = vm, source = doc, types = {}, members = {},
        documents = documents, standard = {}, environments = {},
    }, library)
end

--- 供签名和文档查询读取当前声明。
---@param uri Uri
---@return Meta.ApiDocument?
function library:getDocument(uri)
    return self.documents[uri]
end

--- 获取沙盒开放的标准库全局名及其声明位置。
---@async
---@param name string
---@return VM.RecordField?
function library:global(name)
    if not host.common[name] then return nil end
    if self.standard[name] then return self.standard[name] end
    local locations = self.vm:getDeclarations('global:' .. name)
    if not locations then return nil end
    for _, candidate in ipairs(self.vm:getGlobalCompletionInfo(self.source.uri, 0, name)) do
        if candidate.value and self.documents[candidate.uri] then
            local field = { name = name, value = candidate.value, sources = { [candidate.uri] = locations[candidate.uri] } }
            self.standard[name] = field
            return field
        end
    end
    return nil
end

--- 按宿主声明位置解析元编程类型。
---@async
---@param name string
---@return VM.Type
function library:type(name)
    if not self.types[name] then
        local classes = self.vm:getTypeDeclarations(self.source.uri, name)
        self.types[name] = ls.vm.createType(name, classes)
    end
    return self.types[name]
end

--- 按声明查询宿主成员，保留字段来源供补全和导航使用。
---@async
---@param name string
---@return table<string, VM.RecordField>
function library:fields(name)
    if not self.members[name] then
        local fields = {}
        local classes = self:type(name).classes or {}
        for _, key in ipairs(classField.classFieldNames(self.vm, classes, nil, nil, nil, 'all') or {}) do
            fields[key] = classField.record(self.vm, classes, key)
        end
        self.members[name] = fields
    end
    return self.members[name]
end

--- 按入口组合显式 api 表，沿用裸名的宿主声明和标准库白名单。
---@async
---@param owner string
---@return VM.Type
function library:environment(owner)
    if not self.environments[owner] then
        local fields = {}
        if self.vm.chunkArguments then
            fields[#fields+1] = { name = 'lua', value = self.vm.chunkArguments[1] }
        end
        for name in pairs(host.common) do
            local field = self:global(name)
            if field then fields[#fields+1] = field end
        end
        local api = ls.vm.createRecord(fields)
        self.environments[owner] = ls.vm.createFallback(self.vm, self.source.uri, api, self:type(owner)) or api
    end
    return self.environments[owner]
end

local contexts = {
    value = 'AliasValue', hover = 'AliasHover',
    completion = 'AliasCompletion', definition = 'AliasDefinition',
}

--- 将宿主在别名体外层注入的名字绑定到当前事件的类型。
---@async
---@param block table
function library:bindAlias(block)
    local context = contexts[block.event]
    local value = self:type(context)
    if block.event == 'value' then
        self.legacy = self:fields('AliasCompatibility')
        local fields = {}
        for _, field in pairs(self.legacy) do fields[#fields+1] = field end
        value = ls.vm.createFallback(self.vm, self.source.uri, ls.vm.createRecord(fields), value) or value
    end
    self.vm.chunkArguments = { value }
    ---@async
    self.vm.resolveEnvironment = function (_, uri, _, name)
        if uri == self.source.uri then return nil, nil end
        if name == 'api' then return self:environment('AliasHost'), true end
        if name == 'lua' then return value, true end
        if block.typeParameters?[name] then return self:type('Node'), true end
        if block.event == 'value' and (name == 'args' or name == 'value' or name == 'moduleReturn') then
            return self:fields(context)[name]?.value, true
        end
        local field = self:fields('AliasHost')[name]
        if field then return field.value, true end
        return nil, nil
    end
end

local callbacks = {
    diagnostic = 'DiagnosticHost', hover = 'HoverHost', definition = 'DefinitionHost',
    ['function'] = 'SharedHost',
}

--- 取得当前回调可使用的宿主接口类型名。
---@param entry table
---@return string
function M.hostType(entry)
    if entry.block.event then return contexts[entry.block.event] end
    if entry.block.kind == 'diagnostic' and entry.options?.fileOnly then return 'FileDiagnosticHost' end
    return callbacks[entry.block.kind] or 'Host'
end

return M
