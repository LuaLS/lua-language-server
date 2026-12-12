local guide = require 'parser.guide'
local docType = require 'feature.diagnostic.doc-type'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function circleDocClassProvider(param, callback)
    local ast = param.ast
    local classNodes = {}
    local extendsMap = {}
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'class' then
            local name = ast.data[node]
            classNodes[name] = node
            local bases = {}
            for _, base in ipairs(docType.classBases(ast, node)) do
                checkpoint()
                local target = base
                while ast.kind[target] == 'cat-paren' do
                    local child = ast.first[target]
                    if not child then
                        break
                    end
                    target = child
                end
                if ast.kind[target] == 'cat-name' then
                    bases[#bases+1] = ast.data[target]
                end
            end
            if #bases > 0 then
                extendsMap[name] = bases
            end
        end
    end
    for name, node in pairs(classNodes) do
        checkpoint()
        local visited = { [name] = true }
        ---@async
        ---@param current string
        ---@return boolean
        local function walk(current)
            for _, next in ipairs(extendsMap[current] or {}) do
                checkpoint()
                if next == name then
                    return true
                end
                if not visited[next] and classNodes[next] then
                    visited[next] = true
                    if walk(next) then
                        return true
                    end
                end
            end
            return false
        end
        if walk(name) then
            local start, finish = guide.getRange(ast, node)
            callback {
                code    = 'circle-doc-class',
                level   = 0,
                start   = start,
                finish  = finish,
                message = 'Circle of doc class `{}`.' % { name },
            }
        end
    end
end

ls.feature.provider.diagnostic(circleDocClassProvider)
