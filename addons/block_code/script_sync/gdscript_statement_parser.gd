extends RefCounted
## Indentation-aware GDScript statement parser for Phase 4 synchronization.
##
## This parser builds a lossless statement tree. It does not validate GDScript
## semantics and it does not convert code to blocks. Every physical line is
## owned by exactly one node, so reconstruct_source() returns the exact input.

const Tokenizer = preload("res://addons/block_code/script_sync/gdscript_tokenizer.gd")


class StatementNode:
	var kind: String = "statement"  # statement, comment, blank
	var tokens: Array = []
	var code_tokens: Array = []
	var start_offset: int = 0
	var own_end_offset: int = 0
	var end_offset: int = 0
	var start_line: int = 1
	var own_end_line: int = 1
	var end_line: int = 1
	var indent_text: String = ""
	var indent_width: int = 0
	var is_compound: bool = false
	var children: Array = []

	func own_text(p_source: String) -> String:
		return p_source.substr(start_offset, own_end_offset - start_offset)

	func full_text(p_source: String) -> String:
		return p_source.substr(start_offset, end_offset - start_offset)

	func body_range() -> Dictionary:
		if children.is_empty():
			return {"start": own_end_offset, "end": own_end_offset}
		return {
			"start": own_end_offset,
			"end": children[children.size() - 1].end_offset,
		}

	func body_text(p_source: String) -> String:
		var range := body_range()
		return p_source.substr(range["start"], range["end"] - range["start"])

	func get_function_name() -> String:
		if kind != "statement":
			return ""
		var index := 0
		if code_tokens.is_empty():
			return ""
		if code_tokens[0].text == "static":
			index = 1
		if index >= code_tokens.size() or code_tokens[index].text != "func":
			return ""
		if index + 1 >= code_tokens.size():
			return ""
		var name_token = code_tokens[index + 1]
		if name_token.type == Tokenizer.TOKEN_IDENTIFIER:
			return name_token.text
		return ""

	func _to_string() -> String:
		return "<StatementNode %s lines %d-%d indent=%d compound=%s children=%d>" % [
			kind,
			start_line,
			end_line,
			indent_width,
			str(is_compound),
			children.size(),
		]


var source: String = ""
var tokens: Array = []
var nodes: Array = []
var errors: Array = []
var tokenizer_errors: Array = []
var tab_width: int = 4

var _physical_line_start: int = 0


func parse(p_source: String) -> Variant:
	source = p_source
	errors = []
	tokens = []
	nodes = []
	_physical_line_start = 0

	var tokenizer = Tokenizer.new()
	tokens = tokenizer.tokenize(source)
	tokenizer_errors = tokenizer.errors
	for error in tokenizer_errors:
		errors.append(error)

	var groups := _group_logical_lines()
	_build_tree(groups)
	return self


func reconstruct_source() -> String:
	var parts: Array = []
	for node in nodes:
		_append_node(node, parts)
	return "".join(parts)


func all_nodes() -> Array:
	var result: Array = []
	for node in nodes:
		_collect_nodes(node, result)
	return result


func find_top_level_function(function_name: String) -> StatementNode:
	for node in nodes:
		if node.get_function_name() == function_name:
			return node
	return null


func _append_node(node: StatementNode, parts: Array) -> void:
	parts.append(node.own_text(source))
	for child in node.children:
		_append_node(child, parts)


func _collect_nodes(node: StatementNode, result: Array) -> void:
	result.append(node)
	for child in node.children:
		_collect_nodes(child, result)


func _group_logical_lines() -> Array:
	var groups: Array = []
	var current_tokens: Array = []
	var current_start_offset := 0
	var current_start_line := 1
	var current_end_line := 1
	var bracket_depth := 0
	var has_tokens := false

	for token in tokens:
		if token.type == Tokenizer.TOKEN_NEWLINE:
			if not has_tokens:
				groups.append(
					_create_node(
						[],
						_physical_line_start,
						token.end_offset,
						token.line,
						token.line
					)
				)
				_physical_line_start = token.end_offset
				continue
			var continuation := bracket_depth > 0 or _ends_with_line_continuation(current_tokens)
			if continuation:
				_physical_line_start = token.end_offset
				continue
			groups.append(
				_create_node(
					current_tokens,
					current_start_offset,
					token.end_offset,
					current_start_line,
					token.line
				)
			)
			current_tokens = []
			has_tokens = false
			bracket_depth = 0
			_physical_line_start = token.end_offset
			continue

		if not has_tokens:
			current_start_offset = _physical_line_start
			current_start_line = token.line
			current_end_line = token.end_line
			has_tokens = true
		current_tokens.append(token)
		current_end_line = token.end_line
		if token.type == Tokenizer.TOKEN_PUNCTUATION:
			if token.text == "(" or token.text == "[" or token.text == "{":
				bracket_depth += 1
			elif token.text == ")" or token.text == "]" or token.text == "}":
				bracket_depth = max(0, bracket_depth - 1)

	if has_tokens:
		groups.append(
			_create_node(
				current_tokens,
				current_start_offset,
				source.length(),
				current_start_line,
				max(current_start_line, current_end_line - 1 if current_end_line > current_start_line else current_start_line)
			)
		)
	elif _physical_line_start < source.length():
		groups.append(
			_create_node(
				[],
				_physical_line_start,
				source.length(),
				_current_line_for_offset(_physical_line_start),
				_current_line_for_offset(source.length())
			)
		)
	elif source.length() > 0 and groups.is_empty():
		groups.append(_create_node([], 0, source.length(), 1, 1))

	return groups


func _create_node(
	p_tokens: Array,
	p_start_offset: int,
	p_end_offset: int,
	p_start_line: int,
	p_end_line: int
) -> StatementNode:
	var node := StatementNode.new()
	node.tokens = p_tokens
	node.start_offset = p_start_offset
	node.own_end_offset = p_end_offset
	node.end_offset = p_end_offset
	node.start_line = p_start_line
	node.own_end_line = p_end_line
	node.end_line = p_end_line

	for token in p_tokens:
		if token.type != Tokenizer.TOKEN_COMMENT:
			node.code_tokens.append(token)

	if p_tokens.is_empty():
		node.kind = "blank"
		var line_text := source.substr(p_start_offset, p_end_offset - p_start_offset)
		node.indent_text = _leading_whitespace(line_text)
		node.indent_width = 0
		return node

	var first_token = p_tokens[0]
	node.indent_text = source.substr(p_start_offset, first_token.start_offset - p_start_offset)
	node.indent_width = _measure_indent(node.indent_text)

	if node.code_tokens.is_empty():
		node.kind = "comment"
		return node

	node.kind = "statement"
	if node.code_tokens[node.code_tokens.size() - 1].text == ":":
		node.is_compound = true
	return node


func _ends_with_line_continuation(p_tokens: Array) -> bool:
	if p_tokens.is_empty():
		return false
	var last = p_tokens[p_tokens.size() - 1]
	return last.type == Tokenizer.TOKEN_OPERATOR and last.text == "\\"


func _leading_whitespace(p_text: String) -> String:
	var index := 0
	while index < p_text.length():
		var character := p_text[index]
		if character != " " and character != "\t" and character != "\f":
			break
		index += 1
	return p_text.substr(0, index)


func _measure_indent(p_indent: String) -> int:
	var width := 0
	for index in range(p_indent.length()):
		var character := p_indent[index]
		if character == "\t":
			width += tab_width
		elif character == " ":
			width += 1
		elif character == "\f":
			width += 1
	return width


func _current_line_for_offset(p_offset: int) -> int:
	var line := 1
	var index := 0
	while index < p_offset and index < source.length():
		var character := source[index]
		if character == "\r":
			if index + 1 < p_offset and index + 1 < source.length() and source[index + 1] == "\n":
				index += 2
			else:
				index += 1
			line += 1
			continue
		if character == "\n":
			line += 1
		index += 1
	return line


func _build_tree(p_groups: Array) -> void:
	var stack: Array = []
	var pending_blanks: Array = []
	var last_nonblank: StatementNode = null

	for node in p_groups:
		if node.kind == "blank":
			pending_blanks.append(node)
			continue

		while not stack.is_empty() and node.indent_width <= stack[stack.size() - 1].indent_width:
			stack.pop_back()

		var parent: StatementNode = null
		if not stack.is_empty() and node.indent_width > stack[stack.size() - 1].indent_width:
			parent = stack[stack.size() - 1]

		if parent == null and node.indent_width > 0:
			errors.append({
				"code": "unexpected_indent",
				"message": "Unexpected indentation at top level.",
				"line": node.start_line,
				"offset": node.start_offset,
			})
		elif (
			parent != null
			and last_nonblank != null
			and last_nonblank.indent_width < node.indent_width
			and not last_nonblank.is_compound
		):
			errors.append({
				"code": "unexpected_indent",
				"message": "Unexpected indentation after a non-compound statement.",
				"line": node.start_line,
				"offset": node.start_offset,
			})

		for blank in pending_blanks:
			if parent != null:
				parent.children.append(blank)
			else:
				nodes.append(blank)
		pending_blanks.clear()

		if parent != null:
			parent.children.append(node)
		else:
			nodes.append(node)

		if node.is_compound:
			stack.append(node)
		last_nonblank = node

	for blank in pending_blanks:
		nodes.append(blank)

	for node in nodes:
		_compute_full_end(node)


func _compute_full_end(node: StatementNode) -> void:
	if node.children.is_empty():
		node.end_offset = node.own_end_offset
		node.end_line = node.own_end_line
		return
	for child in node.children:
		_compute_full_end(child)
	var last_child: StatementNode = node.children[node.children.size() - 1]
	node.end_offset = last_child.end_offset
	node.end_line = last_child.end_line
