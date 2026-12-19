# Phase 4E Investigation Report: Explicit Script-to-Blocks Synchronization

## 1. Existing Architecture and Execution Flow

### 1.1 Visual-to-GDScript (existing direction)

The current flow is **blocks → GDScript** (visual graph is the source of truth):

1. **User edits blocks** on `BlockCanvas` (statement blocks, value blocks, raw-code blocks).
2. Block drops/modifications emit `block_dropped` / `block_modified` → `main_panel.save_script()`.
3. `save_script()` calls `block_canvas.generate_ast_list_from_current_window()` which walks `StatementBlock` children and calls `build_ast()` to produce `ASTList` (each entry: `BlockAST` + `canvas_position`).
4. `ScriptCoexistenceApplier.commit_editor_with_undo()`:
   - `generate_for_block_code()` → `Planner.plan_for_node()` → `Generator.generate_coexistence_script()` → `Validator.validate_result()` → `CollisionChecker.find_collisions()`.
   - `Store.write_validated()` writes the generated `.gd` file to `res://generated/flowblocks/`.
   - `_apply_editor_script()` attaches the script to the target node (DIRECT, VISUAL_ON_TOP, or USER_EXTENDS_GENERATED mode).
   - Wraps everything in an `UndoRedo` action using `BlockCode.apply_coexistence_transaction()` do/undo.
5. `BlockScriptSerialization.update_from_ast_list(ast_list)` refreshes `block_serialization_trees` from the AST list.
6. `block_script.generated_script`, `generated_script_path`, `generated_script_body_hash`, `version` are updated on the `BlockScriptSerialization` resource.

### 1.2 Godot editor integration

**`block_code_plugin.gd`** (`EditorPlugin`):
- Adds `main_panel` to the bottom panel via `add_control_to_bottom_panel()`.
- Watches `EditorInspector.edited_object_changed` to track the selected `BlockCode` node.
- Connects `tree_entered`, `tree_exited`, `property_list_changed` on the selected `BlockCode`.
- Connects `editor_inspector.property_edited`.
- Holds `undo_redo` (`EditorUndoRedoManager`), passed to `main_panel`.
- `script_window_requested(script)` opens a read-only popup showing generated script source (`script_window.gd` uses `EditorInterface.get_script_editor()` only for syntax highlighting, not for change detection).

**`block_code.gd`** (`BlockCode` node, `@tool`):
- Holds `block_script: BlockScriptSerialization` resource.
- `_enter_tree()` creates a default `BlockScriptSerialization` if none exists.
- `apply_coexistence_transaction(state, fallback_state)` — the undo/redo do/undo callback.
- `_update_parent_script()` — runtime path (game, not editor).

**`block_editor_context.gd`** (`BlockEditorContext` singleton):
- Holds `block_code_node`, exposes `block_script` and `parent_node` getters.
- Emits `changed` signal when selection changes.
- `main_panel`, `block_canvas`, `picker`, `title_bar` all connect to `changed`.

### 1.3 No script-change observation exists

There is **no code anywhere** in the addon that observes changes to GDScript source in the Godot Script Editor. No signal is connected to `ScriptEditor`, `TextEdit`, or `FileAccess` for monitoring external edits.

---

## 2. Relevant Files, Classes, Methods, and Signals

### 2.1 Editor integration

| File | Class | Key members |
|------|-------|-------------|
| `block_code_plugin.gd` | `EditorPlugin` | `_enter_tree()`, `script_window_requested(script)`, `_on_editor_inspector_edited_object_changed()`, `undo_redo` |
| `block_code.gd` | `BlockCode` | `block_script`, `apply_coexistence_transaction(state, fallback_state)`, `_update_parent_script()` |
| `block_editor_context.gd` | `BlockEditorContext` | `block_code_node`, `block_script`, `parent_node`, `changed` signal |
| `main_panel.gd` | `Control` | `save_script()`, `_handle_coexistence_save_result()`, `undo_redo` property |
| `block_canvas.gd` | `MarginContainer` | `generate_ast_list_from_current_window()`, `rebuild_ast_list()`, `build_ast(block)`, `generate_script_from_current_window()`, `block_dropped`, `block_modified` signals |
| `script_window.gd` | `Window` | Read-only script preview; uses `EditorInterface.get_script_editor()` for syntax highlighting only |

### 2.2 Script change detection

| File | Class | Key members |
|------|-------|-------------|
| `generated_script_identity.gd` | `GeneratedScriptIdentity` | `is_generated_source(source)`, `is_generated_script(script)`, `parse_header(source)`, `make_source(body, source_id)`, `compute_body_hash(body)`, `is_body_modified(source)`, `is_header_modified(source)`, `is_modified(source)`, `generated_path_for(scene_path, node_path)` |
| `generated_script_store.gd` | `GeneratedScriptStore` | `read(path)` → `{exists, source, is_generated, user_modified, source_id, ...}`, `write_validated(path, source, overwrite_user_modified, managed_root)`, `backup(path)`, `restore_previous(...)` |
| `managed_function_splitter.gd` | (RefCounted) | `split(source, options)` → `{header, ordered_segments, managed_functions, scaffolding_sections, unmanaged_regions, ...}`, `_classify_node(...)` |
| `source_coverage.gd` | `SourceCoverage` | `analyze(source, split_result)` → `{complete, errors, uncovered_tokens, reconstructed_exact, ...}` |
| `script_inheritance_planner.gd` | (RefCounted) | `plan_for_node(node, block_script, scene_path)` → `{mode, mode_name, extends_target, generated_script_path, user_script_path, source_id, ambiguous, errors, ...}`, `Mode {DIRECT, USER_EXTENDS_GENERATED, VISUAL_ON_TOP, LEGACY}` |
| `script_coexistence_applier.gd` | (RefCounted) | `commit_editor(...)`, `commit_editor_with_undo(...)`, `apply_editor_transaction_state(state, fallback_state)`, `generate_for_block_code(...)` |

### 2.3 Conversion (Phase 4C–4D, reusable for import)

| File | Class | Key members |
|------|-------|-------------|
| `gdscript_block_matcher.gd` | (RefCounted) | `match_body(body_source, context)`, `match_value(value_source, context)`, `StatementMatchResult`, `BodyMatchResult` |
| `gdscript_to_block_converter.gd` | (RefCounted) | `convert(body, context)` → `ConversionResult`, `_item_node(...)`, `_value_node(...)`, `_arguments_from_result(...)`, `_arguments_from_bindings(...)` |
| `gdscript_statement_parser.gd` | (RefCounted) | `parse(p_source)`, `reconstruct_source()`, `find_top_level_function(name)`, `StatementNode` (kind, tokens, code_tokens, start_offset, end_offset, is_compound, children, body_range()) |
| `gdscript_tokenizer.gd` | (RefCounted) | `tokenize(source)`, `Token` (type, text, start_offset, end_offset) |
| `block_script_serialization.gd` | `BlockScriptSerialization` | `update_from_ast_list(ast_list)`, `generate_ast_list()`, `_tree_to_ast(tree)`, `_block_from_ast_node(ast_node)`, `get_block_definition(name, arguments)`, `instantiate_block(definition)` |
| `block_ast.gd` | `BlockAST` / `ASTNode` / `ASTValueNode` | `root`, `data` (BlockDefinition), `children`, `arguments`, `raw_code`, `get_code(depth)` |
| `ast_list.gd` | `ASTList` | `array` (ASTPair{ast, canvas_position}), `append(ast, position)`, `get_top_level_nodes_of_type(type)` |

### 2.4 Transactions / undo-redo

| File | Class | Key members |
|------|-------|-------------|
| `script_coexistence_applier.gd` | `commit_editor_with_undo()` | Creates UndoRedo action; do = `apply_coexistence_transaction(new_state, old_state)`; undo = reverse |
| `script_coexistence_applier.gd` | `apply_editor_transaction_state(state, fallback_state)` | Applies file state (`_apply_transaction_file_state`) + script state (`_apply_transaction_script_state`); restores on failure |
| `script_coexistence_applier.gd` | `_make_transaction_state(...)` | Snapshots: target, block_script, path, source_id, file_exists, source, script_kind, script_path, properties, serialization, overwrite_user_modified |
| `script_coexistence_applier.gd` | `_snapshot_serialization(block_script)` | Captures `generated_script`, `generated_script_path`, `body_hash`, `base_path`, `block_serialization_trees`, `preserved_regions`, `version` |
| `block_code.gd` | `apply_coexistence_transaction(state, fallback_state)` | Calls `apply_editor_transaction_state(state, fallback_state)` |

### 2.5 Preservation / coexistence

| File | Class | Key members |
|------|-------|-------------|
| `preserved_code_region.gd` | `PreservedCodeRegion` (`@tool`, `class_name`) | `source`, `previous_section_id`, `next_section_id`, `order` |
| `script_section_layout.gd` | (RefCounted) | `merge_sections(sections, regions)`, `resolved_placements(section_ids, regions)`, `preferred_slot(region, section_ids)` |
| `managed_function_splitter.gd` | (RefCounted) | `split(source, options)` — classifies every top-level statement as header/scaffolding/managed_function/unmanaged/trivia |

---

## 3. What Can Be Reused

### 3.1 Transaction / undo-redo infrastructure (fully reusable)
- `commit_editor_with_undo()` creates UndoRedo actions with do/undo pairs via `apply_coexistence_transaction()`.
- `_make_transaction_state()` captures old/new state including script attachment, file content, properties, and serialization.
- `_apply_transaction_file_state()` writes/restores generated script files atomically.
- `_apply_transaction_script_state()` handles `set_script()` for DIRECT, USER_EXTENDS_GENERATED, and handwritten modes.
- `_restore_transaction_file_snapshot()` rolls back file writes on failure.
- **This entire pipeline can be reused for import** — just feed it different old_state/new_state derived from imported GDScript instead of from the visual graph.

### 3.2 Script change detection primitives (fully reusable)
- `Identity.is_body_modified(source)` / `is_header_modified(source)` / `is_modified(source)` — detects if a generated file was externally modified.
- `Store.read(path)` — returns `user_modified` flag (true when body/hash or header/hash don't match).
- `Identity.generated_path_for(scene_path, node_path)` — computes the generated script path and source_id from scene + node path.
- `SourceCoverage.analyze()` — verifies 100% source classification and exact reconstruction.
- `ManagedFunctionSplitter.split()` — classifies segments into managed/unmanaged/scaffolding.

### 3.3 Conversion pipeline (reusable for import)
- `gdscript_block_matcher.gd` `match_body()` — matches GDScript statements to block templates with round-trip verification.
- `gdscript_to_block_converter.gd` `convert()` — converts match results to `BlockAST` nodes with raw-code fallback.
- `block_script_serialization.gd` `update_from_ast_list()` — converts `ASTList` → `BlockSerialization` trees.
- `block_ast.gd` `ASTNode.get_code(depth)` — generates source from `BlockAST`.

### 3.4 Preservation (reusable for import)
- `PreservedCodeRegion` — stores unmanaged regions with section linkage.
- `script_section_layout.gd` `merge_sections()` — interleaves preserved regions with generated sections.
- `managed_function_splitter.gd` — identifies which functions/regions are unmanaged and should be preserved.

---

## 4. What Is Missing

### 4.1 Script change detection (CRITICAL GAP)
**Godot 4.4 does NOT provide a reliable signal for observing unsaved edits in the Script Editor.**

- `EditorInterface` has no `script_source_changed` or `text_changed` signal.
- `ScriptEditor.script_changed` fires when a *different script resource* is assigned to a node, NOT when text is edited within the same script.
- `TextEdit.text_changed` exists on the underlying control, but accessing it requires:
  1. `EditorInterface.get_script_editor().get_open_script_editors()` → Array of `ScriptEditor`
  2. Each `ScriptEditor.get_base_editor()` → `Control` (typically `TextEdit`)
  3. Connect `text_changed` on each, track open/close, handle multiple editors
- This is **fragile, untested in this codebase, and not currently done anywhere**.
- No `resource_saved` signal scoped to scripts.
- `EditorInterface.save_requested` is scene-scoped, not script-scoped.

**Confirmed capability**: None for real-time ScriptEditor text observation. **Assumption to avoid**: Do not design around a signal that doesn't exist.

### 4.2 No import entry point
- No UI button, menu item, or toolbar action for "import GDScript changes into blocks".
- No signal or handler for user-triggered synchronization from script → blocks.

### 4.3 No three-way conflict detection
- No existing function compares three versions: (a) last generated baseline, (b) current GDScript, (c) current visual graph.
- `Store.read()` detects `user_modified` on generated files but does not produce a structured conflict report.
- No conflict representation (which lines differ, which side wins, etc.).
- `needs_confirmation` / `ERROR_USER_MODIFIED_CONFIRMATION_REQUIRED` is a binary gate, not a conflict UI.

### 4.4 No merge strategy for imported blocks
- The conversion pipeline (`match_body` → `convert` → `update_from_ast_list`) produces a complete `ASTList` from a function body, but there is no logic to:
  - Merge imported blocks into an existing visual graph without replacing it.
  - Preserve user-made block edits (position, connections, parameter changes) when re-importing.
  - Decide which side wins on conflict.

### 4.5 No per-function change detection
- `ManagedFunctionSplitter.split()` works on an already-generated script file.
- It cannot detect which functions changed in an arbitrary external GDScript file — it only classifies what's already in a FlowBlocks-generated file.

---

## 5. Recommended Synchronization Architecture

### 5.1 Core design principle
**Neither the visual graph nor the GDScript editor should silently overwrite the other's changes.** All synchronization is explicit and user-initiated.

### 5.2 Change detection strategy (polling-based, no unreliable signals)

Since Godot 4.4 has no reliable ScriptEditor text-change signal:

1. **Explicit user trigger**: A button/menu item "Sync from GDScript" on the Block Code panel.
2. **Optional change hint**: A timer-based poll (e.g., every 2–5 seconds while the panel is open) checking `FileAccess.get_modified_time()` on the generated script file path, plus comparing `Identity.parse_header().body_hash` against `block_script.generated_script_body_hash`. If different, show a non-modal "external changes detected" badge — but do NOT auto-sync.
3. **File modification detection**: When the user switches back to the FlowBlocks panel (or clicks sync), check if the generated script file's modified time or body hash differs from the stored baseline.

### 5.3 Three-way comparison

Before importing, compute and compare:

| Version | Source |
|---------|--------|
| **Baseline (B)** | `block_script.generated_script` + `generated_script_body_hash` |
| **Current GDScript (G)** | Read from `generated_script_path` file OR `target.get_script().get_source_code()` |
| **Visual graph (V)** | `block_script.block_serialization_trees` → `generate_ast_list()` → `ScriptGenerator.generate_coexistence_script()` → source |

**Conflict rules:**
- If `B == G` and `B == V`: No changes, nothing to do.
- If `G != B` and `V == B`: External edit only → safe to import G into blocks.
- If `G == B` and `V != B`: Visual-only change → offer to regenerate script from blocks (existing save flow).
- If `G != B` and `V != B` and `G != V`: **Conflict** → show diff, ask user which side wins or merge manually.

### 5.4 Import workflow (GDScript → Blocks)

1. User clicks "Sync from GDScript".
2. Read current GDScript source (G).
3. Parse G with `gdscript_statement_parser.gd`.
4. Use `ManagedFunctionSplitter.split()` to identify managed functions vs unmanaged regions (preserve unmanaged).
5. For each managed function body, run `gdscript_block_matcher.gd` `match_body()` → `gdscript_to_block_converter.gd` `convert()` → `BlockAST` nodes.
6. Build `ASTList` from converted `BlockAST` nodes with deterministic canvas positions (or preserve existing positions where possible).
7. Call `block_script_serialization.update_from_ast_list(ast_list)` to refresh `block_serialization_trees`.
8. Use `ScriptCoexistenceApplier.commit_editor_with_undo()`-style transaction to apply (write generated file, attach script, update `block_script` resource).
9. Wrap in `UndoRedo` action with do/undo (reusing `_make_transaction_state` + `apply_coexistence_transaction`).

### 5.5 Preservation

- Unmanaged functions, variables, signals, comments, and preserved regions survive via `PreservedCodeRegion` + `script_section_layout.merge_sections()`.
- The import pipeline should convert only managed functions; unmanaged regions are carried forward as preserved regions in the new serialization.

---

## 6. Proposed Implementation Tasks (Dependency Order)

### Phase 4E-1: Investigation & design (this report)
- Confirm no reliable ScriptEditor change signal in Godot 4.4.
- Document change detection approach (polling + explicit trigger).
- Define conflict rules and UI representation.

### Phase 4E-2: Change detection infrastructure
- Add a poller (or explicit check-on-panel-focus) that compares `generated_script_path` file modified time / body hash against `block_script.generated_script_body_hash`.
- Expose a "changes detected" state on `BlockEditorContext` or `BlockCodePlugin`.
- **No UI auto-sync** — only a badge/indicator.

### Phase 4E-3: Three-way conflict detection
- New module: `script_sync_compare.gd` (or similar).
- Function: `compare_three_ways(baseline_source, current_gdscript_source, visual_graph_source)` → conflict report `{status: "none"|"external_only"|"visual_only"|"conflict", diff_info: ...}`.
- Reuse `Identity.parse_header()` body_hash for baseline vs current comparison.
- Reuse `SourceCoverage` / `ManagedFunctionSplitter` for segment-level diff.

### Phase 4E-4: Import entry point (UI)
- Add "Sync from GDScript" button to `main_panel` (Block Code panel).
- Show conflict dialog when status is "conflict" (user chooses visual wins / script wins / cancel).
- Show confirmation when status is "external_only" (proceed with import).

### Phase 4E-5: Import pipeline (GDScript → Blocks)
- New module: `script_to_block_importer.gd`.
- Function: `import_script_to_blocks(block_code_node, gdscript_source, context)` → `ConversionResult`.
- Steps: parse → split → match managed functions → convert → `update_from_ast_list()` → build `ASTList` → return.
- Preserve existing canvas positions where block identities match; use deterministic positions for new blocks.

### Phase 4E-6: Transactional apply with undo/redo
- Reuse `ScriptCoexistenceApplier.commit_editor_with_undo()` path but with import-derived `ast_list`.
- Ensure `block_script.block_serialization_trees`, `preserved_regions`, `variables` are snapshotted in transaction state.
- Verify undo restores previous visual graph state.

### Phase 4E-7: Conflict resolution UI
- Dialog showing baseline vs current vs visual diff (side-by-side or inline).
- Options: "Use script changes", "Keep visual graph", "Cancel", "Merge manually" (deferred).
- Never silently overwrite.

### Phase 4E-8: Tests
- Unit tests for change detection (hash comparison, modified time).
- Unit tests for three-way comparison (all four statuses).
- Unit tests for import pipeline (supported statements, unsupported → raw, compound with children).
- Integration tests for undo/redo of import (do/undo restores visual graph).
- Integration tests for conflict dialog (user chooses visual wins → no overwrite).

---

## 7. Testing Strategy

### 7.1 Unit tests (GUT, headless)
- `test_change_detection.py`-style: body_hash comparison detects external modification; `user_modified` flag works; `is_modified()` returns correct status.
- `test_three_way_compare()`: all four conflict statuses with synthetic sources.
- `test_import_supported_statements()`: print, if, move_and_slide convert correctly.
- `test_import_unsupported_falls_back_to_raw()`: unknown statement becomes raw-code block.
- `test_import_compound_preserves_children()`: if with nested print keeps children.
- `test_import_raw_source_preserved()`: exact source text survives import.

### 7.2 Integration tests (require editor context)
- `test_import_undo_redo()`: import changes visual graph; undo restores previous blocks; redo re-applies.
- `test_conflict_visual_wins()`: conflict dialog chooses visual → generated script not overwritten.
- `test_conflict_script_wins()`: conflict dialog chooses script → blocks updated, script applied.
- `test_preserved_regions_survive_import()`: unmanaged functions remain after import.

### 7.3 Editor UI tests (manual, not headless)
- "Sync from GDScript" button appears on Block Code panel.
- External edit to generated script shows "changes detected" indicator.
- Conflict dialog blocks auto-overwrite.

---

## 8. Risks and Unresolved Questions

### 8.1 Critical: No reliable ScriptEditor change signal (CONFIRMED)
Godot 4.4 does not expose a signal for unsaved text edits in the Script Editor. The polling + explicit-trigger approach is the only viable design. **Do not design auto-sync around a non-existent signal.**

### 8.2 Canvas position preservation on import
When importing GDScript → blocks, existing block positions on the canvas may not match the new block structure. Need a strategy:
- Reuse positions for blocks whose definition + arguments match between old and new visual graph.
- Use deterministic positions (e.g., staggered grid) for new blocks.
- Risk: positions may drift on repeated import/export cycles.

### 8.3 Parameter value preservation
Imported blocks may lose user-configured parameter values (e.g., a custom string in a print block). Need to match imported blocks against existing blocks by definition + arguments and carry over values where possible.

### 8.4 Undo/redo granularity
The existing `commit_editor_with_undo()` creates one coarse UndoRedo action covering file write + script attach + serialization update. For import, this is acceptable but means undo reverts everything at once. Fine-grained per-function undo is not supported by the current infrastructure.

### 8.5 User-modified generated files
If the user manually edits the generated `.gd` file, `Store.write_validated()` returns `needs_confirmation`. The import flow must respect this and show a confirmation before overwriting.

### 8.6 Multi-script scenarios
A node can have a script chain (user extends generated extends base). The import must handle USER_EXTENDS_GENERATED mode correctly — only the generated portion is managed by FlowBlocks; the user script portion is untouched.

### 8.7 Unsaved scenes
`plan_for_node()` returns `unsaved: true` if the scene isn't saved. Generated script path cannot be resolved without a saved scene. Import must require a saved scene (same as existing save flow).

---

## Summary

The Phase 4D conversion foundation (matcher → converter → serialization) provides everything needed to turn GDScript into blocks. The missing pieces for Phase 4E are:

1. **Change detection** — polling-based, no unreliable ScriptEditor signals.
2. **Import entry point** — explicit user trigger, no auto-sync.
3. **Three-way conflict detection** — compare baseline / current GDScript / visual graph.
4. **Conflict UI** — never silently overwrite.
5. **Transactional apply** — reuse existing `commit_editor_with_undo` infrastructure.

All five can be built without modifying existing production code, tests, or resources. The Phase 4B–4D components (splitter, coverage, matcher, converter, serialization, store, identity, applier) are fully reusable.
