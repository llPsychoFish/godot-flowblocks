extends RefCounted
## Phase 4D exact template catalog and match result contract.
##
## This module stores the initial supported template set and a small catalog
## level matcher used to test the templates independently. It does not parse
## a function body, build AST nodes, or change script generation behavior.

const Tokenizer = preload("res://addons/block_code/script_sync/gdscript_tokenizer.gd")
const BlocksCatalog = preload("res://addons/block_code/code_generation/blocks_catalog.gd")
const VariableDefinition = preload("res://addons/block_code/code_generation/variable_definition.gd")

const STATUS_MATCHED := &"matched"
const STATUS_AMBIGUOUS := &"ambiguous"
const STATUS_UNSUPPORTED := &"unsupported"
const STATUS_ERROR := &"error"

const KIND_STATEMENT := "statement"
const KIND_VALUE := "value"
const KIND_MULTILINE := "multiline"

const DYNAMIC_VARIABLE_SETTER := "variable_setter"


static var _templates: Array = []


class Binding:
	extends RefCounted
	var name: String = ""
	var source: String = ""
	var start_offset: int = 0
	var end_offset: int = 0
	var token_type: String = ""
	var value_template_id: String = ""
	var nested_bindings: Dictionary = {}

	func _init(
		p_name: String = "",
		p_source: String = "",
		p_start_offset: int = 0,
		p_end_offset: int = 0,
		p_token_type: String = "",
		p_value_template_id: String = "",
		p_nested_bindings: Dictionary = {}
	) -> void:
		name = p_name
		source = p_source
		start_offset = p_start_offset
		end_offset = p_end_offset
		token_type = p_token_type
		value_template_id = p_value_template_id
		nested_bindings = p_nested_bindings


class Template:
	extends RefCounted
	var id: String = ""
	var block_name: String = ""
	var block_name_pattern: String = ""
	var dynamic_kind: String = ""
	var kind: String = KIND_STATEMENT
	var result_type: String = ""
	var source_template: String = ""
	var parameter_types: Dictionary = {}
	var fixed_arguments: Dictionary = {}
	var target_node_class: String = ""
	var positive_fixture: String = ""
	var negative_fixture: String = ""
	var fixture_context: Dictionary = {}

	func resolved_block_name(bindings: Dictionary) -> String:
		if dynamic_kind == DYNAMIC_VARIABLE_SETTER:
			if not bindings.has("var_name"):
				return ""
			var binding: Binding = bindings["var_name"]
			return block_name_pattern % binding.source
		return block_name


class MatchResult:
	extends RefCounted
	var status: StringName = STATUS_UNSUPPORTED
	var source: String = ""
	var template_id: String = ""
	var block_name: String = ""
	var bindings: Dictionary = {}
	var fixed_arguments: Dictionary = {}
	var candidate_ids: Array = []
	var candidates: Array = []
	var message: String = ""
	var start_offset: int = 0
	var end_offset: int = 0
	var errors: Array = []

	func is_matched() -> bool:
		return status == STATUS_MATCHED

	func is_ambiguous() -> bool:
		return status == STATUS_AMBIGUOUS

	func is_unsupported() -> bool:
		return status == STATUS_UNSUPPORTED

	func is_error() -> bool:
		return status == STATUS_ERROR


static func get_templates() -> Array:
	if _templates.is_empty():
		_templates = _build_templates()
	return _templates


static func resolve_block_name(template: Template, bindings: Dictionary) -> String:
	return template.resolved_block_name(bindings)


static func matched_result(
	template: Template,
	source: String,
	bindings: Dictionary,
	start_offset: int = 0,
	end_offset: int = -1
) -> MatchResult:
	var result := MatchResult.new()
	result.status = STATUS_MATCHED
	result.source = source
	result.template_id = template.id
	result.block_name = template.resolved_block_name(bindings)
	result.bindings = bindings
	result.fixed_arguments = template.fixed_arguments.duplicate(true)
	result.start_offset = start_offset
	result.end_offset = source.length() if end_offset < 0 else end_offset
	return result


static func unsupported_result(source: String, message: String = "No template matched.") -> MatchResult:
	var result := MatchResult.new()
	result.status = STATUS_UNSUPPORTED
	result.source = source
	result.message = message
	result.end_offset = source.length()
	return result


static func ambiguous_result(source: String, matches: Array) -> MatchResult:
	var result := MatchResult.new()
	result.status = STATUS_AMBIGUOUS
	result.source = source
	result.candidates = matches
	for match_result in matches:
		result.candidate_ids.append(match_result.template_id)
	result.message = "Multiple templates matched: %s" % ", ".join(result.candidate_ids)
	result.end_offset = source.length()
	return result


static func error_result(source: String, errors: Array) -> MatchResult:
	var result := MatchResult.new()
	result.status = STATUS_ERROR
	result.source = source
	result.errors = errors.duplicate(true)
	result.message = "Source analysis failed."
	result.end_offset = source.length()
	return result


static func match_source(source: String, context: Dictionary = {}) -> MatchResult:
	_ensure_catalog()

	var tokenizer = Tokenizer.new()
	var source_tokens: Array = tokenizer.tokenize(source)
	if not tokenizer.errors.is_empty():
		return error_result(source, tokenizer.errors)

	var matches: Array = []
	var match_memo: Dictionary = {}
	var templates: Array = get_templates()
	for template in templates:
		if not _template_applicable(template, context):
			continue
		var binding_sets: Array = []
		if template.kind == KIND_MULTILINE:
			binding_sets = _match_multiline_template(template, source, context, match_memo)
		else:
			var code_tokens := _filter_newline_tokens(source_tokens)
			binding_sets = _match_template_tokens(template, code_tokens, context, source, 0, match_memo)
		for bindings in binding_sets:
			if template.dynamic_kind == DYNAMIC_VARIABLE_SETTER:
				if not _is_managed_variable(template, bindings, context):
					continue
			matches.append(matched_result(template, source, bindings))

	if matches.size() == 1:
		return matches[0]
	if matches.size() > 1:
		return ambiguous_result(source, matches)
	return unsupported_result(source)


static func _ensure_catalog() -> void:
	BlocksCatalog.setup()


static func _filter_newline_tokens(tokens: Array) -> Array:
	var result: Array = []
	for token in tokens:
		if token.type != Tokenizer.TOKEN_NEWLINE:
			result.append(token)
	return result


static func _template_applicable(template: Template, context: Dictionary) -> bool:
	var node_class := str(context.get("node_class", ""))
	if node_class.is_empty():
		return true
	if template.target_node_class.is_empty():
		return true
	if template.target_node_class == node_class:
		return true
	var parents: Array = BlocksCatalog.get_parents(node_class)
	return template.target_node_class in parents


static func _managed_variables(context: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	var raw_variables = context.get("managed_variables", {})
	if raw_variables is Dictionary:
		for variable_name in raw_variables.keys():
			result[str(variable_name)] = _coerce_variable_type(raw_variables[variable_name])
	elif raw_variables is Array:
		for item in raw_variables:
			if item is VariableDefinition:
				result[str(item.var_name)] = int(item.var_type)
			elif item is Dictionary:
				var variable_name := str(item.get("var_name", item.get("name", "")))
				if variable_name.is_empty():
					continue
				var variable_type = item.get("var_type", item.get("type", TYPE_NIL))
				result[variable_name] = _coerce_variable_type(variable_type)
			elif item is String:
				result[item] = TYPE_NIL
	return result


static func _coerce_variable_type(value: Variant) -> int:
	if value is int:
		return int(value)
	return TYPE_NIL


static func _managed_variable_type(context: Dictionary, variable_name: String) -> String:
	var variables := _managed_variables(context)
	if not variables.has(variable_name):
		return ""
	return _type_name(int(variables[variable_name]))


static func _type_name(type_id: int) -> String:
	match type_id:
		TYPE_STRING:
			return "STRING"
		TYPE_INT:
			return "INT"
		TYPE_FLOAT:
			return "FLOAT"
		TYPE_BOOL:
			return "BOOL"
		TYPE_VECTOR2:
			return "VECTOR2"
	return ""


static func _type_compatible(actual_type: String, expected_type: String) -> bool:
	if actual_type.is_empty() or expected_type.is_empty():
		return false
	if actual_type == expected_type:
		return true
	if expected_type == "FLOAT" and actual_type == "INT":
		return true
	return false


static func _literal_type(token) -> String:
	if token.type == Tokenizer.TOKEN_STRING:
		return "STRING"
	if token.type == Tokenizer.TOKEN_NUMBER:
		if token.text.contains(".") or token.text.contains("e") or token.text.contains("E"):
			return "FLOAT"
		return "INT"
	if token.type == Tokenizer.TOKEN_IDENTIFIER:
		if token.text == "true" or token.text == "false":
			return "BOOL"
	return ""


static func _signed_number_literal_type(slice: Array) -> String:
	if slice.size() != 2:
		return ""
	var sign_token = slice[0]
	if sign_token.type != Tokenizer.TOKEN_OPERATOR or sign_token.text != "-":
		return ""
	var number_token = slice[1]
	if number_token.type != Tokenizer.TOKEN_NUMBER:
		return ""
	return _literal_type(number_token)


static func _is_managed_variable(
	template: Template,
	bindings: Dictionary,
	context: Dictionary
) -> bool:
	if not bindings.has("var_name"):
		return false
	var binding: Binding = bindings["var_name"]
	var variables := _managed_variables(context)
	if not variables.has(binding.source):
		return false
	return not _type_name(int(variables[binding.source])).is_empty()


static func _match_template_tokens(
	template: Template,
	tokens: Array,
	context: Dictionary,
	source_text: String,
	base_offset: int,
	memo: Dictionary
) -> Array:
	if tokens.is_empty():
		return []
	var memo_key := "%s|%s|%d|%d|%d" % [
		template.id,
		source_text,
		base_offset,
		int(tokens[0].start_offset),
		int(tokens[tokens.size() - 1].end_offset),
	]
	if memo.has(memo_key):
		var cached = memo[memo_key]
		if cached == null:
			return []
		return cached
	memo[memo_key] = null
	var items: Array = _pattern_items(template.source_template)
	var result: Array = _match_items(
		template,
		tokens,
		0,
		items,
		0,
		source_text,
		base_offset,
		{},
		context,
		memo
	)
	memo[memo_key] = result
	return result


static func _match_items(
	template: Template,
	tokens: Array,
	token_index: int,
	items: Array,
	item_index: int,
	source_text: String,
	base_offset: int,
	bindings: Dictionary,
	context: Dictionary,
	memo: Dictionary
) -> Array:
	if item_index >= items.size():
		if token_index == tokens.size():
			return [bindings]
		return []

	var item: Dictionary = items[item_index]
	if item["kind"] == "literal":
		if token_index >= tokens.size():
			return []
		var token = tokens[token_index]
		if not _literal_token_matches(item, token):
			return []
		return _match_items(
			template,
			tokens,
			token_index + 1,
			items,
			item_index + 1,
			source_text,
			base_offset,
			bindings,
			context,
			memo
		)

	var parameter_name := str(item["name"])
	var allowed_type := str(template.parameter_types.get(parameter_name, ""))
	var results: Array = []
	for end_index in range(token_index + 1, tokens.size() + 1):
		var slice: Array = tokens.slice(token_index, end_index)
		var slice_bindings: Array = _bind_placeholder(
			template,
			parameter_name,
			allowed_type,
			slice,
			source_text,
			base_offset,
			bindings,
			context,
			memo
		)
		for binding in slice_bindings:
			var next_bindings: Dictionary = bindings.duplicate()
			next_bindings[parameter_name] = binding
			results.append_array(_match_items(
				template,
				tokens,
				end_index,
				items,
				item_index + 1,
				source_text,
				base_offset,
				next_bindings,
				context,
				memo
			))
	return results


static func _literal_token_matches(item: Dictionary, token) -> bool:
	if token.type != item["type"]:
		return false
	if token.text == item["text"]:
		return true
	if item["type"] == Tokenizer.TOKEN_IDENTIFIER and item["text"] == "__i":
		return _is_generated_loop_variable(token.text)
	return false


static func _is_generated_loop_variable(text: String) -> bool:
	if not text.begins_with("__i_"):
		return false
	var suffix := text.substr(4)
	if suffix.is_empty():
		return false
	for index in range(suffix.length()):
		var character := suffix[index]
		if character < "0" or character > "9":
			return false
	return true


static func _is_wrapped_in_parentheses(slice: Array) -> bool:
	if slice.size() < 2:
		return false
	if slice[0].text != "(" or slice[slice.size() - 1].text != ")":
		return false
	var depth := 0
	for index in range(slice.size()):
		var text: String = str(slice[index].text)
		if text == "(":
			depth += 1
		elif text == ")":
			depth -= 1
			if depth < 0:
				return false
			if depth == 0 and index != slice.size() - 1:
				return false
	return depth == 0


static func _candidate_binding_slices(slice: Array) -> Array:
	var candidates: Array = []
	var current: Array = slice
	while not current.is_empty():
		candidates.append(current)
		if not _is_wrapped_in_parentheses(current):
			break
		current = current.slice(1, current.size() - 1)
	return candidates


static func _bind_placeholder(
	template: Template,
	parameter_name: String,
	allowed_spec: String,
	slice: Array,
	source_text: String,
	base_offset: int,
	bindings: Dictionary,
	context: Dictionary,
	memo: Dictionary
) -> Array:
	if slice.is_empty():
		return []

	if allowed_spec == "identifier":
		if slice.size() != 1:
			return []
		var identifier_token = slice[0]
		if identifier_token.type != Tokenizer.TOKEN_IDENTIFIER:
			return []
		if identifier_token.text == "true" or identifier_token.text == "false":
			return []
		return [_make_span_binding(parameter_name, slice, source_text, base_offset)]

	var expected_type := ""
	var literal_only := false
	if allowed_spec == "variable_value":
		if template.dynamic_kind != DYNAMIC_VARIABLE_SETTER:
			return []
		if not bindings.has("var_name"):
			return []
		var variable_binding: Binding = bindings["var_name"]
		expected_type = _managed_variable_type(context, variable_binding.source)
		if expected_type.is_empty():
			return []
	elif allowed_spec.begins_with("literal:"):
		expected_type = allowed_spec.substr("literal:".length())
		literal_only = true
	elif allowed_spec.begins_with("value:"):
		expected_type = allowed_spec.substr("value:".length())
	else:
		return []

	if expected_type.is_empty():
		return []

	var results: Array = []
	for candidate_slice in _candidate_binding_slices(slice):
		if candidate_slice.size() == 1:
			var token = candidate_slice[0]
			var literal_type := _literal_type(token)
			if not literal_type.is_empty():
				if _type_compatible(literal_type, expected_type):
					results.append(_make_span_binding(
						parameter_name, candidate_slice, source_text, base_offset
					))
				continue
			if literal_only:
				continue
			if token.type == Tokenizer.TOKEN_IDENTIFIER:
				var variable_type := _managed_variable_type(context, token.text)
				if not variable_type.is_empty() and _type_compatible(variable_type, expected_type):
					results.append(_make_span_binding(
						parameter_name, candidate_slice, source_text, base_offset
					))
					continue
		elif candidate_slice.size() == 2:
			var signed_type := _signed_number_literal_type(candidate_slice)
			if not signed_type.is_empty():
				if _type_compatible(signed_type, expected_type):
					var signed_binding := _make_span_binding(
						parameter_name, candidate_slice, source_text, base_offset
					)
					signed_binding.token_type = Tokenizer.TOKEN_NUMBER
					results.append(signed_binding)
				continue

		if literal_only:
			continue

		for value_template in get_templates():
			if value_template.kind != KIND_VALUE:
				continue
			if not _type_compatible(value_template.result_type, expected_type):
				continue
			if not _template_applicable(value_template, context):
				continue
			var value_bindings: Array = _match_template_tokens(
				value_template, candidate_slice, context, source_text, base_offset, memo
			)
			for nested_bindings in value_bindings:
				var binding := Binding.new(
					parameter_name,
					_binding_source(candidate_slice, source_text),
					base_offset + int(candidate_slice[0].start_offset),
					base_offset + int(candidate_slice[candidate_slice.size() - 1].end_offset),
					str(candidate_slice[0].type),
					value_template.id,
					nested_bindings
				)
				results.append(binding)
	return results


static func _make_span_binding(
	parameter_name: String,
	slice: Array,
	source_text: String,
	base_offset: int
) -> Binding:
	var first_token = slice[0]
	var last_token = slice[slice.size() - 1]
	return Binding.new(
		parameter_name,
		_binding_source(slice, source_text),
		base_offset + int(first_token.start_offset),
		base_offset + int(last_token.end_offset),
		str(first_token.type)
	)


static func _binding_source(slice: Array, source_text: String) -> String:
	var start_offset: int = int(slice[0].start_offset)
	var end_offset: int = int(slice[slice.size() - 1].end_offset)
	return source_text.substr(start_offset, end_offset - start_offset)


static func _pattern_items(pattern: String) -> Array:
	var items: Array = []
	var index := 0
	var length := pattern.length()
	var literal_text := ""
	while index < length:
		var character := pattern[index]
		if character == "{":
			if not literal_text.is_empty():
				_append_literal_items(items, literal_text)
				literal_text = ""
			var close_index := pattern.find("}", index + 1)
			if close_index == -1:
				_append_literal_items(items, pattern.substr(index))
				break
			items.append({
				"kind": "placeholder",
				"name": pattern.substr(index + 1, close_index - index - 1),
			})
			index = close_index + 1
			continue
		literal_text += character
		index += 1
	if not literal_text.is_empty():
		_append_literal_items(items, literal_text)
	return items


static func _append_literal_items(items: Array, literal_text: String) -> void:
	var tokenizer = Tokenizer.new()
	var tokens: Array = tokenizer.tokenize(literal_text)
	for token in tokens:
		if token.type == Tokenizer.TOKEN_NEWLINE:
			continue
		items.append({
			"kind": "literal",
			"type": token.type,
			"text": token.text,
		})


static func _match_multiline_template(
	template: Template,
	source: String,
	context: Dictionary,
	memo: Dictionary
) -> Array:
	var source_lines := _original_line_spans(source)
	var template_lines := _split_template_lines(template.source_template)
	if source_lines.size() != template_lines.size():
		return []
	if source_lines.is_empty():
		return []

	var results: Array = [{}]
	for line_index in range(template_lines.size()):
		var line_info: Dictionary = source_lines[line_index]
		var line_text := str(line_info["text"])
		var line_start_offset := int(line_info["start"])
		var tokenizer = Tokenizer.new()
		var raw_tokens: Array = tokenizer.tokenize(line_text)
		if not tokenizer.errors.is_empty():
			return []
		var line_tokens := _filter_newline_tokens(raw_tokens)
		var line_items: Array = _pattern_items(template_lines[line_index])
		var next_results: Array = []
		for bindings in results:
			var line_matches: Array = _match_items(
				template,
				line_tokens,
				0,
				line_items,
				0,
				line_text,
				line_start_offset,
				bindings,
				context,
				memo
			)
			next_results.append_array(line_matches)
		results = next_results
		if results.is_empty():
			return []
	return results


static func _original_line_spans(source: String) -> Array:
	var result: Array = []
	var length := source.length()
	if length == 0:
		return result
	var line_start := 0
	var index := 0
	while index < length:
		var character := source[index]
		if character == "\r" or character == "\n":
			result.append({
				"text": source.substr(line_start, index - line_start),
				"start": line_start,
			})
			if character == "\r" and index + 1 < length and source[index + 1] == "\n":
				index += 2
			else:
				index += 1
			line_start = index
		else:
			index += 1
	if line_start < length:
		result.append({
			"text": source.substr(line_start, length - line_start),
			"start": line_start,
		})
	return result


static func _split_template_lines(text: String) -> Array:
	var result: Array = []
	for line_info in _original_line_spans(text):
		result.append(str(line_info["text"]))
	return result


static func _build_templates() -> Array:
	var templates: Array = []
	templates.append(_template({
		"id": "print",
		"block_name": "print",
		"kind": KIND_STATEMENT,
		"source_template": "print({text})",
		"parameter_types": {"text": "value:STRING"},
		"positive_fixture": "print(\"hello\")",
		"negative_fixture": "print()",
	}))
	templates.append(_template({
		"id": "move_and_slide",
		"block_name": "characterbody2d_move_and_slide",
		"kind": KIND_STATEMENT,
		"source_template": "move_and_slide()",
		"target_node_class": "CharacterBody2D",
		"positive_fixture": "move_and_slide()",
		"negative_fixture": "move_and_slide(1)",
		"fixture_context": {"node_class": "CharacterBody2D"},
	}))
	templates.append(_template({
		"id": "queue_free",
		"block_name": "queue_free",
		"kind": KIND_STATEMENT,
		"source_template": "queue_free()",
		"positive_fixture": "queue_free()",
		"negative_fixture": "queue_free(1)",
	}))
	templates.append(_template({
		"id": "add_to_group",
		"block_name": "add_to_group",
		"kind": KIND_STATEMENT,
		"source_template": "add_to_group({group})",
		"parameter_types": {"group": "value:STRING"},
		"positive_fixture": "add_to_group(\"enemies\")",
		"negative_fixture": "add_to_group(1)",
	}))
	templates.append(_template({
		"id": "break",
		"block_name": "break",
		"kind": KIND_STATEMENT,
		"source_template": "break",
		"positive_fixture": "break",
		"negative_fixture": "break 1",
	}))
	templates.append(_template({
		"id": "continue",
		"block_name": "continue",
		"kind": KIND_STATEMENT,
		"source_template": "continue",
		"positive_fixture": "continue",
		"negative_fixture": "continue 1",
	}))
	templates.append(_template({
		"id": "audio_stop",
		"block_name": "audiostreamplayer_stop",
		"kind": KIND_STATEMENT,
		"source_template": "stop()",
		"target_node_class": "AudioStreamPlayer",
		"positive_fixture": "stop()",
		"negative_fixture": "stop(1)",
		"fixture_context": {"node_class": "AudioStreamPlayer"},
	}))
	templates.append(_template({
		"id": "animation_stop",
		"block_name": "animationplayer_stop",
		"kind": KIND_STATEMENT,
		"source_template": "stop()",
		"target_node_class": "AnimationPlayer",
		"positive_fixture": "stop()",
		"negative_fixture": "stop(1)",
		"fixture_context": {"node_class": "AnimationPlayer"},
	}))
	templates.append(_template({
		"id": "CanvasItem_set_visible",
		"block_name": "CanvasItem_set_visible",
		"kind": KIND_STATEMENT,
		"source_template": "visible = {value}",
		"parameter_types": {"value": "value:BOOL"},
		"target_node_class": "CanvasItem",
		"positive_fixture": "visible = true",
		"negative_fixture": "visible = 1",
		"fixture_context": {"node_class": "CanvasItem"},
	}))
	templates.append(_template({
		"id": "AudioStreamPlayer_set_stream_paused",
		"block_name": "AudioStreamPlayer_set_stream_paused",
		"kind": KIND_STATEMENT,
		"source_template": "stream_paused = {value}",
		"parameter_types": {"value": "value:BOOL"},
		"target_node_class": "AudioStreamPlayer",
		"positive_fixture": "stream_paused = false",
		"negative_fixture": "stream_paused = 0",
		"fixture_context": {"node_class": "AudioStreamPlayer"},
	}))
	templates.append(_template({
		"id": "CPUParticles2D_set_emitting",
		"block_name": "CPUParticles2D_set_emitting",
		"kind": KIND_STATEMENT,
		"source_template": "emitting = {value}",
		"parameter_types": {"value": "value:BOOL"},
		"target_node_class": "CPUParticles2D",
		"positive_fixture": "emitting = true",
		"negative_fixture": "emitting = 1",
		"fixture_context": {"node_class": "CPUParticles2D"},
	}))
	templates.append(_template({
		"id": "RigidBody2D_set_mass",
		"block_name": "RigidBody2D_set_mass",
		"kind": KIND_STATEMENT,
		"source_template": "mass = {value}",
		"parameter_types": {"value": "value:FLOAT"},
		"target_node_class": "RigidBody2D",
		"positive_fixture": "mass = 2.0",
		"negative_fixture": "mass = \"heavy\"",
		"fixture_context": {"node_class": "RigidBody2D"},
	}))
	templates.append(_template({
		"id": "RigidBody2D_set_angular_velocity",
		"block_name": "RigidBody2D_set_angular_velocity",
		"kind": KIND_STATEMENT,
		"source_template": "angular_velocity = {value}",
		"parameter_types": {"value": "value:FLOAT"},
		"target_node_class": "RigidBody2D",
		"positive_fixture": "angular_velocity = 3.5",
		"negative_fixture": "angular_velocity = true",
		"fixture_context": {"node_class": "RigidBody2D"},
	}))
	templates.append(_template({
		"id": "Node2D_set_rotation_degrees",
		"block_name": "Node2D_set_rotation_degrees",
		"kind": KIND_STATEMENT,
		"source_template": "rotation_degrees = {value}",
		"parameter_types": {"value": "value:FLOAT"},
		"target_node_class": "Node2D",
		"positive_fixture": "rotation_degrees = 45",
		"negative_fixture": "rotation_degrees = \"45\"",
		"fixture_context": {"node_class": "Node2D"},
	}))
	templates.append(_template({
		"id": "variable_setter",
		"dynamic_kind": DYNAMIC_VARIABLE_SETTER,
		"block_name_pattern": "set_var_%s",
		"kind": KIND_STATEMENT,
		"source_template": "{var_name} = {value}",
		"parameter_types": {"var_name": "identifier", "value": "variable_value"},
		"positive_fixture": "score = 1",
		"negative_fixture": "score =",
		"fixture_context": {"managed_variables": {"score": TYPE_INT}},
	}))
	templates.append(_template({
		"id": "is_on_floor",
		"block_name": "characterbody2d_is_on_floor",
		"kind": KIND_VALUE,
		"result_type": "BOOL",
		"source_template": "is_on_floor()",
		"target_node_class": "CharacterBody2D",
		"positive_fixture": "is_on_floor()",
		"negative_fixture": "is_on_floor(1)",
		"fixture_context": {"node_class": "CharacterBody2D"},
	}))
	templates.append(_template({
		"id": "input_action_pressed",
		"block_name": "is_input_actioned",
		"kind": KIND_VALUE,
		"result_type": "BOOL",
		"source_template": "Input.is_action_pressed({action_name})",
		"parameter_types": {"action_name": "literal:STRING"},
		"fixed_arguments": {"action": "pressed"},
		"positive_fixture": "Input.is_action_pressed('move_left')",
		"negative_fixture": "Input.is_action_pressed(1)",
	}))
	templates.append(_template({
		"id": "input_action_just_pressed",
		"block_name": "is_input_actioned",
		"kind": KIND_VALUE,
		"result_type": "BOOL",
		"source_template": "Input.is_action_just_pressed({action_name})",
		"parameter_types": {"action_name": "literal:STRING"},
		"fixed_arguments": {"action": "just_pressed"},
		"positive_fixture": "Input.is_action_just_pressed('jump')",
		"negative_fixture": "Input.is_action_just_pressed(1)",
	}))
	templates.append(_template({
		"id": "input_action_just_released",
		"block_name": "is_input_actioned",
		"kind": KIND_VALUE,
		"result_type": "BOOL",
		"source_template": "Input.is_action_just_released({action_name})",
		"parameter_types": {"action_name": "literal:STRING"},
		"fixed_arguments": {"action": "just_released"},
		"positive_fixture": "Input.is_action_just_released('jump')",
		"negative_fixture": "Input.is_action_just_released(1)",
	}))
	templates.append(_template({
		"id": "vector2",
		"block_name": "vector2",
		"kind": KIND_VALUE,
		"result_type": "VECTOR2",
		"source_template": "Vector2({x}, {y})",
		"parameter_types": {"x": "value:FLOAT", "y": "value:FLOAT"},
		"positive_fixture": "Vector2(1, 2)",
		"negative_fixture": "Vector2(1)",
	}))
	for operator_text in ["==", "!=", ">", "<", ">=", "<="]:
		templates.append(_template({
			"id": "compare_%s" % operator_text,
			"block_name": "compare",
			"kind": KIND_VALUE,
			"result_type": "BOOL",
			"source_template": "{float1} %s {float2}" % operator_text,
			"parameter_types": {"float1": "value:FLOAT", "float2": "value:FLOAT"},
			"fixed_arguments": {"op": operator_text},
			"positive_fixture": "1 %s 2" % operator_text,
			"negative_fixture": "1 %s" % operator_text,
		}))
	templates.append(_template({
		"id": "and",
		"block_name": "and",
		"kind": KIND_VALUE,
		"result_type": "BOOL",
		"source_template": "{bool1} and {bool2}",
		"parameter_types": {"bool1": "value:BOOL", "bool2": "value:BOOL"},
		"positive_fixture": "true and false",
		"negative_fixture": "true and",
	}))
	templates.append(_template({
		"id": "or",
		"block_name": "or",
		"kind": KIND_VALUE,
		"result_type": "BOOL",
		"source_template": "{bool1} or {bool2}",
		"parameter_types": {"bool1": "value:BOOL", "bool2": "value:BOOL"},
		"positive_fixture": "true or false",
		"negative_fixture": "true or",
	}))
	templates.append(_template({
		"id": "not",
		"block_name": "not",
		"kind": KIND_VALUE,
		"result_type": "BOOL",
		"source_template": "not {bool}",
		"parameter_types": {"bool": "value:BOOL"},
		"positive_fixture": "not true",
		"negative_fixture": "not",
	}))
	templates.append(_template({
		"id": "if",
		"block_name": "if",
		"kind": KIND_STATEMENT,
		"source_template": "if {condition}:",
		"parameter_types": {"condition": "value:BOOL"},
		"positive_fixture": "if is_on_floor():",
		"negative_fixture": "if is_on_floor(): pass",
		"fixture_context": {"node_class": "CharacterBody2D"},
	}))
	templates.append(_template({
		"id": "else_if",
		"block_name": "else_if",
		"kind": KIND_STATEMENT,
		"source_template": "elif {condition}:",
		"parameter_types": {"condition": "value:BOOL"},
		"positive_fixture": "elif is_on_floor():",
		"negative_fixture": "else if is_on_floor():",
		"fixture_context": {"node_class": "CharacterBody2D"},
	}))
	templates.append(_template({
		"id": "else",
		"block_name": "else",
		"kind": KIND_STATEMENT,
		"source_template": "else:",
		"positive_fixture": "else:",
		"negative_fixture": "else",
	}))
	templates.append(_template({
		"id": "while",
		"block_name": "while",
		"kind": KIND_STATEMENT,
		"source_template": "while {condition}:",
		"parameter_types": {"condition": "value:BOOL"},
		"positive_fixture": "while is_on_floor():",
		"negative_fixture": "while:",
		"fixture_context": {"node_class": "CharacterBody2D"},
	}))
	templates.append(_template({
		"id": "for",
		"block_name": "for",
		"kind": KIND_STATEMENT,
		"source_template": "for __i in {number}:",
		"parameter_types": {"number": "value:INT"},
		"positive_fixture": "for __i in 3:",
		"negative_fixture": "for i in 3:",
	}))
	templates.append(_template({
		"id": "characterbody2d_move",
		"block_name": "characterbody2d_move",
		"kind": KIND_MULTILINE,
		"source_template": "\n".join([
			"var dir = Vector2()",
			"dir.x += float(Input.is_key_pressed(OS.find_keycode_from_string(str({right}))))",
			"dir.x -= float(Input.is_key_pressed(OS.find_keycode_from_string(str({left}))))",
			"dir.y += float(Input.is_key_pressed(OS.find_keycode_from_string(str({down}))))",
			"dir.y -= float(Input.is_key_pressed(OS.find_keycode_from_string(str({up}))))",
			"dir = dir.normalized()",
			"velocity = dir*{speed}",
			"move_and_slide()",
		]),
		"parameter_types": {
			"right": "literal:STRING",
			"left": "literal:STRING",
			"down": "literal:STRING",
			"up": "literal:STRING",
			"speed": "value:VECTOR2",
		},
		"target_node_class": "CharacterBody2D",
		"positive_fixture": "\n".join([
			"var dir = Vector2()",
			"dir.x += float(Input.is_key_pressed(OS.find_keycode_from_string(str(\"D\"))))",
			"dir.x -= float(Input.is_key_pressed(OS.find_keycode_from_string(str(\"A\"))))",
			"dir.y += float(Input.is_key_pressed(OS.find_keycode_from_string(str(\"S\"))))",
			"dir.y -= float(Input.is_key_pressed(OS.find_keycode_from_string(str(\"W\"))))",
			"dir = dir.normalized()",
			"velocity = dir*Vector2(100, 100)",
			"move_and_slide()",
		]),
		"negative_fixture": "\n".join([
			"var dir = Vector2()",
			"dir.x += float(Input.is_key_pressed(OS.find_keycode_from_string(str(\"D\"))))",
			"dir.y += float(Input.is_key_pressed(OS.find_keycode_from_string(str(\"S\"))))",
			"dir.y -= float(Input.is_key_pressed(OS.find_keycode_from_string(str(\"W\"))))",
			"dir = dir.normalized()",
			"velocity = dir*Vector2(100, 100)",
			"move_and_slide()",
		]),
		"fixture_context": {"node_class": "CharacterBody2D"},
	}))
	return templates


static func _template(spec: Dictionary) -> Template:
	var template := Template.new()
	template.id = str(spec.get("id", ""))
	template.block_name = str(spec.get("block_name", ""))
	template.block_name_pattern = str(spec.get("block_name_pattern", ""))
	template.dynamic_kind = str(spec.get("dynamic_kind", ""))
	template.kind = str(spec.get("kind", KIND_STATEMENT))
	template.result_type = str(spec.get("result_type", ""))
	template.source_template = str(spec.get("source_template", ""))
	template.parameter_types = spec.get("parameter_types", {}).duplicate(true)
	template.fixed_arguments = spec.get("fixed_arguments", {}).duplicate(true)
	template.target_node_class = str(spec.get("target_node_class", ""))
	template.positive_fixture = str(spec.get("positive_fixture", ""))
	template.negative_fixture = str(spec.get("negative_fixture", ""))
	template.fixture_context = spec.get("fixture_context", {}).duplicate(true)
	return template
