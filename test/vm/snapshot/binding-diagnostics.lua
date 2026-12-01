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

local function expectBindingDiagnostics(code, options, expected)
    local ast = snapshot.parse(code, options)
    lt.assertEquals(#ast.errors, 0, code)

    local vm = newVM()
    vm:publish('test.lua', ast)
    ---@type VM.Graph
    local graph = assert(vm:getGraph('test.lua'))
    local diagnostics = graph.bindingDiagnostics
    lt.assertEquals(#diagnostics, #expected, code)

    for i, item in ipairs(expected) do
        local diagnostic = diagnostics[i]
        lt.assertEquals(diagnostic.code, item.code, code)
        lt.assertEquals(ast.kind[diagnostic.node], item.nodeKind, code)
        lt.assertEquals(ast.data[diagnostic.node], item.nodeData, code)
        if item.relatedKind then
            lt.assertEquals(ast.kind[diagnostic.relatedNode], item.relatedKind, code)
            lt.assertEquals(ast.data[diagnostic.relatedNode], item.relatedData, code)
        else
            lt.assertEquals(diagnostic.relatedNode, nil, code)
        end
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

expectBindingDiagnostics('goto missing', nil, {
    { code = 'NO_VISIBLE_LABEL', nodeKind = 'label-name', nodeData = 'missing' },
})

expectBindingDiagnostics('goto inner\ndo\n    ::inner::\nend', nil, {
    { code = 'NO_VISIBLE_LABEL', nodeKind = 'label-name', nodeData = 'inner' },
})

expectBindingDiagnostics('::outer::\ndo\n    goto outer\nend', nil, {})

expectBindingDiagnostics('goto label\nlocal x = 1\n::label::\nreturn x', nil, {
    {
        code = 'JUMP_LOCAL_SCOPE',
        nodeKind = 'goto',
        relatedKind = 'name',
        relatedData = 'x',
    },
})

expectBindingDiagnostics('goto label\nlocal x = 1\n::label::', nil, {})

expectBindingDiagnostics('goto label\nlocal x = 1\n::label::\nx = 2', nil, {
    {
        code = 'JUMP_LOCAL_SCOPE',
        nodeKind = 'goto',
        relatedKind = 'name',
        relatedData = 'x',
    },
})

expectBindingDiagnostics('goto label\nlocal x = 1\n::label::\nreturn function () return x end', nil, {
    {
        code = 'JUMP_LOCAL_SCOPE',
        nodeKind = 'goto',
        relatedKind = 'name',
        relatedData = 'x',
    },
})

expectBindingDiagnostics('local x = 1\n::label::\ngoto label', nil, {})

expectBindingDiagnostics('::same::\n::same::', nil, {
    {
        code = 'REDEFINED_LABEL',
        nodeKind = 'label-name',
        nodeData = 'same',
        relatedKind = 'label-name',
        relatedData = 'same',
    },
})

expectBindingDiagnostics('::same::\ndo\n    ::same::\nend', nil, {
    {
        code = 'REDEFINED_LABEL',
        nodeKind = 'label-name',
        nodeData = 'same',
        relatedKind = 'label-name',
        relatedData = 'same',
    },
})

expectBindingDiagnostics('::same::\ndo\n    ::same::\nend', {
    version = 'Lua 5.3',
}, {})

expectBindingDiagnostics('local x <const> = 1\nx = 2', {
    version = 'Lua 5.5',
}, {
    {
        code = 'SET_CONST',
        nodeKind = 'read',
        nodeData = 'x',
        relatedKind = 'name',
        relatedData = 'x',
    },
})

expectBindingDiagnostics('local x <close> = 1\nx = 2', {
    version = 'Lua 5.5',
}, {
    {
        code = 'SET_CONST',
        nodeKind = 'read',
        nodeData = 'x',
        relatedKind = 'name',
        relatedData = 'x',
    },
})

expectBindingDiagnostics('local x <const> = 1\nreturn function () x = 2 end', {
    version = 'Lua 5.5',
}, {
    {
        code = 'SET_CONST',
        nodeKind = 'read',
        nodeData = 'x',
        relatedKind = 'name',
        relatedData = 'x',
    },
})

expectBindingDiagnostics('local x <const> = {}\nx.value = 2', {
    version = 'Lua 5.5',
}, {})

expectBindingDiagnostics('for i = 1, 2 do i = 3 end', {
    version = 'Lua 5.5',
}, {
    {
        code = 'SET_CONST',
        nodeKind = 'read',
        nodeData = 'i',
        relatedKind = 'name',
        relatedData = 'i',
    },
})

expectBindingDiagnostics('for key, value in pairs({}) do key = 1; value = 2 end', {
    version = 'Lua 5.5',
}, {
    {
        code = 'SET_CONST',
        nodeKind = 'read',
        nodeData = 'key',
        relatedKind = 'name',
        relatedData = 'key',
    },
})

expectBindingDiagnostics('for i = 1, 2 do i = 3 end', {
    version = 'Lua 5.4',
}, {})

expectBindingDiagnostics('global known\nknown = 1\nunknown = 2', {
    version = 'Lua 5.5',
}, {
    { code = 'GLOBAL_NOT_DECLARED', nodeKind = 'read', nodeData = 'unknown' },
})

expectBindingDiagnostics('unknown = 1', {
    version = 'Lua 5.5',
}, {})

expectBindingDiagnostics('global known\nreturn unknown', {
    version = 'Lua 5.5',
}, {
    { code = 'GLOBAL_NOT_DECLARED', nodeKind = 'read', nodeData = 'unknown' },
})

expectBindingDiagnostics('local value = 1\nglobal value\nvalue = 2', {
    version = 'Lua 5.5',
}, {})

do
    local ast = snapshot.parse('local value = 1\nvalue = 1\nglobal value\nvalue = 2', {
        version = 'Lua 5.5',
    })
    local vm = newVM()
    vm:publish('test.lua', ast)
    ---@type VM.Graph
    local graph = assert(vm:getGraph('test.lua'))
    local reads = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'read' and ast.data[node] == 'value' then
            reads[#reads+1] = node
        end
    end
    lt.assertEquals(#reads, 2)
    lt.assertEquals(graph.definitions[reads[1]] ~= nil, true)
    lt.assertEquals(graph.definitions[reads[2]], nil)
    lt.assertEquals(graph.environments[reads[2]], true)
end

expectBindingDiagnostics('local value = 1\nglobal<const> value\nvalue = 2', {
    version = 'Lua 5.5',
}, {
    { code = 'SET_CONST', nodeKind = 'read', nodeData = 'value' },
})

expectBindingDiagnostics('global<const> value\nlocal value = 1\nvalue = 2', {
    version = 'Lua 5.5',
}, {})

expectBindingDiagnostics('global<const> readonly\nreadonly = 1', {
    version = 'Lua 5.5',
}, {
    { code = 'SET_CONST', nodeKind = 'read', nodeData = 'readonly' },
})

expectBindingDiagnostics('global first, second <const>\nfirst = 1\nsecond = 2', {
    version = 'Lua 5.5',
}, {
    { code = 'SET_CONST', nodeKind = 'read', nodeData = 'second' },
})

expectBindingDiagnostics('global<const> *\nimplicit = 1', {
    version = 'Lua 5.5',
}, {
    { code = 'SET_CONST', nodeKind = 'read', nodeData = 'implicit' },
})

expectBindingDiagnostics('global *\nimplicit = 1', {
    version = 'Lua 5.5',
}, {})

expectBindingDiagnostics('do\n    global known\n    unknown = 1\nend\nunknown = 2', {
    version = 'Lua 5.5',
}, {
    { code = 'GLOBAL_NOT_DECLARED', nodeKind = 'read', nodeData = 'unknown' },
})

expectBindingDiagnostics('global<const> readonly\ndo\n    global *\n    readonly = 1\nend', {
    version = 'Lua 5.5',
}, {
    { code = 'SET_CONST', nodeKind = 'read', nodeData = 'readonly' },
})

expectBindingDiagnostics('global *\ndo\n    global known\n    known = 1\n    unknown = 2\nend\nunknown = 3', {
    version = 'Lua 5.5',
}, {})

expectBindingDiagnostics('global known\ndo\n    global child\n    known = 1\n    child = 1\nend', {
    version = 'Lua 5.5',
}, {})

expectBindingDiagnostics('global<const> readonly = 1', {
    version = 'Lua 5.5',
}, {})

expectBindingDiagnostics('global function named() end', {
    version = 'Lua 5.5',
}, {})

expectBindingDiagnostics('global known\nreturn function () known = 1; unknown = 2 end', {
    version = 'Lua 5.5',
}, {
    { code = 'GLOBAL_NOT_DECLARED', nodeKind = 'read', nodeData = 'unknown' },
})

do
    local ast = snapshot.parse('global known\nunknown = 1', {
        version = 'Lua 5.4',
    })
    lt.assertEquals(#ast.errors, 1)
    lt.assertEquals(ast.errors[1].code, 'unsupported-version-symbol')

    local vm = newVM()
    vm:publish('test.lua', ast)
    ---@type VM.Graph
    local graph = assert(vm:getGraph('test.lua'))
    lt.assertEquals(#graph.bindingDiagnostics, 0)
end

do
    local validGlobal = load('global known\nknown = 1')
    lt.assertEquals(validGlobal ~= nil, true)

    local validGlobalConstInitialization = load('global<const> readonly = 1')
    lt.assertEquals(validGlobalConstInitialization ~= nil, true)

    local invalidGlobal = load('global known\nunknown = 1')
    lt.assertEquals(invalidGlobal == nil, true)

    local implicitGlobalOverride = load('X = 1\ndo global Y\nY = 1\nX = 1\nend')
    lt.assertEquals(implicitGlobalOverride == nil, true)

    local trailingLabel = load('goto label\nlocal x = 1\n::label::')
    lt.assertEquals(trailingLabel ~= nil, true)

    local loopValueAssignment = load('for key, value in pairs({}) do value = 1 end')
    lt.assertEquals(loopValueAssignment ~= nil, true)

    local scopedLabel = load('goto label\nlocal x = 1\n::label::\nreturn x')
    lt.assertEquals(scopedLabel == nil, true)

    local scopedGlobal = load('do global known\nknown = 1 end\nunknown = 2')
    lt.assertEquals(scopedGlobal ~= nil, true)

    local globalModeOverride = load('global<const> readonly\ndo global *\nreadonly = 1 end')
    lt.assertEquals(globalModeOverride == nil, true)

    local outerWildcard = load('global *\ndo global known\nunknown = 1 end')
    lt.assertEquals(outerWildcard ~= nil, true)
end
