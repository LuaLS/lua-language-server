local guide = require 'parser.guide'
local valueCache = require 'vm.value-cache'
local globalBinding = require 'vm.global-binding'
local classField = require 'vm.class-field'

---@alias VM.EnvironmentClass { uri: Uri, node: integer, name: string }
---@alias VM.EnvironmentFields table<string, VM.EnvironmentClass|false>
---@class VM.ValueCache
---@field environmentFields? VM.EnvironmentFields

---@param vm VM
---@param fields VM.EnvironmentFields
---@param owner VM.EnvironmentClass
local function addFields(vm, fields, owner)
    for source, nodes in pairs(vm:getClassDeclarations(owner.name) or {}) do
        local ast = assert(vm.files[source])
        for _, class in ipairs(nodes) do
            local entries = classField.fieldIndex(ast, class, true, vm.memberPermissions[source])
            for _, entry in ipairs(entries.all) do
                local key = ast.first[entry]
                local name = ast.data[key]
                if type(name) == 'string' and not entries.nonPublic[entry]
                and (ast.kind[key] == 'cat-entry-name' or ast.kind[key] == 'cat-string') then
                    local old = fields[name]
                    if old == nil then
                        fields[name] = owner
                    elseif old and old.name ~= owner.name then
                        fields[name] = false
                    end
                end
            end
        end
    end
end

---@async
---@param vm VM
---@return VM.EnvironmentFields
local function index(vm)
    local cache = valueCache.current(vm)
    if cache.environmentFields then return cache.environmentFields end
    local fields = {}
    for uri in pairs(vm:getDeclarations('name-use:_ENV') or {}) do
        local graph = assert(vm:getBindings(uri))
        local ast = assert(vm.files[uri])
        for binding, class in pairs(graph.classTypes) do
            local write = graph.globalWrites[binding]
            local node = write and write.initializer or graph.declaredInitializers[binding]
            if type(node) ~= 'number' or write?.conditional then goto continue end
            while ast.kind[node] == 'paren' do node = ast.first[node] end
            if ast.kind[node] ~= 'read' or ast.data[node] ~= '_ENV' then goto continue end
            local name = ast.data[class]
            if type(name) == 'string' and vm.fileDeclarations[uri]?['class:' .. name]
            and globalBinding.isSharedEnvironment(vm, uri, node) then
                addFields(vm, fields, { uri = uri, node = class, name = name })
            end
            ::continue::
        end
    end
    cache.environmentFields = fields
    return fields
end

--- 判断是否有共享环境的具名字段需要核对实际写入。
---@async
---@param vm VM
---@param name string
---@return boolean
function ls.vm.hasEnvironmentKey(vm, name)
    return not not index(vm)[name]
end

--- 查询共享环境别名在当前文件可见的公开具名声明。
---@async
---@param vm VM
---@param uri Uri
---@param name string
---@return VM.RecordField?
function ls.vm.environmentDeclaration(vm, uri, name)
    local owner = index(vm)[name]
    if not owner then return nil end
    local classes = vm:getBoundClasses(uri, owner.uri, owner.node)
    local sources
    local value, complete, status = classField.evaluateClassField(vm, classes, name, false, nil, {
        source = 'declarations',
        hideNonPublic = true,
        onDefinitions = function (locations)
            sources = locations
        end,
    })
    if complete and status == 'found' and sources then
        return { name = name, value = value, sources = sources }
    end
end

--- 将共享环境声明补入裸名或环境表的补全候选。
---@async
---@param vm VM
---@param uri Uri
---@param names table<string, true>
---@param receiver? integer
---@param records? table<string, VM.RecordField[]>
function ls.vm.completeEnvironmentDeclarations(vm, uri, names, receiver, records)
    local fields = index(vm)
    if not next(fields) or receiver and not globalBinding.isSharedEnvironment(vm, uri, receiver) then return end
    for name, owner in pairs(fields) do
        if not owner or not receiver and names[name] then goto continue end
        local field = ls.vm.environmentDeclaration(vm, uri, name)
        if not field then goto continue end
        names[name] = true
        if records and receiver then
            local candidates = {}
            if vm:hasEnvironmentMemberValue(uri, receiver, receiver, name) then
                local offset = guide.getRange(assert(vm.files[uri]), receiver)
                for _, actual in ipairs(vm:getGlobalCompletionInfo(uri, offset, name)) do
                    candidates[#candidates+1] = {
                        name = name, value = actual.value, sources = { [actual.uri] = { actual.node } },
                    }
                end
            end
            records[name] = candidates[1] and candidates or { field }
        end
        ::continue::
    end
end
