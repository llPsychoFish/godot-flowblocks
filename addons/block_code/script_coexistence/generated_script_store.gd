extends RefCounted

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")

const ERROR_OUTSIDE_MANAGED_ROOT := "OutsideManagedRoot"
const ERROR_INVALID_GENERATED_SOURCE := "InvalidGeneratedSource"
const ERROR_PATH_COLLISION := "PathCollision"
const ERROR_SOURCE_ID_MISMATCH := "SourceIdMismatch"
const ERROR_INVALID_EXISTING_HEADER := "InvalidExistingHeader"
const ERROR_USER_MODIFIED_CONFIRMATION_REQUIRED := "UserModifiedConfirmationRequired"
const ERROR_BACKUP_FAILED := "BackupFailed"
const ERROR_WRITE_FAILED := "WriteFailed"
const ERROR_FILE_READ_FAILED := "FileReadFailed"
const ERROR_READ_EXISTING_FAILED := "ReadExistingFailed"
const ERROR_TEMP_WRITE_FAILED := "TempWriteFailed"
const ERROR_RENAME_FAILED := "RenameFailed"
const ERROR_REPLACEMENT_FAILED_ORIGINAL_INTACT := "ReplacementFailedOriginalIntact"
const ERROR_REPLACEMENT_FAILED_RESTORED := "ReplacementFailedOriginalRestored"
const ERROR_REPLACEMENT_FAILED_RESTORE_FAILED := "ReplacementFailedRestoreFailed"


static func prepare_directory(path: String) -> Error:
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	var absolute_path := ProjectSettings.globalize_path(path)
	if DirAccess.dir_exists_absolute(absolute_path):
		return OK
	return DirAccess.make_dir_recursive_absolute(absolute_path)


static func read(path: String) -> Dictionary:
	var result := {
		"exists": false,
		"source": "",
		"is_generated": false,
		"valid_header": false,
		"supported": false,
		"version": 0,
		"source_id": "",
		"body": "",
		"body_hash": "",
		"stored_hash": "",
		"stored_header_hash": "",
		"header_hash": "",
		"header_hash_matches": false,
		"user_modified": false,
		"error": "",
	}
	if not FileAccess.file_exists(path):
		return result
	result.exists = true
	var file_result := _read_text(path)
	if not file_result.ok:
		result.error = file_result.error
		return result
	result.source = file_result.source
	var parsed := Identity.parse_header(result.source)
	result.is_generated = parsed.is_generated
	result.valid_header = parsed.valid
	result.supported = parsed.supported
	result.version = parsed.version
	result.source_id = parsed.source_id
	result.body = parsed.body
	result.body_hash = parsed.body_hash
	result.stored_hash = parsed.stored_body_hash
	result.stored_header_hash = parsed.stored_header_hash
	result.header_hash = parsed.header_hash
	result.header_hash_matches = parsed.header_hash_matches
	result.user_modified = parsed.valid and (
		not parsed.body_hash_matches or not parsed.header_hash_matches
	)
	return result


static func write_atomic(path: String, source: String) -> Error:
	var result: Dictionary = write_atomic_detailed(path, source)
	if not result["ok"]:
		var message: String = result["error"]
		if not message.is_empty():
			push_error(message)
		return result["error_value"]
	return OK


static func write_atomic_detailed(path: String, source: String) -> Dictionary:
	return _write_atomic_with_rename(path, source, null)


static func _write_atomic_with_rename(path: String, source: String, rename_override) -> Dictionary:
	var result := {
		"ok": false,
		"error_code": "",
		"error": "",
		"error_value": OK,
		"restored": false,
		"rollback_path": "",
		"previous_existed": false,
		"previous_source": "",
	}
	if path.is_empty():
		return _error_result(
			result, ERROR_READ_EXISTING_FAILED, ERR_INVALID_PARAMETER, "Path is required."
		)
	var target_path := path.simplify_path()
	var target_absolute := ProjectSettings.globalize_path(target_path)
	if DirAccess.dir_exists_absolute(target_absolute):
		return _error_result(
			result,
			ERROR_READ_EXISTING_FAILED,
			ERR_FILE_CANT_READ,
			"Cannot replace existing directory: %s" % target_path
		)
	var target_existed := FileAccess.file_exists(target_path)
	if target_existed:
		var old_result := _read_text(target_path)
		if not old_result.ok:
			return _error_result(
				result,
				ERROR_READ_EXISTING_FAILED,
				ERR_FILE_CANT_READ,
				"Could not read existing file before replacement: %s" % old_result.error
			)
		result["previous_existed"] = true
		result["previous_source"] = old_result.source
	var directory_error := prepare_directory(target_path.get_base_dir())
	if directory_error != OK:
		return _error_result(
			result,
			ERROR_TEMP_WRITE_FAILED,
			directory_error,
			"Could not prepare target directory: %s" % error_string(directory_error)
		)
	var temporary_path := target_path + ".tmp"
	var temporary_absolute := ProjectSettings.globalize_path(temporary_path)
	if FileAccess.file_exists(temporary_path):
		var remove_stale_error := DirAccess.remove_absolute(temporary_absolute)
		if remove_stale_error != OK:
			return _error_result(
				result,
				ERROR_TEMP_WRITE_FAILED,
				remove_stale_error,
				"Could not remove stale temporary file: %s" % temporary_path
			)
	var file := FileAccess.open(temporary_path, FileAccess.WRITE)
	if file == null:
		return _error_result(
			result,
			ERROR_TEMP_WRITE_FAILED,
			ERR_FILE_CANT_WRITE,
			"Could not create temporary file: %s" % temporary_path
		)
	file.store_string(source)
	file.flush()
	var temporary_error := file.get_error()
	file.close()
	if temporary_error != OK:
		_remove_file_if_exists(temporary_path)
		return _error_result(
			result,
			ERROR_TEMP_WRITE_FAILED,
			temporary_error,
			"Could not write temporary file: %s" % error_string(temporary_error)
		)
	var verification := _read_text(temporary_path)
	if not verification.ok or verification.source != source:
		_remove_file_if_exists(temporary_path)
		return _error_result(
			result,
			ERROR_TEMP_WRITE_FAILED,
			ERR_FILE_CANT_WRITE,
			"Temporary file verification failed: %s" % temporary_path
		)
	var rename_error := _rename_path(temporary_absolute, target_absolute, rename_override)
	if rename_error == OK:
		result["ok"] = true
		result["error_value"] = OK
		return result
	if not target_existed:
		_remove_file_if_exists(temporary_path)
		return _error_result(
			result,
			ERROR_RENAME_FAILED,
			rename_error,
			"Could not move temporary file into place: %s" % error_string(rename_error)
		)
	var rollback_path := _next_rollback_path(target_path)
	var rollback_absolute := ProjectSettings.globalize_path(rollback_path)
	var move_old_error := _rename_path(target_absolute, rollback_absolute, rename_override)
	if move_old_error != OK:
		_remove_file_if_exists(temporary_path)
		result["restored"] = true
		return _error_result(
			result,
			ERROR_REPLACEMENT_FAILED_ORIGINAL_INTACT,
			rename_error,
			(
				"Replacement failed and the previous file stayed in place: %s"
				% error_string(rename_error)
			)
		)
	var second_rename_error := _rename_path(
		temporary_absolute, target_absolute, rename_override
	)
	if second_rename_error == OK:
		var cleanup_error := DirAccess.remove_absolute(rollback_absolute)
		if cleanup_error != OK:
			result["cleanup_error"] = cleanup_error
			push_warning(
				"Could not remove rollback file after replacement: %s" % rollback_path
			)
		result["ok"] = true
		result["error_value"] = OK
		return result
	var restore_error := _rename_path(rollback_absolute, target_absolute, rename_override)
	_remove_file_if_exists(temporary_path)
	if restore_error == OK:
		result["restored"] = true
		return _error_result(
			result,
			ERROR_REPLACEMENT_FAILED_RESTORED,
			second_rename_error,
			"Replacement failed; previous file restored: %s" % error_string(second_rename_error)
		)
	result["restored"] = false
	result["rollback_path"] = rollback_path
	return _error_result(
		result,
		ERROR_REPLACEMENT_FAILED_RESTORE_FAILED,
		restore_error,
		(
			"Replacement failed and restoring the previous file failed (%s). "
			+ "Previous content kept at: %s"
		) % [error_string(restore_error), rollback_path]
	)


static func backup(path: String) -> Dictionary:
	var result := {
		"ok": false,
		"path": "",
		"error": "",
	}
	var existing := read(path)
	if not existing.exists:
		result.error = "File does not exist: %s" % path
		return result
	if not existing.is_generated or not existing.valid_header:
		result.error = "Can only back up a valid FlowBlocks generated file."
		return result
	var timestamp := Time.get_datetime_string_from_system()
	timestamp = timestamp.replace(":", "-").replace("T", "-")
	var backup_path := "%s.%s.bak" % [path, timestamp]
	var counter := 1
	while FileAccess.file_exists(backup_path):
		backup_path = "%s.%s_%d.bak" % [path, timestamp, counter]
		counter += 1
	var write_error := write_atomic(backup_path, existing.source)
	if write_error != OK:
		result.error = "Could not create backup: %s" % error_string(write_error)
		return result
	result.ok = true
	result.path = backup_path
	return result


static func write_validated(
	path: String,
	source: String,
	overwrite_user_modified: bool = false,
	managed_root: String = Identity.GENERATED_ROOT,
) -> Dictionary:
	var result := {
		"ok": false,
		"error_code": "",
		"error": "",
		"action": "",
		"needs_confirmation": false,
		"backup_path": "",
		"rollback_path": "",
		"previous_existed": false,
		"previous_source": "",
		"path": "",
	}
	if path.is_empty():
		result.error_code = ERROR_OUTSIDE_MANAGED_ROOT
		result.error = "Generated script path is empty."
		return result
	var normalized_path := path.simplify_path()
	result.path = normalized_path
	if not Identity.is_managed_path(normalized_path, managed_root):
		result.error_code = ERROR_OUTSIDE_MANAGED_ROOT
		result.error = "Path is outside the managed generated-script directory."
		return result
	var parsed := Identity.parse_header(source)
	if not parsed.is_generated or not parsed.valid:
		result.error_code = ERROR_INVALID_GENERATED_SOURCE
		result.error = (
			"Source is not a valid FlowBlocks generated script: %s"
			% (parsed.error if not parsed.error.is_empty() else "missing header")
		)
		return result
	var existing := read(normalized_path)
	if existing.exists:
		result.previous_existed = true
		result.previous_source = existing.source
		if not existing.is_generated:
			result.error_code = ERROR_PATH_COLLISION
			result.error = "Refusing to overwrite a handwritten or non-generated file: %s" % normalized_path
			return result
		if not existing.supported or not existing.valid_header:
			result.error_code = ERROR_INVALID_EXISTING_HEADER
			result.error = "Existing generated file has an invalid or unsupported header: %s" % normalized_path
			return result
		if existing.source == source:
			result.ok = true
			result.action = "unchanged"
			return result
		if existing.user_modified:
			if not overwrite_user_modified:
				result.error_code = ERROR_USER_MODIFIED_CONFIRMATION_REQUIRED
				result.needs_confirmation = true
				result.error = (
					"The generated file contains manual edits and requires confirmation before replacement: %s"
					% normalized_path
				)
				return result
			if existing.source_id != parsed.source_id:
				result.error_code = ERROR_SOURCE_ID_MISMATCH
				result.error = (
					"Refusing to replace generated file owned by another source ID: %s"
					% normalized_path
				)
				return result
			var backup_result := backup(normalized_path)
			if not backup_result.ok:
				result.error_code = ERROR_BACKUP_FAILED
				result.error = backup_result.error
				return result
			result.backup_path = backup_result.path
			if not _write_generated_file(normalized_path, source, result):
				return result
			result.ok = true
			result.action = "replaced_user_modified"
			return result
		if existing.source_id != parsed.source_id:
			result.error_code = ERROR_SOURCE_ID_MISMATCH
			result.error = (
				"Refusing to replace generated file owned by another source ID: %s"
				% normalized_path
			)
			return result
		if not _write_generated_file(normalized_path, source, result):
			return result
		result.ok = true
		result.action = "updated"
		return result
	if not _write_generated_file(normalized_path, source, result):
		return result
	result.ok = true
	result.action = "created"
	return result


static func restore_previous(
	path: String,
	previous_existed: bool,
	previous_source: String,
	expected_source_id: String,
	expected_current_source: String = "",
	managed_root: String = Identity.GENERATED_ROOT,
) -> Error:
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	var normalized_path := path.simplify_path()
	if not Identity.is_managed_path(normalized_path, managed_root):
		return ERR_INVALID_PARAMETER
	if expected_source_id.is_empty():
		return ERR_INVALID_PARAMETER
	if previous_existed:
		var previous := Identity.parse_header(previous_source)
		if not previous.is_generated or not previous.valid or not previous.supported:
			return ERR_FILE_UNRECOGNIZED
		if not previous.body_hash_matches or not previous.header_hash_matches:
			return ERR_INVALID_DATA
		if previous.source_id != expected_source_id:
			return ERR_INVALID_PARAMETER
	var current_exists := FileAccess.file_exists(normalized_path)
	if current_exists:
		var existing := read(normalized_path)
		if not existing.exists or not existing.is_generated or not existing.valid_header:
			return ERR_FILE_UNRECOGNIZED
		if existing.source_id != expected_source_id:
			return ERR_INVALID_PARAMETER
		if existing.user_modified:
			return ERR_INVALID_PARAMETER
		if (
			expected_current_source.is_empty()
			or existing.source != expected_current_source
		):
			return ERR_INVALID_PARAMETER
	if previous_existed:
		return write_atomic(normalized_path, previous_source)
	if not current_exists:
		return OK
	return DirAccess.remove_absolute(ProjectSettings.globalize_path(normalized_path))


static func remove_generated(
	path: String,
	expected_hash: String,
	expected_source_id: String,
	managed_root: String = Identity.GENERATED_ROOT,
) -> Error:
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	var normalized_path := path.simplify_path()
	if not Identity.is_managed_path(normalized_path, managed_root):
		return ERR_INVALID_PARAMETER
	if expected_source_id.is_empty():
		return ERR_INVALID_PARAMETER
	if not FileAccess.file_exists(normalized_path):
		return OK
	var existing := read(normalized_path)
	if not existing.exists or not existing.is_generated or not existing.valid_header:
		return ERR_FILE_UNRECOGNIZED
	if existing.user_modified:
		return ERR_INVALID_PARAMETER
	if existing.body_hash != expected_hash:
		return ERR_INVALID_PARAMETER
	if existing.source_id != expected_source_id:
		return ERR_INVALID_PARAMETER
	return DirAccess.remove_absolute(ProjectSettings.globalize_path(normalized_path))


static func _write_generated_file(path: String, source: String, result: Dictionary) -> bool:
	var write_result := write_atomic_detailed(path, source)
	if write_result["ok"]:
		return true
	var write_code: String = write_result["error_code"]
	result["error_code"] = write_code if not write_code.is_empty() else ERROR_WRITE_FAILED
	result["error"] = write_result["error"]
	if not str(write_result["rollback_path"]).is_empty():
		result["rollback_path"] = write_result["rollback_path"]
	return false


static func _rename_path(from_absolute: String, to_absolute: String, rename_override) -> int:
	if rename_override is Callable:
		var override_callable: Callable = rename_override
		if override_callable.is_valid():
			return int(override_callable.call(from_absolute, to_absolute))
	return DirAccess.rename_absolute(from_absolute, to_absolute)


static func _next_rollback_path(path: String) -> String:
	var candidate := path + ".rollback"
	var counter := 1
	while (
		FileAccess.file_exists(candidate)
		or DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(candidate))
	):
		candidate = "%s.rollback_%d" % [path, counter]
		counter += 1
	return candidate


static func _remove_file_if_exists(path: String) -> Error:
	if not FileAccess.file_exists(path):
		return OK
	return DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


static func _error_result(
	result: Dictionary, code: String, error_value: int, message: String
) -> Dictionary:
	result["ok"] = false
	result["error_code"] = code
	result["error_value"] = error_value
	result["error"] = message
	return result


static func _read_text(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {
			"ok": false,
			"source": "",
			"error": "Could not open file: %s" % path,
		}
	var source := file.get_as_text()
	file.close()
	return {
		"ok": true,
		"source": source,
		"error": "",
	}
