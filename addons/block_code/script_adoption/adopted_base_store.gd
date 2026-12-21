extends RefCounted

## Exact-byte writer for adopted base copies and managed ownership files.
##
## The adopted base is a raw byte copy of the developer script. It must stay
## byte-identical even though validation uses decoded UTF-8 text. The store
## never overwrites an existing file and cleans up its own temporary files and
## newly created empty directories on failure.
##
## Safety limit: Godot's filesystem API is path-based. The store checks paths
## for symbolic links, and it revalidates them before creating the temporary
## file and immediately before the rename. Godot 4.4 has no handle-relative
## open or rename operation and no no-follow open mode. A different process
## that swaps a directory component between a validation and the following
## open, read, rename, cleanup, or metadata call can still redirect that call.
## These checks do not guarantee atomic protection against hostile concurrent
## filesystem changes.

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")

const ERROR_OUTSIDE_MANAGED_ROOT := "OutsideManagedRoot"
const ERROR_PATH_COLLISION := "PathCollision"
const ERROR_INVALID_SOURCE_ENCODING := "InvalidSourceEncoding"
const ERROR_ORIGINAL_IN_MANAGED_ROOT := "OriginalInsideManagedRoot"
const ERROR_SOURCE_READ_FAILED := "SourceReadFailed"
const ERROR_WRITE_FAILED := "WriteFailed"
const ERROR_TEMP_WRITE_FAILED := "TempWriteFailed"
const ERROR_VERIFY_FAILED := "CopyVerificationFailed"
const ERROR_RENAME_FAILED := "RenameFailed"
const ERROR_SOURCE_CHANGED := "SourceChanged"
const ERROR_SYMLINK_NOT_ALLOWED := "symlink_not_allowed"
const ERROR_PATH_RESOLUTION_FAILED := "path_resolution_failed"
const ERROR_SYMLINK_CHECKS_UNSUPPORTED := "symlink_checks_unsupported"


static func read_bytes(path: String) -> Dictionary:
	var result := {
		"ok": false,
		"bytes": PackedByteArray(),
		"sha256": "",
		"byte_count": 0,
		"error_code": "",
		"error": "",
	}
	if path.is_empty():
		result.error_code = ERROR_SOURCE_READ_FAILED
		result.error = "Path is required."
		return result
	if not FileAccess.file_exists(path):
		result.error_code = ERROR_SOURCE_READ_FAILED
		result.error = "File does not exist: %s" % path
		return result
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		result.error_code = ERROR_SOURCE_READ_FAILED
		result.error = "Could not open file for reading: %s" % path
		return result
	var bytes := file.get_buffer(file.get_length())
	file.close()
	result.ok = true
	result.bytes = bytes
	result.sha256 = Identity.compute_bytes_sha256(bytes)
	result.byte_count = bytes.size()
	return result


## Validates that bytes are safely decodable as UTF-8 GDScript text.
## A UTF-8 BOM is allowed and reported separately. UTF-16/UTF-32 BOMs, NUL
## bytes, overlong forms, surrogate code points, and invalid continuations are
## rejected before any file is written.
static func validate_utf8_bytes(bytes: PackedByteArray) -> Dictionary:
	var result := {
		"ok": false,
		"has_bom": false,
		"text": "",
		"error_code": "",
		"error": "",
	}
	var size := bytes.size()
	if size >= 2 and (
		(bytes[0] == 0xFF and bytes[1] == 0xFE)
		or (bytes[0] == 0xFE and bytes[1] == 0xFF)
	):
		return _encoding_error(result, "UTF-16/UTF-32 byte order marks are not supported. Use UTF-8.")
	var start := 0
	if size >= 3 and bytes[0] == 0xEF and bytes[1] == 0xBB and bytes[2] == 0xBF:
		result.has_bom = true
		start = 3
	var index := start
	while index < size:
		var first := int(bytes[index])
		if first <= 0x7F:
			if first == 0:
				return _encoding_error(result, "NUL bytes are not valid GDScript source.")
			index += 1
			continue
		if first >= 0xC2 and first <= 0xDF:
			if not _continuations_ok(bytes, index + 1, 1):
				return _encoding_error(result, "Invalid UTF-8 continuation byte.")
			index += 2
			continue
		if first == 0xE0:
			if index + 2 >= size:
				return _encoding_error(result, "Truncated UTF-8 sequence.")
			if int(bytes[index + 1]) < 0xA0 or int(bytes[index + 1]) > 0xBF:
				return _encoding_error(result, "Overlong UTF-8 sequence.")
			if not _continuations_ok(bytes, index + 2, 1):
				return _encoding_error(result, "Invalid UTF-8 continuation byte.")
			index += 3
			continue
		if (first >= 0xE1 and first <= 0xEC) or (first >= 0xEE and first <= 0xEF):
			if not _continuations_ok(bytes, index + 1, 2):
				return _encoding_error(result, "Invalid UTF-8 continuation byte.")
			index += 3
			continue
		if first == 0xED:
			if index + 2 >= size:
				return _encoding_error(result, "Truncated UTF-8 sequence.")
			if int(bytes[index + 1]) < 0x80 or int(bytes[index + 1]) > 0x9F:
				return _encoding_error(result, "UTF-8 surrogate code points are not valid.")
			if not _continuations_ok(bytes, index + 2, 1):
				return _encoding_error(result, "Invalid UTF-8 continuation byte.")
			index += 3
			continue
		if first == 0xF0:
			if index + 3 >= size:
				return _encoding_error(result, "Truncated UTF-8 sequence.")
			if int(bytes[index + 1]) < 0x90 or int(bytes[index + 1]) > 0xBF:
				return _encoding_error(result, "Overlong UTF-8 sequence.")
			if not _continuations_ok(bytes, index + 2, 2):
				return _encoding_error(result, "Invalid UTF-8 continuation byte.")
			index += 4
			continue
		if first >= 0xF1 and first <= 0xF3:
			if not _continuations_ok(bytes, index + 1, 3):
				return _encoding_error(result, "Invalid UTF-8 continuation byte.")
			index += 4
			continue
		if first == 0xF4:
			if index + 3 >= size:
				return _encoding_error(result, "Truncated UTF-8 sequence.")
			if int(bytes[index + 1]) < 0x80 or int(bytes[index + 1]) > 0x8F:
				return _encoding_error(result, "UTF-8 code point is outside the Unicode range.")
			if not _continuations_ok(bytes, index + 2, 2):
				return _encoding_error(result, "Invalid UTF-8 continuation byte.")
			index += 4
			continue
		return _encoding_error(result, "Invalid UTF-8 leading byte.")
	result.ok = true
	if size > start:
		result.text = bytes.slice(start).get_string_from_utf8()
	return result


## Copies the original script bytes into a new managed adopted-base file.
## The original file is only opened for reading and is never modified.
## The bytes are read once and the same in-memory bytes are written.
static func copy_source_to_managed(
	original_path: String,
	adopted_base_path: String,
	managed_root: String = Identity.GENERATED_ROOT,
	rename_override: Callable = Callable(),
) -> Dictionary:
	var source_path := str(original_path).strip_edges().simplify_path()
	var target_path := str(adopted_base_path).strip_edges().simplify_path()
	var preliminary := _copy_paths_result(source_path, target_path)
	if source_path.is_empty():
		return _fail(preliminary, ERROR_SOURCE_READ_FAILED, "Original script path is required.")
	if target_path.is_empty() or not Identity.is_managed_path(target_path, managed_root):
		return _fail(
			preliminary,
			ERROR_OUTSIDE_MANAGED_ROOT,
			"Adopted base path is outside the managed root: %s" % target_path
		)
	if Identity.is_managed_path(source_path, managed_root):
		return _fail(
			preliminary,
			ERROR_ORIGINAL_IN_MANAGED_ROOT,
			"Original script must be outside the managed root: %s" % source_path
		)
	if source_path == target_path:
		return _fail(
			preliminary,
			ERROR_PATH_COLLISION,
			"Adopted base path must be different from the original script path."
		)
	var safety := Identity.validate_managed_destination(target_path, managed_root)
	if not bool(safety.get("ok", false)):
		return _fail(
			preliminary,
			str(safety.get("error_code", ERROR_PATH_RESOLUTION_FAILED)),
			str(safety.get("error", "Adopted base path failed safety checks."))
		)
	if _path_exists(target_path):
		return _fail(
			preliminary,
			ERROR_PATH_COLLISION,
			"Refusing to overwrite an existing adopted base path: %s" % target_path
		)
	var source := read_bytes(source_path)
	if not bool(source.get("ok", false)):
		return _fail(
			preliminary,
			ERROR_SOURCE_READ_FAILED,
			str(source.get("error", "Could not read original script."))
		)
	return write_adopted_base_bytes(
		source.bytes,
		str(source.sha256),
		source_path,
		target_path,
		managed_root,
		rename_override
	)


## Writes exact in-memory bytes into a new adopted base file.
## The original script is not read again here. The supplied bytes must match
## expected_sha256, and the destination is verified against that same hash.
static func write_adopted_base_bytes(
	bytes: PackedByteArray,
	expected_sha256: String,
	original_path: String,
	adopted_base_path: String,
	managed_root: String = Identity.GENERATED_ROOT,
	rename_override: Callable = Callable(),
) -> Dictionary:
	var source_path := str(original_path).strip_edges().simplify_path()
	var target_path := str(adopted_base_path).strip_edges().simplify_path()
	var result := _copy_paths_result(source_path, target_path)
	if source_path.is_empty():
		return _fail(result, ERROR_SOURCE_READ_FAILED, "Original script path is required.")
	if target_path.is_empty() or not Identity.is_managed_path(target_path, managed_root):
		return _fail(
			result,
			ERROR_OUTSIDE_MANAGED_ROOT,
			"Adopted base path is outside the managed root: %s" % target_path
		)
	if Identity.is_managed_path(source_path, managed_root):
		return _fail(
			result,
			ERROR_ORIGINAL_IN_MANAGED_ROOT,
			"Original script must be outside the managed root: %s" % source_path
		)
	if source_path == target_path:
		return _fail(
			result,
			ERROR_PATH_COLLISION,
			"Adopted base path must be different from the original script path."
		)
	var safety := Identity.validate_managed_destination(target_path, managed_root)
	if not bool(safety.get("ok", false)):
		return _fail(
			result,
			str(safety.get("error_code", ERROR_PATH_RESOLUTION_FAILED)),
			str(safety.get("error", "Adopted base path failed safety checks."))
		)
	if _path_exists(target_path):
		return _fail(
			result,
			ERROR_PATH_COLLISION,
			"Refusing to overwrite an existing adopted base path: %s" % target_path
		)
	var encoding := validate_utf8_bytes(bytes)
	if not bool(encoding.get("ok", false)):
		return _fail(
			result,
			ERROR_INVALID_SOURCE_ENCODING,
			str(encoding.get("error", "Source is not valid UTF-8."))
		)
	result.original_sha256 = expected_sha256
	result.byte_count = bytes.size()
	result.has_bom = bool(encoding.has_bom)
	var actual_sha256 := Identity.compute_bytes_sha256(bytes)
	if actual_sha256 != expected_sha256:
		return _fail(
			result,
			ERROR_SOURCE_CHANGED,
			"In-memory bytes do not match the expected original script SHA-256."
		)
	var write_result := write_new_bytes(target_path, bytes, managed_root, rename_override)
	if not bool(write_result.get("ok", false)):
		result.error_code = str(write_result.get("error_code", ERROR_WRITE_FAILED))
		result.error = str(write_result.get("error", "Could not write adopted base copy."))
		result.created_directories = write_result.get("created_directories", [])
		return result
	result.ok = true
	result.adopted_sha256 = str(write_result.sha256)
	if result.adopted_sha256 != expected_sha256:
		remove_created_file(target_path, result.adopted_sha256, result.created_directories)
		result.ok = false
		result.adopted_sha256 = ""
		result.error_code = ERROR_VERIFY_FAILED
		result.error = "Written adopted base does not match the expected original script SHA-256."
		return result
	result.created_directories = write_result.get("created_directories", [])
	return result


static func _copy_paths_result(source_path: String, target_path: String) -> Dictionary:
	return {
		"ok": false,
		"error_code": "",
		"error": "",
		"original_script_path": source_path,
		"adopted_base_path": target_path,
		"original_sha256": "",
		"adopted_sha256": "",
		"byte_count": 0,
		"has_bom": false,
		"created_directories": [],
	}


## Writes raw bytes into a new managed file. Existing files are never replaced.
static func write_new_bytes(
	path: String,
	bytes: PackedByteArray,
	managed_root: String = Identity.GENERATED_ROOT,
	rename_override: Callable = Callable(),
) -> Dictionary:
	var result := {
		"ok": false,
		"error_code": "",
		"error": "",
		"path": "",
		"sha256": "",
		"byte_count": 0,
		"created_directories": [],
		"temp_cleaned": true,
	}
	var target_path := str(path).strip_edges().simplify_path()
	result.path = target_path
	if target_path.is_empty() or not Identity.is_managed_path(target_path, managed_root):
		return _fail(
			result,
			ERROR_OUTSIDE_MANAGED_ROOT,
			"Path is outside the managed root: %s" % target_path
		)
	var safety := Identity.validate_managed_destination(target_path, managed_root)
	if not bool(safety.get("ok", false)):
		return _fail(
			result,
			str(safety.get("error_code", ERROR_PATH_RESOLUTION_FAILED)),
			str(safety.get("error", "Target path failed safety checks."))
		)
	var encoding := validate_utf8_bytes(bytes)
	if not bool(encoding.get("ok", false)):
		return _fail(
			result,
			ERROR_INVALID_SOURCE_ENCODING,
			str(encoding.get("error", "Source is not valid UTF-8."))
		)
	if _path_exists(target_path):
		return _fail(
			result,
			ERROR_PATH_COLLISION,
			"Refusing to overwrite an existing file: %s" % target_path
		)
	var prepared := _prepare_directory_tracked(target_path.get_base_dir())
	result.created_directories = prepared.get("created", [])
	if not bool(prepared.get("ok", false)):
		result.error_code = ERROR_WRITE_FAILED
		result.error = str(prepared.get("error", "Could not prepare target directory."))
		return result
	var prepared_safety := Identity.validate_managed_destination(target_path, managed_root)
	if not bool(prepared_safety.get("ok", false)):
		_cleanup_empty_directories(result.created_directories)
		return _fail(
			result,
			str(prepared_safety.get("error_code", ERROR_PATH_RESOLUTION_FAILED)),
			str(prepared_safety.get("error", "Target directory failed safety checks."))
		)
	var expected_sha := Identity.compute_bytes_sha256(bytes)
	var temp_path := _next_temp_path(target_path)
	var temp_absolute := ProjectSettings.globalize_path(temp_path)
	var target_absolute := ProjectSettings.globalize_path(target_path)
	var temp_safety := Identity.validate_managed_destination(temp_path, managed_root)
	if not bool(temp_safety.get("ok", false)):
		_cleanup_empty_directories(result.created_directories)
		return _fail(
			result,
			str(temp_safety.get("error_code", ERROR_PATH_RESOLUTION_FAILED)),
			str(temp_safety.get("error", "Temporary file path failed safety checks."))
		)
	var file := FileAccess.open(temp_path, FileAccess.WRITE)
	if file == null:
		_cleanup_empty_directories(result.created_directories)
		return _fail(
			result,
			ERROR_TEMP_WRITE_FAILED,
			"Could not create temporary file: %s" % temp_path
		)
	file.store_buffer(bytes)
	file.flush()
	var write_error := file.get_error()
	file.close()
	if write_error != OK:
		_remove_file_if_exists(temp_path)
		_cleanup_empty_directories(result.created_directories)
		return _fail(
			result,
			ERROR_TEMP_WRITE_FAILED,
			"Could not write temporary file: %s" % error_string(write_error)
		)
	var verification := read_bytes(temp_path)
	if (
		not bool(verification.get("ok", false))
		or str(verification.get("sha256", "")) != expected_sha
	):
		_remove_file_if_exists(temp_path)
		_cleanup_empty_directories(result.created_directories)
		return _fail(
			result,
			ERROR_VERIFY_FAILED,
			"Temporary file verification failed: %s" % temp_path
		)
	# Revalidate both pathnames immediately before the rename. This narrows the
	# race window, but it is still not atomic with the rename operation.
	var rename_target_safety := Identity.validate_managed_destination(target_path, managed_root)
	if not bool(rename_target_safety.get("ok", false)):
		_remove_file_if_exists(temp_path)
		_cleanup_empty_directories(result.created_directories)
		return _fail(
			result,
			str(rename_target_safety.get("error_code", ERROR_PATH_RESOLUTION_FAILED)),
			str(rename_target_safety.get("error", "Target path failed safety checks before rename."))
		)
	var rename_temp_safety := Identity.validate_managed_destination(temp_path, managed_root)
	if not bool(rename_temp_safety.get("ok", false)):
		_remove_file_if_exists(temp_path)
		_cleanup_empty_directories(result.created_directories)
		return _fail(
			result,
			str(rename_temp_safety.get("error_code", ERROR_PATH_RESOLUTION_FAILED)),
			str(rename_temp_safety.get("error", "Temporary path failed safety checks before rename."))
		)
	var rename_error := _rename_path(temp_absolute, target_absolute, rename_override)
	if rename_error != OK:
		_remove_file_if_exists(temp_path)
		result.temp_cleaned = true
		_cleanup_empty_directories(result.created_directories)
		return _fail(
			result,
			ERROR_RENAME_FAILED,
			"Could not move temporary file into place: %s" % error_string(rename_error)
		)
	var target_bytes := read_bytes(target_path)
	if (
		not bool(target_bytes.get("ok", false))
		or str(target_bytes.get("sha256", "")) != expected_sha
	):
		_remove_file_if_exists(target_path)
		_cleanup_empty_directories(result.created_directories)
		return _fail(
			result,
			ERROR_VERIFY_FAILED,
			"Written file verification failed: %s" % target_path
		)
	result.ok = true
	result.sha256 = expected_sha
	result.byte_count = bytes.size()
	result.created_directories = result.created_directories
	return result


## Removes a file created by this transaction if its bytes still match.
static func remove_created_file(
	path: String, expected_sha256: String, created_directories: Array = []
) -> Error:
	if path.is_empty() or not FileAccess.file_exists(path):
		_cleanup_empty_directories(created_directories)
		return OK
	var current := read_bytes(path)
	if not bool(current.get("ok", false)):
		return ERR_FILE_CANT_READ
	if not expected_sha256.is_empty() and str(current.get("sha256", "")) != expected_sha256:
		return ERR_INVALID_PARAMETER
	var remove_error := DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	if remove_error != OK:
		return remove_error
	_cleanup_empty_directories(created_directories)
	return OK


## Removes directories created by this transaction, deepest first, only if empty.
## Returns cleanup errors for directories that remain, for example because an
## unrelated file is present.
static func cleanup_empty_directories(directories: Array) -> Array:
	return _cleanup_empty_directories(directories)


static func _cleanup_empty_directories(directories: Array) -> Array:
	var errors: Array = []
	for index in range(directories.size() - 1, -1, -1):
		var directory := str(directories[index])
		if directory.is_empty():
			continue
		var absolute := ProjectSettings.globalize_path(directory)
		if not DirAccess.dir_exists_absolute(absolute):
			continue
		var remove_error := DirAccess.remove_absolute(absolute)
		if remove_error != OK:
			errors.append({
				"code": "directory_cleanup_failed",
				"message": "Could not remove transaction-created directory: %s" % directory,
				"path": directory,
			})
	return errors


static func _prepare_directory_tracked(directory: String) -> Dictionary:
	var result := {"ok": false, "created": [], "error": ""}
	var normalized := str(directory).strip_edges().simplify_path().trim_suffix("/")
	if normalized.is_empty():
		return result
	if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(normalized)):
		result.ok = true
		return result
	var missing: Array[String] = []
	var current := normalized
	while not current.is_empty():
		if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(current)):
			break
		missing.append(current)
		var parent := current.get_base_dir()
		if parent == current or parent.is_empty():
			break
		current = parent
	var created: Array[String] = []
	for index in range(missing.size() - 1, -1, -1):
		var dir_path := missing[index]
		var err := DirAccess.make_dir_absolute(ProjectSettings.globalize_path(dir_path))
		if err != OK:
			_cleanup_empty_directories(created)
			result.created = []
			result.error = "Could not create directory: %s" % dir_path
			return result
		created.append(dir_path)
	result.ok = true
	result.created = created
	return result


static func _next_temp_path(target_path: String) -> String:
	var base := "%s.flowblocks-%d" % [target_path, Time.get_ticks_usec()]
	var candidate := base + ".tmp"
	var counter := 1
	while _path_exists(candidate):
		candidate = "%s_%d.tmp" % [base, counter]
		counter += 1
	return candidate


static func _path_exists(path: String) -> bool:
	return (
		FileAccess.file_exists(path)
		or DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path))
	)


static func _remove_file_if_exists(path: String) -> Error:
	if not FileAccess.file_exists(path):
		return OK
	return DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


static func _rename_path(from_absolute: String, to_absolute: String, rename_override) -> int:
	if rename_override is Callable:
		var override_callable: Callable = rename_override
		if override_callable.is_valid():
			return int(override_callable.call(from_absolute, to_absolute))
	return DirAccess.rename_absolute(from_absolute, to_absolute)


static func _continuations_ok(bytes: PackedByteArray, start: int, count: int) -> bool:
	var size := bytes.size()
	for offset in range(count):
		var index := start + offset
		if index < 0 or index >= size:
			return false
		var value := int(bytes[index])
		if value < 0x80 or value > 0xBF:
			return false
	return true


static func _encoding_error(result: Dictionary, message: String) -> Dictionary:
	result.ok = false
	result.error_code = ERROR_INVALID_SOURCE_ENCODING
	result.error = message
	return result


static func _fail(result: Dictionary, code: String, message: String) -> Dictionary:
	result.ok = false
	result.error_code = code
	result.error = message
	return result
