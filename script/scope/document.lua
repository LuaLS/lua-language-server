local positionConverter = require 'tools.position-converter'
local guide = require 'parser.guide'
local class = require 'class'

---@class Document: Class.Base, GCHost
local M = Class 'Document'

Extends('Document', 'GCHost')

M.traceDocumentMap = ls.util.weakKTable()
M.traceAstMap = ls.util.weakKTable()

M.version = 0
M.astPool = ls.tools.activePool.create {
    { 1,   10 * 60 * 1000 },
    { 3,   60 * 1000 },
    { 5,   30 * 1000 },
    { 100, 10 * 1000 },
}

ls.timer.loop(5, function ()
    ---@param obj Document
    M.astPool:update(ls.timer.clock(), function (obj)
        obj.ast = nil
    end)
end)

---@param file File
---@param scope? Scope
function M:__init(file, scope)
    self.file = file
    self.scope = scope
    self.version = 1

    file.onDidChange:on(function ()
        self.version = self.version + 1
        if scope then
            scope.vm:setParseState(file.uri, self.version, scope.configRevision)
        end
        class.flush(self)
    end)

    file:bindGC(self)
    M.traceDocumentMap[self] = true
end

---@type string
M.text = nil
---@type Feature.Diagnostic.File?
M.diagnostic = nil

M.__getter.text = function (self)
    return self.file:getText() or ''
end

---@type table<string, true>
M.words = nil

---@param self Document
---@return table<string, true>
---@return true
M.__getter.words = function (self)
    local text = self.file:getText() or ''
    ---@type table<string, true>
    local words = {}
    for word in text:gmatch('[%a_][%w_]*') do
        if #word >= 2 then
            words[word] = true
        end
    end
    return words, true
end

--- 当前文档版本的已发布 AST 快照。
---@type LuaParser.Ast?
M.ast = nil

---@param self Document
---@return LuaParser.Ast?
M.__getter.ast = function (self)
    return self.scope?.vm?:getCurrentSnapshot(self.file.uri)
end

---按字节位置查找当前快照中指定类别的首个节点，包含节点末端的光标位置。
---@param offset integer # 从零开始的字节偏移
---@param kind string # AST 节点类别
---@return integer? nodeId # 仅在当前快照内有效；没有匹配时返回 nil
function M:findSnapshotNode(offset, kind)
    local ast = self.ast
    if not ast then
        return nil
    end
    for nodeId, nodeKind in ipairs(ast.kind) do
        if nodeKind == kind then
            local start, finish = guide.getRange(ast, nodeId)
            if start <= offset and offset <= finish then
                return nodeId
            end
        end
    end
    return nil
end

---@type PositionConverter
M.positionConverter = nil

---@param self Document
---@return PositionConverter
---@return true
M.__getter.positionConverter = function (self)
    local text = self.file:getText() or ''
    return positionConverter.parse(text), true
end

---@param positionEncoding? Encoder.Encoding  # 默认 'utf-8'
---@return Document.LSPConverter
function M:makeLSPConverter(positionEncoding)
    return New 'Document.LSPConverter' (self, positionEncoding)
end

function M:remove()
    Delete(self)
end

---@param offset integer
---@param accepts? table<string, true>
---@return LuaParser.Node.Base[]
function M:findSources(offset, accepts)
    local ast = self.ast
    if not ast then
        return {}
    end
    local sources = {}

    for kind, nodes in pairs(ast.nodesMap) do
        if kind == 'error' or kind == 'comment' then
            goto continue
        end
        for _, node in ipairs(nodes) do
            if  node.start <= offset
            and node.finish >= offset
            and not node.dummy then
                if accepts and not accepts[node.kind] then
                    goto continue
                end
                sources[#sources+1] = node
            end
            ::continue::
        end
        ::continue::
    end

    ---@param source LuaParser.Node.Base
    ---@return integer
    local function countStack(source)
        for i = 1, 1000 do
            if source.kind == 'main' then
                return i
            end
            source = source.parent
        end
        return 1000
    end

    table.sort(sources, function (a, b)
        if a.start ~= b.start then
            return a.start > b.start
        end
        if a.finish ~= b.finish then
            return a.finish < b.finish
        end
        return countStack(a) > countStack(b)
    end)

    return sources
end

return M
