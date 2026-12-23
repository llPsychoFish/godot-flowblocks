extends GutTest

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const CollisionChecker = preload("res://addons/block_code/script_coexistence/member_collision_checker.gd")
const ScriptGenerationContext = preload("res://addons/block_code/code_generation/script_generation_context.gd")
const ScriptGenerationResult = preload("res://addons/block_code/code_generation/script_generation_result.gd")
const ScriptGenerator = preload("res://addons/block_code/code_generation/script_generator.gd")
const Applier = preload("res://addons/block_code/script_coexistence/script_coexistence_applier.gd")
const Planner = preload("res://addons/block_code/script_coexistence/script_inheritance_planner.gd")
const BlockScriptSerializationScript = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const VariableDefinition = preload("res://addons/block_code/code_generation/variable_definition.gd")
const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const Types = preload("res://addons/block_code/types/types.gd")
const TEST_ROOT := "user://m3e_collision_tests/"

var _temp_root := TEST_ROOT


func before_each() -> void:
	_remove_tree(_temp_root)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_temp_root))


func after_each() -> void:
	_remove_tree(_temp_root)


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path)):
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
		var child := path + "/" + entry
		if dir.current_is_dir():
			_remove_tree(child)
		else:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(child))
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _write_text(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func _load_script(path: String):
	return ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)


func _base_script_with_members() -> String:
	var path := _temp_root + "base_members.gd"
	_write_text(
		path,
		(
			"extends Node2D\n"
			+ "signal ping(value: int)\n"
			+ "const LIMIT := 5\n"
			+ "@export var speed: int = 1\n"
			+ "func helper() -> void:\n"
			+ "\tpass\n"
		)
	)
	return path


func _context(base_path: String, base_methods: Array[String] = []) -> ScriptGenerationContext:
	return ScriptGenerationContext.new(
		base_path,
		true,
		base_methods,
		{},
		"res://tests/test_scene.tscn::Player"
	)


func _block_script(variable_names: Array = []) -> BlockScriptSerialization:
	var variables: Array[VariableDefinition] = []
	for variable_name in variable_names:
		variables.append(VariableDefinition.new(str(variable_name), TYPE_INT))
	return BlockScriptSerializationScript.new("Node2D", [], variables, "", 1)


func _entry_definition(name: StringName, code_template: String) -> BlockDefinition:
	var definition := BlockDefinition.new()
	definition.name = name
	definition.type = Types.BlockType.ENTRY
	definition.code_template = code_template
	return definition


func _statement_definition(code_template: String) -> BlockDefinition:
	var definition := BlockDefinition.new()
	definition.name = &"test_statement"
	definition.type = Types.BlockType.STATEMENT
	definition.code_template = code_template
	return definition


func _print_ast(entry: BlockDefinition, text: String) -> BlockAST:
	var ast := BlockAST.new()
	ast.root = BlockAST.ASTNode.new()
	ast.root.data = entry
	var child := BlockAST.ASTNode.new()
	child.data = _statement_definition("print({text})")
	child.arguments = {"text": text}
	ast.root.children.append(child)
	return ast


func _ast_list(asts: Array) -> ASTList:
	var list := ASTList.new()
	for ast in asts:
		list.append(ast, Vector2.ZERO)
	return list


func _define_method_ast(method_name: String, text: String) -> ASTList:
	var define_def := _entry_definition(&"define_method", "func {method_name}():")
	var ast := BlockAST.new()
	ast.root = BlockAST.ASTNode.new()
	ast.root.data = define_def
	ast.root.arguments = {"method_name": method_name}
	var child := BlockAST.ASTNode.new()
	child.data = _statement_definition("print({text})")
	child.arguments = {"text": text}
	ast.root.children.append(child)
	return _ast_list([ast])


func _codes_and_symbols(collisions: Array) -> Dictionary:
	var result := {}
	for error in collisions:
		result[str(error.get("code", ""))] = str(error.get("symbol", ""))
	return result


func _has_error(collisions: Array, code: String, symbol: String = "") -> bool:
	for error in collisions:
		if str(error.get("code", "")) != code:
			continue
		if symbol.is_empty() or str(error.get("symbol", "")) == symbol:
			return true
	return false


func test_collect_base_members_includes_script_and_native_members() -> void:
	var base_path := _base_script_with_members()
	var members: Dictionary = CollisionChecker.collect_base_members(_context(base_path))
	assert_true(members["methods"].has("helper"))
	assert_true(members["properties"].has("speed"))
	assert_true(members["signals"].has("ping"))
	assert_true(members["constants"].has("LIMIT"))
	assert_eq(str(members["properties"]["speed"]), base_path)
	assert_true(members["properties"].has("position"))
	assert_true(str(members["properties"]["position"]).contains("native class"))
	assert_true(members["methods"].has("queue_free"))
	assert_true(members["signals"].has("visibility_changed"))
	assert_gt(members["constants"].size(), 1)


func test_generated_members_collide_with_base_members() -> void:
	var base_path := _base_script_with_members()
	var context := _context(base_path)
	var symbols: Array[String] = ["speed", "helper", "ping", "LIMIT"]
	var block_script := _block_script(symbols)
	var result := ScriptGenerationResult.new()
	result.extends_target = base_path
	result.signal_hooks = {}
	result.declared_variables = symbols
	var variable_collisions: Array = CollisionChecker.find_collisions(
		context, block_script, result
	)
	assert_eq(variable_collisions.size(), 4, str(variable_collisions))
	for collision in variable_collisions:
		assert_eq(str(collision.get("category", "")), "collision")
		assert_eq(str(collision.get("code", "")), "variable_collision")
		assert_eq(str(collision.get("phase", "")), "collision")
		assert_true(str(collision.get("message", "")).contains(base_path))
	for symbol in symbols:
		assert_true(_has_error(variable_collisions, "variable_collision", symbol), symbol)

	result.declared_variables = []
	result.declared_methods = symbols
	var method_collisions: Array = CollisionChecker.find_collisions(
		context, _block_script(), result
	)
	assert_eq(method_collisions.size(), 4, str(method_collisions))
	for collision in method_collisions:
		assert_eq(str(collision.get("code", "")), "method_collision")
		assert_true(str(collision.get("message", "")).contains(base_path))
	for symbol in symbols:
		assert_true(_has_error(method_collisions, "method_collision", symbol), symbol)


func test_lifecycle_and_hook_overrides_are_allowed_with_super() -> void:
	var base_path := _temp_root + "override_base.gd"
	_write_text(
		base_path,
		(
			"extends Node2D\n"
			+ "func _ready() -> void:\n"
			+ "\tpass\n"
			+ "func _flowblocks_on_ready() -> void:\n"
			+ "\tpass\n"
		)
	)
	var context := _context(base_path, ["_ready", "_flowblocks_on_ready"])
	var ready_def := _entry_definition(&"ready", "func _ready():")
	var generated = ScriptGenerator.generate_coexistence_script(
		_ast_list([_print_ast(ready_def, "Allowed")]), _block_script(), context
	)
	assert_true(not generated.has_errors(), str(generated.errors))
	assert_false(generated.source.contains("super."))
	assert_false(generated.source.contains("func _ready("))
	assert_true(generated.source.contains("func _ready_blocks() -> void:"))
	assert_true(generated.source.contains("has_method(\"_flowblocks_on_ready\")"))
	var collisions: Array = CollisionChecker.find_collisions(
		context, _block_script(), generated
	)
	assert_true(collisions.is_empty(), str(collisions))


func test_reserved_namespace_and_helper_collisions_are_blocked() -> void:
	var base_path := _temp_root + "reserved_base.gd"
	_write_text(
		base_path,
		(
			"extends Node2D\n"
			+ "@export var _flowblocks_on_ready: int = 1\n"
			+ "func _flowblocks_connect_signals() -> void:\n"
			+ "\tpass\n"
			+ "func _flowblocks_on_ping(value: int) -> void:\n"
			+ "\tpass\n"
			+ "func _flowblocks_custom() -> void:\n"
			+ "\tpass\n"
		)
	)
	var context := _context(base_path)
	var block_script := _block_script(["_flowblocks_temp"])
	var result := ScriptGenerationResult.new()
	result.extends_target = base_path
	result.signal_hooks = {"ping": [{"name": "value", "type": "int"}]}
	result.declared_methods = [
		"_flowblocks_connect_signals",
		"_ready_blocks",
		"_ping_blocks",
		"_flowblocks_bad",
	]
	var collisions: Array = CollisionChecker.find_collisions(
		context, block_script, result
	)
	assert_true(_has_error(collisions, "reserved_generated_name", "_flowblocks_temp"), str(collisions))
	assert_true(_has_error(collisions, "helper_collision", "_flowblocks_connect_signals"), str(collisions))
	assert_true(_has_error(collisions, "reserved_namespace", "_flowblocks_on_ready"), str(collisions))
	assert_true(_has_error(collisions, "reserved_generated_name", "_flowblocks_bad"), str(collisions))
	assert_false(_has_error(collisions, "helper_collision", "_ping_blocks"), str(collisions))
	assert_false(_has_error(collisions, "hook_collision", "_ping_blocks"), str(collisions))
	assert_false(_has_error(collisions, "reserved_namespace", "_flowblocks_on_ping"), str(collisions))


func test_base_generated_v2_hook_name_collides() -> void:
	var base_path := _temp_root + "v2_hook_collision_base.gd"
	_write_text(
		base_path,
		(
			"extends Node2D\n"
			+ "func _ready_blocks() -> void:\n"
			+ "\tpass\n"
		)
	)
	var context := _context(base_path)
	var before := ScriptGenerator.generate_coexistence_script(
		_ast_list([]), _block_script(), context
	)
	assert_eq(before.format_version, 2)
	assert_eq(CollisionChecker.find_collisions(context, _block_script(), before).size(), 0)
	var ready_def := _entry_definition(&"ready", "func _ready():")
	var generated = ScriptGenerator.generate_coexistence_script(
		_ast_list([_print_ast(ready_def, "Block")]), _block_script(), context
	)
	assert_true(not generated.has_errors(), str(generated.errors))
	var collisions: Array = CollisionChecker.find_collisions(
		context, _block_script(), generated
	)
	assert_true(_has_error(collisions, "hook_collision", "_ready_blocks"), str(collisions))


func test_native_collision_blocks_editor_save_without_rename() -> void:
	var root := Node.new()
	root.name = "Root"
	var target := Node2D.new()
	target.name = "Player"
	root.add_child(target)
	target.owner = root
	var block_script := _block_script(["position"])
	var block_code = BlockCode.new()
	block_code.name = "BlockCode"
	block_code.block_script = block_script
	target.add_child(block_code)
	var generated_path := _temp_root + "generated/collision_blocks.gd"
	var undo_redo := UndoRedo.new()
	var result: Dictionary = Applier.commit_editor_with_undo(
		block_code,
		block_script,
		ASTList.new(),
		"res://tests/test_scene.tscn",
		undo_redo,
		false,
		_temp_root,
		generated_path
	)
	assert_true(not result["ok"])
	assert_eq(result["error_code"], "collision_failed")
	assert_false(undo_redo.has_undo())
	assert_false(FileAccess.file_exists(generated_path))
	assert_eq(target.get_script(), null)
	assert_true(_has_error(result["errors"], "variable_collision", "position"), str(result["errors"]))
	var collision: Dictionary = result["errors"][0]
	assert_true(str(collision.get("message", "")).contains("position"))
	assert_true(str(collision.get("message", "")).contains("native class"))
	assert_eq(block_script.variables[0].var_name, "position")
	assert_true(result["generation"].declared_variables.has("position"))
	undo_redo.free()
	root.free()


func test_user_extends_generated_derived_override_is_not_base_collision() -> void:
	var generated_path := _temp_root + "generated/derived_base_blocks.gd"
	var user_path := _temp_root + "derived_user.gd"
	var source_id := "res://tests/test_scene.tscn::Player"
	var initial_source := Identity.make_source(
		"extends Node2D\n\nfunc generated_value() -> int:\n\treturn 1\n",
		source_id
	)
	_write_text(generated_path, initial_source)
	_write_text(
		user_path,
		(
			"extends \"%s\"\n\n"
			+ "@export var health: int = 5\n\n"
			+ "func user_action():\n"
			+ "\tpass\n"
		) % generated_path
	)
	assert_not_null(_load_script(generated_path))
	var user_script = _load_script(user_path)
	assert_not_null(user_script)
	var root := Node.new()
	root.name = "Root"
	var target := Node2D.new()
	target.name = "Player"
	root.add_child(target)
	target.owner = root
	target.set_script(user_script)
	target.health = 42
	var block_script := BlockScriptSerializationScript.new("Node2D", [], [], "", 1)
	block_script.set_generated_metadata(
		generated_path, Identity.parse_header(initial_source)["body_hash"], ""
	)
	var block_code = BlockCode.new()
	block_code.name = "BlockCode"
	block_code.block_script = block_script
	target.add_child(block_code)
	var result: Dictionary = Applier.commit_editor(
		block_code,
		block_script,
		_define_method_ast("user_action", "GeneratedUser"),
		"res://tests/test_scene.tscn",
		false,
		_temp_root,
		generated_path
	)
	assert_true(result["ok"], str(result.get("errors", [])))
	assert_eq(int(result["plan"]["mode"]), Planner.Mode.USER_EXTENDS_GENERATED)
	assert_true(_read_text(generated_path).contains("func user_action():"))
	assert_eq(str(target.get_script().resource_path), user_path)
	assert_eq(target.health, 42)
	root.free()


func _read_text(path: String) -> String:
	return FileAccess.get_file_as_string(path)
