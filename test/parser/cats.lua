local function node(kind, data, ...)
	return { kind = kind, data = data, ... }
end

local function name(data) return node('cat-name', data) end
local function key(data) return node('cat-entry-name', data) end
local function field(data, ...) return node('cat-field', nil, node('cat-field-entry', nil, key(data), ...)) end
local function param(data, ...) return node('cat-param', nil, key(data), ...) end
local function params(...) return node('cat-params', nil, ...) end
local function result(...) return node('cat-return', nil, ...) end
local function results(...) return node('cat-returns', nil, ...) end
local function spread(...) return node('cat-return', 'spread', key('...'), ...) end
local function func(...) return node('cat-function', nil, ...) end
local function asyncFunc(...) return node('cat-function', true, ...) end
local function paren(value) return node('cat-paren', nil, value) end
local function union(left, right) return node('cat-union', nil, left, right) end
local function generic(data, ...) return node('cat-type-parameter', nil, key(data), ...) end
local function genericCall(data, ...) return node('cat-generic', nil, name(data), ...) end
local function array(data) return node('cat-array', nil, name(data)) end

return function (TEST, expectRange)
	local function check(code, ...)
		return TEST(code) { tree = node('chunk', nil, ...) }
	end
	local function checkType(source, ...)
		local prefix = '---@type '
		local ast = check(prefix .. source, node('cat-type', nil, ...))
		local annotation = ast.first[ast.root]
		expectRange(ast, annotation, 4, #prefix + #source)
		return ast, ast.first[annotation]
	end

	check([[
---@class A
---@field a string
---@field b 1
]], node('class', 'A'), field('a', name('string')), field('b', node('cat-integer', 1)))
	check('---@reads t[K]', node('cat-reads', nil, key('t'), name('K')))
	check('---@reads t[a.b]', node('cat-reads', nil, key('t'), name('a.b')))
	check('---@reads t[1]', node('cat-reads', nil, key('t'), node('cat-integer', 1)))
	check('---@reads t[A | B]', node('cat-reads', nil, key('t'), union(name('A'), name('B'))))
	check("---@reads t['name']", node('cat-reads', nil, key('t'), node('cat-string', 'name')))
	check('---@reads t["last-name"]', node('cat-reads', nil, key('t'), node('cat-string', 'last-name')))
	for source, code in pairs {
		['---@reads t key'] = 'expected-cat-read-source',
		['---@reads t.name'] = 'expected-cat-read-source',
		['---@reads t[]'] = 'expected-cat-read-source',
		['---@reads t[key'] = 'expected-cat-close-bracket',
		['---@writes t[K: V'] = 'expected-cat-close-bracket',
	} do
		local ast = require('parser').parse(source)
		lt.assertEquals(#ast.errors, 1, source)
		lt.assertEquals(ast.errors[1].code, code, source)
	end
	check('---@writes arg: { [K]: V }', node('cat-writes', nil, key('arg'),
		node('cat-table', nil, node('cat-table-field', 'index', name('K'), name('V')))))
	check('---@writes arg[K]: V', node('cat-writes', nil, key('arg'),
		node('cat-table', nil, node('cat-table-field', 'index', name('K'), name('V')))))
	check("---@writes arg['name']: string", node('cat-writes', nil, key('arg'),
		node('cat-table', nil, node('cat-table-field', 'index', node('cat-string', 'name'), name('string')))))
	check('---@writes list[]: T', node('cat-writes', nil, key('list'), node('cat-write-element', '[]'), name('T')))
	for _, source in ipairs { '---@writes t k v', '---@writes list [] value', '---@writes t:', '---@writes list[]:', '---@writes arg[K]:', '---@writes arg[K]', '---@writes arg[K],' } do
		local ast = require('parser').parse(source)
		lt.assertEquals(#ast.errors, 1, source)
		lt.assertEquals(ast.errors[1].code, 'expected-cat-type', source)
	end
	check('---@alias A 1', node('cat-alias', nil, key('A'), node('cat-integer', 1)))
	check('---@alias (exact) int integer', node('cat-alias', nil,
		node('cat-attributes', nil, node('cat-attribute', 'exact')), key('int'), name('integer')))
	check('--[[@@@alias (local) Count integer]]', node('cat-alias', nil,
		node('cat-attributes', nil, node('cat-attribute', 'local')), key('Count'), name('integer')))
	check('---@alias A (integer | string)', node('cat-alias', nil, key('A'), paren(union(name('integer'), name('string')))))
	checkType('(integer | string)', paren(union(name('integer'), name('string'))))
	do
		local prefix = '---@alias Mode\r\n---|>'
		local source = prefix .. '"one" # first\r\n---   |  > "two"\r\n---| ">"'
		local ast = check(source, node('cat-alias', nil, key('Mode'), union(
			union(node('cat-described', 'first', node('cat-string', 'one')), node('cat-string', 'two')),
			node('cat-string', '>'))))
		local choices = ast.next[ast.first[ast.first[ast.root]]]
		local first = ast.first[ast.first[ast.first[choices]]]
		lt.assertEquals(ast.candidateMarkers, { [first] = '>', [ast.next[ast.first[ast.first[choices]]]] = '>' })
		expectRange(ast, first, #prefix, #prefix + #'"one"')
		expectRange(ast, ast.next[ast.first[choices]], #source - 3, #source)
	end
	do
		local ast = check('---@alias Flags\r\n---|+"n"\r\n--- | + "S"\r\n---| "+"',
			node('cat-alias', nil, key('Flags'), union(union(node('cat-string', 'n'), node('cat-string', 'S')), node('cat-string', '+'))))
		local pair = ast.first[ast.next[ast.first[ast.first[ast.root]]]]
		lt.assertEquals(ast.candidateMarkers, { [ast.first[pair]] = '+', [ast.next[ast.first[pair]]] = '+' })
	end
	TEST('---@alias Mode string | + integer') {
		tree = node('chunk', nil, node('cat-alias', nil, key('Mode'), union(name('string')), node('cat-tail', '+ integer'))),
		errors = { { code = 'expected-cat-type', start = #'---@alias Mode string |' } },
	}
	TEST('---@alias Mode string | > integer') {
		tree = node('chunk', nil, node('cat-alias', nil, key('Mode'), union(name('string')), node('cat-tail', '> integer'))),
		errors = { { code = 'expected-cat-type', start = #'---@alias Mode string |' } },
	}
	check('---@name Example', node('cat-unknown', 'name', node('cat-payload', 'Example')))
	check([[
---@param n integer (default: 1)
---@param flag boolean (Usually false)
---@field url string [More info](https://example.com)
---@param offset integer [opt=0] offset
---@param value string - Input text
---@param count integer - default `5`
---@return ... Returns all items
]], node('cat-param', nil, node('cat-param-entry', nil, key('n'), name('integer')), node('cat-tail', '(default: 1)')),
		node('cat-param', nil, node('cat-param-entry', nil, key('flag'), name('boolean')), node('cat-tail', '(Usually false)')),
		node('cat-field', nil, node('cat-field-entry', nil, key('url'), name('string')), node('cat-tail', '[More info](https://example.com)')),
		node('cat-param', nil, node('cat-param-entry', nil, key('offset'), name('integer')), node('cat-tail', '[opt=0] offset')),
		node('cat-param', nil, node('cat-param-entry', nil, key('value'), name('string')), node('cat-tail', '- Input text')),
		node('cat-param', nil, node('cat-param-entry', nil, key('count'), name('integer')), node('cat-tail', '- default `5`')),
		node('cat-return', nil, node('cat-return-entry', 'spread', key('...')), node('cat-tail', 'Returns all items')))
	checkType('T (K, V)', node('cat-call', nil, name('T'), name('K'), name('V')))
	checkType('T [K]', node('cat-index', nil, name('T'), name('K')))
	check('---@param x A - B', node('cat-param', nil,
		node('cat-param-entry', nil, key('x'), node('cat-subtract', nil, name('A'), name('B')))))
	check([[
---@param x A
--- - B
]], node('cat-param', nil,
		node('cat-param-entry', nil, key('x'), node('cat-subtract', nil, name('A'), name('B')))))
	check([[
---@field url string
--- - [Guide](https://example.org)
]], node('cat-field', nil, node('cat-field-entry', nil, key('url'), name('string'))))
	check('---@return ... Item', node('cat-return', nil, node('cat-return-entry', 'spread', key('...'), name('Item'))))
	checkType('A, B, C', name('A'), name('B'), name('C'))
	checkType('A?~ | B~?[]', union(node('cat-optional', '~', name('A')),
		node('cat-array', nil, node('cat-optional', nil, node('cat-maybe', nil, name('B'))))))
	checkType([[
{
--- x: number,
--- y?: number,
--- [number]: boolean,
---}]], node('cat-table', nil,
		node('cat-table-field', nil, key('x'), name('number')),
		node('cat-table-field', 'optional', key('y'), name('number')),
		node('cat-table-field', 'index', name('number'), name('boolean'))))
	do
		local ast, record = checkType('{ id: integer, extra; note?, [integer], [false]? }', node('cat-table', nil,
			node('cat-table-field', nil, key('id'), name('integer')),
			node('cat-table-field', nil, key('extra'), node('cat-implicit-unknown')),
			node('cat-table-field', 'optional', key('note'), node('cat-implicit-unknown')),
			node('cat-table-field', 'index', name('integer'), node('cat-implicit-unknown')),
			node('cat-table-field', 'index-optional', node('cat-boolean', false), node('cat-implicit-unknown'))))
		local extra = ast.next[ast.first[record]]
		local finish = #'---@type { id: integer, extra'
		expectRange(ast, ast.next[ast.first[extra]], finish, finish)
	end
	for _, fieldName in ipairs { 'extra', 'note?', '[integer]', '[false]?' } do
		local prefix = '---@type { ' .. fieldName .. ':'
		local ast = require('parser').parse(prefix .. ' }')
		lt.assertEquals(#ast.errors, 1)
		lt.assertEquals(ast.errors[1].code, 'expected-cat-type')
		lt.assertEquals(ast.errors[1].start, #prefix)
		local fieldNode = ast.first[ast.first[ast.first[ast.root]]]
		lt.assertEquals(ast.next[ast.first[fieldNode]], nil)
	end
	checkType('[1, 2, 3]', node('cat-tuple', nil,
		node('cat-integer', 1), node('cat-integer', 2), node('cat-integer', 3)))
	do
		local ast, index = checkType("T['__index']", node('cat-index', nil, name('T'), node('cat-string', '__index')))
		local base = ast.first[index]
		expectRange(ast, index, 9, 21)
		expectRange(ast, base, 9, 10)
		expectRange(ast, ast.next[base], 11, 20)
	end
	checkType('A<number, boolean>', genericCall('A', name('number'), name('boolean')))
	checkType('table<Unit, Skill.100332>', genericCall('table', name('Unit'), name('Skill.100332')))
	checkType('Skill.100332-Other', node('cat-subtract', nil, name('Skill.100332'), name('Other')))
	checkType('fun():x: number, y: boolean', func(params(), results(
		result(key('x'), name('number')),
		result(key('y'), name('boolean'))
	)))
	do
		local ast, outer = checkType('table<string, table<string, integer>>',
			genericCall('table', name('string'), genericCall('table', name('string'), name('integer'))))
		local inner = ast.next[ast.next[ast.first[outer]]]
		expectRange(ast, outer, 9, 46)
		expectRange(ast, inner, 23, 45)
	end

	check([[
---@class A<T>: { x: T }
---@field y T
]], node('class', 'A', node('cat-generics', nil, generic('T')),
		node('cat-table', nil, node('cat-table-field', nil, key('x'), name('T')))), field('y', name('T')))

	check([[
---@generic A
---@generic B: string
---@param x A
---@param y? B
---@return A
---@return ...
]], node('cat-generic', nil, generic('A')), node('cat-generic', nil, generic('B', name('string'))),
		node('cat-param', nil, node('cat-param-entry', nil, key('x'), name('A'))),
		node('cat-param', nil, node('cat-param-entry', 'optional', key('y'), name('B'))),
		node('cat-return', nil, node('cat-return-entry', nil, name('A'))),
		node('cat-return', nil, node('cat-return-entry', 'spread', key('...'))))

	do
		local deferred = node('cat-attributes', nil, node('cat-attribute', 'deferred'))
		local callback = func(params())
		local source = '---@param (deferred) f fun()'
		local ast = check(source, node('cat-param', nil,
			node('cat-param-entry', nil, key('f'), callback, deferred)))
		local entry = ast.first[ast.first[ast.root]]
		expectRange(ast, entry, 10, #source)
		expectRange(ast, ast.next[ast.next[ast.first[entry]]], 10, 20)
		checkType('fun((deferred) f: fun())', func(params(param('f', callback, deferred))))
		checkType('async[f] fun((deferred) f?: fun(), x: number)', func(
			node('cat-async-params', nil, node('cat-async-param', 'f')),
			params(node('cat-param', 'optional', key('f'), callback, deferred), param('x', name('number')))))
		check('---@param (deferred) ...Args fun()', node('cat-param', nil,
			node('cat-param-entry', 'variadic', key('...'), node('cat-param-pack', 'Args'), callback, deferred)))
		TEST('---@param (deferred f? fun()') {
			tree = node('chunk', nil, node('cat-param', nil,
				node('cat-param-entry', 'optional', key('f'), callback, deferred))),
			errors = { { code = 'expected-cat-attribute-end', start = 20 } },
		}
	end

	check([[
---@param x string
---| "first" # first option
---| "second" # second option
]], node('cat-param', nil, node('cat-param-entry', nil, key('x'),
	union(
		union(name('string'),
			node('cat-described', 'first option', node('cat-string', 'first'))),
		node('cat-described', 'second option', node('cat-string', 'second'))
	))))

	do
		local prefix = '---@param mode? string @mode help\r\n--- First\r\n---\r\n--- line\r\n---|> '
		local code = prefix .. '"a"\r\n---| "b": second'
		local ast = check(code, node('cat-param', nil,
			node('cat-param-entry', 'optional', key('mode'), union(
				union(name('string'), node('cat-described', 'First\n\nline', node('cat-string', 'a'))),
				node('cat-described', 'second', node('cat-string', 'b')))),
			node('cat-tail', 'mode help')))
		local annotation = ast.first[ast.root]
		local first = assert(next(ast.candidateMarkers))
		expectRange(ast, first, #prefix, #prefix + 3)
		expectRange(ast, annotation, 4, #code)
		local tail = ast.next[ast.first[annotation]]
		expectRange(ast, tail, #'---@param mode? string @', #'---@param mode? string @mode help')
	end
	check([[
---@alias Action
---| `function(data) end` # callback
---| `a + b` -- sum
]], node('cat-alias', nil, key('Action'), union(
		node('cat-described', 'callback', node('cat-name', '`function(data) end`', node('cat-template', 'function(data) end'))),
		node('cat-described', 'sum', node('cat-name', '`a + b`', node('cat-template', 'a + b'))))))
	check([[
---@alias Mode # flags
--- First
---| "a" # option
---| "b" `Label` in prose
---| "c" ordinary
]], node('cat-alias', nil, key('Mode'), union(
		union(node('cat-described', 'First\noption', node('cat-string', 'a')),
			node('cat-described', '`Label` in prose', node('cat-string', 'b'))),
		node('cat-described', 'ordinary', node('cat-string', 'c'))), node('cat-tail', 'flags')))

	check([[
---@param mode string Access mode
---| "r"
---| "w"
]], node('cat-param', nil, node('cat-param-entry', nil, key('mode'),
		union(union(name('string'), node('cat-string', 'r')), node('cat-string', 'w'))),
		node('cat-tail', 'Access mode')))
	check([[
---@param mode number Options
---
--- | ID | Description |
--- |||
--- | 0 | Normal |
]], node('cat-param', nil, node('cat-param-entry', nil, key('mode'), name('number')),
		node('cat-tail', 'Options')))

	check('---@return T & { n: integer }', node('cat-return', nil, node('cat-return-entry', nil,
		node('cat-intersection', nil, name('T'), node('cat-table', nil,
			node('cat-table-field', nil, key('n'), name('integer')))))))

	do
		local source = '---@return any ...'
		local entry = node('cat-return-entry', 'variadic', key('...'), name('any'))
		local ast = check(source, node('cat-return', nil, entry))
		local resultId = ast.first[ast.first[ast.root]]
		expectRange(ast, resultId, #'---@return ', #source)
		expectRange(ast, ast.first[resultId], #source - 3, #source)
		check('---@return ...: any', node('cat-return', nil, entry))
	end
	do
		local pair = node('cat-tuple', nil, name('number'), name('number'))
		local empty = node('cat-tuple', 'return-branch', name('nil'))
		local success = node('cat-tuple', nil, node('cat-boolean', true), name('table'))
		local failure = node('cat-tuple', nil, node('cat-boolean', false), name('string'))
		check('---@return ...[number, number] | nil', node('cat-return', nil,
			node('cat-return-entry', 'spread', key('...'), union(pair, empty))))
		check('---@return ...[true, table] | ...[false, string]', node('cat-return', nil,
			node('cat-return-entry', 'spread', key('...'), union(success, failure))))
		check('---@return ...: [number, number] | nil', node('cat-return', nil,
			node('cat-return-entry', 'variadic', key('...'), union(pair, name('nil')))))
		checkType('fun(): ...[number, number] | nil', func(params(), results(spread(union(pair, empty)))))
	end
	check('---@return string name', node('cat-return', nil,
		node('cat-return-entry', nil, key('name'), name('string'))))
	check('---@return table first, string? second', node('cat-return', nil,
		node('cat-return-entry', nil, key('first'), name('table')),
		node('cat-return-entry', nil, key('second'), node('cat-optional', nil, name('string')))))

	local function overload(code, signature)
		check('---@overload ' .. code, node('cat-overload', nil, signature))
	end
	local function vararg(...) return node('cat-param', 'variadic', key('...'), ...) end
	do
		local ast, fn = checkType('fun(...: integer[])', func(params(vararg(array('integer')))))
		lt.assertEquals(ast.variadicElements, { [ast.first[ast.first[fn]]] = true })
		local optional, call = checkType('fun(...?: Names)', func(params(
			node('cat-param', 'variadic-optional', key('...'), name('Names')))))
		lt.assertEquals(optional.variadicElements, { [optional.first[optional.first[call]]] = true })
		local expanded = checkType('fun(...integer[])', func(params(vararg(array('integer')))))
		lt.assertEquals(expanded.variadicElements, nil)
	end
	local variadicAny = vararg(name('any'))
	overload('fun<R: any[]>(f: async fun(...):...R, ...any):true, ...R', func(
		node('cat-generics', nil, generic('R', array('any'))),
		params(param('f', asyncFunc(params(vararg()), results(spread(name('R'))))), variadicAny),
		results(result(node('cat-boolean', true)), spread(name('R')))))
	overload('fun(f: async fun(), ...any):false, string', func(
		params(param('f', asyncFunc(params())), variadicAny),
		results(result(node('cat-boolean', false)), result(name('string')))))

	do
		local pair = results(result(name('string')), result(node('cat-optional', nil, name('integer'))))
		local callback = func(params(), pair)
		checkType('table<string, fun(): boolean, err: string>', genericCall('table', name('string'),
			func(params(), results(result(name('boolean')), result(key('err'), name('string'))))))
		checkType('table<string, fun(): string, integer?>', genericCall('table', name('string'), callback))
		checkType('Pair<(fun(): string), integer>',
			genericCall('Pair', paren(func(params(), results(result(name('string'))))), name('integer')))
		checkType('Pair<fun(): (string), integer>',
			genericCall('Pair', func(params(), results(result(name('string')))), name('integer')))
		check('---@return fun(): string, integer?', node('cat-return', nil, node('cat-return-entry', nil, callback)))
		overload('fun(f: fun(): string, integer?, index?: integer)', func(params(
			param('f', callback), node('cat-param', 'optional', key('index'), name('integer')))))
		overload('fun(f: fun(): string, integer?, ...any)', func(params(param('f', callback), variadicAny)))
		overload('fun(f: fun(): string, integer?, (readonly) arg: table)', func(params(
			param('f', callback), node('cat-param', nil, key('arg'), name('table'), node('cat-attributes', nil, node('cat-attribute', 'readonly'))))))
		checkType('{f: fun(): string, integer?, [string]: number}', node('cat-table', nil,
			node('cat-table-field', nil, key('f'), callback),
			node('cat-table-field', 'index', name('string'), name('number'))))
		checkType([[
{
--- f: fun(): string, integer?,
--- enabled: boolean,
--- [string]: number
---}]], node('cat-table', nil,
			node('cat-table-field', nil, key('f'), callback),
			node('cat-table-field', nil, key('enabled'), name('boolean')),
			node('cat-table-field', 'index', name('string'), name('number'))))
	end

	local index = param('index', name('integer'))
	overload('fun(f: async fun(...):..., index: integer)',
		func(params(param('f', asyncFunc(params(vararg()), results(spread()))), index)))
	overload('fun(f: fun(...):...string, index: integer)',
		func(params(param('f', func(params(vararg()), results(spread(name('string'))))), index)))
	overload('fun(f: fun(): string, index: integer)',
		func(params(param('f', func(params(), results(result(name('string'))))), index)))
	overload('fun(f: fun(): (string, integer), index: integer)',
		func(params(param('f', func(params(), results(result(name('string')), result(name('integer'))))), index)))
	overload('fun(f: fun(): (name: string, count: integer))',
		func(params(param('f', func(params(), results(
			result(key('name'), name('string')), result(key('count'), name('integer'))))))))

	do
		local any = result(name('any'))
		local iteratorParams = params(param('t'), param('k'), param('v'))
		local iterator = paren(func(iteratorParams, results(any, any)))
		check('---@field __pairs (fun(t):((fun(t,k,v):any,any),any,any))|nil',
			field('__pairs', union(paren(func(params(param('t')), results(result(iterator), any, any))), name('nil'))))
		check('---@field __newindex table|fun(t,k,v)|nil',
			field('__newindex', union(union(name('table'), func(iteratorParams)), name('nil'))))
	end

	checkType('async fun<T1: table, T2>(a: T1, ...: T2): (T2[], desc: string, ...: T1)',
		asyncFunc(node('cat-generics', nil, generic('T1', name('table')), generic('T2')),
			params(param('a', name('T1')), vararg(name('T2'))),
			results(result(array('T2')), result(key('desc'), name('string')), node('cat-return', 'variadic', key('...'), name('T1')))))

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
		local function source()
			return node('cat-source', nil, node('cat-payload', 'file:///c:/x.cs:'))
		end
		local function declaration()
			return node('assign', 1,
				node('field', nil, node('read', 'CS'), node('field-name', 'C')), node('table'))
		end
		local ast = check(group .. group,
			source(), node('class', 'C', name('UnityEngine.MonoBehaviour')),
			source(), field('f', name('UnityEngine.Vector3')), declaration(),
			source(), node('class', 'C', name('UnityEngine.MonoBehaviour')),
			source(), field('f', name('UnityEngine.Vector3')), declaration())
		assert(#ast.comments == 20)
		local first = ast.first[ast.root]
		local firstComment = assert(ast.annotationComments[first])
		assert(firstComment == ast.comments[1])
		expectRange(ast, firstComment, 0, #'---@source file:///c:/x.cs:')
		local secondGroup = ast.comments[11]
		expectRange(ast, secondGroup, #group, #group + #'---@source file:///c:/x.cs:')
	end
end
