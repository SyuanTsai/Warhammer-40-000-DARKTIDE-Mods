# Removed MOD updates

Discovery keeps the existing `route=new` matrix value because the workflow passes it directly to the CLI, whose choices remain `update`, `new`, and `hotfix`. Process branches internally to `removed-update` only for a unique Nexus ID after the README removed heading. The registry continues to exclude removed README entries; a restored MOD's normal `.hash` can subsequently provide its registry entry.

Before restoring a removed directory, processing requires a unique safe archive `.mod` entry, exactly one reachable deletion of `mods/D/D.mod`, an absent directory on the frozen base, and a readable parent tree containing `D.mod` and one static localization file. Other README entries, hashes and overrides must not own that directory, ignoring case. Failed checks retain the `BLOCKED：README 已有相同 Nexus ID` prefix and identify the failed condition.

The deletion's parent commit supplies OLD for merge, Skill workset generation and Receipt verification. OLD zh-TW values must survive unchanged. The restored directory receives merged upstream files and translations, and its `.hash` uses the ordinary update format. This route publishes an update PR without importing a separate new-MOD upstream commit.

The README entry stays in place in the removed section. Only its site update date, version, filename and manual download date may change. C7 compares the frozen base commit's README blob with the staged README blob. Every other byte, including line endings, removal reasons and source notes, must match. `mod_load_order.txt` must also remain unchanged. Existing path, workset, LuaJIT, receipt and budget gates still apply.

PR bodies and logs contain one JSON line:

```text
removedRoute: {"readmeSection":"移除的MOD","deletionCommit":"<C>","baselineCommit":"<C^>","baselineFiles":{"<relative path>":"<sha256>"}}
```

Restored MOD PRs always require human merge. The shared C1 README query identifies a Nexus ID in the removed section, including IDs that also appear in the active section. A `removedRoute` line in the current PR body independently marks it for human review. The shared `Update/<name>-<version>` naming convention is used to locate update PRs.

Initial restoration still runs C1–C9 and publishes a PR with a validated baseline receipt. In both auto and manual modes, the PR body includes `移除區還原 PR，需人工合併`, the PR receives the existing `needs-human` label, and publication leaves the PR open for a reviewer to merge.

Discovery skips merge-check for identified removed PRs on both new and update routes, including Issues with an unknown MAIN file ID. It can still queue an initial candidate when there is no open PR.

Update publication, deferred merge-check and private-fix publication share one final guard. After the other eligibility checks, it rereads the PR through GitHub and skips when the current body carries a `removedRoute` line or the PR carries `needs-human`. The same recognizer covers case variations, Markdown lists, quotes and code wrappers at first publication and during reissue. Malformed receipts still require human review. It then reads `README.md` from main via the GitHub Contents API and applies the shared C1 query. Any entry in the removed section, including an active/removed duplicate, requires human merge. Read or format failures skip that merge attempt and leave labels untouched. The private-fix publisher adds `needs-human` only after confirming receipt or README evidence.

Both publishers reread the existing PR before pushing to confirm its receipt lines and `needs-human` label can be preserved. If this preflight fails, the remote branch head stays unchanged. Before replacing the PR body after a successful push, they reread the PR again and retain any newly observed receipt lines verbatim. If the second check fails, they leave the existing PR body intact.

GitHub only protects the expected head SHA at the merge API. There is a short window between the guard read and the merge call. A receipt added or a README change made during that window may not be reflected in the check.

Run the contract fixture suite with `python -m unittest scripts.mod_update_orchestrate.tests.test_removed_route -v`. It uses real temporary Git history and file trees with offline substitutes for Drive, the Skill/runtime boundary and PR publication. Run the existing watch, orchestrate and localization lint suites for broader runtime coverage.

Local runs without LuaJIT may set `DARKTIDE_ALLOW_NO_LUAJIT=1`, matching the existing explicit opt-out. LuaJIT-dependent assertions are retained and run normally whenever the tool is present; the added guards do not opt CI out. `SKILL_ROOT` is required for the existing full Skill integration tests. The offline removed-route fixture tests continue to run without either tool.
