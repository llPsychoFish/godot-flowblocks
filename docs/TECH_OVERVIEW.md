# Technical Overview

## How to create a new block

FlowBlocks is the visual programming addon for Godot. Blocks can be created by adding a `BlockDefinition` resource. The global blocks live in resource files under `addons/block_code/blocks/` and are organized in folders by category. You can edit these files in the Godot editor directly, by opening them from the Filesystem Dock. As any other Godot resource, they show up in the Inspector. You can use current ones as reference.

Currently, blocks for custom nodes can't be defined in the same way. They are instead defined programmatically in their GDScript by adding two functions: `func get_custom_class()` and `static func setup_custom_blocks()`. This is expected to be fixed in the future. See the "Simple" nodes provided by this plugin for reference. For example, `addons/block_code/simple_nodes/simple_character/simple_character.gd`.

You don't have to worry for adding blocks for properties setter, getter or "changer". These are generated dynamically in `addons/block_code/code_generation/blocks_catalog.gd`.

## User Interface

The plugin adds a new tab "FlowBlocks" to the editor bottom dock. This contains the `MainPanel` control scene. Which has the following elements:
	* The `Picker`: Contains the list of blocks organized in categories.
	* The `BlockCanvas`: Is where placed blocks live. It edits the `BlockScriptSerialization` that generates the code.
	* The `TitleBar`: Has a dropdown to switch the BlockCode being edited and other controls.
	* The `DragManager`: Determines how blocks are snapped, and what happens when you drag a block from either the `Picker` or the `BlockCanvas`.

The `DragManager` looks for the closest compatible snap point within a certain range, and if it exists, will show a preview where your `Block` will go if you drop it.
	* Each `Block` has a `block_type` property, and so does each snap point. They must match to snap.
	* If a `Block` has the block type `VALUE`, it should have a `variant_type` property (since it represents a value). In that case, it's `variant_type` is considered for snapping along with the snap point's `variant_type`.

The `Block` UI is a regular Godot scene. There is one per each `block_type`. One current discrepancy is that the UI for the `VALUE` block type is called `ParameterBlock`. All others match: eg. for the `CONTROL` type there is a `ControlBlock` scene.

The `BlockCanvas` is filled with blocks as defined in the `BlockScriptSerialization`. When the user interacts with the `BlockCanvas`, the `BlockScriptSerialization` regenerates its GDScript. For instance when the user attaches blocks, or changes the block text input or dropdowns (scene instances of `ParameterInput`).

## Coexistence generation and application

The coexistence pipeline uses `ScriptInheritancePlanner` to choose the inheritance
mode, `ScriptGenerator.generate_coexistence_script()` to build lifecycle and
signal hooks, `GeneratedScriptValidator` to validate the candidate source, and
`GeneratedScriptStore` to write it atomically inside the managed directory.
`ScriptCoexistenceApplier` performs editor saves transactionally and applies
generated scripts at runtime only when the attachment is not already correct.

Generated hooks are `_flowblocks_on_ready`, `_flowblocks_on_process`,
`_flowblocks_on_physics_process`, and `_flowblocks_on_<signal_name>`. Signal
connections are guarded with `has_signal` and `is_connected` in `_ready()`.
Raw overrides of `_ready`, `_process`, `_physics_process`, or `_init` without
`super()` bypass generated setup and hook execution.

## Validation

Validation runs before any generated file write or script attach. It checks
extends targets, signal existence, generated signal hook argument counts, and
`super` calls for methods in the base script chain. It also compiles the
candidate with in-memory `GDScript.reload()` and `can_instantiate()`.

Errors use dictionaries with `category`, `code`, `message`, `severity`,
`symbol`, and `phase`. A failed validation leaves the previous generated file,
working script, properties, and serialized metadata unchanged, and creates no
UndoRedo action. Godot 4.4 does not expose structured parser line numbers or
messages through public API, so the editor shows the error code text plus
semantic messages.

## Collision protection

The member collision checker runs before semantic and parse validation. It
collects base script members and native class members, then compares generated
variables, custom methods, lifecycle wrappers, hooks, and helpers. Lifecycle
wrappers and generated `_flowblocks_on_*` hooks can override base methods with
`super`. Other collisions, helper conflicts, and reserved `_flowblocks_` names
block save and report a collision error. Public generated names are never
renamed automatically. In `USER_EXTENDS_GENERATED`, only the chain below the
generated script is checked, so derived user overrides are allowed.

