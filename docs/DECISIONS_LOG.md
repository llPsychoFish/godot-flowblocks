# Decisions Log

Conservative defaults chosen where the plan was silent (plan D6). Newest entries
at the bottom.

## Baseline (before M0)

- **D6-001 — Keep the existing two-file design (plan D1).** The handwritten
  script is never modified. The generated file extends it.
- **D6-002 — Round-trip only generated managed functions (plan D2).** Unmatched
  statements become raw-code blocks; no text is dropped.
- **D6-003 — Sync applies as one undoable action with preview and backup (plan D3).**
- **D6-004 — Handwritten code triggers blocks through signals and `call()` (plan D4).**
- **D6-005 — Finish format v2 before M1 (plan D5).**
- **D6-006 — Defaults over questions (plan D6).**

## M0 — Format v2

- **D6-007 — Keep format v1 readable and runnable.** `FORMAT_VERSION` becomes 2.
  `parse_header()` reports both v1 and v2 as supported; v1 files still load and
  run once through their existing lifecycle wrappers. New generated files are v2.
- **D6-008 — Freeze compatibility for adoption output.** `script_adoption/*` is
  frozen by the plan. Its writer calls the shared generator for adopted-base
  paths (`*_adopted_base.gd`). The generator keeps emitting v1 (with `super.`)
  only for that frozen adoption path so existing adoption tests and behavior are
  unchanged; normal generation emits v2.
- **D6-009 — v2 generated hooks are `_ready_blocks`, `_process_blocks`,
  `_physics_process_blocks`, and `_<signal>_blocks`.** They contain no `super.`
  and no lifecycle overrides (`_ready`, `_process`, `_physics_process`). Each
  lifecycle hook dispatches the user hook `_flowblocks_on_*` through
  `has_method()`/`call()` before running block logic.
- **D6-010 — BlockCode drives v2 hooks.** BlockCode `_ready` applies the
  generated script, mirrors process mode/priority, calls the parent's
  `_flowblocks_connect_signals()` if present, and defers the parent's
  `_ready_blocks()` so the user's `_ready()` still runs first. BlockCode
  `_process`/`_physics_process` call the parent's `_process_blocks`/
  `_physics_process_blocks` only when the parent's processing flag is enabled.
- **D6-011 — Processing flag caveat for targets without `_process`.** Godot
  reports `is_processing() == false` for an in-tree node with no `_process`
  method until `set_process(true)` is called. To let blocks run by default while
  still honoring a handwritten `set_process(false)` in the user's `_ready()`,
  BlockCode `_ready()` (which runs before the parent's `_ready()`) calls
  `set_process(true)`/`set_physics_process(true)` on the parent only when the
  parent lacks that lifecycle method and the generated script has the matching
  block hook. A user `_ready()` calling `set_process(false)` still wins. Caveat:
  a user calling `set_process(false)` in `_init()` before BlockCode exists is
  overridden; this is logged as a known edge.
- **D6-012 — v1 is never double-run.** BlockCode only drives v2 hooks when the
  generated script in the target's chain has header version 2. v1/legacy
  scripts keep their own lifecycle wrappers and BlockCode's v2 driver is inert.
- **D6-013 — Separate-process verification loads a saved fixture scene in a
  headless child process.** The test packs the target + BlockCode into a
  `.tscn` under `user://`, edits the handwritten base on disk afterwards, then
  starts a fresh Godot process that loads the scene and generated script from
  disk. This is the closest headless equivalent to reopening a project and
  avoids touching `res://` during tests.

## M1 — Sync from GDScript applies

- **D6-014 — `apply_sync` is read-only.** It runs the existing prepare/convert
  pipeline and builds a preview AST list without writing files or mutating the
  block script. `apply_sync_commit` performs the write through
  `commit_editor_with_undo` with `overwrite_user_modified=true`, so the edited
  generated file is backed up and undo restores serialization, file and script.
- **D6-015 — Sync only accepts format-v2 generated files and complete coverage.**
  Conflicting edits, visual-only pending changes, no managed functions, syntax
  errors, coverage failures, and unmanaged top-level regions are refused with
  named reasons. Unsupported statements become raw-code blocks; raw text keeps
  exact bytes by removing one trailing newline on import and restoring it on
  generation.
- **D6-016 — Hook prelude stripping.** Generated user-hook dispatch lines
  (`if has_method("_flowblocks_on_*"): call(...)`) are stripped before converting
  hook bodies and `pass`-only bodies become empty, so unedited hooks round-trip
  byte-identically.
- **D6-017 — Applier baselines refresh on every commit.** Normal `commit_editor`
  and `commit_editor_with_undo` now update `managed_function_baselines` (and
  undo restores them), so `prepare_sync` sees the current generated functions
  after any save.

## M2 — Attach to an existing script

- **D6-018 — Refuse unsaved scenes and built-in scripts up front.** `Add
  Block Code` runs a preflight. Unsaved scenes get a save-first message; built-in
  scripts get a "save the script to a .gd file first" message; user scripts with
  syntax errors are detected by compiling a probe copy and refused with a clear
  message. Built-in scripts are not auto-saved to a file because choosing a path
  and changing the node's script is too risky without the editor UI.
- **D6-019 — `@tool` scripts are accepted when they compile.** The generated
  script is not `@tool`; runtime behavior is unaffected and tests verify user
  script bytes stay unchanged. No conservative refusal was needed.
- **D6-020 — Collision errors are humanized in the panel.** The checker remains
  the source of truth; the panel maps collision codes with a symbol to "Your
  script already defines '<name>'. Rename the block variable or method."

## M3 — Handwritten code triggers blocks

- **D6-021 — Script signal blocks are generated dynamically per block script.**
  `BlockScriptSerialization` walks the parent script's base chain with
  `get_script_signal_list()` and adds entry definitions named
  `script_signal_<name>` in `Communication | Methods`, skipping signal names
  already covered by catalog entry blocks. No static `.tres` files are written.
- **D6-022 — Separate-process runner has an optional method-call argument.**
  Tests can pass a comma-separated method list after the scene node path; the
  runner calls each method on the target after initial frames and before
  reading `log`, which verifies the user's `jump()` -> `jumped.emit()` path in a
  fresh process.

## M4 — Polish and report

- **D6-023 — Optional scene-dock warning skipped.** It is marked optional by
  the plan and requires editor plugin/Scene dock integration that cannot be
  verified headlessly; it remains documented as a known gap in
  `MANUAL_TESTS.md` item 13.

## Review remediation

- **D6-024 — Planner ownership checks compare live and disk sources.** The
  lifecycle extraction planner verifies disk hashes with the existing identity
  helpers, compares attached generated and adopted-base source against disk
  with line-ending normalization, and rejects unsaved in-memory changes with
  distinct error codes. Scene and node provenance must match the recorded
  adoption context. An omitted scene-path argument skips only the scene-path
  comparison; the node path is always checked.
- **D6-025 — Lifecycle bridges are shared and cleanup is dependency-aware.**
  Compatible bridges are reused deterministically across extracted lifecycle
  functions, records keep every dependent function, ambiguous owned
  definitions fail safely, and cleanup refuses to remove a bridge while any
  extracted function still references it.
- **D6-026 — Script adoption remains experimental behind
  `flowblocks/experimental`.** The setting defaults to `false` and hides
  **Review Script Adoption**. The editor dialog stays read-only; lifecycle
  extraction is not a completed user feature.

## Undo and generated-script consistency

- **D6-027 — Undo of Sync restores the pre-Apply transaction, not a clean
  generated file.** If the saved generated file had manual edits before Apply,
  Ctrl+Z restores the old blocks and that hand-edited generated file. The
  edited-by-hand indicator returns because visual and generated states still
  differ. Redo restores the synced blocks and clean generated file. Manual code
  is never discarded to make the indicator disappear. Script loading reuses
  and reloads the cached script resource in place when possible, reducing risk
  to the editor Script Editor and scene resources during later saves.
