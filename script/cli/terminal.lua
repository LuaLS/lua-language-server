---@param checkInput boolean
---@return boolean
return function (checkInput)
    if require 'bee.platform'.os == 'windows' then
        local windows = require 'bee.windows'
        return windows.isatty(io.stdout) and windows.isatty(io.stderr)
           and (not checkInput or windows.isatty(io.stdin))
    end
    return require 'luals.native'.interactiveOutput?(checkInput) or false
end
