extends RefCounted

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")


static func validate_result(result, context) -> Dictionary:
	var errors: Array = []
	if result == null:
		errors.append(_error("semantic", "missing_result", "No generation result to validate.", ""))
		return _validation_result("", errors)
	var result_errors = result.get("errors")
	if result_errors is Array:
		errors.append_array(result_errors)
	var source := ""
	if result.get("source") != null:
		source = str(result.get("source"))
	if source.is_empty():
		if errors.is_empty():
			errors.append(_error("semantic", "empty_source", "Generated source is empty.", ""))
		return _validation_result(source, errors)

	var extends_errors: Array = validate_extends_target(context)
	errors.append_array(extends_errors)

	var signal_hooks = result.get("signal_hooks")
	if signal_hooks is Dictionary and context != null:
		for signal_name in signal_hooks:
			var signal_key := str(signal_name)
			var hook_name := "_flowblocks_on_%s" % signal_key
			var actual_arity := _extract_hook_arg_count(source, hook_name)
			if actual_arity < 0:
				errors.append(
					_error(
						"semantic_signal",
						"missing_signal_hook",
						"Generated script is missing signal hook '%s'." % hook_name,
						signal_key
					)
				)
				errors.append_array(validate_signal(signal_key, context))
				continue
			errors.append_array(validate_signal(signal_key, context, actual_arity))

	if context != null:
		var base_methods := {}
		var base_names = context.get("base_method_names")
		if base_names is Array:
			for name in base_names:
				base_methods[str(name)] = true
		for error in _validate_super_calls(source, base_methods):
			errors.append(error)

	var source_validation: Dictionary = validate_source(source, context)
	errors.append_array(source_validation["errors"])
	errors = combine_errors([errors])
	return _validation_result(source, errors, source_validation["warnings"])


static func validate_source(source: String, context = null) -> Dictionary:
	var errors: Array = []
	var warnings: Array = []
	var error_code := OK
	var error_text := ""
	if source.strip_edges().is_empty():
		errors.append(_error("parse", "empty_source", "Generated source is empty.", ""))
		return {
			"ok": false,
			"errors": errors,
			"warnings": warnings,
			"error_code": ERR_PARSE_ERROR,
			"error_text": "Generated source is empty.",
			"source": source,
		}
	var script := GDScript.new()
	script.set_source_code(source)
	var reload_error: Error = script.reload()
	if reload_error != OK or not script.can_instantiate():
		error_code = reload_error if reload_error != OK else ERR_PARSE_ERROR
		error_text = error_string(error_code)
		errors.append(
			_error(
				"parse",
				"parse_failed",
				"Generated script failed parse validation: %s" % error_text,
				""
			)
		)
	if context != null and bool(context.get("extends_target_is_path")):
		var extends_errors: Array = validate_extends_target(context)
		if not extends_errors.is_empty():
			errors.append_array(extends_errors)
	return {
		"ok": errors.is_empty(),
		"errors": errors,
		"warnings": warnings,
		"error_code": error_code,
		"error_text": error_text,
		"source": source,
	}


static func validate_extends_target(context) -> Array:
	var errors: Array = []
	if context == null:
		errors.append(_error("semantic_extends", "missing_context", "Generation context is missing.", ""))
		return errors
	var extends_target := str(context.get("extends_target"))
	if extends_target.is_empty():
		errors.append(
			_error(
				"semantic_extends",
				"missing_extends_target",
				"The generated script has no extends target.",
				""
			)
		)
		return errors
	if bool(context.get("extends_target_is_path")):
		if not FileAccess.file_exists(extends_target) and not ResourceLoader.exists(extends_target):
			errors.append(
				_error(
					"semantic_extends",
					"missing_extends_path",
					"The extends target script does not exist: %s" % extends_target,
					extends_target
				)
			)
	elif not _extends_class_exists(extends_target):
		errors.append(
			_error(
				"semantic_extends",
				"invalid_extends_target",
				"The extends target class does not exist: %s" % extends_target,
				extends_target
			)
		)
	return errors


static func _extends_class_exists(class_name_value: String) -> bool:
	if ClassDB.class_exists(class_name_value):
		return true
	if ProjectSettings.has_method("get_global_class_list"):
		for entry in ProjectSettings.get_global_class_list():
			if entry is Dictionary and str(entry.get("class", "")) == class_name_value:
				return true
	return false


static func validate_signal(signal_name: String, context, handler_arg_count: int = -1) -> Array:
	var errors: Array = []
	if context == null:
		errors.append(_error("semantic_signal", "missing_context", "Generation context is missing.", signal_name))
		return errors
	var signatures = context.get("signal_signatures")
	if not (signatures is Dictionary) or not signatures.has(signal_name):
		errors.append(
			_error(
				"semantic_signal",
				"missing_signal",
				"Signal '%s' is not defined by %s." % [signal_name, str(context.get("extends_target"))],
				signal_name
			)
		)
		return errors
	var args: Array = signatures[signal_name]
	if handler_arg_count >= 0 and handler_arg_count != args.size():
		errors.append(
			_error(
				"semantic_arity",
				"signal_arity_mismatch",
				"Signal '%s' expects %d argument(s), but handler takes %d." % [
					signal_name, args.size(), handler_arg_count
				],
				signal_name
			)
		)
	return errors


static func validate_super(method_name: String, context) -> Array:
	var errors: Array = []
	if context == null:
		errors.append(_error("semantic_super", "missing_context", "Generation context is missing.", method_name))
		return errors
	var base_methods = context.get("base_method_names")
	if not (base_methods is Array) or not base_methods.has(method_name):
		errors.append(
			_error(
				"semantic_super",
				"invalid_super",
				"Base script chain does not define '%s'." % method_name,
				method_name
			)
		)
	return errors


static func combine_errors(error_groups: Array) -> Array:
	var combined: Array = []
	var seen := {}
	for group in error_groups:
		if not (group is Array):
			continue
		for error in group:
			if not (error is Dictionary):
				continue
			var key := "%s|%s|%s" % [
				str(error.get("category", "")),
				str(error.get("code", "")),
				str(error.get("symbol", "")),
			]
			if seen.has(key):
				continue
			seen[key] = true
			combined.append(error)
	return combined


static func _validate_super_calls(source: String, base_methods: Dictionary) -> Array:
	var errors: Array = []
	var seen := {}
	for method_name in _find_super_calls(source):
		if method_name.is_empty() or base_methods.has(method_name):
			continue
		if seen.has(method_name):
			continue
		seen[method_name] = true
		errors.append(
			_error(
				"semantic_super",
				"invalid_super",
				"Generated super call targets '%s', which is not defined in the base script chain." % method_name,
				method_name
			)
		)
	return errors


static func _find_super_calls(source: String) -> Array[String]:
	var calls: Array[String] = []
	var index := 0
	var length := source.length()
	while index < length:
		var character := source[index]
		if character == "#":
			while index < length and source[index] != "\n":
				index += 1
			continue
		if character == "\"" or character == "'":
			index = _skip_string_literal(source, index, character)
			continue
		if (
			character == "s"
			and source.substr(index, 5) == "super"
			and (index == 0 or not _is_identifier_char(source[index - 1]))
			and (index + 5 >= length or not _is_identifier_char(source[index + 5]))
		):
			var cursor := index + 5
			while cursor < length and (source[cursor] == " " or source[cursor] == "\t"):
				cursor += 1
			if cursor < length and source[cursor] == ".":
				cursor += 1
				while cursor < length and (source[cursor] == " " or source[cursor] == "\t"):
					cursor += 1
				var start := cursor
				while cursor < length and _is_identifier_char(source[cursor]):
					cursor += 1
				if cursor > start:
					calls.append(source.substr(start, cursor - start))
					index = cursor
					continue
		index += 1
	return calls


static func _skip_string_literal(source: String, start: int, quote: String) -> int:
	var length := source.length()
	var is_triple := (
		start + 2 < length
		and source[start + 1] == quote
		and source[start + 2] == quote
	)
	var index := start + (3 if is_triple else 1)
	while index < length:
		if source[index] == "\\":
			index += 2
			continue
		if is_triple:
			if index + 2 < length and source[index] == quote and source[index + 1] == quote and source[index + 2] == quote:
				return index + 3
			index += 1
			continue
		if source[index] == quote:
			return index + 1
		if source[index] == "\n":
			return index
		index += 1
	return length


static func _is_identifier_char(character: String) -> bool:
	return (
		(character >= "a" and character <= "z")
		or (character >= "A" and character <= "Z")
		or (character >= "0" and character <= "9")
		or character == "_"
	)


static func _extract_hook_arg_count(source: String, hook_name: String) -> int:
	var needle := "func %s(" % hook_name
	for line in source.split("\n"):
		var stripped := line.strip_edges()
		if not stripped.begins_with(needle):
			continue
		var open_index := stripped.find("(", needle.length() - 1)
		if open_index == -1:
			return -1
		var depth := 1
		var close_index := -1
		var index := open_index + 1
		while index < stripped.length():
			var character := stripped[index]
			if character == "(" or character == "[" or character == "{":
				depth += 1
			elif character == ")" or character == "]" or character == "}":
				depth -= 1
				if depth == 0:
					close_index = index
					break
			index += 1
		if close_index == -1:
			return -1
		var inside := stripped.substr(open_index + 1, close_index - open_index - 1).strip_edges()
		if inside.is_empty():
			return 0
		var count := 1
		var nested_depth := 0
		for char_index in range(inside.length()):
			var character := inside[char_index]
			if character == "(" or character == "[" or character == "{":
				nested_depth += 1
			elif character == ")" or character == "]" or character == "}":
				nested_depth -= 1
			elif character == "," and nested_depth == 0:
				count += 1
		return count
	return -1


static func _validation_result(
	source: String, errors: Array, warnings: Array = []
) -> Dictionary:
	var error_code := OK
	var error_text := ""
	if not errors.is_empty():
		var first: Dictionary = errors[0]
		error_code = ERR_PARSE_ERROR if str(first.get("category", "")) == "parse" else ERR_INVALID_DATA
		error_text = str(first.get("message", ""))
	return {
		"ok": errors.is_empty(),
		"errors": errors,
		"warnings": warnings,
		"error_code": error_code,
		"error_text": error_text,
		"source": source,
	}


static func _error(
	category: String, code: String, message: String, symbol: String
) -> Dictionary:
	var phase := "semantic"
	if category == "parse":
		phase = "parse"
	elif category == "file":
		phase = "file"
	elif category == "apply":
		phase = "apply"
	return {
		"category": category,
		"code": code,
		"message": message,
		"severity": "error",
		"symbol": symbol,
		"phase": phase,
	}
