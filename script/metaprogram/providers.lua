local performance = require 'metaprogram.performance'
local registry = require 'metaprogram.registry'
local runtime = require 'metaprogram.runtime'
local nodes = require 'metaprogram.node'
local markup = require 'metaprogram.markup'
local calls = require 'metaprogram.calls'
local M = {}

local function location(position)
    return { uri = position.uri, range = { position.start, position.finish } }
end

local function setup(param, entry, result, kind)
    return function (input, request)
        local node, range = nodes.create(param, request)
        input.document.text = param.text
        input.document.range = function (_, start, finish)
            return range(param.uri, start, finish)
        end
        input.offset = param.offset
        local id = param.hoverNode or param.lexicalNode or param.sources and param.sources[1]
        if id then input.node = node(param.uri, id) end
        if kind == 'diagnostic' and not request.fileOnly then
            calls.install(input, param, node, range, entry.uri)
            require 'metaprogram.exports'.install(input, param, node, range)
        end
        local function position(value)
            return nodes.position(value, request)
        end
        input.push = function (first, second)
            if not request.submit or request.expired() then
                error('Expired metaprogram submission', 2)
            end
            return request.submit(first, second)
        end
        request.submit = function (first, second)
            if kind == 'hover' then
                local pos = position(second)
                local description = markup.render(first)
                if description and (not second or pos and pos.uri == param.uri) then
                    result[#result+1] = { label = '', description = description, position = pos,
                        plaintext = markup.render(first, true) }
                end
            elseif kind == 'definition' then
                local target, origin = position(first), position(second)
                if target and (not second or origin and origin.uri == param.uri) then
                    local item = location(target)
                    if origin then
                        item.originUri = origin.uri
                        item.originRange = { origin.start, origin.finish }
                    end
                    result[#result+1] = item
                end
            else
                local pos = position(first)
                local item
                if pos and pos.uri == param.uri and type(second) == 'string' then
                    item = { code = entry.block.name, message = second, start = pos.start, finish = pos.finish }
                    result[#result+1] = item
                else
                    entry.misuse = 'Invalid diagnostic location'
                    local caller = debug.getinfo(2, 'Sl')
                    if caller and caller.source == entry.source then entry.line = caller.currentline - entry.firstLine + 2 end
                end
                return {
                    related = function (self, target, message)
                        if request.closed or request.expired() then
                            error('Expired metaprogram submission', 2)
                        end
                        local at = position(target)
                        if item and at and type(message) == 'string' then
                            item.related = item.related or {}
                            item.related[#item.related+1] = { uri = at.uri, start = at.start, finish = at.finish, message = message }
                        end
                        return self
                    end,
                }
            end
            return nil
        end
    end
end

---@async
local function run(kind, param, accept, enabled)
    local vm = param.scope.vm
    local all = registry.get(vm)
    if not all then return end
    for _, entry in ipairs(all.entries) do
        local block = entry.block
        if block.kind == kind and all[kind][block.name]?[1] == entry
        and (not enabled or enabled(block.name)) then
            local results = {}
            entry.misuse = nil
            local ok, value = runtime.run(vm, entry, param.uri, {}, setup(param, entry, results, kind))
            if ok then
                if kind == 'hover' and #results == 0 then
                    local description = markup.render(value)
                    if description then
                        results[1] = { label = '', description = description, plaintext = markup.render(value, true) }
                    end
                end
                for _, result in ipairs(results) do accept(result) end
            end
        end
    end
end

local function issue(entry, accept)
    local message = entry.failure or entry.invalidOptions and 'Invalid provider options'
        or entry.conflict and 'Duplicate metaprogram declaration' or entry.misuse
    if not message then return end
    local block = entry.block
    local start, finish = block.start, block.finish
    if entry.invalidOptions and entry.optionKey and block.optionsStart then
        local at = block.options:find('%f[%w_]' .. entry.optionKey .. '%f[^%w_]')
        if at then
            start = block.optionsStart + at - 1
            finish = start + #entry.optionKey
        end
    elseif entry.line and (entry.failure or entry.misuse) then
        local cursor = 1
        for _ = 3, entry.line do cursor = (block.body:find('\n', cursor) or #block.body)+1 end
        start = block.bodyStart + cursor - 1
        finish = block.bodyStart + (block.body:find('[\r\n]', cursor) or #block.body+1) - 1
    end
    accept { start = start, finish = finish, code = 'metaprogram', message = message }
end

--- 运行当前文件启用的诊断，并从宿主直接报告有问题的声明。
---@param param Feature.Diagnostic.Param
---@param accept function
---@param enabled function
---@async
function M.diagnostic(param, accept, enabled)
    local vm = param.scope.vm
    for _, entry in ipairs(performance.aliasEntries(vm, param.uri)) do
        performance.diagnostics(entry, accept)
    end
    if not vm.meta then
        require 'metaprogram.faults'.diagnostics(vm, param.uri, accept)
        return
    end
    run('diagnostic', param, accept, enabled)
    require 'metaprogram.faults'.diagnostics(vm, param.uri, accept)
    for _, entry in ipairs(vm.meta?.files[param.uri] or {}) do
        issue(entry, accept)
        performance.diagnostics(entry, accept)
    end
end

--- 合并悬浮贡献，仅对明确提供的范围取交集。
---@param param Feature.Hover.Param
---@param items table[]
---@return integer?
---@return integer?
---@async
function M.hover(param, items)
    if not param.vm.meta then return end
    local input = { uri = param.uri, text = param.document.text, ast = param.snapshot, scope = param.scope,
        offset = param.offset, sources = param.sources }
    local start, finish
    input.hoverNode = param.hoverNode
    run('hover', input, function (item)
        local pos = item.position
        if pos and pos.start <= param.offset and param.offset <= pos.finish then
            start = math.max(start or 0, pos.start)
            finish = math.min(finish or #input.text, pos.finish)
        end
        items[#items+1] = item
    end)
    return start, finish
end

--- 在普通代码、注释和空白处均查询定义贡献。
---@param param Feature.Definition.Param
---@param results table[]
---@async
function M.definition(param, results)
    if not param.vm.meta then return end
    local input = { uri = param.uri, text = param.document.text, ast = param.snapshot, scope = param.scope,
        offset = param.offset, sources = param.sources }
    input.lexicalNode = param.lexicalNode
    run('definition', input, function (item)
        results[#results+1] = item
    end)
end

return M
