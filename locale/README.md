# Translating LuaLS

Edit only the language you know. Use the same complete key in every language. Each file returns a flat table with one entry per line, double-quoted keys and values, and a trailing comma.

```lua
return {
    ["config.runtime"] = "Runtime",
}
```

Use `\n` for line breaks. Keep placeholders, examples, links, option names and Lua identifiers intact. Leave out missing translations. To take over a machine translation, edit its text and remove the `-- AI:` suffix. A changed value is also protected if you forget to remove the suffix.

| File | Content |
| --- | --- |
| `script.lua` | Diagnostics and language features |
| `meta.lua` | Standard library documentation and links |
| `setting.lua` | Settings and schema descriptions |
| `client.lua` | VS Code commands, prompts and the declaration package manager |
| `cli.lua` | Command-line help, summaries and common errors |

The resource directories are `en-us`, `zh-cn`, `zh-tw`, `ja-jp`, `es-419` and `pt-br`. The [manual](../doc/README.en.md) remains in English and Simplified Chinese.

## What happens to a pull request

The [translation workflow](../.github/workflows/locale.yml) reads the changed strings as data. It sends a sample of up to 30 pending translations to DeepSeek and updates one preview comment. The preview is advisory. Do not include private data in translation resources.

After a merge to `main`, the workflow fills missing entries and refreshes machine translations whose source changed. It preserves human translations. The workflow creates or updates a separate pull request from `automation/locale` and squash-merges the validated commit automatically. The contributor's original pull request still follows normal review.

The workflow checks all six catalogs and restricts the diff to the generated files. It verifies both branches and their commit IDs before requesting a merge. If the PR changes, validation fails or branch rules block the merge, the workflow stops. It does not submit an approval or bypass protection. Rerun the workflow on `main` after resolving the problem. It reuses validated drafts on the translation branch.

## Repository setup

The workflow uses `DEEPSEEK_CHAT_TOKEN` for translation. The repository workflow token pushes the branch, opens the pull request by default and requests the squash merge. If organization policy blocks that request, the job summary links to the prepared branch. A maintainer can provide a repository secret named `LOCALE_PR_TOKEN` with pull request write access limited to this repository. Only the pull request creation step uses that credential.

Run `node --test .github/scripts/locale-sync.test.mjs .github/scripts/locale-merge.test.mjs .github/scripts/locale-workflow.test.mjs` to test the automation without contacting GitHub or DeepSeek. Run `node --test .github/scripts/locale-coverage.test.mjs` after filling all languages. Regenerate extension settings and translations with [the configuration generator](../tools/README.md).
