local guide = require 'parser.guide'
local blockScope = require 'feature.diagnostic.block-scope'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function unusedLabelProvider(param, callback)
    local ast = param.ast
    local blocks = blockScope.build(ast)
    local checkpoint = newCheckpoint(500)

    local labelMap = {}
    local labelStatements = {}
    local gotos = {}

    ---@async
    ---@param block integer
    local function scanBlock(block)
        local statement = ast.first[block]
        while statement do
            checkpoint()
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

    for _, info in ipairs(blocks.list) do
        checkpoint()
        scanBlock(info.node)
    end

    local used = {}
    for _, jump in ipairs(gotos) do
        local block = jump.block
        while block do
            checkpoint()
            local map = labelMap[block]
            local label = map and map[jump.name]
            if label then
                used[label] = true
                break
            end
            if blocks.boundary[block] then
                break
            end
            block = blocks.parent[block]
        end
    end

    for _, label in ipairs(labelStatements) do
        checkpoint()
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
