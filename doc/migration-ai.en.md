# Migrating from LuaLS V3 to V4 with an AI assistant

[Guide](README.en.md) · [What changed in V4](migration.en.md) · [Configuration](configuration.en.md) · [CLI](cli.en.md) · [中文](migration-ai.md)

Migrate the user's project from LuaLS V3 to V4. Preserve its Lua version, module search paths and third-party libraries for both the editor and CI.

## 1. Identify how the project starts LuaLS

- Find the project root, all `.luarc.json` and `.luarc.jsonc` files, editor settings, startup scripts and commands that invoke LuaLS in CI.
- Verify the actual server paths and versions in the editor and terminal. Record the Lua version, library directories, addons, custom plugins and diagnostic severities for each project.
- Back up the configuration, scripts and declarations you plan to edit. Preserve existing user changes. Record the V3 startup path and keep the original executable.

## 2. Save the V3 results

Before editing, check saved files with the original server and configuration. This example uses [3.19.4](https://github.com/LuaLS/lua-language-server/releases/tag/3.19.4). Run it in the project root.

```sh
lua-language-server --check=. --checklevel=Warning --check_format=json --check_out_path=check-v3.json
```

Substitute the actual executable path if needed. Choose a new report name if the file already exists. If the project runs a check in CI, use the same directory and severity threshold.

If V3 or the original report is unavailable, continue checking the configuration and validating V4. Report which changes you could not compare.

## 3. Switch servers and migrate settings

1. Follow the [startup instructions](migration.en.md#switch-servers) to switch to V4. Use a fresh directory for standalone installs. Verify the CLI version with `luals --version` and editor windows with `luals status`.
2. Review [configuration changes](migration.en.md#configuration-changes) and update only settings the project uses. V4 defaults to Lua 5.5. Set `runtime.version` explicitly for other versions.
3. Verify each [library path](configuration.en.md#library-paths) and its target directory. Check [settings inheritance](migration.en.md#how-subdirectories-inherit-settings) before adding subdirectory overrides.
4. Identify [third-party libraries detected by V3](migration.en.md#third-party-library-detection) and enable the corresponding addons in V4. For local addons, point `--from` at the package directory containing `config.json` and `library/`.
5. If the project uses `plugin.lua`, compare each feature with the [plugin migration guide](migration.en.md#migrating-plugins). List available replacements and remaining gaps.
6. For startup scripts and CI, update executable paths, environment variables and report filters as described in [CLI and integrations](migration.en.md#cli-and-integrations).

## 4. Verify declarations

Pick an actual module call in the project. Check module name completion, the return type and the definition target. If the module is missing, check search paths, library directories and ignore rules first.

- Use the [standard library type mapping](migration.en.md#standard-library-type-mapping) to update only annotations referring to old standard library declarations. Preserve project types and runtime identifiers with the same names.
- Check [`@module`](migration.en.md#modules-and-navigation) and [`runtime.special`](migration.en.md#migrating-special-functions). Match the declarations to the actual behavior of the functions.
- Return to the same call site and verify completion, inferred types and navigation.

## 5. Compare diagnostics

Use the same directory, source files and severity threshold as in V3 with the migrated configuration. This command corresponds to the example in step 2.

```sh
luals check . --check-level Warning --check-out-path check-v4.json
```

Wait for the check to finish and verify that the report is readable. `luals check` exits with `1` for diagnostics at or above the threshold and `2` for command failure.

1. Normalize names using the [diagnostic ID mapping](migration.en.md#diagnostic-id-mapping). Combine the old counts for `code-after-break` and `unreachable-code`.
2. Compare files, locations and messages to identify new, resolved and unchanged diagnostics. Check the [preview limits](migration.en.md#preview-limits) and list inactive checks separately.
3. For [new diagnostics](migration.en.md#diagnostics), inspect the settings, declarations and source before deciding what to change. Preserve existing severity levels and avoid disabling checks globally to hide differences.
4. If you have editor access, check its Problems panel separately. The CLI report covers saved files. The editor may also include unsaved changes.

## 6. Report to the user

List changed files, server versions, features you verified and differences in diagnostics. Give locations and reasons for outstanding issues. Explain where the backups are and how to restore the original configuration and V3 executable path.

## Troubleshooting stalled workspace diagnostics

1. Find `Log path` in the LuaLS output. Before restarting, save the main log and `<main-log-name>.watch` beside it. Save the previous log ending in `.1` if present.
2. Search the `.watch` file for `NO PROGRESS`. Record the time, thread ID, file and `stage`.
3. Find `LuaLS Status` around the same time in the main log to see which file LuaLS was checking.

💡 Specifying a log file or setting the log level to `warn` or higher disables the separate watchdog log. Check logs for local paths before sharing them.
