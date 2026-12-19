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
- [ ] **Phase 4D-05**: Each task has automated tests. Phase 4D API behavior is tested automatically; manual editor checks cover only existing Phase 4C regression behavior.
- [ ] **Phase 4D-06**: One managed function body converts with mixed supported statements, unsupported statements, comments, blank lines, and a compound statement with an unsupported child. Regeneration keeps every source item, keeps order, and passes GDScript validation.

## Conversion Scope

- Convert one managed function body at a time.
- Do not convert headers, wrappers, declarations, or unrelated functions.
- Match only the initial supported template set. Expand it only when tests prove reliable conversion.
- Phase 4D has no editor integration. The converter API is tested directly.

## Ambiguity and Preservation Policy

A statement converts to visual blocks only when all of these conditions hold:

1. Exactly one template matches the complete statement.
2. Every embedded expression matches a supported value template or an allowed literal/identifier form.
3. The block's generated code has the same code token sequence as the source statement, excluding whitespace and comments.
4. For a compound statement, the header, every branch, and every child statement convert, and the compound has no internal comments or blank lines.
5. The source coverage check represents every code token, comment, and blank-line span exactly once.
6. For a multiline template, the full exact sequence matches as one unit.

If any condition fails, the whole statement or compound statement becomes one raw-code block with exact source text. A compound statement never contains mixed converted and raw children.

## Multiline Template Rule

The Move with Keys template is one exact eight-line sequence:

1. `var dir = Vector2()`
2. `dir.x += float(Input.is_key_pressed(OS.find_keycode_from_string(str({right}))))`
3. `dir.x -= float(Input.is_key_pressed(OS.find_keycode_from_string(str({left}))))`
4. `dir.y += float(Input.is_key_pressed(OS.find_keycode_from_string(str({down}))))`
5. `dir.y -= float(Input.is_key_pressed(OS.find_keycode_from_string(str({up}))))`
6. `dir = dir.normalized()`
7. `velocity = dir*{speed}`
8. `move_and_slide()`

Matching rules:

- The sequence starts only at a statement node whose line matches line 1 exactly.
- The next seven sibling statement nodes must be contiguous at the same indentation.
- No comment or blank line may appear between the eight lines.
- Only the four key strings and the speed expression are bound parameters.
- An exact full match becomes one existing `characterbody2d_move` block node that owns all eight source lines.
- If a candidate starts at line 1 but cannot complete the exact eight-line sequence, keep every node in the scanned candidate window raw. Do not convert any line from that window on its own.
- Statements before and after the window stay independent and convert or stay raw by their own rules.
- Near matches with one missing key line, an extra statement inside the window, a changed line, or an inserted comment or blank line must be rejected as a whole.

## Comments and Blank Lines

- Standalone comments become raw-code blocks.
- Consecutive comments and blank lines may group into one raw-code block.
- Inline comments force the entire affected statement to raw code.
- Comments inside an unsupported compound statement remain inside its raw block.
- Blank lines must not disappear.

## Parser Error Contract

If the tokenizer or parser reports an error for the requested function body:

- The converter returns an error result that contains the original function-body source and no AST nodes.
- The converter never returns a partially converted function body.
- Tests verify this exact contract.

## Testing Boundaries

- Automated Phase 4D tests prove matching, raw fallback, source coverage, ordering, serialization, regeneration, and GDScript validation.
- Manual editor testing is a Phase 4C regression check only. It uses a workspace built through existing Phase 4C serialization and raw-block paths.
- Do not claim or imply that Phase 4D conversion results can be imported into the editor before that integration exists.

## Out of Scope

| Feature | Reason |
|---------|--------|
| Phase 4E synchronization UI | Deferred to Phase 4E |
| Automatic file watching | Out of scope for Phase 4D |
| Editor integration for Phase 4D conversion | Not part of the API-only Phase 4D scope |
| New block types not in the current catalog | Phase 4D must reuse existing blocks |
| Arbitrary GDScript rewriting | Only exact supported templates map; everything else stays raw |
| Partial conversion inside a compound statement | Preserves execution order and avoids semantic drift |
| Partial conversion of a failed multiline template | Prevents semantically different partial blocks |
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
