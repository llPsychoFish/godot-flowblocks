extends GutTest

const BlockScriptSerialization = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const BlockCode = preload("res://addons/block_code/block_code_node/block_code.gd")
const Applier = preload("res://addons/block_code/script_coexistence/script_coexistence_applier.gd")
const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlocksCatalog = preload("res://addons/block_code/code_generation/blocks_catalog.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const Types = preload("res://addons/block_code/types/types.gd")

const TEST_ROOT := "user://handwritten_to_blocks_tests/"
const SCENE_PATH := "res://tests/handwritten_to_blocks_scene.tscn"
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


func _stmt_node(code_template: String) -> BlockAST.ASTNode:
	var def := BlockDefinition.new()
	def.name = &"test_stmt"
	def.type = Types.BlockType.STATEMENT
	def.code_template = code_template
	var node := BlockAST.ASTNode.new()
	node.data = def
	return node


func _entry_ast(definition: BlockDefinition, statements: Array, arguments: Dictionary = {}) -> BlockAST:
	var ast := BlockAST.new()
	ast.root = BlockAST.ASTNode.new()
	ast.root.data = definition
	ast.root.arguments = arguments
	for code in statements:
		ast.root.children.append(_stmt_node(code))
	return ast


func _run_separate_process(scene_path: String, frames: int = 4, methods: String = "") -> Dictionary:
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
	if not methods.is_empty():
		args.append(methods)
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


func _make_fixture(user_source: String) -> Dictionary:
	var user_path := TEST_ROOT + "player.gd"
	_write_text(user_path, user_source)
	var user_script = _load_fresh(user_path)
	var root := Node.new()
	root.name = "Root"
	var target := Node2D.new()
	target.name = "Player"
	root.add_child(target)
	target.owner = root
	target.set_script(user_script)
	var block_code := BlockCode.new()
	block_code.name = "BlockCode"
	target.add_child(block_code)
	block_code.owner = root
	var block_script := BlockScriptSerialization.new("Node2D", [], [], "", 1)
	block_code.block_script = block_script
	block_script.initialize()
	var generated_path := TEST_ROOT + "generated/player_blocks.gd"
	block_script.generated_script_path = generated_path
	return {
		"root": root,
		"target": target,
		"block_code": block_code,
		"block_script": block_script,
		"user_path": user_path,
		"generated_path": generated_path,
	}


func test_picker_lists_user_script_signal_blocks() -> void:
	var fixture := _make_fixture(
		"extends Node2D\n"
		+ "signal jumped(height: int)\n"
		+ "signal landed\n"
		+ "var log: Array[String] = []\n"
	)
	var block_script: BlockScriptSerialization = fixture["block_script"]
	block_script.initialize()
	var signal_names: Array[String] = []
	for definition in block_script.get_available_blocks():
		if definition.type == Types.BlockType.ENTRY and not str(definition.signal_name).is_empty():
			signal_names.append(str(definition.signal_name))
	assert_has(signal_names, "jumped")
	assert_has(signal_names, "landed")
	var jumped = null
	for definition in block_script.get_available_blocks():
		if str(definition.signal_name) == "jumped":
			jumped = definition
			break
	assert_not_null(jumped)
	assert_string_contains(str(jumped.display_template), "jumped")
	var categories: Array = block_script.get_available_categories()
	var category_names: Array[String] = []
	for category in categories:
		category_names.append(str(category.name))
	assert_has(category_names, str(jumped.category))
	var in_category: Array = block_script.get_blocks_in_category(
		block_script._get_category_by_name(str(jumped.category))
	)
	assert_true(in_category.has(jumped))
	fixture["root"].free()


func test_user_signal_handler_and_block_method_run_in_fresh_process() -> void:
	var fixture := _make_fixture(
		"extends Node2D\n"
		+ "signal jumped(value: int)\n"
		+ "var log: Array[String] = []\n"
		+ "func _ready() -> void:\n"
		+ "\tlog.append(\"USER_READY\")\n"
		+ "\tif has_method(\"play_jump_sound\"):\n"
		+ "\t\tcall(\"play_jump_sound\")\n"
		+ "func jump() -> void:\n"
		+ "\tjumped.emit(7)\n"
	)
	var root: Node = fixture["root"]
	var block_code: BlockCode = fixture["block_code"]
	var block_script: BlockScriptSerialization = fixture["block_script"]
	var generated_path: String = fixture["generated_path"]
	var user_path: String = fixture["user_path"]
	var base_before := FileAccess.get_file_as_bytes(user_path)

	var jumped_def = null
	for definition in block_script.get_available_blocks():
		if str(definition.signal_name) == "jumped" and definition.type == Types.BlockType.ENTRY:
			jumped_def = definition
			break
	assert_not_null(jumped_def)
	var ast_list := ASTList.new()
	ast_list.append(
		_entry_ast(jumped_def, ["log.append(\"SIGNAL:\" + str(value))"]),
		Vector2.ZERO
	)
	var method_ast := _entry_ast(
		BlocksCatalog.get_block(&"define_method"),
		["log.append(\"BLOCK_METHOD\")"],
		{"method_name": "play_jump_sound"}
	)
	ast_list.append(method_ast, Vector2(0, 200))
	var ready_ast := _entry_ast(BlocksCatalog.get_block(&"ready"), ["log.append(\"BLOCK_READY\")"])
	ast_list.append(ready_ast, Vector2(0, 400))

	var commit: Dictionary = Applier.commit_editor(
		block_code, block_script, ast_list, SCENE_PATH, false, TEST_ROOT, generated_path
	)
	assert_true(commit.get("ok", false), str(commit.get("errors", [])))
	assert_eq(FileAccess.get_file_as_bytes(user_path), base_before, "User script bytes must stay unchanged.")

	var source := _read_text(generated_path)
	var parsed: Dictionary = Identity.parse_header(source)
	assert_true(parsed.get("valid", false), source)
	assert_eq(int(parsed.get("version", 0)), 2)
	assert_string_contains(source, "func _jumped_blocks(value: int) -> void:")
	assert_string_contains(source, "func play_jump_sound():")
	assert_string_contains(source, "func _flowblocks_connect_signals() -> void:")
	assert_string_contains(source, "connect(\"jumped\", _jumped_blocks)")

	var packed := PackedScene.new()
	assert_eq(packed.pack(root), OK)
	var scene_path := TEST_ROOT + "scene.tscn"
	assert_eq(ResourceSaver.save(packed, scene_path), OK)
	root.free()

	# The fresh process calls the user's jump() after the scene is ready.
	var run := _run_separate_process(scene_path, 4, "jump")
	assert_eq(run["exit_code"], 0, str(run["output"]))
	assert_eq(str(run["error"]), "", str(run["output"]))
	assert_false(str(run["output"]).contains("Parse Error"), str(run["output"]))
	var log_value = run["result"].get("log", [])
	assert_true(log_value is Array, str(run["output"]))
	assert_true(log_value.has("USER_READY"), str(log_value))
	assert_true(log_value.has("BLOCK_METHOD"), str(log_value))
	assert_true(log_value.has("SIGNAL:7"), str(log_value))
	assert_true(log_value.has("BLOCK_READY"), str(log_value))
	assert_lt(log_value.find("USER_READY"), log_value.find("BLOCK_METHOD"))
	assert_lt(log_value.find("BLOCK_READY"), log_value.find("SIGNAL:7"))
