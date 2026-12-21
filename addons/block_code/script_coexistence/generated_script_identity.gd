extends RefCounted

const MARKER_PREFIX := "# @flowblocks-generated v"
const SOURCE_PREFIX := "# @flowblocks-source: "
const HASH_PREFIX := "# @flowblocks-body-sha256: "
const HEADER_HASH_PREFIX := "# @flowblocks-header-sha256: "
const FORMAT_VERSION := 1
const GENERATED_ROOT := "res://generated/flowblocks/"
const ADOPTED_BASE_SUFFIX := "_adopted_base.gd"
const LEGACY_TRAILING_NEWLINE_COUNTS := [1, 2, 3]


static func is_generated_source(source: String) -> bool:
	var normalized := _normalize_newlines(source)
	var first_line := normalized
	var newline_index := normalized.find("\n")
	if newline_index != -1:
		first_line = normalized.substr(0, newline_index)
	if not first_line.begins_with(MARKER_PREFIX):
		return false
	var version_text := first_line.substr(MARKER_PREFIX.length()).strip_edges()
	return version_text.is_valid_int() and int(version_text) > 0


static func is_generated_script(script) -> bool:
	if script == null:
		return false
	if not script is GDScript:
		return false
	if not script.has_method("get_source_code"):
		return false
	return is_generated_source(script.get_source_code())


static func chain_contains_generated(script) -> bool:
	return find_generated_scripts_in_chain(script).size() > 0


static func find_generated_scripts_in_chain(script) -> Array:
	var generated_scripts: Array = []
	var current = script
	while current != null:
		if is_generated_script(current):
			generated_scripts.append(current)
		if current.has_method("get_base_script"):
			current = current.get_base_script()
		else:
			current = null
	return generated_scripts


static func top_generated_script(script):
	var current = script
	while current != null:
		if is_generated_script(current):
			return current
		if current.has_method("get_base_script"):
			current = current.get_base_script()
		else:
			current = null
	return null


static func make_source(body: String, source_id: String) -> String:
	var normalized_body := canonicalize_body(body)
	var safe_source_id := str(source_id).replace("\r", " ").replace("\n", " ")
	var body_hash := compute_body_hash(normalized_body)
	var header_hash := compute_header_hash(FORMAT_VERSION, safe_source_id, body_hash)
	return (
		"%s%d\n%s%s\n%s%s\n%s%s\n%s"
		% [
			MARKER_PREFIX,
			FORMAT_VERSION,
			SOURCE_PREFIX,
			safe_source_id,
			HASH_PREFIX,
			body_hash,
			HEADER_HASH_PREFIX,
			header_hash,
			normalized_body,
		]
	)


static func parse_header(source: String) -> Dictionary:
	var result := {
		"is_generated": false,
		"valid": false,
		"supported": false,
		"version": 0,
		"source_id": "",
		"stored_body_hash": "",
		"stored_header_hash": "",
		"body_hash": "",
		"header_hash": "",
		"body": "",
		"body_hash_matches": false,
		"header_hash_matches": false,
		"error": "",
	}
	var normalized := _normalize_newlines(source)
	var lines: Array[String] = []
	var offset := 0
	for _i in range(4):
		var newline_index := normalized.find("\n", offset)
		if newline_index == -1:
			lines.append(normalized.substr(offset))
			offset = normalized.length()
			break
		lines.append(normalized.substr(offset, newline_index - offset))
		offset = newline_index + 1
	if lines.is_empty() or not lines[0].begins_with(MARKER_PREFIX):
		result.error = "Not a FlowBlocks generated source."
		return result
	result.is_generated = true
	var version_text := lines[0].substr(MARKER_PREFIX.length()).strip_edges()
	if not version_text.is_valid_int():
		result.error = "Invalid FlowBlocks generated format version."
		return result
	result.version = int(version_text)
	result.supported = result.version == FORMAT_VERSION
	if not result.supported:
		result.error = "Unsupported FlowBlocks generated format version: %d." % result.version
		return result
	if lines.size() < 4:
		result.error = "Incomplete FlowBlocks generated header."
		return result
	if not lines[1].begins_with(SOURCE_PREFIX):
		result.error = "Missing FlowBlocks source metadata."
		return result
	if not lines[2].begins_with(HASH_PREFIX):
		result.error = "Missing FlowBlocks body hash metadata."
		return result
	if not lines[3].begins_with(HEADER_HASH_PREFIX):
		result.error = "Missing FlowBlocks header hash metadata."
		return result
	result.source_id = lines[1].substr(SOURCE_PREFIX.length())
	result.stored_body_hash = lines[2].substr(HASH_PREFIX.length())
	result.stored_header_hash = lines[3].substr(HEADER_HASH_PREFIX.length())
	if result.source_id.is_empty():
		result.error = "Empty FlowBlocks source metadata."
		return result
	if result.stored_body_hash.is_empty():
		result.error = "Empty FlowBlocks body hash metadata."
		return result
	if result.stored_header_hash.is_empty():
		result.error = "Empty FlowBlocks header hash metadata."
		return result
	if not _is_sha256_hex(result.stored_body_hash):
		result.error = "Invalid FlowBlocks body hash metadata."
		return result
	if not _is_sha256_hex(result.stored_header_hash):
		result.error = "Invalid FlowBlocks header hash metadata."
		return result
	result.body = normalized.substr(offset)
	result.body_hash = compute_body_hash(result.body)
	result.body_hash_matches = _matches_stored_body_hash(result.body, result.stored_body_hash)
	result.header_hash = compute_header_hash(result.version, result.source_id, result.stored_body_hash)
	result.header_hash_matches = result.header_hash == result.stored_header_hash
	result.valid = true
	return result


static func compute_body_hash(body: String) -> String:
	return canonicalize_body(body).sha256_text()


# Trailing newlines do not change executable GDScript. Identity uses a canonical
# body that ends with exactly one newline, and an empty body stays empty.
static func canonicalize_body(body: String) -> String:
	var normalized := _normalize_newlines(body)
	while normalized.ends_with("\n"):
		normalized = normalized.substr(0, normalized.length() - 1)
	if normalized.is_empty():
		return ""
	return normalized + "\n"


static func _matches_stored_body_hash(body: String, stored_hash: String) -> bool:
	if compute_body_hash(body) == stored_hash:
		return true
	# Older headers hash the exact body bytes. Accept them explicitly.
	if _normalize_newlines(body).sha256_text() == stored_hash:
		return true
	# Older generated bodies ended with two or three newlines. A later editor
	# save can trim that to one or zero. Accept only those legacy newline counts
	# so code, comments, and interior whitespace still change the hash.
	var trimmed := canonicalize_body(body)
	if trimmed.is_empty():
		return false
	trimmed = trimmed.substr(0, trimmed.length() - 1)
	for count in LEGACY_TRAILING_NEWLINE_COUNTS:
		if (trimmed + "\n".repeat(count)).sha256_text() == stored_hash:
			return true
	return false


static func compute_header_hash(version: int, source_id: String, body_hash: String) -> String:
	var payload := "v%d\n%s\n%s" % [version, source_id, body_hash]
	return payload.sha256_text()


static func is_body_modified(source: String) -> bool:
	if not is_generated_source(source):
		return false
	var parsed := parse_header(source)
	if not parsed.is_generated:
		return false
	if not parsed.valid:
		return true
	return not parsed.body_hash_matches


static func is_header_modified(source: String) -> bool:
	if not is_generated_source(source):
		return false
	var parsed := parse_header(source)
	if not parsed.is_generated:
		return false
	if not parsed.valid:
		return true
	return not parsed.header_hash_matches


static func is_modified(source: String) -> bool:
	if not is_generated_source(source):
		return false
	return is_header_modified(source) or is_body_modified(source)


static func generated_path_for(
	scene_path: String, node_path, managed_root: String = GENERATED_ROOT
) -> Dictionary:
	var result := {
		"ok": false,
		"path": "",
		"source_id": "",
		"error": "",
	}
	var scene := str(scene_path).strip_edges()
	if scene.is_empty():
		result.error = "Scene path is required."
		return result
	scene = scene.simplify_path()
	if not scene.begins_with("res://") or scene == "res://":
		result.error = "Scene path must be a saved res:// path."
		return result
	var normalized_root := str(managed_root).strip_edges().simplify_path().trim_suffix("/")
	if (
		normalized_root.is_empty()
		or not (normalized_root.begins_with("res://") or normalized_root.begins_with("user://"))
	):
		result.error = "Managed root must be a res:// or user:// path."
		return result
	var relative_scene := scene.trim_prefix("res://")
	var scene_file_name := relative_scene.get_file()
	var scene_base_name := scene_file_name.get_basename()
	if scene_base_name.is_empty():
		result.error = "Scene path has no file name."
		return result
	var raw_node_path := str(node_path).strip_edges()
	if raw_node_path.is_empty() or raw_node_path == ".":
		raw_node_path = "."
	else:
		if raw_node_path.begins_with("/"):
			result.error = "Node path must be relative to the scene root."
			return result
		for segment in raw_node_path.split("/", true):
			if segment == ".." or segment.is_empty():
				result.error = "Node path must not contain empty or parent segments."
				return result
	var source_id := "%s::%s" % [scene, raw_node_path]
	var node_slug := sanitize_node_path(raw_node_path)
	var suffix := source_id.sha256_text().substr(0, 12)
	node_slug = "%s_%s" % [node_slug, suffix]
	var path_parts: Array[String] = [normalized_root]
	var scene_dir := relative_scene.get_base_dir()
	if not scene_dir.is_empty() and scene_dir != ".":
		path_parts.append(scene_dir)
	path_parts.append(scene_base_name)
	path_parts.append(node_slug + "_blocks.gd")
	var result_path := "/".join(path_parts).simplify_path()
	if not is_managed_path(result_path, normalized_root):
		result.error = "Generated path is outside the managed root."
		return result
	result.ok = true
	result.path = result_path
	result.source_id = source_id
	return result


static func adoption_paths_for(
	scene_path: String,
	node_path,
	original_script_path: String = "",
	managed_root: String = GENERATED_ROOT,
) -> Dictionary:
	var result := {
		"ok": false,
		"generated_path": "",
		"adopted_base_path": "",
		"source_id": "",
		"managed_root": str(managed_root).strip_edges().simplify_path().trim_suffix("/"),
		"error": "",
		"error_code": "",
	}
	var generated := generated_path_for(scene_path, node_path, managed_root)
	if not bool(generated.get("ok", false)):
		result.error = str(generated.get("error", "Could not generate managed paths."))
		return result
	var generated_path := str(generated.get("path", "")).simplify_path()
	var normalized_root := str(result.managed_root)
	if not generated_path.ends_with("_blocks.gd"):
		result.error = "Generated path does not use the expected _blocks.gd suffix."
		return result
	var adopted_base_path := (
		generated_path.trim_suffix("_blocks.gd") + ADOPTED_BASE_SUFFIX
	).simplify_path()
	if adopted_base_path == generated_path:
		result.error = "Adopted base path must be different from the generated path."
		return result
	if not is_managed_path(generated_path, normalized_root):
		result.error = "Generated path is outside the managed root."
		return result
	if not is_managed_path(adopted_base_path, normalized_root):
		result.error = "Adopted base path is outside the managed root."
		return result
	if _path_exists(generated_path) or _path_exists(adopted_base_path):
		result.error_code = "path_collision"
		result.error = "Adoption paths must not overwrite an existing file."
		return result
	var original_path := str(original_script_path).strip_edges().simplify_path()
	if not original_path.is_empty():
		if original_path == generated_path or original_path == adopted_base_path:
			result.error = "Managed paths must not resolve to the original script."
			return result
		if is_managed_path(original_path, normalized_root):
			result.error = "Original script must be outside the managed root."
			return result
	result.ok = true
	result.generated_path = generated_path
	result.adopted_base_path = adopted_base_path
	result.source_id = str(generated.get("source_id", ""))
	result.error = ""
	return result


static func compute_bytes_sha256(bytes: PackedByteArray) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	if not bytes.is_empty():
		context.update(bytes)
	return context.finish().hex_encode()


static func sanitize_node_path(node_path) -> String:
	var raw := str(node_path).strip_edges()
	if raw.is_empty() or raw == ".":
		return "root"
	raw = raw.trim_prefix("./")
	var sanitized_segments: Array[String] = []
	for segment in raw.split("/", true):
		var sanitized := ""
		for index in range(segment.length()):
			var character := segment.substr(index, 1)
			if (
				(character >= "a" and character <= "z")
				or (character >= "A" and character <= "Z")
				or (character >= "0" and character <= "9")
				or character == "_"
				or character == "-"
			):
				sanitized += character
			else:
				sanitized += "_"
		sanitized_segments.append(sanitized)
	var result := "__".join(sanitized_segments)
	if result.is_empty():
		return "root"
	return result


static func is_managed_path(path: String, managed_root: String = GENERATED_ROOT) -> bool:
	var normalized_path := str(path).simplify_path()
	var normalized_root := str(managed_root).simplify_path().trim_suffix("/")
	if not normalized_root.ends_with("/"):
		normalized_root += "/"
	if normalized_path == normalized_root:
		return false
	return normalized_path.begins_with(normalized_root)


static func _path_exists(path: String) -> bool:
	return (
		FileAccess.file_exists(path)
		or DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path))
	)


static func _is_sha256_hex(value: String) -> bool:
	if value.length() != 64:
		return false
	for index in range(value.length()):
		var character := value.substr(index, 1)
		if not ((character >= "0" and character <= "9") or (character >= "a" and character <= "f")):
			return false
	return true


static func _normalize_newlines(text: String) -> String:
	return text.replace("\r\n", "\n").replace("\r", "\n")
