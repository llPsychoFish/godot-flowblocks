# Progress

## Baseline (dev @ 516c6bb)

- Fresh import: not yet re-run in this session.
- Full suite: `godot --path . --headless -s addons/gut/gut_cmdln.gd -gexit`
  - Scripts: 33, Tests: 419, Passing: 419, Asserts: 9203, Warnings: 2
  - Note: `tests/test_coexistence_step2.gd` was ignored by GUT because it used
    Godot 3 constants (`PAUSE_MODE_ALWAYS` / `PAUSE_MODE_WHEN_PAUSED`) and failed
    to parse. It is fixed and included as part of M0.
- Working tree had pre-existing untracked `.uid`/`.import` files and modified GUT
  font `.import` files from Godot 4.4 import.

## M0 — Format v2

Status: done.

- `FORMAT_VERSION = 2`. New generated scripts have no `super.` and no lifecycle
  overrides; they expose `_ready_blocks`, `_process_blocks`,
  `_physics_process_blocks`, and `_<signal>_blocks`. Each lifecycle hook calls
  the user's `_flowblocks_on_*` hook through `has_method()`/`call()`.
- `BlockCode` drives the v2 hooks: connects signals, defers `_ready_blocks` so
  the user's `_ready()` runs first, mirrors process mode/priority, and gates
  `_process_blocks`/`_physics_process_blocks` on the parent's processing flag.
- v1 files still parse, load, and run once; the BlockCode v2 driver stays inert
  for v1/legacy chains. The frozen adoption path keeps emitting v1.
- Updated generator, identity/header support, collision checker, and applier
  version preservation. Adapted coexistence/step2/bug/sync tests to v2.
- Added separate-process tests (saved scene loaded in a fresh Godot process):
  base method added later, base method removed later, and
  `USER_EXTENDS_GENERATED`.

Proving runs:
- Fresh import: `rm -rf .godot && godot --headless --import` -> exit 0.
- Full suite: `godot --path . --headless -s addons/gut/gut_cmdln.gd -gexit`
  - Scripts: 35, Tests: 436, Passing: 436, Asserts: 9352
- Separate-process scenarios:
  `godot --path . --headless -s addons/gut/gut_cmdln.gd -gexit -gselect=coexistence_separate_process`
  - `3/3 passed`, `37` asserts:
    - `test_separate_process_base_method_added_later` -> `["USER", "BLOCK"]`
    - `test_separate_process_base_method_removed_later` -> `["BLOCK"]`
    - `test_separate_process_user_extends_generated` -> `["USER", "BLOCK"]`
- Coexistence bug suite: `-gselect=coexistence_bugs` -> `25/25 passed`,
  `153` asserts.
- Coexistence step2 suite: `-gselect=coexistence_step2` -> `10/10 passed`,
  `74` asserts.

## M1 — Sync from GDScript applies

Status: done.

- Added `ScriptSyncWorkflow.apply_sync()` (read-only preview) and
  `apply_sync_commit()` (one UndoRedo step). It reuses the existing prepare,
  converter, matcher, source coverage, raw-code block, generated file store and
  `ScriptCoexistenceApplier` commit pipeline.
- Managed hooks map back to blocks: `_ready_blocks` -> ready,
  `_process_blocks` -> process, `_physics_process_blocks` -> physics_process,
  `_<signal>_blocks` -> signal entry, custom functions -> define_method. Hook
  user-dispatch prelude lines are stripped before conversion; `pass`-only hooks
  become empty; raw-code nodes keep exact text and regenerate byte-identically.
- Refuses conflict, visual-only pending, no managed functions, syntax errors,
  coverage failures, and unmanaged top-level regions (named from region lines).
- Apply writes the edited generated file through the store backup path,
  refreshes baselines and returns a backup path. Undo restores block data, file
  contents, script attachment and baselines.
- UI: Sync preview shows `"N blocks recognized, M kept as raw code, K problems"`
  with Apply/Cancel; canvas refreshes after apply; hand-edited indicator is
  shown on the panel and Sync button tooltip; status line and Open my script /
  Open generated script buttons were added (M2 item 5).

Tests: `tests/test_sync_apply.gd` (8 tests): byte-identical round trip, one-line
edit changes only that block, raw `match` statement exact round trip, undo
restores blocks and file, handwritten base bytes unchanged, backup exists,
refuses syntax errors, refuses unmanaged top-level members, plus preview message
and edited indicator. Proving run: `-gselect=sync_apply` -> `8/8 passed`.
Full suite after M1 core: Scripts 36, Tests 443, Passing 443, Asserts 9436.

## M2 — Attach to an existing script

Status: done (items 1-6); editor GUI interactions remain NEEDS-MANUAL.

### UI path trace (Add FlowBlocks -> first edit -> commit -> reload)

Path: `block_canvas._on_add_block_code_button_pressed` -> `main_panel._on_block_canvas_add_block_code`
-> adds `BlockCode` child (v2 default block script) -> `switch_block_code_node`
-> `block_script.initialize()` -> canvas loads AST from serialization trees ->
picker drag -> `main_panel` save/commit path -> `ScriptCoexistenceApplier` planner
(DIRECT / VISUAL_ON_TOP / USER_EXTENDS_GENERATED / LEGACY) -> generation,
validation, collision check, store write with backup/confirmation -> script
attachment + property restore -> `block_script.update_from_ast_list` -> reload
from scene/canvas.

Conditions found that disable or break attaching to an existing script:

- Unsaved scene (`scene_file_path == ""`): planner warned, but the user could
  start editing before saving and lose work; now refused up front with a clear
  save-first message.
- Built-in script (`script.resource_path == ""`): generated script cannot
  extend a path; planner/validation failed without a direct explanation; now
  refused up front with a clear "save the script to a .gd file first" message.
- User script with a syntax error: validation failed later during commit; now
  preflight compiles a probe copy and refuses with a clear message naming the
  file.
- `@tool` scripts: work; generated script runs in non-editor runtime and user
  `_ready` guard keeps tool code quiet in the editor.
- `extends "res://other.gd"` chains: work; base methods/signals are collected
  across the chain.
- `class_name`: work; generated script extends by path, class still compiles.
- Exports: preserved across script attachment by `_snapshot_script_properties`
  / `_restore_script_properties`.
- Inner classes: work; generated script extends the path and can compile.
- Member collisions: checker refused save but the panel showed the raw technical
  message; now collision errors are shown as "Your script already defines
  '<name>'. Rename the block variable or method."
- Panel affordances: no attach explanation, no attached status, no Open my
  script / Open generated script buttons; all added.
- Legacy version-0 scripts still use the legacy runtime path and are not
  migrated automatically (by design; recorded in DECISIONS_LOG).

Tests: `tests/test_attach_existing.gd` (11 tests): built-in refusal, unsaved
scene refusal, attach info message names user file and generated path, syntax
error refusal, collision message humanized, status line, class_name + exports
fresh-process with user `_ready`, `@tool` works or refuses clearly, extends path
chain, inner class, user `_ready` + `_physics_process` still run in a fresh
process; user script bytes asserted unchanged in all commit cases.
Proving run: `-gselect=attach_existing` -> `11/11 passed` (104 asserts).
Full suite after M2: Scripts 37, Tests 455, Passing 455, Asserts 9547.

## M3 — Handwritten code triggers blocks

Status: done.

- Added script-declared signal entry block definitions to
  `BlockScriptSerialization` by walking `get_script_signal_list()` across the
  target script's base chain. They appear in the picker under
  `Communication | Methods` as `when <signal> is emitted` and are deduplicated
  against catalog native signal blocks.
- v2 generation already emitted `<signal>_blocks(<args>)` using the script
  signal metadata and `_flowblocks_connect_signals()`; verified against a user
  script signal in a fresh process.
- Block-defined functions via `define_method` are normal inherited methods and
  callable from handwritten code with `has_method()`/`call()`.
- Added `docs/USAGE.md` section with handwritten `jumped.emit()` signal-to-block
  and `call("play_jump_sound")` examples.

Tests: `tests/test_handwritten_to_blocks.gd` (2 tests): picker lists user
`jumped` and `landed` signal blocks; fresh process calls user `jump()` after
ready, which emits `jumped`, the generated `_jumped_blocks(value)` handler logs
the argument, and `play_jump_sound` is called from user `_ready` through
`has_method()`/`call()`; user bytes unchanged. Proving run:
`-gselect=handwritten_to_blocks` -> `2/2 passed` (35 asserts).
Full suite after M3: Scripts 38, Tests 457, Passing 457, Asserts 9582.

## M4 — Polish and report

Status: done for docs, manual-test marking and final verification. Optional
scene-dock warning ("generated script attached but no BlockCode child") was
not implemented (kept out to avoid editor-GUI side effects); it stays in
`MANUAL_TESTS.md` item 13 as a known gap.

- Updated `README.md` and `docs/USAGE.md` to describe format v2 hooks, sync from
  GDScript, attach guards/messages, Open buttons/status line, and handwritten
  signal/method interop; removed stale "not implemented" wording.
- Filled `MANUAL_TESTS.md` result column: all 16 editor checks are
  `NEEDS-MANUAL` with exact steps and notes on the automated API coverage.

### Final verification (fresh import, full suite, separate-process scenarios)

Fresh import:
```
$ rm -rf .godot && godot --headless --import
IMPORT_EXIT=0
WARNING: ObjectDB instances leaked at exit (run with --verbose for details).
ERROR: 2 resources still in use at exit (run with --verbose for details).
```
(Import exits 0; the exit-time leak warnings are the project's pre-existing
headless import behavior.)

Full suite:
```
$ godot --path . --headless -s addons/gut/gut_cmdln.gd -gexit
SUITE_EXIT=0
---- Totals ----
Scripts           38
Tests             457
  Passing         457
Asserts           9582
Time              91.847s
---- All tests passed! ----
```

Three separate-process scenarios (`-gselect=coexistence_separate_process` runs
each in a fresh headless Godot process loading the saved scene and generated
script from disk):
```
$ godot --path . --headless -s addons/gut/gut_cmdln.gd -gexit -gselect=coexistence_separate_process
* test_separate_process_base_method_added_later
* test_separate_process_base_method_removed_later
* test_separate_process_user_extends_generated
3/3 passed.
Tests             3
  Passing         3
Asserts           37
---- All tests passed! ----
```

Not done / known gaps:
- All 16 `MANUAL_TESTS.md` editor checks are NEEDS-MANUAL (no editor GUI was
  operated).
- Optional scene-dock warning was not implemented.
- Legacy version-0 automatic migration is still not active; v0 scenes keep the
  legacy runtime path.
- Exported-game checks and Godot 4.6 Windows verification are not done.
