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

	target.call("_ready")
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

	target.call("_ready")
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
	target.call("_process", 0.016)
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
	target.call("_process", 0.016)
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
	target.call("_physics_process", 0.016)
	assert_eq(target.get("log"), ["USER_PHYS", "BLOCK_PHYS"])

	# Reverse: remove _physics_process again
	_write_text(user_path, "extends Node2D\nvar log: Array[String] = []\n")
	var apply_res2: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(apply_res2["ok"], str(apply_res2.get("errors", [])))
	target.set("log", [] as Array[String])
	target.call("_physics_process", 0.016)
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
	target.call("_ready")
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
	target.call("_ready")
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
	# Ensure _ready runs cleanly (and @onready resolves if in tree)
	if target.get("child_ref") == null:
		target.call("_ready")
	assert_eq(target.get("child_ref"), marker, "@onready variable must resolve after swap")
	assert_eq(target.get("log"), ["USER:42", "BLOCK:42"])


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
	target.call("_ready")
	assert_eq(target.get("log"), ["USER:77"])

	# Undo: generated script restored, hp kept, USER then BLOCK runs
	undo_redo.undo()
	assert_eq(str(target.get_script().resource_path), gen_path)
	assert_eq(target.get("hp"), 77)
	target.set("log", [] as Array[String])
	target.call("_ready")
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
		target.call("_ready")
	assert_false(target.has_meta("ran_block"))

	undo_redo.undo()
	assert_eq(str(target.get_script().resource_path), gen_path)
	target.call("_ready")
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
