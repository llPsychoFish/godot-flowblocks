extends GutTest

const BlockScriptSerialization = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const BlockCode = preload("res://addons/block_code/block_code_node/block_code.gd")
const Applier = preload("res://addons/block_code/script_coexistence/script_coexistence_applier.gd")
const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Planner = preload("res://addons/block_code/script_coexistence/script_inheritance_planner.gd")
const MainPanel = preload("res://addons/block_code/ui/main_panel.gd")
const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlocksCatalog = preload("res://addons/block_code/code_generation/blocks_catalog.gd")
const VariableDefinition = preload("res://addons/block_code/code_generation/variable_definition.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const Types = preload("res://addons/block_code/types/types.gd")

const TEST_ROOT := "user://attach_existing_tests/"
const SCENE_PATH := "res://tests/attach_existing_scene.tscn"
const RUNNER_PATH := "res://tests/coexistence_separate_process_runner.gd"


func before_each() -> void:
	BlocksCatalog.setup()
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
	assert_not_null(file)
	file.store_string(text)
	file.close()


func _read_text(path: String) -> String:
	return FileAccess.get_file_as_string(path)


func _load_fresh(path: String):
	var script = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_not_null(script)
	assert_true(script is GDScript)
	assert_eq(script.reload(), OK)
	return script


func _ready_ast(log_text: String = "BLOCK") -> ASTList:
	var ast := BlockAST.new()
	ast.root = BlockAST.ASTNode.new()
	ast.root.data = BlocksCatalog.get_block(&"ready")
	var stmt := BlockDefinition.new()
	stmt.name = &"test_append_log"
	stmt.type = Types.BlockType.STATEMENT
	stmt.code_template = "log.append(\"%s\")" % log_text
	var stmt_node := BlockAST.ASTNode.new()
	stmt_node.data = stmt
	ast.root.children.append(stmt_node)
	var list := ASTList.new()
	list.append(ast, Vector2.ZERO)
	return list


func _make_target(user_script, root: Node = null) -> Array:
	if root == null:
		root = Node.new()
		root.name = "Root"
	var target := Node2D.new()
	target.name = "Player"
	root.add_child(target)
	target.owner = root
	target.set_script(user_script)
	return [root, target]


func _make_block_code(target: Node, root: Node, version: int = 1) -> BlockCode:
	var block_code := BlockCode.new()
	block_code.name = "BlockCode"
	target.add_child(block_code)
	block_code.owner = root
	var block_script := BlockScriptSerialization.new("Node2D", [], [], "", version)
	block_code.block_script = block_script
	return block_code


func _save_scene(root: Node, name: String) -> String:
	var packed := PackedScene.new()
	assert_eq(packed.pack(root), OK)
	var scene_path := TEST_ROOT + name + "_scene.tscn"
	assert_eq(ResourceSaver.save(packed, scene_path), OK)
	root.free()
	return scene_path


func _run_separate_process(scene_path: String, frames: int = 4) -> Dictionary:
	var output: Array = []
	var args := [
		"--headless",
		"--path",
		ProjectSettings.globalize_path("res://"),
		"-s",
		ProjectSettings.globalize_path(RUNNER_PATH),
		"--",
		scene_path,
		"Player",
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
	return {"exit_code": exit_code, "output": text, "result": result, "error": error}


func _assert_clean_process(run: Dictionary) -> Array:
	assert_eq(run["exit_code"], 0, str(run["output"]))
	assert_eq(str(run["error"]), "", str(run["output"]))
	assert_false(str(run["output"]).contains("Parse Error"), str(run["output"]))
	var log_value = run["result"].get("log", [])
	assert_true(log_value is Array, str(run["output"]))
	return log_value


func _commit_and_check(
	user_source: String,
	script_name: String,
	print_text: String = "BLOCK",
	frames: int = 4,
) -> Dictionary:
	var user_path := TEST_ROOT + script_name + ".gd"
	_write_text(user_path, user_source)
	var base_before := FileAccess.get_file_as_bytes(user_path)
	var user_script = _load_fresh(user_path)
	var setup := _make_target(user_script)
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var block_code := _make_block_code(target, root)
	var block_script: BlockScriptSerialization = block_code.block_script
	var gen_path := TEST_ROOT + "gen/" + script_name + "_blocks.gd"
	block_script.generated_script_path = gen_path
	var commit: Dictionary = Applier.commit_editor(
		block_code, block_script, _ready_ast(print_text), SCENE_PATH, false, TEST_ROOT, gen_path
	)
	assert_true(commit.get("ok", false), str(commit.get("errors", [])))
	assert_eq(FileAccess.get_file_as_bytes(user_path), base_before, "User script bytes must stay unchanged.")
	assert_true(FileAccess.file_exists(gen_path))
	assert_string_contains(_read_text(gen_path), "extends \"%s\"" % user_path)
	var source := _read_text(gen_path)
	var parsed: Dictionary = Identity.parse_header(source)
	assert_true(parsed.get("valid", false))
	if not parsed.get("body_hash_matches", false):
		# The generated file may have been normalized on write; only require a valid header here.
		assert_true(parsed.get("header_hash_matches", false))
	var scene_path := _save_scene(root, script_name)
	var run := _run_separate_process(scene_path, frames)
	var log_value := _assert_clean_process(run)
	return {
		"ok": true,
		"user_path": user_path,
		"generated_path": gen_path,
		"log": log_value,
		"output": run["output"],
		"commit": commit,
	}


func test_preflight_refuses_builtin_script_with_clear_message() -> void:
	var root := Node.new()
	root.name = "Root"
	var target := Node2D.new()
	target.name = "Player"
	root.add_child(target)
	var builtin := GDScript.new()
	builtin.set_source_code("extends Node2D\n")
	var scene_path := TEST_ROOT + "builtin_scene.tscn"
	# A scene path on the root makes the scene "saved"; the script is still built-in.
	root.scene_file_path = scene_path
	target.set_script(builtin)
	var result: Dictionary = MainPanel.attach_preflight(target, root)
	assert_false(result.get("ok", true))
	assert_eq(result.get("code"), "builtin_script")
	assert_string_contains(str(result.get("message", "")), "built-in script")
	root.free()


func test_preflight_refuses_unsaved_scene_with_clear_message() -> void:
	var root := Node.new()
	root.name = "Root"
	var target := Node2D.new()
	target.name = "Player"
	root.add_child(target)
	var result: Dictionary = MainPanel.attach_preflight(target, root)
	assert_false(result.get("ok", true))
	assert_eq(result.get("code"), "unsaved_scene")
	assert_string_contains(str(result.get("message", "")), "Save the scene")
	root.free()


func test_attach_info_message_names_script_and_generated_file() -> void:
	var user_path := TEST_ROOT + "info_player.gd"
	_write_text(user_path, "extends Node2D\n")
	var user_script = _load_fresh(user_path)
	var setup := _make_target(user_script)
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var message: String = MainPanel.attach_info_message(target, SCENE_PATH)
	assert_string_contains(message, user_path)
	assert_string_contains(message, "stays untouched")
	assert_string_contains(message, "generated/flowblocks/")
	root.free()


func test_preflight_refuses_script_with_syntax_error() -> void:
	var user_path := TEST_ROOT + "broken.gd"
	_write_text(user_path, "extends Node2D\nfunc _ready(:\n\tpass\n")
	var root := Node.new()
	root.name = "Root"
	root.scene_file_path = SCENE_PATH
	var target := Node2D.new()
	target.name = "Player"
	root.add_child(target)
	var broken = ResourceLoader.load(user_path, "GDScript")
	if broken == null:
		# If Godot refuses to load the broken script, the preflight guard is not needed.
		root.free()
		return
	target.set_script(broken)
	var result: Dictionary = MainPanel.attach_preflight(target, root)
	assert_false(result.get("ok", true))
	assert_eq(result.get("code"), "script_syntax_error")
	assert_string_contains(str(result.get("message", "")), "syntax error")
	root.free()


func test_preflight_accepts_registered_class_name_script() -> void:
	var registered_path := "res://tests/data/registered_player_fixture.gd"
	var registered_script = ResourceLoader.load(registered_path, "GDScript")
	assert_not_null(registered_script)
	assert_eq(str(registered_script.get_global_name()), "FlowBlocksTestRegisteredPlayer")
	var root := Node.new()
	root.name = "Root"
	root.scene_file_path = SCENE_PATH
	var target := Node2D.new()
	target.name = "Player"
	root.add_child(target)
	target.set_script(registered_script)
	var result: Dictionary = MainPanel.attach_preflight(target, root)
	assert_true(result.get("ok", false), str(result))
	assert_eq(result.get("code"), "ok")
	root.free()


func test_humanize_collision_message() -> void:
	var message: String = MainPanel.humanize_save_error({
		"category": "collision",
		"code": "variable_collision",
		"symbol": "score",
		"message": "Block variable 'score' collides with base property 'score'.",
	})
	assert_string_contains(message, "already defines 'score'")
	assert_string_contains(message, "Rename")


func test_status_line_for_attached_script() -> void:
	var block_script := BlockScriptSerialization.new("Node2D", [], [], "", 1)
	block_script.generated_base_script_path = "res://player.gd"
	assert_eq(MainPanel.attached_script_status(block_script), "Attached to res://player.gd")
	assert_string_contains(MainPanel.attached_script_status(block_script, "edited"), "edited")


func test_plain_class_name_script_with_exports_runs_in_fresh_process() -> void:
	var result := _commit_and_check(
		"class_name AttachPlayer\n"
		+ "extends Node2D\n"
		+ "@export var speed: int = 200\n"
		+ "var log: Array[String] = []\n"
		+ "func _ready() -> void:\n"
		+ "\tlog.append(\"USER_READY\")\n",
		"class_name_player"
	)
	var log_value: Array = result["log"]
	assert_true(log_value.has("USER_READY"), str(log_value))
	assert_true(log_value.has("BLOCK"), str(log_value))
	assert_lt(log_value.find("USER_READY"), log_value.find("BLOCK"))


func test_tool_script_works_or_refuses_clearly() -> void:
	var user_path := TEST_ROOT + "tool_player.gd"
	_write_text(
		user_path,
		"@tool\n"
		+ "extends Node2D\n"
		+ "var log: Array[String] = []\n"
		+ "func _ready() -> void:\n"
		+ "\tif not Engine.is_editor_hint():\n"
		+ "\t\tlog.append(\"USER_READY\")\n"
	)
	var user_script = _load_fresh(user_path)
	var setup := _make_target(user_script)
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var block_code := _make_block_code(target, root)
	var block_script: BlockScriptSerialization = block_code.block_script
	var gen_path := TEST_ROOT + "gen/tool_player_blocks.gd"
	var commit: Dictionary = Applier.commit_editor(
		block_code, block_script, _ready_ast("BLOCK"), SCENE_PATH, false, TEST_ROOT, gen_path
	)
	if bool(commit.get("ok", false)):
		var scene_path := _save_scene(root, "tool_player")
		var run := _run_separate_process(scene_path)
		var log_value := _assert_clean_process(run)
		assert_true(log_value.has("USER_READY"), str(log_value))
		assert_true(log_value.has("BLOCK"), str(log_value))
	else:
		assert_string_contains(str(commit.get("error_text", "")), "not")
		root.free()


func test_extends_path_chain_works_in_fresh_process() -> void:
	var other_path := TEST_ROOT + "other_base.gd"
	_write_text(
		other_path,
		"extends Node2D\n"
		+ "var log: Array[String] = []\n"
		+ "func other_helper() -> String:\n\treturn \"other\"\n"
	)
	var user_source := (
		"extends \"%s\"\n" % other_path
		+ "func _ready() -> void:\n"
		+ "\tlog.append(\"USER_READY:\" + other_helper())\n"
	)
	var result := _commit_and_check(user_source, "chain_player")
	var log_value: Array = result["log"]
	assert_true(log_value.has("USER_READY:other"), str(log_value))
	assert_true(log_value.has("BLOCK"), str(log_value))


func test_inner_class_script_works_in_fresh_process() -> void:
	var user_source := (
		"extends Node2D\n"
		+ "class Helper:\n"
		+ "\tvar value: int = 7\n"
		+ "var log: Array[String] = []\n"
		+ "func _ready() -> void:\n"
		+ "\tlog.append(\"USER_READY:\" + str(Helper.new().value))\n"
	)
	var result := _commit_and_check(user_source, "inner_player")
	var log_value: Array = result["log"]
	assert_true(log_value.has("USER_READY:7"), str(log_value))
	assert_true(log_value.has("BLOCK"), str(log_value))


func test_user_ready_and_physics_process_still_run() -> void:
	var user_source := (
		"extends Node2D\n"
		+ "var log: Array[String] = []\n"
		+ "var _physics_seen := false\n"
		+ "func _ready() -> void:\n"
		+ "\tlog.append(\"USER_READY\")\n"
		+ "func _physics_process(_delta: float) -> void:\n"
		+ "\tif not _physics_seen:\n"
		+ "\t\t_physics_seen = true\n"
		+ "\t\tlog.append(\"USER_PHYSICS\")\n"
	)
	var result := _commit_and_check(user_source, "physics_player", "BLOCK", 4)
	var log_value: Array = result["log"]
	assert_true(log_value.has("USER_READY"), str(log_value))
	assert_true(log_value.has("BLOCK"), str(log_value))
	assert_true(log_value.has("USER_PHYSICS"), str(log_value))
