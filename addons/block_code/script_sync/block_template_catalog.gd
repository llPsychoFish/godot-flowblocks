extends RefCounted
## Phase 4D exact template catalog and match result contract.
##
## This module stores the initial supported template set and a small catalog
## level matcher used to test the templates independently. It does not parse
## a function body, build AST nodes, or change script generation behavior.

const Tokenizer = preload("res://addons/block_code/script_sync/gdscript_tokenizer.gd")
const BlocksCatalog = preload("res://addons/block_code/code_generation/blocks_catalog.gd")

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
	var templates: Array = get_templates()
	for template in templates:
		if not _template_applicable(template, context):
			continue
		var binding_sets: Array = []
		if template.kind == KIND_MULTILINE:
			binding_sets = _match_multiline_template(template, source, context)
		else:
			var code_tokens := _filter_newline_tokens(source_tokens)
			binding_sets = _match_template_tokens(template, code_tokens, context, source, 0)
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


static func _is_managed_variable(
	template: Template,
	bindings: Dictionary,
	context: Dictionary
) -> bool:
	if not bindings.has("var_name"):
		return false
	var binding: Binding = bindings["var_name"]
	var managed_variables: Array = context.get("managed_variables", [])
	for variable_name in managed_variables:
		if str(variable_name) == binding.source:
			return true
	return false


static func _match_template_tokens(
	template: Template,
	tokens: Array,
	context: Dictionary,
	source_text: String,
	base_offset: int
) -> Array:
	var items: Array = _pattern_items(template.source_template)
	return _match_items(
		template,
		tokens,
		0,
		items,
		0,
		source_text,
		base_offset,
		{},
		context
	)


static func _match_items(
	template: Template,
	tokens: Array,
	token_index: int,
	items: Array,
	item_index: int,
	source_text: String,
	base_offset: int,
	bindings: Dictionary,
	context: Dictionary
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
		if token.type != item["type"] or token.text != item["text"]:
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
			context
		)

	var parameter_name := str(item["name"])
	var allowed_type := str(template.parameter_types.get(parameter_name, ""))
	var results: Array = []
	for end_index in range(token_index + 1, tokens.size() + 1):
		var slice: Array = tokens.slice(token_index, end_index)
		var slice_bindings: Array = _bind_placeholder(
			parameter_name,
			allowed_type,
			slice,
			source_text,
			base_offset,
			context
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
				context
			))
	return results


static func _bind_placeholder(
	parameter_name: String,
	allowed_type: String,
	slice: Array,
	source_text: String,
	base_offset: int,
	context: Dictionary
) -> Array:
	if slice.is_empty():
		return []
	if allowed_type != "value":
		var binding := _make_atom_binding(parameter_name, allowed_type, slice, source_text, base_offset)
		if binding == null:
			return []
		return [binding]

	var results: Array = []
	if slice.size() == 1:
		var atom_binding := _make_atom_binding(
			parameter_name, "value_atom", slice, source_text, base_offset
		)
		if atom_binding != null:
			results.append(atom_binding)

	for value_template in get_templates():
		if value_template.kind != KIND_VALUE:
			continue
		if not _template_applicable(value_template, context):
			continue
		var value_bindings: Array = _match_template_tokens(
			value_template, slice, context, source_text, base_offset
		)
		for nested_bindings in value_bindings:
			var binding := Binding.new(
				parameter_name,
				_binding_source(slice, source_text),
				base_offset + int(slice[0].start_offset),
				base_offset + int(slice[slice.size() - 1].end_offset),
				str(slice[0].type),
				value_template.id,
				nested_bindings
			)
			results.append(binding)
	return results


static func _make_atom_binding(
	parameter_name: String,
	allowed_type: String,
	slice: Array,
	source_text: String,
	base_offset: int
) -> Binding:
	if slice.size() != 1:
		return null
	var token = slice[0]
	var valid := false
	match allowed_type:
		"string":
			valid = token.type == Tokenizer.TOKEN_STRING
		"number":
			valid = token.type == Tokenizer.TOKEN_NUMBER
		"identifier":
			valid = token.type == Tokenizer.TOKEN_IDENTIFIER
		"bool":
			valid = token.type == Tokenizer.TOKEN_IDENTIFIER and (token.text == "true" or token.text == "false")
		"value_atom":
			valid = (
				token.type == Tokenizer.TOKEN_STRING
				or token.type == Tokenizer.TOKEN_NUMBER
				or token.type == Tokenizer.TOKEN_IDENTIFIER
			)
		_:
			valid = false
	if not valid:
		return null
	return Binding.new(
		parameter_name,
		_binding_source(slice, source_text),
		base_offset + int(token.start_offset),
		base_offset + int(token.end_offset),
		token.type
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
	context: Dictionary
) -> Array:
	var source_lines := _split_lines(source)
	var template_lines := _split_lines(template.source_template)
	if source_lines.size() != template_lines.size():
		return []
	if source_lines.is_empty():
		return []

	var results: Array = [{}]
	var line_start_offset := 0
	for line_index in range(template_lines.size()):
		var line_text: String = source_lines[line_index]
		var line_tokens: Array = []
		var tokenizer = Tokenizer.new()
		var raw_tokens: Array = tokenizer.tokenize(line_text)
		if not tokenizer.errors.is_empty():
			return []
		line_tokens = _filter_newline_tokens(raw_tokens)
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
				context
			)
			next_results.append_array(line_matches)
		results = next_results
		if results.is_empty():
			return []
		line_start_offset += line_text.length() + 1
	return results


static func _split_lines(text: String) -> Array[String]:
	var normalized := text.replace("\r\n", "\n").replace("\r", "\n")
	if normalized.ends_with("\n"):
		normalized = normalized.substr(0, normalized.length() - 1)
	if normalized.is_empty():
		return []
	var result: Array[String] = []
	for line in normalized.split("\n"):
		result.append(line)
	return result


static func _build_templates() -> Array:
	var templates: Array = []
	templates.append(_template({
		"id": "print",
		"block_name": "print",
		"kind": KIND_STATEMENT,
		"source_template": "print({text})",
		"parameter_types": {"text": "value"},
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
		"parameter_types": {"group": "string"},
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
		"parameter_types": {"value": "bool"},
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
		"parameter_types": {"value": "bool"},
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
		"parameter_types": {"value": "bool"},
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
		"parameter_types": {"value": "number"},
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
		"parameter_types": {"value": "number"},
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
		"parameter_types": {"value": "number"},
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
		"parameter_types": {"var_name": "identifier", "value": "value"},
		"positive_fixture": "score = 1",
		"negative_fixture": "score =",
		"fixture_context": {"managed_variables": ["score"]},
	}))
	templates.append(_template({
		"id": "is_on_floor",
		"block_name": "characterbody2d_is_on_floor",
		"kind": KIND_VALUE,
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
		"source_template": "Input.is_action_pressed({action_name})",
		"parameter_types": {"action_name": "string"},
		"fixed_arguments": {"action": "pressed"},
		"positive_fixture": "Input.is_action_pressed('move_left')",
		"negative_fixture": "Input.is_action_pressed(1)",
	}))
	templates.append(_template({
		"id": "input_action_just_pressed",
		"block_name": "is_input_actioned",
		"kind": KIND_VALUE,
		"source_template": "Input.is_action_just_pressed({action_name})",
		"parameter_types": {"action_name": "string"},
		"fixed_arguments": {"action": "just_pressed"},
		"positive_fixture": "Input.is_action_just_pressed('jump')",
		"negative_fixture": "Input.is_action_just_pressed(1)",
	}))
	templates.append(_template({
		"id": "input_action_just_released",
		"block_name": "is_input_actioned",
		"kind": KIND_VALUE,
		"source_template": "Input.is_action_just_released({action_name})",
		"parameter_types": {"action_name": "string"},
		"fixed_arguments": {"action": "just_released"},
		"positive_fixture": "Input.is_action_just_released('jump')",
		"negative_fixture": "Input.is_action_just_released(1)",
	}))
	templates.append(_template({
		"id": "vector2",
		"block_name": "vector2",
		"kind": KIND_VALUE,
		"source_template": "Vector2({x}, {y})",
		"parameter_types": {"x": "number", "y": "number"},
		"positive_fixture": "Vector2(1, 2)",
		"negative_fixture": "Vector2(1)",
	}))
	for operator_text in ["==", "!=", ">", "<", ">=", "<="]:
		templates.append(_template({
			"id": "compare_%s" % operator_text,
			"block_name": "compare",
			"kind": KIND_VALUE,
			"source_template": "{left} %s {right}" % operator_text,
			"parameter_types": {"left": "value_atom", "right": "value_atom"},
			"fixed_arguments": {"op": operator_text},
			"positive_fixture": "a %s 1" % operator_text,
			"negative_fixture": "a %s" % operator_text,
		}))
	templates.append(_template({
		"id": "and",
		"block_name": "and",
		"kind": KIND_VALUE,
		"source_template": "{left} and {right}",
		"parameter_types": {"left": "value_atom", "right": "value_atom"},
		"positive_fixture": "true and false",
		"negative_fixture": "true and",
	}))
	templates.append(_template({
		"id": "or",
		"block_name": "or",
		"kind": KIND_VALUE,
		"source_template": "{left} or {right}",
		"parameter_types": {"left": "value_atom", "right": "value_atom"},
		"positive_fixture": "true or false",
		"negative_fixture": "true or",
	}))
	templates.append(_template({
		"id": "not",
		"block_name": "not",
		"kind": KIND_VALUE,
		"source_template": "not {value}",
		"parameter_types": {"value": "value"},
		"positive_fixture": "not true",
		"negative_fixture": "not",
	}))
	templates.append(_template({
		"id": "if",
		"block_name": "if",
		"kind": KIND_STATEMENT,
		"source_template": "if {condition}:",
		"parameter_types": {"condition": "value"},
		"positive_fixture": "if is_on_floor():",
		"negative_fixture": "if is_on_floor(): pass",
		"fixture_context": {"node_class": "CharacterBody2D"},
	}))
	templates.append(_template({
		"id": "else_if",
		"block_name": "else_if",
		"kind": KIND_STATEMENT,
		"source_template": "elif {condition}:",
		"parameter_types": {"condition": "value"},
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
		"parameter_types": {"condition": "value"},
		"positive_fixture": "while is_on_floor():",
		"negative_fixture": "while:",
		"fixture_context": {"node_class": "CharacterBody2D"},
	}))
	templates.append(_template({
		"id": "for",
		"block_name": "for",
		"kind": KIND_STATEMENT,
		"source_template": "for __i in {count}:",
		"parameter_types": {"count": "value"},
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
			"right": "string",
			"left": "string",
			"down": "string",
			"up": "string",
			"speed": "value",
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
	template.source_template = str(spec.get("source_template", ""))
	template.parameter_types = spec.get("parameter_types", {}).duplicate(true)
	template.fixed_arguments = spec.get("fixed_arguments", {}).duplicate(true)
	template.target_node_class = str(spec.get("target_node_class", ""))
	template.positive_fixture = str(spec.get("positive_fixture", ""))
	template.negative_fixture = str(spec.get("negative_fixture", ""))
	template.fixture_context = spec.get("fixture_context", {}).duplicate(true)
	return template
