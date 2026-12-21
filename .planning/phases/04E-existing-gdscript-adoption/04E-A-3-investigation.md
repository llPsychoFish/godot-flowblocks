# Phase 4E-A-3 Investigation and Design: Adoption Ownership and Copy-on-Adopt Writer

Status: design and investigation only. No production code, tests, scenes, or
existing planning documents are changed by this task.

This document follows `.planning/phases/04E-existing-gdscript-adoption/04E-A-investigation.md`
and the completed Phase 4E-A-1 preflight and Phase 4E-A-2 selection/report UI.
It prepares Phase 4E-A-3 before implementation.

## 1. Scope boundary

Phase 4E-A-3 establishes ownership and safe copy behaviour only.

In scope:

- Copy the developer script into a managed adopted base file without changing the
  original file.
- Create and validate the generated FlowBlocks ownership script that extends the
  adopted base copy.
- Record adoption provenance and existing generated metadata in
  `BlockScriptSerialization`.
- Seed managed-function baselines for the generated ownership script.
- Make every failure atomic with rollback of files, scene attachment, node
  properties, and serialization state.

Out of scope for this task:

- No lifecycle body extraction or removal from the adopted base copy.
- No generated hook bodies from adopted lifecycle functions.
- No runtime dispatch changes, including `super` call changes.
- No new adoption UI or save/manual workflow. The Phase 4E-A-2 confirm action
  stays read-only.
- No full UndoRedo history action (Phase 4E-A-5).
- No baseline refresh on every normal editor save (Phase 4E-A-6).
- No changes to existing coexistence (`VISUAL_ON_TOP`, `DIRECT`,
  `USER_EXTENDS_GENERATED`, or legacy) for non-adopted scripts.

In Phase 4E-A-3, selected lifecycle bodies remain in the adopted base copy.
The generated ownership script uses the existing coexistence generator, so
existing wrappers still call `super` once. The selected lifecycle logic must
therefore run exactly once, not twice. A generated hook must not receive a
copy of the selected lifecycle body in this phase.

## 2. Current infrastructure and gaps

Existing code inspected for this design:

- `script_inheritance_planner.gd` resolves `DIRECT`, `VISUAL_ON_TOP`,
  `USER_EXTENDS_GENERATED`, and `LEGACY`, and computes generated paths and
  `source_id` through `GeneratedScriptIdentity.generated_path_for()`.
- `script_adoption_preflight.gd` already reports blockers, review items,
  warnings, function classifications, script path and hash, relative resource
  paths, `class_name` conflicts, reference scan limitations, and proposed
  copy-on-adopt changes without writing anything.
- `script_adoption_selection.gd` and `script_adoption_dialog.gd` handle explicit
  function selection, review acknowledgement, confirmation, and read-only
  reports.
- `script_coexistence_applier.gd` generates, validates, writes, attaches, and
  rolls back generated scripts. It snapshots the target script, node properties,
  generated file state, and limited serialization fields. It does not snapshot
  a new adopted base file, baselines, or adoption provenance.
- `generated_script_identity.gd` defines the generated header, body hash,
  source ID, managed root, and path generation.
- `generated_script_store.gd` provides atomic generated-file writes, collision
  checks, source-ID checks, backups, and rollback helpers.
- `script_sync_change_detector.gd` extracts `ManagedFunctionBaseline` resources
  from generated source when managed function and hook names are supplied.
- `managed_function_splitter.gd` treats lifecycle wrappers as scaffolding and
  classifies explicitly named hooks and methods as managed functions.

Gaps that Phase 4E-A-3 must fill:

1. There is no deterministic adopted-base path and no exact-byte copy writer.
2. There is no adoption provenance field or resource.
3. Existing transaction states do not track adopted-base files, baselines, or
   provenance.
4. Generated-file validation accepts only FlowBlocks generated headers; an
   adopted base copy must stay a handwritten-style script and must not be
   mistaken for a generated file.
5. Baselines exist as data but no production path seeds them.
6. `ScriptSyncWorkflow.prepare_sync()` requires a valid generated file header
   and matching source ID, so ownership must create that identity before sync
   can inspect an adopted workspace.

## 3. Proposed ownership chain

For an eligible developer script `O`:

```text
Scene target node
  top script = G: res://generated/flowblocks/.../<node_slug>_blocks.gd
      # @flowblocks-generated v1 header
      extends "res://generated/flowblocks/.../<node_slug>_adopted_base.gd"
      existing FlowBlocks wrappers and hooks only
      (no adopted lifecycle body in Phase 4E-A-3)

  base script = B: res://generated/flowblocks/.../<node_slug>_adopted_base.gd
      extends <same base target as O>
      exact copy of O in Phase 4E-A-3
      declarations, custom functions, unselected functions, and selected
      lifecycle functions all stay here

  original script = O: res://example/player.gd
      untouched on disk and no longer in the active script chain after success
```

Key properties:

- `O` is read-only input. It is never opened for write, renamed, or truncated.
- `B` is an exact byte copy of `O` in Phase 4E-A-3. Because `B` is a copy in a
  managed directory, declarative code and unselected functions are retained
  without parsing and re-emitting the whole script.
- `G` extends the managed path of `B`. External references to `O` continue to
  use `O`; this is a copy-on-adopt fork and must be shown as a warning.
- `G` has the existing FlowBlocks header and source ID. `B` has no FlowBlocks
  generated header, so it remains the developer base script.
- Both `B` and `G` are under `Identity.GENERATED_ROOT` and use the same
  deterministic scene/node slug and short hash suffix. A new identity helper
  should derive both paths from the same input so they cannot drift.
- The target node is attached to `G` only after both files validate.

### Proposed adopted-base path

```text
scene:     res://example/player.tscn
node path: Player
generated: res://generated/flowblocks/example/player/Player_<12-char-hash>_blocks.gd
base:      res://generated/flowblocks/example/player/Player_<12-char-hash>_adopted_base.gd
```

`GeneratedScriptIdentity` should provide a shared helper for the adopted-base
path and reject paths outside the managed root. The writer must also reject:

- original path equal to generated or adopted-base path;
- original path already inside the managed generated root;
- an adopted-base path equal to the generated path;
- any existing file at either target path for a first adoption.

## 4. Point 1: Copy the original without modifying it

Recommended copy contract:

1. Read the original file as raw bytes with `FileAccess.get_file_as_bytes()` (or
   an equivalent direct buffer read). Do not read and rewrite through text
   conversion.
2. Compute a SHA-256 hash of the exact original bytes for provenance and for
   stale-source checks. Keep this separate from the canonical text hash used by
   `GeneratedScriptIdentity.compute_body_hash()`.
3. Write the adopted base as raw bytes with an atomic writer:
   - write to `.tmp`;
   - read back and verify byte hash and byte equality;
   - rename into place only after verification;
   - refuse to overwrite an existing file.
4. Decode the bytes as UTF-8 only for validation and analysis. Do not write the
   decoded string back to the adopted base during copy.
5. Snapshot original metadata before any file operation: original path, byte
   hash, size, and read-only availability. The writer must have no code path
   that opens `O` with `WRITE`.

Why raw bytes: this preserves declarations, comments, annotations, formatting,
line endings, BOM/UTF-8 details, and unselected functions exactly. A text
round-trip can normalize or re-indent content and would violate the safe-copy
contract.

The adopted base writer should have its own store helper, or extend the
generated store with a non-generated byte-copy API. It must not use
`GeneratedScriptStore.write_validated()`, because that method requires a
FlowBlocks generated header and would reject or misclassify `B`.

## 5. Point 2: Retain declarations and unselected functions

In Phase 4E-A-3, retention is automatic because `B` is an exact byte copy of
`O`. This includes:

- top-level variables, constants, signals, enums, inner classes, getters and
  setters;
- `@export`, `@onready`, and other annotations;
- custom functions with their original signatures;
- unselected lifecycle functions and blocked/preserved functions;
- comments, blank lines, trailing newlines, and line endings.

Because Phase 4E-A-3 does not extract or rewrite functions, this phase must not
use `ManagedFunctionSplitter` sections or `PreservedCodeRegion` to rewrite `B`.
Preserved regions remain for the generated side and are not duplicated into
`B`.

Phase 4E-A-4 extraction contract (designed here, not implemented here):

- Use tokenizer/parser offsets to identify the complete source range of each
  selected function in `B`.
- Validate that the selected function is defined once, directly on the
  developer top script, is a supported lifecycle name, and matches the
  confirmed selection.
- Splice out or replace only the selected function ranges. Copy every byte
  outside those ranges unchanged. Do not regenerate the whole base file.
- Preserve unsupported statements inside a moved lifecycle through the existing
  matcher/converter raw-code fallback, with complete source coverage; stop
  safely if coverage is incomplete.
- Keep custom helpers in `B` so generated hooks call them through normal
  inheritance.
- Reject or review `super` calls, inherited lifecycle overrides, annotations on
  the function, `USER_EXTENDS_GENERATED`, and any dispatch case that cannot be
  proven safe before modifying `B`.
- Validate both `B` and `G` after extraction. Add runtime execution-count tests
  that prove each adopted lifecycle action runs exactly once.

That extraction and dispatch work must remain a separate, later task.

## 6. Point 3: Selected lifecycle functions in Phase 4E-A-3

Phase 4E-A-3 accepts a confirmed Phase 4E-A-2 selection report, but treats the
selection as intent and provenance data only.

Writer validation before any write:

- the selection report is confirmed;
- at least one function is selected;
- no blocked or preserved function was selected;
- every review-required selected function was explicitly acknowledged;
- the selection's preflight source hash and script path match a fresh preflight
  result immediately before writing;
- the script has not changed since preflight; otherwise return a
  `stale_preflight`/`source_changed` error and write nothing.

Phase 4E-A-3 generated script:

- Use the existing `ScriptGenerator.generate_coexistence_script()` with a
  context whose extends target is `B`'s managed path.
- Existing wrappers may call `super` for lifecycle methods present in `B`.
- Do not copy a selected lifecycle body into a generated hook yet.
- Do not remove the selected function from `B` yet.
- Do not change `super` call generation or runtime `apply_runtime()` dispatch in
  this task.

Result: all original lifecycle bodies stay active in `B` through the existing
wrapper path. The generated visual hooks contain only the existing visual block
graph. Selected functions are recorded as pending ownership intent in
provenance with an explicit state such as `ownership_ready`; they are not
reported as extracted or adopted bodies.

This makes Phase 4E-A-3 independently testable: copy correctness, ownership
metadata, generated identity, baselines, and rollback can be verified without
changing lifecycle execution semantics.

## 7. Point 4: Handling `class_name`, `@tool`, preloads, paths, and references

Recommended Phase 4E-A-3 policy, using existing preflight findings:

| Construct | Preflight finding | Phase 4E-A-3 policy | Reason |
|---|---|---|---|
| `class_name Foo` | `class_name_copy_conflict` blocker | Block adoption; do not copy or strip | A copy in the managed directory would duplicate a global class name. Stripping it would change type resolution and references. Keep the original script and report the blocker. |
| Relative `extends` path | `relative_extends` blocker | Block | After copying to a new directory, the relative path resolves from a different folder. |
| Relative `preload`/`load` path | `relative_resource_path` blocker | Block | Same path-resolution break after copying. |
| Dynamic `load(expr)` | `dynamic_resource_path_requires_review` review item | Block in Phase 4E-A-3 | The writer cannot prove the runtime path remains valid from the managed directory. |
| `get_script()` / `resource_path` use | `script_path_sensitive_code` review item | Block in Phase 4E-A-3 | Copying to a new path changes observable script path information immediately. |
| `@tool` script | `tool_script_requires_review` review item | Preserve only in `B`; never copy `@tool` into `G`. Block initial ownership writer until an editor test proves inherited tool execution through `G -> B` is identical; revisit explicitly later. | Tool scripts execute in the editor. A silently copied tool base could change editor state. This is a conservative Phase 4E-A-3 gate, not a claim that `@tool` is permanently unsupported. |
| Absolute `preload("res://...")` | Preserved by preflight | Allow; copy bytes unchanged | Absolute resource paths stay valid after the copy. Shared resources are not modified. |
| External references to `O` | `external_script_references` review item, plus `reference_scan_limitations` warning | Do not rewrite references. Require explicit acknowledgement of the review item and `uid://` limitation before copy; record acknowledgements in provenance. | Other scenes/scripts continue to use `O`. The user must understand that `B`/`G` is a separate fork and that UID-only references may be missed by the scan. |
| Existing generated chain, `USER_EXTENDS_GENERATED`, legacy, or unsaved scene | Existing preflight blockers/review findings | Block ownership writer | Phase 4E-A-3 is only for a plain saved `VISUAL_ON_TOP` developer script with no generated script already in the chain. |
| Function `super`/inherited override review items | Per-function `review_required` | Require the Phase 4E-A-2 review acknowledgement; keep function in `B` in A-3 | Copy itself does not change dispatch in A-3. Phase 4E-A-4 will enforce its stricter extraction gate. |

Additional writer rules:

- Do not modify `O`, `G`, or any resource referenced by `preload`.
- Do not add generated headers or FlowBlocks comments to `B`; provenance lives
  on `BlockScriptSerialization`.
- Record every acknowledgement and the exact limitation warning in the writer
  result and provenance so the decision is auditable.
- If a policy needs an explicit acknowledgement not present in the Phase
  4E-A-2 report, return `needs_review_confirmation` and write nothing. The A-3
  API should accept an explicit acknowledgement list rather than infer consent.

## 8. Point 5: Generated script identity and managed-function baselines

### Generated identity

For a successful copy:

- Compute `source_id` and `generated_path` with
  `GeneratedScriptIdentity.generated_path_for(scene_path, node_path)`, using
  the same saved scene and node path rules as existing coexistence.
- Build `G` with `ScriptGenerator.generate_coexistence_script()` using:
  - a generation context with `extends_target = adopted_base_path` and
    `extends_target_is_path = true`;
  - base method names and signal signatures taken from the original script
    chain (identical to `B` because `B` is an exact copy in A-3);
  - the same `source_id`.
- `G` receives the existing four-line FlowBlocks header from
  `GeneratedScriptIdentity.make_source()`.
- Validate `G` with `GeneratedScriptValidator.validate_result()` and
  `validate_source()` after `B` exists, including extends-target existence,
  parse validity, super validation, collision checks, and header hashes.
- Store existing generated metadata on `BlockScriptSerialization`:
  - `generated_script`
  - `generated_script_path = G`
  - `generated_script_body_hash`
  - `generated_base_script_path = B`
  - `version = 1`
- Verify after attachment that the target top script is `G`, its header source
  ID matches, and its base script path is `B`.

### Provenance

Add an optional, backward-compatible `AdoptionProvenance` resource and an
optional field on `BlockScriptSerialization` (default `null`). Proposed fields:

```text
schema_version: int = 1
state: String = "ownership_ready"       # Phase 4E-A-4 will advance state later
original_script_path: String
original_script_sha256: String          # exact original bytes
adopted_base_path: String
adopted_base_sha256: String
generated_source_id: String
scene_path: String
node_path: String
selected_functions: Array[String]       # intent from A-2; still present in B
acknowledged_review_items: Array[String]
```

Existing scenes without provenance remain valid and are not treated as adopted.
Provenance is not encoded in `G`'s header and must not change generated-header
compatibility. Transaction snapshots and restore logic must include this field
and `managed_function_baselines`.

### Baselines

After `G` is generated and validated:

- Determine managed hook names and managed method names from the generator
  result (`declared_methods`, excluding lifecycle wrappers and
  `_flowblocks_connect_signals`).
- Call
  `ScriptSyncChangeDetector.extract_baselines(generated_source, managed_function_names, managed_hook_names)`.
- Store the resulting `ManagedFunctionBaseline` resources on
  `block_script.managed_function_baselines` as part of the same owner state
  update.
- Verify `ScriptSyncChangeDetector.detect_changes()` finds no changes against
  the stored baselines.
- Phase 4E-A-3 baselines cover only functions that exist in the generated
  ownership shell. They do not claim future adopted lifecycle hooks exist.
  Phase 4E-A-4 adds adopted hooks and refreshes baselines for them; Phase
  4E-A-6 handles normal save/import refresh.

This gives `ScriptSyncWorkflow.prepare_sync()` a valid generated file and
baseline data after ownership is established, without making sync mutate
anything or pretending lifecycle extraction is complete.

## 9. Point 6: Failure atomicity and rollback

The writer must be transactional for the synchronous operation. Every failure
must leave the original script, scene attachment, node properties, files, and
`BlockScriptSerialization` as they were before the call.

### Before any mutation

Run these checks in memory first:

- target node and `BlockCode` node exist and match;
- `block_script` exists and is not legacy, not already adopted, and has no
  existing external generated script or generated script in the chain;
- scene is saved and target is `VISUAL_ON_TOP` with a readable developer top
  script;
- selection report is confirmed, non-empty, valid, and matches fresh preflight;
- source byte hash and script path still match the preflight source;
- no A-3 copy blockers exist; required acknowledgements are supplied;
- generated path and adopted-base path are under the managed root, distinct,
  and not occupied;
- `B` byte copy and `G` generated source can be produced and validated in
  memory.

### Transaction sequence

1. Snapshot:
   - target script object, script path, and script property values;
   - `BlockScriptSerialization` fields: generated metadata, trees, preserved
     regions, variables, version, baselines, provenance;
   - original file hash and metadata (never write it);
   - existence and content of target `B`/`G` paths (expected absent);
   - scene file path and file state (writer does not save the scene file).
2. Write `B` bytes to a temporary file, verify exact hash/bytes, and rename to
   `adopted_base_path`.
3. Generate/write `G` to a temporary file, verify generated header/source ID,
   and rename to `generated_path`.
4. Load `B` and `G`, run parse/validation/extends/super/collision checks, and
   verify `G` extends `B`.
5. Attach `G` to the target node, restore node script properties, and verify
   top script/path/header/base chain.
6. Update `block_script` generated metadata, baselines, provenance, and version
   in memory.
7. Verify final state.

On any failure at steps 2 through 7, roll back in reverse:

- restore target script and node property snapshot;
- restore full `BlockScriptSerialization` snapshot;
- remove newly created `B` and `G` files only if they match the files created
  by this transaction;
- restore any pre-existing file if a path was replaced (first-phase policy
  rejects existing targets, so normally nothing to restore);
- return the error code, phase, and rollback status.

If rollback itself fails, report the exact path and error. Never claim success
with a partial file or partially restored serialization.

The original script `O` is never written, so no rollback of `O` is needed. The
scene file is never written, so failure cannot change its on-disk content.

Phase 4E-A-3 does not register an UndoRedo history action; that is Phase
4E-A-5. The writer must still provide synchronous failure rollback now and be
structured so its transaction state can later become an UndoRedo do/undo
state.

## 10. Proposed implementation boundary after review approval

Likely files for the future Phase 4E-A-3 implementation:

- new `AdoptionProvenance` resource and optional field on
  `BlockScriptSerialization`;
- new adopted-base path helper in `GeneratedScriptIdentity`;
- new exact-byte atomic store helper for adopted base copies;
- new `ScriptAdoptionWriter` with `prepare()` and `commit()`/write entry;
- small serialization snapshot/restore extension for provenance and baselines;
- focused tests with failure injection at each step.

No production UI changes are needed for the first A-3 implementation unless
review asks for one. The Phase 4E-A-2 dialog remains read-only.

## 11. Required tests for the A-3 implementation

- Exact byte copy: CRLF, LF, trailing newline differences, comments, exports,
  annotations, signals, constants, inner classes, custom functions, unselected
  and selected lifecycle functions are preserved in `B`.
- Original script is byte-identical and unchanged after success and failure.
- `G` has valid FlowBlocks identity, correct source ID, extends `B`, and has no
  copied lifecycle body.
- Opened scene target attaches `G` on success; properties preserved.
- Original script, scene file, files, and serialization remain unchanged on
  failure at every injected failure point.
- Path collision, existing generated chain, legacy mode, unsaved scene,
  changed source hash, stale selection, invalid selection, blocked features,
  missing acknowledgement, and parse/validation failure each return an error
  and leave everything untouched.
- Baseline extraction produces stored baselines with matching change
  detection.
- Runtime execution-count test proves an original lifecycle runs exactly once
  and is not duplicated through a hook in Phase 4E-A-3.
- Existing coexistence, sync workflow, and Phase 4E-A-1/A-2 tests remain
  unchanged and pass.

## 12. Decisions for review before implementation

1. Approve the conservative A-3 gate that blocks `@tool`, dynamic resource
   paths, and path-sensitive code until they have dedicated tests.
2. Approve explicit acknowledgement for external references and UID-only scan
   limitations, with acknowledgements stored in provenance.
3. Approve attaching the generated ownership shell `G` during A-3 while leaving
   selected lifecycle bodies in `B` until A-4.
4. Approve storing selected functions as pending intent in provenance, with
   state `ownership_ready`.
5. Approve the adopted-base path format
   `<scene>/<node_slug>_<hash>_adopted_base.gd` under
   `res://generated/flowblocks/`.
