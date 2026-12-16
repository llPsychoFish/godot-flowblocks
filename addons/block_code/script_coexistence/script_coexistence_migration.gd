extends RefCounted

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Planner = preload("res://addons/block_code/script_coexistence/script_inheritance_planner.gd")
const Applier = preload("res://addons/block_code/script_coexistence/script_coexistence_applier.gd")
const Store = preload("res://addons/block_code/script_coexistence/generated_script_store.gd")


static func is_legacy(block_script) -> bool:
	return Planner.is_legacy(block_script)


static func detect_unsafe_state(block_code_node, block_script, scene_path: String = "") -> Dictionary:
	var result := {"ok": true, "errors": [], "ambiguous": false}
	if block_code_node == null:
		result["ok"] = false
		result["errors"].append("BlockCode node is missing.")
		return result
	var target: Node = block_code_node.get_parent()
	if target == null or not is_instance_valid(target):
		result["ok"] = false
		result["errors"].append("The target node is missing or invalid.")
		return result
	if scene_path.strip_edges().is_empty():
		var root: Node = target
		while root != null and root.owner != null:
			root = root.owner
		if root == null or root.scene_file_path.is_empty():
			result["ok"] = false
			result["errors"].append("The scene must be saved before migration.")
			return result
	if block_script == null:
		result["ok"] = false
		result["errors"].append("BlockScriptSerialization is missing.")
		return result
	var top_script = target.get_script()
	var scripts_to_check: Array = []
	var current_script = top_script
	var visited := {}
	while current_script != null and current_script is GDScript:
		var instance_id: int = current_script.get_instance_id()
		if visited.has(instance_id):
			break
		visited[instance_id] = true
		scripts_to_check.append(current_script)
		if current_script.has_method("get_base_script"):
			current_script = current_script.get_base_script()
		else:
			current_script = null
	for script in scripts_to_check:
		var source: String = script.get_source_code()
		if Identity.is_generated_source(source):
			var parsed: Dictionary = Identity.parse_header(source)
			if not bool(parsed.get("valid", false)) or not bool(parsed.get("supported", false)):
				result["ok"] = false
				result["ambiguous"] = true
				result["errors"].append("The parent script looks generated but has an invalid header.")
				return result
		elif _looks_generated_source(source):
			result["ok"] = false
			result["ambiguous"] = true
			result["errors"].append(
				"The parent script looks generated but has no valid FlowBlocks header (ambiguous migration state)."
			)
			return result
	var relationship := Planner.validate_node_relationship(target)
	if not bool(relationship.get("ok", true)):
		result["ok"] = false
		result["errors"].append_array(relationship.get("errors", []))
		return result
	return result


static func plan_migration(block_code_node, block_script, scene_path: String = "") -> Dictionary:
	var unsafe := detect_unsafe_state(block_code_node, block_script, scene_path)
	if not bool(unsafe.get("ok", true)):
		return {
			"ok": false,
			"errors": unsafe.get("errors", []),
			"error_code": "unsafe_migration_state",
		}
	return {
		"ok": true,
		"errors": [],
		"force_migration": true,
	}


static func migrate_on_save(
	block_code_node,
	block_script,
	ast_list = null,
	scene_path: String = "",
	undo_redo = null,
	overwrite_user_modified: bool = false,
	managed_root: String = Identity.GENERATED_ROOT,
	generated_path_override: String = "",
) -> Dictionary:
	var unsafe := detect_unsafe_state(block_code_node, block_script, scene_path)
	if not bool(unsafe.get("ok", true)):
		return {
			"ok": false,
			"errors": unsafe.get("errors", []),
			"error_code": "unsafe_migration_state",
			"error_text": _first_message(unsafe.get("errors", [])),
		}
	if undo_redo != null and undo_redo.has_method("create_action"):
		return Applier.commit_editor_with_undo(
			block_code_node,
			block_script,
			ast_list,
			scene_path,
			undo_redo,
			overwrite_user_modified,
			managed_root,
			generated_path_override,
			true
		)
	return Applier.commit_editor(
		block_code_node,
		block_script,
		ast_list,
		scene_path,
		overwrite_user_modified,
		managed_root,
		generated_path_override,
		Callable(),
		true
	)


static func _looks_generated_source(source: String) -> bool:
	var normalized := source.replace("\r\n", "\n").replace("\r", "\n")
	if normalized.begins_with("# @flowblocks-generated"):
		return true
	if normalized.contains("# @flowblocks-"):
		return true
	# Ignore comments and string literals before looking for FlowBlocks names.
	var code_lines: Array[String] = []
	for line in normalized.split("\n"):
		var comment_index := line.find("#")
		if comment_index >= 0:
			line = line.substr(0, comment_index)
		code_lines.append(line)
	var code := "\n".join(code_lines)
	var regex := RegEx.new()
	regex.compile("\"(?:[^\"\\\\]|\\\\.)*\"|'(?:[^'\\\\]|\\\\.)*'")
	code = regex.sub(code, "", true)
	return code.contains("_flowblocks_")


static func _first_message(errors: Array) -> String:
	if errors.is_empty():
		return ""
	var first = errors[0]
	if first is Dictionary:
		return str(first.get("message", ""))
	return str(first)