# Upstream MOD directory renames

The CLI and discovery continue to use `route=update`. Only a failed registered-directory lookup can enter the internal rename route. Admission requires one registry owner O with an existing directory, one safe archive entry under a different directory D, no case-insensitive D ownership in mods, hashes, overrides or README, and one static localization file in each tree. The new `.mod` must declare `new_mod("D", ...)` with all three DMF paths under `D/scripts/mods/D/`. Admission failures retain the original registered-directory lookup message.

The frozen Git tree at `mods/O` supplies OLD. The existing Skill receives O as the committed MOD path and the new localization staged at OLD's relative localization path. This bridges filenames while retaining the new source bytes and the existing workset's key-based OLD translation handling. Apply and Receipt still run normally. The verified result is installed at the new localization path under D. Every translated OLD key must exist in NEW; missing keys populate `droppedKeys` and block processing before the workset. OLD zh-TW values must also survive Apply unchanged. A `deleted_key` decision does not waive this stricter rename check.

The candidate writes D and completely removes O, including non-localization files and empty parents. It keeps the original `.hash` filename, updates its `repo_directory` and `mod` to D, and writes normal update metadata. It replaces exactly one O load-order token, preserving indentation, comment prefixes, trailing notes, line position and line endings. Zero or multiple occurrences block processing.

README changes are limited to the existing four update fields and the heading's display name from the current receipt's official `mod_name`. The title link, Chinese description, source notes, unrelated entries, BOM and mixed line endings remain byte-identical. The candidate compares exact expected README and load-order bytes after installation. Git and publication gates admit only D, O, the original hash, README and the load-order file. O must be absent. Cleanup restores both directories and records to the frozen base on success or failure.

PR bodies and logs include:

```text
renameRoute: {"from":"O","to":"D","modIdFrom":"old DMF id","modIdTo":"D","droppedKeys":[]}
```

If keys disappear, logs contain the same receipt with a nonempty `droppedKeys`, and no PR is published. Existing budget, workset decisions, LuaJIT, Apply, Receipt, lint, private-fix and publication checks remain mandatory.

Run `python -m unittest scripts.mod_update_orchestrate.tests.test_rename_route -v`. Fixtures use temporary Git repositories and ZIPs; Drive, external Skill/runtime execution and publication are offline substitutes. They do not touch real MOD data. Run the watch, orchestrate and localization-lint discovery suites for regression coverage without adding LuaJIT skip flags.
