local snapshot = require 'parser'
local native = require 'luals.native'

---@alias LuaParser.IndexColumn 'first'|'next'|'annotationComments'|'annotationGroups'
---@alias LuaParser.PackedColumns table<LuaParser.IndexColumn, string>

---@param ast LuaParser.Ast
---@param packed LuaParser.PackedColumns
---@param name LuaParser.IndexColumn
local function packColumn(ast, packed, name)
    local data = native.packIndices(ast[name], #ast.kind)
    if data then
        packed[name] = data
        ast[name] = {}
    end
end

---@param input VM.ParseInput
---@return LuaParser.Ast
---@return LuaParser.PackedColumns?
---@return VM.SnapshotDeclarations?
local function parse(input)
    local zone <close> = ls.tracy and ls.tracy.zone('parser.parse')
    local ast = snapshot.parse(input.text, input.options)
    local declarations
    if input.shared and input.batch then
        local matchName = require 'vm.member-names'.forWorker(input.patterns)
        local index = require 'vm.declarations'
        local lists, permissions = index.collect(ast, matchName)
        declarations = {
            lists = index.packReads(lists, #ast.kind),
            permissions = permissions,
            patterns = input.patterns,
        }
    end
    local count = #ast.kind
    if not native.packIndices or count < (input.shared and 48 or 256) then
        return ast, nil, declarations
    end
    local packed = {}
    packColumn(ast, packed, 'first')
    packColumn(ast, packed, 'next')
    if #ast.comments * 24 >= count and next(ast.annotationComments) then
        packColumn(ast, packed, 'annotationComments')
        packColumn(ast, packed, 'annotationGroups')
    end
    return ast, packed, declarations
end

--- 解析快照并按批次暂存建图输入，线程间只移交普通数据。
---@param method string
---@param input table
---@return any
---@return LuaParser.PackedColumns?
---@return string?
---@return VM.SnapshotDeclarations?
local function resolve(method, input)
    if method == 'parse' then
        local ast, packed, declarations = parse(input)
        if input.batch then
            local text = input.shared and input.text or nil
            local retained, key = require 'parser.graph-worker'.retain(input.batch, input.uri, ast, packed, text)
            if retained then
                if key then return key, nil, ls.threadName, declarations end
                return ast, packed, ls.threadName
            end
        end
        return ast, packed
    end
    if method == 'beginGraphs' or method == 'buildGraphs' or method == 'endGraphs' then
        ---@cast input LuaParser.GraphInput
        return require 'parser.graph-worker'.resolve(method, input)
    end
    return nil
end

return { resolve = resolve }
