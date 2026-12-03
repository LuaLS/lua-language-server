local guide = require 'parser.guide'

---@class Feature.Diagnostic.Block
---@field node integer
---@field start integer
---@field finish integer

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function unusedLabelProvider(param, callback)
    local ast = param.ast
    local infos = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'block' or kind == 'do' then
            local start, finish = guide.getRange(ast, node)
            infos[#infos+1] = {
                node   = node,
                start  = start,
                finish = finish,
            }
        end
    end
    local rootStart, rootFinish = guide.getRange(ast, ast.root)
    infos[#infos+1] = {
        node   = ast.root,
        start  = rootStart,
        finish = rootFinish,
    }
    table.sort(infos, function (a, b)
        if a.start == b.start then
            return a.finish > b.finish
        end
        return a.start < b.start
    end)

    local parents = {}
    local stack = {}
    for _, info in ipairs(infos) do
        while #stack > 0 do
            local top = stack[#stack]
            if top.start <= info.start and info.finish <= top.finish then
                break
            end
            stack[#stack] = nil
        end
        parents[info.node] = stack[#stack] and stack[#stack].node
        stack[#stack+1] = info
    end

    local boundary = { [ast.root] = true }
    for node, kind in ipairs(ast.kind) do
        if kind == 'function' then
            local parameters = ast.first[node]
            local body = parameters and ast.next[parameters]
            if body then
                boundary[body] = true
            end
        end
    end

    local labelMap = {}
    local labelStatements = {}
    local gotos = {}

    ---@param block integer
    local function scanBlock(block)
        local statement = ast.first[block]
        while statement do
            local kind = ast.kind[statement]
            if kind == 'label' then
                local nameNode = ast.first[statement]
                local name = nameNode and ast.data[nameNode]
                if name then
                    local map = labelMap[block]
                    if not map then
                        map = {}
                        labelMap[block] = map
                    end
                    map[name] = statement
                    labelStatements[#labelStatements+1] = statement
                end
            elseif kind == 'goto' then
                local nameNode = ast.first[statement]
                if nameNode then
                    gotos[#gotos+1] = {
                        block = block,
                        name  = ast.data[nameNode],
                    }
                end
            end
            statement = ast.next[statement]
        end
    end

    for _, info in ipairs(infos) do
        scanBlock(info.node)
    end

    local used = {}
    for _, jump in ipairs(gotos) do
        local block = jump.block
        while block do
            local map = labelMap[block]
            local label = map and map[jump.name]
            if label then
                used[label] = true
                break
            end
            if boundary[block] then
                break
            end
            block = parents[block]
        end
    end

    for _, label in ipairs(labelStatements) do
        if not used[label] then
            local start, finish = guide.getRange(ast, label)
            callback {
                code    = 'unused-label',
                level   = 0,
                start   = start,
                finish  = finish,
                message = 'Unused label.',
            }
        end
    end
end

ls.feature.provider.diagnostic(unusedLabelProvider)
