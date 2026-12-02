# Build targets

One core, one zip per target. `GroupLootForever.lua` and everything else in the repo is the
core and is developed once. A target only says what differs:

| Folder | Interface | Zip |
|---|---|---|
| `forever/` (default) | 16001 | `GroupLootForever-<version>.zip` |
| `wotlk/` (3.3.5a) | 30300 | `GroupLootForever-<version>-wotlk.zip` |

`target.json` holds the target's name and its `## Interface:` number. `patches/*.patch`
(optional) are applied to the package in name order, made with `git diff` against the core,
for what must differ for that target and does not belong in the core. A patch that no
longer applies fails the build, so a change to the core that breaks a patch shows up at
release time and not in a player's game.

## Versions

- `vX.Y.Z`: a core release. Builds every target, each with version `X.Y.Z`.
- `vX.Y.Z+wotlk.1`: the first rebuild of only the `wotlk` target for core `X.Y.Z`; the next
  one is `+wotlk.2`. This is semver build metadata: same precedence as `X.Y.Z`, no new
  core. The build refuses it if anything outside `targets/wotlk/` changed since `vX.Y.Z`
  (a core change is a new core version).

## Releasing

Core: `release.ps1` as before. Its release (the GitHub Action `Build release targets`
runs when a release is published) gets one zip per target.

Only a target changed (a new patch, a different Interface number): commit it, then

```sh
git tag v0.4.0+wotlk.1 && git push origin v0.4.0+wotlk.1
gh release create v0.4.0+wotlk.1 --title "Group Loot Forever 0.4.0+wotlk.1 (wotlk)" --notes "..."
```

The Action builds only that zip. Locally: `python3 scripts/build.py --tag <tag> --out dist`
(the tag must exist). To add a target, add `targets/<name>/target.json`.

CurseForge: `release.ps1` uploads the default target. The other zips are on the GitHub
release only; a CurseForge upload for 3.3.5 needs its own game version id and API token.
