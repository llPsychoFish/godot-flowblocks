extends GutTest

const Applier = preload("res://addons/block_code/script_coexistence/script_coexistence_applier.gd")
const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const BlockScriptSerializationScript = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const Types = preload("res://addons/block_code/types/types.gd")

const TEST_ROOT := "user://coexistence_step2_tests/"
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


func _block_script() -> BlockScriptSerialization:
	return BlockScriptSerializationScript.new("Node2D", [], [], "", 1)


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


func _apply(block_code: BlockCode, block_script, ast_list: ASTList, generated_path: String) -> Dictionary:
	assert_true(_commit(block_code, block_script, ast_list, generated_path)["ok"])
	var res := Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_true(bool(res.get("ok", false)), str(res.get("errors", [])))
	return res


func _commit(block_code: BlockCode, block_script, ast_list: ASTList, generated_path: String) -> Dictionary:
	return Applier.commit_editor(
		block_code, block_script, ast_list, SCENE_PATH, false, TEST_ROOT, generated_path
	)


# ---------------------------------------------------------------------------
# Decision 1: processing flag is never overwritten by FlowBlocks.
# ---------------------------------------------------------------------------

func test_processing_flag_respected_by_user_ready() -> void:
	var user_path := TEST_ROOT + "proc_user.gd"
	_write_text(
		user_path,
		"extends Node2D\n"
		+ "var log: Array[String] = []\n"
		+ "func _ready() -> void:\n"
		+ "\tlog.append(\"READY\")\n"
		+ "\tset_process(false)\n"
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_not_null(user_script)

	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script()
	var block_code = _add_block_code(target, block_script)
	var ast := _ast_with_entries([
		{"name": &"process", "template": "func _process(delta):", "stmts": ["log.append(\"BLOCK_PROC\")"]}
	])
	_apply(block_code, block_script, ast, TEST_ROOT + "gen/proc_blocks.gd")

	block_code.call("_ready")
	assert_eq(target.get("log"), ["READY"])
	# FlowBlocks never forces the processing flag on, so a handwritten
	# set_process(false) in the user's _ready keeps blocks off.
	assert_false(target.is_processing())

	# The block hook is wired and runs when invoked directly.
	target.call("_process", 0.016)
	assert_eq(target.get("log"), ["READY", "BLOCK_PROC"])

	# Re-enabling processing resumes the blocks.
	target.set_process(true)
	assert_true(target.is_processing())
	root.free()


# ---------------------------------------------------------------------------
# Decision: inherited pause mode.
# ---------------------------------------------------------------------------

func test_pause_mode_mirrored_always() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_pause_mode(Node.PAUSE_MODE_ALWAYS)

	var block_script = _block_script()
	var block_code = _add_block_code(target, block_script)
	_apply(block_code, block_script, _ast_with_entries([]), TEST_ROOT + "gen/pause_always_blocks.gd")

	block_code.call("_ready")
	assert_eq(block_code.get_pause_mode(), Node.PAUSE_MODE_ALWAYS)
	assert_eq(block_code.get_pause_mode(), target.get_pause_mode())
	root.free()


func test_pause_mode_mirrored_when_paused() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_pause_mode(Node.PAUSE_MODE_WHEN_PAUSED)

	var block_script = _block_script()
	var block_code = _add_block_code(target, block_script)
	_apply(block_code, block_script, _ast_with_entries([]), TEST_ROOT + "gen/pause_when_paused_blocks.gd")

	block_code.call("_ready")
	assert_eq(block_code.get_pause_mode(), Node.PAUSE_MODE_WHEN_PAUSED)
	assert_eq(block_code.get_pause_mode(), target.get_pause_mode())
	root.free()


# ---------------------------------------------------------------------------
# Decision: mirrored priority.
# ---------------------------------------------------------------------------

func test_priority_mirrored() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_process_priority(7)

	var block_script = _block_script()
	var block_code = _add_block_code(target, block_script)
	_apply(block_code, block_script, _ast_with_entries([]), TEST_ROOT + "gen/priority_blocks.gd")

	block_code.call("_ready")
	assert_eq(block_code.get_process_priority(), 7)
	assert_eq(block_code.get_process_priority(), target.get_process_priority())
	root.free()


func test_priority_tie_with_sibling() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_process_priority(3)

	var sibling := Node2D.new()
	sibling.name = "Sibling"
	sibling.set_process_priority(3)
	target.add_child(sibling)
	sibling.owner = root

	var block_script = _block_script()
	var block_code = _add_block_code(target, block_script)
	_apply(block_code, block_script, _ast_with_entries([]), TEST_ROOT + "gen/priority_tie_blocks.gd")

	block_code.call("_ready")
	assert_eq(block_code.get_process_priority(), 3)
	assert_eq(block_code.get_process_priority(), target.get_process_priority())
	assert_eq(block_code.get_process_priority(), sibling.get_process_priority())
	root.free()


# ---------------------------------------------------------------------------
# Decision: ready hook timing (before vs after parent ready).
# ---------------------------------------------------------------------------

func test_block_code_ready_before_parent_ready() -> void:
	var user_path := TEST_ROOT + "timing_before_user.gd"
	_write_text(
		user_path,
		"extends Node2D\n"
		+ "var log: Array[String] = []\n"
		+ "func _ready() -> void:\n"
		+ "\tlog.append(\"USER_READY\")\n"
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_not_null(user_script)

	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script()
	var block_code = _add_block_code(target, block_script)
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK_READY\")"]}
	])
	_apply(block_code, block_script, ast, TEST_ROOT + "gen/timing_before_blocks.gd")

	# BlockCode is present before the target's _ready runs.
	target.call("_ready")
	assert_eq(target.get("log"), ["USER_READY", "BLOCK_READY"])
	root.free()


func test_block_code_ready_after_parent_ready() -> void:
	var user_path := TEST_ROOT + "timing_after_user.gd"
	_write_text(
		user_path,
		"extends Node2D\n"
		+ "var log: Array[String] = []\n"
		+ "func _ready() -> void:\n"
		+ "\tlog.append(\"USER_READY\")\n"
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_not_null(user_script)

	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	# Target becomes ready first; no BlockCode is present yet.
	target.call("_ready")
	assert_eq(target.get("log"), ["USER_READY"])

	# BlockCode is added late, after the parent is ready. Its ready hook still
	# runs (at end of frame / on demand) without disturbing the user's _ready.
	var block_script = _block_script()
	var block_code = _add_block_code(target, block_script)
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK_READY\")"]}
	])
	_apply(block_code, block_script, ast, TEST_ROOT + "gen/timing_after_blocks.gd")
	block_code.call("_ready")

	target.call("_flowblocks_on_ready")
	assert_eq(target.get("log"), ["USER_READY", "BLOCK_READY"])
	root.free()


# ---------------------------------------------------------------------------
# Decision: signal with arguments reaches both the user handler and the block.
# ---------------------------------------------------------------------------

func test_signal_with_arguments_reaches_user_and_block() -> void:
	var user_path := TEST_ROOT + "sig_user.gd"
	_write_text(
		user_path,
		"extends Node2D\n"
		+ "signal pinged(value: int)\n"
		+ "var log: Array[String] = []\n"
		+ "func _flowblocks_on_pinged(value: int) -> void:\n"
		+ "\tlog.append(\"USER:\" + str(value))\n"
	)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_not_null(user_script)

	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script()
	var block_code = _add_block_code(target, block_script)
	var ast := _ast_with_entries([
		{"name": &"ping_entry", "template": "func _on_ping(value):", "signal_name": "pinged", "stmts": ["log.append(\"BLOCK:\" + str(value))"]}
	])
	_apply(block_code, block_script, ast, TEST_ROOT + "gen/sig_blocks.gd")

	target.emit_signal("pinged", 7)
	assert_eq(target.get("log"), ["USER:7", "BLOCK:7"])
	root.free()
