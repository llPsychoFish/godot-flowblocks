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
