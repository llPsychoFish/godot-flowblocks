extends RefCounted
## Splits a FlowBlocks generated file into owned and unmanaged regions.
##
## Phase 4B only analyzes source. It does not rewrite files, convert code to
## blocks, or change generated-script behavior.

const Parser = preload("res://addons/block_code/script_sync/gdscript_statement_parser.gd")
const Tokenizer = preload("res://addons/block_code/script_sync/gdscript_tokenizer.gd")
const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")

const WRAPPER_FUNCTIONS := ["_ready", "_process", "_physics_process"]
const SIGNAL_SETUP_FUNCTION := "_flowblocks_connect_signals"


static func split(
	source: String,
	options: Dictionary = {}
) -> Dictionary:
	var managed_variables: Array = options.get("managed_variables", [])
	var managed_function_names: Array = options.get("managed_function_names", [])
	var managed_hook_names: Array = options.get("managed_hook_names", [])
	var variable_names := {}
	for variable_name in managed_variables:
		variable_names[str(variable_name)] = true
	var extra_hook_names := {}
	for hook_name in managed_hook_names:
		extra_hook_names[str(hook_name)] = true
	var extra_managed_names := {}
	for function_name in managed_function_names:
		extra_managed_names[str(function_name)] = true

	var parser = Parser.new()
	parser.parse(source)
	var document = parser

	var errors: Array = parser.errors.duplicate(true)
	var header := {}
	var header_present := false
	var header_end := 0

	if source.begins_with(Identity.MARKER_PREFIX):
		header_present = true
		var parsed_header: Dictionary = Identity.parse_header(source)
		header = parsed_header
		if not bool(parsed_header.get("is_generated", false)) or not bool(parsed_header.get("valid", false)):
			errors.append({
				"code": "invalid_header",
				"message": str(parsed_header.get("error", "Invalid FlowBlocks header.")),
				"line": 1,
				"offset": 0,
			})
		header_end = _offset_after_newlines(source, 4)
		if header_end > source.length():
			header_end = source.length()

	var segments: Array = []
	if header_present:
		segments.append({
			"kind": "header",
			"role": "header",
			"section_id": "header",
			"name": "header",
			"label": "header",
			"start_offset": 0,
			"end_offset": header_end,
			"raw_text": source.substr(0, header_end),
			"own_end_offset": header_end,
			"body_start_offset": header_end,
			"body_end_offset": header_end,
			"body_raw_text": "",
			"node": null,
		})

	for node in document.nodes:
		if header_present and node.start_offset < header_end:
			continue
		var segment := _classify_node(
			node, source, variable_names, extra_hook_names, extra_managed_names
		)
		segments.append(segment)

	var managed_functions: Array = []
	var scaffolding_sections: Array = []
	for segment in segments:
		if segment["kind"] == "managed_function":
			managed_functions.append(segment)
		elif segment["role"] == "scaffolding":
			scaffolding_sections.append(segment)

	var unmanaged_regions := _build_unmanaged_regions(segments, source)

	return {
		"source": source,
		"document": document,
		"header_present": header_present,
		"header": header,
		"header_end_offset": header_end,
		"ordered_segments": segments,
		"managed_functions": managed_functions,
		"scaffolding_sections": scaffolding_sections,
		"unmanaged_regions": unmanaged_regions,
		"errors": errors,
	}


static func _classify_node(
	node,
	source: String,
	managed_variables: Dictionary,
	managed_hook_names: Dictionary,
	extra_managed_names: Dictionary
) -> Dictionary:
	var start_offset: int = node.start_offset
	var end_offset: int = node.end_offset
	var base := {
		"kind": "unmanaged",
		"role": "unmanaged",
		"section_id": "",
		"name": "",
		"label": "unmanaged",
		"start_offset": start_offset,
		"end_offset": end_offset,
		"raw_text": source.substr(start_offset, end_offset - start_offset),
		"own_end_offset": node.own_end_offset,
		"body_start_offset": node.own_end_offset,
		"body_end_offset": node.own_end_offset,
		"body_raw_text": "",
		"node": node,
	}

	if node.kind == "blank":
		base["kind"] = "trivia"
		base["role"] = "trivia"
		base["label"] = "blank"
		return base

	if node.kind == "comment":
		return base

	var code_tokens: Array = node.code_tokens
	if code_tokens.is_empty():
		return base

	var function_name: String = node.get_function_name()
	if function_name != "":
		var body_range: Dictionary = node.body_range()
		base["body_start_offset"] = body_range["start"]
		base["body_end_offset"] = body_range["end"]
		base["body_raw_text"] = source.substr(
			base["body_start_offset"],
			base["body_end_offset"] - base["body_start_offset"]
		)
		base["name"] = function_name
		base["function_name"] = function_name
		base["is_function"] = true

		if function_name in WRAPPER_FUNCTIONS:
			base["kind"] = "scaffolding"
			base["role"] = "scaffolding"
			base["label"] = "wrapper"
			base["section_id"] = "wrapper:%s" % function_name
			return base

		if function_name == SIGNAL_SETUP_FUNCTION:
			base["kind"] = "scaffolding"
			base["role"] = "scaffolding"
			base["label"] = "signal_setup"
			base["section_id"] = "signal_setup"
			return base

		if managed_hook_names.has(function_name):
			base["kind"] = "managed_function"
			base["role"] = "managed_function"
			base["label"] = "hook"
			base["section_id"] = "hook:%s" % function_name
			return base

		if extra_managed_names.has(function_name):
			base["kind"] = "managed_function"
			base["role"] = "managed_function"
			base["label"] = "managed_method"
			base["section_id"] = "method:%s" % function_name
			return base

		base["is_function"] = true
		return base

	var first_text: String = code_tokens[0].text
	if first_text == "extends":
		base["kind"] = "scaffolding"
		base["role"] = "scaffolding"
		base["label"] = "extends"
		base["section_id"] = "extends"
		base["name"] = "extends"
		return base

	if first_text == "var":
		var variable_name := ""
		if code_tokens.size() > 1 and code_tokens[1].type == Tokenizer.TOKEN_IDENTIFIER:
			variable_name = code_tokens[1].text
		if variable_name != "" and managed_variables.has(variable_name):
			base["kind"] = "scaffolding"
			base["role"] = "scaffolding"
			base["label"] = "variable"
			base["section_id"] = "variable:%s" % variable_name
			base["name"] = variable_name
			return base
		base["name"] = variable_name
		return base

	return base


static func _build_unmanaged_regions(segments: Array, source: String) -> Array:
	var regions: Array = []
	var index := 0
	var order := 0
	while index < segments.size():
		if segments[index]["kind"] != "unmanaged":
			index += 1
			continue

		var first_index := index
		var last_index := index
		var cursor := index + 1
		while cursor < segments.size():
			if segments[cursor]["kind"] == "unmanaged":
				last_index = cursor
				cursor += 1
				continue
			if segments[cursor]["kind"] == "trivia":
				var lookahead := cursor
				while lookahead < segments.size() and segments[lookahead]["kind"] == "trivia":
					lookahead += 1
				if lookahead < segments.size() and segments[lookahead]["kind"] == "unmanaged":
					cursor = lookahead
					continue
				break
			break

		var first_segment: Dictionary = segments[first_index]
		var last_segment: Dictionary = segments[last_index]
		var start_offset: int = first_segment["start_offset"]
		var end_offset: int = last_segment["end_offset"]

		var previous_section_id := _nearest_section_id(segments, first_index - 1, -1)
		var next_section_id := _nearest_section_id(segments, cursor, 1)

		regions.append({
			"kind": "unmanaged",
			"role": "unmanaged",
			"label": "unmanaged",
			"start_offset": start_offset,
			"end_offset": end_offset,
			"raw_text": source.substr(start_offset, end_offset - start_offset),
			"previous_section_id": previous_section_id,
			"next_section_id": next_section_id,
			"order": order,
			"first_segment_index": first_index,
			"last_segment_index": last_index,
		})
		order += 1
		index = cursor
	return regions


static func _nearest_section_id(segments: Array, start_index: int, step: int) -> String:
	var cursor := start_index
	while cursor >= 0 and cursor < segments.size():
		var section_id := str(segments[cursor].get("section_id", ""))
		if not section_id.is_empty():
			return section_id
		cursor += step
	return ""


static func _offset_after_newlines(source: String, count: int) -> int:
	var found := 0
	var index := 0
	while index < source.length():
		var character := source[index]
		if character == "\r":
			if index + 1 < source.length() and source[index + 1] == "\n":
				index += 2
			else:
				index += 1
			found += 1
			if found >= count:
				return index
			continue
		if character == "\n":
			index += 1
			found += 1
			if found >= count:
				return index
			continue
		index += 1
	return source.length()
