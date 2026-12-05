TEST_DIAGNOSTIC [[
local t = {}
t.a, <?t.b?> = 1
print(t.a, t.b)
]] { 'unbalanced-assignments', '-undefined-field' }
