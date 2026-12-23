# Manual tests (about 20 minutes, in the real Godot editor)

Do these after the agent finishes. The agent cannot run the editor, so these are
the checks that matter most. Mark each row Pass / Fail and note what you saw.
Bring the Fail rows back to me.

Setup: Godot 4.4, the FlowBlocks project or a fresh project with the addon
copied in. Make a scene `level.tscn` with a CharacterBody2D named `Player`
and **save the scene**. Create `res://player.gd`:

```gdscript
class_name Player
extends CharacterBody2D

signal jumped

@export var speed := 200.0
var score := 0

func _ready():
	print("PLAYER ready")

func _physics_process(delta):
	var dir = Input.get_axis("ui_left", "ui_right")
	velocity.x = dir * speed
	move_and_slide()
	if Input.is_action_just_pressed("ui_accept"):
		jumped.emit()
```

Attach it to `Player`.

All rows need the real Godot editor and are **NEEDS-MANUAL** until you run
them. Automated API/fresh-process coverage exists where noted, but it does not
replace these editor checks.

| # | Do this | Expect | Result |
|---|---|---|---|
| 1 | Select `Player`, open the FlowBlocks panel, click **Add Block Code** | A BlockCode child appears. A message says your script stays untouched and names the generated file. Status reads `Attached to res://player.gd` and both Open buttons appear. No errors in the Output panel. | NEEDS-MANUAL |
| 2 | Add an "on ready: print BLOCK" block | Run the scene. Output shows `PLAYER ready` then `BLOCK`. Movement still works. | NEEDS-MANUAL |
| 3 | Open `res://player.gd` | File is exactly what you wrote. Nothing added. | NEEDS-MANUAL |
| 4 | Click Open generated script | The generated file opens and shows your block as GDScript. | NEEDS-MANUAL |
| 5 | In the generated file, change the printed text to `HELLO` and save | The panel shows "Generated script was edited by hand. Sync from GDScript to apply." | NEEDS-MANUAL |
| 6 | Click Sync from GDScript | Preview shows "N blocks recognized, M kept as raw code, K problems" with Apply/Cancel. Click Apply. The block now reads `HELLO`. | NEEDS-MANUAL |
| 7 | Ctrl+Z after Apply, then redo (Ctrl+Shift+Z) | Undo restores the old blocks (`BLOCK`) and the saved hand-edited generated file (`HELLO` with stale header). The edited-by-hand indicator appears again. Redo restores the synced block and clean generated file (`HELLO`). | NEEDS-MANUAL |
| 8 | In the generated file, add a line the blocks can't express (e.g. a `match` statement), then Sync and Apply | It appears as a raw-code block with your exact text. Regenerated file keeps it. | NEEDS-MANUAL |
| 9 | In `player.gd`, delete `_ready()` entirely and run | Game starts with no parse error. `BLOCK`/`HELLO` still prints. (API fresh-process test exists.) | NEEDS-MANUAL |
| 10 | In `player.gd`, add a new `_process(delta)` and run | Your `_process` runs and the blocks still work. (API fresh-process test exists.) | NEEDS-MANUAL |
| 11 | Add a block "when `jumped` is emitted: print JUMP" and run, press Space | `jumped` appears in the picker under Communication \| Methods. `JUMP` prints. (API fresh-process `jump()` test exists.) | NEEDS-MANUAL |
| 12 | Delete the BlockCode node with the panel button, then undo, then redo | Delete restores your script. Undo brings blocks back. Redo removes again. | NEEDS-MANUAL |
| 13 | Delete or cut the BlockCode node from the **Scene dock** instead | Known gap. Note what happens (for example, the generated script may stay attached). Keep this limitation until panel deletion handles Scene dock edits. | NEEDS-MANUAL |
| 14 | Click **Add Block Code** on a node whose script is **built-in** (embedded) | A clear message to save the script as a .gd file first, not a silent failure. | NEEDS-MANUAL |
| 15 | Click **Add Block Code** while the scene is **unsaved** | A clear ask to save the scene first, not lost work. | NEEDS-MANUAL |
| 16 | Close and reopen the project, reopen the scene, run | Everything still works. | NEEDS-MANUAL |

If any step crashes the editor or shows a red error in the Output panel, copy
the exact text. That is the most useful thing you can send back.

## Empty workspace, source-ID consistency, and blocks-first check

This scenario covers the empty default workspace, instanced-scene source-ID
resolution, and adding/removing lifecycle events manually.

| # | Do this | Expect | Result |
|---|---|---|---|
| 17 | Create `res://scenes/player.tscn` with a `CharacterBody2D` root and attach a handwritten `player.gd` (with `class_name` if supported, `_ready()`, and `_physics_process()` movement) | Scene saves cleanly. (Note: if you moved/rotated/scaled the root node itself, Godot shows its standard scene-root transform warning — FlowBlocks does not modify or reset transforms.) | NEEDS-MANUAL |
| 18 | Click **Add Block Code** on the `Player` node and open the workspace | The workspace starts completely empty (no auto-inserted `When Starting`, `When Process`, or `When Physics Process`). | NEEDS-MANUAL |
| 19 | Save and run `player.tscn` (and also run it instanced inside a `main.tscn`) | Original `_ready()` prints once and `_physics_process()` moves the character. No `source_id_mismatch` error appears in Output. | NEEDS-MANUAL |
| 20 | Drag in `When Starting`, add a simple action (e.g. `print("BLOCK")`), save, and run | Both handwritten and visual behaviour execute once each. | NEEDS-MANUAL |
| 21 | Remove `When Starting`, save, close and reopen the scene, and run again (both standalone and instanced) | Handwritten player still works, generated script belongs to `res://scenes/player.tscn::.`, and no `source_id_mismatch` error appears. | NEEDS-MANUAL |
| 22 | On a brand-new node with no script (blocks-first), click **Add Block Code** | Workspace starts empty. Drag in `When Starting`, `When Process`, or `When Physics Process` manually; only the events you added are generated. | NEEDS-MANUAL |

## Generated script naming and discoverability

This scenario verifies the descriptive `<scene>_<node>_<hash>_blocks.gd`
filename convention, **Open generated script**, and **Show in FileSystem**.

| # | Do this | Expect | Result |
|---|---|---|---|
| 23 | Create a `Player` scene (`res://scenes/player.tscn`), attach handwritten `player.gd`, add FlowBlocks, and generate visual logic | Generated file is named `player_root_<hash>_blocks.gd` under `res://generated/flowblocks/scenes/player/`. | NEEDS-MANUAL |
| 24 | Click **Open generated script** in the FlowBlocks panel | The generated script opens in Godot's built-in Script Editor (not an external editor). | NEEDS-MANUAL |
| 25 | Click **Show in FileSystem** | Godot's FileSystem dock selects the generated file without creating or regenerating anything. | NEEDS-MANUAL |
| 26 | Close the script tab, then click **Open generated script** again; click it a second time while already open | Reopens cleanly; clicking while already open focuses the existing tab instead of duplicating it. | NEEDS-MANUAL |
| 27 | Manually edit a supported managed function in the generated file and save | Status label warns the file was edited by hand; **Sync from GDScript** detects it, and regeneration never overwrites `player.gd`. | NEEDS-MANUAL |
| 28 | Test two different nodes with the same name in different subtrees of the same scene (e.g. `Group1/Hero` and `Group2/Hero`) | Both generate distinct filenames (`<scene>_Group1__Hero_<hash>_blocks.gd` vs `<scene>_Group2__Hero_<hash>_blocks.gd`). | NEEDS-MANUAL |
| 29 | Test two different scenes with similarly named nodes (e.g. `level_a.tscn` `Hero` and `level_b.tscn` `Hero`) | Both generate distinct filenames prefixed with their scene name (`level_a_Hero_...` vs `level_b_Hero_...`). | NEEDS-MANUAL |
| 30 | Delete or alter the source ID in a generated file header (or delete the file) and reopen the panel | **Open generated script** and **Show in FileSystem** disable and report the problem without regenerating or overwriting anything. | NEEDS-MANUAL |

## Synchronization conflict, export, and experimental adoption checks

| # | Do this | Expect | Result |
|---|---|---|---|
| 31 | Edit a managed function in the generated file and save. Also change a block and save so the blocks and generated file conflict. Click **Sync from GDScript** | The dialog reports conflicting changes or requires review and refuses automatic import. Cancel leaves blocks, the generated file, and handwritten scripts unchanged. | NEEDS-MANUAL |
| 32 | Export the project with Godot 4.4 export templates, then run the exported build with a scene that uses a FlowBlocks-generated script | The exported game starts, the handwritten script and blocks run, and there are no missing-script or parse errors. | NEEDS-MANUAL |
| 33 | With `flowblocks/experimental` at its default `false`, select a node and open the FlowBlocks panel. Then set the setting to `true` and reopen the panel | **Review Script Adoption** stays hidden when `false` and becomes visible when `true`. The opened dialog is read-only and does not copy, attach, or rewrite scripts. | NEEDS-MANUAL |
| 34 | Add `print("Manual Test Edit")` inside a managed generated function, save, click **Sync from GDScript**, then **Apply**, then press Ctrl+Z | The new block disappears. The generated file keeps the manual print statement (the pre-Apply file is restored exactly). The edited-by-hand indicator appears again. No crash. | NEEDS-MANUAL |
| 35 | With the state from row 34, press Ctrl+S, close the scene, reopen it, and inspect blocks and the generated file | Scene saves without crashing. Blocks show the old visual state. The generated file still contains `print("Manual Test Edit")`. The edited-by-hand indicator is visible. | NEEDS-MANUAL |
| 36 | From the state after row 34, press Ctrl+Shift+Z (redo), then Ctrl+Z again, then click **Sync from GDScript** and **Apply** | Redo restores the synced blocks and clean generated file. Undo again keeps the manual generated file and shows the indicator. The next Sync preview recognizes both blocks and Apply succeeds with another backup. | NEEDS-MANUAL |
