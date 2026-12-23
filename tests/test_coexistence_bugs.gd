extends GutTest

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Planner = preload("res://addons/block_code/script_coexistence/script_inheritance_planner.gd")
const Applier = preload("res://addons/block_code/script_coexistence/script_coexistence_applier.gd")
const Store = preload("res://addons/block_code/script_coexistence/generated_script_store.gd")
const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const BlockScriptSerializationScript = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const Types = preload("res://addons/block_code/types/types.gd")
const MainPanelScript = preload("res://addons/block_code/ui/main_panel.gd")
const RawCode = preload("res://addons/block_code/script_sync/raw_code.gd")

const TEST_ROOT := "user://coexistence_bug_tests/"
const SCENE_PATH := "res://tests/coexistence_bug_scene.tscn"


func before_each() -> void:
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(TEST_ROOT))


func after_each() -> void:
	_remove_tree(TEST_ROOT)


func _remove_tree(path: String) -> void:
	var abs_path := ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs_path):
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry == "." or entry == "..":
			entry = dir.get_next()
			continue
		var child := path.path_join(entry)
		if dir.current_is_dir():
			_remove_tree(child)
		else:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(child))
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(abs_path)


func _write_text(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func _read_text(path: String) -> String:
	return FileAccess.get_file_as_string(path)


func _entry_def(name: StringName, code_template: String, signal_name: String = "") -> BlockDefinition:
	var d := BlockDefinition.new()
	d.name = name
	d.type = Types.BlockType.ENTRY
	d.code_template = code_template
	d.signal_name = signal_name
	return d


func _stmt_def(code_template: String) -> BlockDefinition:
	var d := BlockDefinition.new()
	d.name = &"test_stmt"
	d.type = Types.BlockType.STATEMENT
	d.code_template = code_template
	return d


func _ast_with_entries(entries: Array) -> ASTList:
	var list := ASTList.new()
	for entry in entries:
		var ast := BlockAST.new()
		ast.root = BlockAST.ASTNode.new()
		ast.root.data = _entry_def(entry["name"], entry["template"], entry.get("signal_name", ""))
		if entry.has("raw_code"):
			var raw_node := BlockAST.ASTNode.new()
			raw_node.data = RawCode.get_definition()
			raw_node.raw_code = str(entry["raw_code"])
			ast.root.children.append(raw_node)
		for stmt_code in entry.get("stmts", []):
			var node := BlockAST.ASTNode.new()
			node.data = _stmt_def(stmt_code)
			ast.root.children.append(node)
		list.append(ast, Vector2.ZERO)
	return list


func _block_script(version: int = 1) -> BlockScriptSerialization:
	return BlockScriptSerializationScript.new("Node2D", [], [], "", version)


func _make_target(target_name: String = "Player") -> Array:
	var root := Node.new()
	root.name = "Root"
	var target := Node2D.new()
	target.name = target_name
	root.add_child(target)
	target.owner = root
	return [root, target]


func _add_block_code(target: Node, block_script) -> BlockCode:
	var block_code := BlockCode.new()
	block_code.name = "BlockCode"
	block_code.block_script = block_script
	target.add_child(block_code)
	return block_code


func _commit(
	block_code: BlockCode,
	block_script,
	ast_list: ASTList,
	generated_path: String,
	overwrite: bool = false
) -> Dictionary:
	return Applier.commit_editor(
		block_code, block_script, ast_list, SCENE_PATH, overwrite, TEST_ROOT, generated_path
	)


func _await_frames(count: int = 2) -> void:
	for _i in range(count):
		await get_tree().process_frame


func _run_ready(target: Node) -> void:
	if target.has_method("_flowblocks_connect_signals"):
		target.call("_flowblocks_connect_signals")
	if target.has_method("_ready"):
		target.call("_ready")
	if target.has_method("_ready_blocks"):
		target.call("_ready_blocks")


func _run_process(target: Node, delta: float) -> void:
	if target.has_method("_process"):
		target.call("_process", delta)
	if target.has_method("_process_blocks"):
		target.call("_process_blocks", delta)


func _run_physics_process(target: Node, delta: float) -> void:
	if target.has_method("_physics_process"):
		target.call("_physics_process", delta)
	if target.has_method("_physics_process_blocks"):
		target.call("_physics_process_blocks", delta)


# =============================================================================
# BUG 1: methods added or removed in handwritten script after saving blocks
# =============================================================================


func test_bug1_ready_added_later_runs_user_then_block() -> void:
	var user_path := TEST_ROOT + "b1_ready_user.gd"
	_write_text(
		user_path,
		"extends Node2D\nvar log: Array[String] = []\n"
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_not_null(user_script)

	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_ready_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK\")"]}
	])
	var commit_res := _commit(block_code, block_script, ast, gen_path)
	assert_true(commit_res["ok"], str(commit_res.get("errors", [])))

	# User edits their script on disk to add _ready() WITHOUT re-saving blocks.
	_write_text(
		user_path,
		"extends Node2D\nvar log: Array[String] = []\nfunc _ready() -> void:\n\tlog.append(\"USER\")\n"
	)

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))

	_run_ready(target)
	assert_eq(target.get("log"), ["USER", "BLOCK"])
	root.free()


func test_bug1_ready_removed_later_recovers_and_keeps_user_in_chain() -> void:
	var user_path := TEST_ROOT + "b1_ready_rem_user.gd"
	_write_text(
		user_path,
		"extends Node2D\nvar log: Array[String] = []\nfunc _ready() -> void:\n\tlog.append(\"USER\")\n"
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_ready_rem_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK\")"]}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])

	# Now user removes _ready() from their script on disk.
	_write_text(
		user_path,
		"extends Node2D\nvar log: Array[String] = []\nfunc user_helper() -> String:\n\treturn \"ok\"\n"
	)

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	assert_not_null(target.get_script().get_base_script(), "User script must stay in the chain")
	assert_eq(str(target.get_script().get_base_script().resource_path), user_path)

	_run_ready(target)
	assert_eq(target.get("log"), ["BLOCK"])
	assert_eq(target.call("user_helper"), "ok")
	root.free()


func test_bug1_process_added_later_runs_user_then_block() -> void:
	var user_path := TEST_ROOT + "b1_proc_user.gd"
	_write_text(user_path, "extends Node2D\nvar log: Array[String] = []\n")
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_proc_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"process", "template": "func _process(delta):", "stmts": ["log.append(\"BLOCK_PROC\")"]}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])

	_write_text(
		user_path,
		"extends Node2D\nvar log: Array[String] = []\nfunc _process(delta) -> void:\n\tlog.append(\"USER_PROC\")\n"
	)

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	_run_process(target, 0.016)
	assert_eq(target.get("log"), ["USER_PROC", "BLOCK_PROC"])
	root.free()


func test_bug1_process_removed_later_recovers() -> void:
	var user_path := TEST_ROOT + "b1_proc_rem_user.gd"
	_write_text(
		user_path,
		"extends Node2D\nvar log: Array[String] = []\nfunc _process(delta) -> void:\n\tlog.append(\"USER_PROC\")\n"
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_proc_rem_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"process", "template": "func _process(delta):", "stmts": ["log.append(\"BLOCK_PROC\")"]}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])

	_write_text(user_path, "extends Node2D\nvar log: Array[String] = []\n")

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	_run_process(target, 0.016)
	assert_eq(target.get("log"), ["BLOCK_PROC"])
	root.free()


func test_bug1_physics_process_added_and_removed_later() -> void:
	var user_path := TEST_ROOT + "b1_phys_user.gd"
	_write_text(user_path, "extends Node2D\nvar log: Array[String] = []\n")
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_phys_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"physics_process", "template": "func _physics_process(delta):", "stmts": ["log.append(\"BLOCK_PHYS\")"]}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])

	_write_text(
		user_path,
		"extends Node2D\nvar log: Array[String] = []\nfunc _physics_process(delta) -> void:\n\tlog.append(\"USER_PHYS\")\n"
	)

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	_run_physics_process(target, 0.016)
	assert_eq(target.get("log"), ["USER_PHYS", "BLOCK_PHYS"])

	# Reverse: remove _physics_process again
	_write_text(user_path, "extends Node2D\nvar log: Array[String] = []\n")
	var apply_res2: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res2["ok"], str(apply_res2.get("errors", [])))
	target.set("log", [] as Array[String])
	_run_physics_process(target, 0.016)
	assert_eq(target.get("log"), ["BLOCK_PHYS"])
	root.free()


func test_bug1_signal_hook_added_and_removed_later() -> void:
	var user_path := TEST_ROOT + "b1_sig_user.gd"
	_write_text(user_path, "extends Node2D\nsignal pinged(value: int)\nvar log: Array[String] = []\n")
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_sig_blocks.gd"
	var ast := _ast_with_entries([
		{
			"name": &"on_pinged",
			"template": "func _flowblocks_on_pinged(value):",
			"signal_name": "pinged",
			"stmts": ["log.append(\"BLOCK_SIG:\" + str(value))"],
		}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])

	_write_text(
		user_path,
		"extends Node2D\nsignal pinged(value: int)\nvar log: Array[String] = []\nfunc _flowblocks_on_pinged(value) -> void:\n\tlog.append(\"USER_SIG:\" + str(value))\n"
	)

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	_run_ready(target)
	target.emit_signal("pinged", 7)
	assert_eq(target.get("log"), ["USER_SIG:7", "BLOCK_SIG:7"])
	root.free()


func test_bug1_custom_base_class_method_added_later() -> void:
	var base_path := TEST_ROOT + "b1_custom_base.gd"
	var user_path := TEST_ROOT + "b1_custom_user.gd"
	_write_text(base_path, "extends Node2D\nvar log: Array[String] = []\n")
	_write_text(user_path, "extends \"%s\"\n" % base_path)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_custom_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK\")"]}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])

	# Add _ready() to the custom grandparent base class later.
	_write_text(
		base_path,
		"extends Node2D\nvar log: Array[String] = []\nfunc _ready() -> void:\n\tlog.append(\"BASE\")\n"
	)

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	_run_ready(target)
	assert_eq(target.get("log"), ["BASE", "BLOCK"])
	root.free()


func test_bug1_preserves_exports_signals_and_onready_across_swap() -> void:
	var user_path := TEST_ROOT + "b1_preserve_user.gd"
	_write_text(
		user_path,
		"extends Node2D\n@export var speed: int = 10\nvar log: Array[String] = []\n@onready var child_ref: Node = $Marker\n"
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var marker := Node.new()
	marker.name = "Marker"
	target.add_child(marker)
	target.set_script(user_script)
	target.set("speed", 42)

	var received := []
	target.tree_exiting.connect(func(): received.append("exiting"))

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_preserve_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK:\" + str(speed))"]}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])

	# Add _ready() on disk
	_write_text(
		user_path,
		"extends Node2D\n@export var speed: int = 10\nvar log: Array[String] = []\n@onready var child_ref: Node = $Marker\nfunc _ready() -> void:\n\tlog.append(\"USER:\" + str(speed))\n"
	)

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	assert_eq(target.get("speed"), 42, "Exported property value must survive script swap")
	assert_eq(target.tree_exiting.get_connections().size(), 1, "Signal connection must survive")

	add_child_autofree(root)
	# _ready blocks are deferred until after the node's own _ready has run.
	await _await_frames(2)
	assert_eq(target.get("child_ref"), marker, "@onready variable must resolve after swap")
	assert_eq(target.get("log"), ["USER:42", "BLOCK:42"])


func test_bug1_runtime_sync_preserves_unsaved_in_memory_base_edit() -> void:
	var user_path := TEST_ROOT + "b1_unsaved_user.gd"
	_write_text(
		user_path,
		(
			"extends Node2D\nvar log: Array[String] = []\n"
			+ "func _ready() -> void:\n\tlog.append(\"USER_OLD\")\n"
		)
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_unsaved_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK\")"]}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])

	var live_base = target.get_script().get_base_script()
	assert_not_null(live_base)
	assert_eq(str(live_base.resource_path), user_path)
	var edited_source := (
		"extends Node2D\nvar log: Array[String] = []\n"
		+ "func _ready() -> void:\n\tlog.append(\"USER_NEW\")\n"
	)
	live_base.set_source_code(edited_source)
	assert_eq(live_base.reload(true), OK, "Test setup: in-memory reload must succeed")
	assert_true(_read_text(user_path).contains("USER_OLD"), "Test setup: file on disk must stay old")

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	assert_eq(
		str(live_base.get_source_code()),
		edited_source,
		"Unsaved in-memory base source must not be overwritten from disk"
	)
	assert_true(_read_text(user_path).contains("USER_OLD"), "Runtime apply must not write base files")
	_run_ready(target)
	assert_eq(target.get("log"), ["USER_NEW", "BLOCK"])
	root.free()


func test_bug1_runtime_sync_first_encounter_with_unsaved_edit_keeps_memory_and_warns() -> void:
	var user_path := TEST_ROOT + "b1_first_unsaved_user.gd"
	_write_text(
		user_path,
		(
			"extends Node2D\nvar log: Array[String] = []\n"
			+ "func _ready() -> void:\n\tlog.append(\"USER_OLD\")\n"
		)
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_first_unsaved_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK\")"]}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])

	var live_base = target.get_script().get_base_script()
	assert_not_null(live_base)
	assert_true(Applier._known_disk_sources.has(user_path))
	Applier._known_disk_sources.erase(user_path)
	var edited_source := (
		"extends Node2D\nvar log: Array[String] = []\n"
		+ "func _ready() -> void:\n\tlog.append(\"USER_FIRST\")\n"
	)
	live_base.set_source_code(edited_source)
	assert_eq(live_base.reload(true), OK, "Test setup: in-memory reload must succeed")

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	assert_gt(apply_res.get("warnings", []).size(), 0, "Ambiguous first encounter must warn")
	assert_eq(str(live_base.get_source_code()), edited_source)
	assert_true(_read_text(user_path).contains("USER_OLD"))
	_run_ready(target)
	assert_eq(target.get("log"), ["USER_FIRST", "BLOCK"])
	root.free()


func test_bug1_runtime_sync_preserves_unsaved_in_memory_base_edit_adding_method() -> void:
	var user_path := TEST_ROOT + "b1_unsaved_add_user.gd"
	_write_text(user_path, "extends Node2D\nvar log: Array[String] = []\n")
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_unsaved_add_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK\")"]}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])

	var live_base = target.get_script().get_base_script()
	assert_not_null(live_base)
	var previous_script = target.get_script()
	var edited_source := (
		"extends Node2D\nvar log: Array[String] = []\n"
		+ "func _ready() -> void:\n\tlog.append(\"USER\")\n"
	)
	live_base.set_source_code(edited_source)
	assert_eq(live_base.reload(true), OK, "Test setup: in-memory reload must succeed")
	assert_false(_read_text(user_path).contains("_ready"), "Test setup: file on disk must stay old")

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	assert_eq(target.get_script(), previous_script, "Apply must keep the generated script attached")
	assert_eq(str(target.get_script().resource_path), gen_path)
	assert_true(target.has_method("_ready"))
	assert_eq(
		str(live_base.get_source_code()),
		edited_source,
		"Unsaved in-memory base source must not be overwritten from disk"
	)
	assert_false(_read_text(user_path).contains("_ready"), "Runtime apply must not write base files")
	_run_ready(target)
	assert_eq(target.get("log"), ["USER", "BLOCK"])
	root.free()


func test_bug1_runtime_sync_keeps_memory_when_memory_and_disk_both_change() -> void:
	var user_path := TEST_ROOT + "b1_conflict_user.gd"
	_write_text(
		user_path,
		(
			"extends Node2D\nvar log: Array[String] = []\n"
			+ "func _ready() -> void:\n\tlog.append(\"USER_OLD\")\n"
		)
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_conflict_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK\")"]}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])

	var live_base = target.get_script().get_base_script()
	assert_not_null(live_base)
	var memory_source := (
		"extends Node2D\nvar log: Array[String] = []\n"
		+ "func _ready() -> void:\n\tlog.append(\"USER_MEM\")\n"
	)
	var disk_source := (
		"extends Node2D\nvar log: Array[String] = []\n"
		+ "func _ready() -> void:\n\tlog.append(\"USER_DISK\")\n"
	)
	live_base.set_source_code(memory_source)
	assert_eq(live_base.reload(true), OK, "Test setup: in-memory reload must succeed")
	_write_text(user_path, disk_source)

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	var warned_conflict := false
	for warning in apply_res.get("warnings", []):
		if str(warning).contains("changed both in memory and on disk"):
			warned_conflict = true
	assert_true(warned_conflict, str(apply_res.get("warnings", [])))
	assert_eq(str(live_base.get_source_code()), memory_source)
	assert_eq(_read_text(user_path), disk_source)
	_run_ready(target)
	assert_eq(target.get("log"), ["USER_MEM", "BLOCK"])
	root.free()


func test_bug1_runtime_sync_ignores_invalid_external_base_edit_and_warns() -> void:
	var user_path := TEST_ROOT + "b1_invalid_user.gd"
	_write_text(
		user_path,
		(
			"extends Node2D\nvar log: Array[String] = []\n"
			+ "func _ready() -> void:\n\tlog.append(\"USER\")\n"
		)
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_invalid_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK\")"]}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])

	var live_base = target.get_script().get_base_script()
	assert_not_null(live_base)
	var valid_source := str(live_base.get_source_code())
	_write_text(user_path, "extends Node2D\nfunc _ready(:\n")

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	assert_gt(apply_res.get("warnings", []).size(), 0, "Invalid external edit must warn")
	assert_eq(
		str(live_base.get_source_code()),
		valid_source,
		"Invalid external edit must not replace the live base source"
	)
	assert_true(live_base.can_instantiate(), "Restored base script must stay usable")
	_run_ready(target)
	assert_eq(target.get("log"), ["USER", "BLOCK"])

	# A later valid disk edit must still be picked up.
	_write_text(
		user_path,
		(
			"extends Node2D\nvar log: Array[String] = []\n"
			+ "func _ready() -> void:\n\tlog.append(\"USER_VALID\")\n"
		)
	)
	target.set("log", [] as Array[String])
	var apply_res2: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res2["ok"], str(apply_res2.get("errors", [])))
	_run_ready(target)
	assert_eq(target.get("log"), ["USER_VALID", "BLOCK"])
	root.free()


func test_bug1_raw_code_super_call_is_not_mistaken_for_generated_dispatch() -> void:
	var user_path := TEST_ROOT + "b1_rawsuper_user.gd"
	_write_text(
		user_path,
		(
			"extends Node2D\nvar log: Array[String] = []\n"
			+ "func _flowblocks_on_ready() -> void:\n\tpass\n"
		)
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_rawsuper_blocks.gd"
	var ast := _ast_with_entries([
		{
			"name": &"ready",
			"template": "func _ready():",
			"raw_code": "super._flowblocks_on_ready()  # keep-me\nlog.append(\"RAW\")",
			"stmts": ["log.append(\"BLOCK\")"],
		}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	var loaded_source := str(target.get_script().get_source_code())
	assert_true(
		loaded_source.contains("super._flowblocks_on_ready()  # keep-me"),
		"Developer-authored super call must stay unchanged: %s" % loaded_source
	)
	_run_ready(target)
	assert_eq(target.get("log"), ["RAW", "BLOCK"])
	root.free()


func test_bug1_raw_code_with_generated_marker_text_is_not_modified() -> void:
	var user_path := TEST_ROOT + "b1_rawmarker_user.gd"
	_write_text(
		user_path,
		(
			"extends Node2D\nvar log: Array[String] = []\n"
			+ "func _flowblocks_on_ready() -> void:\n\tpass\n"
		)
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_rawmarker_blocks.gd"
	var raw_super_line := (
		"super._flowblocks_on_ready()   %s" % Identity.GENERATED_SUPER_MARKER
	)
	var ast := _ast_with_entries([
		{
			"name": &"ready",
			"template": "func _ready():",
			"raw_code": raw_super_line + "\nlog.append(\"RAW\")",
			"stmts": ["log.append(\"BLOCK\")"],
		}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	var loaded_source := str(target.get_script().get_source_code())
	assert_true(
		loaded_source.contains(raw_super_line),
		"Raw code that looks like a generated marker must stay unchanged: %s" % loaded_source
	)
	_run_ready(target)
	assert_eq(target.get("log"), ["RAW", "BLOCK"])
	root.free()


func test_bug1_raw_code_with_exact_generated_dispatch_is_not_modified() -> void:
	var user_path := TEST_ROOT + "b1_exactmarker_user.gd"
	_write_text(
		user_path,
		(
			"extends Node2D\nvar log: Array[String] = []\n"
			+ "func _flowblocks_on_ready() -> void:\n\tlog.append(\"BASE_HOOK\")\n"
		)
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_exactmarker_blocks.gd"
	var exact_generated_call := Identity.generated_super_call("_flowblocks_on_ready", "")
	var ast := _ast_with_entries([
		{
			"name": &"ready",
			"template": "func _ready():",
			"raw_code": exact_generated_call + "\nlog.append(\"RAW\")",
			"stmts": ["log.append(\"BLOCK\")"],
		}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	var loaded_source := str(target.get_script().get_source_code())
	assert_true(
		loaded_source.contains(exact_generated_call),
		"Exact marker-like raw code must stay unchanged: %s" % loaded_source
	)
	assert_eq(
		loaded_source.count(exact_generated_call),
		1,
		"Raw occurrence must be preserved: %s" % loaded_source
	)
	_run_ready(target)
	assert_eq(target.get("log"), ["BASE_HOOK", "BASE_HOOK", "RAW", "BLOCK"])
	root.free()


func test_bug1_exact_generated_dispatch_collision_stays_stable_across_runtime_syncs() -> void:
	var user_path := TEST_ROOT + "b1_exactrepeat_user.gd"
	_write_text(
		user_path,
		(
			"extends Node2D\nvar log: Array[String] = []\n"
			+ "func _flowblocks_on_ready() -> void:\n\tlog.append(\"BASE_HOOK\")\n"
		)
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script := _block_script(1)
	var block_code := _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_exactrepeat_blocks.gd"
	var exact_generated_call := Identity.generated_super_call("_flowblocks_on_ready", "")
	var ast := _ast_with_entries([
		{
			"name": &"ready",
			"template": "func _ready():",
			"raw_code": exact_generated_call + "\nlog.append(\"RAW\")",
			"stmts": ["log.append(\"BLOCK\")"],
		}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])
	var committed_source := _read_text(gen_path)
	assert_eq(
		committed_source.count(exact_generated_call),
		1,
		"Test setup: raw occurrence exists: %s" % committed_source
	)

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	var first_source := str(target.get_script().get_source_code())
	assert_eq(
		first_source.count(exact_generated_call),
		1,
		"First sync must keep the raw occurrence: %s" % first_source
	)

	var apply_res2: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res2["ok"], str(apply_res2.get("errors", [])))
	var second_source := str(target.get_script().get_source_code())
	assert_eq(
		second_source.count(exact_generated_call),
		1,
		"Second sync must not duplicate the raw occurrence: %s" % second_source
	)
	target.set("log", [] as Array[String])
	_run_ready(target)
	assert_eq(target.get("log"), ["BASE_HOOK", "BASE_HOOK", "RAW", "BLOCK"])
	root.free()


func test_bug1_multiple_raw_sequences_same_method_keep_generated_dispatch() -> void:
	var user_path := TEST_ROOT + "b1_multirawwready_user.gd"
	_write_text(
		user_path,
		(
			"extends Node2D\nvar log: Array[String] = []\n"
			+ "func _flowblocks_on_ready() -> void:\n\tlog.append(\"BASE_HOOK\")\n"
		)
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script := _block_script(1)
	var block_code := _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_multirawready_blocks.gd"
	var ready_dispatch := Identity.generated_super_call("_flowblocks_on_ready", "")
	var spaced_dispatch := (
		"super._flowblocks_on_ready()   %s" % Identity.GENERATED_SUPER_MARKER
	)
	var ast := _ast_with_entries([
		{
			"name": &"ready",
			"template": "func _ready():",
			"raw_code": ready_dispatch + "\nlog.append(\"RAW_B\")",
			"stmts": ["log.append(\"BLOCK_B\")"],
		},
		{
			"name": &"ready",
			"template": "func _ready():",
			"raw_code": ready_dispatch + "\n" + spaced_dispatch + "\nlog.append(\"RAW_A\")",
			"stmts": ["log.append(\"BLOCK_A\")"],
		},
	])
	var commit_res := _commit(block_code, block_script, ast, gen_path)
	assert_true(commit_res["ok"], str(commit_res.get("errors", [])))
	var committed_source := _read_text(gen_path)
	assert_eq(
		committed_source.count(ready_dispatch),
		2,
		"Test setup: two raw occurrences must exist: %s" % committed_source
	)

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	var first_source := str(target.get_script().get_source_code())
	assert_eq(
		first_source.count(ready_dispatch),
		2,
		"Sync must keep the two raw occurrences: %s" % first_source
	)

	var apply_res2: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res2["ok"], str(apply_res2.get("errors", [])))
	var second_source := str(target.get_script().get_source_code())
	assert_eq(
		second_source.count(ready_dispatch),
		2,
		"Second sync must not duplicate the raw occurrences: %s" % second_source
	)
	target.set("log", [] as Array[String])
	_run_ready(target)
	assert_eq(
		target.get("log"),
		[
			"BASE_HOOK",
			"BASE_HOOK",
			"RAW_B",
			"BLOCK_B",
			"BASE_HOOK",
			"BASE_HOOK",
			"RAW_A",
			"BLOCK_A",
		]
	)
	root.free()


func test_bug1_raw_super_call_does_not_suppress_generated_dispatch() -> void:
	var user_path := TEST_ROOT + "b1_suppress_user.gd"
	_write_text(
		user_path,
		(
			"extends Node2D\nvar log: Array[String] = []\n"
			+ "func _ready() -> void:\n\tlog.append(\"BASE_READY\")\n"
			+ "func parent_helper() -> void:\n\tlog.append(\"PARENT_HELPER\")\n"
		)
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_suppress_blocks.gd"
	var ast := _ast_with_entries([
		{
			"name": &"ready",
			"template": "func _ready():",
			"raw_code": "super.parent_helper()  # keep-raw\nlog.append(\"RAW\")",
			"stmts": ["log.append(\"BLOCK\")"],
		}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])

	# Add the hook to the handwritten base later without re-saving blocks.
	_write_text(
		user_path,
		(
			"extends Node2D\nvar log: Array[String] = []\n"
			+ "func _ready() -> void:\n\tlog.append(\"BASE_READY\")\n"
			+ "func parent_helper() -> void:\n\tlog.append(\"PARENT_HELPER\")\n"
			+ "func _flowblocks_on_ready() -> void:\n\tlog.append(\"BASE_HOOK\")\n"
		)
	)

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	var loaded_source := str(target.get_script().get_source_code())
	assert_true(
		loaded_source.contains("super.parent_helper()  # keep-raw"),
		"Developer super call must remain unchanged: %s" % loaded_source
	)
	assert_true(
		loaded_source.contains("has_method(\"_flowblocks_on_ready\")")
		and loaded_source.contains("call(\"_flowblocks_on_ready\")"),
		"Generated hook dispatch must be present: %s" % loaded_source
	)
	_run_ready(target)
	assert_eq(
		target.get("log"),
		["BASE_READY", "BASE_HOOK", "PARENT_HELPER", "RAW", "BLOCK"]
	)
	root.free()


func test_bug1_generated_dispatch_updates_while_raw_super_call_stays() -> void:
	var user_path := TEST_ROOT + "b1_rawkeep_user.gd"
	_write_text(
		user_path,
		(
			"extends Node2D\nvar log: Array[String] = []\n"
			+ "func _flowblocks_on_ready() -> void:\n\tpass\n"
		)
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_rawkeep_blocks.gd"
	var ast := _ast_with_entries([
		{
			"name": &"ready",
			"template": "func _ready():",
			"raw_code": "super._flowblocks_on_ready()  # keep-me\nlog.append(\"RAW\")",
			"stmts": ["log.append(\"BLOCK\")"],
		},
		{"name": &"process", "template": "func _process(delta):", "stmts": ["log.append(\"BLOCK_PROC\")"]},
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])

	# Add _process() to the handwritten base later without re-saving blocks.
	_write_text(
		user_path,
		(
			"extends Node2D\nvar log: Array[String] = []\n"
			+ "func _flowblocks_on_ready() -> void:\n\tpass\n"
			+ "func _process(delta) -> void:\n\tlog.append(\"USER_PROC\")\n"
		)
	)

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	var loaded_source := str(target.get_script().get_source_code())
	assert_true(
		loaded_source.contains("func _process_blocks(delta)"),
		"Generated _process_blocks hook must be present: %s" % loaded_source
	)
	assert_false(
		loaded_source.contains("super._process("),
		"Generated v2 script must not wrap _process with a super call: %s" % loaded_source
	)
	assert_true(
		loaded_source.contains("super._flowblocks_on_ready()  # keep-me"),
		"Developer-authored super call must stay unchanged: %s" % loaded_source
	)
	_run_ready(target)
	_run_process(target, 0.016)
	assert_eq(target.get("log"), ["RAW", "BLOCK", "USER_PROC", "BLOCK_PROC"])
	root.free()


func test_bug1_older_unmarked_generated_file_with_manual_edit_warns_and_stays() -> void:
	var user_path := TEST_ROOT + "b1_oldmanual_user.gd"
	_write_text(
		user_path,
		(
			"extends Node2D\nvar log: Array[String] = []\n"
			+ "func _ready() -> void:\n\tlog.append(\"USER\")\n"
		)
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_oldmanual_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK\")"]}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])

	# Simulate an older version-1 generated file without super markers, then edit
	# its lifecycle code by hand (leaving the header hashes stale).
	var parsed := Identity.parse_header(_read_text(gen_path))
	var v1_body := (
		"extends \"%s\"\n\n" % user_path
		+ "func _ready() -> void:\n"
		+ "\tsuper._ready()\n"
		+ "\t_flowblocks_on_ready()\n\n"
		+ "func _flowblocks_on_ready() -> void:\n"
		+ "\tlog.append(\"BLOCK\")\n\n"
	)
	var older_source := Identity.make_source(v1_body, str(parsed["source_id"]), 1)
	assert_false(older_source.contains(Identity.GENERATED_SUPER_MARKER))
	assert_true(older_source.contains("super._ready()"))
	var edited_source := older_source.replace(
		"func _flowblocks_on_ready() -> void:\n",
		"func _flowblocks_on_ready() -> void:\n\tlog.append(\"HAND_EDIT\")\n"
	)
	assert_true(edited_source != older_source)
	_write_text(gen_path, edited_source)

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	assert_gt(apply_res.get("warnings", []).size(), 0, "Manual edit of an older generated file must warn")
	assert_eq(_read_text(gen_path), edited_source, "Runtime apply must not overwrite the edited file")
	root.free()


func test_bug1_stale_manually_edited_generated_file_warns_and_is_not_overwritten() -> void:
	var user_path := TEST_ROOT + "b1_manual_user.gd"
	_write_text(user_path, "extends Node2D\nvar log: Array[String] = []\n")
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b1_manual_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK\")"]}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])

	# Manually edit generated file (breaks hash -> user_modified)
	var original_gen := _read_text(gen_path)
	var manual_gen := original_gen + "# manual edit\n"
	_write_text(gen_path, manual_gen)

	# Edit user script to add _ready()
	_write_text(
		user_path,
		"extends Node2D\nvar log: Array[String] = []\nfunc _ready() -> void:\n\tlog.append(\"USER\")\n"
	)

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))
	assert_eq(_read_text(gen_path), manual_gen, "Manually edited generated file must NOT be overwritten")
	assert_gt(apply_res.get("warnings", []).size(), 0, "Must warn when generated file is manually edited and stale")
	root.free()


# =============================================================================
# BUG 2: removing FlowBlocks leaves the blocks running
# =============================================================================


class FakeEditorUndoRedo:
	extends RefCounted
	const _NO_ARG := &"__flowblocks_no_arg__"
	var _ur := UndoRedo.new()

	func create_action(name: String, merge_mode := UndoRedo.MERGE_DISABLE, _context: Object = null) -> void:
		_ur.create_action(name, merge_mode)

	func add_do_property(object: Object, property: StringName, value: Variant) -> void:
		_ur.add_do_property(object, property, value)

	func add_undo_property(object: Object, property: StringName, value: Variant) -> void:
		_ur.add_undo_property(object, property, value)

	func add_do_method(object: Object, method: StringName, arg0 = _NO_ARG, arg1 = _NO_ARG) -> void:
		if not (arg1 is StringName and arg1 == _NO_ARG):
			_ur.add_do_method(Callable(object, method).bind(arg0, arg1))
		elif not (arg0 is StringName and arg0 == _NO_ARG):
			_ur.add_do_method(Callable(object, method).bind(arg0))
		else:
			_ur.add_do_method(Callable(object, method))

	func add_undo_method(object: Object, method: StringName, arg0 = _NO_ARG, arg1 = _NO_ARG) -> void:
		if not (arg1 is StringName and arg1 == _NO_ARG):
			_ur.add_undo_method(Callable(object, method).bind(arg0, arg1))
		elif not (arg0 is StringName and arg0 == _NO_ARG):
			_ur.add_undo_method(Callable(object, method).bind(arg0))
		else:
			_ur.add_undo_method(Callable(object, method))

	func add_undo_reference(object: Object) -> void:
		_ur.add_undo_reference(object)

	func commit_action() -> void:
		_ur.commit_action()

	func undo() -> void:
		_ur.undo()

	func redo() -> void:
		_ur.redo()


func test_bug2_delete_restores_user_script_keeps_exports_and_undo_redo() -> void:
	var user_path := TEST_ROOT + "b2_user.gd"
	_write_text(
		user_path,
		"extends Node2D\n@export var hp: int = 10\nvar log: Array[String] = []\nfunc _ready() -> void:\n\tlog.append(\"USER:\" + str(hp))\n"
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)
	target.set("hp", 77)

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b2_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK\")"]}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])
	assert_eq(str(target.get_script().resource_path), gen_path)

	var undo_redo := FakeEditorUndoRedo.new()
	var panel = MainPanelScript.new()
	panel.call("_delete_block_code_with_undo", block_code, undo_redo)

	# After delete: original script restored, hp kept, only USER runs
	assert_not_null(target.get_script())
	assert_eq(str(target.get_script().resource_path), user_path)
	assert_eq(target.get("hp"), 77)
	assert_true(FileAccess.file_exists(gen_path), "Generated file must NOT be deleted")
	_run_ready(target)
	assert_eq(target.get("log"), ["USER:77"])

	# Undo: generated script restored, hp kept, USER then BLOCK runs
	undo_redo.undo()
	assert_eq(str(target.get_script().resource_path), gen_path)
	assert_eq(target.get("hp"), 77)
	target.set("log", [] as Array[String])
	_run_ready(target)
	assert_eq(target.get("log"), ["USER:77", "BLOCK"])

	# Redo: user script restored again, hp kept
	undo_redo.redo()
	assert_eq(str(target.get_script().resource_path), user_path)
	assert_eq(target.get("hp"), 77)

	root.free()
	panel.free()


func test_bug2_delete_direct_mode_detaches_script_and_undo_redo() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/b2_direct_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["set_meta(\"ran_block\", true)"]}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])
	assert_eq(str(target.get_script().resource_path), gen_path)

	var undo_redo := FakeEditorUndoRedo.new()
	var panel = MainPanelScript.new()
	panel.call("_delete_block_code_with_undo", block_code, undo_redo)

	assert_null(target.get_script(), "Direct mode should leave target with no script")
	assert_true(FileAccess.file_exists(gen_path), "Generated file must NOT be deleted")
	if target.has_method("_ready"):
		_run_ready(target)
	assert_false(target.has_meta("ran_block"))

	undo_redo.undo()
	assert_eq(str(target.get_script().resource_path), gen_path)
	_run_ready(target)
	assert_true(target.get_meta("ran_block", false))

	undo_redo.redo()
	assert_null(target.get_script())

	root.free()
	panel.free()


func test_bug2_user_extends_generated_keeps_script_and_warns_plainly() -> void:
	var gen_path := TEST_ROOT + "gen/b2_ueg_blocks.gd"
	var user_path := TEST_ROOT + "b2_ueg_user.gd"
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]

	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["set_meta(\"ran_block\", true)"]}
	])
	assert_true(_commit(block_code, block_script, ast, gen_path)["ok"])

	# Create a user script that extends the generated script and attach it.
	_write_text(
		user_path,
		"extends \"%s\"\nvar hp: int = 10\n" % gen_path
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_not_null(user_script)
	target.set_script(user_script)

	var panel = MainPanelScript.new()
	var dialog_text: String = panel.call("_build_delete_dialog_text", block_code)
	assert_string_contains(dialog_text.to_upper(), "KEEP RUNNING")

	var undo_redo := FakeEditorUndoRedo.new()
	panel.call("_delete_block_code_with_undo", block_code, undo_redo)

	assert_eq(str(target.get_script().resource_path), user_path, "Must NOT detach user script that extends generated")
	assert_true(FileAccess.file_exists(gen_path), "Must NOT delete generated file")

	root.free()
	panel.free()
