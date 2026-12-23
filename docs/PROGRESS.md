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

Status: in progress.
