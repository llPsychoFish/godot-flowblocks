extends RefCounted

const BridgeGenerator = preload("res://addons/block_code/script_adoption/script_lifecycle_bridge_generator.gd")


static func find_collisions(context, block_script, generation_result) -> Array:
	var errors: Array = []
	if context == null or generation_result == null:
		return errors
	var base := collect_base_members(context)
	var generated := _collect_generated_members(block_script, generation_result)
	var lifecycle: Dictionary = generated["lifecycle_wrappers"]
	var hooks: Dictionary = generated["hooks"]
	var helpers: Dictionary = generated["helpers"]
	var variables: Dictionary = generated["variables"]
	var custom_methods: Dictionary = generated["custom_methods"]
	var handled_base_names := {}
	var seen := {}
	var raw_format_version = generation_result.get("format_version")
	var format_version := int(raw_format_version) if raw_format_version != null else 2
	var signal_hooks = generation_result.get("signal_hooks")
	var user_signal_hook_names := {}
	if signal_hooks is Dictionary:
		for signal_name in signal_hooks:
			user_signal_hook_names["_flowblocks_on_%s" % str(signal_name)] = true
	var allowed_base_hook_names := user_signal_hook_names.duplicate()
	if format_version >= 2:
		for lifecycle_hook in [
			"_flowblocks_on_ready",
			"_flowblocks_on_process",
			"_flowblocks_on_physics_process",
		]:
			allowed_base_hook_names[lifecycle_hook] = true
		var context_signatures = context.get("signal_signatures")
		if context_signatures is Dictionary:
			for signal_name in context_signatures:
				allowed_base_hook_names["_flowblocks_on_%s" % str(signal_name)] = true
		var base_signals: Dictionary = base["signals"]
		for signal_name in base_signals:
			allowed_base_hook_names["_flowblocks_on_%s" % str(signal_name)] = true
	else:
		for hook_name in hooks:
			allowed_base_hook_names[str(hook_name)] = true
	var managed_bridge_state := _collect_managed_bridge_state(context, block_script)
	var managed_bridge_names: Dictionary = managed_bridge_state.get("names", {})
	var managed_bridge_validation: Dictionary = managed_bridge_state.get("validation", {})
	if not bool(managed_bridge_validation.get("ok", true)):
		_report_invalid_managed_bridges(
			errors, seen, managed_bridge_validation.get("errors", [])
		)

	for variable_name in variables:
		var name := str(variable_name)
		if name.begins_with("_flowblocks_"):
			_add_error(
				errors,
				seen,
				"reserved_generated_name",
				"Block variable '%s' uses the reserved _flowblocks_ namespace." % name,
				name
			)
			continue
		var collision := _find_base_member(base, name)
		if not collision.is_empty():
			_add_error(
				errors,
				seen,
				"variable_collision",
				"Block variable '%s' collides with base %s '%s' from %s." % [
					name,
					str(collision["kind"]),
					name,
					str(collision["source"]),
				],
				name
			)
			handled_base_names[name] = true

	for method_name in custom_methods:
		var name := str(method_name)
		if name.begins_with("_flowblocks_"):
			_add_error(
				errors,
				seen,
				"reserved_generated_name",
				"Generated method '%s' uses the reserved _flowblocks_ namespace." % name,
				name
			)
			continue
		var collision := _find_base_member(base, name)
		if not collision.is_empty():
			_add_error(
				errors,
				seen,
				"method_collision",
				"Generated method '%s' collides with base %s '%s' from %s." % [
					name,
					str(collision["kind"]),
					name,
					str(collision["source"]),
				],
				name
			)
			handled_base_names[name] = true

	for wrapper_name in lifecycle:
		var name := str(wrapper_name)
		if base["methods"].has(name):
			continue
		var collision := _find_base_member(base, name)
		if not collision.is_empty():
			_add_error(
				errors,
				seen,
				"lifecycle_collision",
				"Generated lifecycle wrapper '%s' collides with base %s '%s' from %s." % [
					name,
					str(collision["kind"]),
					name,
					str(collision["source"]),
				],
				name
			)
			handled_base_names[name] = true

	for helper_name in helpers:
		var name := str(helper_name)
		var collision := _find_base_member(base, name)
		if not collision.is_empty():
			_add_error(
				errors,
				seen,
				"helper_collision",
				"Generated helper '%s' collides with base %s '%s' from %s." % [
					name,
					str(collision["kind"]),
					name,
					str(collision["source"]),
				],
				name
			)
			handled_base_names[name] = true

	for hook_name in hooks:
		var name := str(hook_name)
		if format_version < 2 and base["methods"].has(name):
			continue
		var collision := _find_base_member(base, name)
		if not collision.is_empty():
			_add_error(
				errors,
				seen,
				"hook_collision",
				"Generated hook '%s' collides with base %s '%s' from %s." % [
					name,
					str(collision["kind"]),
					name,
					str(collision["source"]),
				],
				name
			)
			handled_base_names[name] = true

	for kind in ["methods", "properties", "signals", "constants"]:
		var members: Dictionary = base[kind]
		for member_name in members:
			var name := str(member_name)
			if not name.begins_with("_flowblocks_"):
				continue
			if handled_base_names.has(name):
				continue
			if kind == "methods" and managed_bridge_names.has(name):
				continue
			if kind == "methods" and allowed_base_hook_names.has(name):
				continue
			if kind == "methods" and name.begins_with(BridgeGenerator.BRIDGE_PREFIX):
				_add_error(
					errors,
					seen,
					"unowned_bridge",
					"Base method '%s' uses the reserved lifecycle bridge namespace without adoption provenance ownership." % name,
					name
				)
				handled_base_names[name] = true
				continue
			_add_error(
				errors,
				seen,
				"reserved_namespace",
				"Base %s '%s' from %s uses the reserved _flowblocks_ namespace." % [
					_kind_label(str(kind)),
					name,
					str(members[member_name]),
				],
				name
			)
	return errors


static func collect_base_members(context) -> Dictionary:
	var members := {
		"methods": {},
		"properties": {},
		"signals": {},
		"constants": {},
	}
	if context == null:
		return members
	var base_script = _load_base_script(context)
	var current_script = base_script
	var seen_scripts := {}
	while current_script != null and not seen_scripts.has(current_script):
		seen_scripts[current_script] = true
		var source := _script_source(current_script)
		if current_script.has_method("get_script_method_list"):
			for method in current_script.get_script_method_list():
				if method is Dictionary:
					_add_member(members["methods"], str(method.get("name", "")), source)
		if current_script.has_method("get_script_property_list"):
			for property in current_script.get_script_property_list():
				if property is Dictionary:
					_add_member(members["properties"], str(property.get("name", "")), source)
		if current_script.has_method("get_script_signal_list"):
			for signal_data in current_script.get_script_signal_list():
				if signal_data is Dictionary:
					_add_member(members["signals"], str(signal_data.get("name", "")), source)
		if current_script.has_method("get_script_constant_map"):
			var constants: Dictionary = current_script.get_script_constant_map()
			for constant_name in constants:
				_add_member(members["constants"], str(constant_name), source)
		if current_script.has_method("get_base_script"):
			current_script = current_script.get_base_script()
		else:
			current_script = null

	var native_class := _native_class_for(context, base_script)
	while not native_class.is_empty():
		var source := "native class %s" % native_class
		for method in ClassDB.class_get_method_list(native_class, true):
			if method is Dictionary:
				_add_member(members["methods"], str(method.get("name", "")), source)
		for property in ClassDB.class_get_property_list(native_class, true):
			if property is Dictionary:
				_add_member(members["properties"], str(property.get("name", "")), source)
		for signal_data in ClassDB.class_get_signal_list(native_class, true):
			if signal_data is Dictionary:
				_add_member(members["signals"], str(signal_data.get("name", "")), source)
		for constant_name in ClassDB.class_get_integer_constant_list(native_class, true):
			_add_member(members["constants"], str(constant_name), source)
		for enum_name in ClassDB.class_get_enum_list(native_class, true):
			_add_member(members["constants"], str(enum_name), source)
		native_class = str(ClassDB.get_parent_class(native_class))
	return members


static func _load_base_script(context):
	var target := str(context.get("extends_target"))
	if bool(context.get("extends_target_is_path")):
		return _load_script_path(target)
	if ClassDB.class_exists(target):
		return null
	var global_path := _global_class_path(target)
	if not global_path.is_empty():
		return _load_script_path(global_path)
	return null


static func _load_script_path(path: String):
	if path.is_empty():
		return null
	if not FileAccess.file_exists(path) and not ResourceLoader.exists(path):
		return null
	var loaded = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if loaded == null or not (loaded is Script):
		return null
	return loaded


static func _global_class_path(class_name_value: String) -> String:
	if class_name_value.is_empty() or not ProjectSettings.has_method("get_global_class_list"):
		return ""
	for entry in ProjectSettings.get_global_class_list():
		if entry is Dictionary and str(entry.get("class", "")) == class_name_value:
			return str(entry.get("path", ""))
	return ""


static func _native_class_for(context, base_script) -> String:
	var current_script = base_script
	while current_script != null:
		if current_script.has_method("get_instance_base_type"):
			var base_type := str(current_script.get_instance_base_type())
			if not base_type.is_empty() and ClassDB.class_exists(base_type):
				return base_type
		if current_script.has_method("get_base_script"):
			current_script = current_script.get_base_script()
		else:
			current_script = null
	var target := str(context.get("extends_target"))
	if not bool(context.get("extends_target_is_path")) and ClassDB.class_exists(target):
		return target
	return ""


static func _script_source(script) -> String:
	if script == null:
		return "base script"
	var path := str(script.get("resource_path"))
	if not path.is_empty():
		return path
	return "base script"


static func _add_member(bucket: Dictionary, name: String, source: String) -> void:
	if name.is_empty():
		return
	if not bucket.has(name):
		bucket[name] = source


static func _find_base_member(base: Dictionary, name: String) -> Dictionary:
	for kind in ["methods", "properties", "signals", "constants"]:
		var members: Dictionary = base[kind]
		if members.has(name):
			return {"kind": _kind_label(kind), "source": str(members[name])}
	return {}


static func _kind_label(kind: String) -> String:
	if kind == "properties":
		return "property"
	if kind == "methods":
		return "method"
	if kind == "signals":
		return "signal"
	if kind == "constants":
		return "constant"
	return kind


static func _collect_managed_bridge_state(context, block_script) -> Dictionary:
	var state := {
		"names": {},
		"validation": {"ok": true, "errors": [], "bridge_names": []},
	}
	if block_script == null:
		return state
	var provenance = block_script.get("adoption_provenance")
	if provenance == null:
		return state
	var raw_records = provenance.get("managed_bridges")
	if raw_records == null:
		return state
	var raw_is_array := raw_records is Array
	if raw_is_array and raw_records.is_empty():
		return state
	var names := {}
	if raw_is_array:
		for record in BridgeGenerator.normalize_records(raw_records):
			var bridge_name := str(record.name)
			if not bridge_name.is_empty():
				names[bridge_name] = true
	var base_script = _load_base_script(context)
	var base_source := ""
	var base_path := ""
	if base_script != null:
		if base_script.has_method("get_source_code"):
			base_source = str(base_script.get_source_code())
		base_path = str(base_script.get("resource_path")).strip_edges().simplify_path()
	if base_path.is_empty() and bool(context.get("extends_target_is_path")):
		base_path = str(context.get("extends_target")).strip_edges().simplify_path()
	var validation: Dictionary = BridgeGenerator.validate_owned_bridges(
		provenance, base_source, {"base_path": base_path}
	)
	return {"names": names, "validation": validation}


static func _report_invalid_managed_bridges(
	errors: Array, seen: Dictionary, validation_errors: Array
) -> void:
	var grouped := {}
	for validation_error in validation_errors:
		if not (validation_error is Dictionary):
			continue
		var symbol := str(validation_error.get("symbol", ""))
		var code := str(validation_error.get("code", "invalid_managed_bridge"))
		var message := str(validation_error.get("message", "Invalid managed bridge ownership."))
		var entry := "%s (%s)" % [message, code]
		if grouped.has(symbol):
			grouped[symbol] = "%s; %s" % [str(grouped[symbol]), entry]
		else:
			grouped[symbol] = entry
	var symbols: Array = grouped.keys()
	symbols.sort()
	for symbol in symbols:
		_add_error(
			errors,
			seen,
			"invalid_managed_bridge",
			"Adopted base managed bridge ownership is invalid: %s" % str(grouped[symbol]),
			str(symbol)
		)


static func _collect_generated_members(block_script, generation_result) -> Dictionary:
	var variables := {}
	var declared_variables = generation_result.get("declared_variables")
	if declared_variables is Array:
		for variable_name in declared_variables:
			var name := str(variable_name)
			if not name.is_empty():
				variables[name] = true
	if block_script != null:
		var block_variables = block_script.get("variables")
		if block_variables is Array:
			for variable in block_variables:
				if variable == null:
					continue
				var name := str(variable.get("var_name"))
				if not name.is_empty():
					variables[name] = true
	var lifecycle := {}
	var lifecycle_wrappers = generation_result.get("lifecycle_wrappers")
	if lifecycle_wrappers is Array:
		for wrapper_name in lifecycle_wrappers:
			var name := str(wrapper_name)
			if not name.is_empty():
				lifecycle[name] = true

	var declared_methods := {}
	var declared_method_list = generation_result.get("declared_methods")
	if declared_method_list is Array:
		for method_name in declared_method_list:
			var name := str(method_name)
			if not name.is_empty():
				declared_methods[name] = true

	var raw_format_version = generation_result.get("format_version")
	var format_version := int(raw_format_version) if raw_format_version != null else 2
	var hooks := {}
	var hook_names: Array = [
		"_flowblocks_on_ready",
		"_flowblocks_on_process",
		"_flowblocks_on_physics_process",
	]
	if format_version >= 2:
		hook_names = ["_ready_blocks", "_process_blocks", "_physics_process_blocks"]
	for hook_name in hook_names:
		if declared_methods.has(hook_name):
			hooks[hook_name] = true
	var signal_hooks = generation_result.get("signal_hooks")
	if signal_hooks is Dictionary:
		for signal_name in signal_hooks:
			hooks["_%s_blocks" % str(signal_name)] = true

	var helpers := {}
	if (
		signal_hooks is Dictionary
		and not signal_hooks.is_empty()
		and declared_methods.has("_flowblocks_connect_signals")
	):
		helpers["_flowblocks_connect_signals"] = true

	var custom_methods := {}
	for method_name in declared_methods:
		var name := str(method_name)
		if lifecycle.has(name) or hooks.has(name) or helpers.has(name):
			continue
		custom_methods[name] = true
	return {
		"variables": variables,
		"lifecycle_wrappers": lifecycle,
		"hooks": hooks,
		"helpers": helpers,
		"custom_methods": custom_methods,
	}


static func _add_error(
	errors: Array,
	seen: Dictionary,
	code: String,
	message: String,
	symbol: String
) -> void:
	var key := "%s|%s" % [code, symbol]
	if seen.has(key):
		return
	seen[key] = true
	errors.append({
		"category": "collision",
		"code": code,
		"message": message,
		"severity": "error",
		"symbol": symbol,
		"phase": "collision",
	})
