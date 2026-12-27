extends GutTest

const Converter = preload("res://addons/block_code/script_sync/gdscript_to_block_converter.gd")
const BlocksCatalog = preload("res://addons/block_code/code_generation/blocks_catalog.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const BlockSerialization = preload("res://addons/block_code/serialization/block_serialization.gd")
const BlockScriptSerialization = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const BlockSerializationTree = preload("res://addons/block_code/serialization/block_serialization_tree.gd")
const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const RawCode = preload("res://addons/block_code/script_sync/raw_code.gd")
const Catalog = preload("res://addons/block_code/script_sync/block_template_catalog.gd")
const ValueBlockSerialization = preload("res://addons/block_code/serialization/value_block_serialization.gd")
const VariableDefinition = preload("res://addons/block_code/code_generation/variable_definition.gd")
const Matcher = preload("res://addons/block_code/script_sync/gdscript_block_matcher.gd")
const ScriptGenerationContext = preload("res://addons/block_code/code_generation/script_generation_context.gd")
const ScriptGenerator = preload("res://addons/block_code/code_generation/script_generator.gd")
const Validator = preload("res://addons/block_code/script_coexistence/generated_script_validator.gd")
const Types = preload("res://addons/block_code/types/types.gd")


func _mixed_body() -> String:
	return (
		"print(\"start\")\n"
		+ "# note\n"
		+ "\n"
		+ "var unused = 5\n"
		+ "if true:\n"
		+ "\tvar unused2 = 5\n"
		+ "print(\"end\")\n"
	)


class _MatchItemStub:
	var fixed_arguments: Dictionary = {}
	var bindings: Dictionary = {}


func test_convert_mixed_body_creates_ordered_nodes() -> void:
	var body := _mixed_body()
	var result: Converter.ConversionResult = Converter.convert(body, {"node_class": "CharacterBody2D"})
	assert_true(result.is_ok(), str(result.errors))
	assert_eq(result.nodes.size(), 5)
	var names: Array = []
	for node in result.nodes:
		names.append(str(node.data.name))
	assert_eq(names, ["print", "raw_code", "raw_code", "raw_code", "print"])
	assert_eq(result.nodes[1].raw_code, "# note\n\n")
	assert_eq(result.nodes[2].raw_code, "var unused = 5\n")
	assert_eq(result.nodes[3].raw_code, "if true:\n\tvar unused2 = 5\n")
	assert_eq(result.nodes[3].children.size(), 0)
	assert_eq(result.nodes[0].arguments.get("text"), "start")
	assert_eq(result.nodes[4].arguments.get("text"), "end")
	assert_true(result.ast.root.children.size() == 5)

	var match_result: Matcher.BodyMatchResult = Matcher.match_body(body, {"node_class": "CharacterBody2D"})
	assert_true(match_result.coverage.get("complete", false))


func test_convert_matched_compound_adds_child_nodes() -> void:
	var body := "if is_on_floor():\n\tprint(\"a\")\n"
	var result: Converter.ConversionResult = Converter.convert(body, {"node_class": "CharacterBody2D"})
	assert_true(result.is_ok(), str(result.errors))
	assert_eq(result.nodes.size(), 1)
	assert_eq(str(result.nodes[0].data.name), "if")
	assert_eq(result.nodes[0].children.size(), 1)
	assert_eq(str(result.nodes[0].children[0].data.name), "print")
	assert_eq(result.nodes[0].children[0].arguments.get("text"), "a")
	var condition = result.nodes[0].arguments.get("condition")
	assert_true(condition is BlockAST.ASTValueNode)
	assert_eq(str(condition.data.name), "characterbody2d_is_on_floor")


func test_convert_parser_error_returns_error_result() -> void:
	var body := "print(\"unterminated\n"
	var result: Converter.ConversionResult = Converter.convert(body)
	assert_false(result.is_ok())
	assert_true(result.nodes.is_empty())
	assert_null(result.ast)
	assert_true(result.errors.is_empty() == false)
	assert_eq(result.source, body)


func test_convert_then_generate_and_validate() -> void:
	var body := _mixed_body()
	var result: Converter.ConversionResult = Converter.convert(body, {"node_class": "CharacterBody2D"})
	assert_true(result.is_ok(), str(result.errors))
	var entry := BlockDefinition.new()
	entry.name = &"phase4d_ready"
	entry.type = Types.BlockType.ENTRY
	entry.code_template = "func _ready() -> void:\n"
	var ast := BlockAST.new()
	var root := BlockAST.ASTNode.new()
	root.data = entry
	root.children = result.nodes
	ast.root = root
	var ast_list := ASTList.new()
	ast_list.append(ast, Vector2.ZERO)
	var block_script := BlockScriptSerialization.new("Node2D", [], [], "", 1)
	var context := ScriptGenerationContext.new("Node2D", false, [], {}, "res://tests/scene.tscn::Task4D")
	var gen = ScriptGenerator.generate_coexistence_script(ast_list, block_script, context)
	assert_false(gen.has_errors(), str(gen.errors))
	var validation: Dictionary = Validator.validate_source(gen.source, context)
	assert_true(validation["ok"], str(validation["errors"]))
	assert_string_contains(gen.source, "print('start')")
	assert_string_contains(gen.source, "print('end')")
	assert_string_contains(gen.source, "var unused = 5")
	assert_string_contains(gen.source, "# note")
	assert_string_contains(gen.source, "if true:")


func test_conversion_survives_real_serialization_save_and_reload() -> void:
	var body := "if is_on_floor():\n\tprint(\"a\")\nvar x = 5\n"
	var result: Converter.ConversionResult = Converter.convert(body, {"node_class": "CharacterBody2D"})
	assert_true(result.is_ok(), str(result.errors))
	assert_eq(result.nodes.size(), 2)
	assert_eq(str(result.nodes[0].data.name), "if")
	assert_eq(result.nodes[0].children.size(), 1)
	assert_eq(str(result.nodes[0].children[0].data.name), "print")
	assert_true(RawCode.is_raw_code_definition(result.nodes[1].data))
	assert_eq(result.nodes[1].raw_code, "var x = 5\n")

	var ast_list := ASTList.new()
	var expected_positions := [Vector2(100, 200), Vector2(300, 200)]
	for index in range(result.nodes.size()):
		var ast := BlockAST.new()
		ast.root = result.nodes[index]
		ast_list.append(ast, expected_positions[index])

	var block_script := BlockScriptSerialization.new("Node2D", [], [], "", 1)
	block_script.update_from_ast_list(ast_list)
	assert_eq(block_script.block_serialization_trees.size(), 2)
	for index in range(2):
		assert_eq(block_script.block_serialization_trees[index].canvas_position, expected_positions[index], "Canvas position %d must be deterministic before save." % index)

	var path := "user://phase4d_serialization_test.tres"
	assert_eq(ResourceSaver.save(block_script, path), OK)
	var loaded: BlockScriptSerialization = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as BlockScriptSerialization
	assert_not_null(loaded)
	assert_eq(loaded.block_serialization_trees.size(), 2)

	var if_tree: BlockSerializationTree = loaded.block_serialization_trees[0]
	assert_eq(str(if_tree.root.name), "if")
	assert_eq(if_tree.canvas_position, expected_positions[0], "Reloaded canvas position must match the deterministic position.")
	assert_eq(if_tree.root.children.size(), 1, "The if block must keep its nested print child after reload.")
	var print_child: BlockSerialization = if_tree.root.children[0]
	assert_eq(str(print_child.name), "print")
	assert_eq(print_child.arguments.get("text"), "a", "The print argument must survive serialization reload.")
	var condition = if_tree.root.arguments.get("condition")
	assert_not_null(condition, "The condition value-block argument must survive serialization reload.")
	assert_true(condition is ValueBlockSerialization, "The condition argument must be a value block serialization.")
	assert_eq(str(condition.name), "characterbody2d_is_on_floor", "The value-block argument name must survive serialization reload.")

	var raw_tree: BlockSerializationTree = loaded.block_serialization_trees[1]
	assert_eq(str(raw_tree.root.name), "raw_code")
	assert_eq(raw_tree.canvas_position, expected_positions[1], "Reloaded raw block canvas position must match.")
	assert_eq(raw_tree.root.raw_code, "var x = 5\n", "Raw source text must survive serialization reload exactly.")
	assert_true(raw_tree.root.children.is_empty())

	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func test_convert_registered_variable_setter_converts_to_setter_block() -> void:
	BlocksCatalog.setup()
	var variable := VariableDefinition.new("score", TYPE_INT)
	var definitions := BlocksCatalog.get_variable_block_definitions([variable])
	var setter: BlockDefinition = null
	for definition in definitions:
		if str(definition.name) == "set_var_score":
			setter = definition
			break
	assert_not_null(setter, "The set_var_score variable setter definition must exist.")

	var body := "score = 1"
	var context := {
		"node_class": "Node2D",
		"managed_variables": {"score": TYPE_INT},
		"available_block_definitions": [setter],
	}
	var result: Converter.ConversionResult = Converter.convert(body, context)
	assert_true(result.is_ok(), str(result.errors))
	assert_eq(result.nodes.size(), 1, "A registered variable setter must convert to one block node.")
	assert_eq(str(result.nodes[0].data.name), "set_var_score", "The setter block name must be resolved from the available block definitions.")
	assert_eq(result.nodes[0].arguments.get("value"), 1, "The value argument must be bound to the setter block.")


func test_convert_unavailable_variable_falls_back_to_raw_code() -> void:
	var body := "score = 1"
	var result: Converter.ConversionResult = Converter.convert(body, {})
	assert_true(result.is_ok(), str(result.errors))
	assert_eq(result.nodes.size(), 1, "An unmanaged variable assignment must not be silently dropped.")
	assert_true(RawCode.is_raw_code_definition(result.nodes[0].data), "The unmanaged assignment must become a raw-code block.")
	assert_eq(result.nodes[0].raw_code, "score = 1", "The raw block must preserve the exact source text.")


func test_unresolved_value_block_definition_cannot_produce_successful_conversion() -> void:
	# A value template whose block definition cannot be resolved must not yield a value node.
	var null_node: BlockAST.ASTValueNode = Converter._value_node("nonexistent_template", {}, {})
	assert_null(null_node, "An unresolvable value template must produce a null value node.")

	# A binding whose nested value template cannot be resolved must propagate failure.
	var failing_binding := Catalog.Binding.new(
		"value",
		"",
		0,
		0,
		"",
		"nonexistent_template",
		{},
	)
	var failed_args := Converter._arguments_from_bindings({"value": failing_binding}, {}, {})
	assert_null(failed_args, "A failed value binding conversion must propagate as null, not silently drop the argument.")

	var item_binding := Catalog.Binding.new(
		"condition",
		"",
		0,
		0,
		"",
		"nonexistent_template",
		{},
	)
	var item := _MatchItemStub.new()
	item.bindings = {"condition": item_binding}
	var def := BlockDefinition.new()
	def.display_template = "{condition: BOOL}"
	var failed_item_args := Converter._arguments_from_result(
		item,
		def,
		{},
	)
	assert_null(failed_item_args, "A failed item argument conversion must propagate as null, not silently drop the argument.")


func test_conversion_one_function_scope_only() -> void:
	# The converter receives one function body only. All statements in the body
	# are converted in order; the converter does not split into multiple scopes.
	var body := (
		"print(\"first\")\n"
		+ "move_and_slide()\n"
		+ "print(\"second\")\n"
	)
	var result: Converter.ConversionResult = Converter.convert(body, {"node_class": "CharacterBody2D"})
	assert_true(result.is_ok(), str(result.errors))
	assert_eq(result.nodes.size(), 3)
	var names: Array = []
	for node in result.nodes:
		names.append(str(node.data.name))
	assert_eq(names, ["print", "characterbody2d_move_and_slide", "print"])
	assert_eq(result.nodes[0].arguments.get("text"), "first")
	assert_eq(result.nodes[2].arguments.get("text"), "second")
	assert_true(result.ast.root.children.size() == 3)


func test_conversion_move_with_keys_parenthesized_speed_keeps_keys_and_speed() -> void:
	var body := (
		"var dir = Vector2()\n"
		+ "dir.x += float(Input.is_key_pressed(OS.find_keycode_from_string(str(\"D\"))))\n"
		+ "dir.x -= float(Input.is_key_pressed(OS.find_keycode_from_string(str(\"A\"))))\n"
		+ "dir.y += float(Input.is_key_pressed(OS.find_keycode_from_string(str(\"S\"))))\n"
		+ "dir.y -= float(Input.is_key_pressed(OS.find_keycode_from_string(str(\"W\"))))\n"
		+ "dir = dir.normalized()\n"
		+ "velocity = dir*(Vector2(250.0, 75.0))\n"
		+ "move_and_slide()\n"
	)
	var result: Converter.ConversionResult = Converter.convert(body, {"node_class": "CharacterBody2D"})
	assert_true(result.is_ok(), str(result.errors))
	assert_eq(result.nodes.size(), 1, "The whole move-with-keys sequence must convert to one block.")
	var block = result.nodes[0]
	assert_eq(str(block.data.name), "characterbody2d_move", "The block must be the move-with-keys block.")
	assert_eq(block.arguments.get("up"), "W", "The up key must be kept.")
	assert_eq(block.arguments.get("down"), "S", "The down key must be kept.")
	assert_eq(block.arguments.get("left"), "A", "The left key must be kept.")
	assert_eq(block.arguments.get("right"), "D", "The right key must be kept.")
	var speed = block.arguments.get("speed")
	assert_not_null(speed, "The speed must be kept.")
	assert_true(speed is BlockAST.ASTValueNode, "The speed must be a vector value block.")
	assert_eq(str(speed.data.name), "vector2", "The speed must be a Vector2 value block.")
	assert_eq(speed.arguments.get("x"), 250.0, "The speed x component must be kept.")
	assert_eq(speed.arguments.get("y"), 75.0, "The speed y component must be kept.")


func test_conversion_order_preserved_across_mixed_statements() -> void:
	var body := (
		"print(\"one\")\n"
		+ "velocity.x = 200.0\n"
		+ "if true:\n\tprint(\"two\")\n"
		+ "move_and_slide()\n"
		+ "print(\"three\")\n"
	)
	var result: Converter.ConversionResult = Converter.convert(body, {"node_class": "CharacterBody2D"})
	assert_true(result.is_ok(), str(result.errors))
	assert_eq(result.nodes.size(), 5)
	var names: Array = []
	for node in result.nodes:
		names.append(str(node.data.name))
	assert_eq(names, ["print", "raw_code", "if", "characterbody2d_move_and_slide", "print"])
	assert_eq(result.nodes[0].arguments.get("text"), "one")
	assert_eq(result.nodes[4].arguments.get("text"), "three")
	assert_eq(result.nodes[2].children.size(), 1, "The if compound must keep its nested print child.")
	assert_eq(str(result.nodes[2].children[0].data.name), "print")


func test_conversion_serialization_round_trip_preserves_all_statement_types() -> void:
	var body := (
		"print(\"hello\")\n"
		+ "move_and_slide()\n"
		+ "velocity.x = 200.0\n"
		+ "if is_on_floor():\n\tprint(\"inside\")\n"
	)
	var result: Converter.ConversionResult = Converter.convert(body, {"node_class": "CharacterBody2D"})
	assert_true(result.is_ok(), str(result.errors))
	assert_eq(result.nodes.size(), 4)

	var ast_list := ASTList.new()
	var expected_positions := [
		Vector2(0, 0),
		Vector2(100, 0),
		Vector2(200, 0),
		Vector2(300, 0),
	]
	for index in range(result.nodes.size()):
		var ast := BlockAST.new()
		ast.root = result.nodes[index]
		ast_list.append(ast, expected_positions[index])

	var block_script := BlockScriptSerialization.new("Node2D", [], [], "", 1)
	block_script.update_from_ast_list(ast_list)
	assert_eq(block_script.block_serialization_trees.size(), 4)

	var path := "user://phase4d_serialization_regression_test.tres"
	assert_eq(ResourceSaver.save(block_script, path), OK)
	var loaded: BlockScriptSerialization = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as BlockScriptSerialization
	assert_not_null(loaded)
	assert_eq(loaded.block_serialization_trees.size(), 4)

	# print block
	assert_eq(str(loaded.block_serialization_trees[0].root.name), "print")
	assert_eq(loaded.block_serialization_trees[0].canvas_position, expected_positions[0])
	assert_eq(loaded.block_serialization_trees[0].root.arguments.get("text"), "hello")

	# move_and_slide block
	assert_eq(str(loaded.block_serialization_trees[1].root.name), "characterbody2d_move_and_slide")
	assert_eq(loaded.block_serialization_trees[1].canvas_position, expected_positions[1])

	# raw block
	assert_eq(str(loaded.block_serialization_trees[2].root.name), "raw_code")
	assert_eq(loaded.block_serialization_trees[2].root.raw_code, "velocity.x = 200.0\n")
	assert_eq(loaded.block_serialization_trees[2].canvas_position, expected_positions[2])

	# compound if block with nested print child
	assert_eq(str(loaded.block_serialization_trees[3].root.name), "if")
	assert_eq(loaded.block_serialization_trees[3].canvas_position, expected_positions[3])
	assert_eq(loaded.block_serialization_trees[3].root.children.size(), 1)
	var child := loaded.block_serialization_trees[3].root.children[0]
	assert_eq(str(child.name), "print")
	assert_eq(child.arguments.get("text"), "inside")
	assert_eq(str(loaded.block_serialization_trees[3].root.arguments.get("condition").name), "characterbody2d_is_on_floor")

	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func test_conversion_accepts_generated_parenthesized_visual_constructs() -> void:
	var context := {"node_class": "CharacterBody2D"}
	var if_body := "if (is_on_floor()):\n\tprint(\"inside\")\n"
	var if_result: Converter.ConversionResult = Converter.convert(if_body, context)
	assert_true(if_result.is_ok(), str(if_result.errors))
	assert_eq(if_result.nodes.size(), 1)
	assert_eq(str(if_result.nodes[0].data.name), "if")
	assert_eq(if_result.nodes[0].children.size(), 1)
	assert_eq(str(if_result.nodes[0].children[0].data.name), "print")
	var condition = if_result.nodes[0].arguments.get("condition")
	assert_true(condition is BlockAST.ASTValueNode)
	assert_eq(str(condition.data.name), "characterbody2d_is_on_floor")

	var while_body := "while (is_on_floor()):\n\tprint(\"loop\")\n"
	var while_result: Converter.ConversionResult = Converter.convert(while_body, context)
	assert_true(while_result.is_ok(), str(while_result.errors))
	assert_eq(while_result.nodes.size(), 1)
	assert_eq(str(while_result.nodes[0].data.name), "while")
	assert_eq(str(while_result.nodes[0].arguments.get("condition").data.name), "characterbody2d_is_on_floor")

	var nested_body := (
		"if ((is_on_floor()) or (not (Input.is_action_pressed('ui_accept')))):\n"
		+ "\tprint(\"blocked\")\n"
	)
	var nested_result: Converter.ConversionResult = Converter.convert(nested_body, context)
	assert_true(nested_result.is_ok(), str(nested_result.errors))
	assert_eq(nested_result.nodes.size(), 1)
	assert_eq(str(nested_result.nodes[0].data.name), "if")
	var nested_condition = nested_result.nodes[0].arguments.get("condition")
	assert_true(nested_condition is BlockAST.ASTValueNode)
	assert_eq(str(nested_condition.data.name), "or")
	var bool1 = nested_condition.arguments.get("bool1")
	var bool2 = nested_condition.arguments.get("bool2")
	assert_true(bool1 is BlockAST.ASTValueNode)
	assert_true(bool2 is BlockAST.ASTValueNode)
	assert_eq(str(bool1.data.name), "characterbody2d_is_on_floor")
	assert_eq(str(bool2.data.name), "not")
	var input_action = bool2.arguments.get("bool")
	assert_true(input_action is BlockAST.ASTValueNode)
	assert_eq(str(input_action.data.name), "is_input_actioned")
	assert_eq(input_action.arguments.get("action"), "pressed")
	assert_eq(input_action.arguments.get("action_name"), "ui_accept")

	var for_body := "for __i_1 in 3:\n\tprint(\"tick\")\n"
	var for_result: Converter.ConversionResult = Converter.convert(for_body, context)
	assert_true(for_result.is_ok(), str(for_result.errors))
	assert_eq(for_result.nodes.size(), 1)
	assert_eq(str(for_result.nodes[0].data.name), "for")
	assert_eq(for_result.nodes[0].arguments.get("number"), 3)
	assert_eq(for_result.nodes[0].children.size(), 1)
	assert_eq(str(for_result.nodes[0].children[0].data.name), "print")


func test_conversion_keeps_unsupported_parenthesized_expression_raw() -> void:
	var body := "if ((get_global_mouse_position()) == 1.0):\n\tprint(\"cmp\")\n"
	var result: Converter.ConversionResult = Converter.convert(body, {
		"node_class": "CharacterBody2D",
	})
	assert_true(result.is_ok(), str(result.errors))
	assert_eq(result.nodes.size(), 1)
	assert_true(RawCode.is_raw_code_definition(result.nodes[0].data))
	assert_eq(result.nodes[0].raw_code, body)
