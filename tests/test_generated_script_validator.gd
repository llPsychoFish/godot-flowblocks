extends GutTest

const Validator = preload("res://addons/block_code/script_coexistence/generated_script_validator.gd")
const ScriptGenerationContext = preload("res://addons/block_code/code_generation/script_generation_context.gd")
const ScriptGenerationResult = preload("res://addons/block_code/code_generation/script_generation_result.gd")
const TEST_ROOT := "user://m3d_validator_tests/"


func before_each() -> void:
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(TEST_ROOT))


func after_each() -> void:
	_remove_tree(TEST_ROOT)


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


func _assert_parse_error(validation: Dictionary, label: String) -> void:
	assert_false(bool(validation.get("ok", false)), label)
	var has_parse := false
	for error in validation.get("errors", []):
		if not (error is Dictionary):
			continue
		if str(error.get("category", "")) == "parse":
			has_parse = true
			assert_eq(str(error.get("severity", "")), "error", label)
			assert_eq(str(error.get("phase", "")), "parse", label)
			assert_false(str(error.get("message", "")).is_empty(), label)
	assert_true(has_parse, "%s: %s" % [label, str(validation.get("errors", []))])


func _context() -> ScriptGenerationContext:
	return ScriptGenerationContext.new(
		"Node2D", false, [], {}, "res://tests/test_scene.tscn::Player"
	)


func test_parse_validation_matrix_rejects_invalid_code() -> void:
	var context := _context()
	var valid: Dictionary = Validator.validate_source(
		"extends Node2D\n\nfunc test() -> void:\n\tpass\n", context
	)
	assert_true(valid["ok"], str(valid["errors"]))

	_assert_parse_error(
		Validator.validate_source(
			"extends Node\nfunc _ready():\n\tprint(\"unterminated\n", context
		),
		"syntax error"
	)
	_assert_parse_error(
		Validator.validate_source(
			"extends Node\nfunc _ready():\n\tunknown_identifier = 3\n", context
		),
		"unknown identifier"
	)
	_assert_parse_error(
		Validator.validate_source(
			"extends Node\nfunc _ready():\n\tno_such_method()\n", context
		),
		"unknown method"
	)
	_assert_parse_error(
		Validator.validate_source(
			"extends \"%smissing_extends.gd\"\n" % TEST_ROOT, context
		),
		"missing extends target"
	)

	var cycle_a := TEST_ROOT + "cycle_a.gd"
	var cycle_b := TEST_ROOT + "cycle_b.gd"
	_write_text(cycle_a, "extends \"%s\"\n" % cycle_b)
	_write_text(cycle_b, "extends \"%s\"\n" % cycle_a)
	_assert_parse_error(
		Validator.validate_source("extends \"%s\"\n" % cycle_a, context),
		"cyclic extends"
	)
	_assert_parse_error(
		Validator.validate_source(
			"extends Node\nvar value: int = \"string\"\n",
			context
		),
		"invalid static type"
	)
	_assert_parse_error(
		Validator.validate_source(
			(
				"extends CharacterBody2D\n"
				+ "func _init():\n"
				+ "\tbody_entered.connect(_on_body)\n"
				+ "func _on_body(_body):\n"
				+ "\tpass\n"
			),
			context
		),
		"direct missing signal access"
	)


func test_valid_script_passes_validation_after_reload_ok() -> void:
    # Regression test: a script that reloads successfully must be accepted
    # as valid. The former condition (reload_error != OK or not
    # can_instantiate()) incorrectly rejected valid generated scripts in the
    # editor environment when can_instantiate() returned false even though
    # reload() returned OK. Only reload_error is now checked.
	var context := ScriptGenerationContext.new(
		"CharacterBody2D", false, [], {}, "res://tests/test_scene.tscn::Player"
	)
	var source := (
		"extends CharacterBody2D\n\n"
		+ "func _physics_process(delta) -> void:\n"
		+ "\tpass\n"
	)
	var valid: Dictionary = Validator.validate_source(source, context)
	assert_true(valid["ok"], str(valid["errors"]))
	assert_eq(valid["error_code"], OK)


func test_semantic_validation_rejects_invalid_extends_and_arity() -> void:
	var invalid_class := ScriptGenerationContext.new(
		"NoSuchNativeClass", false, [], {}, "res://tests/test_scene.tscn::Player"
	)
	var invalid_class_errors: Array = Validator.validate_extends_target(invalid_class)
	assert_true(not invalid_class_errors.is_empty())
	assert_eq(invalid_class_errors[0]["code"], "invalid_extends_target")
	assert_eq(invalid_class_errors[0]["category"], "semantic_extends")

	var valid_class_errors: Array = Validator.validate_extends_target(_context())
	assert_true(valid_class_errors.is_empty(), str(valid_class_errors))

	var missing_path_context := ScriptGenerationContext.new(
		TEST_ROOT + "missing_user.gd", true, [], {}, "res://tests/test_scene.tscn::Player"
	)
	var missing_path_errors: Array = Validator.validate_extends_target(missing_path_context)
	assert_eq(missing_path_errors[0]["code"], "missing_extends_path")

	var user_path := TEST_ROOT + "user.gd"
	_write_text(user_path, "extends Node2D\n")
	var valid_path_context := ScriptGenerationContext.new(
		user_path, true, [], {}, "res://tests/test_scene.tscn::Player"
	)
	var valid_path_errors: Array = Validator.validate_extends_target(valid_path_context)
	assert_true(valid_path_errors.is_empty(), str(valid_path_errors))

	var signal_context := ScriptGenerationContext.new(
		"Node",
		false,
		["_ready"],
		{"ping": [{"name": "value", "type": "int"}]},
		"res://tests/test_scene.tscn::Ping"
	)
	var result := ScriptGenerationResult.new()
	result.extends_target = "Node"
	result.signal_hooks = {"ping": [{"name": "value", "type": "int"}]}
	result.source = (
		"extends Node\n\n"
		+ "signal ping(value: int)\n\n"
		+ "func _flowblocks_on_ping() -> void:\n"
		+ "\tpass\n"
	)
	var wrong_arity: Dictionary = Validator.validate_result(result, signal_context)
	assert_true(not wrong_arity["ok"])
	var has_arity_error := false
	for error in wrong_arity["errors"]:
		if str(error.get("code", "")) == "signal_arity_mismatch":
			has_arity_error = true
			assert_eq(str(error.get("category", "")), "semantic_arity")
			assert_eq(str(error.get("phase", "")), "semantic")
	assert_true(has_arity_error, str(wrong_arity["errors"]))

	result.source = (
		"extends Node\n\n"
		+ "signal ping(value: int)\n\n"
		+ "func _flowblocks_on_ping(value: int) -> void:\n"
		+ "\tpass\n"
	)
	var matching_arity: Dictionary = Validator.validate_result(result, signal_context)
	assert_true(matching_arity["ok"], str(matching_arity["errors"]))

	result.source = "extends Node\n\nsignal ping(value: int)\n"
	var missing_hook: Dictionary = Validator.validate_result(result, signal_context)
	var has_missing_hook := false
	for error in missing_hook["errors"]:
		if str(error.get("code", "")) == "missing_signal_hook":
			has_missing_hook = true
	assert_true(has_missing_hook, str(missing_hook["errors"]))

	var invalid_result := ScriptGenerationResult.new()
	invalid_result.extends_target = "NoSuchNativeClass"
	invalid_result.source = "extends NoSuchNativeClass\n"
	var invalid_result_validation: Dictionary = Validator.validate_result(
		invalid_result, invalid_class
	)
	var has_invalid_extends := false
	for error in invalid_result_validation["errors"]:
		if str(error.get("code", "")) == "invalid_extends_target":
			has_invalid_extends = true
	assert_true(has_invalid_extends, str(invalid_result_validation["errors"]))


func test_super_validation_ignores_comments_and_string_literals() -> void:
	var base_path := TEST_ROOT + "super_base.gd"
	_write_text(base_path, "extends Node\n\nfunc _ready() -> void:\n\tpass\n")
	var context := ScriptGenerationContext.new(
		base_path, true, ["_ready"], {}, "res://tests/test_scene.tscn::Player"
	)
	var result := ScriptGenerationResult.new()
	result.extends_target = base_path
	result.signal_hooks = {}
	result.source = (
		("extends \"%s\"\n\n" % base_path)
		+ "func _ready() -> void:\n"
		+ "\t# super._comment_missing()\n"
		+ "\tvar double_quoted: String = \"super._double_missing()\"\n"
		+ "\tvar single_quoted: String = 'super._single_missing()'\n"
		+ "\tvar triple_quoted: String = \"\"\"super._triple_missing()\"\"\"\n"
		+ "\tvar escaped_quote: String = \"before \\\" super._escaped_missing()\"\n"
		+ "\tsuper._ready()\n"
	)
	var valid: Dictionary = Validator.validate_result(result, context)
	assert_true(valid["ok"], str(valid["errors"]))

	result.source += "\nfunc _process(_delta) -> void:\n\tsuper._process_missing()\n"
	var invalid: Dictionary = Validator.validate_result(result, context)
	assert_true(not invalid["ok"])
	var has_super_error := false
	for error in invalid["errors"]:
		if str(error.get("code", "")) == "invalid_super":
			has_super_error = true
			assert_eq(str(error.get("symbol", "")), "_process_missing")
			assert_eq(str(error.get("category", "")), "semantic_super")
	assert_true(has_super_error, str(invalid["errors"]))
