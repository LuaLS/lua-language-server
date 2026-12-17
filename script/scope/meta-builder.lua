---@class MetaBuilder
local M = Class 'MetaBuilder'

---@param version 'Lua 5.1' | 'Lua 5.2' | 'Lua 5.3' | 'Lua 5.4' | 'Lua 5.5' | 'LuaJIT'
---@param language 'en-us' | 'zh-cn' | string
---@param encoding Encoder.Encoding
function M:__init(version, language, encoding)
    self.version  = version
    self.language = ls.locale.resolve(language)
    self.encoding = encoding
end

--- 获取当前 Lua 版本的文档链接格式键。
---@return string?
function M:getDocFormater()
    if not ls.server then
        return nil
    end
    local minor = self.version:match '^Lua 5%.([1-5])$'
    local version = minor and '5' .. minor or self.version == 'LuaJIT' and 'JIT'
    if not version then
        return nil
    end
    local native = ls.server.client.params.initializationOptions?['viewDocument']
    local prefix = native and 'HOVER_NATIVE_DOCUMENT_LUA' or 'HOVER_DOCUMENT_LUA'
    local key = prefix .. version
    -- 缺少文档模板时，本地化接口会返回键名本身。
    if ls.locale.get(key, self.language) == key then
        return nil
    end
    return key
end

--- 命令行、原生链接和网页链接生成的注释不同，不能共用同一组文件。
---@return string
function M:getCacheKey()
    local key = table.concat({ self.version, self.language, self.encoding }, ' ')
    local format = self:getDocFormater()
    return format and key .. ' ' .. format or key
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

---@param script string
---@return string
function M:compileFile(script)
    local middleBuf = {}
    local compileBuf = {}

    local last = 1
    for start, lua, finish in script:gmatch '()%-%-%-%#([^\n\r]*)()' do
        ---@cast finish integer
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
        DISABLE = function ()
        end
    }, { __index = _ENV })

    local suc = xpcall(function ()
        assert(load(middleScript, middleScript, 't', env))()
    end, log.error)
    if not suc then
        log.debug('MiddleScript:\n', middleScript)
    end
    local text = table.concat(compileBuf)
    return text
end

---@class MetaBuilder.API
local function filterBuiltins(text, library, policy)
    if not policy then
        return text
    end
    local mode = policy[library]
    if mode == 'disable' then
        return ''
    end
    local output, comments = {}, {}
    for line in (text .. '\n'):gmatch('([^\n]*)\n') do
        local name = line:match('^function%s+([%w_%.:]+)%s*%(')
        if line:find('^%s*%-%-') then
            comments[#comments+1] = line
        else
            local status = name and (policy[name] or mode)
            if status ~= 'disable' then
                for _, comment in ipairs(comments) do
                    output[#output+1] = comment
                end
                if status == 'deprecated' then
                    output[#output+1] = '---@deprecated'
                end
                output[#output+1] = line
            end
            comments = {}
        end
    end
    for _, comment in ipairs(comments) do
        output[#output+1] = comment
    end
    return table.concat(output, '\n')
end

local API = {}

---@package
API.compiled = {}

---@type table<Uri, string>
local packageSources = {}

--- 核对输入是否为服务端生成的标准库 package 源码。
---@param uri Uri
---@param text string
---@return boolean
function API.isTrustedPackageSource(uri, text)
    return packageSources[uri] == text
end

---@async
---@param version 'Lua 5.1' | 'Lua 5.2' | 'Lua 5.3' | 'Lua 5.4' | 'Lua 5.5' | 'LuaJIT'
---@param language 'en-us' | 'zh-cn' | string
---@param encoding Encoder.Encoding
---@return Uri
---@param builtin? table<string, string>
function API.compile(version, language, encoding, builtin)
    local builder = New 'MetaBuilder' (version, language, encoding)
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
    local sourceDir = ls.env.ROOT_URI / 'meta' / 'template'
    local targetDir = ls.uri.normalize(ls.env.META_URI / key)

    if API.compiled[key] then
        return targetDir
    end
    API.compiled[key] = true

    local sourceFiles = ls.afs.getChilds(sourceDir)
    if not sourceFiles then
        log.error('Failed to read meta template:', sourceDir)
        return targetDir
    end

    for _, sourceFile in ipairs(sourceFiles) do
        local fileName = ls.fs.relative(sourceFile, sourceDir)
        local targetFile = targetDir / fileName

        local content = ls.afs.read(sourceFile)
        if not content then
            log.error('Failed to read meta template file:', sourceFile)
            goto continue
        end

        local compiledContent = builder:compileFile(content)
        if #policy > 0 then
            local library = fileName:gsub('^/+', ''):gsub('%.lua$', '')
            compiledContent = filterBuiltins(compiledContent, library, builtin)
        end
        if sourceFile == (sourceDir / 'package.lua') or sourceFile == (sourceDir / 'basic.lua') then
            packageSources[targetFile] = compiledContent
        end
        -- 多个服务与项目测试共享标准库目录。避免重复写入触发其他工作区的文件监听。
        if ls.afs.read(targetFile) ~= compiledContent then
            ls.afs.write(targetFile, compiledContent)
        end

        ::continue::
    end

    return targetDir
end

return API
