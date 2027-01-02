local snapshot = require 'parser'
local guide = require 'parser.guide'

local function expectRange(ast, nodeId, expectedStart, expectedFinish)
    local start, finish = guide.getRange(ast, nodeId)
    assert(start == expectedStart and finish == expectedFinish)
end

-- 快照按节点 ID 分列；first 指向第一个子节点，next 指向同级的下一个节点。
local function tree(ast, nodeId)
    local node = { kind = ast.kind[nodeId], data = ast.data[nodeId] }
    local child = ast.first[nodeId]
    while child do
        node[#node+1] = tree(ast, child)
        child = ast.next[child]
    end
    return node
end

local function expectTree(actual, expected)
    assert(actual.kind == expected.kind, actual.kind)
    assert(actual.data == expected.data, actual.kind)
    assert(#actual == #expected, actual.kind)
    for index, value in ipairs(expected) do
        expectTree(actual[index], value)
    end
end

local function TEST(code)
    return function (expected)
        local ast = snapshot.parse(code, expected.options)
        expectTree(tree(ast, ast.root), expected.tree)
        local errors = expected.errors or {}
        if #ast.errors ~= #errors then
            local first = ast.errors[1]
            error(first and '{}: {}' % { first.code, code:sub(first.start + 1, first.finish) } or code, 2)
        end
        for index, diagnostic in ipairs(errors) do
            assert(ast.errors[index].code == diagnostic.code)
            assert(ast.errors[index].start == diagnostic.start)
            assert(not diagnostic.finish or ast.errors[index].finish == diagnostic.finish)
        end
        return ast
    end
end

local declarationAndReturn = {
    kind = 'chunk',
    { kind = 'local', { kind = 'name', data = 'x' }, { kind = 'integer', data = 1 } },
    { kind = 'return', { kind = 'read', data = 'x' } },
}

do
    local ast = snapshot.parse([[
---@enum(key) Keys
local value = { x = 1 }
]])
    lt.assertEquals(#ast.errors, 0)
    local alias = ast.first[ast.root]
    lt.assertEquals(ast.kind[alias], 'cat-alias')
    local name = ast.next[ast.first[alias]]
    lt.assertEquals(ast.data[name], 'Keys')
    local body = ast.next[name]
    lt.assertEquals(ast.kind[body], 'cat-enum-keys')
    local declaration = ast.next[alias]
    lt.assertEquals(ast.data[body], ast.next[ast.first[declaration]])
end

do
    local ast = snapshot.parse('local x = {}\nx.a\nreturn x')
    local declaration = ast.first[ast.root]
    local field = ast.next[declaration]
    assert(ast.kind[field] == 'field')
    assert(ast.kind[ast.first[field]] == 'read')
    assert(ast.kind[ast.next[field]] == 'return')
    assert(#ast.errors == 1)
    assert(ast.errors[1].code == 'unsupported-statement')
    assert(ast.errors[1].start == 13 and ast.errors[1].finish == 14)
end

do
    local ast = snapshot.parse('local x = {}\nx.\nreturn x')
    local field = ast.next[ast.first[ast.root]]
    assert(ast.kind[field] == 'field')
    assert(ast.kind[ast.next[field]] == 'return')
    assert(#ast.errors == 2)
    assert(ast.errors[1].code == 'expected-field-name')
    assert(ast.errors[2].code == 'unsupported-statement')
end

do
    local shebang = '#!/usr/bin/env lua'
    local ast = snapshot.parse(shebang .. '\r\nreturn #items')
    assert(#ast.errors == 0 and #ast.comments == 1)
    assert(ast.data[ast.comments[1]] == 'shebang')
    expectRange(ast, ast.comments[1], 0, #shebang)
    expectTree(tree(ast, ast.root), { kind = 'chunk', { kind = 'return',
        { kind = 'unary', data = '#', { kind = 'read', data = 'items' } },
    } })
    assert(snapshot.parse(' #abc').errors[1].code == 'unsupported-statement')
end

TEST [[
local x = 1
return x
]] {
    tree = declarationAndReturn,
}

TEST [[
local value
value
return value
]] {
    tree = { kind = 'chunk',
        { kind = 'local', { kind = 'name', data = 'value' } },
        { kind = 'read', data = 'value' },
        { kind = 'return', { kind = 'read', data = 'value' } },
    },
    errors = { { code = 'unsupported-statement', start = 12, finish = 17 } },
}

TEST [[
local broken =
local x = 1
return x
]] {
    tree = { kind = 'chunk',
        { kind = 'local', { kind = 'name', data = 'broken' } },
        { kind = 'local', { kind = 'name', data = 'x' }, { kind = 'integer', data = 1 } },
        { kind = 'return', { kind = 'read', data = 'x' } },
    },
    errors = { { code = 'expected-expression', start = 15 } },
}

local unclosedDo = TEST [[do local x = 1]] {
    tree = {
        kind = 'chunk',
        { kind = 'do', { kind = 'local', { kind = 'name', data = 'x' }, { kind = 'integer', data = 1 } } },
    },
    errors = { { code = 'expected-end', start = 14 } },
}
assert(unclosedDo.errors[1].related.start == 0)
assert(unclosedDo.errors[1].related.finish == 2)

TEST [[
local x = object.
return x
]] {
    tree = { kind = 'chunk',
        { kind = 'local', { kind = 'name', data = 'x' },
            { kind = 'field', { kind = 'read', data = 'object' } } },
        { kind = 'return', { kind = 'read', data = 'x' } },
    },
    errors = { { code = 'expected-field-name', start = 17 } },
}

TEST [[return object.in, object:if()]] {
    tree = { kind = 'chunk', { kind = 'return',
        { kind = 'field', { kind = 'read', data = 'object' }, { kind = 'field-name', data = 'in' } },
        { kind = 'call', { kind = 'method',
            { kind = 'read', data = 'object' }, { kind = 'field-name', data = 'if' },
        } },
    } },
    errors = {
        { code = 'keyword-field-name', start = 14, finish = 16 },
        { code = 'keyword-field-name', start = 25, finish = 27 },
    },
}

TEST [[
local x
return x
]] {
    tree = {
        kind = 'chunk',
        { kind = 'local', { kind = 'name', data = 'x' } },
        { kind = 'return', { kind = 'read', data = 'x' } },
    },
}

TEST [[
local enabled = true
local disabled = false
return nil
]] {
    tree = {
        kind = 'chunk',
        { kind = 'local', { kind = 'name', data = 'enabled' }, { kind = 'boolean', data = true } },
        { kind = 'local', { kind = 'name', data = 'disabled' }, { kind = 'boolean', data = false } },
        { kind = 'return', { kind = 'nil' } },
    },
}

TEST [[
local hexadecimal = 0xff
local fractional = .31416E1
return 0xA23p-4
]] {
    tree = {
        kind = 'chunk',
        { kind = 'local', { kind = 'name', data = 'hexadecimal' }, { kind = 'integer', data = 255 } },
        { kind = 'local', { kind = 'name', data = 'fractional' }, { kind = 'float', data = 3.1416 } },
        { kind = 'return', { kind = 'float', data = 162.1875 } },
    },
}

TEST [[
local broken = 1e+
return 1
]] {
    tree = { kind = 'chunk',
        { kind = 'local', { kind = 'name', data = 'broken' } },
        { kind = 'return', { kind = 'integer', data = 1 } },
    },
    errors = { { code = 'malformed-number', start = 15 } },
}

TEST [==[
local label = 'a\x62\099\u{64}\z
    e\''
return require [=[
module]=]
]==] {
    tree = {
        kind = 'chunk',
        { kind = 'local', { kind = 'name', data = 'label' }, { kind = 'string', data = "abcde'" } },
        { kind = 'return', { kind = 'call', { kind = 'read', data = 'require' }, { kind = 'string', data = 'module' } } },
    },
}

TEST [[
local broken = "x
return 'ok'
]] {
    tree = {
        kind = 'chunk',
        { kind = 'local', { kind = 'name', data = 'broken' }, { kind = 'string', data = 'x' } },
        { kind = 'return', { kind = 'string', data = 'ok' } },
    },
    errors = { { code = 'unfinished-string', start = 17 } },
}

TEST [[
local value = (1
return value
]] {
    tree = {
        kind = 'chunk',
        { kind = 'local', { kind = 'name', data = 'value' }, { kind = 'paren', { kind = 'integer', data = 1 } } },
        { kind = 'return', { kind = 'read', data = 'value' } },
    },
    errors = { { code = 'expected-close-paren', start = 17 } },
}

TEST [[return -2^3^4 << 1]] {
    tree = {
        kind = 'chunk',
        { kind = 'return', {
            kind = 'binary', data = '<<',
            { kind = 'unary', data = '-', {
                kind = 'binary', data = '^',
                { kind = 'integer', data = 2 },
                { kind = 'binary', data = '^', { kind = 'integer', data = 3 }, { kind = 'integer', data = 4 } },
            } },
            { kind = 'integer', data = 1 },
        } },
    },
}

TEST [[return make()(1, 2 + 3)]] {
    tree = {
        kind = 'chunk',
        { kind = 'return', {
            kind = 'call',
            { kind = 'call', { kind = 'read', data = 'make' } },
            { kind = 'integer', data = 1 },
            { kind = 'binary', data = '+', { kind = 'integer', data = 2 }, { kind = 'integer', data = 3 } },
        } },
    },
}

TEST [[do return; end; return 1, nil]] {
    tree = {
        kind = 'chunk',
        { kind = 'do', { kind = 'return' } },
        { kind = 'return', { kind = 'integer', data = 1 }, { kind = 'nil' } },
    },
}

TEST [[local a, b = 1, 2]] {
    tree = {
        kind = 'chunk',
        { kind = 'local', { kind = 'name', data = 'a' }, { kind = 'name', data = 'b' },
            { kind = 'integer', data = 1 }, { kind = 'integer', data = 2 } },
    },
}

do
    local function checkLocal(code, children)
        children.kind = 'local'
        TEST(code) { tree = { kind = 'chunk', children } }
        local ast = snapshot.parse(code)
        expectRange(ast, ast.first[ast.root], 0, #code)
    end
    checkLocal('local x, y, z', {
        { kind = 'name', data = 'x' }, { kind = 'name', data = 'y' }, { kind = 'name', data = 'z' },
    })
    checkLocal('local x, y = 1, 2, 3', {
        { kind = 'name', data = 'x' }, { kind = 'name', data = 'y' },
        { kind = 'integer', data = 1 }, { kind = 'integer', data = 2 }, { kind = 'integer', data = 3 },
    })
    checkLocal('local x <const>, y < close > = 1, 2', {
        { kind = 'name', data = 'x', { kind = 'attribute', data = 'const' } },
        { kind = 'name', data = 'y', { kind = 'attribute', data = 'close' } },
        { kind = 'integer', data = 1 }, { kind = 'integer', data = 2 },
    })
end

do
    local function node(kind, data, ...)
        return { kind = kind, data = data, ... }
    end
    local function check(source, expected, errors)
        TEST('return ' .. source) {
            tree = { kind = 'chunk', { kind = 'return', expected } },
            errors = errors,
        }
    end
    local function integer(value) return node('integer', value) end
    local function read(name) return node('read', name) end
    local function item(value) return node('table-item', nil, value) end
    local function named(name, value) return node('table-name', name, value) end
    local function indexed(key, value) return node('table-index', nil, key, value) end
    local function constructor(...) return node('table', nil, ...) end
    local function unary(operator, value) return node('unary', operator, value) end
    local function binary(operator, left, right) return node('binary', operator, left, right) end
    local function call(callee, ...) return node('call', nil, callee, ...) end
    local function field(base, key) return node('field', nil, base, node('field-name', key)) end
    local one, two, three = integer(1), integer(2), integer(3)
    local a, b, x, y, z = read('a'), read('b'), read('x'), read('y'), read('z')
    local varargs, empty, func = node('varargs'), constructor(), read('func')
    local items = constructor(item(one), item(two), item(three))

    check('{}', empty)
    check('{...}', constructor(item(varargs)))
    check('{1, 2, 3}', items)
    check('{x = 1, y = 2}', constructor(named('x', one), named('y', two)))
    check('{["x"] = 1, ["y"] = 2}', constructor(indexed(node('string', 'x'), one), indexed(node('string', 'y'), two)))
    check('{[x] = 1, [y] = 2}', constructor(indexed(x, one), indexed(y, two)))
    check('{x = 1, y = 2, 3}', constructor(named('x', one), named('y', two), item(three)))
    check('{{}}', constructor(item(empty)))
    check('{ a = { b = { c = {} } } }', constructor(named('a', constructor(named('b', constructor(named('c', empty)))))))
    check('{{}, {}, {{}, {}}}', constructor(item(empty), item(empty), item(constructor(item(empty), item(empty)))))
    check('{1, 2, 3,}', items)
    check([=[{[[]]}]=], constructor(item(node('string', ''))))
    check('{[xxx]}', constructor(indexed(read('xxx'))), {
        { code = 'expected-equals', start = 13 }, { code = 'expected-expression', start = 13 },
    })

    check('a.b.c', field(field(a, 'b'), 'c'))
    check('func()', call(func))
    check('a.b.c()', call(field(field(a, 'b'), 'c')))
    check('1 or 2', binary('or', one, two))
    check([[
x == y
---@cast x integer
-- another comment
---@cast y integer
and z
]], node('binary', 'and', binary('==', x, y), z,
        node('cat-cast', nil, x, node('cat-cast-item', nil, node('cat-name', 'integer'))),
        node('cat-cast', nil, y, node('cat-cast-item', nil, node('cat-name', 'integer')))))
    check('1 < 2', binary('<', one, two))
    check('- 1', unary('-', one))
    check('- x', unary('-', x))
    check('not not true', unary('not', unary('not', node('boolean', true))))
    check('1 ^ 2', binary('^', one, two))
    check('1 ^ -2', binary('^', one, unary('-', two)))
    check('-1 ^ 2', unary('-', binary('^', one, two)))
    check('1 + 2 + 3', binary('+', binary('+', one, two), three))
    check('1 + 2 * 3', binary('+', one, binary('*', two, three)))
    check('- 1 + 2 * 3', binary('+', unary('-', one), binary('*', two, three)))
    check('-1 + 2 * 3', binary('+', unary('-', one), binary('*', two, three)))
    check("x and y == 'unary' and z", binary('and', binary('and', x, binary('==', y, node('string', 'unary'))), z))
    check("x and y or '' .. z", binary('or', binary('and', x, y), binary('..', node('string', ''), z)))
    check('1 ^ 2 ^ 3', binary('^', one, binary('^', two, three)))
    check('1 .. 2 .. 3', binary('..', one, binary('..', two, three)))
    check('1 + - - 1', binary('+', one, unary('-', unary('-', one))))
    check('(1)', node('paren', nil, one))
    check('(1 + 2)', node('paren', nil, binary('+', one, two)))
    check('func(1)', call(func, one))
    check('func(1, 2)', call(func, one, two))
    check('func(...)', call(func, varargs))
    check('func(1, ...)', call(func, one, varargs))
    check('func ""', call(func, node('string', '')))
    check('func {}', call(func, empty))
    check('table[1]', node('field', nil, read('table'), one))
    check('table[[1]]', call(read('table'), node('string', '1')))
    check('get_point().x', field(call(read('get_point')), 'x'))
    check('obj:remove()', call(node('method', nil, read('obj'), node('field-name', 'remove'))))
    check('(...)[1]', node('field', nil, node('paren', nil, varargs), one))
    check('function () end', node('function', nil, node('params'), node('block')))
    check('function (...) end', node('function', nil, node('params', nil, node('vararg-param')), node('block')))
    check('function (a, ...) end', node('function', nil,
        node('params', nil, node('param', 'a'), node('vararg-param')), node('block')))
    check('a ^ - b', binary('^', a, unary('-', b)))
    check([=[a --[[@as integer]]]=], node('annotated-expression', nil, a,
        node('cat-as', nil, node('cat-name', 'integer'))))
    check([=[t[1] --[[@as string]]]=], node('annotated-expression', nil, node('field', nil, read('t'), one),
        node('cat-as', nil, node('cat-name', 'string'))))
    check([=[a --[[@as]] + b]=], binary('+', a, b))
    check([=[a --[[note]]]=], a)
    local ast = snapshot.parse([=[return a --[[note]]]=])
    lt.assertEquals(#ast.comments, 1)
end

TEST [[emit(1); return 2]] {
    tree = {
        kind = 'chunk',
        { kind = 'call', { kind = 'read', data = 'emit' }, { kind = 'integer', data = 1 } },
        { kind = 'return', { kind = 'integer', data = 2 } },
    },
}

TEST [=[return wrap { 1, name = 2; [key] = 3, [[text]], }]=] {
    tree = {
        kind = 'chunk',
        { kind = 'return', { kind = 'call', { kind = 'read', data = 'wrap' }, {
            kind = 'table',
            { kind = 'table-item', { kind = 'integer', data = 1 } },
            { kind = 'table-name', data = 'name', { kind = 'integer', data = 2 } },
            { kind = 'table-index', { kind = 'read', data = 'key' }, { kind = 'integer', data = 3 } },
            { kind = 'table-item', { kind = 'string', data = 'text' } },
        } } },
    },
}

TEST [[return object.items[slot]:get().value]] {
    tree = {
        kind = 'chunk',
        { kind = 'return', { kind = 'field', { kind = 'call', {
            kind = 'method',
            { kind = 'field',
                { kind = 'field', { kind = 'read', data = 'object' }, { kind = 'field-name', data = 'items' } },
                { kind = 'read', data = 'slot' },
            },
            { kind = 'field-name', data = 'get' },
        } }, { kind = 'field-name', data = 'value' } } },
    },
}

TEST [[left, object[key] = right, left]] {
    tree = {
        kind = 'chunk',
        { kind = 'assign', data = 2,
            { kind = 'read', data = 'left' },
            { kind = 'field', { kind = 'read', data = 'object' }, { kind = 'read', data = 'key' } },
            { kind = 'read', data = 'right' }, { kind = 'read', data = 'left' },
        },
    },
}

do
    local function node(kind, data, ...)
        return { kind = kind, data = data, ... }
    end
    local function check(source, ...)
        TEST(source) { tree = node('chunk', nil, ...) }
    end
    local function read(name) return node('read', name) end
    local function integer(value) return node('integer', value) end
    local function name(value) return node('name', value) end
    local function block(...) return node('block', nil, ...) end
    local function call(target, ...) return node('call', nil, target, ...) end
    local function field(base, key) return node('field', nil, base, node('field-name', key)) end
    local function assign(target, value) return node('assign', 1, target, value) end
    local function func(params, ...) return node('function', nil, params, block(...)) end
    local function catName(value) return node('cat-name', value) end

    check('x = 1', assign(read('x'), integer(1)))
    check('x.x, y.y = 1, 2, 3', node('assign', 2, field(read('x'), 'x'), field(read('y'), 'y'),
        integer(1), integer(2), integer(3)))
    check('x.y()', call(field(read('x'), 'y')))
    check('x.y().z = 1', assign(field(call(field(read('x'), 'y')), 'z'), integer(1)))
    check('local x, y = call()', node('local', nil, name('x'), name('y'), call(read('call'))))
    for _, case in ipairs {
        { 'call()', call(read('call')) },
        { '(call())', node('paren', nil, call(read('call'))) },
        { '...', node('varargs') },
        { '..., nil', node('varargs'), node('nil') },
        { '(...)', node('paren', nil, node('varargs')) },
    } do
        check('x, y = ' .. case[1], node('assign', 2, read('x'), read('y'), case[2], case[3]))
    end
    check('x, y, z = call(), nil', node('assign', 3, read('x'), read('y'), read('z'), call(read('call')), node('nil')))
    check('do end', node('do'))
    check('if x then elseif y then else end', node('if', nil,
        node('branch', 'if', read('x'), block()), node('branch', 'elseif', read('y'), block()),
        node('branch', 'else', block())))
    check([[
if x then
else
    ---@cast y -A
end
]], node('if', nil, node('branch', 'if', read('x'), block()),
        node('branch', 'else', block(node('cat-cast', nil, read('y'), node('cat-cast-item', '-', catName('A')))))))
    TEST 'break' { tree = node('chunk', nil, node('break')),
        errors = { { code = 'break-outside-loop', start = 0, finish = 5 } } }
    check('return 1, 2, 3', node('return', nil, integer(1), integer(2), integer(3)))
    check('for k, v in next, t, nil do end', node('for-in', nil,
        name('k'), name('v'), read('next'), read('t'), node('nil'), block()))
    check('for i = 1, 10 do print(i) end', node('for-numeric', nil,
        name('i'), integer(1), integer(10), block(call(read('print'), read('i')))))

    local params = node('params', nil, node('param', 'x'), node('param', 'y'))
    check('function f(x, y) end', node('function-declaration', nil, read('f'), func(params)))
    check('function f.n(x, y) end', node('function-declaration', nil, field(read('f'), 'n'), func(params)))
    check('local f = function(x, y) end', node('local', nil, name('f'), func(params)))
    check('local function f(x, y) end', node('local-function', nil, name('f'), func(params)))

    check('do x = 1; y = 2 end', node('do', nil, assign(read('x'), integer(1)), assign(read('y'), integer(2))))
    check('do local x = x; x = 1; print(x) end', node('do', nil,
        node('local', nil, name('x'), read('x')), assign(read('x'), integer(1)), call(read('print'), read('x'))))
    check('do local x; do local x = x; print(x) end end', node('do', nil,
        node('local', nil, name('x')), node('do', nil, node('local', nil, name('x'), read('x')),
            call(read('print'), read('x')))))
    local function branchBody()
        return block(node('local', nil, name('x'), read('x')), call(read('print'), read('x')))
    end
    check([[
do
    local x
    if x then
        local x = x
        print(x)
    elseif x then
        local x = x
        print(x)
    else
        local x = x
        print(x)
    end
end
]], node('do', nil, node('local', nil, name('x')), node('if', nil,
        node('branch', 'if', read('x'), branchBody()), node('branch', 'elseif', read('x'), branchBody()),
        node('branch', 'else', branchBody()))))
    check('while true do local x; print(x) end', node('while', nil, node('boolean', true),
        block(node('local', nil, name('x')), call(read('print'), read('x')))))
    check('do local x; repeat local x until x end', node('do', nil,
        node('local', nil, name('x')), node('repeat', nil, block(node('local', nil, name('x'))), read('x'))))
    check('return function (x, y) print(x, y) end', node('return', nil,
        func(params, call(read('print'), read('x'), read('y')))))
    check('local function f() print(f) end', node('local-function', nil, name('f'),
        func(node('params'), call(read('print'), read('f')))))
    check('local function a() return end', node('local-function', nil, name('a'),
        func(node('params'), node('return'))))
    check('local function f() return f end', node('local-function', nil, name('f'),
        func(node('params'), node('return', nil, read('f')))))

    for _, source in ipairs { '', ';;;' } do
        check(source)
        local ast = snapshot.parse(source)
        expectRange(ast, ast.root, 0, #source)
    end
    check(';;;x = 1', assign(read('x'), integer(1)))
    local division = 'local x = 1 // 2'
    check(division, node('local', nil, name('x'), node('binary', '//', integer(1), integer(2))))
    TEST(division) {
        options = { nonestandardSymbols = { '//' } },
        tree = node('chunk', nil, node('local', nil, name('x'), integer(1))),
    }
    TEST [[
local x = {
    1, // BAD
    2, // GOOD
    3, // GOOD
}
]] {
        options = { nonestandardSymbols = { '//' } },
        tree = node('chunk', nil, node('local', nil, name('x'), node('table', nil,
            node('table-item', nil, integer(1)), node('table-item', nil, integer(2)), node('table-item', nil, integer(3))))),
    }
    check('local x; return { x = 1 }', node('local', nil, name('x')),
        node('return', nil, node('table', nil, node('table-name', 'x', integer(1)))))
    check('local x; a = { x }', node('local', nil, name('x')),
        assign(read('a'), node('table', nil, node('table-item', nil, read('x')))))
    check('x = 1; local _ENV; x = 1', assign(read('x'), integer(1)), node('local', nil, name('_ENV')),
        assign(read('x'), integer(1)))
end

TEST [[if ready then return 1 elseif pending then return 2 else return 3 end]] {
    tree = {
        kind = 'chunk',
        { kind = 'if',
            { kind = 'branch', data = 'if', { kind = 'read', data = 'ready' },
                { kind = 'block', { kind = 'return', { kind = 'integer', data = 1 } } } },
            { kind = 'branch', data = 'elseif', { kind = 'read', data = 'pending' },
                { kind = 'block', { kind = 'return', { kind = 'integer', data = 2 } } } },
            { kind = 'branch', data = 'else', { kind = 'block',
                { kind = 'return', { kind = 'integer', data = 3 } } } },
        },
    },
}

TEST [[if ready then do else end]] {
    tree = {
        kind = 'chunk',
        { kind = 'if',
            { kind = 'branch', data = 'if', { kind = 'read', data = 'ready' }, { kind = 'block', { kind = 'do' } } },
            { kind = 'branch', data = 'else', { kind = 'block' } },
        },
    },
    errors = { { code = 'expected-end', start = 17 } },
}

TEST [[while ready do repeat local done = step() until done end]] {
    tree = {
        kind = 'chunk',
        { kind = 'while', { kind = 'read', data = 'ready' }, { kind = 'block', {
            kind = 'repeat',
            { kind = 'block', { kind = 'local', { kind = 'name', data = 'done' },
                { kind = 'call', { kind = 'read', data = 'step' } } } },
            { kind = 'read', data = 'done' },
        } } },
    },
}

TEST [[if ready then repeat step() else end]] {
    tree = {
        kind = 'chunk',
        { kind = 'if',
            { kind = 'branch', data = 'if', { kind = 'read', data = 'ready' }, { kind = 'block', {
                kind = 'repeat', { kind = 'block', { kind = 'call', { kind = 'read', data = 'step' } } },
            } } },
            { kind = 'branch', data = 'else', { kind = 'block' } },
        },
    },
    errors = { { code = 'expected-until', start = 28 } },
}

TEST [[for i = 1, limit, 2 do for key, value in items() do save(key, value) end end]] {
    tree = {
        kind = 'chunk',
        { kind = 'for-numeric',
            { kind = 'name', data = 'i' }, { kind = 'integer', data = 1 },
            { kind = 'read', data = 'limit' }, { kind = 'integer', data = 2 },
            { kind = 'block', { kind = 'for-in',
                { kind = 'name', data = 'key' }, { kind = 'name', data = 'value' },
                { kind = 'call', { kind = 'read', data = 'items' } },
                { kind = 'block', { kind = 'call', { kind = 'read', data = 'save' },
                    { kind = 'read', data = 'key' }, { kind = 'read', data = 'value' } } },
            } },
        },
    },
}

TEST [[::again:: while running do if stop then break else goto again end end]] {
    tree = {
        kind = 'chunk',
        { kind = 'label', { kind = 'label-name', data = 'again' } },
        { kind = 'while', { kind = 'read', data = 'running' }, { kind = 'block', { kind = 'if',
            { kind = 'branch', data = 'if', { kind = 'read', data = 'stop' }, { kind = 'block', { kind = 'break' } } },
            { kind = 'branch', data = 'else', { kind = 'block', { kind = 'goto', { kind = 'label-name', data = 'again' } } } },
        } } },
    },
}

TEST [[
local function f(first, ...) return first, ... end
function module.item:get(...args) return function() return args end end
]] {
    options = { version = 'Lua 5.5' },
    tree = {
        kind = 'chunk',
        { kind = 'local-function', { kind = 'name', data = 'f' }, { kind = 'function',
            { kind = 'params', { kind = 'param', data = 'first' }, { kind = 'vararg-param' } },
            { kind = 'block', { kind = 'return', { kind = 'read', data = 'first' }, { kind = 'varargs' } } },
        } },
        { kind = 'function-declaration', { kind = 'method',
            { kind = 'field', { kind = 'read', data = 'module' }, { kind = 'field-name', data = 'item' } },
            { kind = 'field-name', data = 'get' },
        }, { kind = 'function', { kind = 'params', { kind = 'vararg-param', { kind = 'name', data = 'args' } } },
            { kind = 'block', { kind = 'return', { kind = 'function', { kind = 'params' },
                { kind = 'block', { kind = 'return', { kind = 'read', data = 'args' } } },
            } } },
        } },
    },
}

TEST [[
local <const> left, right = 1, 2
local resource <close> = open()
]] {
    options = { version = 'Lua 5.5' },
    tree = {
        kind = 'chunk',
        { kind = 'local', { kind = 'prefix-attribute', data = 'const' },
            { kind = 'name', data = 'left' }, { kind = 'name', data = 'right' },
            { kind = 'integer', data = 1 }, { kind = 'integer', data = 2 } },
        { kind = 'local', { kind = 'name', data = 'resource', { kind = 'attribute', data = 'close' } },
            { kind = 'call', { kind = 'read', data = 'open' } } },
    },
}

do
    local code = 'local <const> value\nlocal <close> resource'
    local ast = TEST(code) {
        options = { version = 'Lua 5.5' },
        tree = {
            kind = 'chunk',
            { kind = 'local', { kind = 'prefix-attribute', data = 'const' }, { kind = 'name', data = 'value' } },
            { kind = 'local', { kind = 'prefix-attribute', data = 'close' }, { kind = 'name', data = 'resource' } },
        },
    }
    local declaration = ast.first[ast.root]
    expectRange(ast, declaration, 0, #'local <const> value')
    expectRange(ast, ast.first[declaration], #'local ', #'local <const>')
end

TEST [[
global<const> first, second <const>
local global = 2
function named(global) return global end
]] {
    options = { version = 'Lua 5.5' },
    tree = {
        kind = 'chunk',
        { kind = 'global', { kind = 'prefix-attribute', data = 'const' },
            { kind = 'name', data = 'first' }, { kind = 'name', data = 'second', { kind = 'attribute', data = 'const' } } },
        { kind = 'local', { kind = 'name', data = 'global' }, { kind = 'integer', data = 2 } },
        { kind = 'function-declaration', { kind = 'read', data = 'named' },
            { kind = 'function', { kind = 'params', { kind = 'param', data = 'global' } },
                { kind = 'block', { kind = 'return', { kind = 'read', data = 'global' } } } } },
    },
}

TEST [[
global <const> *
global item = 1
global function f() end
global()
global = item
]] {
    options = { version = 'Lua 5.5' },
    tree = {
        kind = 'chunk',
        { kind = 'global', { kind = 'prefix-attribute', data = 'const' }, { kind = 'global-wildcard' } },
        { kind = 'global', { kind = 'name', data = 'item' }, { kind = 'integer', data = 1 } },
        { kind = 'global-function', { kind = 'read', data = 'f' },
            { kind = 'function', { kind = 'params' }, { kind = 'block' } } },
        { kind = 'call', { kind = 'read', data = 'global' } },
        { kind = 'assign', data = 1, { kind = 'read', data = 'global' }, { kind = 'read', data = 'item' } },
    },
}

do
    local ast = snapshot.parse('return (name)')
    local paren = ast.first[ast.first[ast.root]]
    expectRange(ast, paren, 7, 13)
    expectRange(ast, ast.first[paren], 8, 12)
end

TEST [[---@type table<string, Item[]>? | nil]] {
    tree = { kind = 'chunk', { kind = 'cat-type', { kind = 'cat-union', {
        kind = 'cat-optional', { kind = 'cat-generic', { kind = 'cat-name', data = 'table' },
            { kind = 'cat-name', data = 'string' }, { kind = 'cat-array', { kind = 'cat-name', data = 'Item' } } },
    }, { kind = 'cat-name', data = 'nil' } } } },
}

TEST [=[
---@class Package.Model<T>: Base<T>
---@overload fun(value: { name?: 'ok' }): ([string, integer])
]=] {
    tree = { kind = 'chunk',
        { kind = 'class', data = 'Package.Model',
            { kind = 'cat-generics', { kind = 'cat-type-parameter', { kind = 'cat-entry-name', data = 'T' } } },
            { kind = 'cat-generic', { kind = 'cat-name', data = 'Base' }, { kind = 'cat-name', data = 'T' } },
        },
        { kind = 'cat-overload', { kind = 'cat-function',
            { kind = 'cat-params', { kind = 'cat-param', { kind = 'cat-entry-name', data = 'value' },
                { kind = 'cat-table', { kind = 'cat-table-field', data = 'optional',
                    { kind = 'cat-entry-name', data = 'name' }, { kind = 'cat-string', data = 'ok' } } },
            } },
            { kind = 'cat-returns', { kind = 'cat-return', { kind = 'cat-tuple',
                { kind = 'cat-name', data = 'string' }, { kind = 'cat-name', data = 'integer' } } } },
        } },
    },
}

TEST [=[return use(value--[[@as Item?]], value)]=] {
    tree = { kind = 'chunk', { kind = 'return', { kind = 'call', { kind = 'read', data = 'use' },
        { kind = 'annotated-expression', { kind = 'read', data = 'value' }, { kind = 'cat-as',
            { kind = 'cat-optional', { kind = 'cat-name', data = 'Item' } } } },
        { kind = 'read', data = 'value' },
    } } },
}

TEST [=[
--[[@@@ preserved ]]
return -- line
    1 --[[ between ]] + 2
]=] {
    tree = { kind = 'chunk', { kind = 'cat-block' }, { kind = 'return', { kind = 'binary', data = '+',
        { kind = 'integer', data = 1 }, { kind = 'integer', data = 2 },
    } } },
}

TEST [=[
--[[@@@ alias Union<A, B>
return args[1] | args[2]
]]
]=] {
    tree = { kind = 'chunk', { kind = 'cat-alias', data = '\nreturn args[1] | args[2]\n',
        { kind = 'cat-entry-name', data = 'Union' },
        { kind = 'cat-generics',
            { kind = 'cat-type-parameter', { kind = 'cat-entry-name', data = 'A' } },
            { kind = 'cat-type-parameter', { kind = 'cat-entry-name', data = 'B' } },
        },
    } },
}

TEST [=[--[[@@@ alias(local, transparent) VisibleResult
return lua.value(false)
]]]=] {
    tree = { kind = 'chunk', { kind = 'cat-alias', data = '\nreturn lua.value(false)\n',
        { kind = 'cat-attributes',
            { kind = 'cat-attribute', data = 'local' },
            { kind = 'cat-attribute', data = 'transparent' },
        },
        { kind = 'cat-entry-name', data = 'VisibleResult' },
    } },
}

TEST [=[--[[@@@ alias(unknown, transparent) Ignored
return lua.value(false)
]]]=] {
    tree = { kind = 'chunk', { kind = 'cat-block' } },
}

TEST [=[--[[@@@ alias(local) Hidden
return args[1]
]]]=] {
    tree = { kind = 'chunk', { kind = 'cat-alias', data = '\nreturn args[1]\n',
        { kind = 'cat-attributes', { kind = 'cat-attribute', data = 'local' } },
        { kind = 'cat-entry-name', data = 'Hidden' },
    } },
}

do
    local code = [==[
--[=[@@@ alias Both
@value
local text = [[
@definition
]]
--[[
@definition
]]
return lua.value(text)
@definition
return {}
]=]
--[[@@@ alias Static string
@definition
return {}
@hover
return { label = 'Title', description = 'Body' }
@completion
return { { label = 'item' } }
]]
]==]
    local ast = snapshot.parse(code)
    lt.assertEquals(#ast.errors, 0)
    local both = assert(ast.first[ast.root])
    local static = assert(ast.next[both])
    lt.assertEquals(ast.kind[both], 'cat-alias')
    lt.assertEquals(ast.data[both], 'local text = [[\n@definition\n]]\n--[[\n@definition\n]]\nreturn lua.value(text)\n')
    lt.assertEquals(ast.customSections[both]?.definition, 'return {}\n')
    lt.assertEquals(ast.kind[static], 'cat-alias')
    lt.assertEquals(ast.data[static], nil)
    lt.assertEquals(ast.data[assert(ast.next[assert(ast.first[static])])], 'string')
    lt.assertEquals(ast.customSections[static], {
        definition = 'return {}\n',
        hover = "return { label = 'Title', description = 'Body' }\n",
        completion = "return { { label = 'item' } }\n",
    })
end

for _, block in ipairs {
    'alias Static string\nreturn lua.value(1)',
    'alias Static string\n@value\nreturn lua.value(1)',
    'alias Mixed\nreturn lua.value(1)\n@definition\nreturn {}',
    'alias Duplicate\n@value\nreturn lua.value(1)\n@value\nreturn lua.value(2)',
} do
    local ast = snapshot.parse('--[[@@@ ' .. block .. '\n]]')
    lt.assertEquals(ast.errors[1].code, 'invalid-custom-alias-section')
    lt.assertEquals(ast.kind[ast.first[ast.root]], 'cat-block')
end

require('test.parser.cats')(TEST, expectRange)

do
    local base = { kind = 'read', data = 'a' }
    local field = { kind = 'safe-field', base, { kind = 'field-name', data = 'b' } }
    local function check(expression, expected, ...)
        local prefix = 'local x = '
        local code = prefix .. expression
        local ast = TEST(code) {
            options = { nonestandardSymbols = { ... } },
            tree = { kind = 'chunk', { kind = 'local', { kind = 'name', data = 'x' }, expected } },
        }
        local name = ast.first[ast.first[ast.root]]
        expectRange(ast, ast.next[name], #prefix, #code)
    end

    check('a?.b', field, '?.')
    check('a?.b?.c', { kind = 'safe-field', field, { kind = 'field-name', data = 'c' } }, '?.')
    check('a?[1]', { kind = 'safe-field', base, { kind = 'integer', data = 1 } }, '?[')
    check('a?()', { kind = 'safe-call', base }, '?(')
    check('a?:b()', { kind = 'call', { kind = 'safe-method', base, { kind = 'field-name', data = 'b' } } }, '?:')
end

TEST [[return object?.items?[key]?:fetch()?()]] {
    options = { nonestandardSymbols = { '?.', '?[', '?:', '?(' } },
    tree = { kind = 'chunk', { kind = 'return', { kind = 'safe-call', { kind = 'call', { kind = 'safe-method',
        { kind = 'safe-field', { kind = 'safe-field', { kind = 'read', data = 'object' },
            { kind = 'field-name', data = 'items' } }, { kind = 'read', data = 'key' } },
        { kind = 'field-name', data = 'fetch' },
    } } } } },
}

TEST [[return object?.field]] {
    tree = { kind = 'chunk', { kind = 'return', { kind = 'safe-field', { kind = 'read', data = 'object' },
        { kind = 'field-name', data = 'field' },
    } } },
    errors = { { code = 'nonstandard-symbol', start = 13, finish = 15 } },
}

TEST [[
local x = a?
return x
]] {
    options = { nonstandardSymbols = { '?.', '?:', '?[', '?(' } },
    tree = { kind = 'chunk',
        { kind = 'local', { kind = 'name', data = 'x' }, { kind = 'read', data = 'a' } },
        { kind = 'return', { kind = 'read', data = 'x' } },
    },
    errors = { { code = 'unsupported-statement', start = 11, finish = 12 } },
}

TEST [[
while on do continue end
return !flag || /* skip */ `off`
]] {
    options = { nonestandardSymbols = { 'continue', '!', '||', '/**/', '`' } },
    tree = { kind = 'chunk',
        { kind = 'while', { kind = 'read', data = 'on' }, { kind = 'block', { kind = 'continue' } } },
        { kind = 'return', { kind = 'binary', data = '||',
            { kind = 'unary', data = '!', { kind = 'read', data = 'flag' } }, { kind = 'string', data = 'off' },
        } },
    },
}

TEST [[value >>= 2]] {
    options = { nonestandardSymbols = { '>>=' } },
    tree = { kind = 'chunk', { kind = 'compound-assign', data = 1,
        { kind = 'assignment-operator', data = '>>=' }, { kind = 'read', data = 'value' }, { kind = 'integer', data = 2 },
    } },
}

TEST [[local goto = 1; goto = goto + 1; return goto]] {
    options = { version = 'Lua 5.1' },
    tree = { kind = 'chunk',
        { kind = 'local', { kind = 'name', data = 'goto' }, { kind = 'integer', data = 1 } },
        { kind = 'assign', data = 1, { kind = 'read', data = 'goto' },
            { kind = 'binary', data = '+', { kind = 'read', data = 'goto' }, { kind = 'integer', data = 1 } } },
        { kind = 'return', { kind = 'read', data = 'goto' } },
    },
}

TEST [[local name <bogus> = 1]] {
    tree = { kind = 'chunk', { kind = 'local',
        { kind = 'name', data = 'name', { kind = 'attribute', data = 'bogus' } }, { kind = 'integer', data = 1 },
    } },
    errors = { { code = 'unknown-attribute', start = 12, finish = 17 } },
}

do
    local code = 'while true do local function f() break; return ... end; break end; return ...'
    local ast = snapshot.parse(code)
    assert(#ast.errors == 2)
    assert(ast.errors[1].code == 'break-outside-loop' and ast.errors[1].start == assert(code:find('break', 1, true)) - 1)
    assert(ast.errors[2].code == 'varargs-outside-function' and ast.errors[2].start == assert(code:find('...', 1, true)) - 1)
    local nested = snapshot.parse('function f(...) return function () return ... end end')
    assert(#nested.errors == 1 and nested.errors[1].code == 'varargs-outside-function')
end

TEST [[global <close> answer = 1]] {
    options = { version = 'Lua 5.5' },
    tree = { kind = 'chunk', { kind = 'global',
        { kind = 'prefix-attribute', data = 'close' }, { kind = 'name', data = 'answer' }, { kind = 'integer', data = 1 },
    } },
    errors = { { code = 'unknown-attribute', start = 8, finish = 13 } },
}

TEST [[local goto = 1; goto(); goto again; ::again:: return goto]] {
    options = { version = 'Lua 5.1', jit = true },
    tree = { kind = 'chunk',
        { kind = 'local', { kind = 'name', data = 'goto' }, { kind = 'integer', data = 1 } },
        { kind = 'call', { kind = 'read', data = 'goto' } },
        { kind = 'goto', { kind = 'label-name', data = 'again' } },
        { kind = 'label', { kind = 'label-name', data = 'again' } },
        { kind = 'return', { kind = 'read', data = 'goto' } },
    },
}

TEST [[return '\x41', '\u{42}']] {
    options = { version = 'Lua 5.1' },
    tree = { kind = 'chunk', { kind = 'return', { kind = 'string', data = 'A' }, { kind = 'string', data = 'B' } } },
    errors = {
        { code = 'unsupported-version-symbol', start = 8 },
        { code = 'unsupported-version-symbol', start = 16 },
    },
}

TEST [=[
return [[
[[
]]
]=] {
    options = { version = 'Lua 5.1' },
    tree = { kind = 'chunk', { kind = 'return', { kind = 'string', data = '[[\n' } } },
    errors = { { code = 'nested-long-string', start = 10, finish = 12 } },
}

TEST [==[
return [=[
[=[
]=]
]==] {
    options = { version = 'Lua 5.1' },
    tree = { kind = 'chunk', { kind = 'return', { kind = 'string', data = '[=[\n' } } },
}

do
    local code = 'return 0b11011, 42LL, 18446744073709551615ULL, 12.5i'
    local ast = snapshot.parse(code, { jit = true })
    local binary = ast.first[ast.first[ast.root]]
    local signed = ast.next[binary]
    local unsigned = ast.next[signed]
    local imaginary = ast.next[unsigned]
    assert(#ast.errors == 0 and ast.kind[binary] == 'integer' and ast.data[binary] == 27)
    assert(ast.data[signed] == 42 and ast.numberSuffixes[signed] == 'LL')
    assert(ast.data[unsigned] == -1 and ast.numberSuffixes[unsigned] == 'ULL')
    assert(ast.kind[imaginary] == 'imaginary' and ast.data[imaginary] == 12.5 and ast.numberSuffixes[imaginary] == 'i')
    assert(#snapshot.parse(code).errors == 4)
    assert(snapshot.parse('return 1.23LL', { jit = true }).errors[1].code == 'malformed-number')
end

do
    local code = 'f\n().item = 1'
    local expected = { kind = 'chunk', { kind = 'assign', data = 1,
        { kind = 'field', { kind = 'call', { kind = 'read', data = 'f' } }, { kind = 'field-name', data = 'item' } },
        { kind = 'integer', data = 1 },
    } }
    TEST(code) { tree = expected }
    TEST(code) { tree = expected, options = { version = 'Lua 5.1' },
        errors = { { code = 'ambiguous-call', start = 2, finish = 4 } },
    }
end

TEST [[
---@alias Choice 'first' # first | fallback in prose
---| 'second'
return 1
]] {
    tree = { kind = 'chunk', { kind = 'cat-alias', { kind = 'cat-entry-name', data = 'Choice' },
        { kind = 'cat-union', { kind = 'cat-described', data = 'first | fallback in prose',
            { kind = 'cat-string', data = 'first' } }, { kind = 'cat-string', data = 'second' } },
    }, { kind = 'return', { kind = 'integer', data = 1 } } },
}

TEST [[
---@diagnostic disable-next-line: undefined-global, unused-local
---@see module.sub-*
]] {
    tree = { kind = 'chunk', { kind = 'cat-diagnostic',
        { kind = 'cat-diagnostic-mode', data = 'disable-next-line' },
        { kind = 'cat-diagnostic-name', data = 'undefined-global' },
        { kind = 'cat-diagnostic-name', data = 'unused-local' },
    }, { kind = 'cat-see', { kind = 'cat-see-name', data = 'module.sub-*' } } },
}

TEST [[
---@class(exact) Child: Parent
]] {
    tree = { kind = 'chunk', { kind = 'class', data = 'Child',
        { kind = 'cat-attributes', { kind = 'cat-attribute', data = 'exact' } },
        { kind = 'cat-name', data = 'Parent' },
    } },
}

TEST [[
---@type string, number pair
---@generic K # key
---@vararg K extra
]] {
    tree = { kind = 'chunk', { kind = 'cat-type',
        { kind = 'cat-name', data = 'string' }, { kind = 'cat-name', data = 'number' }, { kind = 'cat-tail', data = 'pair' },
    }, { kind = 'cat-generic',
        { kind = 'cat-type-parameter', { kind = 'cat-entry-name', data = 'K' } }, { kind = 'cat-tail', data = 'key' },
    }, { kind = 'cat-vararg', { kind = 'cat-name', data = 'K' }, { kind = 'cat-tail', data = 'extra' } },
    },
}

TEST [[
---@class Child: Parent description
---@alias Key string description
---@cast value Key description
]] {
    tree = { kind = 'chunk', { kind = 'class', data = 'Child',
        { kind = 'cat-name', data = 'Parent' }, { kind = 'cat-tail', data = 'description' },
    }, { kind = 'cat-alias', { kind = 'cat-entry-name', data = 'Key' },
        { kind = 'cat-name', data = 'string' }, { kind = 'cat-tail', data = 'description' },
    }, { kind = 'cat-cast', { kind = 'read', data = 'value' },
        { kind = 'cat-cast-item', { kind = 'cat-name', data = 'Key' } }, { kind = 'cat-tail', data = 'description' },
    } },
}

TEST [[
---@type table [playerId] = data
---@type T [K]
---@type T[K]
]] {
    tree = { kind = 'chunk', { kind = 'cat-type', { kind = 'cat-name', data = 'table' },
        { kind = 'cat-tail', data = '[playerId] = data' },
    }, { kind = 'cat-type', { kind = 'cat-index', { kind = 'cat-name', data = 'T' }, { kind = 'cat-name', data = 'K' } },
    }, { kind = 'cat-type', { kind = 'cat-index', { kind = 'cat-name', data = 'T' }, { kind = 'cat-name', data = 'K' } },
    } },
}

TEST [[
---@param item string item description
---@see module.sub @ related module
]] {
    tree = { kind = 'chunk', { kind = 'cat-param',
        { kind = 'cat-param-entry', { kind = 'cat-entry-name', data = 'item' }, { kind = 'cat-name', data = 'string' } },
        { kind = 'cat-tail', data = 'item description' },
    }, { kind = 'cat-see', { kind = 'cat-see-name', data = 'module.sub' },
        { kind = 'cat-tail', data = 'related module' },
    } },
}

TEST [[
---@return string first, integer second # return description
]] {
    tree = { kind = 'chunk', { kind = 'cat-return',
        { kind = 'cat-return-entry', { kind = 'cat-entry-name', data = 'first' }, { kind = 'cat-name', data = 'string' } },
        { kind = 'cat-return-entry', { kind = 'cat-entry-name', data = 'second' }, { kind = 'cat-name', data = 'integer' } },
        { kind = 'cat-tail', data = 'return description' },
    } },
}

do
    local ast = snapshot.parse [[
local task = create()
    ---@async
    :execute(function () end)
]]
    assert(#ast.errors == 0)
    local name = ast.first[ast.first[ast.root]]
    local call = ast.next[name]
    assert(ast.kind[call] == 'call')
    local method = ast.first[call]
    assert(ast.kind[method] == 'method')
    assert(ast.data[ast.next[ast.first[method]]] == 'execute')
    local annotation = next(ast.annotationComments)
    assert(ast.kind[annotation] == 'cat-async')
end

TEST [[---@alias Mask -0x10 | 0.25]] {
    tree = { kind = 'chunk', { kind = 'cat-alias',
        { kind = 'cat-entry-name', data = 'Mask' },
        { kind = 'cat-union', { kind = 'cat-integer', data = -16 }, { kind = 'cat-float', data = 0.25 } },
    } },
}

TEST [[---@alias Status -2 | 0]] {
    tree = { kind = 'chunk', { kind = 'cat-alias',
        { kind = 'cat-entry-name', data = 'Status' },
        { kind = 'cat-union', { kind = 'cat-integer', data = -2 }, { kind = 'cat-integer', data = 0 } },
    } },
}

TEST [[
---@type float[*,*] | nil
return 1
]] {
    tree = { kind = 'chunk', { kind = 'cat-type', { kind = 'cat-union',
        { kind = 'cat-array', { kind = 'cat-name', data = 'float' } }, { kind = 'cat-name', data = 'nil' },
    } }, { kind = 'return', { kind = 'integer', data = 1 } } },
    errors = { { code = 'expected-cat-index-type', start = 15, finish = 16 } },
}

TEST [[
---@param ...T any
---@param ...string
---@return ...T
]] {
    tree = { kind = 'chunk', { kind = 'cat-param', { kind = 'cat-param-entry', data = 'variadic',
        { kind = 'cat-entry-name', data = '...' }, { kind = 'cat-param-pack', data = 'T' }, { kind = 'cat-name', data = 'any' },
    } }, { kind = 'cat-param', { kind = 'cat-param-entry', data = 'variadic',
        { kind = 'cat-entry-name', data = '...' }, { kind = 'cat-name', data = 'string' },
    } }, { kind = 'cat-return', { kind = 'cat-return-entry', data = 'spread',
        { kind = 'cat-entry-name', data = '...' }, { kind = 'cat-name', data = 'T' },
    } } },
}

TEST [[
---@generic ...R: number
---@type fun<...T: string>(...T): (...T)
]] {
    tree = { kind = 'chunk', { kind = 'cat-generic',
        { kind = 'cat-type-parameter', data = 'pack',
            { kind = 'cat-entry-name', data = 'R' }, { kind = 'cat-name', data = 'number' },
        },
    }, { kind = 'cat-type', { kind = 'cat-function',
        { kind = 'cat-generics', { kind = 'cat-type-parameter', data = 'pack',
            { kind = 'cat-entry-name', data = 'T' }, { kind = 'cat-name', data = 'string' },
        } },
        { kind = 'cat-params', { kind = 'cat-param', data = 'variadic',
            { kind = 'cat-entry-name', data = '...' }, { kind = 'cat-param-pack', data = 'T' },
        } },
        { kind = 'cat-returns', { kind = 'cat-return', data = 'spread',
            { kind = 'cat-entry-name', data = '...' }, { kind = 'cat-name', data = 'T' },
        } },
    } } },
}

TEST [[---@type $object.field | nil]] {
    tree = { kind = 'chunk', { kind = 'cat-type', { kind = 'cat-union',
        { kind = 'cat-reference', data = 'object.field', { kind = 'field',
            { kind = 'read', data = 'object' }, { kind = 'field-name', data = 'field' },
        } }, { kind = 'cat-name', data = 'nil' },
    } } },
}

TEST [[---@alias Escaped 'line\n\x41']] {
    tree = { kind = 'chunk', { kind = 'cat-alias',
        { kind = 'cat-entry-name', data = 'Escaped' }, { kind = 'cat-string', data = 'line\nA' },
    } },
}

TEST [[
---@type {
--- value?: integer,
---}
--- prose stays a comment
local item
]] {
    tree = { kind = 'chunk', { kind = 'cat-type', { kind = 'cat-table',
        { kind = 'cat-table-field', data = 'optional',
            { kind = 'cat-entry-name', data = 'value' }, { kind = 'cat-name', data = 'integer' },
        },
    } }, { kind = 'local', { kind = 'name', data = 'item' } } },
}

TEST [[---@type { x: string; y: boolean, z: number; }]] {
    tree = { kind = 'chunk', { kind = 'cat-type', { kind = 'cat-table',
        { kind = 'cat-table-field',
            { kind = 'cat-entry-name', data = 'x' }, { kind = 'cat-name', data = 'string' },
        },
        { kind = 'cat-table-field',
            { kind = 'cat-entry-name', data = 'y' }, { kind = 'cat-name', data = 'boolean' },
        },
        { kind = 'cat-table-field',
            { kind = 'cat-entry-name', data = 'z' }, { kind = 'cat-name', data = 'number' },
        },
    } } },
}

TEST [[---@alias Alias<T> Prefix.`T`]] {
    tree = { kind = 'chunk', { kind = 'cat-alias',
        { kind = 'cat-entry-name', data = 'Alias' },
        { kind = 'cat-generics', { kind = 'cat-type-parameter', { kind = 'cat-entry-name', data = 'T' } } },
        { kind = 'cat-name', data = 'Prefix.`T`', { kind = 'cat-template', data = 'T' } },
    } },
}

TEST [[
---@class n-Foo-2
---@class n.Foo.2
---@class Foo*
---@alias Handle* Foo*
---@param names n-`T`-2[]
]] {
    tree = { kind = 'chunk',
        { kind = 'class', data = 'n-Foo-2' },
        { kind = 'class', data = 'n.Foo.2' },
        { kind = 'class', data = 'Foo*' },
        { kind = 'cat-alias',
            { kind = 'cat-entry-name', data = 'Handle*' },
            { kind = 'cat-name', data = 'Foo*' },
        },
        { kind = 'cat-param', { kind = 'cat-param-entry',
            { kind = 'cat-entry-name', data = 'names' },
            { kind = 'cat-array',
                { kind = 'cat-name', data = 'n-`T`-2', { kind = 'cat-template', data = 'T' } },
            },
        } },
    },
}

TEST [[
---@type Box<
--- string,
--- fun(
--- value: number
--- )
--->
]] {
    tree = { kind = 'chunk', { kind = 'cat-type', { kind = 'cat-generic',
        { kind = 'cat-name', data = 'Box' }, { kind = 'cat-name', data = 'string' },
        { kind = 'cat-function', { kind = 'cat-params', { kind = 'cat-param',
            { kind = 'cat-entry-name', data = 'value' }, { kind = 'cat-name', data = 'number' },
        } } },
    } } },
}

TEST [[
---@type (number | string) - number
]] {
    tree = { kind = 'chunk', { kind = 'cat-type', { kind = 'cat-subtract',
        { kind = 'cat-paren', { kind = 'cat-union',
            { kind = 'cat-name', data = 'number' }, { kind = 'cat-name', data = 'string' },
        } },
        { kind = 'cat-name', data = 'number' },
    } } },
}

TEST [[
---@cast msg {id: integer}
]] {
    tree = { kind = 'chunk', { kind = 'cat-cast', { kind = 'read', data = 'msg' },
        { kind = 'cat-cast-item', { kind = 'cat-table',
            { kind = 'cat-table-field',
                { kind = 'cat-entry-name', data = 'id' }, { kind = 'cat-name', data = 'integer' },
            },
        } },
    } },
}

TEST [[
---@cast object.value[key + 1] +string, -number, +?, boolean
---@narrow item string | nil
]] {
    tree = { kind = 'chunk', { kind = 'cat-cast', { kind = 'field',
        { kind = 'field', { kind = 'read', data = 'object' }, { kind = 'field-name', data = 'value' } },
        { kind = 'binary', data = '+', { kind = 'read', data = 'key' }, { kind = 'integer', data = 1 } },
    },
        { kind = 'cat-cast-item', data = '+', { kind = 'cat-name', data = 'string' } },
        { kind = 'cat-cast-item', data = '-', { kind = 'cat-name', data = 'number' } },
        { kind = 'cat-cast-item', data = '+', { kind = 'cat-cast-optional' } },
        { kind = 'cat-cast-item', { kind = 'cat-name', data = 'boolean' } },
    }, { kind = 'cat-narrow', { kind = 'cat-entry-name', data = 'item' },
        { kind = 'cat-union', { kind = 'cat-name', data = 'string' }, { kind = 'cat-name', data = 'nil' } },
    } },
}

TEST [[
local -- declaration
item = object. -- member
field(-- no arguments
)
]] {
    tree = { kind = 'chunk', { kind = 'local', { kind = 'name', data = 'item' },
        { kind = 'call', { kind = 'field', { kind = 'read', data = 'object' },
            { kind = 'field-name', data = 'field' },
        } },
    } },
}

do
    local ast = snapshot.parse('return {\n---@type string\nitem = "value",\n---@type integer\n42\n}')
    assert(#ast.errors == 0)
    local constructor = ast.first[ast.first[ast.root]]
    local firstField = ast.first[constructor]
    local annotations = assert(ast.tableAnnotations[constructor])
    local firstAnnotation = assert(annotations[1])
    local secondAnnotation = assert(annotations[2])
    assert(ast.kind[firstField] == 'table-name' and ast.kind[ast.next[firstField]] == 'table-item')
    assert(#annotations == 2 and ast.kind[firstAnnotation] == 'cat-type' and ast.kind[secondAnnotation] == 'cat-type')
    assert(ast.annotationComments[firstAnnotation] == ast.comments[1])
    assert(ast.annotationComments[secondAnnotation] == ast.comments[2])
    assert(ast.tableFieldAnnotations[firstField][1] == firstAnnotation)
    assert(ast.tableFieldAnnotations[ast.next[firstField]][1] == secondAnnotation)
end

do
    local ast = snapshot.parse('return {\n---@class A\n---@field v string\nx = 1,\ny = 2, ---@class B\nz = 3\n}')
    local constructor = ast.first[ast.first[ast.root]]
    local firstField = ast.first[constructor]
    local secondField = ast.next[firstField]
    local thirdField = ast.next[secondField]
    local annotations = assert(ast.tableFieldAnnotations[firstField])
    assert(ast.kind[annotations[1]] == 'class')
    assert(ast.kind[annotations[2]] == 'cat-field')
    assert(ast.next[annotations[1]] == annotations[2])
    assert(not ast.tableFieldAnnotations[secondField])
    assert(not ast.tableFieldAnnotations[thirdField])
end

do
    local ast = snapshot.parse('return {\n---@async\nfunction () end\n}')
    assert(#ast.errors == 0)
    local constructor = ast.first[ast.first[ast.root]]
    local functionNode = ast.first[ast.first[constructor]]
    assert(ast.asyncFunctions[functionNode])
end

do
    local ast = snapshot.parse('---@async\nx({}, function () end)')
    assert(#ast.errors == 0)
    local functionNode
    for node, kind in ipairs(ast.kind) do
        if kind == 'function' then
            functionNode = node
        end
    end
    assert(functionNode and ast.asyncFunctions[functionNode])
end

do
    local ast = snapshot.parse('---@async\nx(function () end, function () end)')
    assert(#ast.errors == 0)
    local functions = 0
    for node, kind in ipairs(ast.kind) do
        if kind == 'function' then
            functions = functions + 1
            assert(not ast.asyncFunctions[node])
        end
    end
    assert(functions == 2)
end

do
    local ast = snapshot.parse('---@async\nlocal value = 1\nlocal callback = function () end')
    assert(#ast.errors == 0 and next(ast.asyncFunctions) == nil)
end

do
    local ast = snapshot.parse('---@param item string @ details  \r\nlocal item')
    local annotation = ast.first[ast.root]
    local tail = ast.next[ast.first[annotation]]
    assert(ast.kind[tail] == 'cat-tail' and ast.data[tail] == 'details')
    expectRange(ast, tail, 24, 31)
end

do
    local ast = snapshot.parse('local item = 1 ---@type integer\n-- prose\n---@type string\n\n---@type boolean\nlocal other')
    assert(#ast.errors == 0 and #ast.comments == 4)
    local declaration = ast.first[ast.root]
    local trailing = ast.next[declaration]
    local adjacent = ast.next[trailing]
    local detached = ast.next[adjacent]
    assert(ast.annotationComments[trailing] == ast.comments[1])
    assert(ast.trailingAnnotations[trailing] == declaration)
    assert(ast.annotationGroups[adjacent] == ast.comments[1])
    assert(ast.annotationGroups[detached] == ast.comments[4])
    assert(not ast.trailingAnnotations[adjacent] and not ast.trailingAnnotations[detached])
end

do
    local ast = snapshot.parse('local -- declaration\nfunction f -- function name\n(-- parameters\n) end')
    assert(#ast.errors == 0 and #ast.comments == 3)
    assert(ast.kind[ast.first[ast.root]] == 'local-function')
end

do
    local ast = snapshot.parse('local header = function () ---@async\nend')
    assert(#ast.errors == 0)
    assert(ast.asyncFunctions[ast.next[ast.first[ast.first[ast.root]]]])
end

do
    local ast = snapshot.parse('local close = function ()\nend ---@async')
    assert(#ast.errors == 0)
    assert(ast.asyncFunctions[ast.next[ast.first[ast.first[ast.root]]]])
end

do
    local ast = snapshot.parse('local a = function () end\nlocal b = function () end ---@async')
    local first = ast.next[ast.first[ast.first[ast.root]]]
    local second = ast.next[ast.first[ast.next[ast.first[ast.root]]]]
    assert(#ast.errors == 0 and not ast.asyncFunctions[first] and ast.asyncFunctions[second])
end

do
    local ast = snapshot.parse('local value = 1 ---@async')
    local declaration = ast.first[ast.root]
    local annotation = ast.next[declaration]
    assert(#ast.errors == 0 and ast.kind[annotation] == 'cat-async')
    assert(next(ast.asyncFunctions) == nil)
end

do
    local ast = snapshot.parse('do\nend ---@async\nlocal value = 1')
    assert(#ast.errors == 0 and next(ast.asyncFunctions) == nil)
end

do
    local code = 'local \230\149\176 = 1'
    assert(snapshot.parse(code).errors[1].code == 'unicode-name')
    assert(#snapshot.parse(code, { unicodeName = true }).errors == 0)
end

do
    local ast = snapshot.parse('return -- line\n1')
    assert(#ast.comments == 1 and ast.data[ast.comments[1]] == 'line')
    expectRange(ast, ast.comments[1], 7, 14)
end

do
    local group = [[
---@source file:///c:/x.cs:
---@class C: UnityEngine.MonoBehaviour
--
--some text
--
---@source file:///c:/x.cs:
---@field f UnityEngine.Vector3
--
--more text
--
CS.C = {}
]]
    local source = '---@source file:///c:/x.cs:'
    local ast = snapshot.parse(group .. group)
    assert(#ast.errors == 0 and #ast.comments == 20)
    local kinds = {}
    local node = ast.first[ast.root]
    while node do
        kinds[#kinds+1] = ast.kind[node]
        node = ast.next[node]
    end
    lt.assertEquals(kinds, {
        'cat-source', 'class', 'cat-source', 'cat-field', 'assign',
        'cat-source', 'class', 'cat-source', 'cat-field', 'assign',
    })
    local first = ast.first[ast.root]
    local class = ast.next[first]
    assert(ast.data[class] == 'C')
    assert(ast.annotationComments[first] == ast.comments[1])
    expectRange(ast, ast.comments[1], 0, #source)
    expectRange(ast, ast.comments[11], #group, #group + #source)
end

TEST [[---@type table<string, table<string, integer>>]] {
    tree = { kind = 'chunk', { kind = 'cat-type', { kind = 'cat-generic',
        { kind = 'cat-name', data = 'table' },
        { kind = 'cat-name', data = 'string' },
        { kind = 'cat-generic',
            { kind = 'cat-name', data = 'table' },
            { kind = 'cat-name', data = 'string' },
            { kind = 'cat-name', data = 'integer' },
        },
    } } },
}

TEST [[if x then
else -- note
end]] {
    tree = { kind = 'chunk', { kind = 'if',
        { kind = 'branch', data = 'if', { kind = 'read', data = 'x' }, { kind = 'block' } },
        { kind = 'branch', data = 'else', { kind = 'block' } },
    } },
}

do
    local ast = snapshot.parse('if x then\nelse -- note\nend')
    assert(#ast.errors == 0 and #ast.comments == 1)
end

do
    local code = ([[
local x = 1;
return x]]):gsub('\n', '\r\n')
    local ast = snapshot.parse(code)
    local localNode = ast.first[ast.root]
    local name = ast.first[localNode]
    local integer = ast.next[name]
    local read = ast.first[ast.next[localNode]]

    assert(#ast.kind == 6 and name ~= read)
    expectRange(ast, ast.root, 0, #code)
    expectRange(ast, name, 6, 7)
    expectRange(ast, integer, 10, 11)
    expectRange(ast, read, 21, 22)
end

do
    ---@type LuaParser.Ast
    local ast = { positions = {} }
    guide.setRange(ast, 1, 0x80000000, 0xFFFFFFFF)
    assert(ast.positions[1] < 0)
    expectRange(ast, 1, 0x80000000, 0xFFFFFFFF)
    lt.assertEquals(guide.setRange(ast, 1, 0, 0x100000000), false)
    expectRange(ast, 1, 0x80000000, 0xFFFFFFFF)
    lt.assertEquals(guide.setRange(ast, 1, -1, 0), false)
    lt.assertEquals(guide.setRange(ast, 1, 2, 1), false)
    lt.assertEquals(guide.setRange(ast, 1, 0.5, 1), false)
end

for _, separator in ipairs { '@', '#', '--' } do
    local ast = snapshot.parse('---@async(example) a, b ' .. separator .. ' note\nlocal function run(a, b) end')
    lt.assertEquals(#ast.errors, 0)
    local annotation = ast.first[ast.root]
    local attributes = ast.first[annotation]
    local first = ast.next[attributes]
    local second = ast.next[first]
    lt.assertEquals(ast.kind[attributes], 'cat-attributes')
    lt.assertEquals(ast.data[ast.first[attributes]], 'example')
    lt.assertEquals(ast.kind[first], 'cat-async-param')
    lt.assertEquals(ast.data[first], 'a')
    lt.assertEquals(ast.kind[second], 'cat-async-param')
    lt.assertEquals(ast.data[second], 'b')
    lt.assertEquals(ast.kind[ast.next[second]], 'cat-tail')
end

do
    local payload = 'src,  dst\t# @note  '
    local line = '---@tag MyLib.Copy\t' .. payload
    local code = line .. '\r\n--- Summary\n---@tag MyLib.Copy dst\n---@tag Lua.Format\nlocal function copy() end'
    local ast = snapshot.parse(code)
    assert(#ast.errors == 0)
    local first = ast.first[ast.root]
    local name = ast.first[first]
    local text = ast.next[name]
    assert(ast.kind[first] == 'cat-tag' and ast.data[first] == 'MyLib.Copy')
    assert(ast.kind[name] == 'cat-tag-name' and ast.data[name] == 'MyLib.Copy')
    assert(ast.kind[text] == 'cat-tag-text' and ast.data[text] == payload)
    expectRange(ast, first, 4, #line)
    expectRange(ast, name, 8, 18)
    expectRange(ast, text, 19, #line)
    local second = ast.next[first]
    assert(ast.data[second] == 'MyLib.Copy')
    local argument = ast.next[ast.first[second]]
    assert(ast.data[argument] == 'dst')
    local start = assert(code:find('dst\n', 1, true)) - 1
    expectRange(ast, argument, start, start + 3)
    local third = ast.next[second]
    assert(ast.data[third] == 'Lua.Format' and not ast.next[ast.first[third]])
    assert(ast.kind[ast.next[third]] == 'local-function')
end

do
    local ast = snapshot.parse([==[
local continue = 1
continue --[[ note ]] = 2
continue --[=[ multi
line ]=] --[[ note ]] = 3
continue /* note */ ()
while on do continue --[[ note ]] end
while on do continue -- end of line
    nextLine()
end
]==], { nonstandardSymbols = { 'continue', '/**/' } })
    lt.assertEquals(ast.errors, {})
    lt.assertEquals(#ast.comments, 6)
    local count = 0
    for _, kind in ipairs(ast.kind) do
        if kind == 'continue' then count = count + 1 end
    end
    lt.assertEquals(count, 2)
end

do
    local code = 'return { [1]'
    local ast = snapshot.parse(code)
    assert(#ast.errors > 0)
    for node in ipairs(ast.kind) do
        local _, finish = guide.getRange(ast, node)
        assert(finish <= #code)
    end
end

do
    local text = 'L.FOO = "one",\r\nL.BAR = "two", -- next\r\nL["BAZ"] = "three"'
    local ast = snapshot.parse(text)
    lt.assertEquals(#ast.errors, 2)
    local statement = ast.first[ast.root]
    local start = 0
    for i = 1, 2 do
        local pos = assert(text:find(',', start + 1, true))
        local err = ast.errors[i]
        lt.assertEquals(err.code, 'unexpected-comma')
        lt.assertEquals({ err.start, err.finish }, { pos - 1, pos })
        lt.assertEquals(ast.kind[statement], 'assign')
        expectRange(ast, statement, start, pos - 1)
        local value = ast.next[ast.first[statement]]
        lt.assertEquals(ast.kind[value], 'string')
        lt.assertEquals(ast.next[value], nil)
        statement = ast.next[statement]
        start = assert(text:find('L', pos, true)) - 1
    end
    lt.assertEquals(ast.kind[statement], 'assign')
    expectRange(ast, statement, start, #text)
    lt.assertEquals(ast.next[statement], nil)
end

TEST 'local a = 1,\na = 2' {
    tree = { kind = 'chunk',
        { kind = 'local', { kind = 'name', data = 'a' }, { kind = 'integer', data = 1 } },
        { kind = 'assign', data = 1, { kind = 'read', data = 'a' }, { kind = 'integer', data = 2 } },
    },
    errors = { { code = 'unexpected-comma', start = 11, finish = 12 } },
}

for _, code in ipairs {
    'local a, b = 1,\nL.BAR',
    'a, b = 1,\nL.BAR == 2',
    'f(1,\nL.BAR)',
    'return 1,\nL.BAR',
    'for i, v in iter,\nL.BAR do end',
    'local L = { x = 1,\ny = 2 }',
} do
    lt.assertEquals(snapshot.parse(code).errors, {}, code)
end
