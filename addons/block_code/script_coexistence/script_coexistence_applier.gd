extends RefCounted

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Planner = preload("res://addons/block_code/script_coexistence/script_inheritance_planner.gd")
const Store = preload("res://addons/block_code/script_coexistence/generated_script_store.gd")
const Validator = preload("res://addons/block_code/script_coexistence/generated_script_validator.gd")
const Generator = preload("res://addons/block_code/code_generation/script_generator.gd")
const GenerationContext = preload("res://addons/block_code/code_generation/script_generation_context.gd")
const Types = preload("res://addons/block_code/types/types.gd")


static func generate_for_block_code(
	block_code_node,
	block_script = null,
	ast_list = null,
	scene_path: String = "",
	managed_root: String = Identity.GENERATED_ROOT,
	generated_path_override: String = "",
) -> Dictionary:
	var result := _base_result()
	if block_code_node == null:
		return _fail(result, "apply", "missing_block_code", "BlockCode node is missing.")
	if block_script == null:
		block_script = block_code_node.get("block_script")
	if block_script == null:
		return _fail(result, "semantic", "missing_block_script", "BlockScriptSerialization is missing.")
	var target: Node = block_code_node.get_parent()
	if target == null:
		return _fail(result, "apply", "missing_target", "BlockCode has no target parent node.")

	var plan: Dictionary = Planner.plan_for_node(target, block_script, scene_path)
	result["plan"] = plan
	if not bool(plan.get("ok", false)):
		result["errors"] = _plan_errors_as_errors(plan)
		result["error_code"] = "inheritance_plan_failed"
		result["error_text"] = _first_error_message(result["errors"])
		return result
	if bool(plan.get("legacy", false)):
		return _fail(
			result,
			"semantic_extends",
			"legacy_not_migrated",
			"Legacy block scripts are not migrated yet. Keep the version-0 runtime path."
		)
	if bool(plan.get("unsaved", false)) or str(plan.get("source_id", "")).is_empty():
		return _fail(
			result,
			"semantic_extends",
			"unsaved_scene",
			"The scene must be saved before generating a script file."
		)

	var generated_path := str(plan.get("generated_script_path", ""))
	if not generated_path_override.is_empty():
		generated_path = generated_path_override.simplify_path()
	if generated_path.is_empty():
		return _fail(
			result,
			"semantic_extends",
			"missing_generated_path",
			"The generated script path could not be resolved."
		)
	if not Identity.is_managed_path(generated_path, managed_root):
		return _fail(
			result,
			"file",
			"outside_managed_root",
			"Generated script path is outside the managed directory: %s" % generated_path
		)

	if ast_list == null:
		ast_list = block_script.generate_ast_list()
	var context = build_generation_context(target, block_script, plan, ast_list)
	var generation = Generator.generate_coexistence_script(ast_list, block_script, context)
	var validation: Dictionary = Validator.validate_result(generation, context)
	result["context"] = context
	result["generation"] = generation
	result["validation"] = validation
	if not bool(validation.get("ok", false)):
		result["errors"] = validation.get("errors", [])
		result["error_code"] = "validation_failed"
		result["error_text"] = _first_error_message(result["errors"])
		return result
	var source := str(validation.get("source", ""))
	if source.is_empty():
		return _fail(result, "semantic", "empty_source", "Generated source is empty.")
	result["ok"] = true
	result["source"] = source
	result["path"] = generated_path
	result["plan"] = plan
	result["metadata"] = {
		"path": generated_path,
		"body_hash": Identity.parse_header(source)["body_hash"],
		"base_script_path": str(plan.get("generated_base_script_path", "")),
	}
	return result


static func commit_editor(
	block_code_node,
	block_script = null,
	ast_list = null,
	scene_path: String = "",
	overwrite_user_modified: bool = false,
	managed_root: String = Identity.GENERATED_ROOT,
	generated_path_override: String = "",
	apply_callback: Callable = Callable(),
) -> Dictionary:
	var result: Dictionary = generate_for_block_code(
		block_code_node,
		block_script,
		ast_list,
		scene_path,
		managed_root,
		generated_path_override
	)
	if not bool(result.get("ok", false)):
		return result
	if block_script == null:
		block_script = block_code_node.get("block_script")
	var target: Node = block_code_node.get_parent()
	var plan: Dictionary = result["plan"]
	var generated_path := str(result["path"])
	var source := str(result["source"])
	var source_id := str(plan.get("source_id", ""))
	var write_result: Dictionary = Store.write_validated(
		generated_path, source, overwrite_user_modified, managed_root
	)
	result["write_result"] = write_result
	if not bool(write_result.get("ok", false)):
		result["ok"] = false
		result["needs_confirmation"] = bool(write_result.get("needs_confirmation", false))
		result["error_code"] = str(write_result.get("error_code", "write_failed"))
		var message := str(write_result.get("error", "Could not write generated script."))
		result["error_text"] = message
		result["errors"] = result.get("errors", [])
		result["errors"].append(_error("file", result["error_code"], message, generated_path))
		return result

	var write_action := str(write_result.get("action", ""))
	var wrote_file := write_action != "unchanged"
	var previous_existed := bool(write_result.get("previous_existed", false))
	var previous_source := str(write_result.get("previous_source", ""))
	var previous_script = target.get_script()
	var previous_properties := _snapshot_script_properties(target)

	var apply_result: Dictionary
	if apply_callback.is_valid():
		var callback_value = apply_callback.call(target, plan, generated_path, source)
		if callback_value is Dictionary:
			apply_result = callback_value
		elif callback_value is bool:
			apply_result = {
				"ok": bool(callback_value),
				"error": "" if bool(callback_value) else "Injected apply failure.",
			}
		else:
			apply_result = {"ok": true, "error": ""}
	else:
		apply_result = _apply_editor_script(target, plan, generated_path, block_script)
	result["apply_result"] = apply_result
	if not bool(apply_result.get("ok", false)):
		var apply_message := str(apply_result.get("error", "Could not attach generated script."))
		_restore_target_script(target, previous_script, previous_properties)
		if wrote_file:
			var rollback_error: Error = Store.restore_previous(
				generated_path,
				previous_existed,
				previous_source,
				source_id,
				source,
				managed_root
			)
			if rollback_error != OK and not str(write_result.get("backup_path", "")).is_empty():
				var current := _read_source(generated_path)
				if current == source:
					rollback_error = Store.write_atomic(generated_path, previous_source)
			result["rollback_error"] = rollback_error
			if rollback_error != OK:
				result["errors"].append(
					_error(
						"apply",
						"rollback_failed",
						"Could not restore the previous generated file after an apply failure.",
						generated_path
					)
				)
		result["ok"] = false
		result["error_code"] = "apply_failed"
		result["error_text"] = apply_message
		result["errors"].append(_error("apply", "apply_failed", apply_message, str(target.name)))
		return result

	block_script.generated_script = source
	block_script.set_generated_metadata(
		generated_path,
		str(result["metadata"]["body_hash"]),
		str(result["metadata"]["base_script_path"])
	)
	if ast_list != null and block_script.has_method("update_from_ast_list"):
		block_script.update_from_ast_list(ast_list)
	result["ok"] = true
	result["applied"] = true
	result["needs_confirmation"] = false
	return result


static func apply_runtime(
	block_code_node,
	scene_path: String = "",
	managed_root: String = Identity.GENERATED_ROOT,
) -> Dictionary:
	var result := _base_result()
	if block_code_node == null:
		return _fail(result, "apply", "missing_block_code", "BlockCode node is missing.")
	var block_script = block_code_node.get("block_script")
	if block_script == null:
		return _fail(result, "semantic", "missing_block_script", "BlockScriptSerialization is missing.")
	var target: Node = block_code_node.get_parent()
	if target == null:
		return _fail(result, "apply", "missing_target", "BlockCode has no target parent node.")
	var plan: Dictionary = Planner.plan_for_node(target, block_script, scene_path)
	result["plan"] = plan
	if not bool(plan.get("ok", false)):
		result["errors"] = _plan_errors_as_errors(plan)
		result["error_code"] = "inheritance_plan_failed"
		result["error_text"] = _first_error_message(result["errors"])
		return result
	if bool(plan.get("legacy", false)):
		return _fail(
			result,
			"semantic_extends",
			"legacy_not_migrated",
			"Legacy block scripts use the legacy runtime fallback."
		)
	var generated_path := str(plan.get("generated_script_path", ""))
	if generated_path.is_empty():
		return _fail(
			result,
			"file",
			"missing_generated_path",
			"The generated script path is missing."
		)

	if script_matches_mode(target, plan, generated_path, str(plan.get("source_id", ""))):
		result["ok"] = true
		result["skipped"] = true
		result["applied"] = false
		result["path"] = generated_path
		return result

	var mode := int(plan.get("mode", Planner.Mode.LEGACY))
	if mode == Planner.Mode.USER_EXTENDS_GENERATED:
		return _fail(
			result,
			"apply",
			"user_script_not_attached",
			"The parent node is not using the expected user script that extends the generated script."
		)

	var source := ""
	var file_info: Dictionary = Store.read(generated_path)
	if bool(file_info.get("exists", false)):
		if (
			not bool(file_info.get("is_generated", false))
			or not bool(file_info.get("valid_header", false))
			or not bool(file_info.get("supported", false))
		):
			return _fail(
				result,
				"file",
				"invalid_generated_file",
				"Generated script file is invalid: %s" % generated_path
			)
		if not str(plan.get("source_id", "")).is_empty() and str(file_info.get("source_id", "")) != str(plan.get("source_id", "")):
			return _fail(
				result,
				"file",
				"source_id_mismatch",
				"Generated script source ID does not match this block script: %s" % generated_path
			)
		source = str(file_info.get("source", ""))
	else:
		var inline_source := str(block_script.get("generated_script"))
		var parsed := Identity.parse_header(inline_source)
		if (
			not bool(parsed.get("is_generated", false))
			or not bool(parsed.get("valid", false))
			or not bool(parsed.get("supported", false))
			or not bool(parsed.get("body_hash_matches", false))
			or not bool(parsed.get("header_hash_matches", false))
		):
			return _fail(
				result,
				"file",
				"missing_generated_file",
				"Generated script file is missing and no valid inline snapshot is available: %s" % generated_path
			)
		if not str(plan.get("source_id", "")).is_empty() and str(parsed.get("source_id", "")) != str(plan.get("source_id", "")):
			return _fail(
				result,
				"file",
				"source_id_mismatch",
				"Generated snapshot source ID does not match this block script."
			)
		source = inline_source

	var validation: Dictionary = Validator.validate_source(source)
	result["validation"] = validation
	if not bool(validation.get("ok", false)):
		result["errors"] = validation.get("errors", [])
		result["error_code"] = "invalid_generated_source"
		result["error_text"] = _first_error_message(result["errors"])
		return result

	var loaded_script = _load_script_for_apply(generated_path, source)
	if loaded_script == null:
		return _fail(
			result,
			"apply",
			"script_load_failed",
			"Could not load generated script: %s" % generated_path
		)
	var previous_script = target.get_script()
	var previous_properties := _snapshot_script_properties(target)
	target.set_script(loaded_script)
	_restore_script_properties(target, previous_properties)
	if not script_matches_mode(target, plan, generated_path, str(plan.get("source_id", ""))):
		target.set_script(previous_script)
		_restore_script_properties(target, previous_properties)
		return _fail(
			result,
			"apply",
			"attach_verification_failed",
			"Generated script attachment did not match the planned inheritance mode."
		)
	result["ok"] = true
	result["applied"] = true
	result["skipped"] = false
	result["path"] = generated_path
	return result


static func script_matches_mode(
	target: Node,
	plan: Dictionary,
	generated_path: String = "",
	source_id: String = "",
) -> bool:
	if target == null or plan.is_empty():
		return false
	var mode := int(plan.get("mode", Planner.Mode.LEGACY))
	if mode == Planner.Mode.DIRECT or mode == Planner.Mode.VISUAL_ON_TOP:
		var script = target.get_script()
		if script == null or not Identity.is_generated_script(script):
			return false
		if not generated_path.is_empty() and not str(script.resource_path).is_empty() and str(script.resource_path) != generated_path:
			return false
		if not source_id.is_empty():
			var parsed := Identity.parse_header(script.get_source_code())
			if not bool(parsed.get("valid", false)) or str(parsed.get("source_id", "")) != source_id:
				return false
		return true
	if mode == Planner.Mode.USER_EXTENDS_GENERATED:
		var top_script = target.get_script()
		if top_script == null or Identity.is_generated_script(top_script):
			return false
		var generated_script = Identity.top_generated_script(top_script)
		if generated_script == null:
			return false
		if not generated_path.is_empty() and not str(generated_script.resource_path).is_empty() and str(generated_script.resource_path) != generated_path:
			return false
		if not source_id.is_empty():
			var parsed := Identity.parse_header(generated_script.get_source_code())
			if not bool(parsed.get("valid", false)) or str(parsed.get("source_id", "")) != source_id:
				return false
		return true
	return false


static func build_generation_context(
	target: Node, block_script, plan: Dictionary, ast_list
) -> GenerationContext:
	var mode := int(plan.get("mode", Planner.Mode.DIRECT))
	var base_script = _base_script_for_mode(target, mode)
	var base_method_names: Array[String] = Planner.collect_base_method_names(base_script)
	var signal_signatures := {}
	for signal_name in _requested_signals(ast_list):
		var metadata := _find_signal_metadata(target, signal_name)
		if metadata.is_empty():
			continue
		var formatted_args: Array = []
		for arg_data in metadata.get("args", []):
			if not (arg_data is Dictionary):
				continue
			formatted_args.append({
				"name": str(arg_data.get("name", "arg%d" % formatted_args.size())),
				"type": _format_signal_arg_type(arg_data),
			})
		signal_signatures[signal_name] = formatted_args
	return GenerationContext.new(
		str(plan.get("extends_target", "")),
		bool(plan.get("extends_target_is_path", false)),
		base_method_names,
		signal_signatures,
		str(plan.get("source_id", ""))
	)


static func _base_script_for_mode(target: Node, mode: int):
	var top_script = target.get_script()
	if mode == Planner.Mode.VISUAL_ON_TOP:
		if top_script != null and Identity.is_generated_script(top_script):
			return top_script.get_base_script()
		return top_script
	if mode == Planner.Mode.USER_EXTENDS_GENERATED:
		var generated_script = Identity.top_generated_script(top_script)
		if generated_script != null:
			return generated_script.get_base_script()
		return null
	if mode == Planner.Mode.DIRECT and top_script != null and Identity.is_generated_script(top_script):
		return top_script.get_base_script()
	return null


static func _requested_signals(ast_list) -> Array[String]:
	var signals: Array[String] = []
	var seen := {}
	if ast_list == null:
		return signals
	var entry_asts: Array = ast_list.get_top_level_nodes_of_type(Types.BlockType.ENTRY)
	for entry_ast in entry_asts:
		if entry_ast.root == null or entry_ast.root.data == null:
			continue
		var signal_name := str(entry_ast.root.data.get("signal_name"))
		if not signal_name.is_empty() and not seen.has(signal_name):
			seen[signal_name] = true
			signals.append(signal_name)
	signals.sort()
	return signals


static func _find_signal_metadata(target: Node, signal_name: String) -> Dictionary:
	var script = target.get_script()
	while script != null:
		if script.has_method("has_script_signal") and script.has_script_signal(signal_name):
			if script.has_method("get_script_signal_list"):
				for metadata in script.get_script_signal_list():
					if str(metadata.get("name", "")) == signal_name:
						return metadata
		if script.has_method("get_base_script"):
			script = script.get_base_script()
		else:
			script = null
	var native_class := String(target.get_class())
	while not native_class.is_empty():
		if ClassDB.class_has_signal(native_class, signal_name):
			return ClassDB.class_get_signal(native_class, signal_name)
		native_class = String(ClassDB.get_parent_class(native_class))
	return {}


static func _format_signal_arg_type(arg_data: Dictionary) -> String:
	var type_id := int(arg_data.get("type", TYPE_NIL))
	if type_id == TYPE_NIL:
		return ""
	if type_id == TYPE_OBJECT:
		var class_name_value := str(arg_data.get("class_name", ""))
		if not class_name_value.is_empty():
			return class_name_value
		return "Object"
	var text := type_string(type_id)
	return text


static func _apply_editor_script(
	target: Node, plan: Dictionary, generated_path: String, block_script
) -> Dictionary:
	var mode := int(plan.get("mode", Planner.Mode.DIRECT))
	if mode == Planner.Mode.USER_EXTENDS_GENERATED:
		if script_matches_mode(target, plan, generated_path, str(plan.get("source_id", ""))):
			return {"ok": true, "error": ""}
		return {
			"ok": false,
			"error": "The existing user script does not extend the generated script yet. Change the user script explicitly before applying.",
		}
	var source := _read_source(generated_path)
	var loaded_script = _load_script_for_apply(generated_path, source)
	if loaded_script == null:
		return {"ok": false, "error": "Could not load generated script: %s" % generated_path}
	var properties := _snapshot_script_properties(target)
	target.set_script(loaded_script)
	_restore_script_properties(target, properties)
	if not script_matches_mode(target, plan, generated_path, str(plan.get("source_id", ""))):
		return {"ok": false, "error": "Attached script does not match the planned inheritance mode."}
	return {"ok": true, "error": ""}


static func _load_script_for_apply(path: String, source: String):
	if FileAccess.file_exists(path):
		var loaded = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
		if loaded is GDScript and loaded.can_instantiate():
			if loaded.get_source_code() == source:
				return loaded
	var dynamic_script := GDScript.new()
	dynamic_script.set_source_code(source)
	var reload_error := dynamic_script.reload()
	if reload_error != OK or not dynamic_script.can_instantiate():
		return null
	return dynamic_script


static func _snapshot_script_properties(node: Node) -> Dictionary:
	var values := {}
	if node == null:
		return values
	for property in node.get_property_list():
		if int(property.get("usage", 0)) & PROPERTY_USAGE_SCRIPT_VARIABLE:
			values[property.get("name")] = node.get(property.get("name"))
	return values


static func _restore_script_properties(node: Node, values: Dictionary) -> void:
	if node == null:
		return
	for property_name in values:
		node.set(property_name, values[property_name])


static func _restore_target_script(
	target: Node, previous_script, previous_properties: Dictionary
) -> void:
	if target == null:
		return
	target.set_script(previous_script)
	_restore_script_properties(target, previous_properties)


static func _read_source(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path)


static func _base_result() -> Dictionary:
	return {
		"ok": false,
		"errors": [],
		"warnings": [],
		"error_code": "",
		"error_text": "",
		"source": "",
		"path": "",
		"plan": {},
		"context": null,
		"generation": null,
		"validation": {},
		"metadata": {},
		"needs_confirmation": false,
		"applied": false,
		"skipped": false,
	}


static func _fail(result: Dictionary, category: String, code: String, message: String) -> Dictionary:
	result["ok"] = false
	result["error_code"] = code
	result["error_text"] = message
	result["errors"] = result.get("errors", [])
	result["errors"].append(_error(category, code, message, ""))
	return result


static func _error(category: String, code: String, message: String, symbol: String) -> Dictionary:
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


static func _plan_errors_as_errors(plan: Dictionary) -> Array:
	var errors: Array = []
	for message in plan.get("errors", []):
		errors.append(_error("semantic_extends", "invalid_inheritance_plan", str(message), ""))
	if errors.is_empty():
		errors.append(
			_error(
				"semantic_extends",
				"invalid_inheritance_plan",
				"Could not plan script inheritance for this node.",
				""
			)
		)
	return errors


static func _first_error_message(errors: Array) -> String:
	if errors.is_empty():
		return ""
	var first = errors[0]
	if first is Dictionary:
		return str(first.get("message", ""))
	return str(first)
