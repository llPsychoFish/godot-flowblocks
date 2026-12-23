extends GutTest

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const ScriptGenerator = preload("res://addons/block_code/code_generation/script_generator.gd")
const ScriptGenerationContext = preload("res://addons/block_code/code_generation/script_generation_context.gd")
const ScriptGenerationResult = preload("res://addons/block_code/code_generation/script_generation_result.gd")
const Validator = preload("res://addons/block_code/script_coexistence/generated_script_validator.gd")
const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const Types = preload("res://addons/block_code/types/types.gd")


func _entry_definition(
	name: StringName, code_template: String, signal_name: String = ""
) -> BlockDefinition:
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


func _make_ast(entry: BlockDefinition, statements: Array = [], arguments: Dictionary = {}) -> BlockAST:
	var ast := BlockAST.new()
	ast.root = BlockAST.ASTNode.new()
	ast.root.data = entry
	ast.root.arguments = arguments
	for statement in statements:
		if statement is Dictionary:
			var child := BlockAST.ASTNode.new()
			child.data = _statement_definition(str(statement["code"]))
			child.arguments = statement.get("arguments", {})
			ast.root.children.append(child)
		else:
			var child := BlockAST.ASTNode.new()
			child.data = _statement_definition(str(statement))
			ast.root.children.append(child)
	return ast


func _print_ast(entry: BlockDefinition, text: String) -> BlockAST:
	return _make_ast(
		entry,
		[{"code": "print({text})", "arguments": {"text": text}}]
	)


func _ast_list(asts: Array) -> ASTList:
	var list := ASTList.new()
	for ast in asts:
		list.append(ast, Vector2.ZERO)
	return list


func _block_script():
	return BlockScriptSerialization.new("Node2D", [], [], "", 1)


func test_direct_lifecycle_uses_hooks_without_init_or_super() -> void:
	var ready_def := _entry_definition(&"ready", "func _ready():")
	var process_def := _entry_definition(&"process", "func _process(delta):")
	var physics_def := _entry_definition(&"physics_process", "func _physics_process(delta):")
	var list := _ast_list([
		_print_ast(ready_def, "Ready"),
		_print_ast(process_def, "Process"),
		_print_ast(physics_def, "Physics"),
	])
	var context := ScriptGenerationContext.new(
		"Node2D", false, [], {}, "res://scene.tscn::Player"
	)
	var result = ScriptGenerator.generate_coexistence_script(list, _block_script(), context)
	assert_true(not result.has_errors(), str(result.errors))
	assert_true(Identity.is_generated_source(result.source))
	var parsed: Dictionary = Identity.parse_header(result.source)
	assert_true(parsed["valid"])
	assert_true(parsed["body_hash_matches"])
	assert_true(parsed["header_hash_matches"])
	assert_true(result.source.contains("extends Node2D\n"))
	assert_false(result.source.contains("func _init("))
	assert_false(result.source.contains("super."))
	assert_false(result.source.contains("func _ready("))
	assert_false(result.source.contains("func _process("))
	assert_false(result.source.contains("func _physics_process("))
	assert_true(result.source.contains(
		"func _ready_blocks() -> void:\n"
		+ "\tif has_method(\"_flowblocks_on_ready\"):\n"
		+ "\t\tcall(\"_flowblocks_on_ready\")\n"
		+ "\tprint('Ready')\n"
	))
	assert_true(result.source.contains(
		"func _process_blocks(delta) -> void:\n"
		+ "\tif has_method(\"_flowblocks_on_process\"):\n"
		+ "\t\tcall(\"_flowblocks_on_process\", delta)\n"
		+ "\tprint('Process')\n"
	))
	assert_true(result.source.contains(
		"func _physics_process_blocks(delta) -> void:\n"
		+ "\tif has_method(\"_flowblocks_on_physics_process\"):\n"
		+ "\t\tcall(\"_flowblocks_on_physics_process\", delta)\n"
		+ "\tprint('Physics')\n"
	))
	assert_false(result.source.contains("func _flowblocks_on_ready()"))
	assert_false(result.source.contains("func _flowblocks_on_process("))
	assert_false(result.source.contains("func _flowblocks_on_physics_process("))
	assert_eq(result.lifecycle_wrappers, [])
	assert_eq(parsed["version"], Identity.FORMAT_VERSION)
	assert_eq(result.format_version, Identity.FORMAT_VERSION)


func test_base_super_calls_and_signal_connections() -> void:
	var ready_def := _entry_definition(&"ready", "func _ready():")
	var signal_def := _entry_definition(&"ping_entry", "func _on_ping(value):", "ping")
	var body_def := _entry_definition(&"body_entry", "func _on_body_entered(body):", "body_entered")
	var list := _ast_list([
		_print_ast(ready_def, "Ready"),
		_print_ast(signal_def, "Ping"),
		_print_ast(body_def, "Body"),
	])
	var context := ScriptGenerationContext.new(
		"res://user.gd",
		true,
		["_ready", "_flowblocks_on_ready", "_flowblocks_on_ping", "_flowblocks_on_body_entered"],
		{
			"ping": [{"name": "value", "type": "int"}],
			"body_entered": [{"name": "body", "type": "Node2D"}],
		},
		"res://scene.tscn::Player"
	)
	var result = ScriptGenerator.generate_coexistence_script(list, _block_script(), context)
	assert_true(not result.has_errors(), str(result.errors))
	assert_false(result.source.contains("func _init("))
	assert_true(result.source.contains("extends \"res://user.gd\"\n"))
	assert_false(result.source.contains("super."))
	assert_true(result.source.contains(
		"func _ready_blocks() -> void:\n"
		+ "\tif has_method(\"_flowblocks_on_ready\"):\n"
		+ "\t\tcall(\"_flowblocks_on_ready\")\n"
		+ "\tprint('Ready')\n"
	))
	assert_true(result.source.contains(
		"func _flowblocks_connect_signals() -> void:\n"
	))
	assert_true(result.source.contains(
		"func _body_entered_blocks(body: Node2D) -> void:\n\tif has_method(\"_flowblocks_on_body_entered\"):\n\t\tcall(\"_flowblocks_on_body_entered\", body)\n\tprint('Body')\n"
	))
	assert_true(result.source.contains(
		"func _ping_blocks(value: int) -> void:\n\tif has_method(\"_flowblocks_on_ping\"):\n\t\tcall(\"_flowblocks_on_ping\", value)\n\tprint('Ping')\n"
	))
	assert_true(result.source.contains(
		"if has_signal(\"body_entered\") and not is_connected(\"body_entered\", _body_entered_blocks):"
	))
	assert_true(result.source.contains(
		"connect(\"body_entered\", _body_entered_blocks)"
	))
	assert_true(result.source.contains(
		"if has_signal(\"ping\") and not is_connected(\"ping\", _ping_blocks):"
	))
	assert_true(result.source.contains("connect(\"ping\", _ping_blocks)"))
	assert_lt(
		result.source.find("has_signal(\"body_entered\")"),
		result.source.find("has_signal(\"ping\")")
	)


func test_multiple_entries_for_one_event_combine() -> void:
	var ready_def := _entry_definition(&"ready", "func _ready():")
	var ping_def := _entry_definition(&"ping_entry", "func _on_ping(value):", "ping")
	var list := _ast_list([
		_print_ast(ready_def, "First"),
		_print_ast(ready_def, "Second"),
		_print_ast(ping_def, "PingOne"),
		_print_ast(ping_def, "PingTwo"),
	])
	var context := ScriptGenerationContext.new(
		"Node2D", false, [], {"ping": [{"name": "value", "type": "int"}]}, "res://scene.tscn::Player"
	)
	var result = ScriptGenerator.generate_coexistence_script(list, _block_script(), context)
	assert_true(not result.has_errors(), str(result.errors))
	assert_eq(result.source.count("func _ready_blocks()"), 1)
	assert_eq(result.source.count("func _ping_blocks("), 1)
	assert_eq(result.source.count("connect(\"ping\""), 1)
	assert_lt(result.source.find("print('First')"), result.source.find("print('Second')"))
	assert_lt(result.source.find("print('PingOne')"), result.source.find("print('PingTwo')"))


func test_missing_signal_is_rejected_without_connection() -> void:
	var body_def := _entry_definition(&"body_entry", "func _on_body_entered(body):", "body_entered")
	var list := _ast_list([_print_ast(body_def, "Body")])
	var context := ScriptGenerationContext.new("CharacterBody2D", false, [], {}, "res://scene.tscn::Player")
	var result = ScriptGenerator.generate_coexistence_script(list, _block_script(), context)
	assert_true(result.has_errors())
	assert_true(result.source.is_empty())
	var has_missing := false
	for error in result.errors:
		if error is Dictionary and str(error.get("code", "")) == "missing_signal":
			has_missing = true
	assert_true(has_missing, str(result.errors))


func test_define_method_is_emitted_as_custom_method() -> void:
	var define_def := _entry_definition(&"define_method", "func {method_name}():")
	var ast := _make_ast(
		define_def,
		[{"code": "print({text})", "arguments": {"text": "Custom"}}],
		{"method_name": "custom_action"}
	)
	var result = ScriptGenerator.generate_coexistence_script(
		_ast_list([ast]),
		_block_script(),
		ScriptGenerationContext.new("Node2D", false, [], {}, "res://scene.tscn::Player")
	)
	assert_true(not result.has_errors(), str(result.errors))
	assert_true(result.source.contains("func custom_action():\n\tprint('Custom')\n"))


func test_validator_parse_and_semantic_errors() -> void:
	var valid: Dictionary = Validator.validate_source("extends Node\nfunc test():\n\tpass\n")
	assert_true(valid["ok"], str(valid["errors"]))

	var invalid: Dictionary = Validator.validate_source("extends Node\nfunc broken(:\n")
	assert_true(not invalid["ok"])
	var has_parse := false
	for error in invalid["errors"]:
		if str(error.get("category", "")) == "parse":
			has_parse = true
	assert_true(has_parse, str(invalid["errors"]))

	var missing_context := ScriptGenerationContext.new("", false, [], {}, "")
	var extends_errors: Array = Validator.validate_extends_target(missing_context)
	assert_true(not extends_errors.is_empty())
	assert_eq(extends_errors[0]["category"], "semantic_extends")

	var missing_path_context := ScriptGenerationContext.new(
		"res://does_not_exist_user_script.gd", true, [], {}, ""
	)
	var missing_path_errors: Array = Validator.validate_extends_target(missing_path_context)
	assert_true(not missing_path_errors.is_empty())
	assert_eq(missing_path_errors[0]["code"], "missing_extends_path")

	var signal_context := ScriptGenerationContext.new(
		"Node2D",
		false,
		["_ready"],
		{"ping": [{"name": "value", "type": "int"}]},
		"res://scene.tscn::Player"
	)
	var missing_signal: Array = Validator.validate_signal("missing", signal_context)
	assert_eq(missing_signal[0]["code"], "missing_signal")
	var wrong_arity: Array = Validator.validate_signal("ping", signal_context, 0)
	assert_eq(wrong_arity[0]["code"], "signal_arity_mismatch")
	var valid_signal: Array = Validator.validate_signal("ping", signal_context, 1)
	assert_true(valid_signal.is_empty())
	var invalid_super: Array = Validator.validate_super("_missing", signal_context)
	assert_eq(invalid_super[0]["code"], "invalid_super")
	var valid_super: Array = Validator.validate_super("_ready", signal_context)
	assert_true(valid_super.is_empty())

	var combined: Array = Validator.combine_errors([
		missing_signal,
		missing_signal.duplicate(true),
		wrong_arity,
	])
	assert_eq(combined.size(), 2)


func test_validator_rejects_invalid_super_call_in_source() -> void:
	var result := ScriptGenerationResult.new()
	result.source = (
		"extends Node\n"
		+ "func _ready() -> void:\n"
		+ "\tsuper._missing_method()\n"
	)
	result.extends_target = "Node"
	result.signal_hooks = {}
	var context := ScriptGenerationContext.new("Node", false, ["_ready"], {}, "")
	var validation: Dictionary = Validator.validate_result(result, context)
	assert_true(not validation["ok"])
	var has_super_error := false
	for error in validation["errors"]:
		if str(error.get("code", "")) == "invalid_super":
			has_super_error = true
	assert_true(has_super_error, str(validation["errors"]))


func test_generated_signal_connection_guards_reentry_delivery() -> void:
	var base_path := "user://m3c_generator_signal_base.gd"
	var generated_path := "user://m3c_generator_signal_generated.gd"
	for path in [base_path, generated_path]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var base_file := FileAccess.open(base_path, FileAccess.WRITE)
	base_file.store_string(
		(
			"extends Node\n"
			+ "signal ping(value: int)\n"
			+ "var hits: Array[int] = []\n\n"
			+ "func _flowblocks_on_ping(value: int) -> void:\n"
			+ "\thits.append(value + 100)\n"
		)
	)
	base_file.close()
	var ping_def := _entry_definition(&"ping_entry", "func _on_ping(value):", "ping")
	var context := ScriptGenerationContext.new(
		base_path,
		true,
		["_flowblocks_on_ping"],
		{"ping": [{"name": "value", "type": "int"}]},
		"res://scene.tscn::Ping"
	)
	var result = ScriptGenerator.generate_coexistence_script(
		_ast_list([_print_ast(ping_def, "Generated ping")]), _block_script(), context
	)
	assert_true(not result.has_errors(), str(result.errors))
	var generated_file := FileAccess.open(generated_path, FileAccess.WRITE)
	generated_file.store_string(result.source)
	generated_file.close()
	var generated_script = ResourceLoader.load(
		generated_path, "", ResourceLoader.CACHE_MODE_IGNORE
	)
	assert_not_null(generated_script)
	var node = generated_script.new()
	node.call("_flowblocks_connect_signals")
	node.call("_flowblocks_connect_signals")
	node.emit_signal("ping", 5)
	assert_eq(node.get("hits"), [105])
	assert_eq(node.get_signal_connection_list("ping").size(), 1)
	node.free()
	for path in [base_path, generated_path, base_path + ".uid", generated_path + ".uid"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func test_explicit_v1_generation_keeps_legacy_wrappers_and_super() -> void:
	var ready_def := _entry_definition(&"ready", "func _ready():")
	var list := _ast_list([_print_ast(ready_def, "Ready")])
	var context := ScriptGenerationContext.new(
		"res://user.gd", true, ["_ready", "_flowblocks_on_ready"], {}, "res://scene.tscn::Player"
	)
	var result = ScriptGenerator.generate_coexistence_script(
		list, _block_script(), context, 1
	)
	assert_true(not result.has_errors(), str(result.errors))
	var parsed: Dictionary = Identity.parse_header(result.source)
	assert_true(parsed["valid"])
	assert_eq(parsed["version"], 1)
	assert_eq(result.format_version, 1)
	assert_true(result.source.contains("super._ready()"))
	assert_true(result.source.contains("func _flowblocks_on_ready() -> void:\n\tsuper._flowblocks_on_ready()"))
	assert_eq(result.lifecycle_wrappers, ["_ready"])


func test_adopted_base_generation_auto_selects_v1() -> void:
	var ready_def := _entry_definition(&"ready", "func _ready():")
	var list := _ast_list([_print_ast(ready_def, "Ready")])
	var base_path := "user://generated/player_blocks_adopted_base.gd"
	var context := ScriptGenerationContext.new(
		base_path, true, ["_ready"], {}, "res://scene.tscn::Player"
	)
	var result = ScriptGenerator.generate_coexistence_script(list, _block_script(), context)
	assert_true(not result.has_errors(), str(result.errors))
	var parsed: Dictionary = Identity.parse_header(result.source)
	assert_eq(parsed["version"], 1)
	assert_true(result.source.contains("super._ready()"))
