# User Documentation

## Adding a FlowBlocks Script to a Node

1. Open a scene, select a node, and observe that there's a **FlowBlocks** section within the lower central pane of the Godot editor, where you usually find debugging, animation and shader functionality. Click **FlowBlocks** and then use the **Add Block Code** button to create a block canvas.

2. Drag blocks from the picker and snap them together to create a script. You can switch to other block scripts by selecting the respective node from the scene tree.

3. **Run** the scene to see your block scripts in action. Block scripts are saved within the scene. The helper node remains named `BlockCode` for compatibility with existing scenes.

Block scripts run against the node where you created them. The "remove" block is going to remove that node, not any other.

The selection of available blocks varies based on the node type. For example, create a block script on an `Area2D` and you will notice that you have an `when this node collides with (something)` signal handling block available. Create a node script on an `AnimationPlayer` node and you will observe blocks for starting and stopping animations.

## Communicating Code Blocks

The "Communication" category provides blocks for this.

To communicate two nodes A and B:

1. Add a FlowBlocks script to B. Add a `define method (method_name)` entry block in B. Choose a descriptive name and remember it.

2. Add a FlowBlocks script to A. Add a `call method (method_name) on node (node)` and snap it where needed.

3. Still in the FlowBlocks script for A, use the single block under category "Communication | Nodes" for referencing nodes. From the dropdown, select node B.

You can also communicate with multiple nodes at the same time:

1. Add `define method (method_name)` entry block to the target nodes.

2. Add the target nodes to a group. You can do this directly from the Nodes -> Groups dock. Or you can do it dynamically using blocks `add to group (group)` and `remove from group (group)`.

3. In a FlowBlocks script, add `call method (method_name) in group (group)`.

From above, you can see that if you wish to switch context to another node, you first need to define a function in that other node, and then call it. Once execution jumps into that function, blocks will now act against that other node, and you'll have access to type-specific blocks belonging to that other node. You'll need to do this kind of thing if you want to e.g. trigger the removal of another node, or trigger an animation to start playing. This is both strong in conveying the concepts of objects and encapsulation, while also a bit tedious - we may revisit in the future!

## Using a handwritten script with FlowBlocks

You can keep writing normal GDScript on a node and use FlowBlocks on the same
node. Your script stays untouched. FlowBlocks writes its generated script under
`res://generated/flowblocks/` and makes it extend your script (or, when you
switch manually, makes your script extend the generated script).

When you click **Add Block Code** on a node that already has a script, the
panel tells you the script stays untouched and which generated file will be
created. Adding is refused with a clear message for unsaved scenes, built-in
(embedded) scripts, and scripts with syntax errors. After attaching, the panel
shows **Attached to `res://...`** and buttons **Open my script** and **Open
generated script**.

These editor-panel steps need manual verification in the Godot editor. See
`MANUAL_TESTS.md`.

- **Signals you declare** in your handwritten script appear in the block picker
  under `Communication | Methods` as `when <signal> is emitted`. Attach blocks
  below it. The generated handler uses the signal arguments and connects in
  `_flowblocks_connect_signals()` before the ready blocks run.
- **Methods you define with blocks** (`define method <name>`) are generated as
  normal methods on the node. Your handwritten code can call them with
  `has_method("<name>")` and `call("<name>", ...)`.
- **Your hooks** `_ready_blocks`, `_process_blocks`, `_physics_process_blocks`,
  and `_flowblocks_on_<signal>` are called through `has_method()`/`call()`.
  Define one in your handwritten script and FlowBlocks calls it without
  `super()`; you can add or remove it later.

Example handwritten script:

```gdscript
extends CharacterBody2D

signal jumped

var log: Array[String] = []

func _ready() -> void:
    log.append("PLAYER ready")

func _physics_process(delta: float) -> void:
    if has_method("visual_action"):
        call("visual_action")
```

In FlowBlocks, add `when jumped is emitted` blocks and a `define method
visual_action` entry block. The generated script extends this file, connects
`jumped` to `_jumped_blocks`, and exposes `visual_action()` so `call()` finds
it. Your `_ready()` and `_physics_process()` keep running as written.

## Editing the generated script and syncing back

The generated file is machine-owned. If you edit it by hand, the FlowBlocks
panel shows a generated-script-edited indicator and enables **Sync from
GDScript**.

1. Edit a managed function in the generated file and save it.
2. Click **Sync from GDScript**. The preview shows how many blocks were
   recognized, how many statements will be kept as raw code, and how many
   problems were found.
3. Click **Apply** to replace the visual-owned block data and regenerate the
   file, or **Cancel** to leave everything unchanged.
4. Ctrl+Z restores the previous blocks and the generated file from before
   **Apply**. If that earlier file had manual edits, those edits are restored
   too and the edited-by-hand indicator appears again. Undo does not blend the
   visual blocks with a clean generated file, and it never discards manual
   code. Redo restores the synced blocks and generated file.

Only managed FlowBlocks functions are converted back. Handwritten code and the
handwritten base script are never changed. Unsupported statements are kept as
raw-code blocks with their exact text. A backup of the hand-edited generated
file is kept. Syntax errors, conflicting edits, or unrecognized top-level members
are reported and refused without changing anything.

Sync from GDScript needs a format version 2 generated file. If the panel says
the generated file is format version 1, the panel and the Sync dialog show the
steps to regenerate it as format version 2.

Sync limitations: only managed FlowBlocks functions are converted. Handwritten
code and the handwritten base script are never changed. Conflicting edits are
refused with a review message, unsupported statements become raw-code blocks,
and a backup of the hand-edited generated file is kept.

## Experimental script adoption

Script adoption is experimental and disabled by default. The project setting
`flowblocks/experimental` hides **Review Script Adoption** unless it is `true`.
When enabled, **Review Script Adoption** opens a read-only preflight and review
dialog; it does not copy, attach, or rewrite scripts. It requires a saved scene
and a `.gd` script, and some script features are blocked or need review. The
original handwritten script is never modified. Lifecycle extraction is not
completed and is not a user feature.

## High Level Blocks

We have some high level blocks for simplifying common game elements.

* Add a **SimpleCharacter** node to get a game element that can be connected to keyboard and gamepad input with just one type-specific block.

* Add a **SimpleScoring** node to display a score on-screen, accompanied by simple blocks for adjusting that score.

* Add a **SimpleSpawner** node to spawn other scenes, with blocks for controlling the spawn emition and period.

* Add a **SimpleEnding** node for displaying "You win" or "Game over" in the screen with one type-specific block.

## Changing or getting any node property

Common properties like `Node2D.position` have blocks ready to be used in the picker. But (almost) any property that appears in the Inspector can be used in blocks through drag & drop:

1. Open the FlowBlocks panel at the lower central pane, if not already opened.

2. In the Scene tree, select the parent node that has the `BlockCode` script. The editor should now show its properties in the Inspector and the block canvas at the same time.

3. To access a node's property, drag the property label from the Inspector dock and drop it into the block canvas. This will create a block representing its value. You can then snap this value block into other blocks.

4. To modify the property's value, start dragging as above but press & hold Ctrl key while dropping. This will create a `set ... to (value)` block for the property.

## Referencing files in blocks

Some blocks require a file path as parameter. The `load file (file_path) as sound` is one such case. You can use drag & drop to avoid typing the file path:

1. Drag a file from the Filesystem dock and drop it into the block canvas. It will become a constant value block holding the file's resource full path.

2. Then drag the new block to the parameter slot that requires a file path.

## Generated scripts and hooks

FlowBlocks writes coexistence scripts below `res://generated/flowblocks/`.
Generated files are machine-owned. Do not edit them by hand; edit the blocks or
the handwritten script instead.

Generated scripts use hooks instead of putting visual logic directly in
lifecycle methods:

- `_ready_blocks()`
- `_process_blocks(delta)`
- `_physics_process_blocks(delta)`
- `<signal_name>_blocks(...)` for signal blocks

### Execution order

When the target node enters the tree, execution runs in this order:

1. **Handwritten code** — the user's own `_ready()`, `_process()`, etc. run first.
2. **Base user hook** — if the user defined a hook method (e.g. `_ready_blocks`),
   FlowBlocks calls it via `has_method()`/`call()` so the engine handles signal
   arity and the user can override it without `super()`.
3. **Blocks** — the generated visual logic runs last, inside the generated hook.

Signal connections are established in `_flowblocks_connect_signals()` by
`BlockCode` before deferred `_ready_blocks()` runs. Generated hooks are named
`_<signal_name>_blocks` and are connected to the target's signals directly.
FlowBlocks does not generate `_init()`.

If your handwritten script extends a generated script and overrides a hook,
the generated code calls your hook via `call()` — you do not need `super()`.
For example:

```gdscript
func _ready_blocks() -> void:
    print("Handwritten ready code")
```

**Raw override limitation:** overriding `_ready()`, `_process()`,
`_physics_process()`, or `_init()` in a user script without calling `super()`
bypasses generated setup, signal connections, or hooks.

### Node processing flags

FlowBlocks never forces the processing flag on. It reads/observes the target's
`process_mode` and `process_priority` in `_ready()` and mirrors them onto the
BlockCode node so blocks run under the same conditions as the target. A
handwritten `set_process(false)` in the user's `_ready` keeps blocks off, and
re-enabling processing resumes them.

### Sibling ordering

When a parent node and its BlockCode child both define lifecycle methods, the
parent's methods run before the BlockCode's generated hooks. BlockCode nodes
are placed after siblings in the tree so parent logic executes first.

Legacy version-0 scenes keep the old inline runtime path. Loading a scene does
not write generated files, and automatic migration is not active yet.

## Other suggestions

Lean into animations! Godot's animations functionality goes beyond just simple animations of graphics. You can do so much by combining block coding with Godot's powerful animations editor.

