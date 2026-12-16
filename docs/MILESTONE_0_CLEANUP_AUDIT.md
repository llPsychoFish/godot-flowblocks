# Milestone 0 — Fork Cleanup and Product Alignment Audit

**Date:** 2026-12-16  
**Repository:** `llPsychoFish/godot-flowblocks`  
**Branch:** `dev`  
**Baseline examined:** `baa5ec9` plus the local ownership-hardening edits in
`generated_script_store.gd`, `test_generated_script_store.gd`, and
`docs/MILESTONE_3_IMPLEMENTATION_PLAN.md`  
**Scope:** Advisory audit only. No source, asset, or configuration files were
changed or deleted by this audit.

## Purpose

This audit checks the inherited Endless Block Coding codebase against the
FlowBlocks product direction before broad cleanup begins. It separates:

- foundations to preserve;
- incomplete systems worth finishing;
- systems that need refactoring;
- inherited baggage that may be removable after dependency checks and product
  decisions.

It does not assume that inherited code is unwanted. The existing block editor,
block definitions, AST, generator, serialization, type system, and custom block
extension points are valuable foundations and should not be rebuilt.

## Evidence summary

| Item | Observation |
|---|---|
| Addon size | `addons/block_code` is about 3.4 MB and contains 338 files. |
| Block library | 74 `BlockDefinition` `.tres` files: 9 entry, 27 statement, 33 value, and 5 control definitions. Two are marked advanced. |
| Dynamic blocks | `blocks_catalog.gd` generates property getter, setter, and changer blocks for Node2D, Node3D, CanvasItem, RigidBody2D, AudioStreamPlayer, CharacterBody2D, and CPUParticles2D. |
| Extensions | 10 block definitions attach a `BlockExtension` script; 4 extension scripts exist under `blocks/`. |
| Tests and prototypes | GUT has 7 test scripts and 54 tests. Coexistence and Milestone 2 prototypes remain standalone runners. The last verified run before this audit passed 54 tests and 1028 asserts on Godot 4.4 Linux; this audit did not rerun them. |
| Localization | 47 PO files (172 msgids each) and one POT file (182 msgids). 41 PO files have no translated msgstr entries. The other 6 contain 805 translated entries out of 8084 total, about 10%. |
| CI | `checks.yaml` runs on pull requests and pushes to `main` only, with Godot 4.3.0 and 4.4.0-dev7 on Ubuntu. It does not test 4.4 Stable, 4.6, or Windows, and it does not run on direct pushes to `dev`. |
| Published docs | README branding refresh is present. `docs/PEDAGOGY.md` and `TECHNICAL_AUDIT_REPORT.md` still contain the old upstream philosophy and an old baseline snapshot. |
| Local changes | The three local ownership-hardening files are uncommitted and are not part of the published `baa5ec9` commit. They are included in this audit's store review. |

---

## 1. Keep — foundations that directly support FlowBlocks

These systems are the product foundation. Keep them and improve them in place.

| ID | Component | Affected files | Dependencies | Evidence | Recommended action | Risk of change |
|---|---|---|---|---|---|---|
| K1 | Block editor and canvas | `ui/main_panel.gd`, `ui/block_canvas/block_canvas.gd`, `ui/blocks/`, `ui/picker/`, `ui/title_bar/`, `ui/script_window/` | `BlockScriptSerialization`, `BlockEditorContext`, `BlocksCatalog`, drag manager | Core visual editing path; MainPanel connects picker, canvas, drag manager, variables, and undo actions. | Keep. Add targeted tests for picker/canvas behavior before large UI changes. | High if replaced or removed. |
| K2 | Block definitions (`.tres`) | `blocks/` (74 resources), `code_generation/block_definition.gd` | `Types`, `OptionData`, `BlockExtension` | Blocks are data resources loaded from `blocks/`; categories and defaults are editable in the editor. | Keep the resource format. Add validation/lint for duplicate names and templates. | High; `BlocksCatalog` loads resources dynamically. |
| K3 | AST and GDScript generator | `code_generation/block_ast.gd`, `script_generator.gd`, `ast_list.gd` | `Types`, `BlockDefinition`, serialization | AST converts block trees to GDScript; generator handles entries, variables, and signal wiring. | Keep and improve toward readable generated scripts and Phase 3B/3C lifecycle output. Do not replace the AST. | High; tests directly cover generated text. |
| K4 | Serialization | `serialization/block_script_serialization.gd`, `block_serialization.gd`, `block_serialization_tree.gd`, `value_block_serialization.gd` | `BlockDefinition`, `VariableDefinition` | Saves block trees, variables, generated source, and Phase 3A metadata in scene resources. | Keep. Add versioned migration support without discarding legacy data. | High; existing scenes depend on resource shape. |
| K5 | Type system | `types/types.gd`, `drag_manager/drag.gd` | `BlockDefinition.variant_type`, snap points | Type strings, cast graph, and `Types.can_cast()` are already used in drag/snap validation. | Keep and expand tests for cast paths and incompatible snaps. | Medium; changing cast rules affects block snapping. |
| K6 | Dynamic Inspector property blocks | `blocks_catalog.gd`, `serialization/block_script_serialization.gd`, `ui/blocks/utilities/parameter_input/parameter_input.gd` | `ClassDB`, `EditorInterface` Inspector drag/drop | Common and arbitrary Inspector properties become getter/setter/changer blocks. | Keep. Add Node3D/3D property tests later. | Medium; relies on reflection and editor APIs. |
| K7 | Custom block extension hooks | `block_definition.gd`, `block_extension.gd`, `blocks/*/*.gd` (4 files), `main_panel.gd` | `BlocksCatalog.add_custom_blocks()`, `setup_custom_blocks()` | `extension_script` is attached to 10 block definitions; custom nodes can register blocks at runtime. | Keep the extension contract. Finish the resource-based custom block system as a follow-up. | Medium; custom nodes and Simple nodes use it. |
| K8 | Editor examples and demo scenes | `examples/pong_game/`, `examples/spawner/`, `examples/demo_ingame/` | `SimpleCharacter`, `SimpleScoring`, `SimpleSpawner`, `icon.png`, Pong assets | Pong is the main scene; spawner demonstrates `SimpleSpawner`; assets are referenced by example scenes. | Keep Pong and spawner as primary examples. Review `demo_ingame` separately because it has no automated reference. | Medium if removed; examples are user-visible documentation. |

**Do not treat as dead:** `blocks/log/to_string.tres` has no literal text reference
because `BlocksCatalog._setup_definitions_from_files()` scans `blocks/`
recursively. Picker category SVGs are loaded dynamically by
`ui/picker/categories/block_category_button.gd` from the category name. Both
need runtime/dynamic-reference checks before any deletion.

---

## 2. Finish — useful but incomplete functionality

| ID | Area | Affected files | Dependencies | Evidence | Recommended action | Risk / limitation |
|---|---|---|---|---|---|---|
| F1 | Unified custom block creation | `code_generation/blocks_catalog.gd`, `block_definition.gd`, `block_code_node/block_code.gd`, `ui/main_panel.gd`, `simple_nodes/`, `simple_spawner/` | `get_custom_class()`, `setup_custom_blocks()`, `BlocksCatalog.add_custom_blocks()` | `TECH_OVERVIEW.md` states custom-node blocks cannot yet be defined like normal `.tres` blocks. `BlockCode` and `MainPanel` call `get_custom_class()` / `setup_custom_blocks()` directly. `BlocksCatalog` keeps one global name-keyed dictionary. | Keep existing hooks for compatibility. Design a resource-based custom block format and migration path. Namespace or validate names to avoid custom blocks replacing built-ins. | Medium: custom nodes and examples depend on current hooks. |
| F2 | External readable GDScript and hybrid coexistence | `code_generation/script_generator.gd`, `block_code_node/block_code.gd`, `script_coexistence/generated_script_identity.gd`, `script_coexistence/generated_script_store.gd`, `ui/main_panel.gd`, `examples/demo_ingame/demo_ingame.gd` | Godot `GDScript`, scene resources, Milestone 3 plan, prototypes | Current runtime still builds a `GDScript` in memory and calls `parent.set_script(script)`. The generator still emits `_init()` signal connections. `MainPanel.save_script()` updates the in-scene serialized source only. The new store is not yet called by production code. `demo_ingame.gd` calls `_update_parent_script()` directly. | Continue Milestone 3 after cleanup decisions. Wire the store and applier in 3B/3C, then add lifecycle hooks, validation, transactional save/apply, and export tests. Do not switch runtime behavior early. | High: affects script ownership, scenes, and editor undo. |
| F3 | 3D block collection | `blocks/math/vector3_*.tres`, `blocks/variables/vector3.tres`, `code_generation/blocks_catalog.gd`, `code_generation/block_ast.gd`, `types/types.gd` | `Vector3`, `Node3D` property definitions | Existing 3D support is limited to Vector3 values/math and Node3D position/rotation/scale property blocks. No CharacterBody3D, 3D collision, Camera3D, or 3D physics resources exist. | Preserve existing Vector3/Node3D blocks. Add a dedicated 3D block collection later, after 2D workflows and Milestone 3 are stable. | Medium: no immediate blocker; removing current 3D blocks would break saved scenes. |
| F4 | High-level beginner helper nodes | `simple_nodes/simple_character/simple_character.gd`, `simple_nodes/simple_scoring/simple_scoring.gd`, `simple_nodes/simple_ending/simple_ending.gd`, `simple_spawner/simple_spawner.gd` | `BlocksCatalog`, `OptionData`, `Engine.tr`, example scenes | They show the value of one beginner-friendly block. They also encode assumptions: `simple_character.gd` assumes the generated method has a `delta` parameter; `simple_scoring.gd` creates a fixed-size Label; `simple_ending.gd` changes text in `_enter_tree`; `SimpleSpawner` spawns into `get_tree().current_scene`. | Keep as optional helpers/examples. Refactor them onto the future custom block resource API. Add tests and document their limits. | Medium: Pong and spawner examples use them; changing their public behavior can break examples. |
| F5 | Versioned migration and generated-code validation | `ui/main_panel.gd` (`_try_migration`), `serialization/block_serialization.gd`, `code_generation/block_ast.gd`, `ui/blocks/utilities/parameter_input/parameter_input.gd`, `tests/test_compatibility.gd` | `BlockScriptSerialization.version`, scene files, GDScript parser | `_try_migration()` only pushes a warning when `version` differs. Existing migrations are ad hoc (`simplespawner_*` renames, `OptionData` conversion). Generated code is not validated before runtime assignment. | M3 already requires validation and transaction rules. Add a real migration registry and fixtures before writing external generated files. Keep current compatibility tests. | High for data loss if old scenes are rewritten without migration. |
| F6 | Test coverage for inherited systems | `tests/`, `prototype/` | GUT, Godot 4.4 headless | Current GUT tests cover generation, metadata, compatibility migration, block canvas utility, category names, and Phase 3A identity/store. No GUT coverage was found for runtime `BlockCode` application, drag/snap, picker UI, custom blocks, inspector plugin, or localization. | Add focused integration tests in the phases that touch those systems. Keep prototypes unchanged. | Medium: missing coverage increases refactor risk, but broad test expansion should not block cleanup decisions. |

---

## 3. Refactor — keep, but change the design carefully

| ID | Area | Affected files | Dependencies | Evidence | Recommended action | Risk |
|---|---|---|---|---|---|---|
| R1 | Runtime script application and editor/runtime separation | `block_code_node/block_code.gd` (`_update_parent_script`), `ui/main_panel.gd` (`save_script`), `examples/demo_ingame/demo_ingame.gd` | Godot scene tree, generated script, `BlockScriptSerialization` | `BlockCode` replaces the parent script directly; `MainPanel` saves only scene data; `demo_ingame` duplicates generation/save behavior and calls `_update_parent_script()` directly. | Move to the Milestone 3 transactional applier and validation path. Keep the legacy path while old scenes exist; document one bridge for examples. | High; central architecture risk. |
| R2 | Translation infrastructure and locale maintenance | `translation/utils.gd`, `translation/parser.gd`, `locale/` (48 files), `scripts/regenerate-pot.*`, `scripts/update-pot-files.*`, `scripts/merge-messages.sh`, `.tx/config`, `project.godot` locale lists | Godot gettext, Python 3, `msgmerge`, Transifex config | All 47 PO files have 172 msgids, but 41 have zero translated entries; only 6 have partial translations. PO headers still say "Block Coding Plugin". Translation domain, POT filename, and `.tx/config` still use upstream `godot_block_coding` / `endless-os` names. `utils.gd` keeps pre-4.4 fallback comments even though 4.4 is the baseline; POT generation depends on a fragile editor dialog lookup. | Keep locale files until a product decision is made. Rewrite headers/branding and `.tx` ownership. Decide whether to maintain all 47 languages or keep a smaller active set with archive. Simplify `utils.gd` for 4.4+ after 4.6 verification. | High if locale data is deleted; medium for domain/file-name changes. |
| R3 | User-facing legacy UI strings | `ui/block_canvas/block_canvas.tscn` ("Add Block Code", "Override Block Code", "uses block coding"), `ui/script_window/script_window.tscn` ("Block Code Generated GDScript"), `ui/main_panel.tscn` ("Delete Block Code"), `inspector_plugin/block_script_inspector.gd` ("Open Block Script"), `block_code_plugin.gd` tool menu `"BlockCode"` | Translation strings, PO/POT files, screenshots | Internal names such as `BlockCode`, `block_code`, and `block_code_node` must remain for compatibility. User-facing labels still use old Block Code wording. | Change labels to FlowBlocks terminology after or together with the localization/branding decision. Keep internal class, folder, and node names unchanged. Refresh PO files if strings are translated. | Low-medium; label-only changes, but translation sync needed. |
| R4 | Global mutable catalogs and registries | `code_generation/blocks_catalog.gd` (`_catalog`), `code_generation/block_ast.gd` (`IDHandler.counts`), `types/types.gd` (`cast_graph`, `prev`, `dist`) | Block loading, generation, drag/snap | Static state persists across editor sessions and tests; custom blocks share one global name dictionary. | Add reset/isolation helpers and tests before parallel work or custom block UI. Preserve current APIs until callers migrate. | Medium; test isolation and custom block collisions are sensitive. |
| R5 | Old compatibility workarounds and dead-end comments | `ui/blocks/block/block.gd` (Godot 4.2 NodePath FIXME), `ui/blocks/utilities/parameter_input/parameter_input.gd` (`OptionData` hack), `code_generation/block_ast.gd` (`OptionData` hack), `serialization/block_serialization.gd` (renamed blocks/arguments), `simple_spawner/simple_spawner.gd` (`spawn_frequency`), `ui/main_panel.gd` (Godot issue 45915 workaround), `translation/utils.gd` (pre-4.4 fallback notes) | Saved scenes, tests/data fixture, Godot 4.4/4.6 APIs | Some workarounds still protect old scenes. For example, `spawn_frequency` compatibility is exercised by `tests/test_compatibility.gd` and `simple_spawner_compat.tscn`. | Audit each workaround against 4.4 and 4.6. Remove only ones proven unreachable, with fixture coverage and a migration note. Do not remove the `SimpleSpawner`/block rename migration paths yet. | Medium-high if removed too early; old scenes may depend on them. |

---

## 4. Architectural problems and limits

| ID | Problem | Evidence | Consequence | Recommended direction |
|---|---|---|---|---|
| A1 | Runtime replacement prevents hybrid workflows | `block_code.gd` not yet using `GeneratedScriptStore`; `MainPanel.save_script()` only updates scene resource; Milestone 2/3 prototypes decide coexistence design. | Handwritten scripts are replaced at runtime, and generated files are not yet part of normal editing. | Complete Milestone 3 phases in order. Do not redesign AST/custom blocks to work around this. |
| A2 | Custom blocks are not resource-first | `TECH_OVERVIEW.md` and `simple_*.gd` use `get_custom_class()` + `setup_custom_blocks()`; `BlocksCatalog.add_custom_blocks()` is the only registration entry. | Developers must write GDScript to define custom-node blocks; custom definitions can collide by name. | Add a resource-based layer and validation while preserving the programmatic fallback. |
| A3 | Serialization migration is incomplete | `_try_migration()` warns only; ad hoc renames in `block_serialization.gd`; `CURRENT_DATA_VERSION` remains 0 per Phase 3A plan. | Older scenes can load, but there is no general migration contract before external generated files are written. | Add versioned migration tests and a registry as part of M3; never silently rewrite unknown versions. |
| A4 | Generated code quality and validation are still legacy | `script_generator.gd` emits `_init()` connections and no lifecycle hook contract; `block_ast.gd` has hardcoded tab indentation; no parser validation before `BlockCode` assigns source. | Generated scripts are readable for simple cases but not yet the controlled cross-workflow contract FlowBlocks needs. | Implement Milestone 2/3 generator and validation contracts. Keep existing generation tests passing. |
| A5 | Forward-compatibility checks need a Godot baseline | Code contains pre-4.4 guards (`TranslationServer.has_method`, `EditorInterface.has_method`), Godot 4.2 workarounds, and CI still targets 4.3/4.4-dev7. | Cleanup could accidentally remove a fallback that 4.6 still needs, or keep obsolete code that hides API issues. | Run a dedicated 4.4 Stable + 4.6 Stable/Windows compatibility pass before deleting workarounds. |

---

## 5. Remove — candidates, but only after checks

No files were removed in this audit. The following are candidates, ranked by
confidence.

| ID | Candidate | Affected files | Dependency check | Recommended action | Risk / note |
|---|---|---|---|---|---|
| X1 | Stale documentation screenshot | `docs/screenshots/pong-paddle-blocks.webp` | No references in README, docs, tests, or scenes; image is a WebP screenshot. | Remove when a new FlowBlocks screenshot is ready, or replace with current branding. | Low. Keep screenshot folder only if documentation will use images. |
| X2 | Stale audit snapshot and upstream pedagogy | `docs/PEDAGOGY.md`, `TECHNICAL_AUDIT_REPORT.md` | README links both. Audit states 4 test files/15 tests and an old README claim ("Godot 4.3 or newer"); pedagogy says code generation is not a goal and limits scope to 2D platformers/top-down. | Rewrite `PEDAGOGY.md` around FlowBlocks goals. Mark `TECHNICAL_AUDIT_REPORT.md` as historical or update it to the current 54-test baseline and FlowBlocks direction. | Low; documentation-only. Preserve upstream attribution and license notices. |
| X3 | Upstream Transifex configuration and old locale headers | `.tx/config`, `addons/block_code/locale/*.po`, `addons/block_code/locale/godot_block_coding.pot`, `scripts/merge-messages.sh`, `translation/utils.gd` constants | Locale files are loaded by `project.godot` and `TxUtils.load_translations()`; scripts are documented in `DEVELOPMENT.md`. | Do not delete locale data in this milestone. First decide localization ownership and active languages. Update `.tx/config` away from `endless-os` if Transifex is kept; otherwise remove `.tx/config` and document local-only PO maintenance. | Medium for scripts/config; high for locale data. |
| X4 | Upstream Asset Library publishing target | `.github/workflows/godot-asset-library.yaml` (`assetId: 3095`), `asset-template.json.hb` | README says FlowBlocks is not distributed through Asset Library. Workflow runs on `release: published` and uses upstream asset ID 3095. Asset template already uses FlowBlocks URLs. | Disable/remove the publish workflow until FlowBlocks has its own Asset Library listing, or replace the ID and secrets with fork-owned publishing configuration. | Medium-high: could attempt to publish to the upstream listing. |
| X5 | Demo scene with no automated consumer | `examples/demo_ingame/` (`demo_ingame.tscn`, `demo_ingame.gd`) | Referenced only by planning docs; `demo_ingame.gd` directly calls `_update_parent_script()`; uses root `icon.png` and core canvas scripts. | Keep while Milestone 3 migration work still references it, then either update it to the new applier or remove it. Do not remove without checking documentation/example plans. | Medium; useful demonstration of in-game editor flow. |
| X6 | Two zero-reference non-core icons | `ui/picker/categories/icons/*.svg` (listed as zero literal reference by simple search) | Actually loaded dynamically by `block_category_button.gd` from category title. | Not removable based on literal search. Keep. | Low; false positive in naive reference scan. |
| X7 | Old node icon | `block_code_node/block_code_node.svg` | Used by `block_code.gd` `@icon(...)`; still the old orange node appearance. | Keep until a FlowBlocks-compatible node icon is designed and replaces it. Then remove old icon. | Low; branding follow-up. |

---

## 6. Godot compatibility audit (4.4 baseline, 4.6 target)

### Confirmed current baseline

- `project.godot` declares Godot 4.4 and GL Compatibility.
- Local Godot 4.4 headless runs previously passed GUT and prototype checks.
- TranslationDomain features require 4.4, which is now the minimum baseline.
- No 4.6 or Windows verification exists in this repository.

### CI and release mismatch

| Finding | Evidence | Action | Risk |
|---|---|---|---|
| CI does not run on direct `dev` pushes | `.github/workflows/checks.yaml` push branch list contains only `main`. | Add `dev` to push branches or rely on pull requests for protected integration. | Medium; changes CI behavior. |
| CI matrix does not match documented baseline | Matrix uses `4.3.0` and `4.4.0-dev7`; README and project baseline use 4.4 Stable; target 4.6 Windows is absent. | Replace/add 4.4 Stable and add 4.6; add a Windows job when available. Do not claim 4.6 support before it passes. | Medium; CI runners and setup actions need validation. |
| Asset Library workflow points to upstream ID | `assetId: 3095` in `.github/workflows/godot-asset-library.yaml`; README says not on Asset Library. | Disable or replace with fork publishing settings. | Medium-high. |

### Compatibility workarounds to audit, not blind-delete

- `BlockCode` and UI scripts retain pre-4.4 translation-domain guards in
  `translation/utils.gd` and `block.gd`. The 4.4 baseline allows cleanup after
  4.6 verification.
- `block.gd` has a Godot 4.2 NodePath FIXME; `block_ast.gd` and
  `parameter_input.gd` convert old `OptionData` values; `block_serialization.gd`
  renames old SimpleSpawner block names and arguments.
- `simple_spawner.gd` exposes the old `spawn_frequency` property name.
  `tests/test_compatibility.gd` and `tests/data/simple_spawner_compat.tscn` use
  it, so removal needs a deliberate migration policy.
- `main_panel.gd` has a Godot issue 45915 workaround for editable instances and
  a migration warning stub. Both need verification on 4.4 and 4.6 before
  changing.

---

## 7. Documentation and branding audit

| ID | Finding | Affected files | Evidence | Recommended action | Risk |
|---|---|---|---|---|---|
| D1 | Upstream pedagogy conflicts with FlowBlocks | `docs/PEDAGOGY.md` | States code generation is an internal detail that may go away and focuses on learners abandoning block coding; limits scope to 2D platformers/top-down. | Rewrite around FlowBlocks principles: readable generated GDScript, visual/code/hybrid workflows, preservation of handwritten code, extensibility, 2D first then 3D. Keep README attribution and MIT notices. | Low; preserve upstream history/attribution. |
| D2 | Technical audit is a historical snapshot presented as current | `TECHNICAL_AUDIT_REPORT.md` | Reports 15 tests/771 asserts and old README baseline; current tree has 54 GUT tests and Phase 3A; old line references are stale. | Add a clear "historical audit" banner or refresh it. Avoid mixing old findings with current status. Update README link if archived/moved. | Low. |
| D3 | User-facing UI still says Block Code | `ui/block_canvas/block_canvas.tscn`, `ui/script_window/script_window.tscn`, `ui/main_panel.tscn`, `inspector_plugin/block_script_inspector.gd`, `block_code_plugin.gd` | Legacy labels: "Add Block Code", "Override Block Code", "Block Code Generated GDScript", "Delete Block Code", "Open Block Script", tool menu `"BlockCode"`. | Rename user-facing labels to FlowBlocks terms. Keep `BlockCode` class/node/path names for compatibility. Regenerate/update PO files if translations remain. | Low-medium; translation sync. |
| D4 | README and doc links are mostly current, but mixed with old docs | `README.md` (symlink), `addons/block_code/README.md`, `docs/USAGE.md`, `docs/TECH_OVERVIEW.md`, `docs/DEVELOPMENT.md` | README symlink points to addon README; branding refresh is committed. USAGE has minor typo ("emition") and some inherited phrasing; TECH_OVERVIEW still promises custom block fix later. | Keep symlink intentional. Rewrite USAGE/TECH_OVERVIEW after product decisions. Fix typos and stale claims when touching docs. | Low. |
| D5 | Community metadata still points upstream | `CODE_OF_CONDUCT.md` | Enforcement email is `tech AT endlessos DOT org`; issue template uses BlockCode placeholder names. | Keep attribution but use a FlowBlocks contact or clearly note upstream-derived policy. Update issue placeholder wording after internal naming review. | Low; community policy is user-visible. |
| D6 | Translation locale headers still upstream | `addons/block_code/locale/*.po`, `locale/godot_block_coding.pot` | All 47 PO headers mention "Block Coding Plugin" and old upstream file lists; POT filename/domain also old. | Handle with localization decision R2. Do not delete files without decision. | Medium if translation tooling is regenerated. |

---

## 8. Dependencies and repository tooling

| Item | Current role | Evidence | Recommendation | Risk |
|---|---|---|---|---|
| Godot 4.4 | Required runtime/editor engine baseline | `project.godot` features `"4.4"` | Keep. Verify 4.6 Windows separately before claiming support. | Required. |
| `addons/block_code/` | Shipped plugin | 338 files, 3.4 MB; `.gitattributes` export-ignore keeps only this addon in Asset Library archive | Keep folder name `block_code` for scene compatibility. Split development-only content only if it does not break plugin paths. | High if moved. |
| `addons/gut/` | Bundled test framework, development only | GUT 9.3.0; 194 files, about 12 MB; LICENSE.md present; excluded from Asset Library export | Keep out of shipped addon; update only through a deliberate dependency change. | Low; test tooling. |
| `addons/plugin_refresher/` | Editor convenience plugin, development only | Enabled in `project.godot`; 68 KB; author Pedro Braga, version 1.1; no license file found; excluded from Asset Library export; no test/code dependency. | Verify license/source before keeping in repository. Keep development-only and out of addon export, or remove from default plugin list if not used. | Low for runtime; licensing/provenance check needed. |
| Python 3 + gettext scripts | POT/PO maintenance | `scripts/regenerate-pot.*`, `update-pot-files.*`, `merge-messages.*`; `DEVELOPMENT.md` documents these | Keep only if localization remains a maintained feature; replace fragile editor-dialog automation when touched. | Low-medium; no runtime dependency. |
| `.tx/config` | Transifex source config | Points to `endless-os` project; no FlowBlocks project configured | Remove or replace when localization ownership is decided. | Medium if scripts run. |
| `.pre-commit-config.yaml` | Formatting and checks | pre-commit hooks; `gdformat` only runs on addon code/tests | Keep. Ensure CI runs same checks on `dev` and PRs. | Low. |
| `README.md` symlink | Root documentation alias | Tracked symlink to `addons/block_code/README.md` | Preserve intentional symlink. Future doc edits should edit the addon README, not replace the symlink. | Low; accidental replacement changes root docs behavior. |
| `project.godot` locale lists | Loads all 47 PO files and 153 POT source paths | All listed POT files exist; locale list includes all 47 PO files | Keep synchronized if localization files change; regenerate via script only after fixing script assumptions. | Low-medium; many entries are easy to drift. |

---

## 9. Decisions required before broad cleanup

1. **Localization:** Is multilingual editor UI part of the product? Keep all 47
   locale files and fix their metadata, or keep a smaller maintained set and
   archive the rest? Recommendation: preserve files now; decide after branding
   and translation infrastructure audit.
2. **High-level helper nodes:** Keep `SimpleCharacter`, `SimpleScoring`,
   `SimpleEnding`, and `SimpleSpawner` as optional examples/helpers, or promote
   some into supported built-in components? Recommendation: keep as optional
   helpers for now; do not remove because examples depend on them.
3. **3D timing:** Keep current Vector3/Node3D blocks and defer new 3D blocks
   until 2D and hybrid workflows are stable. Recommended.
4. **Documentation policy:** Rewrite `PEDAGOGY.md` for FlowBlocks; mark or
   refresh `TECHNICAL_AUDIT_REPORT.md`; preserve upstream attribution and
   licenses in README/LICENSE.
5. **CI and publishing:** Add `dev` to CI push checks, target 4.4 Stable and
   4.6/Windows, and stop the upstream Asset Library ID 3095 workflow until a
   FlowBlocks listing exists.

## 10. Recommended order

1. **Do not delete code yet.** Approve this report and the five decisions above.
2. **Low-risk metadata cleanup:** fix stale CI branch/matrix, disable upstream
   Asset Library workflow, update community contact, correct clear typos and
   doc labels after the localization/branding decision.
3. **Documentation alignment:** rewrite `PEDAGOGY.md`; label or refresh the
   old audit; add the cleanup report to docs navigation if desired.
4. **Localization decision:** either commit to maintaining translations and
   clean the PO headers/tooling, or explicitly archive unused locales. Keep
   `godot_block_coding` compatibility paths until the decision is implemented.
5. **Preserve and extend tests:** add regression coverage for any workaround or
   legacy path before removing it.
6. **Return to Milestone 3:** finish Phase 3A review approval, then implement
   Phase 3B/3C. Defer broad 3D/custom-block-UI work until after hybrid
   coexistence is stable.

## Closing assessment

The inherited codebase is a strong base. Most of it maps directly to
FlowBlocks needs. The main risks are not the core systems; they are stale
product assumptions, old branding and automation, largely unmaintained
translation metadata, and the unfinished transition from runtime script
replacement to validated generated scripts. Clean these deliberately, keep the
block editor/AST/serialization foundation, and avoid broad rewrites or premature
deletions.
