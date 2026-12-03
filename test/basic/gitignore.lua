local glob = require 'glob'

local function ignored(patterns, path)
    return glob.gitignore(patterns)(path)
end

-- #3458: a whitespace-only gitignore pattern must not match every path
assert(ignored({ ' ' }, 'a.lua') == false)
assert(ignored({ ' ' }, 'foo/bar.lua') == false)
assert(ignored({ '\t' }, 'a.lua') == false)
assert(ignored({ '' }, 'a.lua') == false)

-- Real patterns in the same list still match; the blank line does not take over
assert(ignored({ ' ', '*.log' }, 'a.lua') == false)
assert(ignored({ ' ', '*.log' }, 'a.log') == true)

-- Intentional match-all and ordinary names are unchanged
assert(ignored({ '*' }, 'a.lua') == true)
assert(ignored({ 'foo' }, 'foo') == true)
assert(ignored({ 'foo' }, 'bar') == false)

-- Quoted trailing space is a real pattern (gitignore spec), not a blank line
assert(ignored({ '\\ ' }, 'a.lua') == false)
assert(ignored({ '\\ ' }, ' ') == true)

-- glob.glob shares the same matcher; empty patterns must not match everything
assert(glob.glob({ ' ' })('a.lua') == false)
assert(glob.glob({ ' ', 'foo' })('foo') == true)
assert(glob.glob({ ' ', 'foo' })('bar') == false)
assert(glob.glob({ '*' })('a.lua') == true)

-- #3503: scan from the workspace, not from the process working directory.
-- The root itself is not a candidate for a gitignore pattern, and a directory
-- exception must not also exempt the files inside that directory.
local function checkWorkspace(root, ignoreCase)
    local function normalize(path)
        path = path:gsub('\\', '/')
        return ignoreCase and path:lower() or path
    end
    local dirs = {
        [normalize(root)] = { root .. '/b.lua', root .. '/b.txt', root .. '/sub', root .. '/blocked' },
        [normalize(root .. '/sub')] = { root .. '/sub/a.lua', root .. '/sub/a.txt', root .. '/sub/deep' },
        [normalize(root .. '/sub/deep')] = { root .. '/sub/deep/c.lua', root .. '/sub/deep/c.txt' },
        [normalize(root .. '/blocked')] = { root .. '/blocked/d.lua' },
    }
    local function newMatcher(patterns)
        return glob.gitignore(patterns, {
            root = root,
            ignoreCase = ignoreCase,
        }, {
            type = function (path)
                return dirs[normalize(path)] and 'directory' or 'file'
            end,
            list = function (path)
                return dirs[normalize(path)]
            end,
        })
    end
    local matcher = newMatcher { '*', '!*/', '!*.lua', 'blocked/' }
    local scanned = matcher:scan(root)
    table.sort(scanned)
    assert(table.concat(scanned, '\n') == table.concat({
        root .. '/b.lua', root .. '/sub/a.lua', root .. '/sub/deep/c.lua',
    }, '\n'), 'scan must include Lua files only and respect excluded parents')

    assert(not matcher(root))
    assert(not matcher('sub/a.lua'))
    assert(not matcher(root .. '/sub/deep/c.lua'))
    assert(matcher('sub/a.txt'))
    assert(matcher(root .. '/sub/deep/c.txt'))
    assert(matcher('blocked/d.lua'))
    if ignoreCase then
        assert(not matcher('SUB\\DEEP\\C.LUA'))
        assert(matcher('SUB\\DEEP\\C.TXT'))
    end

    -- A later exception for a directory permits traversal; it does not
    -- override a later rule that excludes a file in that directory.
    local ordered = newMatcher { '*', '!*/', '!*.lua', 'a.lua' }
    assert(ordered('sub/a.lua'))
    assert(not ordered('sub/deep/c.lua'))

    -- Re-including a child cannot make an excluded parent traversable.
    local excludedParent = newMatcher { '*', '!*.lua' }
    assert(excludedParent('sub/a.lua'))
    assert(not excludedParent('b.lua'))
    assert(#excludedParent:scan(root .. '/sub') == 0)
end

checkWorkspace('/workspace/project', false)
checkWorkspace('C:\\Work\\Project', true)

assert(ignored({ 'foo*' }, 'foo[bar]'))
assert(ignored({ '*.lua' }, 'dir/test[1].lua'))
assert(ignored({ '/sub/**/drop.lua' }, 'sub/drop.lua'))
assert(ignored({ '/sub/**/drop.lua' }, 'sub/other/drop.lua'))
assert(not ignored({ '/sub/**/drop.lua' }, 'elsewhere/sub/drop.lua'))
assert(ignored({ '/sub/**' }, 'sub/keep.lua'))
assert(not ignored({ '/sub/**' }, 'sub'))
local prefixed = glob.gitignore({ '/file.lua' }, { root = '/workspace/project' })
assert(prefixed('/workspace/project/file.lua'))
assert(not prefixed('/workspace/project-other/file.lua'))

-- Commas and braces outside an explicit pattern group are filename characters.
assert(ignored({ 'foo{a,b}' }, 'foo{a,b}'))
assert(not ignored({ 'foo{a,b}' }, 'foo'))
assert(ignored({ 'foo,bar' }, 'foo,bar'))
assert(not ignored({ 'foo,bar' }, 'foo'))
assert(ignored({ '/sub/foo{a,b}' }, 'sub/foo{a,b}'))
assert(not ignored({ '/sub/foo{a,b}' }, 'elsewhere/sub/foo{a,b}'))
-- Keep the existing grouped-pattern syntax for workspace configuration.
assert(ignored({ '{foo,bar}' }, 'foo'))
assert(ignored({ '{foo,bar}' }, 'bar'))
assert(not ignored({ '{foo,bar}' }, 'foo,bar'))
assert(ignored({ '{foo\\,bar,baz}' }, 'foo,bar'))
