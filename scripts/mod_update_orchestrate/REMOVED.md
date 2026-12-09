# Removed MOD updates

Discovery keeps the existing `route=new` matrix value because the workflow passes it directly to the CLI, whose choices remain `update`, `new`, and `hotfix`. Process branches internally to `removed-update` only for a unique Nexus ID after the README removed heading. The registry continues to exclude removed README entries; a restored MOD's normal `.hash` can subsequently provide its registry entry.

Before restoring a removed directory, processing requires a unique safe archive `.mod` entry, exactly one reachable deletion of `mods/D/D.mod`, an absent directory on the frozen base, and a readable parent tree containing `D.mod` and one static localization file. Other README entries, hashes and overrides must not own that directory, ignoring case. Failed checks retain the `BLOCKED：README 已有相同 Nexus ID` prefix and identify the failed condition.

The deletion's parent commit supplies OLD for merge, Skill workset generation and Receipt verification. OLD zh-TW values must survive unchanged. The restored directory receives merged upstream files and translations, and its `.hash` uses the ordinary update format. This route publishes an update PR without importing a separate new-MOD upstream commit.

The README entry stays in place in the removed section. Only its site update date, version, filename and manual download date may change; all other bytes, including removal reasons and source notes, remain unchanged. `mod_load_order.txt` must also remain unchanged. Existing path, workset, LuaJIT, receipt and budget gates still apply.

PR bodies and logs contain one JSON line:

```text
removedRoute: {"readmeSection":"移除的MOD","deletionCommit":"<C>","baselineCommit":"<C^>","baselineFiles":{"<relative path>":"<sha256>"}}
```

Run the contract fixture suite with `python -m unittest scripts.mod_update_orchestrate.tests.test_removed_route -v`. It uses real temporary Git history and file trees with offline substitutes for Drive, the Skill/runtime boundary and PR publication. Run the existing watch, orchestrate and localization lint suites for broader runtime coverage.

Local runs without LuaJIT may set `DARKTIDE_ALLOW_NO_LUAJIT=1`, matching the existing explicit opt-out. LuaJIT-dependent assertions are retained and run normally whenever the tool is present; the added guards do not opt CI out. `SKILL_ROOT` is required for the existing full Skill integration tests. The offline removed-route fixture tests continue to run without either tool.
