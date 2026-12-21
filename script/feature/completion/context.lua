local guide = require 'parser.guide'
local completionView = require 'scope.completion-view'
local meta = require 'feature.diagnostic.meta'
local M = {}

---@type table<LuaParser.Ast, table<integer, integer>>
local declarations = ls.util.weakKTable()

---@param ast LuaParser.Ast
---@param node integer
---@param graph? VM.Graph
---@return integer?
local function declaration(ast, node, graph)
    local statements = declarations[ast]
    if not statements then
        statements = {}
        for id, kind in ipairs(ast.kind) do
            if kind == 'local-function' or kind == 'global-function' or kind == 'function-declaration' then
                local value = ast.next[ast.first[id]]
                if value then statements[value] = id end
            end
        end
        for fn, annotation in pairs(graph?.signatures or {}) do
            local group = ast.annotationGroups[annotation]
            while group and annotation and ast.annotationGroups[annotation] == group do
                if ast.kind[annotation] == 'cat-overload' and ast.first[annotation] then
                    statements[ast.first[annotation]] = statements[fn] or fn
                end
                annotation = ast.next[annotation]
            end
        end
        declarations[ast] = statements
    end
    return statements[node] or ast.kind[node] == 'function' and node or nil
end

--- 只预览带实现的 Lua 函数。
---@param scope Scope
---@param signature VM.Signature
---@return VM.Signature?
function M.definition(scope, signature)
    local uri, node = signature.uri, signature.node
    local kind = uri and node and scope.vm.files[uri]?.kind[node]
    if kind == 'function' or kind == 'cat-function' then
        return signature
    end
    return nil
end

--- 按签名所属快照读取定义，截断到函数末尾或指定行数。
---@param scope Scope
---@param signature VM.Signature
---@param lines integer
---@return string?
function M.read(scope, signature, lines)
    local uri, node = signature.uri, signature.node
    if not uri or not node or meta.isFile(scope, uri) then return nil end
    local ast = scope.vm.files[uri]
    local document = scope.documents[uri] or ls.scope.findDocument(uri)
    if not ast or not document then return nil end
    local text = document.ast == ast and document.text or completionView.current(document)?.text
    if not text then return nil end
    local statement = declaration(ast, node, scope.vm:getGraph(uri))
    if not statement then return nil end
    local start, finish = guide.getRange(ast, statement)
    local cursor = start + 1
    for line = 1, lines do
        local position = text:find('[\r\n]', cursor)
        if not position or position > finish then break end
        if line == lines then
            finish = position - 1
            break
        end
        cursor = position + (text:sub(position, position + 1) == '\r\n' and 2 or 1)
    end
    return text:sub(start + 1, finish)
end

return M
