extends GutTest

const Parser = preload("res://addons/block_code/script_sync/gdscript_statement_parser.gd")
const Fixtures = preload("res://tests/support/phase4b_fixtures.gd")


func test_parses_nested_if_and_else_as_siblings() -> void:
	var parser = Parser.new()
	parser.parse(Fixtures.if_else_body())
	assert_true(parser.errors.is_empty(), str(parser.errors))
	var function_node = parser.nodes[0]
	assert_eq(function_node.get_function_name(), "_flowblocks_on_process")
	assert_true(function_node.is_compound)
	assert_eq(function_node.children.size(), 3)

	var first_print = function_node.children[0]
	assert_eq(first_print.kind, "statement")
	assert_false(first_print.is_compound)

	var if_node = function_node.children[1]
	assert_true(if_node.is_compound)
	assert_eq(if_node.code_tokens[0].text, "if")
	assert_eq(if_node.children.size(), 1)
	assert_true(if_node.children[0].own_text(parser.source).contains("print('inside')"))

	var else_node = function_node.children[2]
	assert_true(else_node.is_compound)
	assert_eq(else_node.code_tokens[0].text, "else")
	assert_eq(else_node.children.size(), 1)
	assert_true(else_node.children[0].own_text(parser.source).contains("print('outside')"))
	assert_eq(parser.reconstruct_source(), Fixtures.if_else_body())


func test_parses_nested_loops_and_break() -> void:
	var parser = Parser.new()
	parser.parse(Fixtures.loops_nested_body())
	assert_true(parser.errors.is_empty(), str(parser.errors))
	var function_node = parser.nodes[0]
	assert_eq(function_node.children.size(), 2)

	var for_node = function_node.children[0]
	assert_true(for_node.is_compound)
	assert_eq(for_node.code_tokens[0].text, "for")
	assert_eq(for_node.children.size(), 1)

	var while_node = function_node.children[1]
	assert_true(while_node.is_compound)
	assert_eq(while_node.children.size(), 2)

	var inner_if = while_node.children[0]
	assert_true(inner_if.is_compound)
	assert_eq(inner_if.children.size(), 1)
	assert_eq(while_node.children[1].code_tokens[0].text, "break")
	assert_eq(parser.reconstruct_source(), Fixtures.loops_nested_body())


func test_parses_spaces_comments_and_blank_lines() -> void:
	var source := "\n".join([
		"func test():",
		"    # comment inside",
		"    var value = 1",
		"",
		"    print(value)",
	])
	var parser = Parser.new()
	parser.parse(source)
	assert_true(parser.errors.is_empty(), str(parser.errors))
	assert_eq(parser.reconstruct_source(), source)
	var function_node = parser.nodes[0]
	assert_eq(function_node.children.size(), 4)
	assert_eq(function_node.children[0].kind, "comment")
	assert_eq(function_node.children[1].kind, "statement")
	assert_eq(function_node.children[2].kind, "blank")
	assert_eq(function_node.children[3].kind, "statement")


func test_multiline_signature_continuations_and_triple_string() -> void:
	var source := "\n".join([
		"func foo(",
		"\ta: int,",
		"\tb: int",
		") -> void:",
		"\tvar text = \"\"\"line one",
		"line two\"\"\"",
		"\tvar total = a \\",
		"\t\t+ b",
		"\tprint(text, total)",
		"",
	])
	var parser = Parser.new()
	parser.parse(source)
	assert_true(parser.errors.is_empty(), str(parser.errors))
	assert_eq(parser.reconstruct_source(), source)
	assert_eq(parser.nodes.size(), 1)
	var function_node = parser.nodes[0]
	assert_eq(function_node.get_function_name(), "foo")
	assert_true(function_node.is_compound)
	assert_eq(function_node.children.size(), 3)
	assert_eq(function_node.children[0].start_line, 5)
	assert_eq(function_node.children[1].start_line, 7)
	assert_eq(function_node.children[2].start_line, 9)


func test_all_phase4b_fixtures_parse_and_reconstruct_exactly() -> void:
	for fixture in Fixtures.all_fixtures():
		var source: String = fixture["source"]
		var parser = Parser.new()
		parser.parse(source)
		assert_true(parser.errors.is_empty(), "%s: %s" % [fixture["name"], str(parser.errors)])
		assert_eq(parser.reconstruct_source(), source, fixture["name"])
		assert_true(parser.nodes.size() > 0, fixture["name"])
		for node in parser.all_nodes():
			assert_true(node.kind in ["statement", "comment", "blank"], fixture["name"])


func test_unexpected_indent_reports_error_and_preserves_source() -> void:
	var source := "func test():\n    var a = 1\n        var b = 2\n"
	var parser = Parser.new()
	parser.parse(source)
	assert_eq(parser.reconstruct_source(), source)
	assert_false(parser.errors.is_empty())
	var found := false
	for error in parser.errors:
		if error.get("code", "") == "unexpected_indent":
			found = true
	assert_true(found, str(parser.errors))
