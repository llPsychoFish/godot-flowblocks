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
