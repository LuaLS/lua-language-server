local positionConverter = require 'tools.position-converter'
local guide = require 'parser.guide'
local diagnosticEdit = require 'vm.diagnostic-edit'
local completionView = require 'scope.completion-view'
local metaBuilder = require 'scope.meta-builder'
local class = require 'class'

---@class Document: Class.Base, GCHost
---@field completionView? Completion.View
---@field completionTimer? Timer
local M = Class 'Document'

Extends('Document', 'GCHost')

M.traceDocumentMap = ls.util.weakKTable()

-- 新文档的初始版本也用于临时诊断 VM 的只读快照。
M.version = 1

---@param file File
---@param scope? Scope
function M:__init(file, scope)
    self.file = file
    self.scope = scope

    local unsubscribe = file.onDidChange:on(function (oldText, change, encoding)
        class.flush(self)
        local range = change?.range
        local first = range and self:makeLSPConverter(encoding or 'utf-16'):at(range.start)
        if scope and oldText and first and range.start.line == range['end'].line
        and change.text:match('^[ \t]*$') and self.ast
        and not metaBuilder.isTrustedPackageSource(file.uri, self.text) then
            local last = first + #oldText + #change.text - #self.text
            if scope.vm:tryWhitespaceEdit(file.uri, self.version + 1, scope.configRevision,
                oldText, first, last, change.text) then
                self.version = self.version + 1
                self:clearCompletionView()
                return
            end
        end
        local prior = oldText and completionView.current(self)
        local view = completionView.update(self, self.ast, oldText, change, first)
        self.completionView = view
        -- 新输入的裸名尚无读点。利用输入点号前的空档准备旧树的词法绑定，不求值或建流图。
        if scope and view and not view.trigger and view.version == self.version
        and view.start == view.anchor and not scope.vm.graphs[file.uri]
        and file:isOpenedByClient() and scope.config:get(file.uri, 'Lua.completion.enable') then
            ls.timer.wait(0.04, function ()
                if class.isValid(self) and class.isValid(scope) and scope.activeCompletions == 0
                and completionView.current(self) == view then
                    scope.vm:getBindings(file.uri)
                end
            end)
        end
        self.version = self.version + 1
        if scope then
            local edit
            if oldText and change then
                edit = diagnosticEdit.describe(oldText, self.text, first, change.text)
            end
            scope.vm:setParseState(file.uri, self.version, scope.configRevision, first, file.clientSession, edit)
            if prior and self.text == prior.text then
                scope.vm:restoreSnapshot(file.uri, prior.snapshot)
            end
        end
    end)

    self:bindGC(unsubscribe)
    self:bindGC(function ()
        self.completionTimer?:remove()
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
---@param snapshot? LuaParser.Ast
---@return integer? nodeId # 仅在指定快照内有效；没有匹配时返回 nil
function M:findSnapshotNode(offset, kind, snapshot)
    local ast = snapshot or self.ast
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

function M:clearCompletionView()
    self.completionTimer?:remove()
    self.completionTimer = nil
    self.completionView = nil
end

function M:remove()
    Delete(self)
end

return M
