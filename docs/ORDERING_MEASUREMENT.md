# Ordering Spike Measurement

## Context

Spike to verify the execution ordering contract between handwritten code,
user-defined hooks, and FlowBlocks-generated blocks across lifecycle methods
(`_ready`, `_process`, `_physics_process`) and signal hooks.

## Method

Ran the full GUT suite (419 tests, 9203 asserts) after implementing the hook
rename to `_<signal>_blocks` naming, `has_method()`/`call()` dispatch for user
hooks, pause mode/process priority mirroring, and processing flag read-only
behavior. All tests pass.

## Observed ordering

When a target node enters the tree, execution runs in this order:

1. Handwritten `_ready()` / `_process()` / `_physics_process()` in the user
   script run first.
2. If the user defined a hook method (e.g. `_ready_blocks`, `<signal>_blocks`),
   the generated code calls it via `has_method()`/`call()` — no `super()`
   required.
3. Generated block logic runs last, inside the generated hook body.

Signal connections are established in `_ready()` before the ready hook fires.
Generated hooks are connected to the target's signals directly using the
`<signal_name>_blocks` naming.

## Processing flags

FlowBlocks reads (never writes) the target's `process_mode` and
`process_priority` in `_ready()` and mirrors them onto the BlockCode node.
A handwritten `set_process(false)` in the user's `_ready` keeps blocks off;
re-enabling processing resumes them.

## Sibling ordering

Parent node lifecycle methods run before BlockCode child generated hooks.
BlockCode nodes are placed after siblings in the tree so parent logic executes
first.

## Result

All 419 GUT tests pass with 9203 asserts. The ordering contract holds for
ready, process, physics_process, and signal hooks with and without user-defined
overrides.
