extends RefCounted

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const INHERIT_DEFAULT := "INHERIT_DEFAULT"
const BLOCK_CODE_SCRIPT_PATH := "res://addons/block_code/block_code_node/block_code.gd"

enum Mode {
	DIRECT,
	USER_EXTENDS_GENERATED,
	VISUAL_ON_TOP,
	LEGACY,
}


static func mode_name(mode: int) -> String:
	match mode:
		Mode.DIRECT:
			return "DIRECT"
		Mode.USER_EXTENDS_GENERATED:
			return "USER_EXTENDS_GENERATED"
		Mode.VISUAL_ON_TOP:
			return "VISUAL_ON_TOP"
		Mode.LEGACY:
			return "LEGACY"
	return "UNKNOWN"


static func is_legacy(block_script) -> bool:
	if block_script == null:
		return false
	var version = block_script.get("version")
	if version == null:
		return false
	var path = block_script.get("generated_script_path")
	var has_external := false
	if block_script.has_method("has_external_generated_script"):
		has_external = bool(block_script.has_external_generated_script())
	elif path != null:
		has_external = not str(path).is_empty()
	return int(version) == 0 and not has_external


static func detect_mode(node: Node, block_script = null, scene_path: String = "") -> int:
	return int(plan_for_node(node, block_script, scene_path)["mode"])


static func resolve_extends_target(node: Node, block_script = null, scene_path: String = "") -> String:
	return str(plan_for_node(node, block_script, scene_path)["extends_target"])


static func plan_for_node(node: Node, block_script = null, scene_path: String = "", force_non_legacy: bool = false) -> Dictionary:
	var result := {
		"ok": true,
		"mode": Mode.DIRECT,
		"mode_name": "DIRECT",
		"extends_target": "",
		"extends_target_is_path": false,
		"base_script_path": "",
		"user_script_path": "",
		"generated_script_path": "",
		"generated_base_script_path": "",
		"source_id": "",
		"scene_path": "",
		"node_path": "",
		"legacy": false,
		"unsaved": false,
		"missing": false,
		"ambiguous": false,
		"reuse_existing_generated": false,
		"has_generated_in_chain": false,
		"warnings": [],
		"errors": [],
	}

	var relationship := validate_node_relationship(node)
	if not bool(relationship["ok"]):
		result["ok"] = false
		result["ambiguous"] = true
		result["errors"].append_array(relationship["errors"])
		return result

	if (not force_non_legacy) and is_legacy(block_script):
		result["mode"] = Mode.LEGACY
		result["mode_name"] = mode_name(Mode.LEGACY)
		result["legacy"] = true
		result["extends_target"] = str(block_script.get("script_inherits"))
		return result

	var top_script = node.get_script()
	var chain := _script_chain(top_script)

	var resolved_scene_path := _resolve_scene_path(node, scene_path)
	var node_path := _node_path_for_plan(node)
	result["scene_path"] = resolved_scene_path
	result["node_path"] = str(node_path)

	var computed_generated_path := ""
	if resolved_scene_path.is_empty():
		result["unsaved"] = true
		result["warnings"].append(
			"The scene is unsaved. Save the scene before generating script files."
		)
	else:
		var path_info: Dictionary = Identity.generated_path_for(resolved_scene_path, node_path)
		if bool(path_info["ok"]):
			result["source_id"] = path_info["source_id"]
			computed_generated_path = path_info["path"]
		else:
			result["warnings"].append("Generated script path cannot be resolved: %s" % path_info["error"])

	_collect_missing_state(result, block_script, chain)
	if not _validate_chain_headers(result, chain):
		return result

	var generated_scripts: Array = []
	for script in chain:
		if Identity.is_generated_script(script):
			generated_scripts.append(script)
	if generated_scripts.size() > 1:
		_add_ambiguity(
			result,
			"The script chain contains multiple generated scripts. Resolve the inheritance chain before generating blocks."
		)
		return result

	var metadata_generated_path := ""
	var metadata_base_path := ""
	if block_script != null:
		metadata_generated_path = str(block_script.get("generated_script_path"))
		metadata_base_path = str(block_script.get("generated_base_script_path"))

	if top_script == null:
		result["mode"] = Mode.DIRECT
		result["mode_name"] = mode_name(Mode.DIRECT)
		result["extends_target"] = get_target_class_name(node, block_script)
		result["extends_target_is_path"] = false
		result["generated_script_path"] = (
			metadata_generated_path if not metadata_generated_path.is_empty() else computed_generated_path
		)
		return result

	if not (top_script is GDScript):
		_add_ambiguity(result, "The parent script is not a GDScript.")
		return result

	if Identity.is_generated_script(top_script):
		result["has_generated_in_chain"] = true
		result["reuse_existing_generated"] = true
		var generated_path := _resource_path(top_script)
		if generated_path.is_empty():
			generated_path = metadata_generated_path
		if generated_path.is_empty():
			_add_ambiguity(result, "The existing generated script has no resource path.")
			return result
		if (
			not metadata_generated_path.is_empty()
			and not _resource_path(top_script).is_empty()
			and metadata_generated_path != _resource_path(top_script)
		):
			_add_ambiguity(
				result,
				"The generated script metadata path does not match the attached script path."
			)
			return result
		result["generated_script_path"] = generated_path
		var base_script = _get_base_script(top_script)
		if base_script == null:
			result["mode"] = Mode.DIRECT
			result["mode_name"] = mode_name(Mode.DIRECT)
			var native_base := _instance_base_type(top_script)
			if native_base.is_empty():
				native_base = get_target_class_name(node, block_script)
			result["extends_target"] = native_base
			result["extends_target_is_path"] = false
			return result

		if Identity.is_generated_script(base_script):
			_add_ambiguity(
				result,
				"The script chain contains multiple generated scripts. Resolve the inheritance chain before generating blocks."
			)
			return result

		var base_path := _resource_path(base_script)
		if base_path.is_empty():
			_add_ambiguity(
				result,
				"The developer script path below the generated script cannot be resolved."
			)
			return result
		result["mode"] = Mode.VISUAL_ON_TOP
		result["mode_name"] = mode_name(Mode.VISUAL_ON_TOP)
		result["extends_target"] = base_path
		result["extends_target_is_path"] = true
		result["base_script_path"] = base_path
		result["generated_base_script_path"] = base_path
		result["user_script_path"] = base_path
		return result

	if generated_scripts.size() == 1:
		var generated_script = generated_scripts[0]
		result["has_generated_in_chain"] = true
		result["reuse_existing_generated"] = true
		var generated_path := _resource_path(generated_script)
		if generated_path.is_empty():
			generated_path = metadata_generated_path
		if generated_path.is_empty():
			_add_ambiguity(result, "The generated base script has no resource path.")
			return result
		if (
			not metadata_generated_path.is_empty()
			and not _resource_path(generated_script).is_empty()
			and metadata_generated_path != _resource_path(generated_script)
		):
			_add_ambiguity(
				result,
				"The generated script metadata path does not match the attached script path."
			)
			return result
		var user_path := _resource_path(top_script)
		if user_path.is_empty():
			_add_ambiguity(result, "The developer script path cannot be resolved.")
			return result
		var target := _extends_target_below_generated(generated_script, node, block_script)
		if target["target"].is_empty():
			_add_ambiguity(result, "The base script below the generated script cannot be resolved.")
			return result
		result["mode"] = Mode.USER_EXTENDS_GENERATED
		result["mode_name"] = mode_name(Mode.USER_EXTENDS_GENERATED)
		result["extends_target"] = target["target"]
		result["extends_target_is_path"] = target["is_path"]
		result["generated_script_path"] = generated_path
		result["user_script_path"] = user_path
		result["base_script_path"] = target["base_script_path"]
		result["generated_base_script_path"] = target["base_script_path"]
		return result

	var user_script_path := _resource_path(top_script)
	if user_script_path.is_empty():
		_add_ambiguity(result, "The developer script path cannot be resolved.")
		return result
	result["mode"] = Mode.VISUAL_ON_TOP
	result["mode_name"] = mode_name(Mode.VISUAL_ON_TOP)
	result["extends_target"] = user_script_path
	result["extends_target_is_path"] = true
	result["base_script_path"] = user_script_path
	result["generated_base_script_path"] = user_script_path
	result["user_script_path"] = user_script_path
	result["generated_script_path"] = (
		metadata_generated_path if not metadata_generated_path.is_empty() else computed_generated_path
	)
	return result


static func get_target_class_name(node: Node, block_script = null) -> String:
	if node == null:
		return ""
	if node.has_method("get_custom_class"):
		var custom_class := str(node.call("get_custom_class"))
		if not custom_class.is_empty():
			return custom_class
	if block_script != null:
		var inherits := str(block_script.get("script_inherits"))
		if not inherits.is_empty() and inherits != INHERIT_DEFAULT:
			if ClassDB.class_exists(inherits):
				if node.is_class(inherits):
					return inherits
			else:
				for class_dict in ProjectSettings.get_global_class_list():
					if str(class_dict.get("class", "")) == inherits:
						return inherits
	return node.get_class()


static func collect_base_method_names(script) -> Array[String]:
	var method_names: Array[String] = []
	var seen := {}
	var current = script
	while current != null:
		if current.has_method("get_script_method_list"):
			for method in current.get_script_method_list():
				if not method is Dictionary:
					continue
				var method_name := str(method.get("name", ""))
				if method_name.is_empty() or seen.has(method_name):
					continue
				seen[method_name] = true
				method_names.append(method_name)
		current = _get_base_script(current)
	return method_names


static func validate_node_relationship(node: Node) -> Dictionary:
	var result := {
		"ok": true,
		"errors": [],
	}
	if node == null or not is_instance_valid(node):
		result["ok"] = false
		result["errors"].append("The target node is missing or invalid.")
		return result
	var target_script = node.get_script()
	if target_script != null:
		var script_path := _resource_path(target_script)
		if script_path == BLOCK_CODE_SCRIPT_PATH:
			result["ok"] = false
			result["errors"].append("A BlockCode node cannot be its own target.")
	return result


static func _validate_chain_headers(result: Dictionary, chain: Array) -> bool:
	for script in chain:
		if not (script is GDScript):
			continue
		var source: String = script.get_source_code()
		if not Identity.is_generated_source(source):
			continue
		var parsed: Dictionary = Identity.parse_header(source)
		if not bool(parsed["valid"]) or not bool(parsed["supported"]):
			var script_path := _resource_path(script)
			if script_path.is_empty():
				script_path = "in-memory script"
			_add_ambiguity(
				result,
				"The parent script chain contains a generated script with an invalid or unsupported header: %s" % script_path
			)
			return false
	return true


static func _collect_missing_state(result: Dictionary, block_script, chain: Array) -> void:
	if block_script != null:
		var generated_path := str(block_script.get("generated_script_path"))
		if not generated_path.is_empty() and not _resource_exists(generated_path):
			result["missing"] = true
			result["warnings"].append("The generated script file is missing: %s" % generated_path)
		var base_path := str(block_script.get("generated_base_script_path"))
		if not base_path.is_empty() and not _resource_exists(base_path):
			result["missing"] = true
			result["warnings"].append("The base script file is missing: %s" % base_path)
	var reported_paths := {}
	for script in chain:
		var script_path := _resource_path(script)
		if script_path.is_empty() or reported_paths.has(script_path):
			continue
		reported_paths[script_path] = true
		if not _resource_exists(script_path):
			result["missing"] = true
			result["warnings"].append("The parent script file is missing: %s" % script_path)


static func _extends_target_below_generated(
	generated_script, node: Node, block_script
) -> Dictionary:
	var base_script = _get_base_script(generated_script)
	if base_script != null:
		var base_path := _resource_path(base_script)
		return {
			"target": base_path,
			"is_path": true,
			"base_script_path": base_path,
		}
	var native_base := _instance_base_type(generated_script)
	if native_base.is_empty():
		native_base = get_target_class_name(node, block_script)
	return {
		"target": native_base,
		"is_path": false,
		"base_script_path": "",
	}


static func _script_chain(top_script) -> Array:
	var chain: Array = []
	var current = top_script
	var visited := {}
	while current != null:
		var instance_id: int = current.get_instance_id()
		if visited.has(instance_id):
			break
		visited[instance_id] = true
		chain.append(current)
		current = _get_base_script(current)
	return chain


static func _get_base_script(script):
	if script == null:
		return null
	if script.has_method("get_base_script"):
		return script.get_base_script()
	return null


static func _resource_path(script) -> String:
	if script == null:
		return ""
	var path = script.get("resource_path")
	if path == null:
		return ""
	return str(path).strip_edges()


static func _instance_base_type(script) -> String:
	if script == null:
		return ""
	if script.has_method("get_instance_base_type"):
		return str(script.get_instance_base_type())
	return ""


static func _owning_scene_root(node: Node) -> Node:
	var root: Node = node
	while root != null:
		if not root.scene_file_path.is_empty():
			return root
		if root.owner == null:
			return root
		root = root.owner
	return root


static func _resolve_scene_path(node: Node, explicit_scene_path: String) -> String:
	var scene := str(explicit_scene_path).strip_edges()
	if not scene.is_empty():
		return scene.simplify_path()
	var root := _owning_scene_root(node)
	if root != null and not root.scene_file_path.is_empty():
		return root.scene_file_path.simplify_path()
	return ""


static func _node_path_for_plan(node: Node) -> NodePath:
	var root := _owning_scene_root(node)
	if root == null or root == node:
		return NodePath(".")
	return root.get_path_to(node)


static func _resource_exists(path: String) -> bool:
	var normalized := str(path).strip_edges()
	if normalized.is_empty():
		return true
	return FileAccess.file_exists(normalized) or ResourceLoader.exists(normalized)


static func _add_ambiguity(result: Dictionary, message: String) -> void:
	result["ok"] = false
	result["ambiguous"] = true
	result["errors"].append(message)
