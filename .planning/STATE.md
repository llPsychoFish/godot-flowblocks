# STATE.md

## Project Reference

See: .planning/PROJECT.md

**Core value:** Convert supported GDScript into correct visual blocks while preserving unsupported or ambiguous code as raw blocks. Never change GDScript behavior to make a block graph look complete.

**Current focus:** Phase 4D implementation is complete on the `dev` branch and ready for implementation-approval review. Tasks 1 through 4 (catalog, matcher, converter, and conversion tests) are implemented and tested.

**Phase directory:** `.planning/phases/04D-gdscript-to-block-template-matching-and-conversion/`

**Plan:** `04-01-PLAN.md` (1 plan, 5 sequential tasks)

## Roadmap Evolution

- Phase 4D added: GDScript-to-block template matching and conversion

## Status

- Planning documents exist: PROJECT, REQUIREMENTS, ROADMAP, STATE, CONTEXT, RESEARCH, VERIFICATION, and `04-01-PLAN.md`.
- Decisions D-08 through D-13 resolve the conversion entry point, comment and blank-line handling, source coverage, the initial template set, Move with Keys sequence matching, and the testing boundary.
- Decision D-07 defines the deterministic parser error contract.
- The planning commits are on `dev`.
- Phase 4D implementation files exist on `dev`: `block_template_catalog.gd`, `gdscript_block_matcher.gd`, `gdscript_to_block_converter.gd`, plus `tests/test_phase4d_conversion.gd` and `tests/test_gdscript_block_matcher.gd`.
- Phase 4D is API-only; no editor UI, synchronization UI, or file watching was added.
- The focused Task 4 and Phase 4C tests pass, and the full GUT suite passes (244 tests).

## Next Step

Awaiting implementation-approval review of Task 4. Do not start Task 5 until Task 4 is reviewed and approved.
