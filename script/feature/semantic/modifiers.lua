local names = {
    'declaration', 'modification', 'definition', 'readonly', 'static', 'deprecated',
    'abstract', 'async', 'documentation', 'defaultLibrary', 'global',
}
---@type table<string, integer>
local masks = {}
for index, name in ipairs(names) do
    masks[name] = 1 << (index - 1)
end

return { names = names, masks = masks }
