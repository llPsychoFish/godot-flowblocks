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
| 1 | Select `Player`, open the FlowBlocks panel, click Add FlowBlocks | A BlockCode child appears. A message says your script stays untouched and names the generated file. Status reads `Attached to res://player.gd` and both Open buttons appear. No errors in the Output panel. | NEEDS-MANUAL |
| 2 | Add an "on ready: print BLOCK" block | Run the scene. Output shows `PLAYER ready` then `BLOCK`. Movement still works. | NEEDS-MANUAL |
| 3 | Open `res://player.gd` | File is exactly what you wrote. Nothing added. | NEEDS-MANUAL |
| 4 | Click Open generated script | The generated file opens and shows your block as GDScript. | NEEDS-MANUAL |
| 5 | In the generated file, change the printed text to `HELLO` and save | The panel shows "Generated script was edited by hand. Sync from GDScript to apply." | NEEDS-MANUAL |
| 6 | Click Sync from GDScript | Preview shows "N blocks recognized, M kept as raw code, K problems" with Apply/Cancel. Click Apply. The block now reads `HELLO`. | NEEDS-MANUAL |
| 7 | Ctrl+Z after Apply | Block text and the generated file go back to `BLOCK`. | NEEDS-MANUAL |
| 8 | In the generated file, add a line the blocks can't express (e.g. a `match` statement), then Sync and Apply | It appears as a raw-code block with your exact text. Regenerated file keeps it. | NEEDS-MANUAL |
| 9 | In `player.gd`, delete `_ready()` entirely and run | Game starts with no parse error. `BLOCK`/`HELLO` still prints. (API fresh-process test exists.) | NEEDS-MANUAL |
| 10 | In `player.gd`, add a new `_process(delta)` and run | Your `_process` runs and the blocks still work. (API fresh-process test exists.) | NEEDS-MANUAL |
| 11 | Add a block "when `jumped` is emitted: print JUMP" and run, press Space | `jumped` appears in the picker under Communication \| Methods. `JUMP` prints. (API fresh-process `jump()` test exists.) | NEEDS-MANUAL |
| 12 | Delete the BlockCode node with the panel button, then undo, then redo | Delete restores your script. Undo brings blocks back. Redo removes again. | NEEDS-MANUAL |
| 13 | Delete the BlockCode node from the **Scene dock** instead | Known gap. Note what happens (script stays attached?). | NEEDS-MANUAL |
| 14 | Add FlowBlocks on a node whose script is **built-in** (embedded) | A clear message to save the script as a .gd file first, not a silent failure. | NEEDS-MANUAL |
| 15 | Add FlowBlocks while the scene is **unsaved** | A clear ask to save the scene first, not lost work. | NEEDS-MANUAL |
| 16 | Close and reopen the project, reopen the scene, run | Everything still works. | NEEDS-MANUAL |

If any step crashes the editor or shows a red error in the Output panel, copy
the exact text. That is the most useful thing you can send back.
