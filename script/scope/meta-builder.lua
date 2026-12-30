local clientOptions = require 'language-server.initialization-options'

---@class MetaBuilder
---@field library? string
---@field builtin? table<string, string>
---@field unavailable table<string, string>
local M = Class 'MetaBuilder'

---@param version 'Lua 5.1' | 'Lua 5.2' | 'Lua 5.3' | 'Lua 5.4' | 'Lua 5.5' | 'LuaJIT'
---@param language 'en-us' | 'zh-cn' | string
---@param encoding Encoder.Encoding
function M:__init(version, language, encoding)
    self.unavailable = {}
    self.version  = version
    self.language = ls.locale.resolve(language)
    self.encoding = encoding
end

--- 获取当前 Lua 版本的文档链接格式键和缓存目录使用的链接模式。
---@return string?
---@return 'native'|'web'|nil
function M:getDocFormater()
    local server = ls.server
    if not server then
        return nil, nil
    end
    local minor = self.version:match '^Lua 5%.([1-5])$'
    local version = minor and '5' .. minor or self.version == 'LuaJIT' and 'JIT'
    if not version then
        return nil, nil
    end
    local native = clientOptions(server.client.params)?.viewDocument
    local prefix = native and 'HOVER_NATIVE_DOCUMENT_LUA' or 'HOVER_DOCUMENT_LUA'
    local key = prefix .. version
    -- 缺少文档模板时，本地化接口会返回键名本身。
    if ls.locale.get(key, self.language) == key then
        return nil, nil
    end
    return key, native and 'native' or 'web'
end

--- 命令行、原生链接和网页链接生成的注释不同，不能共用同一组文件。
---@return string
function M:getCacheKey()
    local key = table.concat({ self.version, self.language, self.encoding }, ' ')
    local _, mode = self:getDocFormater()
    return mode and key .. ' ' .. mode or key
end

function M:convertLink(text)
    local fmt = self:getDocFormater()
    return text:gsub('%$([%.%w_%:]+)', function (name)
        local lastDot = ''
        if name:sub(-1) == '.' then
            name = name:sub(1, -2)
            lastDot = '.'
        end
        if fmt then
            return ('[{}]({})' % { name, ls.locale.get(fmt, self.language) % { 'pdf-' .. name } })
                .. lastDot
        else
            return ('`%s`'):format(name) .. lastDot
        end
    end):gsub('§([%.%w]+)', function (name)
        local lastDot = ''
        if name:sub(-1) == '.' then
            name = name:sub(1, -2)
            lastDot = '.'
        end
        if fmt then
            return ('[§{}]({})' % { name, ls.locale.get(fmt, self.language) % { name } }) .. lastDot
        else
            return ('`%s`'):format(name) .. lastDot
        end
    end)
end

function M:createViewDocument(name)
    local fmt = self:getDocFormater()
    if not fmt then
        return nil
    end
    name = name:match '[%w_%.%:]+'
    if name:sub(-1) == '.' then
        name = name:sub(1, -2)
    end
    return '[{}]({})' % {
        ls.locale.get('HOVER_VIEW_DOCUMENTS', self.language),
        ls.locale.get(fmt, self.language) % { 'pdf-' .. name },
    }
end

---@param builder MetaBuilder
---@param name string
---@param versions string
---@param moduleOnly? boolean
---@return boolean
local function available(builder, name, versions, moduleOnly)
    local mode = builder.builtin?[name]
    if mode == 'disable' then return false end
    if mode == 'enable' or mode == 'deprecated' then return true end
    local runtime = builder.version == 'LuaJIT' and 'JIT' or builder.version:sub(5)
    for option in versions:gmatch '[^, %s]+' do
        if option == runtime then return true end
    end
    if not moduleOnly then
        builder.unavailable[name] = versions:gsub('JIT', 'LuaJIT'):gsub('5%.%d', 'Lua %0')
    end
    return false
end

---@param builder MetaBuilder
---@param text string
---@param library string
---@return string
local function filterBuiltins(builder, text, library)
    local policy = builder.builtin
    local mode = policy?[library]
    local output, comments = {}, {}
    local versions
    for line in (text .. '\n'):gmatch('([^\n]*)\n') do
        if line:find('^%s*%-%-') or versions and line:match('^%s*$') then
            versions = line:match('^%-%-%-@version%s+([^\r]+)') or versions
            comments[#comments+1] = line
        else
            local name = line:match('^function%s+([%w_%.:]+)%s*%(')
                      or line:match('^([%w_%.]+)%s*=')
            local status = name and policy?[name]
            if status == 'default' then status = nil end
            if status ~= 'disable' and (not versions or not name or name == library or available(builder, name, versions)) then
                for _, comment in ipairs(comments) do
                    output[#output+1] = comment
                end
                if name and (status or mode) == 'deprecated' then
                    output[#output+1] = '---@deprecated'
                end
                output[#output+1] = line
            end
            comments = {}
            versions = nil
        end
    end
    for _, line in ipairs(comments) do
        output[#output+1] = line
    end
    return table.concat(output, '\n')
end

local toolLibraries = {
    tools = true,
    ['tools-lua'] = true,
}

---@param script string
---@return string
function M:compileFile(script)
    local library = self.library or script:match('%-%-%-@meta%s+([%w_%.]+)') or '_'
    if not toolLibraries[library] and self.builtin?[library] == 'disable' then return '' end
    local disabled = false
    local middleBuf = {}
    local compileBuf = {}

    local last = 1
    for start, lua, finish in script:gmatch '()%-%-%-%#([^\n\r]*)()' do
        middleBuf[#middleBuf+1] = ('PUSH [===[%s]===]'):format(script:sub(last, start - 1))
        middleBuf[#middleBuf+1] = lua
        last = finish
    end
    middleBuf[#middleBuf+1] = ('PUSH [===[%s]===]'):format(script:sub(last))
    local middleScript = table.concat(middleBuf, '\n')
    local version, jit
    if self.version == 'LuaJIT' then
        version = 5.1
        jit = true
    else
        version = tonumber(self.version:sub(-3)) or 5.5
        jit = false
    end

    local env = setmetatable({
        VERSION = version,
        JIT     = jit,
        PUSH    = function (text)
            compileBuf[#compileBuf+1] = text
        end,
        ---@param name string
        ---@param manual? boolean
        DES     = function (name, manual)
            local des = ls.locale.get(name, self.language)
            compileBuf[#compileBuf+1] = '---\n'
            for line in ls.util.eachLine(des) do
                compileBuf[#compileBuf+1] = '---'
                compileBuf[#compileBuf+1] = self:convertLink(line)
                compileBuf[#compileBuf+1] = '\n'
            end
            local viewDocument = manual ~= false and self:createViewDocument(name)
            if viewDocument then
                compileBuf[#compileBuf+1] = '---\n---'
                compileBuf[#compileBuf+1] = viewDocument
                compileBuf[#compileBuf+1] = '\n'
            end
            compileBuf[#compileBuf+1] = '---\n'
        end,
        ---@param name string
        DESTAIL = function (name)
            local des = ls.locale.get(name, self.language)
            compileBuf[#compileBuf+1] = self:convertLink(des):gsub('[\r\n]', '...')
            compileBuf[#compileBuf+1] = '\n'
        end,
        ALIVE   = function (str)
            local isAlive
            for piece in str:gmatch '[^%,]+' do
                if piece:sub(1, 1) == '>' then
                    local alive = tonumber(piece:sub(2))
                    if not alive or version >= alive then
                        isAlive = true
                        break
                    end
                elseif piece:sub(1, 1) == '<' then
                    local alive = tonumber(piece:sub(2))
                    if not alive or version <= alive then
                        isAlive = true
                        break
                    end
                else
                    local alive = tonumber(piece)
                    if not alive or version == alive then
                        isAlive = true
                        break
                    end
                end
            end
            if not isAlive then
                compileBuf[#compileBuf+1] = '---@deprecated\n'
            end
        end,
        DISABLED = function (library)
            return self.builtin?[library] == 'disable'
        end,
        AVAILABLE = function (name, versions, moduleOnly)
            return available(self, name, versions, moduleOnly)
        end,
        LIBRARY = function (versions, moduleOnly)
            disabled = not available(self, library, versions, moduleOnly)
        end
    }, { __index = _ENV })

    local suc = xpcall(function ()
        assert(load(middleScript, middleScript, 't', env))()
    end, log.error)
    if not suc then
        log.debug('MiddleScript:\n', middleScript)
    end
    if disabled then return '' end
    local text = table.concat(compileBuf)
    if toolLibraries[library] then return text end
    return filterBuiltins(self, text, library)
end

---@class MetaBuilder.API
local API = {}

---@type table<Uri, table<string, string>>
API.unavailable = {}

---@package
API.compiled = {}

---@type table<Uri, Uri[]>
API.generated = {}

---@type table<Uri, string>
local toolSources = {}

---@type table<string, Task>
local generating = {}

--- 按生成路径和完整内容核对提供内置元编程别名的源码。
---@param uri Uri
---@param text string
---@return boolean
function API.isTrustedPackageSource(uri, text)
    return toolSources[uri] == text
end

---@async
---@param version 'Lua 5.1' | 'Lua 5.2' | 'Lua 5.3' | 'Lua 5.4' | 'Lua 5.5' | 'LuaJIT'
---@param language 'en-us' | 'zh-cn' | string
---@param encoding Encoder.Encoding
---@return Uri
---@param builtin? table<string, string>
function API.compile(version, language, encoding, builtin)
    local builder = New 'MetaBuilder' (version, language, encoding)
    builder.builtin = builtin
    local key = builder:getCacheKey()
    local policy = {}
    for name, value in pairs(builtin or {}) do
        if value ~= 'default' then
            policy[#policy+1] = name .. '=' .. value
        end
    end
    if #policy > 0 then
        table.sort(policy)
        local hash = 5381
        for byte in table.concat(policy, '\0'):gmatch('.') do
            hash = hash * 33 ~ byte:byte()
        end
        key = key .. ' ' .. tostring(hash)
    end
    local version = ls.env.version == '<Unknown>' and 'unversioned' or ls.env.version
    local targetDir = ls.uri.normalize(ls.env.META_URI / version / key)

    if API.compiled[targetDir] then
        return targetDir
    end
    local task = generating[targetDir]
    if not task then
        task = ls.task.create()
        generating[targetDir] = task
        task:executeSync(function ()
            local release <close> = ls.gc.node(function () generating[targetDir] = nil end)
            API.compiled[targetDir] = builder:generate(targetDir)
        end)
    end
    task:await()
    return targetDir
end

--- 完成整套标准库的生成后再发布文件清单和版本信息。
---@async
---@param targetDir Uri
---@return boolean
function M:generate(targetDir)
    local sourceDir = ls.env.ROOT_URI / 'meta' / 'template'
    local sourceFiles = ls.afs.getChilds(sourceDir)
    if not sourceFiles then
        log.error('Failed to read meta template:', sourceDir)
        return false
    end

    local files, tools = {}, {}
    local complete = true
    for _, sourceFile in ipairs(sourceFiles) do
        local fileName = ls.fs.relative(sourceFile, sourceDir)
        if not fileName then
            log.error('Failed to resolve meta template path:', sourceFile)
            complete = false
            goto continue
        end
        local targetFile = targetDir / fileName

        local content = ls.afs.read(sourceFile)
        if not content then
            log.error('Failed to read meta template file:', sourceFile)
            complete = false
            goto continue
        end

        self.library = fileName:gsub('^/+', ''):gsub('%.lua$', '')
        local compiledContent = self:compileFile(content)
        -- 多个服务与项目测试共享标准库目录。避免重复写入触发其他工作区的文件监听。
        if ls.afs.read(targetFile) ~= compiledContent and not ls.afs.write(targetFile, compiledContent) then
            log.error('Failed to write meta file:', targetFile)
            complete = false
            goto continue
        end
        if toolLibraries[self.library] then
            tools[targetFile] = compiledContent
        end
        if compiledContent ~= '' then
            files[#files+1] = targetFile
        end

        ::continue::
    end

    for uri, text in pairs(tools) do toolSources[uri] = text end
    API.generated[targetDir] = files
    API.unavailable[targetDir] = self.unavailable
    return complete
end

return API
