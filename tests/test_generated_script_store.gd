extends GutTest

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Store = preload("res://addons/block_code/script_coexistence/generated_script_store.gd")
const TEST_ROOT := "user://m3a_store_tests/"
const OUTSIDE_PATH := "user://m3a_outside_test.gd"

var _temp_root := TEST_ROOT
var _rename_call_count := 0


func before_each() -> void:
	_rename_call_count = 0
	_remove_tree(_temp_root)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(OUTSIDE_PATH))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_temp_root))


func after_each() -> void:
	_remove_tree(_temp_root)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(OUTSIDE_PATH))


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path)):
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry == "." or entry == "..":
			entry = dir.get_next()
			continue
		var child := path + "/" + entry
		if dir.current_is_dir():
			_remove_tree(child)
		else:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(child))
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _write_text(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func _read_text(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	var text := file.get_as_text()
	file.close()
	return text


func _generated_source(body: String = "extends Node\n\nfunc _ready():\n\tpass\n", source_id: String = "res://scene.tscn::Player") -> String:
	return Identity.make_source(body, source_id)


func _test_path(name: String = "scene/Player_blocks.gd") -> String:
	return _temp_root + name


func _has_backup_file(path: String) -> bool:
	var dir_path := path.get_base_dir()
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return false
	for entry in dir.get_files():
		if entry.begins_with(path.get_file() + ".") and entry.ends_with(".bak"):
			return true
	return false


func test_write_validated_creates_file() -> void:
	var path := _test_path()
	var source := _generated_source()
	var result: Dictionary = Store.write_validated(path, source, false, _temp_root)
	assert_true(result["ok"], result["error"])
	assert_eq(result["action"], "created")
	assert_true(not result["previous_existed"])
	assert_true(FileAccess.file_exists(path))
	assert_true(not FileAccess.file_exists(path + ".tmp"))
	var info: Dictionary = Store.read(path)
	assert_true(info["exists"])
	assert_true(info["is_generated"])
	assert_true(info["valid_header"])
	assert_true(info["supported"])
	assert_true(not info["user_modified"])
	assert_eq(info["source"], source)
	assert_eq(info["body_hash"], Identity.compute_body_hash(info["body"]))


func test_read_missing_file() -> void:
	var info: Dictionary = Store.read(_test_path("missing.gd"))
	assert_true(not info["exists"])
	assert_true(not info["is_generated"])
	assert_eq(info["error"], "")


func test_repeated_write_is_unchanged() -> void:
	var path := _test_path()
	var source := _generated_source()
	Store.write_validated(path, source, false, _temp_root)
	var result: Dictionary = Store.write_validated(path, source, false, _temp_root)
	assert_true(result["ok"])
	assert_eq(result["action"], "unchanged")
	assert_eq(_read_text(path), source)


func test_write_validated_updates_unmodified_file() -> void:
	var path := _test_path()
	var old_source := _generated_source()
	var new_source := _generated_source("extends Node\n\nfunc _ready():\n\tprint('new')\n")
	Store.write_validated(path, old_source, false, _temp_root)
	var result: Dictionary = Store.write_validated(path, new_source, false, _temp_root)
	assert_true(result["ok"], result["error"])
	assert_eq(result["action"], "updated")
	assert_true(result["previous_existed"])
	assert_eq(result["previous_source"], old_source)
	assert_eq(_read_text(path), new_source)
	assert_true(not _has_backup_file(path))


func test_write_validated_rejects_different_source_id() -> void:
	var path := _test_path()
	var original := _generated_source("extends Node\n", "res://scene.tscn::Player")
	Store.write_validated(path, original, false, _temp_root)
	var replacement := _generated_source("extends Node\n", "res://scene.tscn::Other")
	var result: Dictionary = Store.write_validated(path, replacement, false, _temp_root)
	assert_true(not result["ok"])
	assert_eq(result["error_code"], Store.ERROR_SOURCE_ID_MISMATCH)
	assert_true(not result["needs_confirmation"])
	assert_true(result["backup_path"] == "")
	assert_eq(_read_text(path), original)
	assert_true(not _has_backup_file(path))
	assert_true(not FileAccess.file_exists(path + ".tmp"))

	var forced: Dictionary = Store.write_validated(path, replacement, true, _temp_root)
	assert_true(not forced["ok"])
	assert_eq(forced["error_code"], Store.ERROR_SOURCE_ID_MISMATCH)
	assert_eq(_read_text(path), original)
	assert_true(not _has_backup_file(path))


func test_write_validated_replaces_matching_source_id() -> void:
	var path := _test_path()
	var source_id := "res://scene.tscn::Player"
	var original := _generated_source("extends Node\n", source_id)
	var replacement := _generated_source(
		"extends Node\n\nfunc _ready():\n\tprint('replacement')\n", source_id
	)
	Store.write_validated(path, original, false, _temp_root)
	var result: Dictionary = Store.write_validated(path, replacement, false, _temp_root)
	assert_true(result["ok"], result["error"])
	assert_eq(result["action"], "updated")
	assert_eq(_read_text(path), replacement)


func _legacy_generated_source(body: String, source_id: String = "res://scene.tscn::Player") -> String:
	var normalized := body.replace("\r\n", "\n").replace("\r", "\n")
	var stored := normalized.sha256_text()
	var header_hash := Identity.compute_header_hash(Identity.FORMAT_VERSION, source_id, stored)
	return (
		"# @flowblocks-generated v%d\n# @flowblocks-source: %s\n"
		+ "# @flowblocks-body-sha256: %s\n# @flowblocks-header-sha256: %s\n%s"
	) % [Identity.FORMAT_VERSION, source_id, stored, header_hash, normalized]


func test_trailing_newline_only_change_updates_without_confirmation() -> void:
	var path := _test_path()
	var original := _generated_source()
	Store.write_validated(path, original, false, _temp_root)
	_write_text(path, original.substr(0, original.length() - 1))
	var stripped_info: Dictionary = Store.read(path)
	assert_true(stripped_info["valid_header"])
	assert_true(not stripped_info["user_modified"])
	var replacement := _generated_source("extends Node\n\nfunc _ready():\n\tprint('regenerated')\n")
	var result: Dictionary = Store.write_validated(path, replacement, false, _temp_root)
	assert_true(result["ok"], result["error"])
	assert_eq(result["action"], "updated")
	assert_true(not result["needs_confirmation"])
	assert_eq(_read_text(path), replacement)
	assert_true(not _has_backup_file(path))

	_write_text(path, replacement + "\n")
	assert_true(not Store.read(path)["user_modified"])
	var second := _generated_source("extends Node\n\nfunc _ready():\n\tprint('second')\n")
	var second_result: Dictionary = Store.write_validated(path, second, false, _temp_root)
	assert_true(second_result["ok"], second_result["error"])
	assert_eq(second_result["action"], "updated")
	assert_true(not second_result["needs_confirmation"])
	assert_eq(_read_text(path), second)


func test_legacy_file_with_trimmed_newline_updates_without_confirmation() -> void:
	var path := _test_path()
	var base := "extends Node\n\nfunc _ready():\n\tpass"
	var legacy := _legacy_generated_source(base + "\n\n")
	Store.write_validated(path, legacy, false, _temp_root)
	_write_text(path, legacy.substr(0, legacy.length() - 1))
	var info: Dictionary = Store.read(path)
	assert_true(info["valid_header"])
	assert_true(not info["user_modified"])
	var replacement := _generated_source("extends Node\n\nfunc _ready():\n\tprint('regenerated')\n")
	var result: Dictionary = Store.write_validated(path, replacement, false, _temp_root)
	assert_true(result["ok"], result["error"])
	assert_eq(result["action"], "updated")
	assert_true(not result["needs_confirmation"])
	assert_eq(_read_text(path), replacement)


func test_comment_edit_still_requires_confirmation() -> void:
	var path := _test_path()
	var original := _generated_source("extends Node\n\n# original comment\nfunc _ready():\n\tpass\n")
	Store.write_validated(path, original, false, _temp_root)
	var edited := original.replace("# original comment", "# manual comment")
	_write_text(path, edited.substr(0, edited.length() - 1))
	var info: Dictionary = Store.read(path)
	assert_true(info["user_modified"])
	var replacement := _generated_source("extends Node\n\nfunc _ready():\n\tprint('regenerated')\n")
	var blocked: Dictionary = Store.write_validated(path, replacement, false, _temp_root)
	assert_true(not blocked["ok"])
	assert_eq(blocked["error_code"], Store.ERROR_USER_MODIFIED_CONFIRMATION_REQUIRED)
	assert_true(blocked["needs_confirmation"])
	assert_eq(_read_text(path), edited.substr(0, edited.length() - 1))
	assert_true(not _has_backup_file(path))


func test_handwritten_file_is_never_overwritten() -> void:
	var path := _test_path()
	var handwritten := "extends Node\n\nfunc user_code() -> void:\n\tpass\n"
	_write_text(path, handwritten)
	var result: Dictionary = Store.write_validated(path, _generated_source(), false, _temp_root)
	assert_true(not result["ok"])
	assert_eq(result["error_code"], Store.ERROR_PATH_COLLISION)
	assert_eq(_read_text(path), handwritten)
	assert_true(not _has_backup_file(path))


func test_user_modified_file_requires_confirmation() -> void:
	var path := _test_path()
	var original := _generated_source()
	Store.write_validated(path, original, false, _temp_root)
	var edited := original.replace("pass", "print('manual edit')")
	_write_text(path, edited)
	var replacement := _generated_source("extends Node\n\nfunc _ready():\n\tprint('regenerated')\n")
	var blocked: Dictionary = Store.write_validated(path, replacement, false, _temp_root)
	assert_true(not blocked["ok"])
	assert_eq(blocked["error_code"], Store.ERROR_USER_MODIFIED_CONFIRMATION_REQUIRED)
	assert_true(blocked["needs_confirmation"])
	assert_eq(_read_text(path), edited)
	assert_true(not _has_backup_file(path))

	var confirmed: Dictionary = Store.write_validated(path, replacement, true, _temp_root)
	assert_true(confirmed["ok"], confirmed["error"])
	assert_eq(confirmed["action"], "replaced_user_modified")
	assert_true(confirmed["backup_path"] != "")
	assert_true(FileAccess.file_exists(confirmed["backup_path"]))
	assert_eq(_read_text(confirmed["backup_path"]), edited)
	assert_eq(_read_text(path), replacement)


func test_header_modified_file_requires_confirmation() -> void:
	var path := _test_path()
	var original := _generated_source()
	Store.write_validated(path, original, false, _temp_root)
	var edited := original.replace(
		"# @flowblocks-source: res://scene.tscn::Player",
		"# @flowblocks-source: res://scene.tscn::Other"
	)
	_write_text(path, edited)
	var info: Dictionary = Store.read(path)
	assert_true(info["user_modified"])
	var replacement := _generated_source("extends Node\n\nfunc _ready():\n\tprint('regenerated')\n")
	var blocked: Dictionary = Store.write_validated(path, replacement, false, _temp_root)
	assert_true(not blocked["ok"])
	assert_eq(blocked["error_code"], Store.ERROR_USER_MODIFIED_CONFIRMATION_REQUIRED)
	assert_true(blocked["needs_confirmation"])
	assert_eq(_read_text(path), edited)
	assert_true(not _has_backup_file(path))


func test_invalid_generated_source_is_rejected() -> void:
	var path := _test_path()
	var result: Dictionary = Store.write_validated(path, "extends Node\n", false, _temp_root)
	assert_true(not result["ok"])
	assert_eq(result["error_code"], Store.ERROR_INVALID_GENERATED_SOURCE)
	assert_true(not FileAccess.file_exists(path))

	var unsupported := "# @flowblocks-generated v99\n# @flowblocks-source: x\n# @flowblocks-body-sha256: y\n"
	var unsupported_result: Dictionary = Store.write_validated(path, unsupported, false, _temp_root)
	assert_true(not unsupported_result["ok"])
	assert_eq(unsupported_result["error_code"], Store.ERROR_INVALID_GENERATED_SOURCE)
	assert_true(not FileAccess.file_exists(path))


func test_existing_invalid_or_unsupported_header_is_not_overwritten() -> void:
	var path := _test_path()
	var unsupported := "# @flowblocks-generated v99\n# @flowblocks-source: x\n# @flowblocks-body-sha256: y\n"
	_write_text(path, unsupported)
	var result: Dictionary = Store.write_validated(path, _generated_source(), false, _temp_root)
	assert_true(not result["ok"])
	assert_eq(result["error_code"], Store.ERROR_INVALID_EXISTING_HEADER)
	assert_eq(_read_text(path), unsupported)


func test_path_outside_managed_root_is_rejected() -> void:
	var result: Dictionary = Store.write_validated(
		OUTSIDE_PATH, _generated_source(), false, _temp_root
	)
	assert_true(not result["ok"])
	assert_eq(result["error_code"], Store.ERROR_OUTSIDE_MANAGED_ROOT)
	assert_true(not FileAccess.file_exists(OUTSIDE_PATH))

	var traversal := _temp_root + "../m3a_outside_test.gd"
	var traversal_result: Dictionary = Store.write_validated(
		traversal, _generated_source(), false, _temp_root
	)
	assert_true(not traversal_result["ok"])
	assert_eq(traversal_result["error_code"], Store.ERROR_OUTSIDE_MANAGED_ROOT)
	assert_true(not FileAccess.file_exists(OUTSIDE_PATH))


func test_restore_previous_for_rollback() -> void:
	var path := _test_path()
	var source_id := "res://scene.tscn::Player"
	var old_source := _generated_source("extends Node\n", source_id)
	var new_source := _generated_source("extends Node\n\nfunc _ready():\n\tprint('v2')\n", source_id)
	Store.write_validated(path, old_source, false, _temp_root)
	Store.write_validated(path, new_source, false, _temp_root)
	var restore_update_error: Error = Store.restore_previous(
		path, true, old_source, source_id, new_source, _temp_root
	)
	assert_eq(restore_update_error, OK)
	assert_eq(_read_text(path), old_source)
	_write_text(path, new_source)
	var restore_create_error: Error = Store.restore_previous(
		path, false, "", source_id, new_source, _temp_root
	)
	assert_eq(restore_create_error, OK)
	assert_true(not FileAccess.file_exists(path))


func test_restore_previous_refuses_handwritten_target() -> void:
	var path := _test_path()
	var source_id := "res://scene.tscn::Player"
	var previous := _generated_source("extends Node\n", source_id)
	var handwritten := "extends Node\n\nfunc user_code():\n\tpass\n"
	_write_text(path, handwritten)
	var restore_error: Error = Store.restore_previous(
		path, true, previous, source_id, handwritten, _temp_root
	)
	assert_true(restore_error != OK)
	assert_eq(_read_text(path), handwritten)
	var remove_error: Error = Store.restore_previous(
		path, false, "", source_id, handwritten, _temp_root
	)
	assert_true(remove_error != OK)
	assert_eq(_read_text(path), handwritten)


func test_restore_previous_refuses_other_source_id() -> void:
	var path := _test_path()
	var own_source_id := "res://scene.tscn::Player"
	var previous := _generated_source("extends Node\n", own_source_id)
	var other_source := _generated_source("extends Node\n", "res://scene.tscn::Other")
	_write_text(path, other_source)
	var restore_error: Error = Store.restore_previous(
		path, true, previous, own_source_id, other_source, _temp_root
	)
	assert_true(restore_error != OK)
	assert_eq(_read_text(path), other_source)
	var remove_error: Error = Store.restore_previous(
		path, false, "", own_source_id, other_source, _temp_root
	)
	assert_true(remove_error != OK)
	assert_eq(_read_text(path), other_source)


func test_restore_previous_refuses_manually_edited_target() -> void:
	var path := _test_path()
	var source_id := "res://scene.tscn::Player"
	var previous := _generated_source("extends Node\n", source_id)
	var current := _generated_source("extends Node\n\nfunc _ready():\n\tpass\n", source_id)
	var edited := current.replace("pass", "print('manual edit')")
	_write_text(path, edited)
	var restore_error: Error = Store.restore_previous(
		path, true, previous, source_id, current, _temp_root
	)
	assert_true(restore_error != OK)
	assert_eq(_read_text(path), edited)
	var remove_error: Error = Store.restore_previous(
		path, false, "", source_id, current, _temp_root
	)
	assert_true(remove_error != OK)
	assert_eq(_read_text(path), edited)


func test_restore_previous_refuses_changed_valid_target() -> void:
	var path := _test_path()
	var source_id := "res://scene.tscn::Player"
	var previous := _generated_source("extends Node\n", source_id)
	var expected_current := _generated_source("extends Node\n\nfunc expected():\n\tpass\n", source_id)
	var changed := _generated_source("extends Node\n\nfunc changed():\n\tpass\n", source_id)
	_write_text(path, changed)
	var restore_error: Error = Store.restore_previous(
		path, true, previous, source_id, expected_current, _temp_root
	)
	assert_true(restore_error != OK)
	assert_eq(_read_text(path), changed)
	var remove_error: Error = Store.restore_previous(
		path, false, "", source_id, expected_current, _temp_root
	)
	assert_true(remove_error != OK)
	assert_eq(_read_text(path), changed)


func test_restore_previous_refuses_invalid_previous_source() -> void:
	var path := _test_path()
	var source_id := "res://scene.tscn::Player"
	var current := _generated_source("extends Node\n", source_id)
	_write_text(path, current)
	var handwritten_previous := "extends Node\n"
	var restore_error: Error = Store.restore_previous(
		path, true, handwritten_previous, source_id, current, _temp_root
	)
	assert_true(restore_error != OK)
	assert_eq(_read_text(path), current)

	var other_previous := _generated_source("extends Node\n", "res://scene.tscn::Other")
	var mismatch_error: Error = Store.restore_previous(
		path, true, other_previous, source_id, current, _temp_root
	)
	assert_true(mismatch_error != OK)
	assert_eq(_read_text(path), current)

	var invalid_previous := current.replace("# @flowblocks-body-sha256: ", "# bad: ")
	var invalid_result: Error = Store.restore_previous(
		path, true, invalid_previous, source_id, current, _temp_root
	)
	assert_true(invalid_result != OK)
	assert_eq(_read_text(path), current)


func test_restore_previous_rejects_modified_previous_snapshot() -> void:
	var path := _test_path()
	var source_id := "res://scene.tscn::Player"
	var current := _generated_source("extends Node\n\nfunc _ready():\n\tpass\n", source_id)
	var previous := _generated_source("extends Node\n", source_id)
	_write_text(path, current)

	var body_edited := previous.replace(
		"extends Node\n", "extends Node\n\nfunc edited():\n\tpass\n"
	)
	assert_true(body_edited != previous)
	var body_parsed: Dictionary = Identity.parse_header(body_edited)
	assert_true(body_parsed["valid"])
	assert_true(not body_parsed["body_hash_matches"])
	var body_error: Error = Store.restore_previous(
		path, true, body_edited, source_id, current, _temp_root
	)
	assert_eq(body_error, ERR_INVALID_DATA)
	assert_eq(_read_text(path), current)

	var parsed: Dictionary = Identity.parse_header(previous)
	var stored_header_hash: String = parsed["stored_header_hash"]
	var replacement_hash := "0".repeat(64) if stored_header_hash != "0".repeat(64) else "f".repeat(64)
	var header_edited := previous.replace(
		"# @flowblocks-header-sha256: %s" % stored_header_hash,
		"# @flowblocks-header-sha256: %s" % replacement_hash
	)
	assert_true(header_edited != previous)
	var header_parsed: Dictionary = Identity.parse_header(header_edited)
	assert_true(header_parsed["valid"])
	assert_true(not header_parsed["header_hash_matches"])
	var header_error: Error = Store.restore_previous(
		path, true, header_edited, source_id, current, _temp_root
	)
	assert_eq(header_error, ERR_INVALID_DATA)
	assert_eq(_read_text(path), current)


func test_restore_previous_requires_owner_and_current_source() -> void:
	var path := _test_path()
	var source_id := "res://scene.tscn::Player"
	var previous := _generated_source("extends Node\n", source_id)
	var current := _generated_source("extends Node\n\nfunc _ready():\n\tpass\n", source_id)
	_write_text(path, current)
	var missing_owner_error: Error = Store.restore_previous(
		path, true, previous, "", current, _temp_root
	)
	assert_true(missing_owner_error != OK)
	assert_eq(_read_text(path), current)
	var missing_owner_delete_error: Error = Store.restore_previous(
		path, false, "", "", current, _temp_root
	)
	assert_true(missing_owner_delete_error != OK)
	assert_eq(_read_text(path), current)
	var missing_current_error: Error = Store.restore_previous(
		path, true, previous, source_id, "", _temp_root
	)
	assert_true(missing_current_error != OK)
	assert_eq(_read_text(path), current)
	var missing_current_delete_error: Error = Store.restore_previous(
		path, false, "", source_id, "", _temp_root
	)
	assert_true(missing_current_delete_error != OK)
	assert_eq(_read_text(path), current)
	var handwritten_missing_owner_error: Error = Store.restore_previous(
		path, false, "", "", "", _temp_root
	)
	assert_true(handwritten_missing_owner_error != OK)
	assert_eq(_read_text(path), current)


func test_restore_previous_does_not_delete_unrelated_files() -> void:
	var path := _test_path()
	var own_source_id := "res://scene.tscn::Player"
	var other_source := _generated_source("extends Node\n", "res://scene.tscn::Other")
	_write_text(path, other_source)
	var mismatch_error: Error = Store.restore_previous(
		path, false, "", own_source_id, other_source, _temp_root
	)
	assert_true(mismatch_error != OK)
	assert_eq(_read_text(path), other_source)

	var handwritten := "extends Node\n"
	_write_text(path, handwritten)
	var handwritten_error: Error = Store.restore_previous(
		path, false, "", own_source_id, handwritten, _temp_root
	)
	assert_true(handwritten_error != OK)
	assert_eq(_read_text(path), handwritten)

	var matching := _generated_source("extends Node\n", own_source_id)
	_write_text(path, matching)
	assert_eq(Store.restore_previous(path, false, "", own_source_id, matching, _temp_root), OK)
	assert_true(not FileAccess.file_exists(path))


func test_remove_generated_only_with_matching_hash_and_owner() -> void:
	var path := _test_path()
	var source := _generated_source()
	Store.write_validated(path, source, false, _temp_root)
	var body_hash: String = Identity.parse_header(source)["body_hash"]
	var missing_owner_error: Error = Store.remove_generated(
		path, body_hash, "", _temp_root
	)
	assert_true(missing_owner_error != OK)
	assert_true(FileAccess.file_exists(path))
	var mismatch_error: Error = Store.remove_generated(
		path, "wrong-hash", "res://scene.tscn::Player", _temp_root
	)
	assert_true(mismatch_error != OK)
	assert_true(FileAccess.file_exists(path))
	var wrong_owner_error: Error = Store.remove_generated(
		path, body_hash, "res://scene.tscn::Other", _temp_root
	)
	assert_true(wrong_owner_error != OK)
	assert_true(FileAccess.file_exists(path))
	var remove_error: Error = Store.remove_generated(
		path, body_hash, "res://scene.tscn::Player", _temp_root
	)
	assert_eq(remove_error, OK)
	assert_true(not FileAccess.file_exists(path))

	var handwritten_path := _test_path("scene/Handwritten.gd")
	_write_text(handwritten_path, "extends Node\n")
	var handwritten_error: Error = Store.remove_generated(
		handwritten_path, body_hash, "res://scene.tscn::Player", _temp_root
	)
	assert_true(handwritten_error != OK)
	assert_true(FileAccess.file_exists(handwritten_path))
	assert_eq(
		Store.remove_generated(
			_test_path("missing.gd"), body_hash, "res://scene.tscn::Player", _temp_root
		),
		OK
	)


func test_remove_generated_rejects_header_hash_only_edit() -> void:
	var path := _test_path()
	var source := _generated_source()
	Store.write_validated(path, source, false, _temp_root)
	var parsed: Dictionary = Identity.parse_header(source)
	var body_hash: String = parsed["body_hash"]
	var stored_header_hash: String = parsed["stored_header_hash"]
	var replacement_hash := "0".repeat(64) if stored_header_hash != "0".repeat(64) else "f".repeat(64)
	var edited := source.replace(
		"# @flowblocks-header-sha256: %s" % stored_header_hash,
		"# @flowblocks-header-sha256: %s" % replacement_hash
	)
	assert_true(edited != source)
	_write_text(path, edited)
	var info: Dictionary = Store.read(path)
	assert_true(info["body_hash"] == body_hash)
	assert_true(info["source_id"] == "res://scene.tscn::Player")
	assert_true(info["user_modified"])
	var remove_error: Error = Store.remove_generated(
		path, body_hash, "res://scene.tscn::Player", _temp_root
	)
	assert_true(remove_error != OK)
	assert_eq(_read_text(path), edited)


func test_restore_and_remove_refuse_outside_managed_root() -> void:
	var source_id := "res://scene.tscn::Player"
	var previous := _generated_source("extends Node\n", source_id)
	var current := _generated_source("extends Node\n\nfunc _ready():\n\tpass\n", source_id)
	var body_hash: String = Identity.parse_header(current)["body_hash"]
	_write_text(OUTSIDE_PATH, current)

	var restore_error: Error = Store.restore_previous(
		OUTSIDE_PATH, true, previous, source_id, current, _temp_root
	)
	assert_true(restore_error != OK)
	assert_eq(_read_text(OUTSIDE_PATH), current)

	var delete_restore_error: Error = Store.restore_previous(
		OUTSIDE_PATH, false, "", source_id, current, _temp_root
	)
	assert_true(delete_restore_error != OK)
	assert_eq(_read_text(OUTSIDE_PATH), current)

	var remove_error: Error = Store.remove_generated(
		OUTSIDE_PATH, body_hash, source_id, _temp_root
	)
	assert_true(remove_error != OK)
	assert_eq(_read_text(OUTSIDE_PATH), current)

	var traversal_path := _temp_root + "../m3a_outside_test.gd"
	var traversal_restore_error: Error = Store.restore_previous(
		traversal_path, true, previous, source_id, current, _temp_root
	)
	assert_true(traversal_restore_error != OK)
	assert_eq(_read_text(OUTSIDE_PATH), current)
	var traversal_remove_error: Error = Store.remove_generated(
		traversal_path, body_hash, source_id, _temp_root
	)
	assert_true(traversal_remove_error != OK)
	assert_eq(_read_text(OUTSIDE_PATH), current)


func test_backup_paths_are_unique() -> void:
	var path := _test_path()
	var source := _generated_source()
	Store.write_validated(path, source, false, _temp_root)
	var first: Dictionary = Store.backup(path)
	var second: Dictionary = Store.backup(path)
	assert_true(first["ok"], first["error"])
	assert_true(second["ok"], second["error"])
	assert_true(first["path"] != second["path"])
	assert_true(FileAccess.file_exists(first["path"]))
	assert_true(FileAccess.file_exists(second["path"]))
	assert_eq(_read_text(first["path"]), source)
	assert_eq(_read_text(second["path"]), source)


func test_write_atomic_replaces_and_cleans_temp() -> void:
	var path := _test_path("atomic.gd")
	assert_eq(Store.write_atomic(path, "first"), OK)
	assert_eq(_read_text(path), "first")
	assert_eq(Store.write_atomic(path, "second"), OK)
	assert_eq(_read_text(path), "second")
	assert_true(not FileAccess.file_exists(path + ".tmp"))


func test_write_atomic_aborts_when_target_is_directory() -> void:
	var path := _test_path("directory_target")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path))
	var marker_path := path + "/keep.txt"
	_write_text(marker_path, "keep")
	var result: Dictionary = Store.write_atomic_detailed(path, "replacement")
	assert_true(not result["ok"])
	assert_eq(result["error_code"], Store.ERROR_READ_EXISTING_FAILED)
	assert_true(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path)))
	assert_eq(_read_text(marker_path), "keep")
	assert_true(not FileAccess.file_exists(path + ".tmp"))


func test_write_validated_temp_write_failure_preserves_original() -> void:
	var path := _test_path()
	var original := _generated_source()
	Store.write_validated(path, original, false, _temp_root)
	var temp_path := path + ".tmp"
	_write_text(temp_path + "/blocker.txt", "block")
	var replacement := _generated_source(
		"extends Node\n\nfunc _ready():\n\tprint('regenerated')\n"
	)
	var result: Dictionary = Store.write_validated(path, replacement, false, _temp_root)
	assert_true(not result["ok"])
	assert_eq(result["error_code"], Store.ERROR_TEMP_WRITE_FAILED)
	assert_eq(_read_text(path), original)
	assert_true(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(temp_path)))


func test_write_atomic_fallback_succeeds_and_cleans_rollback() -> void:
	var path := _test_path("fallback_success.gd")
	assert_eq(Store.write_atomic(path, "old"), OK)
	var result: Dictionary = Store._write_atomic_with_rename(
		path, "new", Callable(self, "_rename_fail_first_only")
	)
	assert_true(result["ok"], result["error"])
	assert_eq(_read_text(path), "new")
	assert_true(not FileAccess.file_exists(path + ".tmp"))
	assert_true(not _has_rollback_file(path))


func test_write_atomic_fallback_restores_original_on_failure() -> void:
	var path := _test_path("fallback_restore.gd")
	assert_eq(Store.write_atomic(path, "old"), OK)
	var result: Dictionary = Store._write_atomic_with_rename(
		path, "new", Callable(self, "_rename_fail_restore_succeeds")
	)
	assert_true(not result["ok"])
	assert_eq(result["error_code"], Store.ERROR_REPLACEMENT_FAILED_RESTORED)
	assert_true(result["restored"])
	assert_true(result["error_value"] != OK)
	assert_eq(_read_text(path), "old")
	assert_true(not FileAccess.file_exists(path + ".tmp"))
	assert_true(not _has_rollback_file(path))


func test_write_atomic_fallback_reports_restore_failure() -> void:
	var path := _test_path("fallback_restore_failed.gd")
	assert_eq(Store.write_atomic(path, "old"), OK)
	var result: Dictionary = Store._write_atomic_with_rename(
		path, "new", Callable(self, "_rename_fail_restore_fails")
	)
	assert_true(not result["ok"])
	assert_eq(result["error_code"], Store.ERROR_REPLACEMENT_FAILED_RESTORE_FAILED)
	assert_true(not result["restored"])
	assert_true(result["rollback_path"] != "")
	assert_true(FileAccess.file_exists(result["rollback_path"]))
	assert_eq(_read_text(result["rollback_path"]), "old")
	assert_true(not FileAccess.file_exists(path + ".tmp"))


func _rename_fail_first_only(from_absolute: String, to_absolute: String) -> int:
	_rename_call_count += 1
	if _rename_call_count == 1:
		return ERR_FILE_CANT_WRITE
	return DirAccess.rename_absolute(from_absolute, to_absolute)


func _rename_fail_restore_succeeds(from_absolute: String, to_absolute: String) -> int:
	_rename_call_count += 1
	if _rename_call_count == 1 or _rename_call_count == 3:
		return ERR_FILE_CANT_WRITE
	return DirAccess.rename_absolute(from_absolute, to_absolute)


func _rename_fail_restore_fails(from_absolute: String, to_absolute: String) -> int:
	_rename_call_count += 1
	if _rename_call_count == 2:
		return DirAccess.rename_absolute(from_absolute, to_absolute)
	return ERR_FILE_CANT_WRITE


func _has_rollback_file(path: String) -> bool:
	var dir := DirAccess.open(path.get_base_dir())
	if dir == null:
		return false
	for entry in dir.get_files():
		if entry.begins_with(path.get_file() + ".rollback"):
			return true
	return false
