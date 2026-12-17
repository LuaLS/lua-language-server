---@alias LuaParser.Visibility 'public'|'private'|'protected'|'package'|'private,package'|'protected,package'

--- 合并成员访问权限，同一类权限保留范围更大的那一项。
---@param left? LuaParser.Visibility
---@param right string
---@return LuaParser.Visibility?
return function (left, right)
    if not left then
        if right == 'public' or right == 'private' or right == 'protected' or right == 'package' then
            return right
        end
        return nil
    end
    if left == right or left == 'public' then
        return left
    end
    if right == 'public' then
        return 'public'
    end
    local file = right == 'package' or left:find('package', 1, true)
    local derived = right == 'protected' or left:find('protected', 1, true)
    if derived then
        return file and 'protected,package' or 'protected'
    end
    return file and 'private,package' or 'private'
end
