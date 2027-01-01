require 'file'

do
    -- 增量编辑：正常路径
    local uri = 'file:///root/sync-a.lua'
    ls.file.create(uri)
    ls.file.setClientText(uri, 'abc', 1)
    ls.file.applyClientChanges(uri, {{
        range = { start = { line = 0, character = 1 }, ['end'] = { line = 0, character = 1 } },
        text = 'X',
    }}, 2, 'utf-16')
    local file = assert(ls.file.get(uri))
    lt.assertEquals(file:getText(), 'aXbc')
    file:removeByClient()
end

do
    -- 回归：didOpen 重发全文后 merger 必须重置，后续增量不能基于旧文本
    local uri = 'file:///root/sync-b.lua'
    ls.file.create(uri)
    ls.file.setClientText(uri, 'abc', 1)
    ls.file.applyClientChanges(uri, {{
        range = { start = { line = 0, character = 1 }, ['end'] = { line = 0, character = 1 } },
        text = 'X',
    }}, 2, 'utf-16')
    ls.file.setClientText(uri, 'hello', 3)
    ls.file.applyClientChanges(uri, {{
        range = { start = { line = 0, character = 5 }, ['end'] = { line = 0, character = 5 } },
        text = '!',
    }}, 4, 'utf-16')
    local file = assert(ls.file.get(uri))
    lt.assertEquals(file:getText(), 'hello!')
    file:removeByClient()
end

do
    -- 无 range 的全量替换
    local uri = 'file:///root/sync-c.lua'
    ls.file.create(uri)
    ls.file.setClientText(uri, 'abc', 1)
    ls.file.applyClientChanges(uri, {{
        text = 'xyz',
    }}, 2, 'utf-16')
    local file = assert(ls.file.get(uri))
    lt.assertEquals(file:getText(), 'xyz')
    file:removeByClient()
end

do
    -- 回归：会话重开（didClose+didOpen 全文）后 merger 必须重建，增量基于新全文
    local uri = 'file:///root/sync-d.lua'
    ls.file.create(uri)
    ls.file.setClientText(uri, 'line1', 1)
    ls.file.applyClientChanges(uri, {{
        range = { start = { line = 0, character = 5 }, ['end'] = { line = 0, character = 5 } },
        text = '!',
    }}, 2, 'utf-16')
    assert(ls.file.get(uri)):removeByClient()
    ls.file.setClientText(uri, 'brand new text', 10)
    ls.file.applyClientChanges(uri, {{
        range = { start = { line = 0, character = 14 }, ['end'] = { line = 0, character = 14 } },
        text = '?',
    }}, 11, 'utf-16')
    local file = assert(ls.file.get(uri))
    lt.assertEquals(file:getText(), 'brand new text?')
    file:removeByClient()
end

do
    -- 回归：merger 基态与 clientText 脱节时（外部直接重设 clientText），文本对比触发重建
    local uri = 'file:///root/sync-e.lua'
    ls.file.create(uri)
    ls.file.setClientText(uri, 'abc', 1)
    ls.file.applyClientChanges(uri, {{
        range = { start = { line = 0, character = 1 }, ['end'] = { line = 0, character = 1 } },
        text = 'X',
    }}, 2, 'utf-16')
    -- merger 基态为 'aXbc'，但 clientText 被外部重设为 'zzz'（未清 merger）
    local file = assert(ls.file.get(uri))
    file.clientText = 'zzz'
    ls.file.applyClientChanges(uri, {{
        range = { start = { line = 0, character = 3 }, ['end'] = { line = 0, character = 3 } },
        text = 'Y',
    }}, 3, 'utf-16')
    lt.assertEquals(file:getText(), 'zzzY')
    file:removeByClient()
end

do
    local class = require 'class'
    local uri = 'file:///root/compact.lua'
    ls.file.create(uri)
    local file = assert(ls.file.get(uri))
    assert(file:getTransferText() == '')
    local text = ('local x = "中文\0"\r\n'):rep(200)
    file:setServerText(text)
    local changes = 0
    file.onDidChange:on(function () changes = changes + 1 end)
    file:compactServerText()
    local native = require 'luals.native'
    assert(file:getTransferText() == text)
    local content = file:getTransferContent()
    if native.packColdData then
        assert(type(content) == 'userdata')
        local reads = 0
        local open = native.openGraphData
        local restore <close> = function () native.openGraphData = open end
        native.openGraphData = function (data)
            reads = reads + 1
            return open(data)
        end
        -- 后台读取不留展开副本，前台首次读取才缓存正文。
        assert(file:getTransferText() == text and file:getTransferText() == text)
        assert(reads == 2)
        assert(file:getText() == text and file:getText() == text)
        assert(reads == 3)
        file:useSharedText(content)
        assert(file:getTransferContent() == content and reads == 3)
        assert(file:getText() == text and reads == 4)
        file:compactServerText()
    end
    class.flush(file)
    file:setServerText(text)
    assert(file:getText() == text and changes == 0)
    file:compactServerText()
    file:setClientText(text, 1)
    file:setClientText('edit', 2)
    file:compactServerText()
    file:setServerText(text .. 'return x')
    file:useSharedText(content)
    assert(file:getTransferContent() == 'edit' and file:getTransferText() == 'edit')
    assert(file:getText() == 'edit' and changes == 1)
    file:removeByClient()
    assert(file:getText() == text .. 'return x' and changes == 2)
    file:compactServerText()
    file:removeByServer()
    assert(not ls.file.get(uri))
end
