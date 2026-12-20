local class = require 'class'
local time = require 'bee.time'

--- 分段收集引用和转换坐标，文件变化时拒绝整次请求。
---@async
---@param scope Scope
---@param document Document
---@param offset integer
---@param includeDeclaration? boolean
---@param encoding Encoder.Encoding
---@param task Task
---@return LSP.Location[]?
return function (scope, document, offset, includeDeclaration, encoding, task)
    local vm = scope.vm
    local uri = document.file.uri
    local session = document.file.clientSession
    local revision = vm.inputRevision
    local generation = vm:getCurrentSnapshot(uri) and vm.generation
    local results = ls.feature.references(uri, offset, includeDeclaration)
    generation = generation or vm.generation
    local function stale()
        if  class.isValid(scope) and scope.vm == vm
        and vm.inputRevision == revision and vm.generation == generation
        and class.isValid(document) and document.file.clientSession == session then
            return false
        end
        task:reject { code = ls.spec.ErrorCodes.ContentModified, message = 'Document changed during reference lookup.' }
        return true
    end
    if stale() then return nil end

    local converter = scope:makeLSPConverter(encoding)
    local locations = {}
    local deadline = time.monotonic() + 8
    for _, res in ipairs(results) do
        if time.monotonic() >= deadline then
            task:delay()
            if stale() then return nil end
            deadline = time.monotonic() + 8
        end
        locations[#locations+1] = converter:location(res)
    end
    return locations
end
