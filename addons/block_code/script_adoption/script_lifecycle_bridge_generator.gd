extends RefCounted
class_name ScriptLifecycleBridgeGenerator

## Deterministic lifecycle super bridge generation, ownership validation, and
## cleanup planning for Phase 4E-A-4.2.
##
## A bridge is a top-level method inserted into the adopted base script B:
##   func _flowblocks_bridge_<target>_<n>(arg0, ...):
##       super.<target>(arg0, ...)        # statement context
##       return super.<target>(arg0, ...) # expression context
##
## The generator is pure: it emits records and proposed source text without
## writing files or mutating scripts, block trees, or provenance resources.
## All allocation and cleanup decisions are deterministic and collision-safe.

const Record = preload("res://addons/block_code/script_adoption/lifecycle_bridge_record.gd")
const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Tokenizer = preload("res://addons/block_code/script_sync/gdscript_tokenizer.gd")
const Parser = preload("res://addons/block_code/script_sync/gdscript_statement_parser.gd")
const Splitter = preload("res://addons/block_code/script_sync/managed_function_splitter.gd")
const SourceCoverage = preload("res://addons/block_code/script_sync/source_coverage.gd")
const Validator = preload("res://addons/block_code/script_coexistence/generated_script_validator.gd")

const BRIDGE_PREFIX := "_flowblocks_bridge_"
const KIND_STATEMENT := "statement"
const KIND_EXPRESSION := "expression"

const ERROR_INVALID_RECORDS := "invalid_bridge_records"
const ERROR_INVALID_RECORD := "invalid_bridge_record"
const ERROR_INVALID_NAME := "invalid_bridge_name"
const ERROR_NAME_COLLISION := "bridge_name_collision"
const ERROR_DUPLICATE_NAME := "duplicate_bridge_name"
const ERROR_INVALID_TARGET := "invalid_bridge_target"
const ERROR_INVALID_KIND := "invalid_bridge_kind"
const ERROR_INVALID_ARGUMENT_COUNT := "invalid_bridge_argument_count"
const ERROR_INVALID_PARAMETERS := "invalid_bridge_parameters"
const ERROR_MISSING_DEFINITION := "missing_bridge_definition"
const ERROR_DEFINITION_MISMATCH := "bridge_definition_mismatch"
const ERROR_HASH_MISSING := "bridge_definition_hash_missing"
const ERROR_HASH_MISMATCH := "bridge_definition_hash_mismatch"
const ERROR_BASE_PARSE_FAILED := "base_parse_failed"
const ERROR_BRIDGE_MISSING := "bridge_missing_in_base"
const ERROR_BRIDGE_DUPLICATE := "bridge_duplicate_in_base"
const ERROR_BRIDGE_MODIFIED := "bridge_modified_in_base"
const ERROR_AMBIGUOUS_DEFINITION := "ambiguous_bridge_definition"
const ERROR_BRIDGE_REFERENCED := "bridge_referenced_by_lifecycle_function"
const ERROR_OWNER_PATH_MISSING := "bridge_owner_path_missing"
const ERROR_OWNER_PATH_MISMATCH := "bridge_owner_path_mismatch"
const ERROR_OWNER_HASH_MISSING := "bridge_owner_hash_missing"
const ERROR_OWNER_HASH_INVALID := "bridge_owner_hash_invalid"
const ERROR_SOURCE_HASH_MISMATCH := "source_hash_mismatch"


static func is_valid_identifier(value: String) -> bool:
	if value.is_empty():
		return false
	for index in range(value.length()):
		var character := value[index]
		var is_letter := (
			(character >= "a" and character <= "z")
			or (character >= "A" and character <= "Z")
			or character == "_"
		)
		if index == 0:
			if not is_letter:
				return false
		elif not (is_letter or (character >= "0" and character <= "9")):
			return false
	return true


static func is_sha256(value: String) -> bool:
	if value.length() != 64:
		return false
	for index in range(value.length()):
		var character := value[index]
		var is_digit := character >= "0" and character <= "9"
		var is_lower_hex := character >= "a" and character <= "f"
		var is_upper_hex := character >= "A" and character <= "F"
		if not (is_digit or is_lower_hex or is_upper_hex):
			return false
	return true


static func sanitize_target_method(target_method: String) -> String:
	var suffix := target_method.trim_prefix("_")
	if suffix.is_empty() or not is_valid_identifier(suffix):
		return "super"
	return suffix


static func parameters_for(argument_count: int) -> Array[String]:
	var parameters: Array[String] = []
	for argument_index in range(max(0, argument_count)):
		parameters.append("arg%d" % argument_index)
	return parameters


static func definition_for(
	bridge_name: String,
	target_method: String,
	bridge_kind: String,
	argument_count: int,
	newline_style: String = "\n",
) -> String:
	var newline := "\r\n" if newline_style == "\r\n" else "\n"
	var parameters := parameters_for(argument_count)
	var parameter_declaration := ", ".join(parameters)
	var argument_names := ", ".join(parameters)
	var call_text := "super.%s(%s)" % [target_method, argument_names]
	var body_line := ""
	if bridge_kind == KIND_EXPRESSION:
		body_line = "\treturn %s" % call_text
	else:
		body_line = "\t%s" % call_text
	return "func %s(%s):%s%s%s" % [
		bridge_name,
		parameter_declaration,
		newline,
		body_line,
		newline,
	]


static func definition_hash(definition: String) -> String:
	return Identity.compute_bytes_sha256(definition.to_utf8_buffer())


static func newline_style_for(base_source: String) -> String:
	return "\r\n" if base_source.contains("\r\n") else "\n"


static func signature_key(
	target_method: String,
	bridge_kind: String,
	argument_count: int,
	newline_style: String,
) -> String:
	var newline := "\r\n" if newline_style == "\r\n" else "\n"
	return "%s|%s|%d|%s" % [target_method, bridge_kind, max(0, argument_count), newline]


static func allocate_name(
	target_method: String,
	identifiers: Dictionary,
	reserved: Dictionary,
	counters: Dictionary,
) -> String:
	var base_name := "%s%s" % [BRIDGE_PREFIX, sanitize_target_method(target_method)]
	var counter_key := target_method
	var next_index := int(counters.get(counter_key, 0)) + 1
	for _attempt in range(100000):
		var candidate := "%s_%d" % [base_name, next_index]
		if not identifiers.has(candidate) and not reserved.has(candidate):
			counters[counter_key] = next_index
			reserved[candidate] = true
			return candidate
		next_index += 1
	return "%s_%d" % [base_name, int(counters.get(counter_key, 0)) + 1]


static func make_record(
	bridge_name: String,
	target_method: String,
	bridge_kind: String,
	argument_count: int,
	source_function: String,
	source_call: String,
	call_arguments: String,
	source_start_offset: int,
	source_end_offset: int,
	source_line: int,
	source_column: int,
	newline_style: String = "\n",
	owner_base_path: String = "",
	owner_base_sha256_before: String = "",
) -> Record:
	var record: Record = Record.new()
	record.name = bridge_name
	record.target_method = target_method
	record.bridge_kind = bridge_kind
	record.source_function = source_function
	if not source_function.strip_edges().is_empty():
		record.dependent_functions.append(source_function.strip_edges())
	record.argument_count = max(0, argument_count)
	record.parameters = parameters_for(record.argument_count)
	record.arguments = call_arguments
	record.definition = definition_for(
		bridge_name,
		target_method,
		bridge_kind,
		record.argument_count,
		newline_style
	)
	record.definition_sha256 = definition_hash(record.definition)
	record.super_call = "super.%s(%s)" % [
		target_method, ", ".join(record.parameters)
	]
	record.source_call = source_call
	record.source_start_offset = source_start_offset
	record.source_end_offset = source_end_offset
	record.line = source_line
	record.column = source_column
	record.owner_base_path = owner_base_path
	record.owner_base_sha256_before = owner_base_sha256_before
	return record


static func record_from_dict(data: Dictionary) -> Record:
	var record: Record = Record.new()
	record.name = str(data.get("name", ""))
	record.target_method = str(data.get("target_method", ""))
	record.bridge_kind = str(data.get("bridge_kind", ""))
	record.source_function = str(data.get("source_function", ""))
	var raw_dependent_functions = data.get("dependent_functions", null)
	if raw_dependent_functions is Array:
		for dependent_function in raw_dependent_functions:
			var dependent_name := str(dependent_function).strip_edges()
			if not dependent_name.is_empty() and not record.dependent_functions.has(dependent_name):
				record.dependent_functions.append(dependent_name)
	elif not record.source_function.strip_edges().is_empty():
		record.dependent_functions.append(record.source_function.strip_edges())
	record.argument_count = int(data.get("argument_count", 0))
	var raw_parameters = data.get("parameters", null)
	if raw_parameters is Array:
		var parameters: Array[String] = []
		for parameter in raw_parameters:
			parameters.append(str(parameter))
		record.parameters = parameters
	else:
		record.parameters = parameters_for(record.argument_count)
	record.arguments = str(data.get("arguments", ""))
	record.definition = str(data.get("definition", ""))
	record.definition_sha256 = str(data.get("definition_sha256", ""))
	record.super_call = str(data.get("super_call", ""))
	record.source_call = str(data.get("source_call", ""))
	record.source_start_offset = int(data.get("source_start_offset", 0))
	record.source_end_offset = int(data.get("source_end_offset", 0))
	record.line = int(data.get("line", 0))
	record.column = int(data.get("column", 0))
	record.owner_base_path = str(data.get("owner_base_path", ""))
	record.owner_base_sha256_before = str(data.get("owner_base_sha256_before", ""))
	return record


static func record_to_dict(record: Record) -> Dictionary:
	if record == null:
		return {}
	return record.to_dict()


static func normalize_record(value) -> Record:
	if value == null:
		return null
	if value is Record:
		return value
	if value is Dictionary:
		return record_from_dict(value)
	return null


static func normalize_records(value) -> Array:
	var records: Array = []
	if not (value is Array):
		return records
	for entry in value:
		var record := normalize_record(entry)
		if record != null:
			records.append(record)
	return records


static func collect_identifiers(source: String) -> Dictionary:
	var identifiers := {}
	var tokenizer = Tokenizer.new()
	for token in tokenizer.tokenize(source):
		if token.type == Tokenizer.TOKEN_IDENTIFIER:
			identifiers[str(token.text)] = true
	return identifiers


static func collect_forbidden_identifiers(
	base_source: String = "",
	generated_source: String = "",
	parent_sources: Array = [],
	existing_bridge_names: Array = [],
) -> Dictionary:
	var identifiers := collect_identifiers(base_source)
	for identifier in collect_identifiers(generated_source):
		identifiers[identifier] = true
	for parent_source in parent_sources:
		for identifier in collect_identifiers(str(parent_source)):
			identifiers[identifier] = true
	for bridge_name in existing_bridge_names:
		var name := str(bridge_name)
		if not name.is_empty():
			identifiers[name] = true
	return identifiers


static func bridges_source(records, newline_style: String = "") -> String:
	var normalized := normalize_records(records)
	if normalized.is_empty():
		return ""
	var separator := newline_style
	if separator.is_empty():
		separator = newline_style_for(str(normalized[0].definition))
	var definitions: Array = []
	for record in normalized:
		definitions.append(str(record.definition))
	return separator.join(definitions)


static func validate_bridge_records(
	records,
	forbidden_identifiers: Dictionary = {},
) -> Dictionary:
	var errors: Array = []
	var names: Array[String] = []
	if not (records is Array):
		errors.append(_error(ERROR_INVALID_RECORDS, "Bridge records must be an array."))
		return {"ok": false, "errors": errors, "bridge_names": names}
	var seen := {}
	for raw_record in records:
		var record := normalize_record(raw_record)
		if record == null:
			errors.append(_error(
				ERROR_INVALID_RECORD,
				"Bridge records must be LifecycleBridgeRecord resources or dictionaries."
			))
			continue
		var name := record.name
		if not is_valid_identifier(name) or not name.begins_with(BRIDGE_PREFIX):
			errors.append(_error(
				ERROR_INVALID_NAME,
				"Bridge name '%s' must be a valid identifier in the reserved %s namespace." % [
					name, BRIDGE_PREFIX
				],
				name
			))
		elif seen.has(name):
			errors.append(_error(
				ERROR_DUPLICATE_NAME,
				"Bridge name '%s' is defined more than once." % name,
				name
			))
		elif forbidden_identifiers.has(name):
			errors.append(_error(
				ERROR_NAME_COLLISION,
				"Bridge name '%s' collides with an existing identifier." % name,
				name
			))
		if not name.is_empty():
			seen[name] = true
			if not names.has(name):
				names.append(name)
		if not is_valid_identifier(record.target_method):
			errors.append(_error(
				ERROR_INVALID_TARGET,
				"Bridge '%s' has invalid super target method '%s'." % [
					name, record.target_method
				],
				name
			))
		if record.bridge_kind != KIND_STATEMENT and record.bridge_kind != KIND_EXPRESSION:
			errors.append(_error(
				ERROR_INVALID_KIND,
				"Bridge '%s' has unsupported kind '%s'." % [name, record.bridge_kind],
				name
			))
		if record.argument_count < 0:
			errors.append(_error(
				ERROR_INVALID_ARGUMENT_COUNT,
				"Bridge '%s' has a negative argument count." % name,
				name
			))
		if not _string_arrays_equal(record.parameters, parameters_for(max(0, record.argument_count))):
			errors.append(_error(
				ERROR_INVALID_PARAMETERS,
				"Bridge '%s' parameters do not match its argument count." % name,
				name
			))
		if record.definition.is_empty():
			errors.append(_error(
				ERROR_MISSING_DEFINITION,
				"Bridge '%s' has no definition source." % name,
				name
			))
		else:
			var record_newline := "\r\n" if record.definition.contains("\r\n") else "\n"
			var expected_definition := definition_for(
				name,
				record.target_method,
				record.bridge_kind,
				max(0, record.argument_count),
				record_newline
			)
			if record.definition != expected_definition:
				errors.append(_error(
					ERROR_DEFINITION_MISMATCH,
					"Bridge '%s' definition does not match its ownership metadata." % name,
					name
				))
			var expected_hash := definition_hash(record.definition)
			if record.definition_sha256.is_empty():
				errors.append(_error(
					ERROR_HASH_MISSING,
					"Bridge '%s' has no definition hash." % name,
					name
				))
			elif record.definition_sha256 != expected_hash:
				errors.append(_error(
					ERROR_HASH_MISMATCH,
					"Bridge '%s' definition hash does not match its definition." % name,
					name
				))
		if record.owner_base_path.strip_edges().is_empty():
			errors.append(_error(
				ERROR_OWNER_PATH_MISSING,
				"Bridge '%s' has no recorded owner base path." % name,
				name
			))
		if record.owner_base_sha256_before.strip_edges().is_empty():
			errors.append(_error(
				ERROR_OWNER_HASH_MISSING,
				"Bridge '%s' has no recorded pre-extraction base hash." % name,
				name
			))
		elif not is_sha256(record.owner_base_sha256_before.strip_edges()):
			errors.append(_error(
				ERROR_OWNER_HASH_INVALID,
				"Bridge '%s' has an invalid pre-extraction base hash." % name,
				name
			))
	return {"ok": errors.is_empty(), "errors": errors, "bridge_names": names}


static func find_collisions(
	records,
	forbidden_identifiers: Dictionary = {},
) -> Array:
	return validate_bridge_records(records, forbidden_identifiers).get("errors", [])


static func validate_bridge_against_base(
	base_source: String,
	records,
) -> Dictionary:
	var errors: Array = []
	var validated := validate_bridge_records(records, {})
	for validation_error in validated.get("errors", []):
		errors.append(validation_error)
	var parser = Parser.new()
	parser.parse(base_source)
	for parser_error in parser.errors:
		errors.append(_error(
			ERROR_BASE_PARSE_FAILED,
			str(parser_error.get("message", "Base script parse error.")),
			""
		))
	var definitions := _collect_top_level_function_definitions(base_source, parser)
	for record in normalize_records(records):
		var matching: Array = definitions.get(record.name, [])
		if matching.is_empty():
			errors.append(_error(
				ERROR_BRIDGE_MISSING,
				"Bridge '%s' is not defined directly in the adopted base script." % record.name,
				record.name
			))
		elif matching.size() > 1:
			errors.append(_error(
				ERROR_BRIDGE_DUPLICATE,
				"Bridge '%s' is defined %d times in the adopted base script." % [
					record.name, matching.size()
				],
				record.name
			))
		elif str(matching[0].get("source", "")) != record.definition:
			errors.append(_error(
				ERROR_BRIDGE_MODIFIED,
				"Bridge '%s' source in the adopted base script does not match its ownership metadata." % record.name,
				record.name
			))
	return {"ok": errors.is_empty(), "errors": errors}


static func validate_owned_bridges(
	provenance,
	base_source: String,
	options: Dictionary = {},
) -> Dictionary:
	var result := {
		"ok": true,
		"errors": [],
		"records": [],
		"bridge_names": [],
	}
	if provenance == null:
		return result
	var raw_records = provenance.get("managed_bridges")
	if raw_records == null:
		return result
	if not (raw_records is Array):
		result["errors"].append(_error(
			ERROR_INVALID_RECORDS,
			"Adoption provenance managed_bridges must be an array."
		))
		result["ok"] = false
		return result
	if raw_records.is_empty():
		return result
	var records := normalize_records(raw_records)
	if records.size() != raw_records.size():
		result["errors"].append(_error(
			ERROR_INVALID_RECORD,
			"Adoption provenance contains invalid bridge records."
		))
	var validation := validate_bridge_records(raw_records, {})
	for validation_error in validation.get("errors", []):
		result["errors"].append(validation_error)
	var signatures := {}
	for record in records:
		var record_newline := "\r\n" if record.definition.contains("\r\n") else "\n"
		var key := signature_key(
			record.target_method, record.bridge_kind, max(0, record.argument_count), record_newline
		)
		if signatures.has(key):
			result["errors"].append(_error(
				ERROR_AMBIGUOUS_DEFINITION,
				"Bridges '%s' and '%s' have ambiguous duplicate ownership for target '%s'." % [
					str(signatures[key]), record.name, record.target_method
				],
				record.name
			))
		else:
			signatures[key] = record.name
	var base_validation := validate_bridge_against_base(base_source, raw_records)
	for base_error in base_validation.get("errors", []):
		result["errors"].append(base_error)
	var expected_base_path := str(options.get("base_path", "")).strip_edges().simplify_path()
	if not expected_base_path.is_empty():
		for record in records:
			if not record.owner_base_path.strip_edges().is_empty() and (
				record.owner_base_path.strip_edges().simplify_path() != expected_base_path
			):
				result["errors"].append(_error(
					ERROR_OWNER_PATH_MISMATCH,
					"Bridge '%s' is owned by base '%s', not '%s'." % [
						record.name,
						record.owner_base_path,
						expected_base_path,
					],
					record.name
				))
	result["records"] = records
	result["bridge_names"] = validation.get("bridge_names", []).duplicate()
	result["ok"] = result["errors"].is_empty()
	return result


static func plan_cleanup(
	base_source: String,
	records,
	options: Dictionary = {},
) -> Dictionary:
	var result := _cleanup_result()
	result["source_sha256"] = definition_hash(base_source)
	result["proposed_source"] = base_source
	result["proposed_sha256"] = result["source_sha256"]
	var expected_source_sha256 := str(options.get("expected_source_sha256", "")).strip_edges()
	if not expected_source_sha256.is_empty() and expected_source_sha256 != result["source_sha256"]:
		return _fail_cleanup(
			result,
			ERROR_SOURCE_HASH_MISMATCH,
			"The adopted base source hash does not match the expected pre-cleanup hash."
		)
	if not (records is Array):
		return _fail_cleanup(
			result,
			ERROR_INVALID_RECORDS,
			"Bridge records must be an array."
		)
	var normalized := normalize_records(records)
	if not records.is_empty() and normalized.size() != records.size():
		return _fail_cleanup(
			result,
			ERROR_INVALID_RECORD,
			"Bridge records must be LifecycleBridgeRecord resources or dictionaries."
		)
	if normalized.is_empty():
		var no_record_validation := _validate_source(base_source)
		result["ok"] = bool(no_record_validation.get("ok", false))
		result["errors"] = no_record_validation.get("errors", []).duplicate(true)
		result["parse_ok"] = bool(no_record_validation.get("parse_ok", false))
		result["coverage_complete"] = bool(no_record_validation.get("coverage_complete", false))
		if not bool(result["ok"]):
			_set_cleanup_error(result, result["errors"])
		return result
	var validation := validate_bridge_records(records, {})
	if not bool(validation.get("ok", false)):
		result["errors"] = validation.get("errors", []).duplicate(true)
		_set_cleanup_error(result, validation.get("errors", []))
		return result
	var expected_base_path := str(options.get("base_path", "")).strip_edges().simplify_path()
	if not expected_base_path.is_empty():
		for record in normalized:
			if record.owner_base_path.strip_edges().simplify_path() != expected_base_path:
				var mismatch_error := _error(
					ERROR_OWNER_PATH_MISMATCH,
					"Bridge '%s' is owned by base '%s', not '%s'." % [
						record.name,
						record.owner_base_path,
						expected_base_path,
					],
					record.name
				)
				result["errors"] = [mismatch_error]
				_set_cleanup_error(result, result["errors"])
				return result
	var base_validation := validate_bridge_against_base(base_source, records)
	if not bool(base_validation.get("ok", false)):
		result["errors"] = base_validation.get("errors", []).duplicate(true)
		_set_cleanup_error(result, result["errors"])
		return result
	var base_source_validation := _validate_source(base_source)
	if not bool(base_source_validation.get("ok", false)):
		result["errors"] = base_source_validation.get("errors", []).duplicate(true)
		result["parse_ok"] = bool(base_source_validation.get("parse_ok", false))
		result["coverage_complete"] = bool(base_source_validation.get("coverage_complete", false))
		_set_cleanup_error(result, result["errors"])
		return result

	var referenced_bridges := _collect_referenced_bridge_names(normalized, options)
	var requested_referenced: Array = []
	for record in normalized:
		if referenced_bridges.has(record.name) and not requested_referenced.has(record.name):
			requested_referenced.append(record.name)
	if not requested_referenced.is_empty():
		var reference_errors: Array = []
		for bridge_name in requested_referenced:
			reference_errors.append(_error(
				ERROR_BRIDGE_REFERENCED,
				"Bridge '%s' is still referenced by an extracted lifecycle function and cannot be removed." % bridge_name,
				bridge_name
			))
		result["errors"] = reference_errors
		result["referenced_bridge_names"] = requested_referenced.duplicate()
		result["error_code"] = ERROR_BRIDGE_REFERENCED
		result["error"] = str(reference_errors[0].get("message", ""))
		return result

	var parser = Parser.new()
	parser.parse(base_source)
	var definitions := _collect_top_level_function_definitions(base_source, parser)
	var removals: Array = []
	for record in normalized:
		var matching: Array = definitions.get(record.name, [])
		var definition: Dictionary = matching[0]
		removals.append({
			"name": record.name,
			"start_offset": int(definition.get("start_offset", 0)),
			"end_offset": int(definition.get("end_offset", 0)),
		})
	removals.sort_custom(func(a, b): return int(a["start_offset"]) < int(b["start_offset"]))
	var parts: Array = []
	var cursor := 0
	for removal in removals:
		var start_offset := int(removal["start_offset"])
		var end_offset := int(removal["end_offset"])
		if (
			start_offset < cursor
			or end_offset > base_source.length()
			or end_offset < start_offset
		):
			return _fail_cleanup(
				result,
				ERROR_BRIDGE_MODIFIED,
				"Bridge removal ranges overlap or exceed the adopted base source."
			)
		parts.append(base_source.substr(cursor, start_offset - cursor))
		result["removed_bridge_names"].append(str(removal["name"]))
		cursor = end_offset
	parts.append(base_source.substr(cursor))
	var proposed_source := "".join(parts)
	var proposed_validation := _validate_source(proposed_source)
	result["changed"] = proposed_source != base_source
	result["proposed_source"] = proposed_source
	result["proposed_sha256"] = definition_hash(proposed_source)
	result["parse_ok"] = bool(proposed_validation.get("parse_ok", false))
	result["coverage_complete"] = bool(proposed_validation.get("coverage_complete", false))
	result["errors"] = proposed_validation.get("errors", []).duplicate(true)
	result["ok"] = bool(proposed_validation.get("ok", false))
	result["removed_ranges"] = removals
	if not bool(result["ok"]):
		_set_cleanup_error(result, result["errors"])
	return result


static func _collect_referenced_bridge_names(records: Array, options: Dictionary) -> Dictionary:
	var referenced := {}
	if records.is_empty():
		return referenced
	var active_names := {}
	var sources: Array = []
	var generated_source_value = options.get("generated_source", null)
	if generated_source_value is String and not str(generated_source_value).is_empty():
		sources.append(str(generated_source_value))
	for key in ["active_function_sources", "extracted_function_sources"]:
		var value = options.get(key, null)
		if value is Array:
			for item in value:
				if item is String or item is StringName:
					sources.append(str(item))
		elif value is Dictionary:
			for function_name in value.keys():
				var name := str(function_name).strip_edges()
				if not name.is_empty():
					active_names[name] = true
				var item = value[function_name]
				if item is String or item is StringName:
					sources.append(str(item))
		elif value is String and not str(value).is_empty():
			sources.append(str(value))
	for key in ["active_functions", "active_function_names"]:
		var value = options.get(key, null)
		if value is Array:
			for item in value:
				var name := str(item).strip_edges()
				if not name.is_empty():
					active_names[name] = true
		elif value is Dictionary:
			for function_name in value.keys():
				var name := str(function_name).strip_edges()
				if not name.is_empty():
					active_names[name] = true
	if not sources.is_empty():
		var source_identifiers := {}
		for source in sources:
			for identifier in collect_identifiers(str(source)).keys():
				source_identifiers[identifier] = true
		for record in records:
			if not record.name.is_empty() and source_identifiers.has(record.name):
				referenced[record.name] = true
	if not active_names.is_empty():
		for record in records:
			var dependents: Array = []
			if not record.dependent_functions.is_empty():
				for dependent in record.dependent_functions:
					var dependent_name := str(dependent).strip_edges()
					if not dependent_name.is_empty():
						dependents.append(dependent_name)
			elif not record.source_function.strip_edges().is_empty():
				dependents.append(record.source_function.strip_edges())
			for dependent in dependents:
				if active_names.has(dependent):
					referenced[record.name] = true
					break
	return referenced


static func _collect_top_level_function_definitions(source: String, parser) -> Dictionary:
	var definitions := {}
	for node in parser.nodes:
		if node.kind != "statement":
			continue
		if not node.has_method("get_function_name"):
			continue
		var function_name := str(node.get_function_name())
		if function_name.is_empty():
			continue
		var start_offset := int(node.start_offset)
		var end_offset := int(node.end_offset)
		if not definitions.has(function_name):
			definitions[function_name] = []
		definitions[function_name].append({
			"name": function_name,
			"start_offset": start_offset,
			"end_offset": end_offset,
			"source": source.substr(start_offset, end_offset - start_offset),
		})
	return definitions


static func _validate_source(source: String) -> Dictionary:
	var errors: Array = []
	var parser = Parser.new()
	parser.parse(source)
	var parser_errors: Array = parser.errors.duplicate(true)
	for parser_error in parser_errors:
		errors.append(parser_error)
	var split_result: Dictionary = Splitter.split(source, {})
	var coverage: Dictionary = SourceCoverage.analyze(source, split_result)
	var coverage_complete := bool(coverage.get("complete", false))
	if not coverage_complete:
		for coverage_error in coverage.get("errors", []):
			errors.append(coverage_error)
	var parse_validation: Dictionary = Validator.validate_source(source)
	if not bool(parse_validation.get("ok", false)):
		for parse_error in parse_validation.get("errors", []):
			errors.append(parse_error)
	return {
		"ok": parser_errors.is_empty() and coverage_complete and bool(parse_validation.get("ok", false)),
		"parse_ok": parser_errors.is_empty() and bool(parse_validation.get("ok", false)),
		"coverage_complete": coverage_complete,
		"errors": errors,
	}


static func _string_arrays_equal(first: Array, second: Array) -> bool:
	if first.size() != second.size():
		return false
	for index in range(first.size()):
		if str(first[index]) != str(second[index]):
			return false
	return true


static func _error(code: String, message: String, symbol: String = "") -> Dictionary:
	return {
		"code": code,
		"message": message,
		"severity": "error",
		"symbol": symbol,
	}


static func _set_cleanup_error(result: Dictionary, errors) -> void:
	if errors is Array and not errors.is_empty() and errors[0] is Dictionary:
		result["error_code"] = str(errors[0].get("code", ""))
		result["error"] = str(errors[0].get("message", ""))


static func _cleanup_result() -> Dictionary:
	return {
		"ok": false,
		"changed": false,
		"source_sha256": "",
		"proposed_source": "",
		"proposed_sha256": "",
		"removed_bridge_names": [],
		"removed_ranges": [],
		"referenced_bridge_names": [],
		"parse_ok": false,
		"coverage_complete": false,
		"errors": [],
	}


static func _fail_cleanup(result: Dictionary, code: String, message: String) -> Dictionary:
	result["ok"] = false
	result["changed"] = false
	result["removed_bridge_names"] = []
	result["removed_ranges"] = []
	result["referenced_bridge_names"] = []
	result["parse_ok"] = false
	result["coverage_complete"] = false
	var errors: Array = result.get("errors", [])
	errors.append(_error(code, message))
	result["errors"] = errors
	result["error_code"] = code
	result["error"] = message
	return result
