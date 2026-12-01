# Release Verify <x.y.z>

**Verdict: <Go | No-go>** - <one line: why>. Verified on a Local build (pb-run) of `develop` head `<verify head>`, <yyyy-mm-dd>.

## Delivered features

| MR | Feature or fix | In the Feature Map |
| --- | --- | --- |
| !<iid> | <one plain line> | <yes / not user-visible> |

## Verify results (one row per delivered MR, on the release build)

| MR | Change | How it was checked | Pass/fail | Evidence |
| --- | --- | --- | --- | --- |
| !<iid> | <what changed> | <test, tier, screenshot or manual step> | <pass / fail> | <link or file> |

## Regression results

| Check | macOS light | macOS dark | Evidence |
| --- | --- | --- | --- |
| UI tiers 1 to 3 (tier 3 checks both themes) | <one result for both columns> | | |
| Start, stop and resume a session | | | |
| The queue | | | |
| Switch account | | | |
| Add account | | | |
| Machines | | | |
| Update to | <not run: Local build, checked after the deploy> | | |
| Disk clean-up | | | |
| Workspace new and delete | | | |
| Remote Control | | | |

Linux: pb-ci <pass / fail> at `<verify head>` (build, clippy, tests, smoke and mesh tests; it does not run the app checks above).

## Known issues

- <issue and link, or "No known issues.">

## Links

- Release MR: <link, added in step 6>
- Feature Map: <link>
- CHANGELOG: <link to the `<x.y.z>` section, added in step 4>
