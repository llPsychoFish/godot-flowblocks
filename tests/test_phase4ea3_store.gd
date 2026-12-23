extends GutTest

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Store = preload("res://addons/block_code/script_adoption/adopted_base_store.gd")

const TEST_ROOT := "user://phase4ea3_store/"
const MANAGED_ROOT := TEST_ROOT + "generated/flowblocks/"


func before_each() -> void:
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(TEST_ROOT + "source"))


func after_each() -> void:
	_remove_tree(TEST_ROOT)


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path)):
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := path + entry
			var child_abs := ProjectSettings.globalize_path(child)
			if dir.is_link(child_abs):
				DirAccess.remove_absolute(child_abs)
			elif dir.current_is_dir():
				_remove_tree(child + "/")
			else:
				DirAccess.remove_absolute(child_abs)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _write_bytes(path: String, bytes: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var file := FileAccess.open(path, FileAccess.WRITE)
	assert_not_null(file)
	file.store_buffer(bytes)
	file.close()


func _make_symlink(link_path: String, target_path: String) -> Error:
	var link_absolute := ProjectSettings.globalize_path(link_path)
	DirAccess.make_dir_recursive_absolute(link_absolute.get_base_dir())
	var dir_access := DirAccess.open(ProjectSettings.globalize_path("res://"))
	if dir_access == null:
		return ERR_CANT_CREATE
	return dir_access.create_link(ProjectSettings.globalize_path(target_path), link_absolute)


func _read_bytes(path: String) -> PackedByteArray:
	var file := FileAccess.open(path, FileAccess.READ)
	assert_not_null(file)
	var bytes := file.get_buffer(file.get_length())
	file.close()
	return bytes


func _force_rename_failure(_from_absolute: String, _to_absolute: String) -> int:
	return ERR_FILE_CANT_WRITE


func test_adoption_paths_share_identity_inputs() -> void:
	var paths: Dictionary = Identity.adoption_paths_for(
		"res://example/player.tscn", "Player", "res://example/player.gd"
	)
	assert_true(paths["ok"], str(paths.get("error", "")))
	assert_eq(paths["source_id"], "res://example/player.tscn::Player")
	var generated_path := str(paths["generated_path"])
	var adopted_base_path := str(paths["adopted_base_path"])
	assert_eq(generated_path, str(Identity.generated_path_for("res://example/player.tscn", "Player")["path"]))
	assert_eq(generated_path.trim_suffix("_blocks.gd") + "_adopted_base.gd", adopted_base_path)
	assert_ne(generated_path, adopted_base_path)
	assert_true(Identity.is_managed_path(generated_path, Identity.GENERATED_ROOT))
	assert_true(Identity.is_managed_path(adopted_base_path, Identity.GENERATED_ROOT))
	assert_string_contains(adopted_base_path, "/player_Player_")
	assert_string_contains(adopted_base_path, "_adopted_base.gd")


func test_adoption_paths_support_custom_managed_root() -> void:
	var paths: Dictionary = Identity.adoption_paths_for(
		"res://example/player.tscn", "Player", TEST_ROOT + "source/player.gd", MANAGED_ROOT
	)
	assert_true(paths["ok"], str(paths.get("error", "")))
	assert_true(str(paths["generated_path"]).begins_with(MANAGED_ROOT))
	assert_true(str(paths["adopted_base_path"]).begins_with(MANAGED_ROOT))
	assert_true(Identity.is_managed_path(paths["adopted_base_path"], MANAGED_ROOT))


func test_adoption_paths_reject_original_script_collisions() -> void:
	var generated: Dictionary = Identity.generated_path_for("res://example/player.tscn", "Player")
	var generated_path := str(generated["path"])
	var adopted_path := generated_path.trim_suffix("_blocks.gd") + "_adopted_base.gd"
	var collides_generated: Dictionary = Identity.adoption_paths_for(
		"res://example/player.tscn", "Player", generated_path
	)
	assert_false(collides_generated["ok"])
	var collides_adopted: Dictionary = Identity.adoption_paths_for(
		"res://example/player.tscn", "Player", adopted_path
	)
	assert_false(collides_adopted["ok"])
	var inside_managed: Dictionary = Identity.adoption_paths_for(
		"res://example/player.tscn",
		"Player",
		"res://generated/flowblocks/example/player_original.gd"
	)
	assert_false(inside_managed["ok"])
	assert_string_contains(str(inside_managed["error"]), "outside the managed root")


func test_adoption_paths_reject_existing_managed_files() -> void:
	var first: Dictionary = Identity.adoption_paths_for(
		"res://example/player.tscn", "Player", TEST_ROOT + "source/player.gd", MANAGED_ROOT
	)
	assert_true(first["ok"], str(first.get("error", "")))
	_write_bytes(str(first["adopted_base_path"]), "existing\n".to_utf8_buffer())
	var collision: Dictionary = Identity.adoption_paths_for(
		"res://example/player.tscn", "Player", TEST_ROOT + "source/player.gd", MANAGED_ROOT
	)
	assert_false(collision["ok"])
	assert_eq(collision["error_code"], "path_collision")
	assert_string_contains(str(collision["error"]), "existing file")


func test_adoption_paths_normalize_scene_path_and_reject_traversal() -> void:
	var canonical: Dictionary = Identity.adoption_paths_for(
		"res://example/player.tscn", "Player", TEST_ROOT + "source/player.gd", MANAGED_ROOT
	)
	var normalized: Dictionary = Identity.adoption_paths_for(
		"res://example/sub/../player.tscn", "Player", TEST_ROOT + "source/player.gd", MANAGED_ROOT
	)
	assert_true(canonical["ok"], str(canonical.get("error", "")))
	assert_true(normalized["ok"], str(normalized.get("error", "")))
	assert_eq(normalized["generated_path"], canonical["generated_path"])
	assert_eq(normalized["adopted_base_path"], canonical["adopted_base_path"])
	var escaped: Dictionary = Identity.adoption_paths_for(
		"res://../escape.tscn", "Player", TEST_ROOT + "source/player.gd", MANAGED_ROOT
	)
	assert_false(escaped["ok"])
	assert_true(escaped["generated_path"] == "")


func test_adoption_paths_reject_unsaved_or_invalid_scene_paths() -> void:
	assert_false(Identity.adoption_paths_for("", "Player")["ok"])
	assert_false(Identity.adoption_paths_for("res://", "Player")["ok"])
	assert_false(Identity.adoption_paths_for("res://example/player.tscn", "../Player")["ok"])


func test_utf8_validator_accepts_valid_sources() -> void:
	var valid_bytes := [
		"extends Node2D\n".to_utf8_buffer(),
		PackedByteArray([0xEF, 0xBB, 0xBF]) + "extends Node2D\n# café\n".to_utf8_buffer(),
		"extends Node2D\r\n# 日本語 😀\r\n".to_utf8_buffer(),
		PackedByteArray(),
		"# no trailing newline".to_utf8_buffer(),
	]
	for bytes in valid_bytes:
		var result: Dictionary = Store.validate_utf8_bytes(bytes)
		assert_true(result["ok"], str(result.get("error", "")))
		assert_true(result.has("text"))


func test_utf8_validator_reports_bom_separately() -> void:
	var bytes := PackedByteArray([0xEF, 0xBB, 0xBF]) + "extends Node2D\n".to_utf8_buffer()
	var result: Dictionary = Store.validate_utf8_bytes(bytes)
	assert_true(result["ok"])
	assert_true(result["has_bom"])
	assert_eq(result["text"], "extends Node2D\n")


func test_utf8_validator_rejects_invalid_or_unsupported_encodings() -> void:
	var invalid_cases := [
		PackedByteArray([0xFF]),
		PackedByteArray([0xC3, 0x28]),
		PackedByteArray([0xC0, 0xAF]),
		PackedByteArray([0xED, 0xA0, 0x80]),
		PackedByteArray([0xF4, 0x90, 0x80, 0x80]),
		PackedByteArray([0x00]),
		PackedByteArray([0xFF, 0xFE, 0x23, 0x00]),
		PackedByteArray([0xFE, 0xFF, 0x00, 0x23]),
	]
	for bytes in invalid_cases:
		var result: Dictionary = Store.validate_utf8_bytes(bytes)
		assert_false(result["ok"], "Expected invalid encoding for bytes %s" % str(bytes))
		assert_eq(result["error_code"], Store.ERROR_INVALID_SOURCE_ENCODING)


func test_copy_source_preserves_exact_bytes_for_varied_sources() -> void:
	var cases := [
		{
			"name": "lf",
			"bytes": "extends Node2D\nfunc _ready():\n\tpass\n".to_utf8_buffer(),
		},
		{
			"name": "bom",
			"bytes": PackedByteArray([0xEF, 0xBB, 0xBF]) + "extends Node2D\n# café\n".to_utf8_buffer(),
		},
		{
			"name": "crlf",
			"bytes": "extends Node2D\r\n# café\r\n".to_utf8_buffer(),
		},
		{
			"name": "no_trailing_newline",
			"bytes": "extends Node2D\n# no final newline".to_utf8_buffer(),
		},
		{
			"name": "non_ascii",
			"bytes": "extends Node2D\n# 日本語 😀\nvar message = \"héllo\"\n".to_utf8_buffer(),
		},
		{
			"name": "empty",
			"bytes": PackedByteArray(),
		},
		{
			"name": "unusual_valid",
			"bytes": "extends Node2D\n\t\n# trailing spaces   \n\n".to_utf8_buffer(),
		},
	]
	var source_dir := TEST_ROOT + "source/"
	for case_data in cases:
		var case_name := str(case_data["name"])
		var original_path := source_dir + case_name + ".gd"
		var adopted_path := MANAGED_ROOT + case_name + "/Player_hash_adopted_base.gd"
		var original_bytes: PackedByteArray = case_data["bytes"]
		_write_bytes(original_path, original_bytes)
		var result: Dictionary = Store.copy_source_to_managed(
			original_path, adopted_path, MANAGED_ROOT
		)
		assert_true(result["ok"], "%s: %s" % [case_name, str(result.get("error", ""))])
		assert_eq(result["original_sha256"], Identity.compute_bytes_sha256(original_bytes))
		assert_eq(_read_bytes(adopted_path), original_bytes, case_name)
		assert_eq(_read_bytes(original_path), original_bytes, case_name)
		assert_eq(result["adopted_sha256"], result["original_sha256"])
		assert_eq(int(result["byte_count"]), original_bytes.size())


func test_copy_source_reports_bom_flag_without_changing_bytes() -> void:
	var original_path := TEST_ROOT + "source/bom.gd"
	var adopted_path := MANAGED_ROOT + "bom/Player_hash_adopted_base.gd"
	var original_bytes := PackedByteArray([0xEF, 0xBB, 0xBF]) + "extends Node2D\n".to_utf8_buffer()
	_write_bytes(original_path, original_bytes)
	var result: Dictionary = Store.copy_source_to_managed(original_path, adopted_path, MANAGED_ROOT)
	assert_true(result["ok"], str(result.get("error", "")))
	assert_true(result["has_bom"])
	assert_eq(_read_bytes(adopted_path), original_bytes)


func test_copy_source_refuses_to_overwrite_existing_target() -> void:
	var original_path := TEST_ROOT + "source/original.gd"
	var target_path := MANAGED_ROOT + "existing/Player_hash_adopted_base.gd"
	var original_bytes := "extends Node2D\n".to_utf8_buffer()
	var existing_bytes := "keep me\n".to_utf8_buffer()
	_write_bytes(original_path, original_bytes)
	_write_bytes(target_path, existing_bytes)
	var result: Dictionary = Store.copy_source_to_managed(original_path, target_path, MANAGED_ROOT)
	assert_false(result["ok"])
	assert_eq(result["error_code"], Store.ERROR_PATH_COLLISION)
	assert_eq(_read_bytes(target_path), existing_bytes)
	assert_eq(_read_bytes(original_path), original_bytes)


func test_copy_source_rejects_unsupported_encoding_before_writing() -> void:
	var invalid_cases := [
		PackedByteArray([0xFF, 0x00]),
		PackedByteArray([0xC3, 0x28]),
		PackedByteArray([0xFF, 0xFE, 0x23, 0x00]),
	]
	for index in range(invalid_cases.size()):
		var original_path := TEST_ROOT + "source/invalid_%d.gd" % index
		var target_dir := MANAGED_ROOT + "invalid_%d/" % index
		var target_path := target_dir + "Player_hash_adopted_base.gd"
		_write_bytes(original_path, invalid_cases[index])
		var result: Dictionary = Store.copy_source_to_managed(original_path, target_path, MANAGED_ROOT)
		assert_false(result["ok"])
		assert_eq(result["error_code"], Store.ERROR_INVALID_SOURCE_ENCODING)
		assert_false(FileAccess.file_exists(target_path))
		assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(target_dir)))


func test_copy_source_rejects_original_inside_managed_root() -> void:
	var original_path := MANAGED_ROOT + "source_inside.gd"
	var target_path := MANAGED_ROOT + "target/Player_hash_adopted_base.gd"
	_write_bytes(original_path, "extends Node2D\n".to_utf8_buffer())
	var result: Dictionary = Store.copy_source_to_managed(original_path, target_path, MANAGED_ROOT)
	assert_false(result["ok"])
	assert_eq(result["error_code"], Store.ERROR_ORIGINAL_IN_MANAGED_ROOT)
	assert_false(FileAccess.file_exists(target_path))


func test_write_new_bytes_refuses_overwrite_and_outside_root() -> void:
	var existing_path := MANAGED_ROOT + "existing/file.gd"
	_write_bytes(existing_path, "old".to_utf8_buffer())
	var collision: Dictionary = Store.write_new_bytes(
		existing_path, "new".to_utf8_buffer(), MANAGED_ROOT
	)
	assert_false(collision["ok"])
	assert_eq(collision["error_code"], Store.ERROR_PATH_COLLISION)
	assert_eq(_read_bytes(existing_path), "old".to_utf8_buffer())
	var outside: Dictionary = Store.write_new_bytes(
		TEST_ROOT + "outside.gd", "new".to_utf8_buffer(), MANAGED_ROOT
	)
	assert_false(outside["ok"])
	assert_eq(outside["error_code"], Store.ERROR_OUTSIDE_MANAGED_ROOT)


func test_write_new_bytes_failure_cleans_temp_and_created_directories() -> void:
	var target_path := MANAGED_ROOT + "created_by_tx/nested/Player_hash_adopted_base.gd"
	var result: Dictionary = Store.write_new_bytes(
		target_path,
		"extends Node2D\n".to_utf8_buffer(),
		MANAGED_ROOT,
		Callable(self, "_force_rename_failure")
	)
	assert_false(result["ok"])
	assert_eq(result["error_code"], Store.ERROR_RENAME_FAILED)
	assert_false(FileAccess.file_exists(target_path))
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(target_path.get_base_dir())))
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(MANAGED_ROOT + "created_by_tx")))
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(MANAGED_ROOT)))


func test_validate_managed_destination_returns_resolved_paths_inside_root() -> void:
	var target_path := MANAGED_ROOT + "resolved/Player_hash_adopted_base.gd"
	var safety: Dictionary = Identity.validate_managed_destination(target_path, MANAGED_ROOT)
	assert_true(safety["ok"], str(safety.get("error", "")))
	assert_false(str(safety["resolved_path"]).is_empty())
	assert_false(str(safety["resolved_managed_root"]).is_empty())
	assert_true(str(safety["resolved_path"]).begins_with(str(safety["resolved_managed_root"]) + "/"))


func test_copy_source_rejects_symlinked_managed_directory_pointing_outside() -> void:
	var outside_dir := TEST_ROOT + "outside/"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(outside_dir))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(MANAGED_ROOT))
	var link_path := MANAGED_ROOT + "linked"
	assert_eq(_make_symlink(link_path, outside_dir), OK)
	var original_path := TEST_ROOT + "source/player.gd"
	var original_bytes := "extends Node2D\n".to_utf8_buffer()
	_write_bytes(original_path, original_bytes)
	var target_path := link_path + "/Player_hash_adopted_base.gd"
	var result: Dictionary = Store.copy_source_to_managed(original_path, target_path, MANAGED_ROOT)
	assert_false(result["ok"])
	assert_eq(result["error_code"], Store.ERROR_SYMLINK_NOT_ALLOWED)
	assert_false(FileAccess.file_exists(target_path))
	assert_false(FileAccess.file_exists(outside_dir + "Player_hash_adopted_base.gd"))
	assert_eq(_read_bytes(original_path), original_bytes)


func test_write_new_bytes_rejects_symlinked_managed_root() -> void:
	var real_root := TEST_ROOT + "real_managed/"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(real_root))
	var linked_root := TEST_ROOT + "linked_managed"
	assert_eq(_make_symlink(linked_root, real_root), OK)
	var managed_root := linked_root + "/"
	var target_path := managed_root + "nested/Player_hash_adopted_base.gd"
	var result: Dictionary = Store.write_new_bytes(
		target_path, "extends Node2D\n".to_utf8_buffer(), managed_root
	)
	assert_false(result["ok"])
	assert_eq(result["error_code"], Store.ERROR_SYMLINK_NOT_ALLOWED)
	assert_false(FileAccess.file_exists(real_root + "nested/Player_hash_adopted_base.gd"))


func test_write_new_bytes_rejects_symlink_target_path() -> void:
	var target_path := MANAGED_ROOT + "dangling/Player_hash_adopted_base.gd"
	var outside_file := TEST_ROOT + "outside_file.gd"
	assert_eq(_make_symlink(target_path, outside_file), OK)
	var result: Dictionary = Store.write_new_bytes(
		target_path, "extends Node2D\n".to_utf8_buffer(), MANAGED_ROOT
	)
	assert_false(result["ok"])
	assert_eq(result["error_code"], Store.ERROR_SYMLINK_NOT_ALLOWED)
	assert_false(FileAccess.file_exists(outside_file))


func test_write_adopted_base_bytes_writes_supplied_bytes_and_checks_expected_hash() -> void:
	var original_path := TEST_ROOT + "source/captured.gd"
	var captured_bytes := "extends Node2D\n# captured bytes\n".to_utf8_buffer()
	var captured_sha := Identity.compute_bytes_sha256(captured_bytes)
	_write_bytes(original_path, captured_bytes)
	_write_bytes(original_path, "extends Node2D\n# changed after capture\n".to_utf8_buffer())
	var target_path := MANAGED_ROOT + "captured/Player_hash_adopted_base.gd"
	var result: Dictionary = Store.write_adopted_base_bytes(
		captured_bytes, captured_sha, original_path, target_path, MANAGED_ROOT
	)
	assert_true(result["ok"], str(result.get("error", "")))
	assert_eq(_read_bytes(target_path), captured_bytes)
	assert_eq(result["original_sha256"], captured_sha)
	assert_eq(result["adopted_sha256"], captured_sha)
	var bad_target := MANAGED_ROOT + "bad/Player_hash_adopted_base.gd"
	var bad_result: Dictionary = Store.write_adopted_base_bytes(
		captured_bytes, "0".repeat(64), original_path, bad_target, MANAGED_ROOT
	)
	assert_false(bad_result["ok"])
	assert_eq(bad_result["error_code"], Store.ERROR_SOURCE_CHANGED)
	assert_false(FileAccess.file_exists(bad_target))


func test_remove_created_file_checks_hash_before_deleting() -> void:
	var target_path := MANAGED_ROOT + "cleanup/Player_hash_adopted_base.gd"
	var bytes := "extends Node2D\n".to_utf8_buffer()
	var write_result: Dictionary = Store.write_new_bytes(target_path, bytes, MANAGED_ROOT)
	assert_true(write_result["ok"], str(write_result.get("error", "")))
	var created_dirs: Array = write_result["created_directories"]
	var wrong_remove := Store.remove_created_file(target_path, "0".repeat(64), created_dirs)
	assert_ne(wrong_remove, OK)
	assert_true(FileAccess.file_exists(target_path))
	var good_remove := Store.remove_created_file(
		target_path, str(write_result["sha256"]), created_dirs
	)
	assert_eq(good_remove, OK)
	assert_false(FileAccess.file_exists(target_path))
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(target_path.get_base_dir())))
