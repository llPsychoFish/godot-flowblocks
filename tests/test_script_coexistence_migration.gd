extends GutTest

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Planner = preload("res://addons/block_code/script_coexistence/script_inheritance_planner.gd")
const Applier = preload("res://addons/block_code/script_coexistence/script_coexistence_applier.gd")
const Migration = preload("res://addons/block_code/script_coexistence/script_coexistence_migration.gd")
const Store = preload("res://addons/block_code/script_coexistence/generated_script_store.gd")
const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const BlockScriptSerializationScript = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const Types = preload("res://addons/block_code/types/types.gd")
const Constants = preload("res://addons/block_code/ui/constants.gd")
const TEST_ROOT := "user://m3f_migration_tests/"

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


func _read_text(path: String) -> String:
	return FileAccess.get_file_as_string(path)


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


func _ast_list_with_print(print_text: String = "Migrated") -> ASTList:
	var list := ASTList.new()
	var ready_def := _entry_definition(&"ready", "func _ready():")
	var ast := BlockAST.new()
	ast.root = BlockAST.ASTNode.new()
	ast.root.data = ready_def
	var print_node := BlockAST.ASTNode.new()
	print_node.data = _statement_definition("print({text})")
	print_node.arguments = {"text": print_text}
	ast.root.children.append(print_node)
	list.append(ast, Vector2.ZERO)
	return list


func _make_target(target_name: String = "Player") -> Array:
	var root := Node.new()
	root.name = "Root"
	var target := Node2D.new()
	target.name = target_name
	root.add_child(target)
	target.owner = root
	return [root, target]


func _add_block_code(target: Node, block_script) -> BlockCode:
	var block_code = BlockCode.new()
	block_code.name = "BlockCode"
	block_code.block_script = block_script
	target.add_child(block_code)
	return block_code


func test_legacy_load_does_not_write_file() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var legacy_script = BlockScriptSerializationScript.new(
		"Node2D", [], [], "extends Node2D\n", 0
	)
	var block_code = _add_block_code(target, legacy_script)
	var generated_path := _temp_root + "generated/should_not_exist.gd"
	# No save invoked; file should not exist.
	assert_true(not FileAccess.file_exists(generated_path))
	assert_true(Planner.is_legacy(legacy_script))
	assert_true(not legacy_script.has_external_generated_script())
	root.free()


func test_migration_writes_file_and_bumps_version() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var legacy_script = BlockScriptSerializationScript.new(
		"Node2D", [], [], "extends Node2D\n", 0
	)
	var block_code = _add_block_code(target, legacy_script)
	var generated_path := _temp_root + "generated/migrated_blocks.gd"
	var scene_path := "res://tests/test_scene.tscn"
	var result: Dictionary = Migration.migrate_on_save(
		block_code,
		legacy_script,
		_ast_list_with_print("Migrated"),
		scene_path,
		null,
		false,
		_temp_root,
		generated_path
	)
	# When undo_redo is null, commit_editor runs and writes file.
	assert_true(result["ok"], str(result.get("errors", [])))
	assert_true(FileAccess.file_exists(generated_path))
	assert_eq(legacy_script.version, 1)
	assert_eq(legacy_script.generated_script_path, generated_path)
	assert_true(legacy_script.has_external_generated_script())
	assert_false(Planner.is_legacy(legacy_script))
	root.free()


func test_migration_preserves_handwritten_script() -> void:
	var user_path := _temp_root + "legacy_user.gd"
	_write_text(user_path, "extends Node2D\n@export var health: int = 5\n")
	var user_script = load(user_path)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)
	target.health = 7
	var legacy_script = BlockScriptSerializationScript.new(
		"Node2D", [], [], "extends Node2D\n", 0
	)
	var block_code = _add_block_code(target, legacy_script)
	var generated_path := _temp_root + "generated/migrated_visual_blocks.gd"
	var scene_path := "res://tests/test_scene.tscn"
	var result: Dictionary = Migration.migrate_on_save(
		block_code,
		legacy_script,
		_ast_list_with_print("Visual"),
		scene_path,
		null,
		false,
		_temp_root,
		generated_path
	)
	assert_true(result["ok"], str(result.get("errors", [])))
	var plan: Dictionary = result["plan"]
	assert_eq(int(plan["mode"]), Planner.Mode.VISUAL_ON_TOP)
	assert_eq(str(target.get_script().resource_path), generated_path)
	assert_eq(str(target.get_script().get_base_script().resource_path), user_path)
	assert_eq(target.health, 7)
	root.free()


func test_migration_refuses_unsaved_scene() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var legacy_script = BlockScriptSerializationScript.new(
		"Node2D", [], [], "extends Node2D\n", 0
	)
	var block_code = _add_block_code(target, legacy_script)
	var unsafe := Migration.detect_unsafe_state(block_code, legacy_script, "")
	assert_false(bool(unsafe.get("ok", true)))
	var generated_path := _temp_root + "generated/unsafe_blocks.gd"
	var result: Dictionary = Migration.migrate_on_save(
		block_code,
		legacy_script,
		_ast_list_with_print("Unsafe"),
		"",
		null,
		false,
		_temp_root,
		generated_path
	)
	assert_false(result["ok"])
	assert_true(not FileAccess.file_exists(generated_path))
	assert_true(Planner.is_legacy(legacy_script))
	root.free()


func test_migration_refuses_generated_looking_parent_without_header() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var fake_path := _temp_root + "fake_generated.gd"
	_write_text(fake_path, "extends Node2D\nfunc _flowblocks_on_ready():\n\tpass\n")
	var fake_script = load(fake_path)
	target.set_script(fake_script)
	var legacy_script = BlockScriptSerializationScript.new(
		"Node2D", [], [], "extends Node2D\n", 0
	)
	var block_code = _add_block_code(target, legacy_script)
	var unsafe := Migration.detect_unsafe_state(
		block_code, legacy_script, "res://tests/test_scene.tscn"
	)
	assert_false(bool(unsafe.get("ok", true)))
	assert_true(bool(unsafe.get("ambiguous", false)))
	assert_true(unsafe.get("errors", []).size() > 0)
	root.free()


func test_migration_refuses_malformed_generated_marker() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var fake_path := _temp_root + "malformed_marker.gd"
	_write_text(fake_path, "# @flowblocks-generated v\nextends Node2D\nfunc _ready():\n\tpass\n")
	var fake_script = load(fake_path)
	target.set_script(fake_script)
	var legacy_script = BlockScriptSerializationScript.new(
		"Node2D", [], [], "extends Node2D\n", 0
	)
	var block_code = _add_block_code(target, legacy_script)
	var unsafe := Migration.detect_unsafe_state(
		block_code, legacy_script, "res://tests/test_scene.tscn"
	)
	assert_false(bool(unsafe.get("ok", true)))
	assert_true(bool(unsafe.get("ambiguous", false)))
	root.free()


func test_migration_refuses_unsupported_generated_marker() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var fake_path := _temp_root + "unsupported_marker.gd"
	_write_text(fake_path, "# @flowblocks-generated v2\nextends Node2D\nfunc _ready():\n\tpass\n")
	var fake_script = load(fake_path)
	target.set_script(fake_script)
	var legacy_script = BlockScriptSerializationScript.new(
		"Node2D", [], [], "extends Node2D\n", 0
	)
	var block_code = _add_block_code(target, legacy_script)
	var unsafe := Migration.detect_unsafe_state(
		block_code, legacy_script, "res://tests/test_scene.tscn"
	)
	assert_false(bool(unsafe.get("ok", true)))
	assert_true(bool(unsafe.get("ambiguous", false)))
	root.free()


func test_constants_version_is_one() -> void:
	assert_eq(Constants.CURRENT_DATA_VERSION, 1)