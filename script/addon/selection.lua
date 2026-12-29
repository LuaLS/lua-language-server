local files = require 'addon.files'
local manifest = require 'addon.package'
local M = {}

---@class Addon.Entry
---@field name string
---@field explicit boolean
---@field parents string[]
---@field selection Addon.Selection
---@field declaration? Addon.Package
---@field reason? string

--- 按显式包和直接依赖生成项目清单，分别解析来源，不展开隐式依赖的依赖。
---@param names string[]
---@param options table<string, Addon.Selection>
---@param managed fun(name: string): Addon.Package?, string?
---@return Addon.Entry[]
function M.collect(names, options, managed)
    ---@type Addon.Entry[], table<string, Addon.Entry>
    local entries, index = {}, {}
    ---@param name string
    ---@param parent? string
    local function add(name, parent)
        local prior = index[name]
        if prior then
            if parent then prior.parents[#prior.parents+1] = parent end
            return
        end
        local choice = options[name] or {}
        ---@type Addon.Entry
        local entry = { name = name, selection = choice, explicit = not parent, parents = {} }
        if parent then entry.parents[1] = parent end
        index[name] = entry
        entries[#entries+1] = entry
        if not files.name(name) then
            entry.reason = 'invalid package name'
        elseif choice.path then
            entry.declaration, entry.reason = manifest.open(name, choice.path)
        else
            entry.declaration, entry.reason = managed(name)
        end
    end
    for _, name in ipairs(names) do add(name) end
    local explicitCount = #entries
    for i = 1, explicitCount do
        local entry = entries[i]
        if entry then
            for _, dep in ipairs(entry.declaration?.dependencies or {}) do add(dep, entry.name) end
        end
    end
    return entries
end

--- 将包名及依赖来源附加到错误提示中。
---@param entry Addon.Entry
---@return string
function M.message(entry)
    local parent = #entry.parents > 0 and ' (required by ' .. table.concat(entry.parents, ', ') .. ')' or ''
    return entry.name .. parent .. ': ' .. (entry.reason or 'missing package')
end

return M
