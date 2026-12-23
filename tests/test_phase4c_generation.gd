extends GutTest

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Validator = preload("res://addons/block_code/script_coexistence/generated_script_validator.gd")
const ScriptGenerator = preload("res://addons/block_code/code_generation/script_generator.gd")
const ScriptGenerationContext = preload("res://addons/block_code/code_generation/script_generation_context.gd")
const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const BlockScriptSerialization = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const BlockSerialization = preload("res://addons/block_code/serialization/block_serialization.gd")
const BlockSerializationTree = preload("res://addons/block_code/serialization/block_serialization_tree.gd")
const PreservedCodeRegion = preload("res://addons/block_code/script_sync/preserved_code_region.gd")
const RawCode = preload("res://addons/block_code/script_sync/raw_code.gd")
const Layout = preload("res://addons/block_code/script_sync/script_section_layout.gd")
const Splitter = preload("res://addons/block_code/script_sync/managed_function_splitter.gd")
const Types = preload("res://addons/block_code/types/types.gd")
const VariableDefinition = preload("res://addons/block_code/code_generation/variable_definition.gd")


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


func _make_ast(entry: BlockDefinition, statements: Array = [], arguments: Dictionary = {}) -> BlockAST:
	var ast := BlockAST.new()
	ast.root = BlockAST.ASTNode.new()
	ast.root.data = entry
	ast.root.arguments = arguments
	for statement in statements:
		var child := BlockAST.ASTNode.new()
		child.data = _statement_definition(str(statement["code"]))
		child.arguments = statement.get("arguments", {})
		ast.root.children.append(child)
	return ast


func _print_ast(entry: BlockDefinition, text: String) -> BlockAST:
	return _make_ast(entry, [{"code": "print({text})", "arguments": {"text": text}}])


func _ast_list(asts: Array) -> ASTList:
	var list := ASTList.new()
	for ast in asts:
		list.append(ast, Vector2.ZERO)
	return list


func _block_script() -> BlockScriptSerialization:
	return BlockScriptSerialization.new("Node2D", [], [], "", 1)


func test_golden_generator_output_without_raw_or_preserved_is_identical() -> void:
	var block_script := _block_script()
	block_script.variables = [
		VariableDefinition.new("a", TYPE_INT),
		VariableDefinition.new("b", TYPE_FLOAT),
	]
	var ready_def := _entry_definition(&"ready", "func _ready():")
	var process_def := _entry_definition(&"process", "func _process(delta):")
	var ping_def := _entry_definition(&"ping_entry", "func _on_ping():", "ping")
	var define_def := _entry_definition(&"define_method", "func {method_name}():")
	var custom_ast := _make_ast(
		define_def,
		[{"code": "print({text})", "arguments": {"text": "Custom"}}],
		{"method_name": "custom_action"}
	)
	var list := _ast_list([
		_print_ast(ready_def, "Ready"),
		_print_ast(process_def, "Process"),
		_print_ast(ping_def, "Ping"),
		custom_ast,
	])
	var context := ScriptGenerationContext.new(
		"Node2D", false, [], {"ping": []}, "res://scene.tscn::Golden"
	)
	var result = ScriptGenerator.generate_coexistence_script(list, block_script, context)
	assert_true(not result.has_errors(), str(result.errors))
	var expected_body := (
		"extends Node2D\n\n"
		+ "var a: int\n"
		+ "var b: float\n\n"
		+ "func _ready_blocks() -> void:\n"
		+ "\tif has_method(\"_flowblocks_on_ready\"):\n"
		+ "\t\tcall(\"_flowblocks_on_ready\")\n"
		+ "\tprint('Ready')\n\n"
		+ "func _process_blocks(delta) -> void:\n"
		+ "\tif has_method(\"_flowblocks_on_process\"):\n"
		+ "\t\tcall(\"_flowblocks_on_process\", delta)\n"
		+ "\tprint('Process')\n\n"
		+ "func _flowblocks_connect_signals() -> void:\n"
		+ "\tif has_signal(\"ping\") and not is_connected(\"ping\", _ping_blocks):\n"
		+ "\t\tconnect(\"ping\", _ping_blocks)\n\n"
		+ "func _ping_blocks() -> void:\n"
		+ "\tif has_method(\"_flowblocks_on_ping\"):\n"
		+ "\t\tcall(\"_flowblocks_on_ping\")\n"
		+ "\tprint('Ping')\n\n"
		+ "func custom_action():\n"
		+ "\tprint('Custom')\n\n"
	)
	assert_eq(result.body, expected_body)
	assert_eq(result.source, Identity.make_source(expected_body, context.source_id))
	var parsed: Dictionary = Identity.parse_header(result.source)
	assert_true(parsed["valid"])
	assert_true(parsed["header_hash_matches"])
	assert_true(parsed["body_hash_matches"])


func test_raw_block_generation_preserves_indentation_and_is_opaque() -> void:
	var block_script := _block_script()
	var ready_def := _entry_definition(&"ready", "func _ready():")
	var ast := _make_ast(ready_def)
	var raw_node := BlockAST.ASTNode.new()
	raw_node.data = RawCode.get_definition()
	raw_node.raw_code = "var a = 1\nvar __name = \"kept\"\n\nif a > 0:\n\tprint(__name)\n   \nprint(a)"
	ast.root.children.append(raw_node)
	var context := ScriptGenerationContext.new(
		"Node2D", false, [], {}, "res://scene.tscn::Raw"
	)
	var result = ScriptGenerator.generate_coexistence_script(_ast_list([ast]), block_script, context)
	assert_true(not result.has_errors(), str(result.errors))
	assert_false(result.source.contains("__name_1"))
	assert_true(result.source.contains(
		"func _ready_blocks() -> void:\n"
		+ "\tif has_method(\"_flowblocks_on_ready\"):\n"
		+ "\t\tcall(\"_flowblocks_on_ready\")\n"
		+ "\tvar a = 1\n\tvar __name = \"kept\"\n\n\tif a > 0:\n\t\tprint(__name)\n\t   \n\tprint(a)\n"
	))
	var validation: Dictionary = Validator.validate_source(result.source, context)
	assert_true(validation["ok"], str(validation["errors"]))


func test_raw_generation_preserves_crlf_content_and_generated_file_uses_lf() -> void:
	var block_script := _block_script()
	var ready_def := _entry_definition(&"ready", "func _ready():")
	var ast := _make_ast(ready_def)
	var raw_node := BlockAST.ASTNode.new()
	raw_node.data = RawCode.get_definition()
	raw_node.raw_code = "var a = 1\r\n\r\nvar b = 2\rif a > 0:\r\tprint(b)"
	ast.root.children.append(raw_node)
	var context := ScriptGenerationContext.new(
		"Node2D", false, [], {}, "res://scene.tscn::RawCRLF"
	)
	var result = ScriptGenerator.generate_coexistence_script(_ast_list([ast]), block_script, context)
	assert_true(not result.has_errors(), str(result.errors))
	assert_false(result.source.contains("\r"))
	assert_true(result.source.contains(
		"func _ready_blocks() -> void:\n"
		+ "\tif has_method(\"_flowblocks_on_ready\"):\n"
		+ "\t\tcall(\"_flowblocks_on_ready\")\n"
		+ "\tvar a = 1\n\n\tvar b = 2\n\tif a > 0:\n\t\tprint(b)\n"
	))
	var validation: Dictionary = Validator.validate_source(result.source, context)
	assert_true(validation["ok"], str(validation["errors"]))


func _fixture_body() -> String:
	return (
		"extends Node2D\n\n"
		+ "# top-level note before custom data\n\n"
		+ "var custom_health = 100\n\n"
		+ "# custom helper comment\n"
		+ "func custom_helper() -> void:\n"
		+ "\tvar message = \"keep this text\"\n\n"
		+ "\tprint(message)\n\n"
		+ "func _ready_blocks() -> void:\n"
		+ "\tif has_method(\"_flowblocks_on_ready\"):\n"
		+ "\t\tcall(\"_flowblocks_on_ready\")\n\n"
		+ "# comment between hook and helper\n"
		+ "func helper_between() -> void:\n"
		+ "\tprint(\"between\")\n\n"
		+ "func _flowblocks_on_ready() -> void:\n"
		+ "\tprint('Ready')\n\n"
		+ "# trailing custom comment\n"
	)


func _preserved_regions_from_fixture(source_id: String) -> Array[PreservedCodeRegion]:
	var fixture_source := Identity.make_source(_fixture_body(), source_id)
	var split := Splitter.split(fixture_source, {
		"managed_hook_names": ["_ready_blocks", "_flowblocks_on_ready"],
	})
	assert_eq(split["errors"].size(), 0, str(split["errors"]))
	var regions: Array[PreservedCodeRegion] = []
	for region in split["unmanaged_regions"]:
		var region_source := str(region["raw_text"])
		region_source = Layout.remove_one_terminal_line_ending(region_source)
		regions.append(PreservedCodeRegion.new(
			region_source,
			str(region["previous_section_id"]),
			str(region["next_section_id"]),
			int(region["order"])
		))
	return regions


func _assert_preserved_order(source: String, regions: Array[PreservedCodeRegion]) -> void:
	for region in regions:
		assert_true(source.contains(region.source), region.source)
	assert_lt(source.find("extends Node2D"), source.find("# top-level note before custom data"))
	assert_lt(source.find("# top-level note before custom data"), source.find("var custom_health = 100"))
	assert_lt(source.find("var custom_health = 100"), source.find("# custom helper comment"))
	assert_lt(source.find("# custom helper comment"), source.find("func custom_helper() -> void:"))
	assert_lt(source.find("func custom_helper() -> void:"), source.find("func _ready_blocks() -> void:"))
	assert_lt(source.find("func _ready_blocks() -> void:"), source.find("# comment between hook and helper"))
	assert_lt(source.find("# comment between hook and helper"), source.find("func helper_between() -> void:"))
	assert_lt(source.find("func helper_between() -> void:"), source.find("# trailing custom comment"))
	assert_false(source.contains("\n\n\n"))


func test_preserved_regions_integration_with_visual_edit_validation_and_reload() -> void:
	var source_id := "res://tests/test_scene.tscn::Player"
	var regions := _preserved_regions_from_fixture(source_id)
	assert_eq(regions.size(), 3)
	assert_eq(regions[0].source, (
		"# top-level note before custom data\n\n"
		+ "var custom_health = 100\n\n"
		+ "# custom helper comment\n"
		+ "func custom_helper() -> void:\n"
		+ "\tvar message = \"keep this text\"\n\n"
		+ "\tprint(message)"
	))
	assert_eq(regions[1].source, (
		"# comment between hook and helper\n"
		+ "func helper_between() -> void:\n"
		+ "\tprint(\"between\")"
	))
	assert_eq(regions[2].source, "# trailing custom comment")

	var block_script := _block_script()
	block_script.preserved_regions = regions
	var context := ScriptGenerationContext.new("Node2D", false, [], {}, source_id)
	var ready_def := _entry_definition(&"ready", "func _ready():")
	var first = ScriptGenerator.generate_coexistence_script(
		_ast_list([_print_ast(ready_def, "Ready")]), block_script, context
	)
	assert_true(not first.has_errors(), str(first.errors))
	assert_true(first.source.contains("print('Ready')"))
	assert_true(not first.source.contains("print('Ready!')"))
	_assert_preserved_order(first.source, regions)
	var first_validation: Dictionary = Validator.validate_source(first.source, context)
	assert_true(first_validation["ok"], str(first_validation["errors"]))

	var edited = ScriptGenerator.generate_coexistence_script(
		_ast_list([_print_ast(ready_def, "Ready!")]), block_script, context
	)
	assert_true(not edited.has_errors(), str(edited.errors))
	assert_true(edited.source.contains("print('Ready!')"))
	assert_true(not edited.source.contains("print('Ready')"))
	_assert_preserved_order(edited.source, regions)
	var edited_validation: Dictionary = Validator.validate_source(edited.source, context)
	assert_true(edited_validation["ok"], str(edited_validation["errors"]))

	var resource_path := "user://phase4c_preserved_regions_test.tres"
	var save_error := ResourceSaver.save(block_script, resource_path)
	assert_eq(save_error, OK)
	var loaded = ResourceLoader.load(resource_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_not_null(loaded)
	assert_eq(loaded.preserved_regions.size(), 3)
	for index in range(3):
		assert_eq(loaded.preserved_regions[index].source, regions[index].source)
		assert_eq(loaded.preserved_regions[index].previous_section_id, regions[index].previous_section_id)
		assert_eq(loaded.preserved_regions[index].next_section_id, regions[index].next_section_id)
		assert_eq(loaded.preserved_regions[index].order, regions[index].order)
	var reloaded = ScriptGenerator.generate_coexistence_script(
		_ast_list([_print_ast(ready_def, "Ready!")]), loaded, context
	)
	assert_true(not reloaded.has_errors(), str(reloaded.errors))
	assert_eq(reloaded.source, edited.source)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(resource_path))


func test_raw_block_save_reload_and_backward_compatible_defaults() -> void:
	var block_script := _block_script()
	assert_eq(block_script.preserved_regions.size(), 0)
	var old_block := BlockSerialization.new("old_block")
	assert_eq(old_block.raw_code, "")
	var old_ast_node := BlockAST.ASTNode.new()
	assert_eq(old_ast_node.raw_code, "")

	var region := PreservedCodeRegion.new("func kept():\r\n\tpass", "extends", "", 0)
	var regions: Array[PreservedCodeRegion] = [region]
	block_script.preserved_regions = regions
	var raw_serialization := BlockSerialization.new(RawCode.RAW_CODE_BLOCK_NAME)
	raw_serialization.raw_code = "func raw_kept():\r\n\tpass"
	var trees: Array[BlockSerializationTree] = [
		BlockSerializationTree.new(raw_serialization, Vector2(5, 6))
	]
	block_script.block_serialization_trees = trees
	var resource_path := "user://phase4c_raw_block_test.tres"
	assert_eq(ResourceSaver.save(block_script, resource_path), OK)
	var loaded = ResourceLoader.load(resource_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_not_null(loaded)
	assert_eq(loaded.preserved_regions.size(), 1)
	assert_eq(loaded.preserved_regions[0].source, "func kept():\r\n\tpass")
	assert_eq(loaded.block_serialization_trees.size(), 1)
	assert_eq(str(loaded.block_serialization_trees[0].root.name), "raw_code")
	assert_eq(loaded.block_serialization_trees[0].root.raw_code, "func raw_kept():\r\n\tpass")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(resource_path))
