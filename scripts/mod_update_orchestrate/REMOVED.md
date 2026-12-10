# Removed MOD updates

Discovery keeps the existing `route=new` matrix value because the workflow passes it directly to the CLI, whose choices remain `update`, `new`, and `hotfix`. Process branches internally to `removed-update` only for a unique Nexus ID after the README removed heading. The registry continues to exclude removed README entries; a restored MOD's normal `.hash` can subsequently provide its registry entry.

Before restoring a removed directory, processing requires a unique safe archive `.mod` entry, exactly one reachable deletion of `mods/D/D.mod`, an absent directory on the frozen base, and a readable parent tree containing `D.mod` and one static localization file. Other README entries, hashes and overrides must not own that directory, ignoring case. Failed checks retain the `BLOCKED：README 已有相同 Nexus ID` prefix and identify the failed condition.

The deletion's parent commit supplies OLD for merge, Skill workset generation and Receipt verification. OLD zh-TW values must survive unchanged. The restored directory receives merged upstream files and translations, and its `.hash` uses the ordinary update format. This route publishes an update PR without importing a separate new-MOD upstream commit.

The README entry stays in place in the removed section. Only its site update date, version, filename and manual download date may change; all other bytes, including removal reasons and source notes, remain unchanged. `mod_load_order.txt` must also remain unchanged. Existing path, workset, LuaJIT, receipt and budget gates still apply.

PR bodies and logs contain one JSON line:

```text
removedRoute: {"readmeSection":"移除的MOD","deletionCommit":"<C>","baselineCommit":"<C^>","baselineFiles":{"<relative path>":"<sha256>"}}
```

Discovery keeps the existing matrix and routes. In auto mode, an existing PR identified by a removed README entry or a `removedRoute` line is eligible for merge-check only when C1 passes, its branch is the expected version branch, and its body has a valid removedRoute receipt.

The worker determines removed status from the current README and PRs for the work item. A removed README entry or a `removedRoute` line in the reread PR body triggers the removed checks. If the receipt disappears while the entry is still in the removed section, the worker rejects the merge. The `Update/<name>-<version>` format is shared by all update PRs and is used to locate the branch. A Nexus ID duplicated across the active and removed sections fails C1 and blocks all merges for that ID, including legacy branches.

The worker uses the unique removed name from the shared C1 query and the current MAIN intake version to resolve the PR branch. It checks C1 again after rereading the PR and requires a valid live removedRoute receipt, including the section, commit IDs and file hashes. The Issue target and latest matching MAIN must agree with the work item and PR. If the Issue still marks the file ID as unknown, the worker uses the initial new-route intake rules and verifies the Nexus ID, file ID and version branch. Closed Issues and Issues with a different confirmed file ID remain ineligible. All ordinary update merge gates still apply, including the live markers, verified head, labels, draft state and resolved discussions.

Run the contract fixture suite with `python -m unittest scripts.mod_update_orchestrate.tests.test_removed_route -v`. It uses real temporary Git history and file trees with offline substitutes for Drive, the Skill/runtime boundary and PR publication. Run the existing watch, orchestrate and localization lint suites for broader runtime coverage.

Local runs without LuaJIT may set `DARKTIDE_ALLOW_NO_LUAJIT=1`, matching the existing explicit opt-out. LuaJIT-dependent assertions are retained and run normally whenever the tool is present; the added guards do not opt CI out. `SKILL_ROOT` is required for the existing full Skill integration tests. The offline removed-route fixture tests continue to run without either tool.
