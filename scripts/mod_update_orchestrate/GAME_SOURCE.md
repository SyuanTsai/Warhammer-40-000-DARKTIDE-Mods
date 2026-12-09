# Localization proof mode: off first, pinned game source as a whole-proof fallback

`Localization.generate` builds the workset with the Skill's `New-LocalizationWorkset`.
The Skill has two complete execution-proof modes:

- **off** (no `-GameSourceRoot`): the mode every MOD on main used before the pinned game
  source existed.
- **pinned** (`-GameSourceRoot <verified sparse checkout>`): the driver preloads the pinned
  game files, so `executionProof.gameSource.files` is never empty and the Skill applies its
  stricter game-source comparison (construction rows; every non-literal value must be
  proven) to the whole document.

Pinned mode is required by MODs whose localization reads game data (Numeric UI 14,
Markers 447). Applied to every MOD it blocks MODs that the off proof accepts: Loadout
Monitor 160 builds `mod_description` with a local helper (`Localize` + `string.format`),
which the off proof accepts and pinned mode reports as `execution_static_mismatch`.

## Rules

1. **Off first.** The off proof always runs first, with no `-GameSourceRoot`. For a MOD
   that is ready off (every MOD ready on main today) the invocation and output are the
   same as before this change.
2. **Fallback only after a safe technical block.** A second, pinned run happens only when
   all of these hold:
   - the off outcome is `technical-block` (never `needs-human-decision`, `ready`,
     `automation-excluded` or a failed run);
   - no off blocker `code` or `detailCode` reports an OLD zh-TW overwrite, loss or
     unproven survival (`zh_tw`/`zh-tw`, `survival`, `preserv`,
     `localization_key_no_longer_unit`, `new_key_set_unproven`);
   - the pinned game source passes `resolve_game_source_root` (every pinned file's SHA-256
     matches the Skill's `game-source-pin.json`; no links or reparse points).
3. **One mode per result.** The off workset is set aside and the pinned run starts fresh.
   The pinned result is used whole, and only when it is `ready` and its workset records
   loaded game files on both OLD and NEW. Otherwise (blocked, failed run, or no
   game-source evidence) the pinned workset is discarded and the first (off) result and
   workset are reported unchanged. Units or fields are never combined across modes.
4. **Record.** `review-artifacts/proof-mode.json` (also logged) records `gameSourceMode`
   (`off` or `pinned`), `reason` (`off-ready`, `off-not-blocked`, `off-human-decision`,
   `off-old-zh-tw-at-risk`, `game-source-unset`, `game-source-unverified`,
   `pinned-not-ready`, `off-technical-block-pinned-ready`), `firstOutcome` and
   `firstBlockers` (the off blocker codes).
5. **Replay.** Apply and Receipt (ordinary and terminology) re-run in the recorded mode,
   taken from the in-memory record, never from the workset. Each call blocks when the
   record file differs from the in-memory record, when the workset's game-source evidence
   does not match the recorded mode, or when a pinned replay has no verified root. The
   Skill itself recomputes the execution proof in that mode and blocks on any difference.
6. Before `generate`, a verified root is passed as before (no recorded mode yet).

## Tests

`tests/test_game_source.py` `ProofModeTests`:

- UnitT40 (Loadout type): off ready → one off run; Apply replays off.
- UnitT41 (Numeric type): off technical block, pinned ready → whole pinned workset; the
  record keeps the first outcome and blockers; Apply replays pinned.
- UnitT42: human decision → no pinned run.
- UnitT43: OLD zh-TW blocker in `code` or in `detailCode` → no pinned run.
- UnitT44: pin verification fails, or no root configured → no pinned run.
- UnitT45: pinned blocked, pinned run fails, or pinned ready without game-source evidence →
  the first result and workset are reported unchanged.
- UnitT46: record or workset evidence changed before Apply → blocked.
- UnitT47: pinned replay after the root stops verifying → blocked.
- UnitT48: failed (non-block) off status → generic error, no pinned run.

Mutation tests (each fails at least one test above): retry a human decision; ignore the
OLD zh-TW check; check `code` only; skip pin verification; accept a non-ready pinned
result; skip the evidence check; let a pinned failure propagate; skip restoring the first
result; skip the record comparison; skip the workset evidence comparison; replay pinned
without a verified root; run the first proof in a derived mode; skip writing the record.
