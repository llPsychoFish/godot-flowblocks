# VERIFICATION.md

## Verification approach

- Use the GSD plan structure verifier.
- Use GSD reference, consistency, roadmap, decision-coverage, and gap checks.
- Use focused GUT tests once implementation begins.
- Use a manual editor check for editor and workspace behavior.
- Confirm that projects without raw or preserved content still generate byte-identical scripts.
- Run the central mixed-body acceptance test and GDScript validation.

## Pre-checks

- `.planning/ROADMAP.md` contains the Phase 4D entry, requirements, and the `04-01-PLAN.md` plan reference.
- `.planning/phases/04D-gdscript-to-block-template-matching-and-conversion/` contains `CONTEXT.md`, `RESEARCH.md`, `04-01-PLAN.md`, and `VERIFICATION.md`.
- No source-code files are changed during planning.
- Phase 4B and Phase 4C behavior is not changed.
- CONTEXT.md decisions D-01 through D-11 are covered by the plan.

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
| `gsd_run check decision-coverage-plan <phase-dir> <context-path>` | Pass. All 11 trackable decisions are covered by the plan. |
| `gsd_run check gap-analysis-plan-post <phase-dir>` | Pass. All 11 decisions covered, 0 uncovered. |
| `gsd_run verify schema-drift 4D` | Pass. No drift detected. |
| `gsd_run verify context-drift 4D` | Skipped. Tool looks for `*-CONTEXT.md` and this phase uses `CONTEXT.md`. |
| `gsd_run verify phase-completeness 4D` | Reports `Plans without summaries: 04-01-PLAN.md`. Expected before execution, not a planning blocker. |
| `gsd_run verify artifacts .../04-01-PLAN.md` | Reports the 5 planned implementation files as missing. Expected before execution, not a planning blocker. |
| `gsd_run verify key-links .../04-01-PLAN.md` | Pass with 5 pending links to planned files. Expected before execution. |
| `gsd_run validate health` | Warnings: W005 for the `04D-...` directory name shape, W008 and W016 for optional config keys. Info: I001 plan without summary. |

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
- Ambiguous, unsupported, partial, inline-comment, and parser-error cases return exact raw fallback.
- A compound statement never contains mixed converted and raw children.
- Token round-trip mismatch rejects the match.
- Source coverage detects missing comments or blank-line spans.
- Converter accepts only one managed function body.
- API-only conversion adds no Phase 4E UI or watcher.
- The full GUT suite passes.
- The manual editor check passes.

## Known blockers

- None for planning.
- Implementation awaits final plan review and approval.
