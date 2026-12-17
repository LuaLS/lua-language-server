local project = require 'cli.project'
local M = {}
local levels = { 'Error', 'Warning', 'Information', 'Hint' }

local function sortDiagnostics(a, b)
    local left, right = a.range.start, b.range.start
    if left.line ~= right.line then
        return left.line < right.line
    end
    if left.character ~= right.character then
        return left.character < right.character
    end
    if a.code ~= b.code then
        return a.code < b.code
    end
    return a.message < b.message
end

local function pretty(results)
    for _, uri in ipairs(ls.util.getTableKeys(results, true)) do
        for _, item in ipairs(results[uri]) do
            local start = item.range.start
            print('{}:{}:{}: {} [{}] {}' % {
                ls.uri.decode(uri), start.line + 1, start.character + 1, levels[item.severity], item.code, item.message,
            })
        end
    end
end

--- 根据最终诊断级别过滤并输出项目检查结果。
---@return integer
---@return string?
function M.run()
    local level = ls.args.CHECKLEVEL
    local threshold = ls.spec.DiagnosticSeverity[level]
    if not threshold then
        return 2, 'Expected Error, Warning, Information or Hint for --check-level'
    end
    local format = ls.args.CHECK_FORMAT
    if format ~= nil and format ~= 'json' and format ~= 'pretty' then
        return 2, 'Expected pretty or json for --check-format'
    end
    local path = ls.args.CHECK_OUT_PATH
    if path ~= false and (type(path) ~= 'string' or path == '') then
        return 2, 'Expected a file for --check-out-path'
    end
    local results, seen = ls.json.createEmptyObject(), {}
    local count, files = 0, 0
    local converter = require 'feature.diagnostic.converter'
    local ok, err = project.each(ls.args.CHECK, function (_, uri, document) ---@async
        local diagnostics = ls.feature.diagnostic(uri)
        local filtered = {}
        for _, diag in ipairs(diagnostics) do
            if diag.level <= threshold then
                filtered[#filtered+1] = diag
            end
        end
        if not seen[uri] then
            seen[uri] = {}
            files = files + 1
        end
        for _, item in ipairs(converter.convert(document, filtered, 'utf-16')) do
            local key = ls.json.beautify(item)
            if not seen[uri][key] then
                seen[uri][key] = true
                results[uri] = results[uri] or {}
                table.insert(results[uri], item)
                count = count + 1
            end
        end
    end)
    if not ok then
        return 2, err
    end
    for _, items in pairs(results) do
        table.sort(items, sortDiagnostics)
    end
    if path or format == 'json' then
        path = path or ls.env.LOG_PATH .. '/check.json'
        local saved, reason = ls.util.saveFile(path, ls.json.beautify(results, { newline = '\r\n' }) .. '\r\n')
        if not saved then
            return 2, reason
        end
    end
    if not ls.args.QUIET then
        if not path or format == 'pretty' then
            pretty(results)
        end
        print('Checked {} files, {} diagnostics{}' % { files, count, path and ' -> ' .. path or '' })
    end
    return count > 0 and 1 or 0
end

return M
