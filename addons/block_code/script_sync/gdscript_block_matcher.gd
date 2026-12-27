extends RefCounted
## Phase 4D exact statement and expression matcher.
##
## This module consumes one managed function body. It matches complete
## statements and complete value expressions against the initial template
## catalog, verifies every candidate with a token round-trip proof, and keeps
## original source spans. It also builds raw-code fallback results for
## unsupported, ambiguous, and trivia items and checks source coverage. It does
## not build block AST nodes; those belong to a later Phase 4D task.

const Catalog = preload("res://addons/block_code/script_sync/block_template_catalog.gd")
const Parser = preload("res://addons/block_code/script_sync/gdscript_statement_parser.gd")
const Tokenizer = preload("res://addons/block_code/script_sync/gdscript_tokenizer.gd")
const BlocksCatalog = preload("res://addons/block_code/code_generation/blocks_catalog.gd")
const RawCode = preload("res://addons/block_code/script_sync/raw_code.gd")
const SourceCoverage = preload("res://addons/block_code/script_sync/source_coverage.gd")

const STATUS_OK := &"ok"
const STATUS_ERROR := &"error"


class StatementMatchResult:
	extends RefCounted
	var status: StringName = Catalog.STATUS_UNSUPPORTED
	var source: String = ""
	var start_offset: int = 0
	var end_offset: int = 0
	var kind: String = "statement"
	var is_compound: bool = false
	var is_multiline: bool = false
	var template_id: String = ""
	var block_name: String = ""
	var bindings: Dictionary = {}
	var fixed_arguments: Dictionary = {}
	var candidates: Array = []
	var candidate_ids: Array = []
	var children: Array = []
	var statement_count: int = 0
	var round_trip_verified: bool = false
	var message: String = ""
	var indent_text: String = ""
	var errors: Array = []
	var raw_code: String = ""
	var raw_definition = null
	var inline_comments: Array = []

	func is_matched() -> bool:
		return status == Catalog.STATUS_MATCHED

	func is_ambiguous() -> bool:
		return status == Catalog.STATUS_AMBIGUOUS

	func is_unsupported() -> bool:
		return status == Catalog.STATUS_UNSUPPORTED

	func is_error() -> bool:
		return status == Catalog.STATUS_ERROR

	func is_raw() -> bool:
		return raw_definition != null


class BodyMatchResult:
	extends RefCounted
	var status: StringName = STATUS_OK
	var source: String = ""
	var items: Array = []
	var errors: Array = []
	var ast_nodes: Array = []
	var coverage: Dictionary = {}

	func is_ok() -> bool:
		return status == STATUS_OK

	func is_error() -> bool:
		return status == STATUS_ERROR


static func match_body(body_source: String, context: Dictionary = {}) -> BodyMatchResult:
	BlocksCatalog.setup()
	var result := BodyMatchResult.new()
	result.source = body_source
	result.ast_nodes = []

	var dedented := _dedent_source(body_source)
	var parser = Parser.new()
	parser.parse(str(dedented["source"]))
	if not parser.errors.is_empty():
		result.status = STATUS_ERROR
		result.errors = _map_errors(parser.errors, dedented["map"])
		return result

	result.status = STATUS_OK
	result.items = _match_sibling_nodes(
		parser.nodes,
		body_source,
		dedented["map"],
		context
	)
	result.coverage = validate_source_coverage(body_source, result.items)
	if not result.coverage["complete"]:
		result.status = STATUS_ERROR
		result.errors = result.coverage["errors"].duplicate(true)
		result.items = []
	return result


static func match_value(value_source: String, context: Dictionary = {}) -> StatementMatchResult:
	BlocksCatalog.setup()
	var normalized_source := _normalize_line_continuations(value_source)
	var verified := _verified_matches(normalized_source, context, Catalog.KIND_VALUE)
	var result := StatementMatchResult.new()
	result.source = value_source
	result.start_offset = 0
	result.end_offset = value_source.length()
	result.kind = "value"
	result.statement_count = 0
	result.indent_text = _leading_whitespace(value_source)
	var status: StringName = verified["status"]
	if status == Catalog.STATUS_MATCHED:
		var match_result: Catalog.MatchResult = verified["matches"][0]
		result.status = Catalog.STATUS_MATCHED
		result.template_id = match_result.template_id
		result.block_name = match_result.block_name
		result.bindings = _remap_bindings(
			match_result.bindings,
			_offset_map_for_span(0, value_source.length()),
			value_source
		)
		result.fixed_arguments = match_result.fixed_arguments.duplicate(true)
		result.round_trip_verified = true
		return result
	if status == Catalog.STATUS_AMBIGUOUS:
		result.status = Catalog.STATUS_AMBIGUOUS
		for candidate in verified["matches"]:
			result.candidates.append(_adjust_candidate(candidate, 0, value_source.length()))
			result.candidate_ids.append(candidate.template_id)
		result.message = "Multiple templates matched: %s" % ", ".join(result.candidate_ids)
		return result
	if status == Catalog.STATUS_ERROR:
		result.status = Catalog.STATUS_ERROR
		result.errors = verified["errors"].duplicate(true)
		result.message = "Source analysis failed."
		return result
	result.status = Catalog.STATUS_UNSUPPORTED
	result.message = "No supported value template matched."
	return result


static func _match_sibling_nodes(
	nodes: Array,
	original_source: String,
	map: Array,
	context: Dictionary
) -> Array:
	var results: Array = []
	var index := 0
	while index < nodes.size():
		var node = nodes[index]
		if _is_move_candidate(node):
			var window := _collect_move_window(nodes, index)
			var window_nodes: Array = window["nodes"]
			results.append(_match_move_window(window_nodes, original_source, map, context))
			index += window_nodes.size()
			continue
		if node.kind == "comment" or node.kind == "blank":
			var trivia_nodes: Array = []
			while index < nodes.size():
				var trivia_node = nodes[index]
				if trivia_node.kind != "comment" and trivia_node.kind != "blank":
					break
				trivia_nodes.append(trivia_node)
				index += 1
			results.append(_trivia_group_result(trivia_nodes, original_source, map))
			continue
		if node.kind == "statement":
			if node.is_compound:
				results.append(_match_compound_node(node, original_source, map, context))
			else:
				results.append(_match_simple_node(node, original_source, map, context))
			index += 1
			continue
		results.append(_unsupported_node_result(node, original_source, map, "Unsupported node kind."))
		index += 1
	return results


static func _is_move_candidate(node) -> bool:
	if node == null or node.kind != "statement" or node.is_compound:
		return false
	var expected := _code_tokens_for_text("var dir = Vector2()")
	var actual: Array = []
	for token in node.code_tokens:
		if token.type == Tokenizer.TOKEN_NEWLINE or token.type == Tokenizer.TOKEN_COMMENT:
			continue
		actual.append(token)
	if actual.size() != expected.size():
		return false
	for index in range(expected.size()):
		if actual[index].type != expected[index].type or actual[index].text != expected[index].text:
			return false
	return true


static func _collect_move_window(nodes: Array, start_index: int) -> Dictionary:
	var start_node = nodes[start_index]
	var window: Array = [start_node]
	var statement_count := 1
	var has_trivia := false
	var index := start_index + 1
	while index < nodes.size() and statement_count < 8:
		var node = nodes[index]
		if node.kind == "comment" or node.kind == "blank":
			window.append(node)
			has_trivia = true
			index += 1
			continue
		if node.kind == "statement":
			if node.indent_width != start_node.indent_width:
				break
			window.append(node)
			statement_count += 1
			index += 1
			continue
		break
	return {
		"nodes": window,
		"statement_count": statement_count,
		"has_trivia": has_trivia,
	}


static func _match_move_window(
	window_nodes: Array,
	original_source: String,
	map: Array,
	context: Dictionary
) -> StatementMatchResult:
	var first = window_nodes[0]
	var last = window_nodes[window_nodes.size() - 1]
	var orig_start := _map_offset(map, first.start_offset)
	var orig_end := _map_offset(map, last.end_offset)
	var source_text := original_source.substr(orig_start, orig_end - orig_start)
	var statement_count := 0
	var same_indent := true
	var normalized := _normalized_move_source(window_nodes, original_source, map)
	for node in window_nodes:
		if node.kind == "statement":
			statement_count += 1
			if node.indent_width != first.indent_width:
				same_indent = false

	var result := StatementMatchResult.new()
	result.source = source_text
	result.start_offset = orig_start
	result.end_offset = orig_end
	result.kind = "multiline"
	result.is_multiline = true
	result.statement_count = statement_count
	result.indent_text = _leading_whitespace(source_text)

	if statement_count != 8 or not same_indent:
		result.status = Catalog.STATUS_UNSUPPORTED
		result.message = "Move with Keys sequence did not match exactly."
		return _attach_raw(result)

	var verified := _verified_matches(str(normalized["source"]), context, Catalog.KIND_MULTILINE)
	if verified["status"] == Catalog.STATUS_MATCHED:
		var match_result: Catalog.MatchResult = verified["matches"][0]
		result.status = Catalog.STATUS_MATCHED
		result.template_id = match_result.template_id
		result.block_name = match_result.block_name
		result.bindings = _remap_bindings(
			match_result.bindings, normalized["offset_map"], original_source
		)
		result.fixed_arguments = match_result.fixed_arguments.duplicate(true)
		result.inline_comments = normalized["comments"].duplicate()
		result.round_trip_verified = true
		return result
	if verified["status"] == Catalog.STATUS_AMBIGUOUS:
		result.status = Catalog.STATUS_AMBIGUOUS
		for candidate in verified["matches"]:
			result.candidates.append(_adjust_candidate(candidate, orig_start, orig_end))
			result.candidate_ids.append(candidate.template_id)
		result.message = "Multiple multiline templates matched."
		return _attach_raw(result)
	result.status = Catalog.STATUS_UNSUPPORTED
	result.message = "Move with Keys sequence did not match exactly."
	return _attach_raw(result)


static func _normalized_move_source(
	window_nodes: Array,
	original_source: String,
	map: Array
) -> Dictionary:
	var normalized_source := ""
	var offset_map: Array = []
	var comments: Array = []
	for node in window_nodes:
		if node.kind == "comment":
			comments.append_array(_comment_texts_from_tokens(node.tokens))
			continue
		if node.kind != "statement":
			continue
		var start := _map_offset(map, node.start_offset)
		var end := _map_offset(map, node.own_end_offset)
		var source_text := original_source.substr(start, end - start)
		var stripped := _strip_comments_in_source(source_text)
		var stripped_source := str(stripped["source"])
		var normalized_statement := _normalize_move_statement_source(stripped_source)
		normalized_source += normalized_statement
		for index in range(normalized_statement.length()):
			offset_map.append(start + index)
		comments.append_array(stripped["comments"])
	return {
		"source": normalized_source,
		"offset_map": offset_map,
		"comments": comments,
	}


static func _normalize_line_continuations(source_text: String) -> String:
	var tokenizer = Tokenizer.new()
	var tokens: Array = tokenizer.tokenize(source_text)
	if not tokenizer.errors.is_empty():
		return source_text
	var result := source_text
	for index in range(tokens.size()):
		var token = tokens[index]
		if token.type != Tokenizer.TOKEN_OPERATOR or token.text != "\\":
			continue
		if index + 1 >= tokens.size():
			continue
		if tokens[index + 1].type != Tokenizer.TOKEN_NEWLINE:
			continue
		result = _replace_range_with_spaces(result, token.start_offset, token.end_offset)
	return result


static func _normalize_move_statement_source(source_text: String) -> String:
	var body := source_text
	var trailing_ending := ""
	if body.ends_with("\r\n"):
		trailing_ending = "\r\n"
		body = body.substr(0, body.length() - 2)
	elif body.ends_with("\n") or body.ends_with("\r"):
		trailing_ending = body.substr(body.length() - 1, 1)
		body = body.substr(0, body.length() - 1)
	var tokenizer = Tokenizer.new()
	var tokens: Array = tokenizer.tokenize(body)
	if not tokenizer.errors.is_empty():
		return body + trailing_ending
	for index in range(tokens.size()):
		var token = tokens[index]
		var replace := false
		if token.type == Tokenizer.TOKEN_NEWLINE:
			replace = true
		elif token.type == Tokenizer.TOKEN_OPERATOR and token.text == "\\":
			if index + 1 < tokens.size() and tokens[index + 1].type == Tokenizer.TOKEN_NEWLINE:
				replace = true
		if replace:
			body = _replace_range_with_spaces(body, token.start_offset, token.end_offset)
	return body + trailing_ending


static func _replace_range_with_spaces(source_text: String, start_offset: int, end_offset: int) -> String:
	if end_offset <= start_offset:
		return source_text
	return (
		source_text.substr(0, start_offset)
		+ " ".repeat(end_offset - start_offset)
		+ source_text.substr(end_offset)
	)


static func _strip_comments_in_source(source_text: String) -> Dictionary:
	var comments: Array = []
	var tokenizer = Tokenizer.new()
	var tokens: Array = tokenizer.tokenize(source_text)
	if not tokenizer.errors.is_empty():
		return {"source": source_text, "comments": comments}
	var result := ""
	var cursor := 0
	for token in tokens:
		if token.type != Tokenizer.TOKEN_COMMENT:
			continue
		result += source_text.substr(cursor, token.start_offset - cursor)
		result += " ".repeat(token.text.length())
		cursor = token.end_offset
		comments.append(token.text + "\n")
	result += source_text.substr(cursor)
	return {"source": result, "comments": comments}


static func _comment_texts_from_tokens(tokens: Array) -> Array:
	var comments: Array = []
	for token in tokens:
		if token.type == Tokenizer.TOKEN_COMMENT:
			comments.append(token.text + "\n")
	return comments


static func _remap_bindings(
	bindings: Dictionary,
	offset_map: Array,
	original_source: String
) -> Dictionary:
	var result: Dictionary = {}
	for key in bindings:
		result[key] = _remap_binding(bindings[key], offset_map, original_source)
	return result


static func _remap_binding(
	binding: Catalog.Binding,
	offset_map: Array,
	original_source: String
) -> Catalog.Binding:
	var remapped_start := int(binding.start_offset)
	var remapped_end := int(binding.end_offset)
	if not offset_map.is_empty():
		var start_index := clampi(int(binding.start_offset), 0, offset_map.size() - 1)
		remapped_start = int(offset_map[start_index])
		remapped_end = remapped_start
		if int(binding.end_offset) > int(binding.start_offset):
			var end_index := clampi(int(binding.end_offset) - 1, 0, offset_map.size() - 1)
			remapped_end = int(offset_map[end_index]) + 1
	var binding_source := original_source.substr(
		remapped_start, maxi(0, remapped_end - remapped_start)
	)
	var adjusted := Catalog.Binding.new(
		binding.name,
		binding_source,
		remapped_start,
		remapped_end,
		binding.token_type,
		binding.value_template_id,
		{}
	)
	for key in binding.nested_bindings:
		adjusted.nested_bindings[key] = _remap_binding(
			binding.nested_bindings[key], offset_map, original_source
		)
	return adjusted


static func _match_simple_node(
	node,
	original_source: String,
	map: Array,
	context: Dictionary
) -> StatementMatchResult:
	var orig_start := _map_offset(map, node.start_offset)
	var orig_end := _map_offset(map, node.own_end_offset)
	var source_text := original_source.substr(orig_start, orig_end - orig_start)
	var stripped := _strip_comments_in_source(source_text)
	var normalized_source := _normalize_line_continuations(str(stripped["source"]))
	var verified := _verified_matches(normalized_source, context, Catalog.KIND_STATEMENT)
	var status: StringName = verified["status"]

	var result := StatementMatchResult.new()
	result.source = source_text
	result.start_offset = orig_start
	result.end_offset = orig_end
	result.kind = "statement"
	result.statement_count = 1
	result.indent_text = _leading_whitespace(source_text)

	if status == Catalog.STATUS_MATCHED:
		var match_result: Catalog.MatchResult = verified["matches"][0]
		result.status = Catalog.STATUS_MATCHED
		result.template_id = match_result.template_id
		result.block_name = match_result.block_name
		result.bindings = _remap_bindings(
			match_result.bindings,
			_offset_map_for_span(orig_start, source_text.length()),
			original_source
		)
		result.fixed_arguments = match_result.fixed_arguments.duplicate(true)
		result.inline_comments = stripped["comments"].duplicate()
		result.round_trip_verified = true
		return result
	if status == Catalog.STATUS_AMBIGUOUS:
		result.status = Catalog.STATUS_AMBIGUOUS
		for candidate in verified["matches"]:
			result.candidates.append(_adjust_candidate(candidate, orig_start, orig_end))
			result.candidate_ids.append(candidate.template_id)
		result.message = "Multiple templates matched: %s" % ", ".join(result.candidate_ids)
		return _attach_raw(result)
	if status == Catalog.STATUS_ERROR:
		result.status = Catalog.STATUS_ERROR
		result.errors = verified["errors"].duplicate(true)
		result.message = "Source analysis failed."
		return result
	result.status = Catalog.STATUS_UNSUPPORTED
	result.message = "No supported statement template matched."
	return _attach_raw(result)


static func _match_compound_node(
	node,
	original_source: String,
	map: Array,
	context: Dictionary
) -> StatementMatchResult:
	var orig_start := _map_offset(map, node.start_offset)
	var orig_end := _map_offset(map, node.end_offset)
	var full_source := original_source.substr(orig_start, orig_end - orig_start)
	var header_orig_end := _map_offset(map, node.own_end_offset)
	var header_source := original_source.substr(orig_start, header_orig_end - orig_start)
	var stripped_header := _strip_comments_in_source(header_source)
	var normalized_header := _normalize_line_continuations(str(stripped_header["source"]))

	var verified := _verified_matches(
		normalized_header, context, Catalog.KIND_STATEMENT
	)
	if verified["status"] != Catalog.STATUS_MATCHED:
		return _unsupported_compound_result(
			node,
			original_source,
			map,
			"Compound statement header did not match exactly."
		)

	var header_match: Catalog.MatchResult = verified["matches"][0]
	var children := _match_sibling_nodes(node.children, original_source, map, context)

	var result := StatementMatchResult.new()
	result.status = Catalog.STATUS_MATCHED
	result.source = full_source
	result.start_offset = orig_start
	result.end_offset = orig_end
	result.kind = "compound"
	result.is_compound = true
	result.template_id = header_match.template_id
	result.block_name = header_match.block_name
	result.bindings = _remap_bindings(
		header_match.bindings,
		_offset_map_for_span(orig_start, header_source.length()),
		original_source
	)
	result.fixed_arguments = header_match.fixed_arguments.duplicate(true)
	result.inline_comments = stripped_header["comments"].duplicate()
	result.children = children
	result.statement_count = 1
	for child in children:
		result.statement_count += child.statement_count
	result.round_trip_verified = true
	result.indent_text = _leading_whitespace(full_source)
	return result


static func _unsupported_compound_result(
	node,
	original_source: String,
	map: Array,
	message: String
) -> StatementMatchResult:
	var orig_start := _map_offset(map, node.start_offset)
	var orig_end := _map_offset(map, node.end_offset)
	var source_text := original_source.substr(orig_start, orig_end - orig_start)
	var result := StatementMatchResult.new()
	result.status = Catalog.STATUS_UNSUPPORTED
	result.source = source_text
	result.start_offset = orig_start
	result.end_offset = orig_end
	result.kind = "compound"
	result.is_compound = true
	result.statement_count = _count_statement_nodes(node)
	result.message = message
	result.indent_text = _leading_whitespace(source_text)
	return _attach_raw(result)


static func _trivia_group_result(
	nodes: Array,
	original_source: String,
	map: Array
) -> StatementMatchResult:
	var first = nodes[0]
	var last = nodes[nodes.size() - 1]
	var orig_start := _map_offset(map, first.start_offset)
	var orig_end := _map_offset(map, last.own_end_offset)
	var source_text := original_source.substr(orig_start, orig_end - orig_start)
	var result := StatementMatchResult.new()
	result.status = Catalog.STATUS_UNSUPPORTED
	result.source = source_text
	result.start_offset = orig_start
	result.end_offset = orig_end
	if nodes.size() == 1:
		result.kind = first.kind
		result.message = "Comment." if first.kind == "comment" else "Blank line."
	else:
		result.kind = "trivia"
		result.message = "Comments and blank lines."
	result.statement_count = 0
	result.indent_text = _leading_whitespace(source_text)
	return _attach_raw(result)


static func _attach_raw(result: StatementMatchResult) -> StatementMatchResult:
	result.raw_code = result.source
	result.raw_definition = RawCode.get_definition()
	return result


static func _unsupported_node_result(
	node,
	original_source: String,
	map: Array,
	message: String
) -> StatementMatchResult:
	var orig_start := _map_offset(map, node.start_offset)
	var orig_end := _map_offset(map, node.own_end_offset)
	var source_text := original_source.substr(orig_start, orig_end - orig_start)
	var result := StatementMatchResult.new()
	result.status = Catalog.STATUS_UNSUPPORTED
	result.source = source_text
	result.start_offset = orig_start
	result.end_offset = orig_end
	result.kind = str(node.kind)
	result.statement_count = 1 if node.kind == "statement" else 0
	result.message = message
	result.indent_text = _leading_whitespace(source_text)
	return _attach_raw(result)


static func _count_statement_nodes(node) -> int:
	var count := 1 if node.kind == "statement" else 0
	for child in node.children:
		count += _count_statement_nodes(child)
	return count


static func _verified_matches(
	source_text: String,
	context: Dictionary,
	allowed_kind: String
) -> Dictionary:
	var catalog_result: Catalog.MatchResult = Catalog.match_source(source_text, context)
	if catalog_result.is_error():
		return {
			"status": Catalog.STATUS_ERROR,
			"matches": [],
			"errors": catalog_result.errors,
		}
	if catalog_result.is_matched():
		var template := _find_template(catalog_result.template_id)
		if template == null or template.kind != allowed_kind:
			return {"status": Catalog.STATUS_UNSUPPORTED, "matches": [], "errors": []}
		if _round_trip_matches(
			template,
			catalog_result.bindings,
			catalog_result.fixed_arguments,
			source_text
		):
			return {
				"status": Catalog.STATUS_MATCHED,
				"matches": [catalog_result],
				"errors": [],
			}
		return {"status": Catalog.STATUS_UNSUPPORTED, "matches": [], "errors": []}
	if catalog_result.is_ambiguous():
		var verified: Array = []
		for candidate in catalog_result.candidates:
			var template := _find_template(candidate.template_id)
			if template == null or template.kind != allowed_kind:
				continue
			if _round_trip_matches(
				template,
				candidate.bindings,
				candidate.fixed_arguments,
				source_text
			):
				verified.append(candidate)
		if verified.size() == 1:
			return {"status": Catalog.STATUS_MATCHED, "matches": verified, "errors": []}
		if verified.size() > 1:
			return {"status": Catalog.STATUS_AMBIGUOUS, "matches": verified, "errors": []}
		return {"status": Catalog.STATUS_UNSUPPORTED, "matches": [], "errors": []}
	return {"status": Catalog.STATUS_UNSUPPORTED, "matches": [], "errors": []}


static func _find_template(template_id: String) -> Catalog.Template:
	for template in Catalog.get_templates():
		if template.id == template_id:
			return template
	return null


static func _round_trip_matches(
	template: Catalog.Template,
	bindings: Dictionary,
	fixed_arguments: Dictionary,
	source_text: String
) -> bool:
	var generated := _generate_code(template, bindings, fixed_arguments)
	if generated.is_empty():
		return false
	var source_tokens := _tokenize_code(source_text)
	var generated_tokens := _tokenize_code(generated)
	if not source_tokens["ok"] or not generated_tokens["ok"]:
		return false
	return _token_arrays_equal(
		_normalise_round_trip_tokens(source_tokens["tokens"]),
		_normalise_round_trip_tokens(generated_tokens["tokens"])
	)


static func _generate_code(
	template: Catalog.Template,
	bindings: Dictionary,
	fixed_arguments: Dictionary
) -> String:
	var code_template := _code_template_for(template)
	if code_template.is_empty():
		return ""
	return _format_code_template(code_template, bindings, fixed_arguments)


static func _code_template_for(template: Catalog.Template) -> String:
	if template.dynamic_kind == Catalog.DYNAMIC_VARIABLE_SETTER:
		return template.source_template
	var definition = BlocksCatalog.get_block(StringName(template.block_name))
	if definition == null:
		return ""
	return str(definition.code_template)


static func _format_code_template(
	code_template: String,
	bindings: Dictionary,
	fixed_arguments: Dictionary
) -> String:
	var result := ""
	var index := 0
	var length := code_template.length()
	while index < length:
		if index + 1 < length and code_template[index] == "{" and code_template[index + 1] == "{":
			var close_index := code_template.find("}}", index + 2)
			if close_index == -1:
				result += code_template.substr(index)
				break
			var name := code_template.substr(index + 2, close_index - index - 2)
			result += _raw_argument(name, bindings, fixed_arguments)
			index = close_index + 2
			continue
		if code_template[index] == "{":
			var close_index := code_template.find("}", index + 1)
			if close_index == -1:
				result += code_template.substr(index)
				break
			var name := code_template.substr(index + 1, close_index - index - 1)
			result += _formatted_argument(name, bindings, fixed_arguments)
			index = close_index + 1
			continue
		result += code_template[index]
		index += 1
	return result


static func _raw_argument(
	name: String,
	bindings: Dictionary,
	fixed_arguments: Dictionary
) -> String:
	if fixed_arguments.has(name):
		return str(fixed_arguments[name])
	if not bindings.has(name):
		return ""
	var binding: Catalog.Binding = bindings[name]
	if binding.value_template_id != "":
		return _generate_binding_code(binding)
	if binding.token_type == Tokenizer.TOKEN_STRING:
		var decoded := _decode_string_literal(binding.source)
		if decoded["ok"]:
			return str(decoded["value"])
		return ""
	return binding.source


static func _formatted_argument(
	name: String,
	bindings: Dictionary,
	fixed_arguments: Dictionary
) -> String:
	if bindings.has(name):
		return _generate_binding_code(bindings[name])
	if fixed_arguments.has(name):
		return str(fixed_arguments[name])
	return ""


static func _generate_binding_code(binding: Catalog.Binding) -> String:
	if binding.value_template_id != "":
		var template := _find_template(binding.value_template_id)
		if template == null:
			return binding.source
		return _generate_code(template, binding.nested_bindings, template.fixed_arguments)
	if binding.token_type == Tokenizer.TOKEN_STRING:
		var decoded := _decode_string_literal(binding.source)
		if decoded["ok"]:
			return _quote_string(str(decoded["value"]))
		return ""
	return binding.source


static func _tokenize_code(text: String) -> Dictionary:
	var tokenizer = Tokenizer.new()
	var tokens: Array = tokenizer.tokenize(text)
	if not tokenizer.errors.is_empty():
		return {"ok": false, "tokens": []}
	var result: Array = []
	for token in tokens:
		if token.type == Tokenizer.TOKEN_NEWLINE or token.type == Tokenizer.TOKEN_COMMENT:
			continue
		result.append(token)
	return {"ok": true, "tokens": result}


static func _code_tokens_for_text(text: String) -> Array:
	var tokenized := _tokenize_code(text)
	if not tokenized["ok"]:
		return []
	return tokenized["tokens"]


static func _normalise_round_trip_tokens(tokens: Array) -> Array:
	var drop: Array = []
	drop.resize(tokens.size())
	drop.fill(false)
	var stack: Array = []
	for index in range(tokens.size()):
		var token = tokens[index]
		if token.type != Tokenizer.TOKEN_PUNCTUATION:
			continue
		if token.text == "(":
			var is_grouping := true
			if index > 0:
				var previous = tokens[index - 1]
				if previous.type == Tokenizer.TOKEN_IDENTIFIER:
					is_grouping = _is_grouping_keyword(str(previous.text))
				elif previous.text == ")" or previous.text == "]" or previous.text == "}":
					is_grouping = false
			stack.append({"index": index, "grouping": is_grouping})
		elif token.text == ")":
			if not stack.is_empty():
				var open = stack.pop_back()
				if bool(open["grouping"]):
					drop[int(open["index"])] = true
					drop[index] = true
	var result: Array = []
	for index in range(tokens.size()):
		if drop[index]:
			continue
		var token = tokens[index]
		var text := str(token.text)
		if token.type == Tokenizer.TOKEN_IDENTIFIER and Catalog._is_generated_loop_variable(text):
			text = "__i"
		if text == token.text:
			result.append(token)
		else:
			result.append(Tokenizer.Token.new(
				token.type,
				text,
				token.start_offset,
				token.end_offset,
				token.line,
				token.column,
				token.end_line,
				token.end_column
			))
	return result


static func _is_grouping_keyword(text: String) -> bool:
	return text in [
		"if",
		"elif",
		"while",
		"for",
		"in",
		"not",
		"and",
		"or",
		"return",
		"assert",
		"await",
		"yield",
		"match",
		"when",
		"is",
		"as",
		"true",
		"false",
		"null",
	]


static func _token_arrays_equal(left: Array, right: Array) -> bool:
	if left.size() != right.size():
		return false
	for index in range(left.size()):
		if not _tokens_equal_pair(left[index], right[index]):
			return false
	return true


static func _tokens_equal_pair(left, right) -> bool:
	if left.type == Tokenizer.TOKEN_STRING and right.type == Tokenizer.TOKEN_STRING:
		var left_decoded := _decode_string_literal(left.text)
		var right_decoded := _decode_string_literal(right.text)
		if left_decoded["ok"] and right_decoded["ok"]:
			return left_decoded["value"] == right_decoded["value"]
		return left.text == right.text
	return left.type == right.type and left.text == right.text


static func _decode_string_literal(text: String) -> Dictionary:
	if text.length() < 2:
		return {"ok": false, "value": ""}
	var prefix := ""
	var quote_index := 0
	var first := text[0]
	if first == "r" or first == "R" or first == "&" or first == "^":
		prefix = first
		quote_index = 1
	if prefix != "":
		return {"ok": false, "value": ""}
	if quote_index >= text.length():
		return {"ok": false, "value": ""}
	var quote := text[quote_index]
	if quote != "\"" and quote != "'":
		return {"ok": false, "value": ""}
	var triple := false
	var content_start := quote_index + 1
	if (
		quote_index + 2 < text.length()
		and text[quote_index + 1] == quote
		and text[quote_index + 2] == quote
	):
		triple = true
		content_start = quote_index + 3
	var quote_length := 3 if triple else 1
	if text.length() < content_start + quote_length:
		return {"ok": false, "value": ""}
	var content_end := text.length() - quote_length
	for index in range(quote_length):
		if text[content_end + index] != quote:
			return {"ok": false, "value": ""}
	var inner := text.substr(content_start, content_end - content_start)
	return _decode_escapes(inner)


static func _decode_escapes(inner: String) -> Dictionary:
	var result := ""
	var index := 0
	while index < inner.length():
		var character := inner[index]
		if character != "\\":
			result += character
			index += 1
			continue
		if index + 1 >= inner.length():
			return {"ok": false, "value": ""}
		var next := inner[index + 1]
		match next:
			"n":
				result += "\n"
				index += 2
			"r":
				result += "\r"
				index += 2
			"t":
				result += "\t"
				index += 2
			"a":
				result += String.chr(7)
				index += 2
			"b":
				result += String.chr(8)
				index += 2
			"f":
				result += String.chr(12)
				index += 2
			"v":
				result += String.chr(11)
				index += 2
			"\\":
				result += "\\"
				index += 2
			"'":
				result += "'"
				index += 2
			"\"":
				result += "\""
				index += 2
			"\n":
				index += 2
			"\r":
				if index + 2 < inner.length() and inner[index + 2] == "\n":
					index += 3
				else:
					index += 2
			"x":
				if index + 3 >= inner.length():
					return {"ok": false, "value": ""}
				var hex := inner.substr(index + 2, 2)
				if not hex.is_valid_hex_number():
					return {"ok": false, "value": ""}
				result += String.chr(hex.hex_to_int())
				index += 4
			"u":
				if index + 5 >= inner.length():
					return {"ok": false, "value": ""}
				var hex := inner.substr(index + 2, 4)
				if not hex.is_valid_hex_number():
					return {"ok": false, "value": ""}
				result += String.chr(hex.hex_to_int())
				index += 6
			"U":
				if index + 9 >= inner.length():
					return {"ok": false, "value": ""}
				var hex := inner.substr(index + 2, 8)
				if not hex.is_valid_hex_number():
					return {"ok": false, "value": ""}
				result += String.chr(hex.hex_to_int())
				index += 10
			_:
				result += next
				index += 2
	return {"ok": true, "value": result}


static func _quote_string(value: String) -> String:
	var escaped := value.replace("\\", "\\\\")
	escaped = escaped.replace("'", "\\'")
	escaped = escaped.replace("\n", "\\n")
	escaped = escaped.replace("\r", "\\r")
	escaped = escaped.replace("\t", "\\t")
	escaped = escaped.replace(String.chr(7), "\\a")
	escaped = escaped.replace(String.chr(8), "\\b")
	escaped = escaped.replace(String.chr(12), "\\f")
	escaped = escaped.replace(String.chr(11), "\\v")
	return "'%s'" % escaped


static func _offset_map_for_span(start_offset: int, length: int) -> Array:
	var offset_map: Array = []
	for index in range(length):
		offset_map.append(start_offset + index)
	return offset_map


static func _adjust_bindings(bindings: Dictionary, base_offset: int) -> Dictionary:
	var result: Dictionary = {}
	for key in bindings:
		result[key] = _adjust_binding(bindings[key], base_offset)
	return result


static func _adjust_binding(binding: Catalog.Binding, base_offset: int) -> Catalog.Binding:
	var adjusted := Catalog.Binding.new(
		binding.name,
		binding.source,
		binding.start_offset + base_offset,
		binding.end_offset + base_offset,
		binding.token_type,
		binding.value_template_id,
		{}
	)
	for key in binding.nested_bindings:
		adjusted.nested_bindings[key] = _adjust_binding(binding.nested_bindings[key], base_offset)
	return adjusted


static func _adjust_candidate(
	candidate: Catalog.MatchResult,
	base_offset: int,
	end_offset: int
) -> Catalog.MatchResult:
	var adjusted := Catalog.MatchResult.new()
	adjusted.status = candidate.status
	adjusted.source = candidate.source
	adjusted.template_id = candidate.template_id
	adjusted.block_name = candidate.block_name
	adjusted.bindings = _adjust_bindings(candidate.bindings, base_offset)
	adjusted.fixed_arguments = candidate.fixed_arguments.duplicate(true)
	adjusted.candidate_ids = candidate.candidate_ids.duplicate()
	adjusted.candidates = candidate.candidates.duplicate()
	adjusted.message = candidate.message
	adjusted.start_offset = base_offset
	adjusted.end_offset = end_offset
	adjusted.errors = candidate.errors.duplicate(true)
	return adjusted


static func _dedent_source(source: String) -> Dictionary:
	var lines := _line_spans(source)
	var common := ""
	var has_common := false
	for line in lines:
		var content: String = line["content"]
		if content.strip_edges().is_empty():
			continue
		var leading := _leading_whitespace(content)
		if not has_common:
			common = leading
			has_common = true
		else:
			common = _common_prefix(common, leading)
	if not has_common:
		common = ""

	var dedented := ""
	var map: Array = []
	for line in lines:
		var content: String = line["content"]
		var line_start: int = int(line["start"])
		var content_end: int = int(line["content_end"])
		var line_end: int = int(line["end"])
		var leading := _leading_whitespace(content)
		var remove_count := 0
		if not common.is_empty():
			if content.begins_with(common):
				remove_count = common.length()
			elif content.strip_edges().is_empty():
				remove_count = mini(leading.length(), common.length())
		var kept_start := line_start + remove_count
		var dedented_line_start := dedented.length()
		for offset in range(kept_start, content_end):
			dedented += source[offset]
			map.append(offset)
		for offset in range(content_end, line_end):
			dedented += source[offset]
			map.append(offset)
		if map.size() > dedented_line_start:
			map[dedented_line_start] = line_start
	map.append(source.length())
	return {"source": dedented, "map": map}


static func _line_spans(source: String) -> Array:
	var result: Array = []
	var length := source.length()
	var line_start := 0
	var index := 0
	while index < length:
		var character := source[index]
		if character == "\r" or character == "\n":
			var content_end := index
			if character == "\r" and index + 1 < length and source[index + 1] == "\n":
				index += 2
			else:
				index += 1
			result.append({
				"content": source.substr(line_start, content_end - line_start),
				"start": line_start,
				"content_end": content_end,
				"end": index,
			})
			line_start = index
		else:
			index += 1
	if line_start < length:
		result.append({
			"content": source.substr(line_start, length - line_start),
			"start": line_start,
			"content_end": length,
			"end": length,
		})
	return result


static func _common_prefix(left: String, right: String) -> String:
	var limit := mini(left.length(), right.length())
	var index := 0
	while index < limit and left[index] == right[index]:
		index += 1
	return left.substr(0, index)


static func _leading_whitespace(text: String) -> String:
	var index := 0
	while index < text.length():
		var character := text[index]
		if character != " " and character != "\t" and character != "\f":
			break
		index += 1
	return text.substr(0, index)


static func _map_errors(errors: Array, map: Array) -> Array:
	var result: Array = []
	for error in errors:
		var copy: Dictionary = error.duplicate(true)
		if copy.has("offset"):
			copy["offset"] = _map_offset(map, int(copy["offset"]))
		result.append(copy)
	return result


static func _map_offset(map: Array, offset: int) -> int:
	if map.is_empty():
		return offset
	var index := clampi(offset, 0, map.size() - 1)
	return int(map[index])


static func validate_source_coverage(body_source: String, items: Array) -> Dictionary:
	var ranges: Array = []
	for item in items:
		ranges.append(_coverage_range_for(item))
	var range_result: Dictionary = SourceCoverage.validate_ranges(body_source, ranges)
	var errors: Array = range_result["errors"].duplicate(true)
	var ordered: Array = ranges.duplicate()
	ordered.sort_custom(func(a, b):
		if int(a["start_offset"]) == int(b["start_offset"]):
			return int(a["end_offset"]) < int(b["end_offset"])
		return int(a["start_offset"]) < int(b["start_offset"])
	)
	var cursor := 0
	for range_entry in ordered:
		var start_offset := int(range_entry["start_offset"])
		var end_offset := int(range_entry["end_offset"])
		if start_offset > cursor:
			var gap := body_source.substr(cursor, start_offset - cursor)
			if gap.strip_edges().is_empty():
				errors.append({
					"code": "uncovered_span",
					"message": "Source between offsets %d..%d is not represented by a result item." % [cursor, start_offset],
					"start_offset": cursor,
					"end_offset": start_offset,
					"text": gap,
				})
		cursor = maxi(cursor, end_offset)
	if cursor < body_source.length():
		var trailing := body_source.substr(cursor)
		if trailing.strip_edges().is_empty():
			errors.append({
				"code": "uncovered_span",
				"message": "Source between offsets %d..%d is not represented by a result item." % [cursor, body_source.length()],
				"start_offset": cursor,
				"end_offset": body_source.length(),
				"text": trailing,
			})
	return {
		"complete": errors.is_empty(),
		"errors": errors,
		"range_count": ranges.size(),
		"uncovered_ranges": range_result["uncovered_ranges"].duplicate(true),
		"overlapping_ranges": range_result["overlapping_ranges"].duplicate(true),
	}


static func _coverage_range_for(item) -> Dictionary:
	if item is Dictionary:
		return {
			"start_offset": int(item.get("start_offset", 0)),
			"end_offset": int(item.get("end_offset", 0)),
			"kind": str(item.get("kind", "")),
		}
	if item == null:
		return {"start_offset": 0, "end_offset": 0, "kind": ""}
	return {
		"start_offset": int(item.get("start_offset")),
		"end_offset": int(item.get("end_offset")),
		"kind": str(item.get("kind")),
	}
