local guide = require 'parser.guide'
local lexer = require 'parser.lexer'

--- 找到该字节之前最后一段转义，落在转义内部时取其完整源码边界。
---@param spans Lexer.StringSpan[]
---@param index integer
---@param ending boolean
---@return integer
local function sourceOffset(spans, index, ending)
    local lo, hi = 1, #spans
    while lo < hi do
        local mid = (lo + hi + 1) // 2
        if spans[mid].first <= index then
            lo = mid
        else
            hi = mid - 1
        end
    end
    local span = spans[lo]
    if index < span.after then
        return ending and span.finish or span.start
    end
    return span.finish + index - span.after + (ending and 1 or 0)
end

---@class Feature.SourceNode
---@field range fun(self: Feature.SourceNode): Range # 节点的零基、左闭右开源码字节范围
---@field source fun(self: Feature.SourceNode, range?: Range): string? # 节点原文或其范围内的原始片段
---@field stringRange fun(self: Feature.SourceNode, first: integer, last: integer): Range? # 解码值中从 1 开始、含首尾的字节范围，间接传参回退到实参本身

--- 从同一份快照和文本提取源码节点，不向回调暴露文档或 AST。
---@param ast LuaParser.Ast
---@param text string
---@param node integer
---@return Feature.SourceNode
function ls.feature.sourceNode(ast, text, node)
    local start, finish = guide.getRange(ast, node)
    local raw = text:sub(start + 1, finish)
    local length = ast.kind[node] == 'string' and #ast.data[node] or nil
    ---@type Lexer.StringSpan[]?
    local spans
    ---@return Range
    local function nodeRange()
        return { start, finish }
    end
    ---@param range? Range
    ---@return string?
    local function nodeSource(_, range)
        if range == nil then
            return raw
        end
        if type(range) ~= 'table' then
            return nil
        end
        local left, right = range[1], range[2]
        if math.type(left) ~= 'integer' or math.type(right) ~= 'integer'
        or left < start or right < left or right > finish then
            return nil
        end
        return raw:sub(left - start + 1, right - start)
    end
    ---@param first integer
    ---@param last integer
    ---@return Range?
    local function stringRange(_, first, last)
        if math.type(first) ~= 'integer' or math.type(last) ~= 'integer'
        or first < 1 or last < first then
            return nil
        end
        if not length then
            return { start, finish }
        end
        if last > length then
            return nil
        end
        spans = spans or lexer.stringSpans(raw)
        return {
            start + sourceOffset(spans, first, false),
            start + sourceOffset(spans, last, true),
        }
    end
    return {
        range = nodeRange,
        source = nodeSource,
        stringRange = stringRange,
    }
end
