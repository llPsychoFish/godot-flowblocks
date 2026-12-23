extends GutTest

const Applier = preload("res://addons/block_code/script_coexistence/script_coexistence_applier.gd")
const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const BlockScriptSerializationScript = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const Types = preload("res://addons/block_code/types/types.gd")

const TEST_ROOT := "user://coexistence_step2_tests/"
const SCENE_PATH := "res://tests/coexistence_bug_scene.tscn"
const SOURCE_ID := "res://tests/coexistence_bug_scene.tscn::Player"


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


func _load_fresh(path: String):
	var script = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_not_null(script, "Could not load script from disk: %s" % path)
	assert_true(script is GDScript, "Expected a GDScript at %s" % path)
	assert_eq(script.reload(), OK, "Freshly loaded script must reload cleanly: %s" % path)
	return script


func _assert_disk_script_compiles(path: String) -> GDScript:
	assert_true(FileAccess.file_exists(path), "Generated script must exist on disk: %s" % path)
	var script := GDScript.new()
	script.set_source_code(_read_text(path))
	assert_eq(script.reload(), OK, "Fresh disk source must compile cleanly: %s" % path)
	return script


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


func _await_frames(count: int = 2) -> void:
	for _i in range(count):
		await get_tree().process_frame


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
	var user_script = _load_fresh(user_path)

	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script()
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/proc_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"process", "template": "func _process(delta):", "stmts": ["log.append(\"BLOCK_PROC\")"]}
	])
	_apply(block_code, block_script, ast, gen_path)
	_assert_disk_script_compiles(gen_path)

	add_child_autofree(root)
	await _await_frames(2)
	assert_eq(target.get("log"), ["READY"])
	# FlowBlocks never forces the processing flag on, so a handwritten
	# set_process(false) in the user's _ready keeps blocks off.
	assert_false(target.is_processing())

	# The block hook is wired but gated by the target's processing flag.
	target.call("_process_blocks", 0.016)
	assert_eq(target.get("log"), ["READY", "BLOCK_PROC"])
	target.set("log", [] as Array[String])
	await _await_frames(2)
	assert_eq(target.get("log"), [], "Blocks must not run while processing is disabled")

	# Re-enabling processing resumes the blocks.
	target.set_process(true)
	await _await_frames(2)
	assert_true(
		(target.get("log") as Array).has("BLOCK_PROC"),
		"Re-enabling processing must resume the blocks: %s" % str(target.get("log"))
	)


func test_v2_generated_source_has_no_super_or_lifecycle_overrides() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var block_script = _block_script()
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/v2_shape_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["print(\"ready\")"]},
		{"name": &"process", "template": "func _process(delta):", "stmts": ["print(\"proc\")"]},
		{"name": &"physics_process", "template": "func _physics_process(delta):", "stmts": ["print(\"phys\")"]},
	])
	_apply(block_code, block_script, ast, gen_path)
	var source := _read_text(gen_path)
	var parsed: Dictionary = Identity.parse_header(source)
	assert_eq(parsed["version"], 2)
	assert_false(source.contains("super."))
	assert_false(source.contains("func _ready("))
	assert_false(source.contains("func _process("))
	assert_false(source.contains("func _physics_process("))
	assert_true(source.contains("func _ready_blocks() -> void:"))
	assert_true(source.contains("func _process_blocks(delta) -> void:"))
	assert_true(source.contains("func _physics_process_blocks(delta) -> void:"))
	_assert_disk_script_compiles(gen_path)
	root.free()


# ---------------------------------------------------------------------------
# Decision: inherited pause mode.
# ---------------------------------------------------------------------------

func test_process_mode_mirrored_always() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.process_mode = Node.PROCESS_MODE_ALWAYS

	var block_script = _block_script()
	var block_code = _add_block_code(target, block_script)
	_apply(block_code, block_script, _ast_with_entries([]), TEST_ROOT + "gen/pause_always_blocks.gd")

	add_child_autofree(root)
	await _await_frames(1)
	assert_eq(block_code.process_mode, Node.PROCESS_MODE_ALWAYS)
	assert_eq(block_code.process_mode, target.process_mode)


func test_process_mode_mirrored_when_paused() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.process_mode = Node.PROCESS_MODE_WHEN_PAUSED

	var block_script = _block_script()
	var block_code = _add_block_code(target, block_script)
	_apply(block_code, block_script, _ast_with_entries([]), TEST_ROOT + "gen/pause_when_paused_blocks.gd")

	add_child_autofree(root)
	await _await_frames(1)
	assert_eq(block_code.process_mode, Node.PROCESS_MODE_WHEN_PAUSED)
	assert_eq(block_code.process_mode, target.process_mode)


# ---------------------------------------------------------------------------
# Decision: mirrored priority.
# ---------------------------------------------------------------------------

func test_priority_mirrored() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.process_priority = 7

	var block_script = _block_script()
	var block_code = _add_block_code(target, block_script)
	_apply(block_code, block_script, _ast_with_entries([]), TEST_ROOT + "gen/priority_blocks.gd")

	add_child_autofree(root)
	await _await_frames(1)
	assert_eq(block_code.process_priority, 7)
	assert_eq(block_code.process_priority, target.process_priority)


func test_priority_tie_with_sibling() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.process_priority = 3

	var sibling := Node2D.new()
	sibling.name = "Sibling"
	sibling.process_priority = 3
	target.add_child(sibling)
	sibling.owner = root

	var block_script = _block_script()
	var block_code = _add_block_code(target, block_script)
	_apply(block_code, block_script, _ast_with_entries([]), TEST_ROOT + "gen/priority_tie_blocks.gd")

	add_child_autofree(root)
	await _await_frames(1)
	assert_eq(block_code.process_priority, 3)
	assert_eq(block_code.process_priority, target.process_priority)
	assert_eq(block_code.process_priority, sibling.process_priority)


# ---------------------------------------------------------------------------
# Decision: ready hook timing (user ready first, deferred blocks ready after).
# ---------------------------------------------------------------------------

func test_block_code_ready_runs_user_ready_before_blocks_ready() -> void:
	var user_path := TEST_ROOT + "timing_before_user.gd"
	_write_text(
		user_path,
		"extends Node2D\n"
		+ "var log: Array[String] = []\n"
		+ "func _ready() -> void:\n"
		+ "\tlog.append(\"USER_READY\")\n"
	)
	var user_script = _load_fresh(user_path)

	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script()
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/timing_before_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK_READY\")"]}
	])
	_apply(block_code, block_script, ast, gen_path)
	_assert_disk_script_compiles(gen_path)

	add_child_autofree(root)
	await _await_frames(2)
	assert_eq(target.get("log"), ["USER_READY", "BLOCK_READY"])


func test_block_code_ready_added_after_parent_ready_still_runs_blocks() -> void:
	var user_path := TEST_ROOT + "timing_after_user.gd"
	_write_text(
		user_path,
		"extends Node2D\n"
		+ "var log: Array[String] = []\n"
		+ "func _ready() -> void:\n"
		+ "\tlog.append(\"USER_READY\")\n"
	)
	var user_script = _load_fresh(user_path)

	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script()
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/timing_after_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK_READY\")"]}
	])
	_apply(block_code, block_script, ast, gen_path)
	_assert_disk_script_compiles(gen_path)
	# Detach BlockCode before the parent becomes ready, then add it late.
	target.remove_child(block_code)

	add_child_autofree(root)
	await _await_frames(1)
	assert_eq(target.get("log"), ["USER_READY"])

	target.add_child(block_code)
	await _await_frames(2)
	assert_eq(target.get("log"), ["USER_READY", "BLOCK_READY"])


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
	var user_script = _load_fresh(user_path)

	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script()
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/sig_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"ping_entry", "template": "func _on_ping(value):", "signal_name": "pinged", "stmts": ["log.append(\"BLOCK:\" + str(value))"]}
	])
	_apply(block_code, block_script, ast, gen_path)
	_assert_disk_script_compiles(gen_path)

	add_child_autofree(root)
	await _await_frames(2)
	target.emit_signal("pinged", 7)
	assert_eq(target.get("log"), ["USER:7", "BLOCK:7"])


# ---------------------------------------------------------------------------
# Decision 12: v1 files still load and run exactly once; BlockCode driver inert.
# ---------------------------------------------------------------------------

func test_v1_generated_file_loads_and_runs_once() -> void:
	var user_path := TEST_ROOT + "v1_user.gd"
	_write_text(
		user_path,
		"extends Node2D\n"
		+ "var log: Array[String] = []\n"
		+ "func _ready() -> void:\n"
		+ "\tlog.append(\"USER\")\n"
	)
	var user_script = _load_fresh(user_path)

	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)

	var block_script = _block_script()
	var block_code = _add_block_code(target, block_script)
	var gen_path := TEST_ROOT + "gen/v1_blocks.gd"
	var v1_body := (
		"extends \"%s\"\n\n"
		+ "func _ready() -> void:\n"
		+ "\t%s\n"
		+ "\t_flowblocks_on_ready()\n\n"
		+ "func _flowblocks_on_ready() -> void:\n"
		+ "\tlog.append(\"BLOCK\")\n"
	) % [user_path, Identity.generated_super_call("_ready", "")]
	var v1_source := Identity.make_source(v1_body, SOURCE_ID, 1)
	_write_text(gen_path, v1_source)
	block_script.set_generated_metadata(
		gen_path, str(Identity.parse_header(v1_source)["body_hash"]), user_path
	)
	_assert_disk_script_compiles(gen_path)

	add_child_autofree(root)
	await _await_frames(2)
	var parsed: Dictionary = Identity.parse_header(str(target.get_script().get_source_code()))
	assert_eq(parsed["version"], 1)
	assert_true(block_code.call("_is_v2_generated_chain", target.get_script()) == false)
	assert_eq(target.get("log"), ["USER", "BLOCK"])
