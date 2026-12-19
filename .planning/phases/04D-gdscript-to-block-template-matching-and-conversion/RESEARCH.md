# RESEARCH.md

## Repository structure

- `addons/block_code/code_generation/` — block definitions, block AST, block catalog, and script generation entry points.
- `addons/block_code/script_sync/` — GDScript tokenizer, statement parser, managed function splitter, source coverage, raw-code helper, preserved code region, and script section layout.
- `addons/block_code/script_coexistence/` — generated script identity, store, validator, migration, inheritance planner, and coexistence applier.
- `addons/block_code/serialization/` — block and script serialization, including serialization trees and raw source fields.
- `addons/block_code/ui/` — block canvas, block editor UI, block palette, and raw-code block preview.
- `addons/block_code/blocks/` — existing `.tres` block definitions grouped by domain.
- `tests/` — GUT tests for code generation, script coexistence, raw-code behavior, script section layout, Phase 4B analysis, and Phase 4C generation.

## Phase 4B capabilities

Phase 4B added GDScript source analysis primitives in `addons/block_code/script_sync/`:

- `gdscript_tokenizer.gd` — lossless tokenizer with exact offsets, token types, line/column data, comments, strings, numbers, operators, and tokenizer errors.
- `gdscript_statement_parser.gd` — indentation-aware statement tree. Each physical line belongs to one node. Nodes carry `tokens`, `code_tokens`, start/end offsets, indentation, compound flag, and children. `reconstruct_source()` returns the exact input.
- `managed_function_splitter.gd` — splits generated files into header, scaffolding, managed functions, and unmanaged regions. Section IDs cover `extends`, variables, wrappers, signal setup, hooks, and managed methods.
- `source_coverage.gd` — checks that ranges cover all non-whitespace source and that the statement tree reconstructs the source exactly.

The tokenizer and parser do not validate GDScript semantics and do not convert code to blocks. They are the safe input primitives for Phase 4D matching. Phase 4B tests include `tests/test_gdscript_tokenizer.gd`, `tests/test_gdscript_statement_parser.gd`, `tests/test_managed_function_splitter.gd`, and `tests/test_source_coverage.gd`.

## Phase 4C capabilities

Phase 4C added:

- `addons/block_code/script_sync/raw_code.gd` — raw-code definition named `raw_code`, an `indent_source()` helper that preserves line endings, and raw definition checks.
- `addons/block_code/script_sync/preserved_code_region.gd` — a Resource with `source`, `previous_section_id`, `next_section_id`, and `order`.
- `addons/block_code/script_sync/script_section_layout.gd` — section IDs, preferred slot rules, and deterministic placement.
- `addons/block_code/ui/blocks/raw_code_block/raw_code_block.gd` — read-only preview block that stores raw code and copies it on duplicate.
- `BlockAST` raw-code path — a raw node returns its stored source unchanged and indents it without unique-name rewriting.
- `BlockSerialization.raw_code` and `BlockScriptSerialization.preserved_regions` — stable save/reload for raw and preserved content.
- `ScriptGenerator.generate_coexistence_script()` uses `ScriptSectionLayout.merge_sections()` with preserved regions.
- `ScriptCoexistenceApplier` builds `PreservedCodeRegion` objects from unmanaged splitter regions.

Phase 4C behavior confirmed by tests and manual checks:

- Deterministic ordering rule: `resolved_slot = max(preferred_slot, previous_resolved_slot)`.
- Raw and preserved source keeps internal line endings. Generated files normalize to LF through `GeneratedScriptIdentity.make_source()`.
- Raw blocks keep relative indentation and are not renamed.
- Raw-code block is not shown in the picker, but can be found through block lookup.
- Projects without raw or preserved content generate byte-identical scripts. `tests/test_phase4c_generation.gd::test_golden_generator_output_without_raw_or_preserved_is_identical` covers this.
- Save/reload keeps raw code and preserved regions exact.

## Conversion entry point

Phase 4D converts one managed function body at a time.

- Input: the body source of one managed function, plus context such as managed variable names, target node class, and available block definitions.
- Output: ordered FlowBlocks AST nodes for that body.
- Do not convert headers, `extends`, variables, wrappers, signal setup, unrelated functions, or preserved regions. Phase 4B splitter and Phase 4C preservation already own those parts.

Example input:

```gdscript
velocity.x = 200.0
move_and_slide()
```

`move_and_slide()` maps to `characterbody2d_move_and_slide`. `velocity.x = 200.0` has no existing block template and becomes a raw-code block. The converter must not guess a `velocity` setter block for a sub-property assignment.

## Existing block catalog

Static block definitions are `.tres` files under `addons/block_code/blocks/`. `addons/block_code/code_generation/blocks_catalog.gd` also creates dynamic definitions for class property getters/setters/changers, project variables, resource file paths, and custom blocks. Phase 4D must look up block definitions by name and must not add new block types.

The static catalog covers:

- Lifecycle: `ready`, `process`, `physics_process`, `queue_free`, `queue_free_node`.
- Input: `characterbody2d_move`, `characterbody2d_is_on_floor`, `is_input_actioned`, `mouse_position`.
- Log: `print`, `concat`, `to_string`, `breakpoint`.
- Logic: `if`, `else`, `else_if`, `and`, `or`, `not`, `compare`.
- Loops: `for`, `while`, `break`, `continue`, `await_scene_ready`.
- Math: `add`, `subtract`, `multiply`, `divide`, `pow`, `sin`, `cos`, `tan`, `randf_range`, `randi_range`, `vector2_xy`, `vector3_xyz`, `vector3_multiply`, `vector_multiply`, `vector_from_angle`.
- Physics: `characterbody2d_move_and_slide`.
- Communication: `add_node_to_group`, `add_to_group`, `call_method_node`, `call_method_group`, `define_method`, `get_node`, `is_in_group`, `is_node_in_group`, `remove_from_group`, `remove_node_from_group`, `switch_scene`, `area2d_on_entered`, `area2d_on_exited`, `rigidbody2d_on_entered`, `rigidbody2d_on_exited`.
- Graphics: `animationplayer_play`, `animationplayer_pause`, `animationplayer_stop`, `animationplayer_is_playing`, `viewport_center`, `viewport_height`, `viewport_width`.
- Sounds: `audiostreamplayer_play`, `audiostreamplayer_stop`, `pause_continue_sound`, `play_sound`, `stop_sound`, `load_sound`.
- Spawn: `cpuparticles2d_finished`.
- Transform: `rigidbody2d_physics_position`.
- UI: `label_set_text`.
- Variables: `vector2`, `vector3`, plus dynamic variable getters/setters and property getters/setters/changers.

Some block templates are narrower than their GDScript construct. Example: `for.tres` generates `for __i in {number}:`, and `print.tres` generates `print({text})`. A match is valid only when the exact block template can reproduce the source statement.

## Initial template inventory

The first supported set must use existing blocks with unambiguous, reversible mappings. The inventory shows these candidates:

### Simple function calls and statements

- `print(<value>)` → `print` (`print({text})`). The value must match an allowed literal, identifier, or supported value block.
- `move_and_slide()` → `characterbody2d_move_and_slide` (exact zero-argument call).
- `queue_free()` → `queue_free` (exact zero-argument call).
- `add_to_group(<string>)` → `add_to_group` (`add_to_group({group})`).
- `break` → `break`.
- `continue` → `continue`.

Ambiguous or tricky examples:

- `stop()` matches both `animationplayer_stop` and `audiostreamplayer_stop`. Its result is context-sensitive: AudioStreamPlayer matches audio stop, AnimationPlayer matches animation stop, a known non-matching class such as CharacterBody2D is unsupported, and missing or empty node class returns ambiguous with both candidates retained and stays raw.
- `play()` matches `audiostreamplayer_play` only (`play()`), not the multiline `animationplayer_play` template. It may be added only with an explicit target class context and tests.
- `get_node("path")` is a value block with a quoted path template. Check quote handling by tests before adding it.
- `print("a" + "b")` needs a supported `concat` value match. If any part is not supported, the whole statement stays raw.

### Supported property setters

- Dynamic `*_set_*` blocks exist only for properties in `_SETTINGS_FOR_CLASS_PROPERTY` in `blocks_catalog.gd`.
- Examples: `CanvasItem.visible = true`, `AudioStreamPlayer.stream_paused = false`, `CPUParticles2D.emitting = true`, `Node2D.position = Vector2(0, 0)` when the target class and value match.
- Template form: `<property> = {value}`.
- `velocity.x = 200.0` is a sub-property assignment. No existing setter block matches it, so it stays raw.

### Supported variable setters

- Dynamic `set_var_<name>` blocks exist only when the caller supplies managed variable definitions.
- Template form: `<name> = {value}`.
- Unknown variable names, typed expressions that do not match the parameter type, or augmented assignments stay raw.

### Simple input conditions

- `is_on_floor()` → `characterbody2d_is_on_floor`.
- `Input.is_action_pressed('move_left')`, `Input.is_action_just_pressed(...)`, `Input.is_action_just_released(...)` → `is_input_actioned` with the matching action option. Quote normalization must be covered by token-round-trip tests.
- Value logic blocks (`compare`, `and`, `or`, `not`) may be used for simple conditions only when both sides match supported value forms.

### Move with Keys multiline template

- `characterbody2d_move` has an exact eight-line `code_template`:
  1. `var dir = Vector2()`
  2. `dir.x += float(Input.is_key_pressed(OS.find_keycode_from_string(str({right}))))`
  3. `dir.x -= float(Input.is_key_pressed(OS.find_keycode_from_string(str({left}))))`
  4. `dir.y += float(Input.is_key_pressed(OS.find_keycode_from_string(str({down}))))`
  5. `dir.y -= float(Input.is_key_pressed(OS.find_keycode_from_string(str({up}))))`
  6. `dir = dir.normalized()`
  7. `velocity = dir*{speed}`
  8. `move_and_slide()`
- Match it as one exact sequence of eight sibling statements with bound key names and speed. See the multiline sequence rules below.
- Any changed line, extra statement, missing line, inserted comment or blank line, or different variable name stays raw as a whole candidate window.

### Basic supported control structures

- `if <condition>:` → `if`.
- `elif <condition>:` → `else_if`.
- `else:` → `else`.
- `while <condition>:` → `while`.
- `for __i in <number>:` → `for`, only with the exact loop variable name `__i`.
- Conditions must match the simple input or logic value blocks.
- All branches and children must convert. Any unsupported child, internal comment, or internal blank line keeps the whole compound statement raw.

### Excluded from the initial set

- Multiline blocks that generate side effects not present in source: `load_sound`, `play_sound`, `pause_continue_sound`, `stop_sound`, `switch_scene`, `rigidbody2d_physics_position`.
- Multiline conditional template `animationplayer_play`.
- Lambda-based viewport helper expressions.
- General `for x in ...` loops, typed arrays, dictionaries, `match`, lambdas, ternaries, `await` forms without an exact block template, and arbitrary method calls.
- Any template whose source or generated form is ambiguous across two blocks.

## Conservative matching design

Phase 4D will add a new matcher and converter layer in `addons/block_code/script_sync/` that consumes the Phase 4B statement tree.

### Match unit

- Match one complete statement node at a time.
- For a compound statement, match the header and all branches. Then match every child statement.
- Do not match substrings or isolated tokens inside a statement.
- Convert one managed function body per call.

### Ambiguity rule

- If no template matches, return unsupported.
- If two or more templates match, return ambiguous.
- If a template can bind parameters in more than one way, return ambiguous.
- If any embedded expression cannot match a supported value template or allowed literal/identifier form, return unsupported.
- If the parser or tokenizer reports an error for the function body, the converter returns an error result with the original function-body source and no AST nodes. It never returns a partial conversion.

### Whole-statement raw fallback

- On unsupported or ambiguous, create one `raw_code` node with the exact statement source text.
- For a compound statement, if any part fails, keep the entire compound statement in one raw-code block. Do not convert some children and keep others raw.
- Keep source order: each converted block or raw block occupies the same statement slot as it did in the source.

### Multiline sequence matching (Move with Keys)

The Move with Keys template is eight sibling statements in the Phase 4B statement tree, not one statement node. Match it with explicit sequence rules:

- Start only at a statement node whose line matches line 1 (`var dir = Vector2()`) exactly.
- Take the next seven sibling statement nodes at the same indentation. They must be contiguous in source, with no comment or blank line between any two lines.
- Compare all eight lines against the exact template. Bind only the four key strings and the speed expression. Do not accept other variable names such as `direction`.
- On an exact full match, create one existing `characterbody2d_move` AST node for the complete sequence. The block's own multiline `code_template` regenerates all eight lines. The eight source nodes are consumed as one visual block.
- If a candidate starts at line 1 but cannot complete the exact eight-line sequence, keep every node in the scanned candidate window raw. Do not convert any line from that window on its own, including `move_and_slide()`.
- The scanned candidate window starts at line 1 and covers the available consecutive same-indent sibling nodes up to eight. A missing line, extra statement inside the window, or comment/blank gap rejects the whole window.
- Statements before and after the window stay independent. They convert or stay raw by their own rules. An extra statement after a complete eight-line match is outside the window.
- If line 1 is absent, the remaining lines are not a Move with Keys candidate. Normal statement matching applies, so a standalone `move_and_slide()` can still map to `characterbody2d_move_and_slide`.

### Parser and tokenizer errors

- A tokenizer or parser error for the requested function body returns an error result that contains the original function-body source and no AST nodes.
- No partial conversion is returned on error.

### Comments and blank lines

- At function-body level, standalone comments and blank lines become raw-code blocks in source order.
- Consecutive comments and blank lines may group into one raw-code block.
- Inline comments on the same line as a statement force that entire statement to raw code.
- Comments inside an unsupported compound statement remain inside its raw block.
- A compound statement with internal comments or blank lines stays raw as one block to avoid mixed converted/raw children.
- Blank lines must not disappear.

### Round-trip proof and source coverage

- After a candidate match, generate the block's code with the bound arguments.
- Tokenize the generated code and the source statement with the Phase 4B tokenizer.
- Compare code token sequences, ignoring whitespace and comments. The comparison must treat allowed literal forms with the same value as equal, such as single and double quoted strings with the same content.
- If the token sequences differ, reject the match and use raw fallback.
- Never use a "visually closest" block when this check fails.
- Token comparison alone is not proof of preservation because it ignores comments and whitespace.
- Run a source coverage check over the function body. Every code token, comment, and blank-line span in the body must map exactly once to a converted statement or raw block. If coverage fails, keep the affected unit raw or return an error without partial conversion.

### Raw fallback outputs

- Use the existing `RawCode.get_definition()` and `RawCode.indent_source()` behavior.
- Preserve source text, comments, blank lines inside the raw span, relative indentation, and line endings through the existing Phase 4C raw path.
- Do not change Phase 4C placement or generator behavior.

## Relevant code paths for Phase 4D

- Block definition lookup: `addons/block_code/code_generation/blocks_catalog.gd`.
- Block definition templates: `addons/block_code/code_generation/block_definition.gd`.
- Block AST and raw node output: `addons/block_code/code_generation/block_ast.gd`.
- Script generation: `addons/block_code/code_generation/script_generator.gd`.
- Source analysis: `addons/block_code/script_sync/gdscript_statement_parser.gd`, `gdscript_tokenizer.gd`, `managed_function_splitter.gd`, `source_coverage.gd`.
- Raw-code support: `addons/block_code/script_sync/raw_code.gd`.
- Preserved regions and layout: `addons/block_code/script_sync/preserved_code_region.gd`, `script_section_layout.gd`.
- Serialization: `addons/block_code/serialization/block_serialization.gd`, `block_serialization_tree.gd`, `block_script_serialization.gd`.

## Design implications

Phase 4D needs:

- A template catalog keyed by token patterns, bound only to existing block names, initially limited to the inventory candidates.
- A matcher that returns matched, ambiguous, or unsupported results.
- A source coverage checker that includes comments and blank lines.
- A converter with a one-managed-function-body API that turns matches into ordered block AST or serialization nodes and failures or trivia into raw-code nodes.
- Tests for exact matches, near misses, ambiguity, unsupported expressions, compound fallback, comment/blank-line representation, source coverage, Move with Keys sequence matching and near-match rejection, parser error contract, order, serialization, and regression parity.

## Risks

- Patterns may be too broad and match semantically different code. Mitigation: exact token matching plus token round-trip proof.
- Patterns may be too narrow and create too many raw blocks. Mitigation: add templates incrementally with positive tests for each.
- A multiline template could match only part of its statement sequence. Mitigation: exact eight-line sibling window matching and whole-window raw rejection.
- Parser errors could produce partial output. Mitigation: deterministic error result with original source and no nodes.
- Partial conversion can reorder or change semantics. Mitigation: whole-statement and whole-compound fallback.
- Token comparison can hide lost comments or blank lines. Mitigation: independent source coverage check.
- Inline comments can silently drop. Mitigation: inline comment forces statement raw fallback.
- Block-like code may have a different effect than the source. Mitigation: reject to raw when token round-trip fails.
- New matching code could become active in existing generation paths. Mitigation: API-only new modules, explicit calls only, and untouched golden generation tests.
- Existing block templates may not reproduce some GDScript forms. Mitigation: reject to raw when token round-trip fails.
- Line endings or indentation could change for raw code. Mitigation: reuse Phase 4C raw helper and tests.

## Unresolved design decisions

- Whether a later phase needs an explicit user action to start conversion. Deferred to Phase 4E.
