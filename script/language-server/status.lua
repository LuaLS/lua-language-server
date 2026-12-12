---@class LanguageServer
local M = Class 'LanguageServer'

---@type table?
local lastReporting
---@type Timer?
local lastTimer

local function makeToolTips()
    local document = require 'scope.document'
    local lines = {}
    lines[#lines+1] = '内存占用：{%.f}MB' % { collectgarbage('count') / 1024 }
    lines[#lines+1] = '文件数量：{}/{}' % { ls.util.countTable(ls.file.all), ls.util.countTable(ls.file.traceMap) }
    lines[#lines+1] = '文档数量：{}' % { ls.util.countTable(document.traceDocumentMap) }
    lines[#lines+1] = '语法树数量：{}' % { ls.scope.countSnapshots() }

    lines[#lines+1] = '工作区：'
    for i, scope in ipairs(ls.scope.all) do
        lines[#lines+1] = ('%d. %s'):format(i, scope.name)
        for _, root in ipairs(scope.roots) do
            lines[#lines+1] = '  - ' .. ls.uri.decode(root.uri)
        end
    end

    return table.concat(lines, '\n')
end

local function makeReporting()
    local idleTime = ls.eventLoop.getIdleTime()

    local result = {
        text = idleTime < 0.5 and '$(loading~spin)Lua'
            or idleTime < 60 and '😺Lua'
            or '💤Lua',
        tooltip = makeToolTips(),
    }

    if ls.util.equal(lastReporting, result) then
        return nil
    end

    lastReporting = result
    return result
end

function M:refreshStatusReporting()
    local enabled = self.status == 'initialized' and self.client.params?.initializationOptions?.statusBar
    if enabled and #self.scopes > 0 then
        enabled = false
        for _, scope in ipairs(self.scopes) do
            if scope.config:get(scope.uri, 'Lua.window.statusBar') then
                enabled = true
                break
            end
        end
    end
    if not enabled then
        if lastTimer then
            lastTimer:remove()
            lastTimer = nil
            lastReporting = nil
            self.client:notify('$/status/hide', {})
        end
        return
    end
    if lastTimer then
        lastReporting = nil
        return
    end

    self.client:notify('$/status/show', {})

    lastReporting = nil
    lastTimer = ls.timer.loop(1, function ()
        local reporting = makeReporting()
        if not reporting then
            return
        end
        self.client:notify('$/status/report', reporting)
    end)
end

--- 按扩展初始化选项同步自动闭合和注解续行规则。
function M:refreshLanguageConfiguration()
    if not self.client.params?.initializationOptions?.languageConfiguration then
        return
    end
    local scope = self.scopes[1]
    local pairsList = {
        { open = '{', close = '}' }, { open = '[', close = ']' }, { open = '(', close = ')' },
        { open = "'", close = "'", notIn = { 2 } }, { open = '"', close = '"', notIn = { 2 } },
    }
    for size = 1, 5 do
        local equals = ('='):rep(size)
        pairsList[#pairsList+1] = { open = '[' .. equals, close = equals .. ']' }
    end
    local rules = {
        { beforeText = [[\)\s*$]], afterText = [[^\s*end\b]], action = { indentAction = 2 } },
        { beforeText = [[\b(then|do|else)\s*$]], afterText = [[^\s*end\b]], action = { indentAction = 2 } },
        { beforeText = [[\brepeat\s*$]], afterText = [[^\s*until\b]], action = { indentAction = 2 } },
    }
    if scope and scope.config:get(scope.uri, 'Lua.language.completeAnnotation') then
        for _, prefix in ipairs { '---@', '--- @', '--- ', '---' } do
            rules[#rules+1] = { beforeText = [[^\s*]] .. prefix, action = { indentAction = 0, appendText = prefix } }
        end
    end
    self.client:notify('$/languageConfiguration', {
        id = 'lua', configuration = { autoClosingPairs = pairsList, onEnterRules = rules },
    })
end
