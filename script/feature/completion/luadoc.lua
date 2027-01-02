local guide = require 'parser.guide'

ls.feature.provider.completion(function (param, action) ---@async
    if not param.inComment or not param.inLuaDoc then
        return
    end
    local ast, text = param.snapshot, param.document.text
    local line = param.lineLeft
    local indent, pad = line:match('^([ \t]*)%-%-%-( ?)$')
    if not indent or not pad then
        return
    end
    local following = text:match('^\r?\n[ \t]*()', param.offset + 1)
    if not following then
        return
    end
    local commentStart = param.offset - #line + #indent
    local opener
    for _, source in ipairs(param.sources) do
        if ast.kind[source] == 'comment' and ast.data[source] == 'line'
        and guide.getRange(ast, source) == commentStart then
            opener = source
            break
        end
    end
    if not opener then
        return
    end
    local snippet = ls.feature.edits.functionAnnotations.snippet(param.vm, param.uri, ast, following - 1, indent, pad)
    if not snippet then return end
    action.push {
        label = '@param;@return',
        kind = ls.spec.CompletionItemKind.Snippet,
        filterText = '---',
        insertTextFormat = 2,
        textEdit = {
            start = param.offset,
            finish = param.offset,
            newText = snippet,
        },
    }
end)
