local guide = require 'parser.guide'
local M = {}

--- 连续编辑只改变一个标识符。start 和 finish 是当前文本中的字节偏移，
--- 语义查询固定在旧树的 anchor，点号和冒号之前的接收者位置不变。
---@class Completion.View
---@field snapshot LuaParser.Ast
---@field text string
---@field version integer
---@field session integer
---@field revision integer
---@field generation integer
---@field start integer
---@field finish integer
---@field anchor integer
---@field trigger? string
---@field receiverName? string
---@field receiverId? integer
---@field replacedEnd? integer # 替换旧成员名时，原名称在快照中的末尾
---@field members? Feature.Completion.Members

---@param document Document
---@return Completion.View?
function M.current(document)
    local view = document.completionView
    local scope = document.scope
    if view and scope and document.file.clientSession == view.session
    and scope.configRevision == view.revision and scope.vm.generation == view.generation
    and scope.vm.files[document.file.uri] == view.snapshot then
        return view
    end
    return nil
end

--- 只接受单个同一行的增量编辑。完整替换、粘贴语句、跨词移动均结束复用。
---@param document Document
---@param snapshot? LuaParser.Ast
---@param oldText? string
---@param change? LSP.TextDocumentContentChangeEvent
---@param first? integer
---@return Completion.View?
function M.update(document, snapshot, oldText, change, first)
    local scope = document.scope
    local range = change?.range
    if not scope or not oldText or not range or not first or range.start.line ~= range['end'].line then
        return nil
    end
    local inserted = change.text
    local delimiter = inserted == '.' or inserted == ':'
    if not delimiter and not inserted:match('^[%w_]*$') then
        return nil
    end
    local text = document.text
    local finish = first + #inserted
    local last = finish + #oldText - #text
    if last < first or not oldText:sub(first + 1, last):match('^[%w_]*$')
    or text:sub(finish + 1, finish + 1):match('[%w_\128-\255]') then
        return nil
    end
    local view = M.current(document)
    if view then
        if last ~= view.finish or first < view.start then
            return nil
        end
        if delimiter then
            if view.trigger or first ~= last or view.anchor ~= view.start then
                return nil
            end
            local name = oldText:sub(view.start + 1, first)
            if not name:match('^[%a_][%w_]*$') then
                return nil
            end
            -- 从新输入的名称转到成员访问。不同补全批次不能共用详情。
            return {
                snapshot = view.snapshot,
                text = view.text,
                version = view.version,
                session = view.session,
                generation = view.generation,
                revision = view.revision,
                start = finish,
                finish = finish,
                anchor = view.anchor,
                trigger = inserted,
                receiverName = name,
            }
        end
        view.finish = finish
        return view
    end
    if not snapshot or first == last and inserted == '' then
        return nil
    end
    local start = finish
    while start > 0 and text:sub(start, start):match('[%w_]') do
        start = start - 1
    end
    local trigger = text:sub(start, start)
    local member = trigger == '.' or trigger == ':'
    if first ~= last and (not member or delimiter) then return nil end
    if member then
        if not text:sub(start - 1, start - 1):match('[%w_%]%)]') then
            return nil
        end
    elseif not text:sub(start + 1, start + 1):match('[%a_]') then
        return nil
    end
    return {
        snapshot = snapshot,
        text = oldText,
        version = document.version,
        session = document.file.clientSession,
        revision = scope.configRevision,
        generation = scope.vm.generation,
        start = start,
        finish = finish,
        anchor = first,
        replacedEnd = first ~= last and last or nil,
        trigger = member and trigger or nil,
    }
end

--- 编辑已有成员名时，先确认原位置是读取。输入通知不建图，仅在收到补全请求后验证一次。
---@param document Document
---@param view Completion.View
---@return integer?
local function readReceiver(document, view)
    local graph = document.scope?.vm:getBindings(document.file.uri)
    if not graph then return nil end
    local ast = view.snapshot
    local kind = view.trigger == '.' and 'field' or 'method'
    for node in pairs(graph.fieldReadScopes) do
        if ast.kind[node] == kind and not graph.fieldWritesByNode[node] and not graph.globalWrites?[node] then
            local receiver = ast.first[node]
            local key = ast.next[receiver]
            if key and ast.kind[key] == 'field-name' then
                local start, finish = guide.getRange(ast, key)
                if start == view.start and finish == view.replacedEnd then return receiver end
            end
        end
    end
    return nil
end

--- 已知成员读点可以在原词内移动，其他位置只允许在输入末尾复用。
---@param document Document
---@param offset integer
---@return Completion.View?
function M.at(document, offset)
    local view = M.current(document)
    if not view then return nil end
    if view.replacedEnd then
        if offset < view.start or offset > view.finish then return nil end
        view.receiverId = view.receiverId or readReceiver(document, view)
        return view.receiverId and view or nil
    end
    if offset ~= view.finish or not view.trigger and view.start == view.finish then
        return nil
    end
    local ast = view.snapshot
    if view.receiverName then
        local scope = document.scope
        if not scope then
            return nil
        end
        local uri = document.file.uri
        view.receiverId = scope.vm:getStableCompletionReceiver(uri, view.anchor, view.receiverName)
        if not view.receiverId then
            return nil
        end
    end
    for _, comment in ipairs(ast.comments) do
        local start, finish = guide.getRange(ast, comment)
        if start <= view.anchor and view.anchor <= finish then
            return nil
        end
    end
    for id, kind in ipairs(ast.kind) do
        if kind == 'string' or kind == 'params' or kind == 'table' then
            local start, finish = guide.getRange(ast, id)
            if start <= view.anchor and view.anchor <= finish then
                return nil
            end
        end
    end
    return view
end

return M
