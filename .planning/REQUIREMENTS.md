# Requirements: FlowBlocks

**Defined:** 2026-12-17
**Updated:** 2026-12-18
**Core Value:** Convert supported GDScript into correct visual blocks while preserving unsupported or ambiguous code as raw blocks. Never change GDScript behavior to make a block graph look complete.

## v1 Requirements

### Phase 4D

- [ ] **Phase 4D-01**: Supported GDScript statements and expressions map to the correct existing FlowBlocks visual blocks.
- [ ] **Phase 4D-02**: Unsupported, ambiguous, or partially matched GDScript maps to a raw-code block. No partial or best-effort conversion is allowed.
- [ ] **Phase 4D-03**: Raw-code blocks preserve their source text, comments, blank lines, and execution order.
- [ ] **Phase 4D-04**: Generated scripts without raw or preserved content remain byte-identical.
- [ ] **Phase 4D-05**: Each task has automated tests; tasks that affect editor behavior also have a manual editor check.
- [ ] **Phase 4D-06**: One managed function body converts with mixed supported statements, unsupported statements, comments, blank lines, and a compound statement with an unsupported child. Regeneration keeps every source item, keeps order, and passes GDScript validation.

## Conversion Scope

- Convert one managed function body at a time.
- Do not convert headers, wrappers, declarations, or unrelated functions.
- Match only the initial supported template set. Expand it only when tests prove reliable conversion.

## Ambiguity and Preservation Policy

A statement converts to visual blocks only when all of these conditions hold:

1. Exactly one template matches the complete statement.
2. Every embedded expression matches a supported value template or an allowed literal/identifier form.
3. The block's generated code has the same code token sequence as the source statement, excluding whitespace and comments.
4. For a compound statement, the header, every branch, and every child statement convert, and the compound has no internal comments or blank lines.
5. The source coverage check represents every code token, comment, and blank-line span exactly once.

If any condition fails, the whole statement or compound statement becomes one raw-code block with exact source text. A compound statement never contains mixed converted and raw children.

## Comments and Blank Lines

- Standalone comments become raw-code blocks.
- Consecutive comments and blank lines may group into one raw-code block.
- Inline comments force the entire affected statement to raw code.
- Comments inside an unsupported compound statement remain inside its raw block.
- Blank lines must not disappear.

## Out of Scope

| Feature | Reason |
|---------|--------|
| Phase 4E synchronization UI | Deferred to Phase 4E |
| Automatic file watching | Out of scope for Phase 4D |
| New block types not in the current catalog | Phase 4D must reuse existing blocks |
| Arbitrary GDScript rewriting | Only exact supported templates map; everything else stays raw |
| Partial conversion inside a compound statement | Preserves execution order and avoids semantic drift |
| Best-effort or closest-match conversion | Ambiguous source must stay raw |
| Whole generated file conversion | Phase 4B splitter and Phase 4C preservation already own these regions |

## Traceability

| Requirement | Phase | Plan Task | Status |
|-------------|-------|-----------|--------|
| Phase 4D-01 | Phase 4D | Task 1, Task 2 | Pending |
| Phase 4D-02 | Phase 4D | Task 3 | Pending |
| Phase 4D-03 | Phase 4D | Task 3, Task 4 | Pending |
| Phase 4D-04 | Phase 4D | Task 4, Task 5 | Pending |
| Phase 4D-05 | Phase 4D | Task 5 | Pending |
| Phase 4D-06 | Phase 4D | Task 4, Task 5 | Pending |
