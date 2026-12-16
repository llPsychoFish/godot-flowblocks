extends GutTest

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Planner = preload("res://addons/block_code/script_coexistence/script_inheritance_planner.gd")
const BlockScriptSerializationScript = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const TEST_ROOT := "user://m3b_planner_tests/"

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


func _write_script(name: String, source: String) -> String:
	var path := _temp_root + name
	_write_text(path, source)
	return path


func _load_script(path: String):
	return ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)


func _generated_source(extends_statement: String, source_id: String = "res://scene.tscn::Player") -> String:
	var body := (
		"%s\n\n"
		+ "var generated_value: int = 1\n\n"
		+ "func generated_method() -> String:\n"
		+ "\treturn \"generated\"\n"
	) % extends_statement
	return Identity.make_source(body, source_id)


func _script(block_script_inherits: String, version: int = 1):
	return BlockScriptSerializationScript.new(block_script_inherits, [], [], "", version)


func _saved_target_root(node_name: String = "Player") -> Array:
	var root := Node.new()
	root.name = "Root"
	var target := Node2D.new()
	target.name = node_name
	root.add_child(target)
	target.owner = root
	return [root, target]


func _plan_warns(plan: Dictionary, text: String) -> bool:
	for warning in plan.get("warnings", []):
		if str(warning).to_lower().contains(text.to_lower()):
			return true
	return false


func _plan_errors(plan: Dictionary, text: String) -> bool:
	for error in plan.get("errors", []):
		if str(error).to_lower().contains(text.to_lower()):
			return true
	return false


func _generated_root_snapshot() -> String:
	var root := ProjectSettings.globalize_path(Identity.GENERATED_ROOT)
	if not DirAccess.dir_exists_absolute(root):
		return "<absent>"
	var entries := DirAccess.get_files_at(Identity.GENERATED_ROOT)
	entries.sort()
	return ",".join(entries)


func test_direct_mode_without_existing_script() -> void:
	var setup := _saved_target_root()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var block_script = _script("Node2D", 1)
	var plan: Dictionary = Planner.plan_for_node(target, block_script, "res://levels/test.tscn")
	assert_true(plan["ok"], str(plan["errors"]))
	assert_eq(plan["mode"], Planner.Mode.DIRECT)
	assert_eq(plan["mode_name"], "DIRECT")
	assert_eq(plan["extends_target"], "Node2D")
	assert_true(not plan["reuse_existing_generated"])
	assert_true(not plan["has_generated_in_chain"])
	var expected_path: String = Identity.generated_path_for(
		"res://levels/test.tscn", NodePath("Player")
	)["path"]
	assert_eq(plan["generated_script_path"], expected_path)
	assert_eq(plan["source_id"], "res://levels/test.tscn::Player")
	assert_true(not plan["legacy"])
	assert_true(not plan["unsaved"])
	root.free()


func test_direct_mode_reuses_existing_generated_script() -> void:
	var generated_path := _write_script(
		"generated_direct.gd",
		_generated_source("extends Node2D")
	)
	var generated_script = _load_script(generated_path)
	assert_not_null(generated_script)
	var target := Node2D.new()
	target.set_script(generated_script)
	var block_script = _script("Node2D", 1)
	block_script.set_generated_metadata(
		generated_path, Identity.parse_header(generated_script.get_source_code())["body_hash"], ""
	)
	var plan: Dictionary = Planner.plan_for_node(target, block_script, "res://scene.tscn")
	assert_true(plan["ok"], str(plan["errors"]))
	assert_eq(plan["mode"], Planner.Mode.DIRECT)
	assert_eq(plan["extends_target"], "Node2D")
	assert_true(plan["reuse_existing_generated"])
	assert_true(plan["has_generated_in_chain"])
	assert_eq(plan["generated_script_path"], generated_path)
	target.free()


func test_visual_on_top_uses_handwritten_script_path() -> void:
	var user_path := _write_script(
		"user_script.gd",
		"extends Node2D\n\nfunc user_extra() -> String:\n\treturn \"user\"\n"
	)
	var user_script = _load_script(user_path)
	assert_not_null(user_script)
	var target := Node2D.new()
	target.set_script(user_script)
	var block_script = _script("Node2D", 1)
	var plan: Dictionary = Planner.plan_for_node(target, block_script, "res://scene.tscn")
	assert_true(plan["ok"], str(plan["errors"]))
	assert_eq(plan["mode"], Planner.Mode.VISUAL_ON_TOP)
	assert_eq(plan["extends_target"], user_path)
	assert_true(plan["extends_target_is_path"])
	assert_eq(plan["user_script_path"], user_path)
	assert_eq(plan["base_script_path"], user_path)
	assert_true(not plan["reuse_existing_generated"])
	target.free()


func test_visual_on_top_reuses_existing_generated_script() -> void:
	var user_path := _write_script(
		"user_chain.gd",
		"extends Node2D\n\nfunc user_extra() -> String:\n\treturn \"user\"\n"
	)
	var generated_path := _write_script(
		"generated_visual.gd",
		_generated_source("extends \"%s\"" % user_path)
	)
	var generated_script = _load_script(generated_path)
	assert_not_null(generated_script)
	var target := Node2D.new()
	target.set_script(generated_script)
	var plan: Dictionary = Planner.plan_for_node(target, _script("Node2D", 1), "res://scene.tscn")
	assert_true(plan["ok"], str(plan["errors"]))
	assert_eq(plan["mode"], Planner.Mode.VISUAL_ON_TOP)
	assert_eq(plan["extends_target"], user_path)
	assert_eq(plan["generated_script_path"], generated_path)
	assert_eq(plan["user_script_path"], user_path)
	assert_true(plan["reuse_existing_generated"])
	assert_true(plan["has_generated_in_chain"])
	target.free()


func test_user_extends_generated_does_not_wrap_again() -> void:
	var generated_path := _write_script(
		"generated_base.gd",
		_generated_source("extends Node2D")
	)
	var user_path := _write_script(
		"user_extends.gd",
		"extends \"%s\"\n\nfunc user_extra() -> String:\n\treturn \"user\"\n" % generated_path
	)
	var user_script = _load_script(user_path)
	assert_not_null(user_script)
	var target := Node2D.new()
	target.set_script(user_script)
	var block_script = _script("Node2D", 1)
	block_script.set_generated_metadata(
		generated_path,
		Identity.parse_header(_load_script(generated_path).get_source_code())["body_hash"],
		""
	)
	var plan: Dictionary = Planner.plan_for_node(target, block_script, "res://scene.tscn")
	assert_true(plan["ok"], str(plan["errors"]))
	assert_eq(plan["mode"], Planner.Mode.USER_EXTENDS_GENERATED)
	assert_eq(plan["extends_target"], "Node2D")
	assert_eq(plan["generated_script_path"], generated_path)
	assert_eq(plan["user_script_path"], user_path)
	assert_true(plan["reuse_existing_generated"])
	assert_true(plan["has_generated_in_chain"])
	target.free()


func test_custom_base_chain_methods_and_properties_remain_available() -> void:
	var base_path := _write_script(
		"custom_base.gd",
		(
			"extends Node2D\n\n"
			+ "var base_value: int = 2\n"
			+ "@export var base_export: int = 3\n\n"
			+ "func base_method() -> String:\n\treturn \"base\"\n"
		)
	)
	var user_path := _write_script(
		"custom_user.gd",
		(
			"extends \"%s\"\n\n"
			+ "var user_value: int = 4\n\n"
			+ "func user_extra() -> String:\n\treturn \"user_extra\"\n"
		) % base_path
	)
	var generated_path := _write_script(
		"custom_generated.gd",
		_generated_source("extends \"%s\"" % user_path)
	)
	var generated_script = _load_script(generated_path)
	assert_not_null(generated_script)
	var base_methods: Array[String] = Planner.collect_base_method_names(
		generated_script.get_base_script()
	)
	assert_has(base_methods, "base_method")
	assert_has(base_methods, "user_extra")
	assert_does_not_have(base_methods, "generated_method")

	var target := Node2D.new()
	target.set_script(generated_script)
	var plan: Dictionary = Planner.plan_for_node(target, _script("Node2D", 1), "res://scene.tscn")
	assert_true(plan["ok"], str(plan["errors"]))
	assert_eq(plan["mode"], Planner.Mode.VISUAL_ON_TOP)
	assert_eq(plan["extends_target"], user_path)

	var instance = generated_script.new()
	assert_true(instance != null)
	assert_eq(instance.base_method(), "base")
	assert_eq(instance.user_extra(), "user_extra")
	assert_eq(instance.generated_method(), "generated")
	assert_eq(instance.base_value, 2)
	assert_eq(instance.user_value, 4)
	assert_eq(instance.base_export, 3)
	instance.free()
	target.free()


func test_legacy_detection_does_not_write_files() -> void:
	var before := _generated_root_snapshot()
	var scene: PackedScene = load("res://tests/data/simple_spawner_compat.tscn")
	assert_not_null(scene)
	var root: Node = scene.instantiate()
	autoqfree(root)
	var spawner: Node = root.get_node("SimpleSpawner")
	var block_code = root.get_node("SimpleSpawner/BlockCode")
	assert_not_null(block_code)
	var plan: Dictionary = Planner.plan_for_node(
		spawner, block_code.block_script, "res://tests/data/simple_spawner_compat.tscn"
	)
	assert_true(plan["ok"], str(plan["errors"]))
	assert_eq(plan["mode"], Planner.Mode.LEGACY)
	assert_true(plan["legacy"])
	assert_eq(plan["generated_script_path"], "")
	assert_eq(plan["extends_target"], "SimpleSpawner")
	block_code._get_configuration_warnings()
	assert_eq(_generated_root_snapshot(), before)


func test_unsaved_scene_warning() -> void:
	var target := Node2D.new()
	var block_script = _script("Node2D", 1)
	var plan: Dictionary = Planner.plan_for_node(target, block_script, "")
	assert_true(plan["unsaved"])
	assert_eq(plan["generated_script_path"], "")
	assert_true(_plan_warns(plan, "unsaved"))
	target.free()


func test_missing_generated_and_base_script_warnings() -> void:
	var setup := _saved_target_root()
	var root: Node = setup[0]
	var target: Node2D = setup[1]
	var missing_generated := _temp_root + "missing_generated.gd"
	var missing_base := _temp_root + "missing_base.gd"
	var block_script = _script("Node2D", 1)
	block_script.set_generated_metadata(missing_generated, "hash", missing_base)
	var plan: Dictionary = Planner.plan_for_node(target, block_script, "res://levels/test.tscn")
	assert_true(plan["missing"])
	assert_true(_plan_warns(plan, "generated script file is missing"))
	assert_true(_plan_warns(plan, "missing_generated.gd"))
	assert_true(_plan_warns(plan, "base script file is missing"))
	assert_true(_plan_warns(plan, "missing_base.gd"))
	root.free()


func test_ambiguous_multiple_generated_scripts() -> void:
	var first_path := _write_script(
		"first_generated.gd",
		_generated_source("extends Node2D")
	)
	var second_path := _write_script(
		"second_generated.gd",
		Identity.make_source("extends \"%s\"\n" % first_path, "res://scene.tscn::Player")
	)
	var second_script = _load_script(second_path)
	assert_not_null(second_script)
	var target := Node2D.new()
	target.set_script(second_script)
	var plan: Dictionary = Planner.plan_for_node(target, _script("Node2D", 1), "res://scene.tscn")
	assert_true(not plan["ok"])
	assert_true(plan["ambiguous"])
	assert_true(_plan_errors(plan, "multiple generated"))
	assert_eq(plan["extends_target"], "")
	target.free()


func test_ambiguous_invalid_generated_header() -> void:
	var invalid_path := _write_script(
		"invalid_generated.gd",
		(
			"# @flowblocks-generated v1\n"
			+ "# @flowblocks-source: res://scene.tscn::Player\n"
			+ "# @flowblocks-body-sha256: not-a-sha256\n"
			+ "# @flowblocks-header-sha256: also-not-a-sha256\n"
			+ "extends Node2D\n"
		)
	)
	var invalid_script = _load_script(invalid_path)
	assert_not_null(invalid_script)
	var target := Node2D.new()
	target.set_script(invalid_script)
	var plan: Dictionary = Planner.plan_for_node(target, _script("Node2D", 1), "res://scene.tscn")
	assert_true(not plan["ok"])
	assert_true(plan["ambiguous"])
	assert_true(_plan_errors(plan, "invalid or unsupported header"))
	target.free()


func test_ambiguous_unresolved_script_path() -> void:
	var in_memory := GDScript.new()
	in_memory.set_source_code("extends Node2D\n")
	assert_eq(in_memory.reload(), OK)
	var target := Node2D.new()
	target.set_script(in_memory)
	var plan: Dictionary = Planner.plan_for_node(target, _script("Node2D", 1), "res://scene.tscn")
	assert_true(not plan["ok"])
	assert_true(plan["ambiguous"])
	assert_true(_plan_errors(plan, "cannot be resolved"))
	target.free()


func test_validate_node_relationship_rejects_missing_node() -> void:
	var result: Dictionary = Planner.validate_node_relationship(null)
	assert_true(not result["ok"])
	assert_true(result["errors"].size() > 0)


func test_block_code_warnings_report_unsaved_state() -> void:
	var target := Node2D.new()
	var block_code = BlockCode.new()
	block_code.name = "BlockCode"
	block_code.block_script = _script("Node2D", 1)
	target.add_child(block_code)
	var warnings: Array = block_code._get_configuration_warnings()
	var has_unsaved := false
	for warning in warnings:
		if str(warning).to_lower().contains("unsaved"):
			has_unsaved = true
	assert_true(has_unsaved, str(warnings))
	target.free()


func test_block_code_warnings_report_missing_script() -> void:
	var target := Node2D.new()
	var block_code = BlockCode.new()
	block_code.name = "BlockCode"
	var block_script = _script("Node2D", 1)
	var missing_path := _temp_root + "missing_block_script.gd"
	block_script.set_generated_metadata(missing_path, "hash", "")
	block_code.block_script = block_script
	target.add_child(block_code)
	var warnings: Array = block_code._get_configuration_warnings()
	var has_missing := false
	for warning in warnings:
		if str(warning).contains(missing_path):
			has_missing = true
	assert_true(has_missing, str(warnings))
	target.free()


func test_block_code_warnings_report_ambiguous_state() -> void:
	var invalid_path := _write_script(
		"block_code_invalid_generated.gd",
		(
			"# @flowblocks-generated v1\n"
			+ "# @flowblocks-source: res://scene.tscn::Player\n"
			+ "# @flowblocks-body-sha256: not-a-sha256\n"
			+ "# @flowblocks-header-sha256: also-not-a-sha256\n"
			+ "extends Node2D\n"
		)
	)
	var invalid_script = _load_script(invalid_path)
	assert_not_null(invalid_script)
	var target := Node2D.new()
	target.set_script(invalid_script)
	var block_code = BlockCode.new()
	block_code.name = "BlockCode"
	block_code.block_script = _script("Node2D", 1)
	target.add_child(block_code)
	var warnings: Array = block_code._get_configuration_warnings()
	var has_ambiguous := false
	for warning in warnings:
		if str(warning).to_lower().contains("invalid or unsupported header"):
			has_ambiguous = true
	assert_true(has_ambiguous, str(warnings))
	target.free()


func test_block_code_warnings_allow_visual_on_top_without_class_name() -> void:
	var user_path := _write_script(
		"handwritten_no_class_name.gd",
		"extends Node2D\n\nfunc player_action() -> void:\n\tpass\n"
	)
	var user_script = _load_script(user_path)
	assert_not_null(user_script)
	assert_true(StringName(user_script.get_global_name()).is_empty())
	var target := Node2D.new()
	target.set_script(user_script)
	var block_code = BlockCode.new()
	block_code.name = "BlockCode"
	block_code.block_script = _script("Node2D", 1)
	target.add_child(block_code)

	var plan: Dictionary = Planner.plan_for_node(
		target, block_code.block_script, "res://scene.tscn"
	)
	assert_true(plan["ok"], str(plan["errors"]))
	assert_eq(plan["mode"], Planner.Mode.VISUAL_ON_TOP)
	assert_eq(plan["extends_target"], user_path)

	var warnings: Array = block_code._get_configuration_warnings()
	var claims_override := false
	for warning in warnings:
		if str(warning).to_lower().contains("override"):
			claims_override = true
	assert_true(not claims_override, str(warnings))
	target.free()
