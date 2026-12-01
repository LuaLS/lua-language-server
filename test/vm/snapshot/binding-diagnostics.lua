local snapshot = require 'parser'
local newVM    = ls.vm.create

local function makeNames(count, prefix)
    local names = {}
    for i = 1, count do
        names[i] = prefix .. i
    end
    return table.concat(names, ', ')
end

local function expectLocalLimit(code, options, expectedName)
    local ast = snapshot.parse(code, options)
    lt.assertEquals(#ast.errors, 0, code)

    local vm = newVM()
    vm:publish('test.lua', ast)
    ---@type VM.Graph
    local graph = assert(vm:getGraph('test.lua'))
    local diagnostics = graph.bindingDiagnostics
    lt.assertEquals(#diagnostics, expectedName and 1 or 0, code)

    if expectedName then
        lt.assertEquals(diagnostics[1].code, 'LOCAL_LIMIT', code)
        lt.assertEquals(ast.data[diagnostics[1].node], expectedName, code)
    end
end

expectLocalLimit('local ' .. makeNames(200, 'l'), nil, nil)
expectLocalLimit('local ' .. makeNames(201, 'l'), nil, 'l201')

do
    local code = 'return function (' .. makeNames(199, 'p') .. [[)
    do
        local first
    end
    local second
    do
        local overflow
    end
end]]
    expectLocalLimit(code, nil, 'overflow')
end

do
    local code = 'return function (' .. makeNames(199, 'p') .. [[)
    local function inner() end
    local overflow
end]]
    expectLocalLimit(code, nil, 'overflow')
end

expectLocalLimit('local ' .. makeNames(196, 'l') .. '\nfor i = 1, 10 do end', nil, nil)
expectLocalLimit('local ' .. makeNames(197, 'l') .. '\nfor i = 1, 10 do end', nil, 'i')
expectLocalLimit('local ' .. makeNames(195, 'l') .. '\nfor x in _ do end', nil, nil)
expectLocalLimit('local ' .. makeNames(196, 'l') .. '\nfor x in _ do end', nil, 'x')
expectLocalLimit('local ' .. makeNames(196, 'l') .. '\nfor x in _ do end', {
    version = 'Lua 5.1',
}, nil)
expectLocalLimit('local ' .. makeNames(197, 'l') .. '\nfor x in _ do end', {
    version = 'Lua 5.1',
}, 'x')
