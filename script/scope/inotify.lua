local fs = require 'bee.filesystem'
local filewatch = require 'bee.filewatch'

---@class Scope.DirectoryWatch
---@field native bee.filewatch.watch
---@field paths table<string, string>
---@field aliases table<string, table<string, true>>
---@field pending { event: string, path: string }[]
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
    return setmetatable({
        native = open(),
        paths = {},
        aliases = {},
        pending = {},
        removed = {},
    }, Watch)
end

---@param watch Scope.DirectoryWatch
---@param path string
---@return string
local function directory(watch, path)
    local parent, tail = path:match('^(.*)(/[^/]+)$')
    local base = watch.paths[parent]
    local dir = fs.path(path)
    if base and tail and fs.symlink_status(dir):type() ~= 'symlink' then
        if base == parent then return path end
        return base .. tail
    end
    local ok, resolved = pcall(fs.canonical, dir)
    return ok and resolved:string() or path
end

--- 登记扫描到的目录或获准读取的资源所在目录。
---@param path string
function Watch:add(path)
    self.native:add(path)
    if self.paths[path] and not self.removed[path] then return end
    self.removed[path] = nil
    local real = directory(self, path)
    self.paths[path] = real
    if real ~= path then
        local group = self.aliases[real] or { [real] = true }
        group[path] = true
        self.aliases[real] = group
    end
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
    local previous = watch.paths
    watch.paths = {}
    watch.aliases = {}
    for path in pairs(previous) do
        if fs.is_directory(fs.path(path)) then
            watch:add(path)
        end
    end
end

---@param watch Scope.DirectoryWatch
---@param event string
---@param path string
local function mirror(watch, event, path)
    if not next(watch.aliases) then return end
    local parent, tail = path:match('^(.*)(/[^/]+)$')
    local real = watch.paths[parent]
    local group = watch.aliases[real]
    if not group or not tail then return end
    for alias in pairs(group) do
        if alias ~= parent and watch.paths[alias] == real then
            watch.pending[#watch.pending+1] = { event = event, path = alias .. tail }
        end
    end
end

--- 取出一个文件变更，在读完本批事件后修正随父目录移动的子目录监听。
---@return string?
---@return string?
function Watch:select()
    local pending = self.pending[#self.pending]
    local event, path
    if pending then
        self.pending[#self.pending] = nil
        event, path = pending.event, pending.path
    else
        event, path = self.native:select()
        if not event or not path then
            if self.moved or next(self.removed) then refresh(self) end
            return nil, nil
        end
        mirror(self, event, path)
    end
    local real = self.paths[path]
    if real then
        if event == 'rename' then
            if self.aliases[real] then self.moved = true end
            if fs.is_directory(fs.path(path)) and directory(self, path) ~= real then
                self.moved = true
                return 'relink', path
            end
            self.removed[path] = true
        elseif self.removed[path] or not fs.is_directory(fs.path(path)) then
            self.moved = true
        end
    end
    return event, path
end

return Watch
