local guide = require 'parser.guide'
local preview = require 'feature.hover.preview'
local generic = require 'vm.generic'

---@class Feature.Hover.Item
---@field label string
---@field description? string
---@field plaintext? string

---@class Feature.Hover.Context
---@field scope Scope
---@field vm VM
---@field preview Feature.Hover.Preview
---@field uri Uri

---@class Feature.Hover.Param: Feature.Hover.Context
---@field configUri Uri
---@field offset integer
---@field snapshot LuaParser.Ast
---@field document Document
---@field sources integer[] # 覆盖位置的快照节点，内层在前
---@field source? integer
---@field hoverNode? integer

---@type Feature.Provider<Feature.Hover.Param>
local providers = ls.feature.helper.providers()

---@type table<string, true>
local hoverKinds = {
    ['read']         = true,
    ['name']         = true,
    ['field-name']   = true,
    ['table-name']   = true,
    ['param']        = true,
    ['vararg-param'] = true,
    ['varargs']      = true,
    ['function']     = true,
    ['class']        = true,
    ['cat-alias']    = true,
    ['cat-name']     = true,
    ['cat-see-name'] = true,
    ['cat-import-name'] = true,
    ['cat-import-as'] = true,
    ['string']       = true,
    ['integer']      = true,
    ['float']        = true,
}

---@type table<string, true>
local declarationKinds = {
    ['local-function']       = true,
    ['function-declaration'] = true,
    ['global-function']      = true,
}

--- 查找覆盖指定位置的最内层可悬浮节点。
---@param ast LuaParser.Ast
---@param offset integer
---@param sources integer[]
---@return integer? nodeId
---@return integer? start
---@return integer? finish
local function findHoverNode(ast, offset, sources)
    local found, foundStart, foundFinish
    for _, nodeId in ipairs(sources) do
        local kind = ast.kind[nodeId]
        if hoverKinds[kind] then
            local symbol = nodeId
            if kind == 'cat-alias' then
                symbol = generic.declarationBody(ast, nodeId)
                if not symbol or ast.kind[symbol] ~= 'cat-entry-name' then goto continue end
            end
            local start, finish = guide.getRange(ast, symbol)
            if kind == 'class' then finish = start + #ast.data[nodeId] end
            if start <= offset and offset <= finish then
                if kind == 'function' then
                    local params = ast.first[nodeId]
                    if not params then goto continue end
                    local _, headerEnd = guide.getRange(ast, params)
                    finish = headerEnd
                    if offset > finish then goto continue end
                end
                if  not foundStart or not foundFinish
                or  finish - start < foundFinish - foundStart
                or  finish - start == foundFinish - foundStart and start > foundStart
                then
                    found, foundStart, foundFinish = nodeId, start, finish
                end
            end
        end
        ::continue::
    end
    if found then
        return found, foundStart, foundFinish
    end
    for _, nodeId in ipairs(sources) do
        if declarationKinds[ast.kind[nodeId]] then
            local start, finish = guide.getRange(ast, nodeId)
            if start <= offset and offset <= finish then
                local target = ast.first[nodeId]
                if target and ast.kind[target] ~= 'function' then
                    local value = ast.next[target]
                    local targetStart = guide.getRange(ast, target)
                    if ast.kind[value] == 'function' and offset < targetStart then
                        return value, start, targetStart - 1
                    end
                end
            end
        end
    end
end

--- 按悬浮的分段和代码块规则渲染详情。
---@param items Feature.Hover.Item[]
---@return string
function ls.feature.helper.hoverMarkdown(items)
    local markdown = ls.tools.markdown.create()
    for index, item in ipairs(items) do
        if index > 1 then
            markdown:appendText(items[index-1].description and '\n---' or '---')
        end
        if item.label ~= '' then
            markdown:append('lua', item.label)
        end
        if item.description then
            markdown:appendText(require 'metaprogram.markup'.description(item))
        end
    end
    return markdown:string()
end

---@alias Feature.Hover.Result { items: Feature.Hover.Item[], value: string, start: integer, finish: integer }

--- 按指定的绝对详情级别生成悬浮，并返回可展示的最大级别。
---@async
---@param uri Uri
---@param offset integer # 从零开始的字节偏移
---@param level? integer
---@return Feature.Hover.Result?
---@return integer?
function ls.feature.helper.hoverAtLevel(uri, offset, level)
    local snapshot, document, scope = ls.feature.helper.awaitSnapshot(uri)
    if not snapshot or not document or not scope then
        return nil
    end
    local enabled, configUri = ls.feature.helper.enabled(scope, uri, 'Lua.hover.enable')
    if not enabled then return nil end
    local sources = ls.feature.helper.collectSources(snapshot, offset)
    local nodeId, start, finish = findHoverNode(snapshot, offset, sources)
    ---@type Feature.Hover.Param
    local param = {
        uri = uri,
        configUri = configUri,
        offset = offset,
        scope = scope,
        vm = scope.vm,
        snapshot = snapshot,
        document = document,
        sources = sources,
        source = sources[1],
        hoverNode = nodeId,
        preview = preview.create(scope, configUri, level),
    }
    local symbol, from, to = require 'metaprogram.editor'.symbol(param)
    local items = providers.runner(param)
    if symbol then
        items[#items+1] = { label = symbol.label, description = symbol.detail }
        if symbol.vm then
            param.preview:pushClassView(items, symbol.vm, uri, symbol.value, true)
        end
        start, finish = from, to
    end
    local first, last = require 'metaprogram.providers'.hover(param, items)
    if first then start, finish = first, last end
    if #items == 0 then
        return nil
    end
    if not start or not finish then
        start, finish = offset, offset
    end
    return { items = items, value = ls.feature.helper.hoverMarkdown(items), start = start, finish = finish }, param.preview.maxLevel
end

--- 查询默认详情级别的悬浮内容。
---@async
---@param uri Uri
---@param offset integer # 从零开始的字节偏移
---@return Feature.Hover.Result?
function ls.feature.hover(uri, offset)
    return (ls.feature.helper.hoverAtLevel(uri, offset))
end

---@param callback async fun(param: Feature.Hover.Param, action: Feature.ProviderActions<Feature.Hover.Item>)
---@param priority integer?
---@return fun() disposable
function ls.feature.provider.hover(callback, priority)
    providers.queue:insert(callback, priority)
    return function ()
        providers.queue:remove(callback)
    end
end

require 'feature.hover.providers'
