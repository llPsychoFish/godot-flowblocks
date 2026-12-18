extends GutTest

const Converter = preload("res://addons/block_code/script_sync/gdscript_to_block_converter.gd")
const BlocksCatalog = preload("res://addons/block_code/code_generation/blocks_catalog.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const BlockScriptSerialization = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const BlockSerialization = preload("res://addons/block_code/serialization/block_serialization.gd")
const BlockSerializationTree = preload("res://addons/block_code/serialization/block_serialization_tree.gd")
const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const RawCode = preload("res://addons/block_code/script_sync/raw_code.gd")
const Matcher = preload("res://addons/block_code/script_sync/gdscript_block_matcher.gd")
const ScriptGenerationContext = preload("res://addons/block_code/code_generation/script_generation_context.gd")
const ScriptGenerator = preload("res://addons/block_code/code_generation/script_generator.gd")
const Types = preload("res://addons/block_code/types/types.gd")
const Validator = preload("res://addons/block_code/script_coexistence/generated_script_validator.gd")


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


func test_raw_nodes_survive_serialization_save_and_reload() -> void:
	var body := _mixed_body()
	var result: Converter.ConversionResult = Converter.convert(body, {"node_class": "CharacterBody2D"})
	assert_true(result.is_ok(), str(result.errors))
	var trees: Array[BlockSerializationTree] = []
	for node in result.nodes:
		if RawCode.is_raw_code_definition(node.data):
			var raw := BlockSerialization.new(RawCode.RAW_CODE_BLOCK_NAME)
			raw.raw_code = node.raw_code
			trees.append(BlockSerializationTree.new(raw, Vector2.ZERO))
		else:
			var block := BlockSerialization.new(node.data.name)
			for argument in node.arguments:
				block.arguments[argument] = node.arguments[argument]
			trees.append(BlockSerializationTree.new(block, Vector2.ZERO))
	var block_script := BlockScriptSerialization.new("Node2D", trees, [], "", 1)
	var path := "user://phase4d_conversion_test.tres"
	assert_eq(ResourceSaver.save(block_script, path), OK)
	var loaded = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_not_null(loaded)
	assert_eq(loaded.block_serialization_trees.size(), trees.size())
	var found_velocity := false
	for tree in loaded.block_serialization_trees:
		if str(tree.root.name) == "raw_code" and str(tree.root.raw_code).contains("var unused = 5"):
			found_velocity = true
	assert_true(found_velocity)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
