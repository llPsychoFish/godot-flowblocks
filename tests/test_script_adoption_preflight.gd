extends GutTest

const Preflight = preload("res://addons/block_code/script_adoption/script_adoption_preflight.gd")
const BlockCode = preload("res://addons/block_code/block_code_node/block_code.gd")
const BlockScriptSerialization = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const PreservedCodeRegion = preload("res://addons/block_code/script_sync/preserved_code_region.gd")
const ManagedFunctionBaseline = preload("res://addons/block_code/script_coexistence/managed_function_baseline.gd")
const VariableDefinition = preload("res://addons/block_code/code_generation/variable_definition.gd")
const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")

const USER_ROOT := "user://phase4ea_preflight/"
const SCENE_PATH := "res://tests/phase4ea_scene.tscn"


func before_each() -> void:
	_remove_tree(USER_ROOT)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(USER_ROOT))
	_remove_tree(_res_temp_root())


func after_each() -> void:
	_remove_tree(USER_ROOT)
	_remove_tree(_res_temp_root())


func _res_temp_root() -> String:
	return "res://" + "tests/" + "phase4ea_tmp/"


func _remove_tree(path: String) -> void:
	if path.is_empty():
		return
	var absolute := ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(absolute):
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
		var child := path
		if not child.ends_with("/"):
			child += "/"
		child += entry
		if dir.current_is_dir():
			_remove_tree(child)
		else:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(child))
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(absolute)


func _write_text(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var file := FileAccess.open(path, FileAccess.WRITE)
	assert_not_null(file)
	file.store_string(text)
	file.close()


func _load_script(path: String):
	return ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)


func _make_fixture(
	script_path: String,
	source: String,
	separate_root: bool = true,
) -> Dictionary:
	_write_text(script_path, source)
	var script = _load_script(script_path)
	assert_not_null(script, "Test fixture script must load: %s" % script_path)
	var target: CharacterBody2D
	var root: Node = null
	if separate_root:
		root = Node.new()
		root.name = "Root"
		target = CharacterBody2D.new()
		target.name = "Player"
		root.add_child(target)
		target.owner = root
	else:
		target = CharacterBody2D.new()
		target.name = "Player"
	target.set_script(script)
	var block_script := BlockScriptSerialization.new("CharacterBody2D", [], [], "", 1)
	var block_code = BlockCode.new()
	block_code.name = "BlockCode"
	target.add_child(block_code)
	block_code.block_script = block_script
	return {
		"root": root,
		"target": target,
		"block_code": block_code,
		"block_script": block_script,
		"script": script,
		"script_path": script_path,
	}


func _free_fixture(fixture: Dictionary) -> void:
	var root: Node = fixture.get("root")
	if root != null:
		root.free()
	else:
		var target: Node = fixture.get("target")
		if target != null:
			target.free()


func _function_by_name(result: Dictionary, name: String) -> Dictionary:
	for function_entry in result.get("functions", []):
		if str(function_entry.get("name", "")) == name:
			return function_entry
	return {}


func _has_code(items: Array, code: String) -> bool:
	for item in items:
		if item is Dictionary and str(item.get("code", "")) == code:
			return true
	return false


func _has_feature(result: Dictionary, kind: String, reason: String = "") -> bool:
	for feature in result.get("script_features", []):
		if str(feature.get("kind", "")) != kind:
			continue
		if reason.is_empty() or str(feature.get("reason", "")) == reason:
			return true
	return false


func _has_declaration(result: Dictionary, kind: String, name: String) -> bool:
	for declaration in result.get("declarations", []):
		if str(declaration.get("kind", "")) == kind and str(declaration.get("name", "")) == name:
			return true
	return false


func test_missing_block_code_returns_error() -> void:
	var result: Dictionary = Preflight.analyze(null, SCENE_PATH)
	assert_false(result["ok"])
	assert_eq(result["status"], Preflight.STATUS_ERROR)
	assert_eq(result["error_code"], "missing_block_code")
	assert_true(result["read_only"])


func test_empty_script_has_no_candidates() -> void:
	var fixture := _make_fixture(
		USER_ROOT + "empty.gd",
		"extends CharacterBody2D\n"
	)
	var result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_true(result["ok"])
	assert_true(result["read_only"])
	assert_eq(result["status"], Preflight.STATUS_NO_CANDIDATES)
	assert_eq(result["script"]["path"], USER_ROOT + "empty.gd")
	assert_eq(result["script"]["extends"], "CharacterBody2D")
	assert_true(result["functions"].is_empty())
	assert_false(result["proposed_changes"]["applied"])
	_free_fixture(fixture)


func test_default_template_noop_lifecycles_are_preserved() -> void:
	var fixture := _make_fixture(
		USER_ROOT + "template.gd",
		"extends CharacterBody2D\n\n"
		+ "# Called when the node enters the scene tree for the first time.\n"
		+ "func _ready() -> void:\n"
		+ "\tpass # Replace with function body.\n\n"
		+ "# Called every frame. 'delta' is the elapsed time since the previous frame.\n"
		+ "func _process(delta: float) -> void:\n"
		+ "\tpass\n"
	)
	var result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_true(result["ok"])
	assert_eq(result["status"], Preflight.STATUS_NO_CANDIDATES)
	var ready := _function_by_name(result, "_ready")
	var process := _function_by_name(result, "_process")
	assert_eq(ready["classification"], Preflight.CLASS_PRESERVED)
	assert_eq(process["classification"], Preflight.CLASS_PRESERVED)
	assert_true(_has_code(ready["reasons"], "empty_lifecycle"))
	assert_true(_has_code(process["reasons"], "empty_lifecycle"))
	assert_eq(result["function_counts"]["preserved"], 2)
	assert_eq(result["function_counts"]["eligible"], 0)
	_free_fixture(fixture)


func test_lifecycle_functions_and_declarations_are_classified() -> void:
	var fixture := _make_fixture(
		USER_ROOT + "controller.gd",
		"extends CharacterBody2D\n\n"
		+ "signal jumped\n"
		+ "const MAX_SPEED = 300.0\n"
		+ "enum State { IDLE, RUN }\n"
		+ "@export var speed: float = 300.0\n"
		+ "@onready var sprite := $Sprite2D\n"
		+ "var stamina: int = 100\n\n"
		+ "class Helper:\n"
		+ "\tpass\n\n"
		+ "func _ready() -> void:\n"
		+ "\tprint(\"ready\")\n\n"
		+ "func _physics_process(delta):\n"
		+ "\tif is_on_floor():\n"
		+ "\t\tmove_and_slide()\n\n"
		+ "func _input(event):\n"
		+ "\tpass\n\n"
		+ "func _helper() -> void:\n"
		+ "\tpass\n"
	)
	var result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_true(result["ok"])
	assert_eq(result["status"], Preflight.STATUS_READY)
	assert_true(result["analysis"]["parse_ok"])
	assert_true(result["analysis"]["coverage_complete"])
	var ready := _function_by_name(result, "_ready")
	var physics := _function_by_name(result, "_physics_process")
	assert_eq(ready["kind"], "lifecycle")
	assert_eq(ready["classification"], Preflight.CLASS_ELIGIBLE)
	assert_eq(physics["classification"], Preflight.CLASS_ELIGIBLE)
	assert_true(physics["conversion"]["ok"])
	assert_true(physics["conversion"]["coverage_complete"])
	assert_gt(physics["conversion"]["matched_node_count"], 0)
	assert_eq(_function_by_name(result, "_input")["classification"], Preflight.CLASS_PRESERVED)
	assert_true(_has_code(_function_by_name(result, "_input")["reasons"], "lifecycle_callback_not_supported"))
	assert_eq(_function_by_name(result, "_helper")["classification"], Preflight.CLASS_PRESERVED)
	assert_true(_has_code(_function_by_name(result, "_helper")["reasons"], "custom_function_not_adopted"))

	assert_true(_has_declaration(result, "extends", "CharacterBody2D"))
	assert_true(_has_declaration(result, "signal", "jumped"))
	assert_true(_has_declaration(result, "constant", "MAX_SPEED"))
	assert_true(_has_declaration(result, "enum", "State"))
	assert_true(_has_declaration(result, "variable", "speed"))
	assert_true(_has_declaration(result, "variable", "sprite"))
	assert_true(_has_declaration(result, "variable", "stamina"))
	assert_true(_has_declaration(result, "inner_class", "Helper"))
	var speed_declaration := {}
	for declaration in result["declarations"]:
		if str(declaration.get("name", "")) == "speed":
			speed_declaration = declaration
			break
	assert_true(speed_declaration.get("is_exported", false))
	assert_true(speed_declaration["annotations"].has("export"))
	assert_eq(speed_declaration["classification"], Preflight.CLASS_PRESERVED)
	assert_eq(result["proposed_changes"]["would_adopt"], ["_ready", "_physics_process"])
	assert_true(result["proposed_changes"]["would_preserve"].has("_helper"))
	assert_false(result["proposed_changes"]["applied"])
	_free_fixture(fixture)


func test_explicit_super_call_is_review_required() -> void:
	var parent_path := USER_ROOT + "super_parent.gd"
	_write_text(
		parent_path,
		"extends CharacterBody2D\n\n"
		+ "func _physics_process(delta):\n"
		+ "\tmove_and_slide()\n"
	)
	var fixture := _make_fixture(
		USER_ROOT + "super_script.gd",
		"extends \"%s\"\n\n" % parent_path
		+ "func _physics_process(delta):\n"
		+ "\tsuper._physics_process(delta)\n"
		+ "\tmove_and_slide()\n"
	)
	var result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_true(result["ok"])
	assert_eq(result["status"], Preflight.STATUS_REVIEW_REQUIRED)
	var physics := _function_by_name(result, "_physics_process")
	assert_eq(physics["classification"], Preflight.CLASS_REVIEW_REQUIRED)
	assert_true(_has_code(physics["reasons"], "explicit_super_call"))
	assert_true(physics["has_super"])
	assert_eq(physics["super_calls"].size(), 1)
	assert_eq(physics["super_calls"][0]["method"], "_physics_process")
	assert_true(physics["dispatch"]["has_super_call"])
	assert_true(result["proposed_changes"]["would_require_review"].has("_physics_process"))
	_free_fixture(fixture)


func test_inherited_lifecycle_override_is_review_required() -> void:
	var parent_path := USER_ROOT + "parent.gd"
	_write_text(
		parent_path,
		"extends CharacterBody2D\n\n"
		+ "func _ready() -> void:\n"
		+ "\tpass\n\n"
		+ "func _physics_process(delta):\n"
		+ "\tmove_and_slide()\n"
	)
	var child_source := (
		"extends \"%s\"\n\n" % parent_path
		+ "func _physics_process(delta):\n"
		+ "\tmove_and_slide()\n"
	)
	var fixture := _make_fixture(USER_ROOT + "child.gd", child_source)
	var result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_true(result["ok"])
	assert_eq(result["status"], Preflight.STATUS_REVIEW_REQUIRED)
	var physics := _function_by_name(result, "_physics_process")
	assert_eq(physics["classification"], Preflight.CLASS_REVIEW_REQUIRED)
	assert_true(_has_code(physics["reasons"], "inherited_lifecycle_override"))
	assert_true(physics["dispatch"]["parent_defines_same_name"])
	assert_eq(physics["dispatch"]["parent_script_path"], parent_path)
	assert_true(result["lifecycle_dispatch"]["inherited_only_lifecycles"].has("_ready"))
	assert_eq(result["lifecycle_dispatch"]["parent_lifecycle_definitions"]["_physics_process"], parent_path)
	_free_fixture(fixture)


func test_class_name_blocks_unchanged_copy() -> void:
	var fixture := _make_fixture(
		USER_ROOT + "class_name_script.gd",
		"class_name Phase4EATestPlayer\n"
		+ "extends CharacterBody2D\n\n"
		+ "func _physics_process(delta):\n"
		+ "\tmove_and_slide()\n"
	)
	var result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_true(result["ok"])
	assert_eq(result["status"], Preflight.STATUS_BLOCKED)
	assert_eq(result["script"]["class_name"], "Phase4EATestPlayer")
	assert_true(_has_declaration(result, "class_name", "Phase4EATestPlayer"))
	assert_true(_has_code(result["blockers"], "class_name_copy_conflict"))
	var physics := _function_by_name(result, "_physics_process")
	assert_eq(physics["classification"], Preflight.CLASS_BLOCKED)
	assert_true(_has_code(physics["reasons"], "class_name_copy_conflict"))
	assert_true(result["proposed_changes"]["would_be_blocked"].has("_physics_process"))
	_free_fixture(fixture)


func test_tool_script_requires_review() -> void:
	var fixture := _make_fixture(
		USER_ROOT + "tool_script.gd",
		"@tool\n"
		+ "extends CharacterBody2D\n\n"
		+ "func _physics_process(delta):\n"
		+ "\tmove_and_slide()\n"
	)
	var result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_true(result["ok"])
	assert_eq(result["status"], Preflight.STATUS_REVIEW_REQUIRED)
	assert_true(result["script"]["tool"])
	assert_true(_has_feature(result, "tool_script", "tool_script_requires_review"))
	assert_true(_has_code(result["review_items"], "tool_script_requires_review"))
	assert_eq(_function_by_name(result, "_physics_process")["classification"], Preflight.CLASS_ELIGIBLE)
	_free_fixture(fixture)


func test_relative_resource_path_blocks_adoption() -> void:
	var fixture := _make_fixture(
		USER_ROOT + "relative_load.gd",
		"extends CharacterBody2D\n\n"
		+ "func _ready() -> void:\n"
		+ "\tload(\"helper.gd\")\n\n"
		+ "func _physics_process(delta):\n"
		+ "\tmove_and_slide()\n"
	)
	var result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_true(result["ok"])
	assert_eq(result["status"], Preflight.STATUS_BLOCKED)
	assert_true(_has_feature(result, "resource_preload", "relative_resource_path"))
	assert_true(_has_code(result["blockers"], "relative_resource_path"))
	var ready := _function_by_name(result, "_ready")
	var physics := _function_by_name(result, "_physics_process")
	assert_eq(ready["classification"], Preflight.CLASS_BLOCKED)
	assert_eq(physics["classification"], Preflight.CLASS_BLOCKED)
	assert_true(_has_code(ready["reasons"], "relative_resource_path"))
	_free_fixture(fixture)


func test_relative_extends_blocks_adoption() -> void:
	var base_path := USER_ROOT + "relative_base.gd"
	_write_text(base_path, "extends CharacterBody2D\n")
	var child_path := USER_ROOT + "relative_child.gd"
	var fixture := _make_fixture(
		child_path,
		"extends CharacterBody2D\n\n"
		+ "func _physics_process(delta):\n"
		+ "\tmove_and_slide()\n"
	)
	_write_text(
		child_path,
		"extends \"base.gd\"\n\n"
		+ "func _physics_process(delta):\n"
		+ "\tmove_and_slide()\n"
	)
	var result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_true(result["ok"])
	assert_eq(result["status"], Preflight.STATUS_BLOCKED)
	assert_true(_has_code(result["blockers"], "relative_extends"))
	assert_true(_has_feature(result, "relative_extends", "relative_extends"))
	assert_eq(_function_by_name(result, "_physics_process")["classification"], Preflight.CLASS_BLOCKED)
	_free_fixture(fixture)


func test_absolute_resource_and_dynamic_load_are_reported() -> void:
	var fixture := _make_fixture(
		USER_ROOT + "resource_usage.gd",
		"extends CharacterBody2D\n\n"
		+ "func _ready() -> void:\n"
		+ "\tload(\"res://addons/block_code/icon.svg\")\n"
		+ "\tvar path = \"res://addons/block_code/icon.svg\"\n"
		+ "\tload(path)\n"
	)
	var result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_true(result["ok"])
	assert_eq(result["status"], Preflight.STATUS_REVIEW_REQUIRED)
	var absolute_feature := {}
	for feature in result["script_features"]:
		if str(feature.get("kind", "")) == "resource_preload" and str(feature.get("reason", "")) == "absolute_resource_path":
			absolute_feature = feature
			break
	assert_false(absolute_feature.is_empty())
	assert_eq(absolute_feature["classification"], Preflight.CLASS_PRESERVED)
	assert_true(_has_feature(result, "dynamic_resource_load", "dynamic_resource_path_requires_review"))
	assert_true(_has_code(result["review_items"], "dynamic_resource_path_requires_review"))
	_free_fixture(fixture)


func test_path_sensitive_code_requires_review() -> void:
	var fixture := _make_fixture(
		USER_ROOT + "path_sensitive.gd",
		"extends CharacterBody2D\n\n"
		+ "func _ready() -> void:\n"
		+ "\tprint(get_script().resource_path)\n"
	)
	var result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_true(result["ok"])
	assert_eq(result["status"], Preflight.STATUS_REVIEW_REQUIRED)
	assert_true(_has_feature(result, "script_path_sensitive_code", "script_path_sensitive_code"))
	assert_true(_has_code(result["review_items"], "script_path_sensitive_code"))
	var ready := _function_by_name(result, "_ready")
	assert_eq(ready["classification"], Preflight.CLASS_REVIEW_REQUIRED)
	assert_true(_has_code(ready["reasons"], "unsupported_statements_require_review"))
	assert_true(result["proposed_changes"]["would_require_review"].has("_ready"))
	assert_true(result["proposed_changes"]["would_adopt"].is_empty())
	_free_fixture(fixture)


func test_external_script_reference_requires_review() -> void:
	var res_root := _res_temp_root()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(res_root))
	var script_path := res_root + "referenced_player.gd"
	var fixture := _make_fixture(
		script_path,
		"extends CharacterBody2D\n\n"
		+ "func _physics_process(delta):\n"
		+ "\tmove_and_slide()\n"
	)
	var other_script_path := res_root + "uses_player.gd"
	_write_text(
		other_script_path,
		"const PLAYER_SCRIPT = preload(\"" + script_path + "\")\n"
	)
	var relative_user_path := res_root + "relative_user.gd"
	_write_text(
		relative_user_path,
		"const PLAYER_SCRIPT = preload(\"referenced_player.gd\")\n"
	)
	var comment_path := res_root + "comment_only.gd"
	_write_text(comment_path, "# reference to " + script_path + "\n")
	var result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_true(result["ok"])
	assert_eq(result["status"], Preflight.STATUS_REVIEW_REQUIRED)
	assert_true(_has_code(result["review_items"], "external_script_references"))
	assert_eq(result["references"].size(), 2)
	var found_reference := false
	var found_relative_reference := false
	for reference in result["references"]:
		var reference_path := str(reference.get("path", ""))
		if reference_path == other_script_path:
			found_reference = true
			assert_eq(reference["kind"], "script_reference")
			assert_eq(reference["line"], 1)
			assert_false(reference["is_current_scene"])
		if reference_path == relative_user_path:
			found_relative_reference = true
			assert_eq(reference["kind"], "script_reference")
			assert_eq(reference["line"], 1)
			assert_false(reference["is_current_scene"])
		assert_ne(reference_path, comment_path)
	assert_true(found_reference)
	assert_true(found_relative_reference)
	assert_true(result["reference_scan"]["performed"])
	assert_eq(result["reference_scan"]["reference_count"], 2)
	assert_string_contains(" ".join(result["reference_scan"]["limitations"]), "uid://")
	assert_true(_has_code(result["warnings"], "reference_scan_limitations"))
	var second: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_eq(JSON.stringify(result), JSON.stringify(second))
	_free_fixture(fixture)


func test_existing_generated_coexistence_requires_review() -> void:
	var user_path := USER_ROOT + "existing_user.gd"
	var user_source := (
		"extends CharacterBody2D\n\n"
		+ "func _ready() -> void:\n"
		+ "\tprint(\"user ready\")\n\n"
		+ "func _physics_process(delta):\n"
		+ "\tmove_and_slide()\n"
	)
	var fixture := _make_fixture(user_path, user_source)
	var block_script = fixture["block_script"]
	var source_id := SCENE_PATH + "::Player"
	var generated_body := (
		"extends \"%s\"\n\n" % user_path
		+ "func _ready() -> void:\n"
		+ "\tsuper._ready()\n"
		+ "\t_flowblocks_on_ready()\n\n"
		+ "func _flowblocks_on_ready() -> void:\n"
		+ "\tprint('Visual')\n"
	)
	var generated_source := Identity.make_source(generated_body, source_id)
	var generated_path := USER_ROOT + "existing_generated.gd"
	_write_text(generated_path, generated_source)
	var generated_script = _load_script(generated_path)
	assert_not_null(generated_script)
	fixture["target"].set_script(generated_script)
	block_script.generated_script = generated_source
	block_script.generated_script_path = generated_path
	block_script.generated_script_body_hash = Identity.parse_header(generated_source)["body_hash"]
	block_script.generated_base_script_path = user_path
	var generated_before := FileAccess.get_file_as_string(generated_path)

	var result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_true(result["ok"])
	assert_eq(result["status"], Preflight.STATUS_REVIEW_REQUIRED)
	assert_true(result["inheritance"]["has_generated_in_chain"])
	assert_eq(result["inheritance"]["chain"][0]["is_generated"], true)
	assert_true(result["lifecycle_dispatch"]["existing_generated_wrapper"])
	var ready := _function_by_name(result, "_ready")
	var physics := _function_by_name(result, "_physics_process")
	assert_eq(ready["classification"], Preflight.CLASS_REVIEW_REQUIRED)
	assert_eq(physics["classification"], Preflight.CLASS_REVIEW_REQUIRED)
	assert_true(_has_code(ready["reasons"], "existing_generated_script"))
	assert_eq(FileAccess.get_file_as_string(generated_path), generated_before)

	block_script.generated_script_path = USER_ROOT + "mismatched_generated.gd"
	var invalid_result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_true(invalid_result["ok"])
	assert_true(invalid_result["read_only"])
	assert_eq(invalid_result["status"], Preflight.STATUS_BLOCKED)
	assert_true(_has_code(invalid_result["blockers"], "inheritance_plan_failed"))
	assert_true(_has_code(invalid_result["errors"], "inheritance_plan_failed"))
	assert_true(invalid_result["functions"].is_empty())
	assert_false(invalid_result["proposed_changes"]["applied"])
	assert_true(invalid_result["proposed_changes"]["would_adopt"].is_empty())
	_free_fixture(fixture)


func test_user_extends_generated_is_blocked() -> void:
	var generated_path := USER_ROOT + "generated_base.gd"
	var generated_body := (
		"extends CharacterBody2D\n\n"
		+ "func _ready() -> void:\n"
		+ "\t_flowblocks_on_ready()\n\n"
		+ "func _flowblocks_on_ready() -> void:\n"
		+ "\tprint('generated')\n"
	)
	_write_text(generated_path, Identity.make_source(generated_body, SCENE_PATH + "::Player"))
	var user_source := (
		"extends \"%s\"\n\n" % generated_path
		+ "func _physics_process(delta):\n"
		+ "\tmove_and_slide()\n"
	)
	var fixture := _make_fixture(USER_ROOT + "top_user.gd", user_source)
	var result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_true(result["ok"])
	assert_eq(result["status"], Preflight.STATUS_BLOCKED)
	assert_eq(result["inheritance"]["mode_name"], "USER_EXTENDS_GENERATED")
	assert_true(_has_code(result["blockers"], "user_extends_generated_unsupported"))
	var physics := _function_by_name(result, "_physics_process")
	assert_eq(physics["classification"], Preflight.CLASS_BLOCKED)
	assert_true(_has_code(physics["reasons"], "user_extends_generated_unsupported"))
	_free_fixture(fixture)


func test_unsaved_scene_blocks_adoption_after_inspection() -> void:
	var fixture := _make_fixture(
		USER_ROOT + "unsaved_scene_script.gd",
		"extends CharacterBody2D\n\n"
		+ "func _physics_process(delta):\n"
		+ "\tmove_and_slide()\n",
		false
	)
	var result: Dictionary = Preflight.analyze(fixture["block_code"], "")
	assert_true(result["ok"])
	assert_eq(result["status"], Preflight.STATUS_BLOCKED)
	assert_true(result["inheritance"]["unsaved"])
	assert_true(_has_code(result["blockers"], "unsaved_scene"))
	assert_eq(_function_by_name(result, "_physics_process")["classification"], Preflight.CLASS_BLOCKED)
	assert_eq(result["function_counts"]["total"], 1)
	assert_false(result["proposed_changes"]["applied"])
	assert_true(result["proposed_changes"]["would_adopt"].is_empty())
	assert_true(result["proposed_changes"]["would_be_blocked"].has("_physics_process"))
	_free_fixture(fixture)


func test_missing_script_file_returns_error() -> void:
	var script_path := USER_ROOT + "missing_file.gd"
	var fixture := _make_fixture(
		script_path,
		"extends CharacterBody2D\n"
	)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(script_path))
	var result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_false(result["ok"])
	assert_true(result["read_only"])
	assert_eq(result["status"], Preflight.STATUS_ERROR)
	assert_eq(result["error_code"], "script_read_failed")
	assert_true(_has_code(result["errors"], "script_read_failed"))
	assert_true(_has_code(result["blockers"], "script_read_failed"))
	assert_false(result["proposed_changes"]["applied"])
	assert_true(result["proposed_changes"]["would_adopt"].is_empty())
	_free_fixture(fixture)


func test_source_coverage_and_unsupported_statements_require_review() -> void:
	var fixture := _make_fixture(
		USER_ROOT + "mixed_coverage.gd",
		"extends CharacterBody2D\n\n"
		+ "# top-level comment\n"
		+ "@export var speed: float = 100.0\n\n"
		+ "func _ready() -> void:\n"
		+ "\t# comment inside body\n"
		+ "\tprint(\"ready\")\n\n"
		+ "\tvar local_value = 5\n\n"
		+ "@warning_ignore(\"unused_parameter\")\n"
		+ "func _process(delta: float) -> void:\n"
		+ "\t# blank line follows\n\n"
		+ "\tprint(\"tick\")\n"
	)
	var result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_true(result["ok"])
	assert_eq(result["status"], Preflight.STATUS_REVIEW_REQUIRED)
	assert_true(result["analysis"]["parse_ok"])
	assert_true(result["analysis"]["coverage_complete"])
	var ready := _function_by_name(result, "_ready")
	assert_eq(ready["classification"], Preflight.CLASS_REVIEW_REQUIRED)
	assert_gt(ready["conversion"]["raw_code_node_count"], 0)
	assert_gt(ready["conversion"]["matched_node_count"], 0)
	assert_true(ready["conversion"]["coverage_complete"])
	assert_true(_has_code(ready["reasons"], "unsupported_statements_require_review"))
	assert_true(_has_code(ready["warnings"], "raw_code_required"))
	var process := _function_by_name(result, "_process")
	assert_eq(process["classification"], Preflight.CLASS_REVIEW_REQUIRED)
	assert_true(_has_code(process["reasons"], "function_annotations"))
	assert_true(_has_feature(result, "annotation", "annotation_preserved_in_base"))
	assert_true(_has_declaration(result, "variable", "speed"))
	assert_true(result["proposed_changes"]["would_adopt"].is_empty())
	assert_true(result["proposed_changes"]["would_require_review"].has("_ready"))
	assert_true(result["proposed_changes"]["would_require_review"].has("_process"))
	assert_false(result["proposed_changes"]["applied"])
	_free_fixture(fixture)


func test_repeated_analysis_is_deterministic() -> void:
	var fixture := _make_fixture(
		USER_ROOT + "deterministic.gd",
		"extends CharacterBody2D\n\n"
		+ "@export var speed: float = 100.0\n\n"
		+ "func _ready() -> void:\n"
		+ "\tprint(\"ready\")\n\n"
		+ "func _physics_process(delta):\n"
		+ "\tmove_and_slide()\n"
	)
	var first: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	var second: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_eq(JSON.stringify(first), JSON.stringify(second))
	assert_eq(first["status"], Preflight.STATUS_READY)
	_free_fixture(fixture)


func test_parse_error_blocks_functions() -> void:
	var script_path := USER_ROOT + "parse_error.gd"
	var fixture := _make_fixture(
		script_path,
		"extends CharacterBody2D\n\n"
		+ "func _physics_process(delta):\n"
		+ "\tmove_and_slide()\n"
	)
	_write_text(
		script_path,
		"extends CharacterBody2D\n\n"
		+ "func _physics_process(delta):\n"
		+ "\tprint(\"unterminated\n"
	)
	var result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_true(result["ok"])
	assert_eq(result["status"], Preflight.STATUS_BLOCKED)
	assert_false(result["analysis"]["parse_ok"])
	assert_true(_has_code(result["blockers"], "parse_error"))
	var physics := _function_by_name(result, "_physics_process")
	assert_eq(physics["classification"], Preflight.CLASS_BLOCKED)
	assert_true(_has_code(physics["reasons"], "parse_error"))
	assert_false(result["proposed_changes"]["applied"])
	assert_true(result["proposed_changes"]["would_adopt"].is_empty())
	_free_fixture(fixture)


func test_failure_paths_are_read_only_and_do_not_modify_state() -> void:
	var script_path := USER_ROOT + "failure_readonly.gd"
	var fixture := _make_fixture(
		script_path,
		"extends CharacterBody2D\n\n"
		+ "func _physics_process(delta):\n"
		+ "\tmove_and_slide()\n"
	)
	var target = fixture["target"]
	target.position = Vector2(12, 34)
	var block_script = fixture["block_script"]
	var generated_path := USER_ROOT + "failure_must_not_exist.gd"
	var preserved := PreservedCodeRegion.new("# failure keep", "", "", 0)
	var baseline := ManagedFunctionBaseline.new(
		"_flowblocks_on_physics_process",
		"hook:_flowblocks_on_physics_process",
		"func _flowblocks_on_physics_process():\n\tpass\n",
		"hash",
		0
	)
	var regions: Array[PreservedCodeRegion] = [preserved]
	var baselines: Array[ManagedFunctionBaseline] = [baseline]
	block_script.generated_script = "failure sentinel"
	block_script.generated_script_path = generated_path
	block_script.generated_base_script_path = USER_ROOT + "failure_base.gd"
	block_script.preserved_regions = regions
	block_script.managed_function_baselines = baselines
	var script_before = target.get_script()
	var children_before: int = target.get_child_count()
	var preserved_id := preserved.get_instance_id()
	var baseline_id := baseline.get_instance_id()

	_write_text(
		script_path,
		"extends CharacterBody2D\n\n"
		+ "func _physics_process(delta):\n"
		+ "\tprint(\"unterminated\n"
	)
	var parse_result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_true(parse_result["ok"])
	assert_true(parse_result["read_only"])
	assert_eq(parse_result["status"], Preflight.STATUS_BLOCKED)
	assert_false(parse_result["proposed_changes"]["applied"])
	assert_true(parse_result["proposed_changes"]["would_adopt"].is_empty())
	assert_eq(target.get_script(), script_before)
	assert_eq(target.position, Vector2(12, 34))
	assert_eq(target.get_child_count(), children_before)
	assert_eq(block_script.generated_script, "failure sentinel")
	assert_eq(block_script.generated_script_path, generated_path)
	assert_eq(block_script.preserved_regions.size(), 1)
	assert_eq(block_script.preserved_regions[0].get_instance_id(), preserved_id)
	assert_eq(block_script.managed_function_baselines.size(), 1)
	assert_eq(block_script.managed_function_baselines[0].get_instance_id(), baseline_id)
	assert_false(FileAccess.file_exists(generated_path))

	DirAccess.remove_absolute(ProjectSettings.globalize_path(script_path))
	var missing_result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_false(missing_result["ok"])
	assert_true(missing_result["read_only"])
	assert_eq(missing_result["status"], Preflight.STATUS_ERROR)
	assert_false(missing_result["proposed_changes"]["applied"])
	assert_true(missing_result["proposed_changes"]["would_adopt"].is_empty())
	assert_eq(target.get_script(), script_before)
	assert_eq(target.position, Vector2(12, 34))
	assert_eq(target.get_child_count(), children_before)
	assert_eq(block_script.generated_script, "failure sentinel")
	assert_eq(block_script.generated_script_path, generated_path)
	assert_eq(block_script.preserved_regions[0].get_instance_id(), preserved_id)
	assert_eq(block_script.managed_function_baselines[0].get_instance_id(), baseline_id)
	assert_false(FileAccess.file_exists(generated_path))
	_free_fixture(fixture)


func test_analysis_is_read_only_and_does_not_modify_block_script() -> void:
	var script_path := USER_ROOT + "readonly_script.gd"
	var fixture := _make_fixture(
		script_path,
		"extends CharacterBody2D\n\n"
		+ "@export var speed: float = 300.0\n\n"
		+ "func _physics_process(delta):\n"
		+ "\tmove_and_slide()\n"
	)
	var block_script = fixture["block_script"]
	var generated_path := USER_ROOT + "must_not_be_created.gd"
	var preserved := PreservedCodeRegion.new("# kept comment", "", "", 0)
	var baseline := ManagedFunctionBaseline.new(
		"_flowblocks_on_ready",
		"hook:_flowblocks_on_ready",
		"func _flowblocks_on_ready():\n\tpass\n",
		"hash",
		0
	)
	var variable := VariableDefinition.new("speed", TYPE_FLOAT)
	block_script.generated_script = "sentinel generated script"
	block_script.generated_script_path = generated_path
	block_script.generated_base_script_path = USER_ROOT + "base.gd"
	var regions: Array[PreservedCodeRegion] = [preserved]
	var baselines: Array[ManagedFunctionBaseline] = [baseline]
	var variables: Array[VariableDefinition] = [variable]
	block_script.preserved_regions = regions
	block_script.managed_function_baselines = baselines
	block_script.variables = variables
	var source_before := FileAccess.get_file_as_string(script_path)
	var script_before = fixture["target"].get_script()
	var tree_count_before: int = block_script.block_serialization_trees.size()
	var tree_ids_before: Array = []
	for tree in block_script.block_serialization_trees:
		tree_ids_before.append(tree.get_instance_id())
	var preserved_id := preserved.get_instance_id()
	var baseline_id := baseline.get_instance_id()
	var variable_id := variable.get_instance_id()
	assert_false(FileAccess.file_exists(generated_path))

	var result: Dictionary = Preflight.analyze(fixture["block_code"], SCENE_PATH)
	assert_true(result["ok"])
	assert_true(result["read_only"])
	assert_false(result["proposed_changes"]["applied"])
	assert_eq(FileAccess.get_file_as_string(script_path), source_before)
	assert_false(FileAccess.file_exists(generated_path))
	assert_eq(fixture["target"].get_script(), script_before)
	assert_eq(block_script.generated_script, "sentinel generated script")
	assert_eq(block_script.generated_script_path, generated_path)
	assert_eq(block_script.preserved_regions.size(), 1)
	assert_eq(block_script.preserved_regions[0].get_instance_id(), preserved_id)
	assert_eq(block_script.preserved_regions[0].source, "# kept comment")
	assert_eq(block_script.managed_function_baselines.size(), 1)
	assert_eq(block_script.managed_function_baselines[0].get_instance_id(), baseline_id)
	assert_eq(block_script.managed_function_baselines[0].function_name, "_flowblocks_on_ready")
	assert_eq(block_script.variables.size(), 1)
	assert_eq(block_script.variables[0].get_instance_id(), variable_id)
	assert_eq(block_script.block_serialization_trees.size(), tree_count_before)
	assert_eq(tree_ids_before.size(), tree_count_before)
	_free_fixture(fixture)
