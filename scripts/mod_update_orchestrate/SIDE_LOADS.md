# Localization side-load staging contract

`Localization.generate` (`localization.py`) copies the NEW localization file into the
staging MOD root that `New-LocalizationWorkset -StagingModPath` reads. It also stages
other NEW Lua files as **read-only side-load inputs**. Only the localization file is ever
written back; staged side loads are never installed or committed from staging.

## What is staged

Let `D` be the localization file's directory and `M` the MOD directory name (the last
segment of the MOD path).

1. **Same directory (unchanged).** Every `.lua` file directly in `D`. The Skill binds
   same-directory files by name, and its locale-sidecar absence check
   (`Test-LocalizationWorksetStagedSidecarAbsent`) inspects the staging root, so a
   same-directory `_localization_zh-tw.lua` must be staged.
2. **Below `D`, only when referenced.** Only when `M` matches `[A-Za-z0-9_-]+` and the
   localization file is `scripts/mods/<dir>/<name>.lua` (the only layout for which the
   Skill binds side loads). A file strictly below `D` is then staged only when the
   localization file contains the call `mod:io_dofile(<one string literal>)` and the decoded
   target passes all of:
   - the first segment equals `M` (DMF resolves `io_dofile` against the mods root, so an
     absolute path, a drive-qualified path or another MOD's root never matches);
   - every later segment matches `[A-Za-z0-9_-]+` (no `.`, `..`, empty or backslash segments);
   - the remaining path starts with all segments of `D` and has at least one more directory
     segment plus a file name (strictly below `D`; siblings, parents, `D` itself and
     same-name prefix directories such as `<dir>Other` are excluded);
   - `<remaining path>.lua` exists byte-for-byte as a key of the NEW tree.
3. **Nothing else.** Unreferenced nested files, non-Lua files and files outside `D` are not
   staged. A reference that fails any rule above is ignored here and stays unbound in the
   Skill, which then blocks the document (fail-closed).

Call targets are found by `lua_targets.py`, a port of the Skill's tokenizer and string
decoder (`Get-LuaTokens`, `ConvertFrom-LuaKeyString`, `Get-IoDofileLiteralTargets` in
`LuaLocalizationScanner.psm1`): comments are skipped, short strings decode every Lua escape,
long brackets are strings, identifiers may contain any non-ASCII character
(`\u0080`-`\U0010ffff`, matching the Skill's surrogate code units), and only
`mod : io_dofile ( <string> )` counts. Together with the
binding rules (`Get-LocalizationExecutionSideloads` / `Get-LocalizationExecutionNestedTargets`
in `LocalizationCoverage.psm1`), staging offers the Skill exactly the nested files it binds.

## Link members

`tree.read_tree` rejects the whole extracted MOD tree before anything is staged when the MOD
root is a link or junction (`BLOCKED：MOD 根目錄是連結或接合點`) or when any member, file or
directory, is a symbolic link or junction (`BLOCKED：MOD 樹含連結或接合點`). The Skill
additionally walks every staged side-load path component with reparse checks.

## Tests

- `tests/test_blocking.py`: UnitT15 (same directory only; an unreferenced nested file is not
  staged), UnitT17 (referenced nested files are staged, unreferenced ones are not), UnitT16
  (referenced siblings, parents and same-name prefix directories are not staged), UnitT18
  (`..`), UnitT19 (absolute path), UnitT21 (another MOD's root), UnitT22 (deep same-name
  prefix directory), UnitT23 (`D` itself), UnitT24 (commented call), UnitT25 (non-`mod`
  receiver), UnitT26 (long string, comment inside the call, escapes), UnitT27 (unsupported
  localization location), UnitT28 (unsupported MOD name), UnitT29 (a `0x…E` numeral before
  a comment: a sign continues a numeral only after its exponent letter, `p`/`P` for `0x`
  numerals and `e`/`E` otherwise), UnitT31 (an invalid escape before a non-ASCII digit yields
  no target and does not abort generation), UnitT32 (a non-BMP identifier ending in `mod` is
  one identifier, as in the Skill's UTF-16 scan and LuaJIT, so it is not the `mod` receiver).
- `tests/test_tree.py`: UnitT10 (regular members), UnitT20 (symlink file member), UnitT30
  (junction directory member).
