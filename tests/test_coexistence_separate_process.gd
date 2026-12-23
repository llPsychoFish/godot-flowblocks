extends GutTest

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Applier = preload("res://addons/block_code/script_coexistence/script_coexistence_applier.gd")
const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const BlockScriptSerializationScript = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const Types = preload("res://addons/block_code/types/types.gd")

const TEST_ROOT := "user://coexistence_sep_tests/"
const SCENE_PATH := "res://tests/coexistence_bug_scene.tscn"
const RUNNER_PATH := "res://tests/coexistence_separate_process_runner.gd"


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


func _load_fresh(path: String):
	var script = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_not_null(script, "Could not load script from disk: %s" % path)
	assert_true(script is GDScript, "Expected GDScript at %s" % path)
	assert_eq(script.reload(), OK, "Freshly loaded script must reload cleanly: %s" % path)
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


func _make_target_and_block_code() -> Array:
	var root := Node.new()
	root.name = "Root"
	var target := Node2D.new()
	target.name = "Player"
	root.add_child(target)
	target.owner = root
	var block_code := BlockCode.new()
	block_code.name = "BlockCode"
	target.add_child(block_code)
	block_code.owner = root
	return [root, target, block_code]


func _save_scene(root: Node, name: String) -> String:
	var packed := PackedScene.new()
	assert_eq(packed.pack(root), OK, "Packing fixture scene must succeed")
	var scene_path := TEST_ROOT + name + "_scene.tscn"
	assert_eq(ResourceSaver.save(packed, scene_path), OK, "Saving fixture scene must succeed")
	root.free()
	return scene_path


func _run_separate_process(scene_path: String, node_path: String = "Player", frames: int = 3) -> Dictionary:
	var output: Array = []
	var project_dir := ProjectSettings.globalize_path("res://")
	var runner_abs := ProjectSettings.globalize_path(RUNNER_PATH)
	var args := [
		"--headless",
		"--path",
		project_dir,
		"-s",
		runner_abs,
		"--",
		scene_path,
		node_path,
		str(frames),
	]
	var exit_code := OS.execute(OS.get_executable_path(), args, output, true)
	var text := ""
	for chunk in output:
		text += str(chunk)
	var result := {}
	var error := ""
	for line in text.split("\n"):
		if line.begins_with("FLOWBLOCKS_SEP_RESULT:"):
			var parsed = JSON.parse_string(line.substr("FLOWBLOCKS_SEP_RESULT:".length()))
			if parsed is Dictionary:
				result = parsed
		elif line.begins_with("FLOWBLOCKS_SEP_ERROR:"):
			error = line
	return {
		"exit_code": exit_code,
		"output": text,
		"result": result,
		"error": error,
	}


func _assert_clean_result(run: Dictionary, expected_log: Array, expected_exit: int = 0) -> void:
	assert_eq(run["exit_code"], expected_exit, "Separate process failed:\n%s" % str(run["output"]))
	assert_eq(str(run["error"]), "", "Separate process reported an error:\n%s" % str(run["output"]))
	var result: Dictionary = run["result"]
	assert_true(result.has("log"), "Separate process produced no result:\n%s" % str(run["output"]))
	if result.has("log"):
		var log_value = result["log"]
		if log_value is Array:
			assert_eq(log_value, expected_log, "Separate process log mismatch:\n%s" % str(run["output"]))
		else:
			assert_eq(str(log_value), str(expected_log), "Separate process log mismatch:\n%s" % str(run["output"]))
	assert_false(str(run["output"]).contains("Cannot call the parent class"), str(run["output"]))
	assert_false(str(run["output"]).contains("Parse Error"), str(run["output"]))


func test_separate_process_base_method_added_later() -> void:
	var user_path := TEST_ROOT + "added_user.gd"
	_write_text(
		user_path,
		"extends Node2D\nvar log: Array[String] = []\n"
	)
	var user_script = _load_fresh(user_path)

	var setup := _make_target_and_block_code()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var block_code: BlockCode = setup[2]
	target.set_script(user_script)
	var block_script = _block_script()
	block_code.block_script = block_script
	var gen_path := TEST_ROOT + "gen/added_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK\")"]}
	])
	var commit_res: Dictionary = Applier.commit_editor(
		block_code, block_script, ast, SCENE_PATH, false, TEST_ROOT, gen_path
	)
	assert_true(commit_res["ok"], str(commit_res.get("errors", [])))
	var scene_path := _save_scene(root, "added")

	# The handwritten base gains _ready() after the generated script was saved.
	_write_text(
		user_path,
		(
			"extends Node2D\nvar log: Array[String] = []\n"
			+ "func _ready() -> void:\n\tlog.append(\"USER\")\n"
		)
	)

	var run := _run_separate_process(scene_path)
	_assert_clean_result(run, ["USER", "BLOCK"])


func test_separate_process_base_method_removed_later() -> void:
	var user_path := TEST_ROOT + "removed_user.gd"
	_write_text(
		user_path,
		(
			"extends Node2D\nvar log: Array[String] = []\n"
			+ "func _ready() -> void:\n\tlog.append(\"USER\")\n"
		)
	)
	var user_script = _load_fresh(user_path)

	var setup := _make_target_and_block_code()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var block_code: BlockCode = setup[2]
	target.set_script(user_script)
	var block_script = _block_script()
	block_code.block_script = block_script
	var gen_path := TEST_ROOT + "gen/removed_blocks.gd"
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK\")"]}
	])
	var commit_res: Dictionary = Applier.commit_editor(
		block_code, block_script, ast, SCENE_PATH, false, TEST_ROOT, gen_path
	)
	assert_true(commit_res["ok"], str(commit_res.get("errors", [])))
	var scene_path := _save_scene(root, "removed")

	# The handwritten base loses _ready() after the generated script was saved.
	_write_text(user_path, "extends Node2D\nvar log: Array[String] = []\n")

	var run := _run_separate_process(scene_path)
	_assert_clean_result(run, ["BLOCK"])


func test_separate_process_user_extends_generated() -> void:
	var base_path := TEST_ROOT + "ueg_base.gd"
	_write_text(
		base_path,
		(
			"extends Node2D\nvar log: Array[String] = []\n"
			+ "func base_helper() -> String:\n\treturn \"base\"\n"
		)
	)
	var source_id := SCENE_PATH + "::Player"
	var gen_path := TEST_ROOT + "gen/ueg_blocks.gd"
	var initial_generated := Identity.make_source(
		"extends \"%s\"\n\nfunc generated_value() -> int:\n\treturn 1\n" % base_path,
		source_id
	)
	_write_text(gen_path, initial_generated)
	var user_path := TEST_ROOT + "ueg_user.gd"
	_write_text(
		user_path,
		(
			"extends \"%s\"\n"
			+ "func _ready() -> void:\n\tlog.append(\"USER\")\n"
			+ "func user_action() -> String:\n\treturn \"user\"\n"
		) % gen_path
	)
	var user_script = _load_fresh(user_path)

	var setup := _make_target_and_block_code()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var block_code: BlockCode = setup[2]
	target.set_script(user_script)
	var block_script = _block_script()
	block_script.script_inherits = "Node2D"
	block_script.set_generated_metadata(
		gen_path, str(Identity.parse_header(initial_generated)["body_hash"]), base_path
	)
	block_code.block_script = block_script
	var ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK\")"]}
	])
	var commit_res: Dictionary = Applier.commit_editor(
		block_code, block_script, ast, SCENE_PATH, false, TEST_ROOT, gen_path
	)
	assert_true(commit_res["ok"], str(commit_res.get("errors", [])))
	var parsed_generated: Dictionary = Identity.parse_header(
		FileAccess.get_file_as_string(gen_path)
	)
	assert_eq(int(parsed_generated["version"]), 2)
	var scene_path := _save_scene(root, "ueg")

	var run := _run_separate_process(scene_path)
	_assert_clean_result(run, ["USER", "BLOCK"])
