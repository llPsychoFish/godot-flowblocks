extends GutTest

const RawCode = preload("res://addons/block_code/script_sync/raw_code.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const BlockSerialization = preload("res://addons/block_code/serialization/block_serialization.gd")
const BlockSerializationTree = preload("res://addons/block_code/serialization/block_serialization_tree.gd")
const BlockScriptSerialization = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const Types = preload("res://addons/block_code/types/types.gd")


func test_raw_code_definition_is_identifiable_and_not_in_picker() -> void:
	var definition = RawCode.get_definition()
	assert_eq(str(definition.name), "raw_code")
	assert_eq(definition.type, Types.BlockType.STATEMENT)
	assert_true(RawCode.is_raw_code_definition(definition))
	var block_script = BlockScriptSerialization.new("Node2D", [], [], "", 1)
	block_script.initialize()
	var names: Array = []
	for available in block_script.get_available_blocks():
		names.append(str(available.name))
	assert_false(names.has("raw_code"))
	var looked_up = block_script.get_block_definition("raw_code", {})
	assert_not_null(looked_up)
	assert_eq(str(looked_up.name), "raw_code")


func test_raw_ast_keeps_relative_indentation_and_is_not_rewritten() -> void:
	var source := "var __a = 1\n\n\tif __a:\n\t\tprint(__a)\n   \nvar b = 2"
	var ast := BlockAST.new()
	ast.root = BlockAST.ASTNode.new()
	ast.root.data = RawCode.get_definition()
	ast.root.raw_code = source
	var code := ast.get_code()
	assert_eq(code, source + "\n")
	assert_false(code.contains("__a_1"))
	assert_true(code.contains("\n\n\tif __a:"))
	assert_true(code.contains("\n   \n"))


func test_raw_ast_preserves_terminal_newlines_and_blank_lines() -> void:
	var ast := BlockAST.new()
	ast.root = BlockAST.ASTNode.new()
	ast.root.data = RawCode.get_definition()
	for source in ["line1\n", "# note\n\n", "\n", "line1\r\n"]:
		ast.root.raw_code = source
		assert_eq(ast.root.get_code(0), source, source.c_escape())
	ast.root.raw_code = "# note\n\n"
	assert_eq(ast.root.get_code(1), "\t# note\n\n")
	ast.root.raw_code = "\n"
	assert_eq(ast.root.get_code(1), "\n")


func test_raw_indent_preserves_exact_line_endings() -> void:
	var source := "a = 1\r\n\tb = 2\rc = 3"
	var indented := RawCode.indent_source(source, 1)
	assert_eq(indented, "\ta = 1\r\n\t\tb = 2\r\tc = 3")
	assert_false(RawCode.indent_source("", 2) != "")


func test_raw_serialization_round_trip_keeps_source_exact() -> void:
	var block_script = BlockScriptSerialization.new("Node2D", [], [], "", 1)
	var raw_serialization := BlockSerialization.new(RawCode.RAW_CODE_BLOCK_NAME)
	raw_serialization.raw_code = "line1\r\nline2\rline3\n\tindented"
	var trees: Array[BlockSerializationTree] = [
		BlockSerializationTree.new(raw_serialization, Vector2(10, 20))
	]
	block_script.block_serialization_trees = trees
	var ast_list = block_script.generate_ast_list()
	assert_eq(ast_list.array.size(), 1)
	var root = ast_list.array[0].ast.root
	assert_true(RawCode.is_raw_code_definition(root.data))
	assert_eq(root.raw_code, raw_serialization.raw_code)
	assert_true(root.arguments.is_empty())
	assert_true(root.children.is_empty())

	block_script.update_from_ast_list(ast_list)
	var restored: BlockSerialization = block_script.block_serialization_trees[0].root
	assert_eq(str(restored.name), "raw_code")
	assert_eq(restored.raw_code, raw_serialization.raw_code)
	assert_true(restored.arguments.is_empty())
	assert_true(restored.children.is_empty())


func test_raw_workspace_block_is_read_only_and_duplicates_source() -> void:
	var block_script = BlockScriptSerialization.new("Node2D", [], [], "", 1)
	var definition = block_script.get_block_definition("raw_code", {})
	var raw_block = block_script.instantiate_block(definition)
	assert_not_null(raw_block)
	assert_true(raw_block.has_method("set_raw_code"))
	raw_block.raw_code = "var __kept = 1\nprint(__kept)"
	assert_eq(raw_block.get_parameter_values(), {})
	raw_block.set_parameter_values({"ignored": "value"})
	assert_eq(raw_block.raw_code, "var __kept = 1\nprint(__kept)")

	var duplicate = block_script.instantiate_block(definition)
	raw_block._copy_block_data_to(duplicate)
	assert_eq(duplicate.raw_code, raw_block.raw_code)
	assert_eq(duplicate.get_parameter_values(), {})
	raw_block.free()
	duplicate.free()
