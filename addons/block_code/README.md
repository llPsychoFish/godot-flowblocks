<p align="center">
  <img src="icon.svg" alt="FlowBlocks logo" width="128">
</p>

<h1 align="center">FlowBlocks</h1>

<p align="center">
  <strong>Visual programming for Godot.</strong><br>
  Build game logic with connected blocks, keep using GDScript, and combine both
  workflows on the same node.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Godot-4.4%20baseline-blue" alt="Godot 4.4 baseline">
  <img src="https://img.shields.io/badge/Status-active%20development-orange" alt="Active development">
  <img src="https://img.shields.io/badge/License-MIT-green" alt="MIT License">
</p>

## What is FlowBlocks?

FlowBlocks is a visual programming addon for Godot. It adds a block editor to
the Godot editor and converts block scripts into GDScript. You can build logic
with connected blocks, inspect the generated GDScript, and still use ordinary
GDScript and the rest of Godot normally.

FlowBlocks is designed to make game logic more approachable. It is **not** a
replacement for GDScript. Blocks cover common 2D game tasks, and handwritten
GDScript remains the right choice for advanced logic and larger systems.

FlowBlocks is an independently maintained fork of the original Godot Block
Coding Plugin. See [Project origin and attribution](#project-origin-and-attribution)
and [License](#license).

## Three workflows

| Workflow | Status | What it means |
|---|---|---|
| **Visual-only** | Implemented | Build behavior with blocks. FlowBlocks writes a generated GDScript under `res://generated/flowblocks/` when you save the scene and applies it to the target node. |
| **Code-only** | Implemented | Write ordinary handwritten GDScript and ignore the block editor. Nodes without a `BlockCode` script are not changed. |
| **Hybrid** | Implemented for saved scenes | Combine visual blocks with handwritten GDScript on the same node. FlowBlocks keeps the handwritten script and uses a generated script beside it instead of replacing it. Legacy version-0 scenes keep the old runtime behavior. |

### Visual-only

Add a block script to a node, drag blocks from the picker, and save the scene.
Block data is saved in the scene, and FlowBlocks writes generated GDScript under
`res://generated/flowblocks/`. When the scene runs, `BlockCode` attaches the
generated script if the node does not already use it. This workflow is
demonstrated by the included Pong and spawner examples.

### Code-only

FlowBlocks does not require you to use blocks. You can continue writing normal
GDScript by hand. The plugin only acts on nodes that have a `BlockCode` script
attached.

### Hybrid

For saved scenes with a current block script, FlowBlocks keeps the handwritten
script and uses a generated script under `res://generated/flowblocks/`:

- If the parent node has a handwritten script, the generated script extends it
  and is attached to the node when you save the scene. The handwritten file and
  exported properties stay intact. Adding FlowBlocks shows the generated path
  first, and refuses unsaved scenes, built-in scripts, and scripts with syntax
  errors with a clear message.
- If the handwritten script already extends a FlowBlocks generated script, that
  handwritten script stays on top and the generated script below it is updated.
  FlowBlocks does not wrap the chain a second time.
- Generated format-v2 hooks are `_ready_blocks()`, `_process_blocks(delta)`,
  `_physics_process_blocks(delta)`, and `_<signal_name>_blocks(...)`. They
  call the handwritten hook `_flowblocks_on_<name>` through
  `has_method()`/`call()` when it exists. Signal connections happen in
  `_flowblocks_connect_signals()` before deferred `_ready_blocks()`.
- Signals declared in the handwritten script appear in the picker as entry
  blocks. Methods defined with `define method` blocks are callable from
  handwritten code with `has_method()`/`call()`.
- Editor saves are transactional with UndoRedo. Validation and collision checks
  run before writing or attaching, with a human-readable collision message. A
  failed save leaves the previous generated file, working script, properties,
  and metadata unchanged.
- Generated files are machine-owned. If you edit a generated file by hand, the
  panel shows an indicator. **Sync from GDScript** shows a preview with counts
  and **Apply**/**Cancel**; Apply replaces only the managed functions (unsupported
  statements become exact raw-code blocks), keeps a backup, and is one undo
  step. Undo restores the previous blocks and the generated file from before
  Apply, including any manual edits in that earlier file; the edited-by-hand
  indicator then returns. Undo never silently discards manual code. Handwritten
  code is never converted. Replacement of a hand-edited file from the normal
  save path still requires confirmation. Sync needs a format version 2
  generated file; for a format version 1 file, the panel and dialog show the
  steps to regenerate it as version 2.
- At runtime, `BlockCode` applies the existing generated script, or a valid
  inline snapshot when the generated file is missing. Runtime apply does not
  write generated files. It also keeps v1 `super` calls in memory in sync with
  the live base script chain, warns about manually edited generated files, and
  never overwrites them.
- If a handwritten base script is renamed or moved, FlowBlocks cannot discover
  the new path at runtime. Save or regenerate the block script after moving or
  renaming a handwritten script.

**Legacy behavior:** version-0 block scripts without an external generated file
keep the old inline runtime path. At runtime that legacy path builds GDScript
in memory and replaces the parent node's script. Loading a legacy scene does not
write generated files. Saving a legacy block in the editor attempts migration
to the generated-file format and refuses unsaved scenes or ambiguous
generated-looking parent scripts.

**Limits:** raw overrides of `_ready()`, `_process()`, `_physics_process()`, or
`_init()` in a handwritten script without calling `super()` bypass generated
setup, signal connections, or hooks.

### Experimental script adoption

Script adoption is experimental and disabled by default. The project setting
`flowblocks/experimental` defaults to `false`, which hides the **Review Script
Adoption** button. When it is set to `true`, **Review Script Adoption** opens a
read-only preflight and review dialog; it does not copy, attach, or rewrite
scripts. Ownership-preparation and lifecycle-bridge cleanup code are internal
building blocks, not a completed user feature. Lifecycle extraction is not
completed and is not exposed as a user feature.

Current script adoption limits:

- It requires a saved scene and a `.gd` developer script.
- Some script features are blocked or need explicit review before adoption.
- The editor flow is read-only; no automatic migration is available.
- The original handwritten script is never modified.

## Features

All features below are present in the current code unless marked otherwise.

### Visual block editor

- **FlowBlocks** bottom panel in the Godot editor.
- Categorized block picker with drag-and-drop snapping and canvas pan/zoom.
- Multiple block scripts in one scene, switched by selecting nodes.
- In-editor preview window for the generated GDScript.
- Included examples: Pong, a scene spawner, and an in-game demo.

### Conditions, loops, and logic

- `if`, `else if`, and `else` blocks.
- `for` and `while` loops, plus `break` and `continue`.
- Boolean logic (`and`, `or`, `not`) and comparison blocks.
- `await` scene ready support.

### Variables, values, and math

- Scene variables with typed getter and setter blocks.
- `Vector2` and `Vector3` values and vector math.
- Arithmetic, trigonometry, `pow`, and random range blocks.
- Dynamic Inspector property getter, setter, and changer blocks for supported
  node types.

### 2D movement, physics, and input

- `CharacterBody2D` movement, `move_and_slide()`, and floor checks.
- `RigidBody2D` physics position blocks.
- Input action checks and mouse position.
- **SimpleCharacter** node with top-down, platformer, and spaceship movement
  using keyboard and gamepad input.

### Nodes, groups, methods, and signals

- Ready, process, and physics process lifecycle entries.
- Define and call methods on nodes and groups.
- Add, remove, and check node groups.
- Signal entry blocks for `Area2D` and `RigidBody2D` collision events, plus
  signals declared in a node's handwritten script.
- Node removal and queue-free blocks.

### Graphics, UI, audio, and spawning

- `AnimationPlayer` play, stop, pause, and playing-state blocks.
- Viewport width, height, and center value blocks.
- `Label` text block.
- `AudioStreamPlayer` load, play, stop, pause/continue, volume, and pitch blocks.
- **SimpleScoring** and **SimpleEnding** helper nodes.
- **SimpleSpawner** node for spawning scenes with period, limit, and limit
  behavior controls.
- `CPUParticles2D` finished signal block.

### GDScript generation and extensibility

- Block scripts save block data inside the scene and write generated GDScript
  files under `res://generated/flowblocks/` for current scripts.
- Generated code can be viewed in the editor before running the scene.
- Blocks are defined as editable `BlockDefinition` resources under
  `addons/block_code/blocks/`.
- Custom nodes can register their own blocks programmatically with
  `get_custom_class()` and `setup_custom_blocks()`. See
  [`docs/TECH_OVERVIEW.md`](https://github.com/llPsychoFish/godot-flowblocks/blob/dev/docs/TECH_OVERVIEW.md).
- Block extension scripts can provide context-sensitive defaults.
- Localization uses Godot gettext PO files in `addons/block_code/locale/`.
  Editor translations require Godot 4.4 or newer.

### Current limitations

- Hybrid coexistence requires a saved scene and a version-1 block script.
  Version-0 scenes keep the legacy inline runtime path until migrated by saving
  an edited block script in the editor.
- Raw overrides of `_ready()`, `_process()`, `_physics_process()`, or `_init()`
  without `super()` bypass generated setup and hooks.
- Generated files are machine-owned and manual edits require confirmation before
  replacement.
- **Sync from GDScript** requires a format version 2 generated file. It converts
  only managed FlowBlocks functions, refuses conflicting edits, keeps
  unsupported statements as raw-code blocks, and keeps a backup. Handwritten
  code is never converted.
- Script adoption is experimental and read-only in the editor, and is hidden
  unless the `flowblocks/experimental` project setting is `true`. Lifecycle
  extraction is not a completed user feature.
- The block language and scene data format are experimental. Back up projects
  before upgrading the plugin.
- Some custom-node blocks are defined in GDScript rather than `.tres` resources.

## Installation

FlowBlocks requires **Godot 4.4 Stable** as its baseline. See
[Compatibility](#compatibility).

### Try the demo project

1. Clone this repository:

   ```shell
   git clone https://github.com/llPsychoFish/godot-flowblocks.git
   cd godot-flowblocks
   ```

2. Open `project.godot` in Godot 4.4 Stable.
3. If the editor reports missing scripts or resources on first open, reload
   the project once. This is a known Godot import behavior.
4. Run the project. The included Pong scene opens as the main scene. Other
   examples are under `addons/block_code/examples/`.

### Install in your own Godot project

1. Copy the `addons/block_code/` folder from this repository into your
   project's `res://addons/` folder. Keep the folder name `block_code` for
   compatibility.
2. Open **Project → Project Settings → Plugins**.
3. Enable **FlowBlocks**.

The plugin itself has no extra runtime dependencies. The `addons/gut/` and
`addons/plugin_refresher/` folders are development tools for this repository
and are not required in your project.

FlowBlocks is not currently distributed through the Godot Asset Library.
Install it from this repository.

## Quick start

1. Open a scene and select the node you want to give behavior to.
2. Open the **FlowBlocks** panel in the bottom editor dock.
3. Click **Add Block Code**. This adds a `BlockCode` child node to the selected
   node. The node name stays `BlockCode` for compatibility with existing
   scenes and scripts.
4. Drag blocks from the picker onto the canvas and snap them together.
5. Select another node to edit its block script, or use the generated script
   preview to inspect the result.
6. Save the scene and run it. FlowBlocks writes the generated script under
   `res://generated/flowblocks/` when you save. At runtime, the `BlockCode`
   node attaches that script if the parent node does not already use it.

For detailed usage instructions, see
[`docs/USAGE.md`](https://github.com/llPsychoFish/godot-flowblocks/blob/dev/docs/USAGE.md).

> **Note:** For current block scripts in saved scenes, FlowBlocks keeps an
> existing handwritten script and attaches a generated script that extends it.
> Legacy version-0 scenes still replace the parent script at runtime until they
> are migrated.

## Compatibility

| Environment | Status |
|---|---|
| **Godot 4.4 Stable on Linux** | Primary development baseline. Tested with the repository GUT suite and script coexistence prototypes. |
| **Godot 4.6 Stable on Windows** | Secondary target. Not yet verified. |
| Other Godot 4.x versions | Not verified. The project configuration targets Godot 4.4. |

The editor translation support requires Godot 4.4 or newer. Issues on other
versions are welcome, but support is not claimed until they are tested.

CI runs the GUT suite and prototypes on Godot 4.4 Stable on Linux only.
Godot 4.6 Stable on Windows is a secondary target that is not covered by CI
and still needs manual verification.

## Development status and roadmap

FlowBlocks is in active early development. The format and APIs may change.

- **Done:** technical audit, architecture decisions, and script coexistence
  prototypes. See
  [`docs/MILESTONE_2_DECISIONS.md`](https://github.com/llPsychoFish/godot-flowblocks/blob/dev/docs/MILESTONE_2_DECISIONS.md)
  and
  [`TECHNICAL_AUDIT_REPORT.md`](https://github.com/llPsychoFish/godot-flowblocks/blob/dev/TECHNICAL_AUDIT_REPORT.md).
- **Implemented:** hybrid workflows on saved scenes, format-v2 generated
  hooks, sync from edited generated GDScript back into blocks with preview,
  backup, undo and raw-code preservation, attach guards and collision messages
  for existing scripts, and handwritten-script signal/method interop.
- **Remaining:** editor-GUI manual verification (see `MANUAL_TESTS.md`), exported
  game checks, and release verification on Godot 4.6 Windows.

The full technical plan is in
[`docs/MILESTONE_3_IMPLEMENTATION_PLAN.md`](https://github.com/llPsychoFish/godot-flowblocks/blob/dev/docs/MILESTONE_3_IMPLEMENTATION_PLAN.md).
Design background is in
[`docs/PEDAGOGY.md`](https://github.com/llPsychoFish/godot-flowblocks/blob/dev/docs/PEDAGOGY.md)
and
[`docs/TECH_OVERVIEW.md`](https://github.com/llPsychoFish/godot-flowblocks/blob/dev/docs/TECH_OVERVIEW.md).

## Project origin and attribution

FlowBlocks is an independent fork and continued development of the **Godot
Block Coding Plugin**, originally created by
[Endless OS Foundation](https://endlessos.org). The original project is at
[github.com/endlessm/godot-block-coding](https://github.com/endlessm/godot-block-coding).

Upstream copyright and license notices remain in place. FlowBlocks is not
affiliated with, sponsored by, or endorsed by Endless OS Foundation. FlowBlocks
is also not an official Godot addon and is not affiliated with the Godot Engine
project.

## Contributing and feedback

This project is small and evolving. Focused bug reports, documentation fixes,
and improvements are welcome.

- Report bugs and suggest features in the
  [FlowBlocks issue tracker](https://github.com/llPsychoFish/godot-flowblocks/issues).
- Include your Godot version, operating system, steps to reproduce, and any
  relevant logs.
- Follow the
  [`CODE_OF_CONDUCT.md`](https://github.com/llPsychoFish/godot-flowblocks/blob/dev/CODE_OF_CONDUCT.md).
- For larger changes, open an issue first so the approach can be discussed.

Please use the FlowBlocks issue tracker for this fork. Do not send fork issues
to the upstream project's tracker or discussion board.

## License

FlowBlocks is released under the **MIT License**. The original copyright notice
for the Godot Block Coding Plugin is preserved:

> Copyright (c) 2024 Endless OS Foundation

See [`LICENSE`](https://github.com/llPsychoFish/godot-flowblocks/blob/dev/LICENSE)
for the full text. The addon copy at
[`addons/block_code/LICENSE`](https://github.com/llPsychoFish/godot-flowblocks/blob/dev/addons/block_code/LICENSE)
is unchanged. Bundled development addons such as GUT and Plugin Refresher keep
their own licenses.

## Development

Development setup, pre-commit checks, GUT test commands, localization
workflow, and development installation steps are documented in
[`docs/DEVELOPMENT.md`](https://github.com/llPsychoFish/godot-flowblocks/blob/dev/docs/DEVELOPMENT.md).

Quick test command:

```shell
godot --path . --headless -s addons/gut/gut_cmdln.gd -gexit
```
