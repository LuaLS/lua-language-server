local guide = require 'parser.guide'

---@class Feature.Definition.Param
---@field uri Uri
---@field offset integer
---@field scope Scope
---@field vm VM
---@field snapshot LuaParser.AstSnapshot
---@field document Document
---@field sources integer[] # 覆盖位置的快照节点，内层在前

---@type Feature.Provider<Feature.Definition.Param>
local providers = ls.feature.helper.providers()

---查询定义位置。
---@async
---@param uri Uri
---@param offset integer # 从零开始的字节偏移
---@return Location[]
function ls.feature.definition(uri, offset)
    local snapshot, document, scope = ls.feature.helper.awaitSnapshot(uri)
    if not snapshot or not document or not scope then
        return {}
    end
    ---@type Feature.Definition.Param
    local param = {
        uri = uri,
        offset = offset,
        scope = scope,
        vm = scope.vm,
        snapshot = snapshot,
        document = document,
        sources = ls.feature.helper.collectSources(snapshot, offset),
    }
    local results = providers.runner(param)
    return ls.feature.helper.organizeResultsByRange(results)
end

---@param callback fun(param: Feature.Definition.Param, action: Feature.ProviderActions<Location>)
---@param priority integer?
---@return fun() disposable
function ls.feature.provider.definition(callback, priority)
    providers.queue:insert(callback, priority)
    return function ()
        providers.queue:remove(callback)
    end
end

--- 内置词法定义跳转。
ls.feature.provider.definition(function (param, action)
    local nodeId = param.document:findSnapshotNode(param.offset, 'read')
    if not nodeId then
        return
    end
    local graph = param.vm:getGraph(param.uri)
    local target = graph?.definitions?[nodeId]
    if not target then
        return
    end
    local targetStart, targetFinish = guide.getRange(param.snapshot, target)
    local originStart, originFinish = guide.getRange(param.snapshot, nodeId)
    action.push {
        uri = param.uri,
        range = { targetStart, targetFinish },
        originRange = { originStart, originFinish },
    }
end)
