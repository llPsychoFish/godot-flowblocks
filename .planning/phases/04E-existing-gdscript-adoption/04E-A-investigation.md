# Phase 4E-A Investigation: Existing GDScript Adoption

Status: research only. This report inspects the current `dev` working tree (commit
`789190f` plus the uncommitted Task 4E-4 files). No production code, tests,
project configuration, scenes, or existing planning documents were changed.

The report separates **Existing capability** from **Proposed future capability**.
It does not start Task 4E-5 and does not recommend removing lifecycle wrappers.

---

## 1. Current architecture and actual execution flow

### 1.1 Blocks-to-GDScript flow (existing)

1. A developer adds a `BlockCode` node under a target node in the edited scene.
   `addons/block_code/block_code_node/block_code.gd` `_enter_tree()` creates a
   default `BlockScriptSerialization` from
   `addons/block_code/serialization/default_block_script.tres` when none exists.
   The default resource has `script_inherits = "INHERIT_DEFAULT"`, one empty
   `ready` entry block, `generated_script = "extends INHERIT_DEFAULT"`, and
   `version = 0`.
2. Block edits call `main_panel.gd` `save_script()`.
3. `main_panel.gd` `save_script()` collects the visible canvas with
   `block_canvas.gd` `generate_ast_list_from_current_window()`, then calls
   `ScriptCoexistenceApplier.commit_editor_with_undo()`.
4. `script_coexistence_applier.gd` `generate_for_block_code()`:
   - calls `script_inheritance_planner.gd` `plan_for_node()`;
   - builds a `ScriptGenerationContext` with
     `build_generation_context()` (base method names, requested signal
     signatures, source ID);
   - calls `script_generator.gd` `generate_coexistence_script()`;
   - runs `member_collision_checker.gd` `find_collisions()`;
   - runs `generated_script_validator.gd` `validate_result()` and
     `validate_source()` (GDScript parse/reload check).
5. `commit_editor_with_undo()` writes the generated file with
   `generated_script_store.gd` `write_validated()` under
   `res://generated/flowblocks/`, attaches the generated script to the target
   node, stores generated metadata on `BlockScriptSerialization`, and wraps
   apply/undo in `BlockCode.apply_coexistence_transaction()` using
   `apply_editor_transaction_state()`.

### 1.2 Script inheritance modes and planner behavior (existing)

`script_inheritance_planner.gd` `plan_for_node()` returns one of:

- `DIRECT`: target has no script. The generated script extends the native class
  or the declared class name.
- `VISUAL_ON_TOP`: target has a normal handwritten GDScript and no generated
  script in the chain. `extends_target` is the user script path. FlowBlocks
  writes a generated script whose `extends` path is the user script and attaches
  that generated script to the node. The user script becomes the base class.
- `USER_EXTENDS_GENERATED`: the top script is a user script that extends a
  generated script. FlowBlocks keeps the user script on top and refreshes the
  generated base script.
- `LEGACY`: version-0 block script with no external generated file.

Relevant planner details:

- `_script_chain()` walks `get_base_script()`.
- `_validate_chain_headers()` rejects generated scripts whose FlowBlocks header
  is invalid or unsupported.
- `resolve_scene_path` / `_resolve_scene_path()` uses an explicit scene path or
  the owner root's `scene_file_path`. A new scene with an empty path gets
  `unsaved = true`.
- `generated_path_for()` in `generated_script_identity.gd` derives the managed
  path and `source_id` (`<scene path>::<node path>`) from scene path and node
  path.
- `collect_base_method_names()` collects method names across the base script
  chain. Native class methods are not collected here.

### 1.3 Generated script lifecycle wrappers (existing)

`script_generator.gd` `generate_coexistence_script()` inspects top-level entry
AST nodes:

- ready entry: `func _ready(...)` or block name `ready` -> `_ready` + hook
  `_flowblocks_on_ready`;
- process entry -> `_process(delta)` + `_flowblocks_on_process(delta)`;
- physics entry -> `_physics_process(delta)` +
  `_flowblocks_on_physics_process(delta)`;
- signal entry -> `_flowblocks_on_<signal>`;
- other entry / `define_method` -> generated custom method.

For a base script with `_ready` / `_physics_process`, generated wrappers are:

```gdscript
func _ready() -> void:
    super._ready()
    _flowblocks_connect_signals()   # only when signals exist
    _flowblocks_on_ready()

func _physics_process(delta) -> void:
    super._physics_process(delta)
    _flowblocks_on_physics_process(delta)
```

The `super` lines are emitted only when `context.base_method_names` contains
that lifecycle name. The hook body contains the visual block code. The generator
also emits `super._flowblocks_on_*` if the base chain already defines a
FlowBlocks hook name.

`member_collision_checker.gd` permits a generated lifecycle wrapper when the
base defines a method of the same name, but rejects other member collisions. It
also rejects base members in the reserved `_flowblocks_` namespace. `Main panel
save_script()` preserves script property values around script attachment
(`_snapshot_script_properties()` / `_restore_script_properties()`).

### 1.4 Evidence from existing tests

- `tests/test_script_coexistence_applier.gd`
  `test_commit_editor_preserves_handwritten_script_and_properties` proves that
  a handwritten script with `@export var health`, a `log` array, `_ready()` and
  `user_action()` stays in the chain as `VISUAL_ON_TOP`. The generated file
  extends the user script, contains `super._ready()`, keeps `user_action()`, and
  `target.call("_ready")` runs the user's `_ready()` through `super`.
- `tests/test_script_generator_coexistence.gd`
  `test_base_super_calls_and_signal_connections` proves wrapper `super` calls
  and signal hook generation for a path extends target.
- `tests/test_phase4c_generation.gd` and `tests/test_phase4d_conversion.gd`
  prove raw-code generation and GDScript-to-block conversion primitives, including raw-code
  fallback and serialization reload. They do not prove adoption of an
  arbitrary user script into a visual workspace.

### 1.5 What is not present today

- No production code converts an existing handwritten script into visual blocks.
  `gdscript_to_block_converter.gd` `convert()` has no production caller; searches
  find only its definition and tests.
- The Phase 4E synchronization workflow operates on a **saved FlowBlocks
  generated script**, not on an arbitrary base user script.
- `script_sync_workflow.gd` `prepare_sync()` calls
  `ScriptInheritancePlanner.plan_for_node()`, requires `ok`, non-legacy, saved
  scene, non-empty `source_id`, a valid generated file header with matching
  `source_id` (or a valid inline generated snapshot), and then compares only
  that generated source against the visual graph.
- The Phase 4E UI button (`SyncFromGDScriptButton` in `main_panel.tscn`,
  handler `_on_sync_from_gdscript_button_pressed()` in `main_panel.gd`) only
  calls `prepare_sync()` and shows a read-only dialog. It does not import.
- `ManagedFunctionSplitter` classifies `_ready`, `_process`, and
  `_physics_process` as **scaffolding wrappers**, never as managed adoption
  candidates.
- Production save does not create or refresh `managed_function_baselines`.
  `ScriptSyncChangeDetector.extract_baselines()` and `replace_baselines()` are
  called only by tests (and test-like fixtures), not by `commit_editor*()`, so a
  normal FlowBlocks save currently leaves baselines empty. The workflow and
  comparator support baselines, but establishing them is still an explicit
  caller responsibility.
- Production save does not populate `preserved_regions` from the splitter.
  The generator reads `preserved_regions` and the applier snapshots/restores
  them, but the production code has no splitter-to-preserved-region save path.
- `BlockScriptSerialization` serializes `block_serialization_trees`,
  `preserved_regions`, `managed_function_baselines`, generated metadata, and
  `variables` (`variable_definition.gd`: only `var_name` and `var_type`).

---

## 2. Findings for the two existing-script scenarios

### 2.1 Scenario A: Empty or nearly empty script

Example: a new `CharacterBody2D` script that contains only
`extends CharacterBody2D`, or the Godot default template skeleton.

**Existing behavior:**

- `plan_for_node()` resolves `VISUAL_ON_TOP` when the target has a normal
  GDScript file path.
- `generate_coexistence_script()` sees no base lifecycle methods and emits
  wrappers without `super` calls. The generated script extends the user script
  path. The original empty script stays as the base class and on disk.
- The node's top script becomes the generated script. The original script path
  is preserved as a base script and can still be edited, but the visual panel
  cannot display or import its empty body.
- A nearly empty script with a variable/export/annotation still works for
  coexistence: the base declares the member, the generated script inherits it,
  and the collision checker blocks a visual variable with the same name.
  Properties are snapshotted/restored around attachment.

**Conclusion:** Existing capability is sufficient for Scenario A. Adoption is
not required to keep the script working. A future "adopt" action can either
leave this script untouched as the base or treat no-op `pass`/comment bodies as
"no code to adopt". Do not create a complicated rewrite for empty scripts.

**Edge cases:**

- A new scene that was never saved has no scene path, so generated paths and
  source IDs cannot be resolved. Existing `prepare_sync()` and applier reject
  it with `unsaved_scene`.
- If the user script has `@tool`, `class_name`, signals, exported properties,
  or typed arrays, these are not representable by the current block script
  generator. Leaving the base script in place is safer than copying those
  declarations into generated FlowBlocks output.

### 2.2 Scenario B: Existing Godot template or developer-written script

Typical contents include `_ready()`, `_process()`, `_physics_process()`,
variables/constants, `@export` annotations, signals, custom functions, input
handling, conditionals/loops, comments/formatting, and unsupported expressions.

**Existing behavior:**

- The script stays as the base (`VISUAL_ON_TOP`). It is not converted into
  blocks.
- Generated wrappers call the original lifecycle through `super`, then run
  FlowBlocks visual hooks. The original lifecycle body executes once, in the
  base script, and visual logic executes once, in the hook.
- Custom functions, variables, signals, annotations, and all other base code
  remain in the original script and are inherited by the generated script.
- Phase 4E's splitter/compare sees only the generated script (or a split of it);
  edits to the handwritten base lifecycle or base custom functions are outside
  the current sync comparison. For a path-extends base, the workflow reads the
  generated file, not the base user script. The generated script does not carry
  a copy of base function bodies, so the workflow cannot report those edits.
- The matcher/converter can match a limited exact set of supported templates,
  and falls back to raw-code blocks inside a function body, but it is not
  connected to an adoption UI or pipeline.

**What can be converted today (primitives only) and what cannot:**

| Item | Existing treatment | Adoption implication |
|---|---|---|
| `print(...)`, `move_and_slide()`, `queue_free()`, `add_to_group(...)`, `break`, `continue`, specific `stop()` targets, some simple property setters | Exact templates in `block_template_catalog.gd`; matched by `gdscript_block_matcher.gd`; converted by `gdscript_to_block_converter.gd` | Reusable only for a limited subset; matched code is regenerated canonically (for example quote style/spacing can change). |
| Input checks and simple expressions | Value templates: several `Input.is_action_*` literals, `is_on_floor()`, `Vector2`, comparisons, `and`/`or`/`not` | Supported only in exact forms; arbitrary input maps/custom actions are not a general translator. |
| `if` / `elif` / `else` / `while` / `for __i in <number>` | Supported templates, compound children preserved | Other loop forms (`for x in array`, typed loops, `match`, `await`, lambdas) are unsupported and fall back to raw. |
| Unsupported statements inside a function body | Matcher returns raw items; converter turns them into `raw_code` `BlockAST` nodes | Preserves source text inside a block, but raw code is opaque, statement-only, indentation is re-applied, CRLF is normalized to LF, and it has no structured editing. |
| Top-level variables / constants / signals / annotations / custom functions / comments | Splitter marks them unmanaged; generator does not emit constant/signal/export/annotation declarations; `VariableDefinition` holds only name and type | Cannot safely regenerate a full handwritten script from blocks. Keep these declarations in a base script (or add new generator/declaration support later). |
| Lifecycle functions | Treated as scaffolding wrappers in generated scripts; base lifecycle functions are untouched by splitter/compare | Adoption needs a new lifecycle mapping and dispatch design, below. |
| Custom method signatures / return types / parameters | Generator's `define_method` emits `func name():` only and no type/parameter metadata in serialization | Not ready for arbitrary custom function adoption; keep custom functions in base for the first adoption phase. |

**Godot default template evidence (current Godot 4.4.0 stable):**

- The local Godot executable is `4.4.stable.official.4c311cbee`.
- Built-in template strings in the executable include:
  `extends _BASE_`, comment lines for `_ready()` and `_process(delta: float)`,
  and `pass # Replace with function body.`
- The user config folder `~/.config/godot/script_templates` exists but is empty;
  the project contains no custom `script_templates`.
- Therefore the current version's default template is boilerplate with `pass`
  bodies and comments, but developers can replace it or add project/user
  templates. Do not assume a fixed template text. Detect boilerplate by parsing
  the actual functions and checking executable content, not by matching comment
  text only.

**Unsupported code preservation:**

- `RawCode` is a statement block (`Types.BlockType.STATEMENT`), generated by
  `BlockAST.ASTNode.get_code()` with `RawCode.indent_source()`.
- `PreservedCodeRegion` holds top-level unmanaged source with previous/next
  section IDs and order. `script_section_layout.gd` `merge_sections()` places
  it between generated sections. `PreservedCodeRegion` is a resource on
  `BlockScriptSerialization`, and the applier snapshots it for undo.
- Existing production code never creates these regions for a handwritten
  script. Also, `_build_unmanaged_regions()` groups contiguous unmanaged
  segments and comments, and the layout adds newlines between entries; exact
  byte-for-byte preservation is not guaranteed for all whitespace.

---

## 3. Lifecycle function adoption analysis

### 3.1 Godot dispatch facts that matter

- When a node enters the tree, Godot calls the lifecycle method on the object.
  With script inheritance, the top script's method is the entry point. A base
  script's same-named method runs only when called through `super` (or when the
  top script does not define it and Godot resolves the inherited method).
- The current generated wrapper is the top script in `VISUAL_ON_TOP`. Its
  `super._physics_process(delta)` runs the handwritten base method once, then
  `_flowblocks_on_physics_process(delta)` runs visual logic once.
- If the same body is copied into the hook while the base method is still
  called by `super`, the logic runs **twice**. This violates safety requirement
  3 and is not acceptable.
- If the original lifecycle body calls `super._physics_process(delta)` and is
  moved into a hook, the meaning of `super` changes. The hook is a different
  method name, and the generated base chain may or may not still contain the
  parent implementation. A generator that automatically prepends
  `super._physics_process(delta)` because a parent script defines it can also
  introduce a call the original override intentionally omitted.
- The current generator decides wrapper `super` calls from
  `context.base_method_names`, which contains all methods in the base script
  chain. That is correct for the current coexistence mode, but insufficient as
  an adoption dispatch record for an adopted lifecycle function.
- The generated validator's `_validate_super_calls()` rejects `super.<name>`
  when `name` is not in `context.base_method_names`. Moving a function with a
  `super` call therefore requires explicit context handling and semantic
  review, not a blind copy.

### 3.2 Concrete `_physics_process(delta)` mapping

Goal: an existing:

```gdscript
func _physics_process(delta):
    # gravity, jumping, movement, move_and_slide(), maybe unsupported code
```

becomes visual blocks represented by generated:

```gdscript
func _physics_process(delta) -> void:
    _flowblocks_on_physics_process(delta)

func _flowblocks_on_physics_process(delta) -> void:
    # converted blocks; unsupported statements as raw_code blocks
```

Conditions for this to be safe:

1. The original base lifecycle must stop being invoked by the wrapper. Do not
   call `super._physics_process(delta)` for an adopted override unless the
   adoption plan explicitly proves that inherited parent behavior should still
   run.
2. The original base method must either be removed from the active base script,
   or replaced by an explicit dispatch stub whose behavior is controlled by the
   adoption plan.
3. The entire original body must be transferred, including unsupported
   statements/raw code, comments, early returns, and local declarations.
4. If the original body contains `super`, `return` type/behavior, or nested
   functions, the planner must mark it as review-required/unsupported for the
   first phase rather than guessing.
5. Custom helpers called by the moved body can remain in the base script; the
   generated hook can call inherited methods on the same node.
6. The base script's declarations (exports, signals, constants, variables,
   annotations) remain in the base. Generated FlowBlocks variables are separate
   simple declarations (`var name: type`) and must not silently collide.
7. The result must be parse-validated and semantically compared against the
   original behavior (tests should count executions, not only inspect source).

### 3.3 Keeping the original lifecycle in the base

Keeping the original function unchanged is safe only under the current
coexistence arrangement: wrapper calls `super` and hook does not duplicate the
body. If adoption copies the body to blocks **and** keeps `super`, it executes
twice. Keeping it but suppressing the hook copy means the visual workspace does
not own the logic, so no adoption occurred.

**Verdict:** do not copy a lifecycle into blocks while leaving the original
called through `super`.

### 3.4 Moving the body into the hook and removing/replacing the base function

This is the desired selective adoption direction, but must be transactional:

- Editing the original developer file in place needs a new transaction snapshot
  for that file. Current `commit_editor_with_undo()` snapshots only the generated
  path, the target script pointer, node properties, and `BlockScriptSerialization`
  fields; it does not snapshot an arbitrary base/user script file.
- A safer default is copy-on-adopt: preserve the original script file untouched,
  create a new adopted base copy (or managed base) that keeps declarations and
  unadopted functions, remove only the adopted lifecycle from that copy, and
  attach a generated script that extends the adopted base. The original file
  remains intact for recovery/review.
- If the original extends another developer script, the adopted base copy must
  extend the original's base target, not the original itself; otherwise the
  removed lifecycle would still be inherited from the original and could run.
- Undo must delete newly created adopted/generated files (or restore the prior
  chain) and reattach the original script. Current applier handles generated
  file rollback and USER_EXTENDS_GENERATED refresh, but has no state for a new
  adopted base file.

### 3.5 Functions that call other existing functions

Example: `_physics_process()` calls `_apply_gravity()` and `_handle_jump()` in
the same handwritten script.

- Under copy-on-adopt, keep `_apply_gravity` and `_handle_jump` in the adopted
  base script (unmanaged). The generated hook calls them through normal
  inheritance/dispatch. This preserves behavior without duplicating them.
- Moving a custom function itself into generated blocks risks changing dynamic
  dispatch for calls from the base script, and generated `define_method` cannot
  represent arbitrary parameter lists/return types. Keep custom functions in
  the base during initial adoption.
- If a function is moved, every caller in the base and in other scripts needs
  analysis. Do not assume copying a function body is safe.

### 3.6 Lifecycle methods that call `super` and inherited/overridden methods

All of these require explicit handling; listing them as one blind copy is not
safe:

- **Original override calls `super._ready()` explicitly, then code.**
  Moving the body to a hook while the wrapper also calls `super._ready()` can
  invoke the parent twice. Moving it without the wrapper's `super` may preserve
  order only if the parent call is still in the correct position inside the
  hook and the hook's `super` semantics are validated.
- **Original override calls `super` conditionally or in the middle of the body.**
  Automatically prepending a wrapper `super` changes order/conditions. Mark
  review-required or preserve a thin base method with exact ordering; do not
  auto-adopt in the first phase.
- **Original script overrides a parent lifecycle but intentionally does not call
  `super`.** Current generator would add `super._lifecycle()` if any base chain
  script defines it. After moving the body, the planner must preserve the
  original "do not call parent" decision, for example with explicit dispatch
  metadata or a no-op base stub. Otherwise parent behavior starts running.
- **Top script does not define a lifecycle; parent script does.**
  `collect_base_method_names()` includes the parent method, so the current
  wrapper calls it through `super` when a visual hook exists. That is existing
  coexistence behavior. Adoption must not accidentally treat the inherited
  parent function as the user's function to move.
- **USER_EXTENDS_GENERATED mode.** The user script is on top; the generated
  script is below. If the user's lifecycle method does not call `super`, the
  generated wrapper/hook may not run at all. Adoption must inspect the actual
  top/base chain, not assume `VISUAL_ON_TOP`.

**Recommendation:** in the first adoption implementation, only allow lifecycle
adoption that is provably simple: original function is directly on the
developer top script, has no `super` call, no inherited same-name method needing
special dispatch, no unsupported control-flow transfer risk, and its whole body
converts or becomes raw blocks with exact coverage. All other cases show
"review required" and do not mutate anything.

---

## 4. Comparison of adoption approaches

### Approach A: Full script adoption

Import every supported managed function and declaration into blocks; preserve
unsupported code with raw blocks or preserved regions.

**Current support:** conversion primitives exist for a narrow template set and
raw fallback, but no full-script importer, no declaration/annotation/exports/
signals/constants model, no arbitrary custom signature model, no baseline
bootstrap, and no transaction for base rewrite.

**Assessment:** architecturally possible only after a declaration/preservation
model exists. Full adoption of a typical developer script would either lose
declarations/custom signatures or leave large raw/unmanaged areas. It also
requires changing the original lifecycle function or forking the base script.
This is the highest-risk approach to do first.

### Approach B: Selective function adoption

Developer selects existing functions (starting with lifecycle functions such as
`_physics_process`) to adopt; unselected functions, declarations, signals,
exported variables, and unsupported code stay in a base script.

**Current support:** matcher/converter can convert one body; splitter can find
functions (though it currently classifies lifecycle names as wrappers); no
selection UI or adoption planner.

**Assessment:** best fit for safety requirements. It preserves inheritance,
keeps custom functions intact, limits blast radius, gives a clear per-function
adoption report, and can eventually support full adoption as "select all
eligible functions." It needs an explicit adoption plan and a forked/managed
base script or a fully transactional base edit.

### Approach C: Existing inheritance-based coexistence

Original script remains the base; FlowBlocks adds generated wrappers/hooks.

**Current support:** fully implemented and tested. It preserves all original
code and behavior while allowing visual logic; lifecycle wrappers call `super`
then hooks. It is not a way to turn existing lifecycle bodies into blocks.

**Assessment:** keep this as the default and fallback mode. It remains correct
for users who only want to add visual blocks alongside handwritten scripts, for
empty scripts, and for complex scripts that cannot be safely adopted. It should
not be removed.

### Coexistence of A, B, and C

They can coexist in one coherent architecture:

- **C** is always available and unchanged for existing projects and non-adopted
  scripts.
- **B** is an explicit opt-in operation that creates/manages an adopted chain
  for selected functions while leaving all other code in a base script.
- **A** is not a separate engine; it is B with an explicit selection of all
  eligible functions, plus a future expanded declaration/preservation model.

Recommended decision order:

1. Keep C as default and backward-compatible.
2. Implement B first as explicit, selective, copy-on-adopt or fully
   transactional.
3. Add A later only after declaration/annotation coverage and preservation
   guarantees are complete.

---

## 5. Script ownership and preservation analysis

### 5.1 Identity and headers

Existing generated scripts use a four-line FlowBlocks header in
`generated_script_identity.gd`:

- `# @flowblocks-generated v1`
- `# @flowblocks-source: <source_id>`
- `# @flowblocks-body-sha256: <hash>`
- `# @flowblocks-header-sha256: <hash>`

A handwritten script has no header and no FlowBlocks source ID. The current
planner correctly treats it as a user base in `VISUAL_ON_TOP`. The sync workflow
cannot use that handwritten script directly as the generated source: it requires
the generated file header and source ID.

**Proposed ownership model:** adoption should not pretend a handwritten script is
a generated script. Keep a clear chain:

```text
Generated FlowBlocks script (owns hooks + adopted function bodies, FlowBlocks header)
  extends Adopted base / original base script (owns declarations and unadopted code)
    extends original base class or parent script
```

The generated script gets the existing FlowBlocks identity header. The adopted
base copy, if used, should have explicit recorded provenance (source path,
source hash, adoption operation ID) on `BlockScriptSerialization` or a new
resource metadata block, while remaining separate from generated identity. An
original developer script must remain identifiable and recoverable.

### 5.2 Managed-function baselines

- Baselines are `ManagedFunctionBaseline` resources (`function_name`,
  `section_id`, `source`, `body_hash`, `order`) stored on
  `BlockScriptSerialization.managed_function_baselines`.
- `ScriptSyncChangeDetector.extract_baselines()` creates them from generated
  source; `ScriptSyncCompare` expects them for three-way comparison.
- Production save does not refresh them today. Adoption must create baselines
  for adopted lifecycle/hook functions and later import/save tasks must refresh
  them. If baselines are absent, the comparator still classifies functions as
  new/conflict but cannot perform intended three-way detection safely.
- Baselines should cover only functions in the generated managed side. Base
  unmanaged functions should not be listed as managed baselines unless a later
  phase intentionally makes them managed.

### 5.3 Preserving declarations and unsupported code

- **Variables/constants/signals/exports/annotations:** keep in the base script.
  Current `VariableDefinition` only stores `var_name` and `var_type`; generator
  emits `var name: Type` without initializers, `@export`, `@onready`, annotations,
  signals, constants, enums, inner classes, getters/setters, or `class_name`.
  Do not copy these into the generated FlowBlocks file.
- **Custom functions:** keep in base initially. Their parameter/return
  signatures and annotations are not representable in current generated custom
  methods.
- **Lifecycle body unsupported statements:** convert matched statements to
  blocks and unmatched statements to `raw_code` blocks. Keep source coverage
  complete; if conversion cannot cover the body exactly, stop safely instead of
  dropping code.
- **Comments and formatting:** matched blocks regenerate canonical code; raw
  blocks preserve source text except line-ending normalization and
  re-indentation. If exact formatting preservation is required for unsupported
  code, raw blocks are the mechanism, but raw source inside a hook is still
  re-indented by `RawCode.indent_source()` and CRLF becomes LF. This must be
  validated against the acceptance rule or adoption must stop for code that
  cannot be preserved acceptably.
- **Top-level unsupported code:** `raw_code` is a statement block and is not a
  top-level entry in `generate_coexistence_script()` (the generator only walks
  entry ASTs). Top-level unsupported code must stay in the base script or be
  stored as `PreservedCodeRegion` and emitted via section layout. Do not put the
  same code in both the base and a preserved region: that can duplicate
  declarations/functions and fail parsing.
- **Existing generated scripts and previously adopted scripts:** planner already
  detects `VISUAL_ON_TOP`, `USER_EXTENDS_GENERATED`, multiple generated scripts,
  invalid headers, source-ID mismatch, missing generated files, and legacy
  mode. Adoption must reject ambiguous chains and not overwrite an existing
  generated file owned by another source ID. `generated_script_store.gd`
  `write_validated()` has path-collision, header, source-ID, user-modified
  confirmation, atomic temp-write, backup, and rollback checks; reuse it for
  generated output and adapt the same safety rules for any adopted base copy.
- **Original script preservation / reversing adoption:** prefer copy-on-adopt
  so the original file is never modified and can be reattached on undo/cancel.
  If in-place base editing is chosen, extend transaction snapshots to include
  original file existence/content and restore it on undo/failure. Never leave a
  half-written base script or an orphaned generated file.

### 5.4 Undo/redo and transaction gaps

Existing `commit_editor_with_undo()` / `apply_editor_transaction_state()`:

- preflight-check generated path and existing file;
- snapshot target script, target script properties, `BlockScriptSerialization`
  fields (`generated_script*`, trees, preserved regions, version), generated
  file existence/content;
- apply file and script state with rollback on failure;
- register `BlockCode.apply_coexistence_transaction(new_state, old_state)` as
  do and reverse as undo.

It does **not** snapshot:

- an arbitrary user/base script file (needed for in-place function removal);
- a new adopted base script path/file;
- new adoption provenance metadata on `BlockScriptSerialization`.

Undo/redo support therefore requires extending the transaction state or using
copy-on-adopt where all new content is in new managed files and undo removes
them and restores the old script pointer. Scene persistence and restore of
original script attachment/properties must be tested with actual UndoRedo.

---

## 6. Existing Phase 4B-4E infrastructure: reusable vs gaps

| Component | Existing support | Gaps for adoption | Recommendation |
|---|---|---|---|
| `gdscript_tokenizer.gd` | Lossless tokens with exact offsets, comments, strings, newlines; no semantic validation | No GDScript semantic validation; treated as lexical primitive | Reuse unchanged. |
| `gdscript_statement_parser.gd` | Lossless indentation-aware statement tree; `reconstruct_source()` exact; `get_function_name()` handles plain/static functions; body ranges | Not a full GDScript AST; annotation/decorator-prefixed functions may not be recognized by `get_function_name()`; no type/signature model | Reuse; add adoption planner guards/tests for annotations and decorators. Extend only if evidence requires. |
| `source_coverage.gd` | Verifies all non-whitespace ranges covered, no overlaps/gaps, exact reconstruction | Source must be represented in segments; does not decide semantic safety | Reuse unchanged as mandatory preflight gate. |
| `managed_function_splitter.gd` | Splits generated or arbitrary text into header/scaffolding/managed/unmanaged, with unmanaged regions and section links; no header also works | Hard-codes `_ready`, `_process`, `_physics_process` as wrapper scaffolding; managed names must be explicit; does not classify adoption candidates/signatures/declarations subtly | Reuse for generated split; add separate adoption classifier or optional split options; do not change default wrapper behavior. |
| `block_template_catalog.gd` | Exact templates for print/move_and_slide/queue_free/add_to_group/break/continue, some setters, if/elif/else/while/for number, input/value expressions, multiline CharacterBody2D move | Small set; exact formatting/syntax only; no arbitrary expressions/calls/annotations | Reuse; expand incrementally. Raw fallback must remain allowed. |
| `gdscript_block_matcher.gd` | Full body matching, source coverage verification, raw fallback for unsupported/ambiguous/trivia, compound children | Only matches catalog; `match_body` is body-only; no top-level declarations/functions | Reuse for one selected function body; keep as sync/adoption shared primitive. |
| `gdscript_to_block_converter.gd` | Converts matcher items to `BlockAST` with ordered nodes, matched values, raw code, error propagation | No production caller; no ASTList/entry creation or canvas positioning; no declaration support | Reuse as core conversion step in import/adoption; add adoption orchestrator around it. |
| `raw_code.gd` / `RawCodeBlock` / `BlockAST` raw handling | Opaque statement block; preserves text, indentation helper; serialization reload tested | Statement-only, no structured editing, CRLF normalized, not top-level in generator | Reuse for unsupported body statements; validate formatting/semantics; use preserved regions/base for top-level code. |
| `preserved_code_region.gd` + `script_section_layout.gd` | Stores top-level unmanaged regions with ordering links; generator merges them; applier snapshots for undo | Not populated in production; may not preserve exact whitespace; no provenance; can duplicate base code if used without removing it there | Reuse after adoption planner explicitly assigns preserved regions; never duplicate code retained in base. |
| `managed_function_baseline.gd` + `script_sync_change_detector.gd` | Resource model, extract baselines from generated source, detect changed/new/removed per managed function, replace baselines helper | Production save does not extract/refresh; assumes generated-managed function names; no adoption bootstrap | Reuse; adoption must call extraction after success and extend save/import flows to refresh. |
| `script_sync_compare.gd` | Read-only generated visual source generation, per-function three-way classification for changed/added/removed/conflict, deterministic output; compare works on arbitrary sources if given explicit names/baselines | Defaults expect baselines and generated managed names; no adoption semantics for lifecycle base functions; wrapper-only changes are not managed | Reuse comparator for managed hooks/custom functions after adoption; add separate adoption preflight/comparison rather than overloading it initially. |
| `script_sync_workflow.gd` | Read-only `prepare_sync()` validating plan/saved scene/generated file/inline snapshot/source ID; status classification; UI entry | Refuses legacy/invalid/missing generated; requires saved generated header/source ID; does not read base user script; no adoption bootstrap | Reuse for existing sync; extend or add an explicit adoption workflow/preflight that prepares ownership first; never make `prepare_sync()` silently mutate. |
| `generated_script_identity.gd` / `generated_script_store.gd` / `generated_script_validator.gd` | Header/hash identity, managed path, atomic writes, backup/rollback, collision/source-ID checks, GDScript parse validation | No provenance metadata for an adopted base copy; no snapshot/rollback for a base copy; validator validates generated source only | Reuse for generated file; extend ownership metadata/transaction for adopted base. |
| `script_coexistence_applier.gd` | `generate_for_block_code()`, `commit_editor()`, `commit_editor_with_undo()`, plan/collision/validation, generated write, script attach, `apply_editor_transaction_state()`, property snapshot, USER_EXTENDS_GENERATED refresh | Transaction does not snapshot user/base script file or new adopted base files; no adoption entry point; `_apply_editor_script()` mode handles only current modes | Reuse generation/transaction pattern; extend for copy-on-adopt or base-rewrite transaction. |
| `block_script_serialization.gd` + `BlockSerialization` | Serializes trees, preserved regions, baselines, variables, generated metadata; raw block support | Variable model lacks initializer/export/annotation; custom method signature metadata absent; no adoption provenance; version schema currently only legacy/new generated metadata | Extend with optional backward-compatible fields for adoption provenance/ownership; do not change existing defaults. |

**Key conclusion on entering the sync workflow:** a previously unmanaged script
cannot enter `prepare_sync()` safely today because there is no generated file
with a valid FlowBlocks source ID and no stored baseline. Adoption must first
create a managed ownership record, generated output with valid header, and
baselines. Until then, the correct behavior is to keep the script as an
unmanaged base in `VISUAL_ON_TOP` mode.

---

## 7. Recommended architecture

### 7.1 Recommendation

Adopt **Approach B (selective, explicit, opt-in)** first, while keeping
**Approach C as the default coexistence mode**. Do not replace inheritance
wrappers and do not implement full-script adoption in the first step.

Architecture:

1. Keep the original handwritten script as the base for existing coexistence.
   For an explicit adoption, preserve the original file untouched and create a
   managed adopted base copy plus the existing FlowBlocks generated script (or,
   if product owners require in-place editing, implement a full base-file
   transaction first; copy-on-adopt is safer and easier to undo).
2. Keep declarations (exports, annotations, variables, constants, signals,
   custom functions, unselected lifecycle methods) in the adopted base copy.
3. Move/convert only selected lifecycle bodies into generated FlowBlocks hooks.
   Keep block conversion and raw-code fallback inside those hooks.
4. Record lifecycle dispatch explicitly in adoption/generation metadata so the
   generator does not blindly add `super` for adopted methods. Do not execute a
   moved body through both base `super` and hook.
5. Establish a real generated identity (existing header/source ID) and managed
   baselines on success. If adoption fails at any validation/write/attach step,
   leave original scripts, generated files, scene attachment, and
   `BlockScriptSerialization` unchanged.
6. Keep unselected runtime code unmanaged. For complex functions, inherited
   lifecycle overrides, explicit `super` calls, annotations/decorators, or
   unsupported formatting that cannot be preserved under the chosen policy,
   stop with a clear report instead of guessing.

### 7.2 Script/inheritance diagram

Current coexistence (Approach C, unchanged):

```text
Scene node (top script = generated G)
  |
  +-- G: res://generated/flowblocks/.../player_blocks.gd
  |     extends "res://player.gd"
  |     func _ready(): super._ready(); _flowblocks_on_ready()
  |     func _physics_process(delta): super._physics_process(delta);
  |         _flowblocks_on_physics_process(delta)
  |     func _flowblocks_on_*: visual FlowBlocks code
  |
  +-- U: res://player.gd extends CharacterBody2D
        // All existing handwritten code stays here.
        // It runs through super, once.
        func _physics_process(delta):
            gravity/jump/horizontal/move_and_slide()
```

Proposed selective adoption (Approach B, copy-on-adopt):

```text
Scene node (top script = generated G)
  |
  +-- G: generated FlowBlocks script (valid FlowBlocks header)
  |     extends "res://generated/flowblocks/.../player_adopted_base.gd"
  |     func _physics_process(delta):
  |         _flowblocks_on_physics_process(delta)
  |         // no super for adopted body unless dispatch plan proves it
  |     func _flowblocks_on_physics_process(delta):
  |         // converted blocks + raw blocks for unsupported statements
  |
  +-- B: adopted base copy (managed ownership metadata)
  |     extends CharacterBody2D  // the original script's base target
  |     // declarations, annotations, custom functions, unselected code
  |     // adopted _physics_process removed or replaced by explicit dispatch stub
  |
  +-- O: original res://player.gd (untouched on disk; not in active chain)
        // preserved for recovery, diff, and undo/cancel
```

Disabling the copied lifecycle in B is what prevents double execution. If the
original script's base target is another developer script instead of a native
class, B must extend that same base target and the planner must handle inherited
lifecycle dispatch explicitly.

### 7.3 Lifecycle rules for the first implementation

- Support only lifecycle methods (`_ready`, `_process`, `_physics_process`)
  first. Do not adopt custom functions or declarations yet.
- Require the lifecycle method to be defined directly on the developer top
  script (`VISUAL_ON_TOP` only initially).
- Reject/flag for review:
  - any explicit `super` call in the adopted body;
  - inherited same-name lifecycle methods where parent execution semantics are
    ambiguous;
  - `USER_EXTENDS_GENERATED`, legacy mode, multiple generated scripts, invalid
    generation chains, or an existing generated file with another source ID;
  - body parse/coverage failures or content that cannot be represented safely;
  - existing generated or adopted scripts with conflicting ownership/baselines.
- Prefer a thin dispatch stub or explicit generator metadata over blindly
  changing `super` behavior. Prove the dispatch with runtime execution-count
  tests before allowing adoption.
- Keep all custom helper functions in B and confirm inherited calls work.
- Require saved scene and valid base script path. An empty path is not enough
  to locate files; keep the current `unsaved` rejection.

---

## 8. Proposed implementation phases and task order

These are proposed future tasks. They are not implemented here and do not start
Task 4E-5.

### Phase 4E-A-0: This investigation (complete)

- Inspect current `dev`, identify existing coexistence/sync behavior, gaps, and
  safe architecture.

### Phase 4E-A-1: Read-only adoption analysis/preflight (smallest safe first phase)

Deliverable: an adoption planner module that never writes files, scripts,
resources, or scene state. Example shape: `adoption_plan()` returning structured
candidates and reasons.

Inputs: target node, existing script path/source, `BlockScriptSerialization`,
scene path, existing chain/mode. Output:

- script chain and mode;
- source path(s), hash, and whether a generated/adopted script already exists;
- declarations/annotations/unmanaged content inventory;
- lifecycle and custom function list;
- per-function eligibility: convertible / preserve in base / review required /
  blocked, with reasons;
- explicit lifecycle dispatch warnings (`super`, inherited overrides,
  `USER_EXTENDS_GENERATED`, legacy, multi-generated, header/source-ID errors);
- proposed future ownership changes as a dry-run report only.

Reuse `Tokenizer`, `StatementParser`, `ManagedFunctionSplitter`,
`SourceCoverage`, `Matcher`, `Planner`, `GeneratedScriptIdentity`, and
`Generator` in memory only. Add tests for both scenarios and rejection cases.
No UI mutation, no undo action, no generated-file write.

**Why smallest safe:** it gives evidence and a testable contract before any
mutation, exposes all safety blockers, and can be reviewed without risking
developer scripts.

### Phase 4E-A-2: Explicit adoption selection/report UI

- Show functions that will be adopted/preserved/left unmanaged and warnings.
- Require explicit user selection and confirmation.
- Disable adoption for blocked/ambiguous cases.
- Continue to offer existing coexistence (C) as-is.

### Phase 4E-A-3: Ownership/provenance and copy-on-adopt writer

- Add backward-compatible adoption provenance fields (optional metadata) to
  `BlockScriptSerialization` or a companion resource.
- Create adopted base copy and generated file atomically; leave original file
  untouched; reject path collisions and source-ID conflicts.
- Snapshot and rollback all newly created files on failure.

### Phase 4E-A-4: Lifecycle extraction and dispatch-safe rewrite

- Move only selected lifecycle bodies into generated hooks via matcher/
  converter/raw fallback.
- Remove/neutralize adopted lifecycle in adopted base copy; prevent double
  execution; preserve declaration/custom-function inheritance.
- Handle/reject `super`, inherited, and `USER_EXTENDS_GENERATED` cases according
  to the agreed policy; validate both generated and adopted base parse.

### Phase 4E-A-5: Transaction and undo/redo integration

- Extend applier transaction states for adopted base creation/removal and
  metadata; restore original script attachment, properties, and files on
  failure/undo.
- Verify redo reapplies the same ownership metadata and files.

### Phase 4E-A-6: Baseline and sync bootstrap

- Extract managed baselines for adopted hooks/functions after success.
- Make save/import paths refresh baselines (currently missing in production).
- Extend sync preparation for adopted ownership while keeping
  `prepare_sync()` read-only and backward compatible; preserve existing
  generated-script behavior.

### Phase 4E-A-7: Expanded preservation/declaration support and hardening

- Broaden template catalog and declaration/preservation support only after
  lifecycle adoption is proven safe.
- Add full-script selection later as an extension of selective adoption.

---

## 9. Risks, unresolved questions, and required tests

### 9.1 Risks

1. **Double execution of lifecycle logic.** Copying a base lifecycle into a hook
   while leaving `super` calls exposes the user to duplicate movement/input
   effects. This is the primary safety blocker.
2. **Changed `super` / inherited dispatch semantics.** Moving a function out of
   the base changes which parent calls run, especially when the original
   override called `super`, skipped `super`, or inherited the method.
3. **Declarations cannot survive regeneration.** Exported variables,
   annotations, signals, constants, enums, `class_name`, getters/setters, typed
   declarations, and custom function signatures are not representable by the
   current generator. Keep them in base.
4. **Formatting and preservation limits.** Matched blocks regenerate canonical
   code; raw blocks normalize line endings and re-indent. Top-level regions use
   section layout that adds separators. Exact preservation must be proven or
   adoption must stop safely.
5. **Duplication between base and preserved regions.** If retained base code is
   also written as a preserved region, generated scripts can fail with duplicate
   declarations and changes can diverge. Ownership must assign each segment to
   exactly one side.
6. **Missing baselines and generated identity.** Existing sync workflow cannot
   process a handwritten script with no generated header/source ID/baselines.
   Production save does not populate baselines. Without bootstrap, comparison
   cannot be trusted for adoption.
7. **Transaction/undo gaps.** Current applier cannot roll back edits to an
   arbitrary user script file or newly created adopted base files. Undo/redo
   must include all changed files and metadata.
8. **External references to original script.** In-place rewrite changes
   behavior for every scene/preload using that script. Copy-on-adopt limits
   scope to the adopted node but creates a fork that can diverge from the
   original file; the user must understand this.
9. **Script caching and resource reload.** Godot loads scripts with resource
   cache; validation and attachment need careful `ResourceLoader` cache handling
   (existing applier already tries replace/ignore modes). Adopted files add more
   reload/rollback points.
10. **User edits after adoption.** Changes to original file, adopted base, or
    generated file can diverge. Future sync must define which script is
    managed and which base edits remain unmanaged.
11. **Legacy/backward compatibility.** Keep legacy v0 paths, existing generated
    files without new optional metadata, `VISUAL_ON_TOP`,
    `USER_EXTENDS_GENERATED`, and current FlowBlocks projects working without
    migration.
12. **Default template assumptions.** Godot templates can vary by node type,
    engine version, and project/user templates. Use parsed code, not fixed
    comment text.

### 9.2 Unresolved product/architecture questions

- Should adoption preserve the original file untouched (copy-on-adopt) or
  rewrite it in place at the same resource path? (Recommendation: copy-on-adopt
  first; requires user-visible explanation that the node now uses an adopted
  base copy.)
- After adoption, is the adopted base copy considered developer-editable
  unmanaged code, or FlowBlocks-owned? How should edits to it appear in future
  synchronization?
- Do we allow adoption of lifecycle functions only in the first increment, or
  also a whitelist of simple custom functions? (Recommendation: lifecycle
  only.)
- What is the exact policy for `super` calls in adopted lifecycle bodies:
  reject, preserve order with a stub, or transform to explicit parent calls?
  This must be decided by tests in Godot, not assumed.
- Does "preserve unsupported code exactly" require exact bytes (including CRLF
  and quote formatting), or semantic/lexical preservation? Current generators
  normalize line endings and canonicalize matched code.
- What should happen to an already-generated script owned by another source ID
  or with user modifications? (Existing store rules block or require
  confirmation; adoption should not override without explicit confirmation,
  and probably should refuse cross-source-ID paths.)
- Should adopted projects keep using `BlockScriptSerialization.version = 1` with
  optional adoption metadata, or introduce a separate schema/version? Preserve
  old readers as far as possible.

### 9.3 Required future tests

**Adoption planner (read-only, unit):**

- Empty script (`extends CharacterBody2D` only) -> no adoption needed / safe
  preserve.
- Default Godot template skeleton with `pass`/comments -> recognized as
  boilerplate; no accidental code loss.
- Developer script with `_ready`, `_physics_process`, vars, `@export`, signals,
  constants, comments, custom helpers, conditional/loop/unsupported statements
  -> correct inventory and per-function eligibility.
- Supported vs unsupported bodies -> conversion/raw fallback counts and complete
  source coverage.
- Annotated/decorated functions, typed parameters/returns, inner classes, enums,
  `@onready`, signals -> correctly preserved or blocked.
- `VISUAL_ON_TOP`, `USER_EXTENDS_GENERATED`, `LEGACY`, missing generated path,
  unsaved scene, missing/unreadable script, multiple generated scripts, invalid
  header, source-ID mismatch, pre-existing generated file with user edits.
- Existing generated/adopted script already present -> no overwrite without
  explicit path.

**Lifecycle execution (runtime integration tests with temporary scripts):**

- Current C behavior remains unchanged: base `_physics_process` runs once via
  `super`, hook runs once.
- Adopted `_physics_process` with no `super`: generated body runs hook once;
  base/adopted-base original no longer runs; old body does not run twice.
- Adopted `_ready` / `_physics_process` calling a base custom helper: helper
  runs correctly through inheritance.
- Original override that intentionally does not call parent `super`: parent
  lifecycle must not start running after adoption.
- Original body with explicit `super` (start/middle/conditional): rejected or
  precisely preserved according to the chosen policy; prove execution counts.
- Original script with inherited parent lifecycle and no own override: parent
  runs at most once and is not treated as an adopted candidate.
- `super` inside hook / generated validator behavior: validate accepted and
  rejected cases.
- `USER_EXTENDS_GENERATED` top script without `super`: existing current behavior
  documented; adoption blocked.

**Preservation and serialization:**

- Unsupported statements remain exact raw text in generated hook after
  generation, save, reload, re-import; verify comments, blank lines, indentation,
  CRLF policy, and source coverage.
- Top-level variables/constants/signals/exports/annotations/custom functions
  remain byte/semantically intact in adopted base; generated script parses.
- No duplicated declarations between adopted base and preserved regions.
- `BlockScriptSerialization` round-trip saves/loads adoption metadata,
  baselines, preserved regions, and trees; old resources load unchanged.
- Existing generated script reload and undo/redo tests still pass.

**Transaction/undo/failure:**

- Failure injected at each step: validation, adopted base write, generated
  write, script attachment, metadata update -> original script file, generated
  files, node script attachment, properties, and block script are unchanged.
- Undo restores original script attachment and deletes/restores new files;
  redo reapplies; scene save/reload works.
- Cancel during different stage leaves no orphan files.
- Existing UserModified/PathCollision/SourceIdMismatch/write-atomic rollback
  behavior still passes.

**Sync bootstrap and compatibility:**

- After adoption, generated script has valid header/source ID and baselines;
  `prepare_sync()` returns aligned/no changes for unchanged state.
- Edit adopted hook -> `script_only_changed` / ready; edit visual graph ->
  visual-only; both differently -> conflict/requires_review.
- Edits in unmanaged adopted base do not appear as managed hook changes; define
  and test expected behavior.
- Save/import refreshes baselines without breaking existing generated files.
- Existing Phase 4E-2/3/4 tests (including 280-test suite) remain green.

---

## 10. Existing vs proposed capability summary

| Capability | Existing on `dev` now | Proposed future |
|---|---|---|
| Existing script is kept as base and inherited | Yes, `VISUAL_ON_TOP` / `USER_EXTENDS_GENERATED`; tested | Keep unchanged as default |
| Generated lifecycle wrappers call base via `super`, then hooks | Yes, `script_generator.gd`; tested | Keep for non-adopted functions |
| Existing lifecycle body appears as blocks | No; remains in base; splitter treats lifecycle as wrapper | Selective adoption moves supported bodies to hooks with raw fallback |
| Existing declarations/custom functions preserved | Yes, by leaving original base in chain | Keep in adopted base copy; not generated from blocks yet |
| GDScript tokenizer/parser/coverage | Yes, lossless primitives; tested | Reuse unchanged as preflight |
| GDScript body conversion | Primitives exist, limited catalog, raw fallback; tested in isolation; no production caller | Build adoption/import orchestrator around them |
| Handwritten script enters three-way sync | No; workflow only reads generated script header/source ID/baselines | Bootstrap generated identity/baselines after adoption |
| Baselines created/refreshed on save | No production caller of extract/replace baselines | Add after adoption/import and save integration |
| Preserved top-level regions created on save | No production caller; generator/layout/applier support retrieval | Adoption planner assigns preservation; avoid base duplication |
| Transaction covers generated file + target script + serialization | Yes, applier undo/redo and rollback tests | Extend for adopted base/new files or use copy-on-adopt and undo file deletion |
| Lifecycle double-execution protection | Current C inherits once via `super`; no adoption path yet | Explicit dispatch metadata/stub and execution-count tests |
| Full-script adoption including exports/signals/annotations | No | Later phase after declaration/preservation model |

## Final recommendation

Keep the current inheritance-based coexistence as the default and preserve its
working lifecycle wrappers. Add an explicit, read-only adoption planner first,
then selective lifecycle adoption using copy-on-adopt or a fully transactional
base rewrite. Do not move a function and leave it called through `super`.
Establish generated identity and managed baselines as part of adoption, and
leave complex declarations/custom functions in the base copy until the
representation model supports them.

The smallest safe first implementation phase is **Phase 4E-A-1: read-only
adoption analysis/preflight**, with no file, script, scene, resource, or undo
mutation, backed by source-coverage and dispatch-safety tests.
