extends GutTest

const Tokenizer = preload("res://addons/block_code/script_sync/gdscript_tokenizer.gd")
const Fixtures = preload("res://tests/support/phase4b_fixtures.gd")


func _reconstruct_from_tokens(source: String, tokens: Array) -> String:
	var parts: Array = []
	var cursor := 0
	for token in tokens:
		if token.start_offset > cursor:
			parts.append(source.substr(cursor, token.start_offset - cursor))
		parts.append(token.text)
		cursor = token.end_offset
	if cursor < source.length():
		parts.append(source.substr(cursor))
	return "".join(parts)


func test_tokenizes_strings_comments_and_hashes() -> void:
	var source := "\n".join([
		'print("# not a comment") # real comment',
		'var escaped = "say \\"hi\\""',
		'var single = \'it#s fine\'',
		'var text = """line # one',
		'line two"""',
		'var raw = r"C:\\path\\#file"',
		"",
	])
	var tokenizer = Tokenizer.new()
	var tokens: Array = tokenizer.tokenize(source)
	var comments: Array = []
	var strings: Array = []
	for token in tokens:
		if token.type == Tokenizer.TOKEN_COMMENT:
			comments.append(token.text)
		elif token.type == Tokenizer.TOKEN_STRING:
			strings.append(token.text)

	assert_eq(comments, ["# real comment"])
	assert_eq(strings[0], '"# not a comment"')
	assert_eq(strings[1], '"say \\"hi\\""')
	assert_eq(strings[2], "'it#s fine'")
	assert_true(strings[3].begins_with('"""line # one'))
	assert_true(strings[3].ends_with("line two\"\"\""))
	assert_eq(strings[4], 'r"C:\\path\\#file"')
	assert_eq(_reconstruct_from_tokens(source, tokens), source)


func test_token_spans_match_source_for_all_fixtures() -> void:
	var tokenizer = Tokenizer.new()
	for fixture in Fixtures.all_fixtures():
		var source: String = fixture["source"]
		var tokens: Array = tokenizer.tokenize(source)
		assert_true(tokens.size() > 0, fixture["name"])
		var previous_end := 0
		for token in tokens:
			assert_eq(token.text, source.substr(token.start_offset, token.end_offset - token.start_offset), fixture["name"])
			assert_true(token.start_offset >= previous_end, fixture["name"])
			previous_end = token.end_offset
		assert_eq(_reconstruct_from_tokens(source, tokens), source, fixture["name"])


func test_tokenizes_operators_numbers_and_crlf() -> void:
	var source := "var a := 0x1F + 1_000\nvar b = 1.5e-3**2\r\nvar c = 0b1010\n"
	var tokenizer = Tokenizer.new()
	var tokens: Array = tokenizer.tokenize(source)
	var texts: Array = []
	var newlines: Array = []
	for token in tokens:
		texts.append(token.text)
		if token.type == Tokenizer.TOKEN_NEWLINE:
			newlines.append(token)

	for expected in [":=", "0x1F", "1_000", "1.5e-3", "**", "0b1010"]:
		assert_true(expected in texts, expected)
	assert_eq(newlines.size(), 3)
	assert_eq(newlines[0].text, "\n")
	assert_eq(newlines[1].text, "\r\n")
	assert_eq(newlines[2].text, "\n")
	assert_eq(newlines[1].line, 2)
	assert_eq(newlines[2].line, 3)
	assert_eq(_reconstruct_from_tokens(source, tokens), source)


func test_unterminated_string_reports_error_and_preserves_text() -> void:
	var source := "var broken = \"no end\nprint('ok')\n"
	var tokenizer = Tokenizer.new()
	var tokens: Array = tokenizer.tokenize(source)
	assert_false(tokenizer.errors.is_empty())
	assert_eq(tokenizer.errors[0]["code"], "unterminated_string")
	assert_eq(_reconstruct_from_tokens(source, tokens), source)
	assert_true(tokens[0].text == "var")
	assert_true(tokens[3].text == "\"no end")
	assert_true(tokens[4].type == Tokenizer.TOKEN_NEWLINE)
