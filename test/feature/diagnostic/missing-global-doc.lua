test.scope.config:set(test.rootUri, 'Lua.diagnostics.neededFileStatus', { ['missing-global-doc'] = 'Any' })

TEST_DIAGNOSTIC [[
<?function F()
end?>
]] { 'missing-global-doc' }

test.scope.config:set(test.rootUri, 'Lua.diagnostics.neededFileStatus', nil)
