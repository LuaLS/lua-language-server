local guide = require 'parser.guide'
local vm    = require 'vm'

local function formatArg(name, optional, view, default)
    local defView = vm.viewDefault(default)
    return ('%s%s: %s%s'):format(
        name,
        optional and '?' or '',
        view,
        defView and (' = ' .. defView) or ''
    )
end

local function asFunction(source)
    local args = {}
    local methodDef
    local parent = source.parent
    if parent and parent.type == 'setmethod' then
        methodDef = true
    end
    local uri = guide.getUri(source)
    if methodDef then
        args[#args+1] = ('self: %s'):format(vm.getInfer(parent.node):view(uri, 'any'))
    end
    if source.args then
        for i = 1, #source.args do
            local arg = source.args[i]
            if arg.type == 'self' then
                goto CONTINUE
            end
            if arg.type == '...' then
                -- Lua 5.5: check for named vararg (...args)
                if arg.name then
                    local varargName = guide.getKeyName(arg.name)
                    args[#args+1] = ('%s%s: %s'):format(
                        '...',
                        varargName,
                        vm.getInfer(arg):view(uri, 'any')
                    )
                else
                    args[#args+1] = ('%s%s'):format(
                        '...',
                        vm.getInfer(arg):view(uri, 'any')
                    )
                end
            else
                local name = arg.name or guide.getKeyName(arg)
                if name then
                    local argNode  = vm.compileNode(arg)
                    local default  = vm.getDefault(arg)
                    local optional = default ~= nil or argNode:isOptional()
                    args[#args+1] = formatArg(name, optional, vm.viewNonOptional(argNode, uri, 'any'), default)
                else
                    args[#args+1] = ('%s'):format(vm.getInfer(arg):view(uri, 'any'))
                end
            end
            ::CONTINUE::
        end
    end
    return args
end

local function asDocFunction(source)
    local args = {}
    if not source.args then
        return args
    end
    local uri = guide.getUri(source)
    for i = 1, #source.args do
        local arg = source.args[i]
        local name = arg.name[1]
        local default = vm.getDefault(arg)
        local view    = not arg.extends and 'any'
                     or default and vm.viewNonOptional(arg.extends, uri, 'any')
                     or vm.getInfer(arg.extends):view(uri, 'any')
        args[i] = formatArg(name, default or arg.optional, view, default)
    end
    return args
end

return function (source)
    if source.type == 'function' then
        return asFunction(source)
    end
    if source.type == 'doc.type.function' then
        return asDocFunction(source)
    end
    return {}
end
