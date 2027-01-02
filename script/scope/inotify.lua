local fs = require 'bee.filesystem'
local filewatch = require 'bee.filewatch'

---@class Scope.DirectoryWatch
---@field native bee.filewatch.watch
---@field paths table<string, true>
---@field removed table<string, true>
---@field moved? boolean
local Watch = {}
Watch.__index = Watch

local function open()
    local native = filewatch.create()
    native:set_recursive(false)
    native:set_follow_symlinks(false)
    return native
end

--- 为一个 Linux 项目创建所有根共用的目录监听器。
---@return Scope.DirectoryWatch
function Watch.create()
    return setmetatable({ native = open(), paths = {}, removed = {} }, Watch)
end

--- 登记扫描到的目录或获准读取的资源所在目录。
---@param path string
function Watch:add(path)
    self.paths[path] = true
    self.removed[path] = nil
    self.native:add(path)
end

function Watch:__close()
    local native <close> = self.native
end

---@param watch Scope.DirectoryWatch
local function refresh(watch)
    for path in pairs(watch.removed) do
        watch.paths[path] = nil
        watch.removed[path] = nil
    end
    if not watch.moved then return end
    watch.moved = false
    do
        local previous <close> = watch.native
    end
    watch.native = open()
    for path in pairs(watch.paths) do
        if fs.is_directory(fs.path(path)) then
            watch.native:add(path)
        else
            watch.paths[path] = nil
        end
    end
end

--- 取出一个文件变更，在读完本批事件后修正随父目录移动的子目录监听。
---@return string?
---@return string?
function Watch:select()
    local event, path = self.native:select()
    if not event then
        if self.moved or next(self.removed) then refresh(self) end
    elseif path and self.paths[path] then
        if event == 'rename' then
            self.removed[path] = true
        elseif self.removed[path] or not fs.is_directory(fs.path(path)) then
            self.moved = true
        end
    end
    return event, path
end

return Watch
