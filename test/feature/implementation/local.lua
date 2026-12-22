TEST_IMPL [[
local <!x!> = 1
print(<?x?>)
]]

TEST_IMPL [[
local <!x!> = 1
<!x!> = 2
<!x!> = 3
print(<?x?>)
]]

TEST_IMPL [[
<!x!> = 1
do
    <!x!> = 2
end
print(<?x?>)
]]

TEST_IMPL [[
local function f(a)
    <!a!> = 1
    return <?a?>
end
]]

TEST_IMPL [[
local x
print(<?x?>)
]]

TEST_IMPL [[
local <!x!> = nil
print(<?x?>)
]]

TEST_IMPL [[
local function <!f!>() end
<?f?>()
]]

TEST_IMPL [[
local fromNumber, fromString, format
local function parse()
    return <?fromNumber?>(1)
end
<!fromNumber!> = function(n) return n end
]]

TEST_IMPL [[
local <?f?>
function <!f!>() end
<!f!> = function() end
]]

TEST_IMPL [[
local a, b = 1
<!b!> = 2
print(<?b?>)
]]

TEST_IMPL [[
local a, <!b!> = values()
<!b!> = 2
print(<?b?>)
]]

TEST_IMPL [[
local function values(...)
    local a, <!b!> = ...
    return <?b?>
end
]]

TEST_IMPL [[
local t = {}
t.run = function(self)
    <!self!> = {}
    return <?self?>
end
]]

TEST_IMPL [[
local <!mt!> = {}
function mt:f()
    <?self?>:f()
end
]]
