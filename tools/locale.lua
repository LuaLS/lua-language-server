local asModule = ... == 'locale-tool'
if not asModule then
    package.path = package.path .. ';script/?.lua;tools/?.lua'
end

local fs   = require 'bee.filesystem'
local util = require 'utility'

local function getLongStringMark(text)
    return text:match '^%[[=]*%['
end

local function isLongStringFinish(text, mark)
    local emark = mark:gsub('%[', ']')
    return util.stringEndWith(text, emark)
end

local escapes = {
    ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t', ['"'] = '\\"', ['\\'] = '\\\\',
}

local function quote(text)
    local escaped = text:gsub('[%c"\\]', function (char)
        return escapes[char] or ('\\' .. tostring(char:byte() + 1000):sub(2))
    end)
    return '"' .. escaped .. '"'
end

local function parseLocale(fileContent)
    local data = {
        map  = {},
        list = {},
    }
    if not fileContent then
        return data
    end
    local chunk, err = load(fileContent, 'locale', 't', {})
    if not chunk then
        return nil, err
    end
    local ok, entries = pcall(chunk)
    if ok and type(entries) == 'table' then
        local comments = {}
        for line in util.eachLine(fileContent) do
            local key, comment = line:match('^%s*%[(.-)%]%s*=.*,(%s*%-%- .+)$')
            if key then
                comments[key] = comment
            end
        end
        for key, value in pairs(entries) do
            if type(key) ~= 'string' or type(value) ~= 'string' then
                return nil, 'Expected string keys and translations'
            end
            local entry = {
                key = key,
                content = { quote(value) },
                comment = comments[quote(key)],
            }
            data.map[key] = entry
            data.list[#data.list+1] = entry
        end
        table.sort(data.list, function (a, b) return a.key < b.key end)
        return data
    end
    if fileContent:find('^%s*return') or not fileContent:find('[%w_.]+%s*=%s*\n') then
        return nil, 'Invalid locale table'
    end
    local current
    local inLongString
    for currentLine, lineCount in util.eachLine(fileContent) do
        local line = currentLine
        if inLongString and current then
            current.content[#current.content+1] = line
            if isLongStringFinish(line, inLongString) then
                inLongString = nil
            end
            goto CONTINUE
        end
        local comment = line:match '%s*%-%- TODO.+$'
        if comment then
            line = line:sub(1, - #comment - 1)
        end
        local key, space = line:match '^(.-)(%s*)=%s*$'
        if key then
            current = {
                key     = key,
                line    = lineCount,
                space   = space,
                comment = comment,
                content = {},
            }
            if not data.map[key] then
                data.map[key] = current
                data.list[#data.list+1] = current
            end
        elseif current then
            if line:find '^%s*$' then
                current = nil
            else
                current.content[#current.content+1] = line
                inLongString = getLongStringMark(line)
                if inLongString and isLongStringFinish(line, inLongString) then
                    inLongString = false
                end
            end
        end
        ::CONTINUE::
    end
    return data
end

local localeNames = { table.unpack(require 'runtime.locales'.names) }

local function mergeList(allKeys, list)
    local keyMap = {}
    for _, key in ipairs(allKeys) do
        keyMap[key] = true
    end
    local leftFix = 0

    for i, data in ipairs(list) do
        local key = data.key
        local leftIndex = i + leftFix
        local left = allKeys[leftIndex]
        if not left then
            if not keyMap[key] then
                keyMap[key] = true
                allKeys[#allKeys+1] = key
            end
            goto CONTINUE
        end
        if left == key then
            goto CONTINUE
        end
        for j = leftIndex + 1, #allKeys do
            if allKeys[j] == key then
                leftFix = j - i
                goto CONTINUE
            end
        end
        for j = i + 1, #list do
            if list[j].key == key then
                leftFix = j - i
                goto CONTINUE
            end
        end
        if not keyMap[key] then
            keyMap[key] = true
            table.insert(allKeys, leftIndex, key)
        end
        ::CONTINUE::
    end
end

local function needSplit(key, lastKey)
    if not lastKey then
        return false
    end
    if not key:find('%.', 1) or key:find(' ', 1, true) then
        return false
    end
    return key:match '%w+' ~= lastKey:match '%w+'
end

---@param localeName string
---@param allKeys string[]
---@param localeMap table<string, { map: table<string, { content: string[], comment?: string }> }>
---@return string
local function buildLocaleFile(localeName, allKeys, localeMap)
    local lines = {}
    local lastKey
    local blocks = {}
    local currentBlock = {}
    blocks[#blocks+1] = currentBlock
    for _, key in ipairs(allKeys) do
        if needSplit(key, lastKey) then
            currentBlock = {}
            blocks[#blocks+1] = currentBlock
        end
        lastKey = key
        currentBlock[#currentBlock+1] = key
    end

    lines[#lines+1] = 'return {'
    for _, block in ipairs(blocks) do
        for _, key in ipairs(block) do
            local data = localeMap[localeName].map[key]
            local comment
            if data then
                local needTranslate = false
                if localeName == 'en-us' then
                    local utfLen  = 0
                    local charLen = 0
                    for _, line in ipairs(data.content) do
                        utfLen  = utfLen  + util.utf8Len(line)
                        charLen = charLen + #line
                    end
                    if charLen > 0 and utfLen / charLen < 0.8 then
                        needTranslate = true
                    end
                else
                    --if #data.content > 1 or #data.content[1] > 2 then
                    --    local enContent = localeMap['en-us'].map[key] and localeMap['en-us'].map[key].content
                    --    if enContent then
                    --        needTranslate = #data.content == #enContent
                    --        for i, line in ipairs(data.content) do
                    --            if line ~= enContent[i] then
                    --                needTranslate = false
                    --            end
                    --        end
                    --    end
                    --end
                end
                if needTranslate then
                    comment = ' -- TODO: need translate!'
                end
            else
                data = localeMap['en-us'].map[key] or localeMap['zh-cn'].map[key]
                if not data then
                    for _, name in ipairs(localeNames) do
                        data = localeMap[name].map[key]
                        if data then
                            break
                        end
                    end
                end
                comment = ' -- TODO: need translate!'
            end
            lines[#lines+1] = '    [' .. quote(key) .. '] = '
                .. table.concat(data.content, '\r\n') .. ',' .. (comment or data.comment or '')
        end
        lines[#lines+1] = ''
    end
    lines[#lines] = '}'
    return table.concat(lines, '\r\n') .. '\r\n'
end

--- 对齐各语言的完整键并生成可重新加载的翻译文件。
---@param contents table<string, string>
---@return table<string, string>?
---@return string?
local function organize(contents)
    local allKeys = {}
    local localeMap = {}
    for _, localeName in ipairs(localeNames) do
        local localeData, err = parseLocale(contents[localeName])
        if not localeData then
            return nil, err
        end
        localeMap[localeName] = localeData
        mergeList(allKeys, localeData.list)
    end
    table.sort(allKeys)
    local result = {}
    for _, localeName in ipairs(localeNames) do
        result[localeName] = buildLocaleFile(localeName, allKeys, localeMap)
    end
    return result
end

if asModule then
    return organize
end

for fullPath in fs.pairs(fs.path('locale')) do
    local name = fullPath:filename():string()
    if fs.is_directory(fullPath) and not util.arrayHas(localeNames, name) then
        localeNames[#localeNames+1] = name
    end
end

local function processFile(fileName)
    local contents = {}
    local paths = {}
    for _, name in ipairs(localeNames) do
        local path = (fs.path('locale') / name / (fileName .. '.lua')):string()
        paths[name] = path
        contents[name] = util.loadFile(path)
    end
    local result, err = organize(contents)
    if not result then
        print(fileName, err)
        return false
    end
    for name, content in pairs(result) do
        local ok, reason = util.saveFile(paths[name], content)
        if not ok then
            print(paths[name], reason)
            return false
        end
    end
    return true
end

for _, fileName in ipairs { 'script', 'meta', 'setting', 'client', 'cli' } do
    if not processFile(fileName) then
        return false
    end
end
