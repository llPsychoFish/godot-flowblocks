extends RefCounted

const MARKER_PREFIX := "# @flowblocks-generated v"
const SOURCE_PREFIX := "# @flowblocks-source: "
const HASH_PREFIX := "# @flowblocks-body-sha256: "
const HEADER_HASH_PREFIX := "# @flowblocks-header-sha256: "
const FORMAT_VERSION := 2
const SUPPORTED_FORMAT_VERSIONS := [1, 2]
const GENERATED_ROOT := "res://generated/flowblocks/"
const ADOPTED_BASE_SUFFIX := "_adopted_base.gd"
const LEGACY_TRAILING_NEWLINE_COUNTS := [1, 2, 3]
const GENERATED_SUPER_MARKER := "# @flowblocks-generated-super"
const ERROR_SYMLINK_NOT_ALLOWED := "symlink_not_allowed"
const ERROR_PATH_RESOLUTION_FAILED := "path_resolution_failed"
const ERROR_SYMLINK_CHECKS_UNSUPPORTED := "symlink_checks_unsupported"
const ERROR_OUTSIDE_MANAGED_ROOT := "outside_managed_root"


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


static func generated_super_call(method_name: String, args: String) -> String:
	return "super.%s(%s) %s" % [method_name, args, GENERATED_SUPER_MARKER]


static func make_source(
	body: String, source_id: String, format_version: int = FORMAT_VERSION
) -> String:
	var normalized_body := canonicalize_body(body)
	var safe_source_id := str(source_id).replace("\r", " ").replace("\n", " ")
	var body_hash := compute_body_hash(normalized_body)
	var header_hash := compute_header_hash(format_version, safe_source_id, body_hash)
	return (
		"%s%d\n%s%s\n%s%s\n%s%s\n%s"
		% [
			MARKER_PREFIX,
			format_version,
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
		"user_modified": false,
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
	result.supported = SUPPORTED_FORMAT_VERSIONS.has(result.version)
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
	result.user_modified = (
		not result.body_hash_matches or not result.header_hash_matches
	)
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
	var scene_slug := sanitize_node_path(scene_base_name)
	var node_slug := sanitize_node_path(raw_node_path)
	var suffix := source_id.sha256_text().substr(0, 12)
	var file_slug := "%s_%s_%s" % [scene_slug, node_slug, suffix]
	var path_parts: Array[String] = [normalized_root]
	var scene_dir := relative_scene.get_base_dir()
	if not scene_dir.is_empty() and scene_dir != ".":
		path_parts.append(scene_dir)
	path_parts.append(scene_base_name)
	path_parts.append(file_slug + "_blocks.gd")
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
	for managed_path in [generated_path, adopted_base_path]:
		var safety := validate_managed_destination(str(managed_path), normalized_root)
		if not bool(safety.get("ok", false)):
			result.error_code = str(safety.get("error_code", ERROR_PATH_RESOLUTION_FAILED))
			result.error = str(safety.get("error", "Managed path failed safety checks."))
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


## Checks that a managed destination is inside the managed root, contains no
## symbolic link in the managed-root path or its descendants, and resolves to
## an actual path inside the actual managed root. Fails safely when the
## platform cannot perform symbolic-link checks.
##
## This is a path-based snapshot, not an atomic lock. Godot 4.4 has no
## handle-relative open or rename operation, so a concurrent process can still
## change a path component after this check returns. Writers must revalidate at
## the point of use and must not claim complete protection against hostile
## concurrent filesystem changes.
static func validate_managed_destination(
	path: String, managed_root: String = GENERATED_ROOT
) -> Dictionary:
	var result := {
		"ok": false,
		"error_code": "",
		"error": "",
		"path": str(path).strip_edges().simplify_path(),
		"managed_root": str(managed_root).strip_edges().simplify_path().trim_suffix("/"),
		"resolved_path": "",
		"resolved_managed_root": "",
	}
	if result.path.is_empty() or result.managed_root.is_empty():
		return _path_safety_error(
			result, ERROR_PATH_RESOLUTION_FAILED, "Managed path and managed root are required."
		)
	if not is_managed_path(result.path, result.managed_root):
		return _path_safety_error(
			result,
			ERROR_OUTSIDE_MANAGED_ROOT,
			"Path is outside the managed root: %s" % result.path
		)
	if not are_symlink_checks_supported():
		return _path_safety_error(
			result,
			ERROR_SYMLINK_CHECKS_UNSUPPORTED,
			"Symbolic link checks are not supported on this platform: %s" % OS.get_name()
		)
	var destination_parts := _scheme_parts(str(result.path))
	var root_parts := _scheme_parts(str(result.managed_root))
	if (
		destination_parts.is_empty()
		or root_parts.is_empty()
		or str(destination_parts.get("scheme", "")) != str(root_parts.get("scheme", ""))
	):
		return _path_safety_error(
			result,
			ERROR_PATH_RESOLUTION_FAILED,
			"Managed path and managed root must use the same res:// or user:// base: %s" % result.path
		)
	var base_abs := ProjectSettings.globalize_path(
		str(destination_parts["scheme"]) + "://"
	).simplify_path().trim_suffix("/")
	if base_abs.is_empty():
		return _path_safety_error(
			result, ERROR_PATH_RESOLUTION_FAILED, "Could not resolve the resource base directory."
		)
	# Open the real filesystem base directory. This stays a native directory
	# handle instead of a packed res:// handle whose is_link() always returns false.
	var dir_access := DirAccess.open(base_abs)
	if dir_access == null:
		return _path_safety_error(
			result, ERROR_PATH_RESOLUTION_FAILED, "Could not open the base directory for path checks: %s" % base_abs
		)
	var root_segments := _path_segments(str(root_parts["relative"]))
	var destination_segments := _path_segments(str(destination_parts["relative"]))
	var symlink_scan := _find_symlink_component(dir_access, base_abs, destination_segments)
	if not bool(symlink_scan.get("ok", false)):
		return _path_safety_error(
			result,
			str(symlink_scan.get("error_code", ERROR_SYMLINK_NOT_ALLOWED)),
			str(symlink_scan.get("error", "A symbolic link is present in the managed path."))
		)
	var resolved_root := _resolve_segments(dir_access, base_abs, root_segments)
	if not bool(resolved_root.get("ok", false)):
		return _path_safety_error(
			result,
			str(resolved_root.get("error_code", ERROR_PATH_RESOLUTION_FAILED)),
			str(resolved_root.get("error", "Could not resolve the managed root."))
		)
	if bool(resolved_root.get("had_symlink", false)):
		return _path_safety_error(
			result,
			ERROR_SYMLINK_NOT_ALLOWED,
			"Symbolic links are not allowed in the managed root: %s" % str(resolved_root.get("symlink_path", ""))
		)
	var resolved_destination := _resolve_segments(dir_access, base_abs, destination_segments)
	if not bool(resolved_destination.get("ok", false)):
		return _path_safety_error(
			result,
			str(resolved_destination.get("error_code", ERROR_PATH_RESOLUTION_FAILED)),
			str(resolved_destination.get("error", "Could not resolve the managed destination."))
		)
	if bool(resolved_destination.get("had_symlink", false)):
		return _path_safety_error(
			result,
			ERROR_SYMLINK_NOT_ALLOWED,
			"Symbolic links are not allowed in the managed path: %s" % str(resolved_destination.get("symlink_path", ""))
		)
	result.resolved_managed_root = str(resolved_root.get("resolved_path", "")).simplify_path().trim_suffix("/")
	result.resolved_path = str(resolved_destination.get("resolved_path", "")).simplify_path().trim_suffix("/")
	if (
		result.resolved_path == result.resolved_managed_root
		or not result.resolved_path.begins_with(result.resolved_managed_root + "/")
	):
		return _path_safety_error(
			result,
			ERROR_OUTSIDE_MANAGED_ROOT,
			"Resolved destination is outside the actual managed root: %s" % result.resolved_path
		)
	result.ok = true
	return result


static func are_symlink_checks_supported() -> bool:
	return OS.get_name() in ["Linux", "macOS", "Windows"]


static func _path_safety_error(result: Dictionary, code: String, message: String) -> Dictionary:
	result.ok = false
	result.error_code = code
	result.error = message
	return result


static func _scheme_parts(normalized_path: String) -> Dictionary:
	if normalized_path.begins_with("res://"):
		return {"scheme": "res", "relative": normalized_path.trim_prefix("res://")}
	if normalized_path.begins_with("user://"):
		return {"scheme": "user", "relative": normalized_path.trim_prefix("user://")}
	return {}


static func _path_segments(relative_path: String) -> Array[String]:
	var segments: Array[String] = []
	var normalized := relative_path.replace("\\", "/")
	for segment in normalized.split("/", true):
		if segment.is_empty() or segment == ".":
			continue
		segments.append(segment)
	return segments


static func _join_absolute(base_absolute: String, segment: String) -> String:
	if base_absolute.ends_with("/"):
		return base_absolute + segment
	return base_absolute + "/" + segment


static func _find_symlink_component(
	dir_access: DirAccess, base_absolute: String, segments: Array[String]
) -> Dictionary:
	var current := base_absolute
	for segment in segments:
		current = _join_absolute(current, segment)
		if dir_access.is_link(current):
			return {
				"ok": false,
				"error_code": ERROR_SYMLINK_NOT_ALLOWED,
				"error": "Symbolic links are not allowed in the managed root or its descendants: %s" % current,
				"path": current,
			}
	return {"ok": true, "error_code": "", "error": "", "path": ""}


static func _resolve_segments(
	dir_access: DirAccess, base_absolute: String, segments: Array[String]
) -> Dictionary:
	var result := {
		"ok": false,
		"resolved_path": "",
		"had_symlink": false,
		"symlink_path": "",
		"error_code": "",
		"error": "",
	}
	var current := base_absolute
	var pending: Array[String] = []
	for segment in segments:
		pending.append(segment)
	var hops := 0
	while not pending.is_empty():
		var segment: String = pending.pop_front()
		if segment.is_empty() or segment == ".":
			continue
		if segment == "..":
			current = current.get_base_dir().trim_suffix("/")
			if current.is_empty() or current == ":":
				result.error_code = ERROR_PATH_RESOLUTION_FAILED
				result.error = "Managed path resolves above the filesystem root."
				return result
			continue
		var candidate := _join_absolute(current, segment)
		if dir_access.is_link(candidate):
			hops += 1
			if hops > 40:
				result.error_code = ERROR_PATH_RESOLUTION_FAILED
				result.error = "Managed path has too many symbolic link jumps: %s" % candidate
				return result
			var target := dir_access.read_link(candidate).replace("\\", "/")
			if target.is_empty():
				result.error_code = ERROR_PATH_RESOLUTION_FAILED
				result.error = "Could not read symbolic link target: %s" % candidate
				return result
			result.had_symlink = true
			result.symlink_path = candidate
			if target.is_absolute_path():
				current = target.simplify_path().trim_suffix("/")
			else:
				var target_segments := _path_segments(target)
				for index in range(target_segments.size() - 1, -1, -1):
					pending.push_front(target_segments[index])
			continue
		current = candidate
	result.ok = true
	result.resolved_path = current.simplify_path()
	return result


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
