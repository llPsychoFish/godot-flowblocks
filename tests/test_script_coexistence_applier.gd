extends GutTest

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Planner = preload("res://addons/block_code/script_coexistence/script_inheritance_planner.gd")
const Applier = preload("res://addons/block_code/script_coexistence/script_coexistence_applier.gd")
const Store = preload("res://addons/block_code/script_coexistence/generated_script_store.gd")
const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const BlockScriptSerializationScript = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const BlockSerialization = preload("res://addons/block_code/serialization/block_serialization.gd")
const BlockSerializationTree = preload("res://addons/block_code/serialization/block_serialization_tree.gd")
const PreservedCodeRegion = preload("res://addons/block_code/script_sync/preserved_code_region.gd")
const RawCode = preload("res://addons/block_code/script_sync/raw_code.gd")
const Types = preload("res://addons/block_code/types/types.gd")
const AdoptionProvenanceScript = preload("res://addons/block_code/script_adoption/adoption_provenance.gd")
const ManagedFunctionBaselineScript = preload("res://addons/block_code/script_coexistence/managed_function_baseline.gd")
const TEST_ROOT := "user://m3c_applier_tests/"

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


func _load_script(path: String):
	return ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)


func _entry_definition(name: StringName, code_template: String, signal_name: String = "") -> BlockDefinition:
	var definition := BlockDefinition.new()
	definition.name = name
	definition.type = Types.BlockType.ENTRY
	definition.code_template = code_template
	definition.signal_name = signal_name
	return definition


func _statement_definition(code_template: String) -> BlockDefinition:
	var definition := BlockDefinition.new()
	definition.name = &"test_statement"
	definition.type = Types.BlockType.STATEMENT
	definition.code_template = code_template
	return definition


func _ast_list_with_print(print_text: String = "Hello", include_ready: bool = true) -> ASTList:
	var list := ASTList.new()
	if include_ready:
		var ready_def := _entry_definition(&"ready", "func _ready():")
		var ast := BlockAST.new()
		ast.root = BlockAST.ASTNode.new()
		ast.root.data = ready_def
		var print_node := BlockAST.ASTNode.new()
		print_node.data = _statement_definition("print({text})")
		print_node.arguments = {"text": print_text}
		ast.root.children.append(print_node)
		list.append(ast, Vector2.ZERO)
	else:
		var ast := BlockAST.new()
		ast.root = BlockAST.ASTNode.new()
		ast.root.data = _entry_definition(&"ready", "func _ready():")
		var broken := BlockAST.ASTNode.new()
		broken.data = _statement_definition("no_such_method()")
		ast.root.children.append(broken)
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
	var block_code = BlockCode.new()
	block_code.name = "BlockCode"
	block_code.block_script = block_script
	target.add_child(block_code)
	return block_code


func test_serialization_snapshot_restores_baselines_and_provenance() -> void:
	var block_script = _block_script(1)
	var baseline = ManagedFunctionBaselineScript.new(
		"_flowblocks_on_ready",
		"hook:_flowblocks_on_ready",
		"func _flowblocks_on_ready() -> void:\n\tpass\n",
		"baseline_hash",
		0
	)
	block_script.managed_function_baselines.append(baseline)
	var provenance = AdoptionProvenanceScript.new()
	provenance.state = AdoptionProvenanceScript.STATE_OWNERSHIP_READY
	provenance.original_script_path = "res://example/player.gd"
	provenance.adopted_base_path = "res://generated/flowblocks/example/player/Player_hash_adopted_base.gd"
	block_script.adoption_provenance = provenance
	var snapshot: Dictionary = Applier._snapshot_serialization(block_script)
	block_script.managed_function_baselines.clear()
	block_script.adoption_provenance = null
	Applier._restore_serialization(block_script, snapshot)
	assert_eq(block_script.managed_function_baselines.size(), 1)
	assert_eq(
		str(block_script.managed_function_baselines[0].function_name),
		"_flowblocks_on_ready"
	)
	assert_not_null(block_script.adoption_provenance)
	assert_eq(
		block_script.adoption_provenance.state,
		AdoptionProvenanceScript.STATE_OWNERSHIP_READY
	)
	assert_eq(
		block_script.adoption_provenance.original_script_path,
		"res://example/player.gd"
	)
	assert_ne(block_script.adoption_provenance, provenance)
	assert_true(block_script.has_adoption_provenance())


func test_commit_editor_direct_writes_valid_file_and_applies() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var generated_path := _temp_root + "generated/player_blocks.gd"
	var scene_path := "res://tests/test_scene.tscn"
	var result: Dictionary = Applier.commit_editor(
		block_code,
		block_script,
		_ast_list_with_print("Hello"),
		scene_path,
		false,
		_temp_root,
		generated_path
	)
	assert_true(result["ok"], str(result.get("errors", [])))
	assert_true(FileAccess.file_exists(generated_path))
	var parsed: Dictionary = Identity.parse_header(_read_text(generated_path))
	assert_true(parsed["valid"])
	assert_eq(parsed["source_id"], "res://tests/test_scene.tscn::Player")
	assert_not_null(target.get_script())
	assert_eq(str(target.get_script().resource_path), generated_path)
	assert_true(target.has_method("_ready_blocks"))
	assert_false(target.has_method("_flowblocks_on_ready"))
	assert_eq(block_script.generated_script, result["source"])
	assert_eq(block_script.generated_script_path, generated_path)
	assert_eq(block_script.generated_script_body_hash, parsed["body_hash"])
	assert_eq(block_script.generated_base_script_path, "")
	root.free()


func test_commit_editor_preserves_handwritten_script_and_properties() -> void:
	var user_path := _temp_root + "user_player.gd"
	_write_text(
		user_path,
		(
			"extends Node2D\n"
			+ "@export var health: int = 5\n"
			+ "var log: Array[String] = []\n"
			+ "func _ready() -> void:\n"
			+ "\tlog.append(\"user_ready\")\n"
			+ "func user_action() -> String:\n"
			+ "\treturn \"user_action\"\n"
		)
	)
	var user_script = _load_script(user_path)
	assert_not_null(user_script)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)
	target.health = 42
	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var generated_path := _temp_root + "generated/visual_player_blocks.gd"
	var result: Dictionary = Applier.commit_editor(
		block_code,
		block_script,
		_ast_list_with_print("Visual"),
		"res://tests/test_scene.tscn",
		false,
		_temp_root,
		generated_path
	)
	assert_true(result["ok"], str(result.get("errors", [])))
	var plan: Dictionary = result["plan"]
	assert_eq(plan["mode"], Planner.Mode.VISUAL_ON_TOP)
	assert_eq(plan["extends_target"], user_path)
	var source := _read_text(generated_path)
	assert_true(source.contains("extends \"%s\"" % user_path))
	assert_false(source.contains("super."))
	assert_true(source.contains("func _ready_blocks() -> void:"))
	assert_eq(str(target.get_script().resource_path), generated_path)
	assert_eq(target.health, 42)
	assert_eq(block_script.generated_base_script_path, user_path)
	assert_true(target.has_method("user_action"))
	target.call("_ready")
	assert_has(target.get("log"), "user_ready")
	root.free()


func test_commit_editor_validation_failure_preserves_previous_script_and_file() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var generated_path := _temp_root + "generated/transaction_blocks.gd"
	var first: Dictionary = Applier.commit_editor(
		block_code,
		block_script,
		_ast_list_with_print("Good"),
		"res://tests/test_scene.tscn",
		false,
		_temp_root,
		generated_path
	)
	assert_true(first["ok"], str(first.get("errors", [])))
	var previous_source := _read_text(generated_path)
	var previous_script = target.get_script()
	var previous_metadata_path: String = block_script.generated_script_path
	var previous_inline: String = block_script.generated_script

	var invalid: Dictionary = Applier.commit_editor(
		block_code,
		block_script,
		_ast_list_with_print("Ignored", false),
		"res://tests/test_scene.tscn",
		false,
		_temp_root,
		generated_path
	)
	assert_true(not invalid["ok"])
	assert_eq(invalid["error_code"], "validation_failed")
	var has_parse_error := false
	for error in invalid["errors"]:
		if str(error.get("category", "")) == "parse":
			has_parse_error = true
	assert_true(has_parse_error, str(invalid["errors"]))
	assert_eq(_read_text(generated_path), previous_source)
	assert_eq(target.get_script(), previous_script)
	assert_eq(block_script.generated_script_path, previous_metadata_path)
	assert_eq(block_script.generated_script, previous_inline)
	root.free()


func test_commit_editor_with_undo_validation_failure_leaves_no_undo_action() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var generated_path := _temp_root + "generated/validation_undo_blocks.gd"
	var undo_redo := UndoRedo.new()
	var failed: Dictionary = Applier.commit_editor_with_undo(
		block_code,
		block_script,
		_ast_list_with_print("Ignored", false),
		"res://tests/test_scene.tscn",
		undo_redo,
		false,
		_temp_root,
		generated_path
	)
	assert_true(not failed["ok"])
	assert_eq(failed["error_code"], "validation_failed")
	assert_false(undo_redo.has_undo())
	assert_false(undo_redo.undo())
	assert_false(FileAccess.file_exists(generated_path))
	assert_eq(target.get_script(), null)
	assert_eq(block_script.generated_script, "")
	assert_eq(block_script.generated_script_path, "")
	assert_eq(block_script.generated_script_body_hash, "")
	assert_eq(block_script.generated_base_script_path, "")
	undo_redo.free()
	root.free()


func test_commit_editor_requires_confirmation_for_edited_generated_file() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var generated_path := _temp_root + "generated/edited_blocks.gd"
	var first: Dictionary = Applier.commit_editor(
		block_code,
		block_script,
		_ast_list_with_print("Original"),
		"res://tests/test_scene.tscn",
		false,
		_temp_root,
		generated_path
	)
	assert_true(first["ok"], str(first.get("errors", [])))
	var edited := _read_text(generated_path).replace("print('Original')", "print('Manual edit')")
	_write_text(generated_path, edited)

	var blocked: Dictionary = Applier.commit_editor(
		block_code,
		block_script,
		_ast_list_with_print("Replacement"),
		"res://tests/test_scene.tscn",
		false,
		_temp_root,
		generated_path
	)
	assert_true(not blocked["ok"])
	assert_true(blocked["needs_confirmation"])
	assert_eq(_read_text(generated_path), edited)

	var confirmed: Dictionary = Applier.commit_editor(
		block_code,
		block_script,
		_ast_list_with_print("Replacement"),
		"res://tests/test_scene.tscn",
		true,
		_temp_root,
		generated_path
	)
	assert_true(confirmed["ok"], str(confirmed.get("errors", [])))
	var backup_path := str(confirmed["write_result"].get("backup_path", ""))
	assert_true(not backup_path.is_empty())
	assert_true(FileAccess.file_exists(backup_path))
	assert_eq(_read_text(backup_path), edited)
	assert_true(_read_text(generated_path).contains("print('Replacement')"))
	root.free()


func _force_apply_failure(_target, _plan, _path, _source) -> Dictionary:
	return {"ok": false, "error": "forced apply failure"}


func test_commit_editor_rolls_back_file_when_apply_fails() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var generated_path := _temp_root + "generated/rollback_blocks.gd"
	var first: Dictionary = Applier.commit_editor(
		block_code,
		block_script,
		_ast_list_with_print("Old"),
		"res://tests/test_scene.tscn",
		false,
		_temp_root,
		generated_path
	)
	assert_true(first["ok"], str(first.get("errors", [])))
	var old_source := _read_text(generated_path)
	var old_script = target.get_script()
	var old_inline: String = block_script.generated_script

	var failed: Dictionary = Applier.commit_editor(
		block_code,
		block_script,
		_ast_list_with_print("New"),
		"res://tests/test_scene.tscn",
		false,
		_temp_root,
		generated_path,
		Callable(self, "_force_apply_failure")
	)
	assert_true(not failed["ok"])
	assert_eq(failed["error_code"], "apply_failed")
	assert_eq(failed.get("rollback_error", ERR_UNCONFIGURED), OK)
	assert_eq(_read_text(generated_path), old_source)
	assert_eq(target.get_script(), old_script)
	assert_eq(block_script.generated_script, old_inline)
	root.free()


func test_apply_generation_refuses_legacy_without_writing() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var legacy_script = BlockScriptSerializationScript.new(
		"Node2D", [], [], "extends Node2D\n", 0
	)
	var block_code = _add_block_code(target, legacy_script)
	var generated_path := _temp_root + "generated/legacy_blocks.gd"
	var result: Dictionary = Applier.generate_for_block_code(
		block_code,
		legacy_script,
		_ast_list_with_print("Legacy"),
		"res://tests/test_scene.tscn",
		_temp_root,
		generated_path
	)
	assert_true(not result["ok"])
	assert_eq(result["error_code"], "legacy_not_migrated")
	assert_true(not FileAccess.file_exists(generated_path))
	root.free()


func test_runtime_apply_skips_replacement_when_attachment_correct() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var generated_path := _temp_root + "generated/runtime_skip_blocks.gd"
	var committed: Dictionary = Applier.commit_editor(
		block_code,
		block_script,
		_ast_list_with_print("Runtime"),
		"res://tests/test_scene.tscn",
		false,
		_temp_root,
		generated_path
	)
	assert_true(committed["ok"], str(committed.get("errors", [])))
	var script_before = target.get_script()
	var result: Dictionary = Applier.apply_runtime(
		block_code, "res://tests/test_scene.tscn", _temp_root
	)
	assert_true(result["ok"], str(result.get("errors", [])))
	assert_true(result["skipped"])
	assert_false(result["applied"])
	assert_eq(target.get_script(), script_before)
	root.free()


func test_runtime_apply_attaches_generated_and_preserves_properties() -> void:
	var user_path := _temp_root + "runtime_user.gd"
	_write_text(
		user_path,
		(
			"extends Node2D\n"
			+ "@export var health: int = 5\n"
			+ "func user_action() -> String:\n"
			+ "\treturn \"user_action\"\n"
		)
	)
	var user_script = _load_script(user_path)
	assert_not_null(user_script)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)
	target.health = 42
	var block_script = _block_script(1)
	var generated_path := _temp_root + "generated/runtime_apply_blocks.gd"
	var source_id := "res://tests/test_scene.tscn::Player"
	var body := (
		"extends \"%s\"\n\n"
		+ "func generated_marker() -> String:\n"
		+ "\treturn \"generated\"\n"
	) % user_path
	var source := Identity.make_source(body, source_id)
	_write_text(generated_path, source)
	block_script.set_generated_metadata(
		generated_path, Identity.parse_header(source)["body_hash"], user_path
	)
	var block_code = _add_block_code(target, block_script)
	var result: Dictionary = Applier.apply_runtime(
		block_code, "res://tests/test_scene.tscn", _temp_root
	)
	assert_true(result["ok"], str(result.get("errors", [])))
	assert_true(result["applied"])
	assert_false(result["skipped"])
	assert_eq(str(target.get_script().resource_path), generated_path)
	assert_eq(target.health, 42)
	assert_true(target.has_method("user_action"))
	assert_true(target.has_method("generated_marker"))
	root.free()


func test_runtime_apply_uses_valid_inline_snapshot_when_file_missing() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var block_script = _block_script(1)
	var missing_path := _temp_root + "generated/missing_runtime_blocks.gd"
	var source_id := "res://tests/test_scene.tscn::Player"
	var source := Identity.make_source(
		"extends Node2D\n\nfunc snapshot_marker() -> String:\n\treturn \"snapshot\"\n",
		source_id
	)
	block_script.set_generated_metadata(
		missing_path, Identity.parse_header(source)["body_hash"], ""
	)
	block_script.generated_script = source
	var block_code = _add_block_code(target, block_script)
	var result: Dictionary = Applier.apply_runtime(
		block_code, "res://tests/test_scene.tscn", _temp_root
	)
	assert_true(result["ok"], str(result.get("errors", [])))
	assert_true(result["applied"])
	assert_true(target.has_method("snapshot_marker"))
	assert_eq(target.call("snapshot_marker"), "snapshot")
	root.free()


func test_load_script_for_apply_accepts_valid_file_script() -> void:
	var path := _temp_root + "loader_file_blocks.gd"
	var source := (
		"extends Node2D\n\n"
		+ "func loaded_marker() -> String:\n"
		+ "\treturn \"file\"\n"
	)
	_write_text(path, source)
	var loaded = Applier._load_script_for_apply(path, source)
	assert_not_null(loaded)
	assert_true(loaded is GDScript)
	assert_eq(loaded.reload(), OK)
	assert_eq(loaded.get_source_code(), source)


func test_load_script_for_apply_accepts_valid_dynamic_script() -> void:
	var path := _temp_root + "missing_generated/loader_dynamic_blocks.gd"
	var source := (
		"extends Node2D\n\n"
		+ "func loaded_marker() -> String:\n"
		+ "\treturn \"dynamic\"\n"
	)
	assert_false(FileAccess.file_exists(path))
	var loaded = Applier._load_script_for_apply(path, source)
	assert_not_null(loaded)
	assert_true(loaded is GDScript)
	assert_eq(loaded.reload(), OK)
	assert_eq(loaded.get_source_code(), source)


func _setup_user_extends_generated() -> Dictionary:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var scene_path := "res://tests/test_scene.tscn"
	var source_id := "res://tests/test_scene.tscn::Player"
	var generated_path := _temp_root + "generated/user_base_blocks.gd"
	var user_path := _temp_root + "user_extends_player.gd"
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
			+ "func user_action() -> String:\n"
			+ "\treturn \"user\"\n"
		) % generated_path
	)
	var generated_script = _load_script(generated_path)
	assert_not_null(generated_script)
	var user_script = _load_script(user_path)
	assert_not_null(user_script)
	assert_not_null(Identity.top_generated_script(user_script))
	target.set_script(user_script)
	target.health = 42
	var block_script = _block_script(1)
	block_script.set_generated_metadata(
		generated_path, Identity.parse_header(initial_source)["body_hash"], ""
	)
	var block_code = _add_block_code(target, block_script)
	return {
		"root": root,
		"target": target,
		"block_script": block_script,
		"block_code": block_code,
		"scene_path": scene_path,
		"source_id": source_id,
		"generated_path": generated_path,
		"user_path": user_path,
		"initial_source": initial_source,
	}


func test_commit_editor_user_extends_refreshes_generated_base() -> void:
	var setup := _setup_user_extends_generated()
	var root: Node = setup["root"]
	var target: Node2D = setup["target"]
	var block_script = setup["block_script"]
	var block_code = setup["block_code"]
	var generated_path: String = setup["generated_path"]
	var user_path: String = setup["user_path"]
	var result: Dictionary = Applier.commit_editor(
		block_code,
		block_script,
		_ast_list_with_print("NewUserBase"),
		setup["scene_path"],
		false,
		_temp_root,
		generated_path
	)
	assert_true(result["ok"], str(result.get("errors", [])))
	assert_eq(int(result["plan"]["mode"]), Planner.Mode.USER_EXTENDS_GENERATED)
	assert_true(_read_text(generated_path).contains("print('NewUserBase')"))
	var top_script = target.get_script()
	assert_not_null(top_script)
	assert_false(Identity.is_generated_script(top_script))
	assert_eq(str(top_script.resource_path), user_path)
	var generated_script = Identity.top_generated_script(top_script)
	assert_not_null(generated_script)
	assert_eq(str(generated_script.resource_path), generated_path)
	var parsed: Dictionary = Identity.parse_header(generated_script.get_source_code())
	assert_eq(parsed["body_hash"], result["metadata"]["body_hash"])
	assert_true(generated_script.get_source_code().contains("print('NewUserBase')"))
	assert_eq(target.health, 42)
	assert_true(target.has_method("user_action"))
	assert_true(target.has_method("_ready_blocks"))
	root.free()


func test_runtime_user_extends_refreshes_changed_generated_base() -> void:
	var setup := _setup_user_extends_generated()
	var root: Node = setup["root"]
	var target: Node2D = setup["target"]
	var block_script = setup["block_script"]
	var block_code = setup["block_code"]
	var generated_path: String = setup["generated_path"]
	var user_path: String = setup["user_path"]
	var source_id: String = setup["source_id"]
	var new_source := Identity.make_source(
		"extends Node2D\n\nfunc fresh_marker() -> String:\n\treturn \"fresh\"\n",
		source_id
	)
	_write_text(generated_path, new_source)
	var new_hash: String = Identity.parse_header(new_source)["body_hash"]
	block_script.set_generated_metadata(generated_path, new_hash, "")
	var result: Dictionary = Applier.apply_runtime(block_code, setup["scene_path"], _temp_root)
	assert_true(result["ok"], str(result.get("errors", [])))
	assert_true(result["applied"])
	assert_false(result["skipped"])
	var top_script = target.get_script()
	assert_not_null(top_script)
	assert_false(Identity.is_generated_script(top_script))
	assert_eq(str(top_script.resource_path), user_path)
	var generated_script = Identity.top_generated_script(top_script)
	assert_not_null(generated_script)
	assert_eq(
		Identity.parse_header(generated_script.get_source_code())["body_hash"],
		new_hash
	)
	assert_eq(target.call("fresh_marker"), "fresh")
	assert_eq(target.call("user_action"), "user")
	assert_eq(target.health, 42)
	var second: Dictionary = Applier.apply_runtime(
		block_code, setup["scene_path"], _temp_root
	)
	assert_true(second["ok"], str(second.get("errors", [])))
	assert_true(second["skipped"])
	assert_false(second["applied"])
	root.free()


func test_failed_commit_editor_with_undo_leaves_no_undo_action() -> void:
	var setup := _setup_user_extends_generated()
	var root: Node = setup["root"]
	var target: Node2D = setup["target"]
	var block_script = setup["block_script"]
	var block_code = setup["block_code"]
	var generated_path: String = setup["generated_path"]
	var user_path: String = setup["user_path"]
	var initial_source: String = setup["initial_source"]
	var previous_script = target.get_script()
	var previous_inline: String = block_script.generated_script
	var previous_hash: String = block_script.generated_script_body_hash
	var previous_base: String = block_script.generated_base_script_path
	var previous_trees = block_script.block_serialization_trees
	var undo_redo := UndoRedo.new()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(user_path))
	var failed: Dictionary = Applier.commit_editor_with_undo(
		block_code,
		block_script,
		_ast_list_with_print("ShouldFail"),
		setup["scene_path"],
		undo_redo,
		false,
		_temp_root,
		generated_path
	)
	assert_false(failed["ok"])
	assert_eq(failed["error_code"], "apply_failed")
	assert_false(undo_redo.has_undo())
	assert_false(undo_redo.undo())
	assert_eq(_read_text(generated_path), initial_source)
	assert_eq(target.get_script(), previous_script)
	assert_eq(target.health, 42)
	assert_eq(block_script.generated_script, previous_inline)
	assert_eq(block_script.generated_script_path, generated_path)
	assert_eq(block_script.generated_script_body_hash, previous_hash)
	assert_eq(block_script.generated_base_script_path, previous_base)
	assert_true(block_script.block_serialization_trees == previous_trees)
	undo_redo.free()
	root.free()


func test_commit_editor_with_undo_restores_full_transaction() -> void:
	var user_path := _temp_root + "undo_user.gd"
	_write_text(
		user_path,
		(
			"extends Node2D\n"
			+ "@export var health: int = 5\n"
			+ "func user_action() -> String:\n"
			+ "\treturn \"user\"\n"
		)
	)
	var user_script = _load_script(user_path)
	assert_not_null(user_script)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)
	target.health = 42
	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var generated_path := _temp_root + "generated/undo_blocks.gd"
	var scene_path := "res://tests/test_scene.tscn"
	var undo_redo := UndoRedo.new()
	var first: Dictionary = Applier.commit_editor_with_undo(
		block_code,
		block_script,
		_ast_list_with_print("First"),
		scene_path,
		undo_redo,
		false,
		_temp_root,
		generated_path
	)
	assert_true(first["ok"], str(first.get("errors", [])))
	var first_source := _read_text(generated_path)
	var first_script = target.get_script()
	var first_hash: String = block_script.generated_script_body_hash
	var first_base_path: String = block_script.generated_base_script_path
	var first_trees = block_script.block_serialization_trees
	assert_eq(target.health, 42)
	assert_eq(str(first_script.resource_path), generated_path)

	var second: Dictionary = Applier.commit_editor_with_undo(
		block_code,
		block_script,
		_ast_list_with_print("Second"),
		scene_path,
		undo_redo,
		false,
		_temp_root,
		generated_path
	)
	assert_true(second["ok"], str(second.get("errors", [])))
	var second_source := _read_text(generated_path)
	var second_script = target.get_script()
	var second_hash: String = block_script.generated_script_body_hash
	var second_trees = block_script.block_serialization_trees
	assert_true(second_source.contains("print('Second')"))
	assert_eq(target.health, 42)
	assert_ne(second_hash, first_hash)

	assert_true(undo_redo.has_undo())
	assert_true(undo_redo.undo())
	assert_eq(_read_text(generated_path), first_source)
	assert_eq(str(target.get_script().resource_path), generated_path)
	assert_eq(target.get_script().get_source_code(), first_source)
	assert_eq(target.health, 42)
	assert_eq(block_script.generated_script, first_source)
	assert_eq(block_script.generated_script_path, generated_path)
	assert_eq(block_script.generated_script_body_hash, first_hash)
	assert_eq(block_script.generated_base_script_path, first_base_path)
	assert_true(block_script.block_serialization_trees == first_trees)

	assert_true(undo_redo.has_redo())
	assert_true(undo_redo.redo())
	assert_eq(_read_text(generated_path), second_source)
	assert_eq(target.get_script().get_source_code(), second_source)
	assert_eq(target.health, 42)
	assert_eq(block_script.generated_script, second_source)
	assert_eq(block_script.generated_script_body_hash, second_hash)
	assert_true(block_script.block_serialization_trees == second_trees)

	assert_true(undo_redo.undo())
	assert_eq(_read_text(generated_path), first_source)
	assert_eq(target.get_script().get_source_code(), first_source)
	assert_eq(target.health, 42)
	assert_true(undo_redo.undo())
	assert_false(FileAccess.file_exists(generated_path))
	assert_eq(target.get_script(), user_script)
	assert_eq(target.health, 42)
	assert_eq(block_script.generated_script, "")
	assert_eq(block_script.generated_script_path, "")
	assert_eq(block_script.generated_script_body_hash, "")
	assert_eq(block_script.generated_base_script_path, "")
	assert_true(undo_redo.redo())
	assert_eq(_read_text(generated_path), first_source)
	assert_eq(target.get_script().get_source_code(), first_source)
	assert_eq(target.health, 42)
	assert_eq(block_script.generated_script, first_source)
	assert_eq(block_script.generated_script_body_hash, first_hash)
	assert_eq(block_script.generated_base_script_path, first_base_path)
	assert_true(undo_redo.redo())
	assert_eq(_read_text(generated_path), second_source)
	assert_eq(target.health, 42)
	assert_eq(block_script.generated_script, second_source)
	assert_true(block_script.block_serialization_trees == second_trees)
	undo_redo.free()
	root.free()


func test_failed_transaction_restores_file_and_scene_together() -> void:
	var user_path := _temp_root + "failed_tx_user.gd"
	_write_text(
		user_path,
		(
			"extends Node2D\n"
			+ "@export var health: int = 5\n"
			+ "func user_action() -> String:\n"
			+ "\treturn \"user\"\n"
		)
	)
	var user_script = _load_script(user_path)
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	target.set_script(user_script)
	target.health = 42
	var block_script = _block_script(1)
	var block_code = _add_block_code(target, block_script)
	var generated_path := _temp_root + "generated/failed_tx_blocks.gd"
	var scene_path := "res://tests/test_scene.tscn"
	var first: Dictionary = Applier.commit_editor(
		block_code,
		block_script,
		_ast_list_with_print("Old"),
		scene_path,
		false,
		_temp_root,
		generated_path
	)
	assert_true(first["ok"], str(first.get("errors", [])))
	var old_source := _read_text(generated_path)
	var first_source: String = block_script.generated_script
	var current: Dictionary = Applier.commit_editor(
		block_code,
		block_script,
		_ast_list_with_print("Current"),
		scene_path,
		false,
		_temp_root,
		generated_path
	)
	assert_true(current["ok"], str(current.get("errors", [])))
	var current_source := _read_text(generated_path)
	var current_script = target.get_script()
	var current_hash: String = block_script.generated_script_body_hash
	var current_trees = block_script.block_serialization_trees
	var current_base_path: String = block_script.generated_base_script_path
	assert_ne(first_source, current_source)
	assert_ne(old_source, current_source)

	var bad_state := {
		"target": target,
		"block_script": block_script,
		"path": generated_path,
		"source_id": "res://tests/test_scene.tscn::Player",
		"managed_root": _temp_root,
		"file_exists": true,
		"source": old_source,
		"script_kind": "user",
		"script_path": _temp_root + "missing_user_script.gd",
		"properties": {"health": 99},
		"serialization": {
			"generated_script": old_source,
			"generated_script_path": generated_path,
			"generated_script_body_hash": "old_hash",
			"generated_base_script_path": "",
			"block_serialization_trees": current_trees,
		},
		"overwrite_user_modified": false,
	}
	var failed: Dictionary = Applier.apply_editor_transaction_state(bad_state, {})
	assert_false(failed["ok"])
	assert_eq(failed.get("rollback_error", ERR_UNCONFIGURED), OK)
	assert_eq(_read_text(generated_path), current_source)
	assert_eq(target.get_script(), current_script)
	assert_eq(target.get_script().get_source_code(), current_source)
	assert_eq(target.health, 42)
	assert_eq(block_script.generated_script, current_source)
	assert_eq(block_script.generated_script_body_hash, current_hash)
	assert_eq(block_script.generated_base_script_path, current_base_path)
	assert_true(block_script.block_serialization_trees == current_trees)
	root.free()


func test_undo_redo_restores_preserved_regions_and_raw_blocks() -> void:
	var setup := _make_target()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var block_script = _block_script(1)
	var regions: Array[PreservedCodeRegion] = [
		PreservedCodeRegion.new("# kept\nfunc kept() -> void:\n\tpass", "extends", "", 0)
	]
	block_script.preserved_regions = regions
	var raw_serialization := BlockSerialization.new(RawCode.RAW_CODE_BLOCK_NAME)
	raw_serialization.raw_code = "func raw_kept() -> void:\n\tpass"
	var raw_tree := BlockSerializationTree.new(raw_serialization, Vector2.ZERO)
	var trees: Array[BlockSerializationTree] = [raw_tree]
	block_script.block_serialization_trees = trees
	var block_code = _add_block_code(target, block_script)
	var generated_path := _temp_root + "generated/phase4c_undo_blocks.gd"
	var undo_redo := UndoRedo.new()
	var result: Dictionary = Applier.commit_editor_with_undo(
		block_code,
		block_script,
		_ast_list_with_print("First"),
		"res://tests/test_scene.tscn",
		undo_redo,
		false,
		_temp_root,
		generated_path
	)
	assert_true(result["ok"], str(result.get("errors", [])))
	assert_eq(block_script.preserved_regions.size(), 1)
	assert_eq(str(block_script.block_serialization_trees[0].root.name), "ready")

	block_script.preserved_regions.clear()
	block_script.preserved_regions.append(PreservedCodeRegion.new("# changed", "", "", 0))
	assert_true(undo_redo.undo())
	assert_eq(block_script.preserved_regions.size(), 1)
	assert_eq(block_script.preserved_regions[0].source, "# kept\nfunc kept() -> void:\n\tpass")
	assert_eq(block_script.preserved_regions[0].previous_section_id, "extends")
	assert_eq(block_script.block_serialization_trees.size(), 1)
	assert_eq(str(block_script.block_serialization_trees[0].root.name), "raw_code")
	assert_eq(block_script.block_serialization_trees[0].root.raw_code, "func raw_kept() -> void:\n\tpass")

	assert_true(undo_redo.redo())
	assert_eq(block_script.preserved_regions.size(), 1)
	assert_eq(block_script.preserved_regions[0].source, "# kept\nfunc kept() -> void:\n\tpass")
	assert_eq(str(block_script.block_serialization_trees[0].root.name), "ready")
	undo_redo.free()
	root.free()


func test_legacy_runtime_fallback_still_works() -> void:
	var target := Node.new()
	target.name = "Player"
	var legacy_script = BlockScriptSerializationScript.new(
		"Node", [], [], "extends Node\n\nfunc legacy_marker() -> String:\n\treturn \"legacy\"\n", 0
	)
	var block_code = _add_block_code(target, legacy_script)
	block_code._update_parent_script()
	assert_not_null(target.get_script())
	assert_eq(target.call("legacy_marker"), "legacy")
	assert_eq(legacy_script.generated_script_path, "")
	target.free()
