# Rulesets

The protection of the default branch and of the version tags, as files, so that
it can be applied again:

```bash
gh api --method POST repos/doug445/smartdisk/rulesets --input .github/rulesets/branch-main.json
gh api --method POST repos/doug445/smartdisk/rulesets --input .github/rulesets/tags-release.json
```

| File | Effect |
|---|---|
| `branch-main.json` | `main` cannot be deleted or force-pushed |
| `tags-release.json` | a `v*` tag cannot be deleted or moved; new ones can be made |

Nobody can bypass them, the owner included. A pull request is not required.
