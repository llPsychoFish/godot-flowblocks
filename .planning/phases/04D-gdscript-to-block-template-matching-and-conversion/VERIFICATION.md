# VERIFICATION.md

## Verification approach

- Use the GSD plan structure verifier.
- Use GSD reference, consistency, roadmap, decision-coverage, and gap checks.
- Use focused GUT tests once implementation begins.
- Use a manual editor check only for existing Phase 4C regression behavior.
- Confirm that projects without raw or preserved content still generate byte-identical scripts.
- Run the central mixed-body acceptance test and GDScript validation.
- Run Move with Keys sequence tests and parser-error contract tests.

## Pre-checks

- `.planning/ROADMAP.md` contains the Phase 4D entry, requirements, and the `04-01-PLAN.md` plan reference.
- `.planning/phases/04D-gdscript-to-block-template-matching-and-conversion/` contains `CONTEXT.md`, `RESEARCH.md`, `04-01-PLAN.md`, and `VERIFICATION.md`.
- No source-code files are changed during planning.
- Phase 4B and Phase 4C behavior is not changed.
- CONTEXT.md decisions D-01 through D-13 are covered by the plan.

## Planning gate results (2026-12-18)

Run from the repository root with `export PATH=/home/psychofsih/.claude/gsd-core/bin:$PATH`.

| Check | Result |
|-------|--------|
| `gsd_run verify plan-structure .../04-01-PLAN.md` | Pass. `valid: true`, 5 tasks, 0 errors, 0 warnings. |
| `gsd_run verify references .../04-01-PLAN.md` | Pass. All 10 references exist. |
| `gsd_run validate consistency` | Pass. 0 errors, 0 warnings. |
| `gsd_run roadmap validate` | Pass. 0 warnings. |
| `gsd_run phase list-plans 4D` | Pass. Finds `04-01-PLAN.md` in the `04D-...` phase directory. |
| `gsd_run check verify-command-paths --dir ...` | Pass. No unresolved commands. |
| `gsd_run check decision-coverage-plan <phase-dir> <context-path>` | Pass. All 13 trackable decisions are covered by the plan. |
| `gsd_run check gap-analysis-plan-post <phase-dir>` | Pass. All 13 decisions covered, 0 uncovered. |
| `gsd_run verify schema-drift 4D` | Pass. No drift detected. |
| `gsd_run verify context-drift 4D` | Skipped. Tool looks for `*-CONTEXT.md` and this phase uses `CONTEXT.md`. |
| `gsd_run verify phase-completeness 4D` | Reports `Plans without summaries: 04-01-PLAN.md`. Expected before execution, not a planning blocker. |
| `gsd_run verify artifacts .../04-01-PLAN.md` | Reports the 5 planned implementation files as missing. Expected before execution, not a planning blocker. |
| `gsd_run verify key-links .../04-01-PLAN.md` | Pass with 5 pending links to planned files. Expected before execution. |
| `gsd_run validate health` | Warnings: W005 for the `04D-...` directory name shape, W008 and W016 for optional config keys. Info: I001 plan without summary. |

## Move with Keys sequence tests

- Exact eight-line sequence becomes one `characterbody2d_move` block with four key bindings and speed.
- Missing key line keeps the whole candidate window raw.
- Extra statement inside the window keeps the whole window raw.
- Inserted comment or blank line breaks contiguity and keeps the whole window raw.
- Changed variable name or changed key expression keeps the window raw.
- Statements before and after the window stay independent.
- A failed window never converts `move_and_slide()` on its own.

## Parser-error contract test

A tokenizer or parser error for the requested function body returns an error result with the original function-body source and zero AST nodes. No partial conversion is returned.

## Testing boundaries

- Automated Phase 4D tests prove matching, raw fallback, source coverage, ordering, serialization, regeneration, GDScript validation, Move with Keys sequence handling, and parser-error behavior.
- The manual editor check is a Phase 4C regression check. Build its workspace through existing Phase 4C serialization and raw-block paths.
- Do not imply that the editor can import Phase 4D conversion results. No editor integration exists in Phase 4D.

## Central acceptance test

One managed function body must contain:

1. Supported visual statements.
2. Unsupported statements.
3. Standalone comments.
4. Blank lines.
5. A compound statement with an unsupported child.

Convert it, generate again, and verify:

- Supported statements become the correct existing visual blocks.
- Unsupported statements remain raw.
- The compound statement is one raw block with no converted children.
- Original execution order is unchanged.
- Comments and blank lines remain represented.
- Source coverage is complete and no source content disappears.
- The generated result passes GDScript validation.

## Expected implementation results

- Each initial catalog template has a positive test and a negative near-miss test.
- Ambiguous, unsupported, partial, and inline-comment cases return exact raw fallback.
- A compound statement never contains mixed converted and raw children.
- Token round-trip mismatch rejects the match.
- Source coverage detects missing comments or blank-line spans.
- Move with Keys matches only the exact complete eight-line sequence.
- Parser and tokenizer errors return the deterministic error result.
- Converter accepts only one managed function body.
- API-only conversion adds no Phase 4E UI, editor integration, or watcher.
- The full GUT suite passes.
- The separate manual Phase 4C regression check passes.

## Known blockers

- None for planning.
- Implementation awaits final plan review and approval.
