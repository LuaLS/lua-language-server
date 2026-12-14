local files  = require 'files'
local await  = require 'await'
local guide  = require 'parser.guide'
---@class vm
local vm     = require 'vm.vm'
local config = require 'config'
local util   = require 'utility'

---@class parser.object
---@field package _castTargetHead? parser.object | vm.global | false
---@field package _validVersions? table<string, boolean>
---@field package _deprecated? parser.object | false
---@field package _async? boolean
---@field package _nodiscard? boolean

---获取class与alias
---@param suri uri
---@param name? string
---@return parser.object[]
function vm.getDocSets(suri, name)
    if name then
        local globalVar = vm.getGlobal('type', name)
        if not globalVar then
            return {}
        end
        return globalVar:getSets(suri)
    else
        return vm.getGlobalSets(suri, 'type')
    end
end

---@param uri uri
---@return boolean
function vm.isMetaFile(uri)
    local status = files.getState(uri)
    if not status then
        return false
    end
    local cache = files.getCache(uri)
    if not cache then
        return false
    end
    if cache.isMeta ~= nil then
        return cache.isMeta
    end
    cache.isMeta = false
    if not status.ast.docs then
        return false
    end
    for _, doc in ipairs(status.ast.docs) do
        if doc.type == 'doc.meta' then
            cache.isMeta = true
            cache.metaName = doc.name
            return true
        end
    end
    return false
end

---@param uri uri
---@return string?
function vm.getMetaName(uri)
    if not vm.isMetaFile(uri) then
        return nil
    end
    local cache = files.getCache(uri)
    if not cache then
        return nil
    end
    if not cache.metaName then
        return nil
    end
    return cache.metaName[1]
end

---@param uri uri
---@return boolean
function vm.isMetaFileRequireable(uri)
    if not vm.isMetaFile(uri) then
        return false
    end
    return vm.getMetaName(uri) ~= '_'
end

---@param doc parser.object
---@return table<string, boolean>?
function vm.getValidVersions(doc)
    if doc.type ~= 'doc.version' then
        return
    end
    ---@cast doc parser.doc.version
    if doc._validVersions then
        return doc._validVersions
    end
    local valids = {
        ['Lua 5.1'] = false,
        ['Lua 5.2'] = false,
        ['Lua 5.3'] = false,
        ['Lua 5.4'] = false,
        ['Lua 5.5'] = false,
        ['LuaJIT']  = false,
    }
    for _, version in ipairs(doc.versions) do
        if version.ge and type(version.version) == 'number' then
            for ver in pairs(valids) do
                local verNumber = tonumber(ver:sub(-3))
                if verNumber and verNumber >= version.version then
                    valids[ver] = true
                end
            end
        elseif version.le and type(version.version) == 'number' then
            for ver in pairs(valids) do
                local verNumber = tonumber(ver:sub(-3))
                if verNumber and verNumber <= version.version then
                    valids[ver] = true
                end
            end
        elseif type(version.version) == 'number' then
            valids[('Lua %.1f'):format(version.version)] = true
        elseif 'JIT' == version.version then
            valids['LuaJIT'] = true
        end
    end
    if valids['Lua 5.1'] then
        valids['LuaJIT'] = true
    end
    doc._validVersions = valids
    return valids
end

---@param value parser.object
---@return parser.object?
local function getDeprecated(value)
    if not value.bindDocs then
        return nil
    end
    if value._deprecated ~= nil then
        return value._deprecated or nil
    end
    for _, doc in ipairs(value.bindDocs) do
        if doc.type == 'doc.deprecated' then
            value._deprecated = doc
            return doc
        elseif doc.type == 'doc.version' then
            local valids = vm.getValidVersions(doc)
            if valids and not valids[config.get(guide.getUri(value), 'Lua.runtime.version')] then
                value._deprecated = doc
                return doc
            end
        end
    end
    if value.type == 'function' then
        local doc = getDeprecated(value.parent)
        if doc then
            value._deprecated = doc
            return doc
        end
    end
    value._deprecated = false
    return nil
end

---@param value parser.object
---@param deep boolean?
---@return parser.object?
function vm.getDeprecated(value, deep)
    if deep then
        local defs = vm.getDefs(value)
        if #defs == 0 then
            return nil
        end
        local deprecated
        for _, def in ipairs(defs) do
            if def.type == 'setglobal'
            or def.type == 'setfield'
            or def.type == 'setmethod'
            or def.type == 'setindex'
            or def.type == 'tablefield'
            or def.type == 'tableindex' then
                deprecated = getDeprecated(def)
                if not deprecated then
                    return nil
                end
            end
        end
        return deprecated
    else
        return getDeprecated(value)
    end
end

---@param  value parser.object
---@param  propagate boolean
---@param  deepLevel integer?
---@return boolean
local function isAsync(value, propagate, deepLevel)
    if value.type == 'function' then
        if value._async ~= nil then --already calculated, directly return
            return value._async
        end
        local asyncCache
        if propagate then
            asyncCache = vm.getCache 'async.propagate'
            local result = asyncCache[value]
            if result ~= nil then
                return result
            end
        end
        if value.bindDocs then --try parse the annotation
            for _, doc in ipairs(value.bindDocs) do
                if doc.type == 'doc.async' then
                    value._async = true
                    return true
                end
            end
        end
        if propagate then -- if enable async propagation, try check calling functions
            if deepLevel and deepLevel > 50 then
                return false
            end
            local isAsyncCall = vm.isAsyncCall
            local callingAsync = guide.eachSourceType(value, 'call', function (source)
                local parent = guide.getParentFunction(source)
                if parent ~= value then
                    return nil
                end
                local nextLevel = (deepLevel or 1) + 1
                local ok = isAsyncCall(source, nextLevel)
                if ok then --if any calling function is async, directly return
                    return ok
                end
                --if not, try check the next calling function
                return nil
            end)
            if callingAsync then
                asyncCache[value] = true
                return true
            end
            asyncCache[value] = false
        end
        value._async = false
        return false
    end
    if value.type == 'main' then
        return true
    end
    return value.async == true
end

---@param value parser.object
---@param deep  boolean?
---@param deepLevel integer?
---@return boolean
function vm.isAsync(value, deep, deepLevel)
    local uri = guide.getUri(value)
    local propagate = config.get(uri, 'Lua.hint.awaitPropagate')
    if isAsync(value, propagate, deepLevel) then
        return true
    end
    if deep then
        local defs = vm.getDefs(value)
        if #defs == 0 then
            return false
        end
        for _, def in ipairs(defs) do
            if isAsync(def, propagate, deepLevel) then
                return true
            end
        end
    end
    return false
end

---@param value parser.object
---@return boolean
local function isNoDiscard(value)
    if value.type == 'function' then
        if not value.bindDocs then
            return false
        end
        if value._nodiscard ~= nil then
            return value._nodiscard
        end
        for _, doc in ipairs(value.bindDocs) do
            if doc.type == 'doc.nodiscard' then
                value._nodiscard = true
                return true
            end
        end
        value._nodiscard = false
        return false
    end
    return false
end

---@param value parser.object
---@param deep boolean?
---@return boolean
function vm.isNoDiscard(value, deep)
    if isNoDiscard(value) then
        return true
    end
    if deep then
        local defs = vm.getDefs(value)
        if #defs == 0 then
            return false
        end
        for _, def in ipairs(defs) do
            if isNoDiscard(def) then
                return true
            end
        end
    end
    return false
end

---@param param parser.object
---@return boolean
local function isCalledInFunction(param)
    if not param.ref then
        return false
    end
    local func = guide.getParentFunction(param)
    for _, ref in ipairs(param.ref) do
        if ref.type == 'getlocal' then
            if  ref.parent.type == 'call'
            and guide.getParentFunction(ref) == func then
                return true
            end
            if  ref.parent.type == 'callargs'
            and ref.parent[1] == ref
            and guide.getParentFunction(ref) == func then
                if ref.parent.parent.node.special == 'pcall'
                or ref.parent.parent.node.special == 'xpcall' then
                    return true
                end
            end
        end
    end
    return false
end

---@param node parser.object
---@param index integer
---@return boolean
local function isLinkedCall(node, index)
    for _, def in ipairs(vm.getDefs(node)) do
        if def.type == 'function' then
            local param = def.args and def.args[index]
            if param then
                if isCalledInFunction(param) then
                    return true
                end
            end
        end
    end
    return false
end

---@param node parser.object
---@param index integer
---@return boolean
function vm.isLinkedCall(node, index)
    return isLinkedCall(node, index)
end

---@param call parser.object
---@param deepLevel integer?
---@return boolean
function vm.isAsyncCall(call, deepLevel)
    if vm.isAsync(call.node, true, deepLevel) then
        return true
    end
    if not call.args then
        return false
    end
    for i, arg in ipairs(call.args) do
        if  vm.isAsync(arg, true, deepLevel)
        and isLinkedCall(call.node, i) then
            return true
        end
    end
    return false
end

---@param doc parser.object
---@param results table[]
local function makeDiagRange(doc, results)
    local names
    if doc.names then
        names = {}
        for _, nameUnit in ipairs(doc.names) do
            local name = nameUnit[1]
            names[name] = true
        end
    end
    local row = guide.rowColOf(doc.start)
    if doc.mode == 'disable-next-line' then
        results[#results+1] = {
            mode   = 'disable',
            names  = names,
            row    = row + 1,
            source = doc,
        }
        results[#results+1] = {
            mode   = 'enable',
            names  = names,
            row    = row + 2,
            source = doc,
        }
    elseif doc.mode == 'disable-line' then
        results[#results+1] = {
            mode   = 'disable',
            names  = names,
            row    = row,
            source = doc,
        }
        results[#results+1] = {
            mode   = 'enable',
            names  = names,
            row    = row + 1,
            source = doc,
        }
    elseif doc.mode == 'disable' then
        results[#results+1] = {
            mode   = 'disable',
            names  = names,
            row    = row + 1,
            source = doc,
        }
    elseif doc.mode == 'enable' then
        results[#results+1] = {
            mode   = 'enable',
            names  = names,
            row    = row + 1,
            source = doc,
        }
    end
end

---@param uri uri
---@param position integer
---@param name string
---@param err? boolean
---@return boolean
function vm.isDiagDisabledAt(uri, position, name, err)
    local status = files.getState(uri)
    if not status then
        return false
    end
    if not status.ast.docs then
        return false
    end
    local cache = files.getCache(uri)
    if not cache then
        return false
    end
    if not cache.diagnosticRanges then
        cache.diagnosticRanges = {}
        for _, doc in ipairs(status.ast.docs) do
            if doc.type == 'doc.diagnostic' then
                makeDiagRange(doc, cache.diagnosticRanges)
            end
        end
        table.sort(cache.diagnosticRanges, function (a, b)
            return a.row < b.row
        end)
    end
    if #cache.diagnosticRanges == 0 then
        return false
    end
    local myRow = guide.rowColOf(position)
    local count = 0
    for _, range in ipairs(cache.diagnosticRanges) do
        if range.row <= myRow then
            if (range.names and range.names[name])
            or (not range.names and not err) then
                if range.mode == 'disable' then
                    count = count + 1
                elseif range.mode == 'enable' then
                    count = count - 1
                end
            end
        else
            break
        end
    end
    return count > 0
end

---@param doc parser.object
---@return (parser.object | vm.global)?
function vm.getCastTargetHead(doc)
    if doc._castTargetHead ~= nil then
        return doc._castTargetHead or nil
    end
    local name = doc.name[1]:match '^[^%.]+'
    if not name then
        doc._castTargetHead = false
        return nil
    end
    local loc = guide.getLocal(doc, name, doc.start)
    if loc then
        doc._castTargetHead = loc
        return loc
    end
    local globalVar = vm.getGlobal('variable', name)
    if globalVar then
        doc._castTargetHead = globalVar
        return globalVar
    end
    return nil
end

---@param doc parser.object
---@param key string
---@return boolean
function vm.docHasAttr(doc, key)
    if not doc.docAttr then
        return false
    end
    for _, name in ipairs(doc.docAttr.names) do
        if name[1] == key then
            return true
        end
    end
    return false
end

---@param obj any
---@return parser.doc.default?
local function asDocDefault(obj)
    return type(obj) == 'table' and obj.type == 'doc.default' and obj or nil
end

---@param src parser.object
---@return string | number | boolean | nil
local function getDocFieldLiteralKey(src)
    local keyObj = src.field or src.name
    if keyObj and keyObj.type == 'doc.type' then
        if keyObj.types and #keyObj.types == 1 then
            return guide.getKeyNameOfLiteral(keyObj.types[1])
        end
        return nil
    end
    return guide.getKeyName(keyObj)
end

---@param current parser.doc.default | false | nil
---@param def parser.doc.default?
---@return parser.doc.default | false
local function mergeDefault(current, def)
    if not def then
        return false
    end
    return (current == nil or (current and current.raw == def.raw)) and def or false
end

local getDefault

---@param name string
---@return table
local function getCache(name)
    return (vm.cacheVersion == files.globalVersion and vm.cache[name]) or vm.getCache(name)
end

---@param target vm.object
---@param skip parser.object
---@param list? parser.object[]
---@return parser.object[]?
local function collectFuncSources(target, skip, list)
    for n in vm.compileNode(target):eachObject() do
        if (n.type == 'doc.type.function' or n.type == 'function')
        and n ~= skip and n.args then
            ---@cast n parser.object
            list = list or {}
            list[#list+1] = n
        end
    end
    return list
end

local ParentDefaultDocs = util.arrayToHash { 'doc.overload', 'doc.type', 'doc.class', 'doc.module' }

---@param docs parser.object[]?
---@param allowed? table<string, boolean>
---@return boolean
local function hasDocType(docs, allowed)
    if docs then
        for i = 1, #docs do
            local tp = docs[i].type
            if tp == 'doc.overload' or (allowed and allowed[tp]) then
                return true
            end
        end
    end
    return false
end

---@param parent parser.object
---@param suri uri
---@return vm.global[] | false
local function getParentExtClasses(parent, suri)
    local node = parent.node
    if not node and parent.type ~= 'tablefield' then
        return false
    end
    local extCache = getCache 'getDefaultExt'
    local cacheKey = node and node.type == 'getlocal' and node.node or nil
    if cacheKey then
        local cached = extCache[cacheKey]
        if cached ~= nil then
            return cached
        end
    end

    local classDef = vm.getParentClass(parent)
    if not classDef then
        if cacheKey then
            extCache[cacheKey] = false
        end
        return false
    end

    local byUri = extCache[suri]
    if not byUri then
        byUri = {}
        extCache[suri] = byUri
    end
    local exts = byUri[classDef]
    if exts == nil then
        for _, set in ipairs(classDef:getSets(suri)) do
            if set.type == 'doc.class' and set.extends then
                for _, ext in ipairs(set.extends) do
                    local extClass = ext[1] and vm.getGlobal('type', ext[1])
                    if extClass then
                        exts = exts or {}
                        exts[#exts+1] = extClass
                    end
                end
            end
        end
        exts = exts or false
        byUri[classDef] = exts
    end
    if cacheKey then
        extCache[cacheKey] = exts
    end
    return exts
end

---@param func parser.object
---@return table | false
local function getFuncDefaultInfo(func)
    local funcCache = getCache 'getDefaultFunc'
    local info = funcCache[func]
    if info ~= nil then
        return info
    end

    local parent = func.parent
    if not parent or ((parent.type == 'local' or parent.type == 'setglobal') and parent.value == func) then
        if not hasDocType(func.bindDocs) and not (parent and hasDocType(parent.bindDocs, ParentDefaultDocs)) then
            funcCache[func] = false
            return false
        end
    end

    local direct = collectFuncSources(func, func)
    local exts   = parent and getParentExtClasses(parent, guide.getUri(func)) or false
    if not direct and not exts then
        funcCache[func] = false
        return false
    end

    info = {
        direct = direct or false,
        exts   = exts,
        base   = nil,
    }
    funcCache[func] = info
    return info
end

---@param func parser.object
---@param info table
---@return parser.object[] | false
local function getBaseFuncList(func, info)
    if info.base ~= nil then
        return info.base
    end
    local key = info.exts and func.parent and vm.getKeyName(func.parent)
    if not key then
        info.base = false
        return false
    end
    local suri = guide.getUri(func)
    local base
    for i = 1, #info.exts do
        vm.getClassFields(suri, info.exts[i], key, function (field)
            base = collectFuncSources(field, func, base)
        end)
    end
    info.base = base or false
    return info.base
end

---@param list parser.object[]
---@param source parser.object
---@param aindex integer
---@param mark? table<parser.object, true>
---@return parser.doc.default | false | nil
---@return table<parser.object, true>?
local function checkFuncListParamDefault(list, source, aindex, mark)
    local found
    for i = 1, #list do
        local arg = list[i].args[aindex]
        if arg and arg ~= source then
            mark = mark or {}
            mark[source] = true
            found = mergeDefault(found, getDefault(arg, mark))
            if found == false then
                return false, mark
            end
        end
    end
    return found, mark
end

---@param source parser.object
---@param mark? table<parser.object, true>
---@return parser.doc.default?
local function resolveLocalParamDefault(source, mark)
    if source.bindDocs then
        for i = #source.bindDocs, 1, -1 do
            local doc = source.bindDocs[i]
            if doc.type == 'doc.param' and doc.param[1] == source[1] then
                local def = asDocDefault(doc.default)
                if def then
                    return def
                end
                break
            end
        end
    end
    local funcargs = source.parent
    local func = funcargs.parent
    if not func or func.type ~= 'function' then
        return nil
    end

    local info = getFuncDefaultInfo(func)
    if not info then
        return nil
    end

    local aindex = util.arrayIndexOf(funcargs, source)
    if not aindex then
        return nil
    end

    local found
    if info.direct then
        found, mark = checkFuncListParamDefault(info.direct, source, aindex, mark)
        if found ~= nil then
            return found or nil
        end
    end

    local base = getBaseFuncList(func, info)
    if base then
        found = checkFuncListParamDefault(base, source, aindex, mark)
    end
    return found or nil
end

---@param source parser.object
---@return parser.doc.default?
local function resolveFieldDefault(source)
    local key = guide.getKeyName(source)
    if key ~= nil then
        local exactFound, indexFound
        for _, src in ipairs(vm.getNodesOfParentNode(source.node, key)) do
            if src.type == 'doc.field' or src.type == 'doc.type.field' then
                local def = asDocDefault(src.default)
                if getDocFieldLiteralKey(src) == key then
                    exactFound = mergeDefault(exactFound, def)
                else
                    indexFound = mergeDefault(indexFound, def)
                end
            end
        end
        if exactFound ~= nil then
            return exactFound or nil
        end
        return indexFound or nil
    end
    if not source.index then
        return nil
    end
    local keyNode = vm.compileNode(source.index)
    local indexFound
    for k in keyNode:eachObject() do
        if k.type == 'global' and k.cate == 'type' then
            ---@cast k vm.global
            for _, src in ipairs(vm.getNodesOfParentNode(source.node, k)) do
                if src.type == 'doc.field' or src.type == 'doc.type.field' then
                    indexFound = mergeDefault(indexFound, asDocDefault(src.default))
                end
            end
        end
    end
    if indexFound == nil then
        local suri = guide.getUri(source)
        for _, src in ipairs(vm.getNodesOfParentNode(source.node, vm.ANYDOC)) do
            if src.type == 'doc.type.field' and src.name
            and vm.isSubType(suri, keyNode, vm.compileNode(src.name)) then
                indexFound = mergeDefault(indexFound, asDocDefault(src.default))
            end
        end
    end
    return indexFound or nil
end

local UnwrapKey = {
    getlocal              = 'node',
    setlocal              = 'node',
    field                 = 'parent',
    method                = 'parent',
    ['doc.param.name']    = 'parent',
    ['doc.field.name']    = 'parent',
    ['doc.type.arg.name'] = 'parent',
}
local DirectDefaultTypes = util.arrayToHash { 'doc.param', 'doc.field', 'doc.type.arg', 'doc.type.field' }
local FieldAccessTypes   = util.arrayToHash {
    'getfield', 'setfield', 'tablefield',
    'getindex', 'setindex', 'tableindex',
    'getmethod', 'setmethod',
}

---@param source parser.object?
---@param mark? table<parser.object, true>
---@return parser.doc.default?
getDefault = function (source, mark)
    if type(source) ~= 'table' then
        return nil
    end

    local tp = source.type
    local unwrap = UnwrapKey[tp]
    if unwrap then
        source = source[unwrap]
        if type(source) ~= 'table' then
            return nil
        end
        tp = source.type
    end

    if DirectDefaultTypes[tp] then
        return asDocDefault(source.default)
    end
    if tp == 'doc.default' then
        ---@cast source parser.doc.default
        return source
    end

    local cache = not mark and vm.cacheVersion == files.globalVersion and vm.cache.getDefault or nil
    if cache then
        local cached = cache[source]
        if cached ~= nil then
            return cached or nil
        end
    elseif mark and mark[source] then
        return nil
    end

    local isLocalParam = tp == 'local' and source.parent and source.parent.type == 'funcargs'
    if not isLocalParam and not (source.node and FieldAccessTypes[tp]) then
        return nil
    end

    local result
    if isLocalParam then
        result = resolveLocalParamDefault(source, mark)
    else
        result = resolveFieldDefault(source)
    end
    if not mark then
        cache = cache or getCache 'getDefault'
        cache[source] = result or false
    end
    return result
end

---@param source parser.object?
---@return parser.doc.default?
function vm.getDefault(source)
    return getDefault(source)
end

---@param default? parser.doc.default
---@return string?
function vm.viewDefault(default)
    if not default then
        return nil
    end
    if default.kind == 'code' and type(default[1]) == 'string' then
        return default[1]
    end
    return default.raw
end

---@param source vm.node | parser.object
---@param uri uri
---@param default? string
---@return string
function vm.viewNonOptional(source, uri, default)
    local ifr  = vm.getInfer(source)
    local node = ifr.node
    if not node:isOptional() then
        return ifr:view(uri, default)
    end
    local view = vm.getInfer(node:copy():removeOptional()):view(uri, default)
    if view == (default or 'unknown') then
        local origView = ifr:view(uri, default)
        if origView == 'nil' or origView == 'nil?' then
            return 'nil'
        end
    end
    return view
end
