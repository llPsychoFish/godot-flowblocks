extends GutTest

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Planner = preload("res://addons/block_code/script_coexistence/script_inheritance_planner.gd")
const Applier = preload("res://addons/block_code/script_coexistence/script_coexistence_applier.gd")
const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const BlockScriptSerializationScript = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const MainPanelScript = preload("res://addons/block_code/ui/main_panel.gd")

const TEST_ROOT := "user://discoverability_tests/"
const SCENE_PATH := "res://scenes/player.tscn"


func before_each() -> void:
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(TEST_ROOT))


func after_each() -> void:
	_remove_tree(TEST_ROOT)


func _remove_tree(path: String) -> void:
	var abs_path := ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs_path):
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
		var child := path.path_join(entry)
		if dir.current_is_dir():
			_remove_tree(child)
		else:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(child))
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(abs_path)


func _write_text(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func _make_node_with_block_code(
	scene_path: String, node_name: String, gen_path: String, source_id: String
) -> Array:
	var root := Node2D.new()
	root.name = node_name
	root.scene_file_path = scene_path
	var block_script := BlockScriptSerializationScript.new("Node2D", [], [], "", 1)
	block_script.generated_script_path = gen_path
	var block_code := BlockCode.new()
	block_code.name = "BlockCode"
	block_code.block_script = block_script
	root.add_child(block_code)
	block_code.owner = root
	return [root, block_code, block_script]


# =============================================================================
# Naming
# =============================================================================


func test_descriptive_scene_and_node_naming_preserves_source_id() -> void:
	var player_root: Dictionary = Identity.generated_path_for("res://scenes/player.tscn", NodePath("."))
	var enemy_root: Dictionary = Identity.generated_path_for("res://scenes/enemy.tscn", NodePath("."))
	assert_true(player_root["ok"])
	assert_true(enemy_root["ok"])
	assert_eq(str(player_root["source_id"]), "res://scenes/player.tscn::.")
	assert_eq(str(enemy_root["source_id"]), "res://scenes/enemy.tscn::.")
	var player_file := str(player_root["path"]).get_file()
	var enemy_file := str(enemy_root["path"]).get_file()
	assert_true(player_file.begins_with("player_root_"), player_file)
	assert_true(player_file.ends_with("_blocks.gd"), player_file)
	assert_true(enemy_file.begins_with("enemy_root_"), enemy_file)
	assert_true(enemy_file.ends_with("_blocks.gd"), enemy_file)
	assert_ne(player_root["path"], enemy_root["path"])


func test_same_node_names_different_scenes_and_nested_paths_are_unique() -> void:
	var a: Dictionary = Identity.generated_path_for("res://scenes/level_a.tscn", NodePath("Hero"))
	var b: Dictionary = Identity.generated_path_for("res://scenes/level_b.tscn", NodePath("Hero"))
	var nested_a: Dictionary = Identity.generated_path_for("res://scenes/level_a.tscn", NodePath("Group1/Hero"))
	var nested_b: Dictionary = Identity.generated_path_for("res://scenes/level_a.tscn", NodePath("Group2/Hero"))
	assert_ne(a["path"], b["path"])
	assert_ne(nested_a["path"], nested_b["path"])
	assert_string_contains(str(nested_a["path"]).get_file(), "level_a_Group1__Hero_")
	assert_string_contains(str(nested_b["path"]).get_file(), "level_a_Group2__Hero_")


func test_invalid_scene_and_node_characters_are_sanitized_deterministically() -> void:
	var r1: Dictionary = Identity.generated_path_for("res://My Scene@1.tscn", NodePath("Bad Node/Sub:1"))
	var r2: Dictionary = Identity.generated_path_for("res://My Scene@1.tscn", NodePath("Bad Node/Sub:1"))
	assert_true(r1["ok"])
	assert_eq(r1["path"], r2["path"])
	var file_name := str(r1["path"]).get_file()
	assert_false(file_name.contains(" "), file_name)
	assert_false(file_name.contains("@"), file_name)
	assert_false(file_name.contains(":"), file_name)
	assert_true(file_name.begins_with("My_Scene_1_Bad_Node__Sub_1_"), file_name)


func test_existing_legacy_generated_path_is_reused_without_renaming() -> void:
	var legacy_path := TEST_ROOT + "scenes/player/root_9718c7d4ec4a_blocks.gd"
	var source := Identity.make_source("extends Node2D\n", "res://scenes/player.tscn::.")
	_write_text(legacy_path, source)
	var loaded = ResourceLoader.load(legacy_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var setup := _make_node_with_block_code(
		"res://scenes/player.tscn", "Player", legacy_path, "res://scenes/player.tscn::."
	)
	var root: Node2D = setup[0]
	var block_script: BlockScriptSerialization = setup[2]
	root.set_script(loaded)
	var plan: Dictionary = Planner.plan_for_node(root, block_script, "res://scenes/player.tscn")
	assert_true(plan["ok"], str(plan.get("errors", [])))
	assert_true(bool(plan["reuse_existing_generated"]))
	assert_eq(str(plan["generated_script_path"]), legacy_path)
	root.free()


# =============================================================================
# Editor actions & UI state
# =============================================================================


func test_main_panel_exposes_open_and_show_in_filesystem_buttons() -> void:
	var scene_text := FileAccess.get_file_as_string("res://addons/block_code/ui/main_panel.tscn")
	assert_string_contains(scene_text, 'name="OpenGeneratedScriptButton"')
	assert_string_contains(scene_text, 'name="ShowInFileSystemButton"')
	assert_string_contains(scene_text, 'method="_on_open_generated_script_button_pressed"')
	assert_string_contains(scene_text, 'method="_on_show_in_filesystem_button_pressed"')
	var panel = MainPanelScript.new()
	assert_true(panel.has_method("_on_open_generated_script_button_pressed"))
	assert_true(panel.has_method("_on_show_in_filesystem_button_pressed"))
	panel.free()


func test_inspect_generated_script_covers_all_safety_states() -> void:
	# 1. No generated script yet
	var empty_bs := BlockScriptSerializationScript.new("Node2D", [], [], "", 1)
	var none_res: Dictionary = MainPanelScript.inspect_generated_script(null, empty_bs)
	assert_eq(str(none_res["status"]), "none")
	assert_false(bool(none_res["can_open"]))
	assert_false(bool(none_res["can_show_in_filesystem"]))

	# 2. Missing generated file
	var missing_path := TEST_ROOT + "player_root_deadbeef_blocks.gd"
	var missing_setup := _make_node_with_block_code(SCENE_PATH, "Player", missing_path, SCENE_PATH + "::.")
	var missing_res: Dictionary = MainPanelScript.inspect_generated_script(
		missing_setup[1], missing_setup[2], SCENE_PATH
	)
	assert_eq(str(missing_res["status"]), "missing")
	assert_false(bool(missing_res["can_open"]))
	assert_false(bool(missing_res["can_show_in_filesystem"]))
	assert_false(FileAccess.file_exists(missing_path), "Inspect must never create missing file")
	missing_setup[0].free()

	# 3. Valid generated file
	var valid_path := TEST_ROOT + "player_root_valid_blocks.gd"
	var valid_source := Identity.make_source("extends Node2D\n", SCENE_PATH + "::.")
	_write_text(valid_path, valid_source)
	var valid_setup := _make_node_with_block_code(SCENE_PATH, "Player", valid_path, SCENE_PATH + "::.")
	var valid_res: Dictionary = MainPanelScript.inspect_generated_script(
		valid_setup[1], valid_setup[2], SCENE_PATH
	)
	assert_eq(str(valid_res["status"]), "ok")
	assert_eq(str(valid_res["file_name"]), "player_root_valid_blocks.gd")
	assert_true(bool(valid_res["can_open"]))
	assert_true(bool(valid_res["can_show_in_filesystem"]))
	valid_setup[0].free()

	# 4. Source ID mismatch rejected
	var mismatch_path := TEST_ROOT + "player_root_mismatch_blocks.gd"
	_write_text(mismatch_path, Identity.make_source("extends Node2D\n", "res://scenes/other.tscn::."))
	var mm_setup := _make_node_with_block_code(SCENE_PATH, "Player", mismatch_path, SCENE_PATH + "::.")
	var mm_res: Dictionary = MainPanelScript.inspect_generated_script(
		mm_setup[1], mm_setup[2], SCENE_PATH
	)
	assert_eq(str(mm_res["status"]), "source_id_mismatch")
	assert_false(bool(mm_res["can_open"]))
	assert_false(bool(mm_res["can_show_in_filesystem"]))
	mm_setup[0].free()

	# 5. User-modified generated file remains inspectable without overwriting
	var mod_path := TEST_ROOT + "player_root_mod_blocks.gd"
	var mod_source := Identity.make_source("extends Node2D\n", SCENE_PATH + "::.") + "# hand edit\n"
	_write_text(mod_path, mod_source)
	var mod_setup := _make_node_with_block_code(SCENE_PATH, "Player", mod_path, SCENE_PATH + "::.")
	var mod_res: Dictionary = MainPanelScript.inspect_generated_script(
		mod_setup[1], mod_setup[2], SCENE_PATH
	)
	assert_eq(str(mod_res["status"]), "user_modified")
	assert_true(bool(mod_res["can_open"]))
	assert_true(bool(mod_res["can_show_in_filesystem"]))
	assert_eq(FileAccess.get_file_as_string(mod_path), mod_source)
	mod_setup[0].free()


class DiscoverabilityPanelProbe:
	extends "res://addons/block_code/ui/main_panel.gd"

	func _is_sync_entry_available() -> bool:
		return _context.block_code_node != null

	func _is_adoption_entry_available() -> bool:
		return _context.block_code_node != null


class StatusRefreshPanelProbe:
	extends "res://addons/block_code/ui/main_panel.gd"
	var mark_unsaved_calls: int = 0
	var undo_redo_stub = null

	func _is_sync_entry_available() -> bool:
		return _context != null and _context.block_code_node != null

	func _is_adoption_entry_available() -> bool:
		return _context != null and _context.block_code_node != null

	func _mark_scene_as_unsaved_safe() -> void:
		mark_unsaved_calls += 1

	func _get_undo_redo_for_save() -> Variant:
		return undo_redo_stub


class CountingUndoRedo:
	extends RefCounted
	var create_count: int = 0

	func create_action(
		_name: String, _merge_mode := UndoRedo.MERGE_DISABLE, _context: Object = null
	) -> void:
		create_count += 1


func _make_status_refresh_fixture() -> Dictionary:
	var generated_path := TEST_ROOT + "player_root_refresh_blocks.gd"
	var source := Identity.make_source("extends Node2D\n", SCENE_PATH + "::.")
	_write_text(generated_path, source)
	var setup := _make_node_with_block_code(SCENE_PATH, "Player", generated_path, SCENE_PATH + "::.")
	var panel = StatusRefreshPanelProbe.new()
	var context := BlockEditorContext.new()
	var status_label := Label.new()
	var sync_button := Button.new()
	var open_generated_button := Button.new()
	var show_in_filesystem_button := Button.new()
	panel._context = context
	panel._generated_status_label = status_label
	panel._sync_from_gdscript_button = sync_button
	panel._open_generated_script_button = open_generated_button
	panel._show_in_filesystem_button = show_in_filesystem_button
	panel.undo_redo_stub = CountingUndoRedo.new()
	context.block_code_node = setup[1]
	panel.refresh_generated_status()
	var resource := Resource.new()
	resource.resource_path = generated_path
	return {
		"root": setup[0],
		"block_code": setup[1],
		"block_script": setup[2],
		"panel": panel,
		"context": context,
		"label": status_label,
		"sync_button": sync_button,
		"open_button": open_generated_button,
		"show_button": show_in_filesystem_button,
		"resource": resource,
		"path": generated_path,
		"source": source,
	}


func _free_status_refresh_fixture(fixture: Dictionary) -> void:
	var context = fixture["context"]
	if context.block_code_node == fixture["block_code"]:
		context.block_code_node = null
	var panel = fixture["panel"]
	if panel != null:
		panel.free()
	for key in ["label", "sync_button", "open_button", "show_button"]:
		var control = fixture[key]
		if control != null:
			control.free()
	var root = fixture["root"]
	if root != null:
		root.free()


func test_saved_generated_script_refreshes_edited_by_hand_indicator() -> void:
	var fixture := _make_status_refresh_fixture()
	var panel = fixture["panel"]
	var label: Label = fixture["label"]
	var sync_button: Button = fixture["sync_button"]
	var path: String = fixture["path"]
	var source: String = fixture["source"]
	assert_false(label.text.contains("edited by hand"), label.text)
	assert_false(sync_button.tooltip_text.contains("edited by hand"), sync_button.tooltip_text)

	var edited := source + "# hand edit\n"
	_write_text(path, edited)
	panel.on_editor_resource_saved(fixture["resource"])
	assert_true(label.visible)
	assert_string_contains(label.text, "edited by hand")
	assert_string_contains(sync_button.tooltip_text, "edited by hand")
	assert_eq(FileAccess.get_file_as_string(path), edited)

	_write_text(path, source)
	panel.on_editor_resource_saved(fixture["resource"])
	assert_false(label.text.contains("edited by hand"), label.text)
	assert_false(sync_button.tooltip_text.contains("edited by hand"))
	assert_string_contains(label.text, "player_root_refresh_blocks.gd")
	_free_status_refresh_fixture(fixture)


func test_saved_unrelated_resource_does_not_refresh_generated_indicator() -> void:
	var fixture := _make_status_refresh_fixture()
	var panel = fixture["panel"]
	var label: Label = fixture["label"]
	var path: String = fixture["path"]
	var edited := str(fixture["source"]) + "# hand edit\n"
	_write_text(path, edited)
	var other_resource := Resource.new()
	other_resource.resource_path = TEST_ROOT + "other_script.gd"
	panel.on_editor_resource_saved(other_resource)
	assert_false(label.text.contains("edited by hand"), label.text)
	_free_status_refresh_fixture(fixture)


func test_status_refresh_has_no_undo_dirty_or_workspace_side_effects() -> void:
	var fixture := _make_status_refresh_fixture()
	var panel = fixture["panel"]
	var block_script = fixture["block_script"]
	var context = fixture["context"]
	var path: String = fixture["path"]
	var edited := str(fixture["source"]) + "# hand edit\n"
	_write_text(path, edited)
	var inline_before: String = block_script.generated_script
	var hash_before: String = block_script.generated_script_body_hash
	var baselines_before: Array = block_script.managed_function_baselines.duplicate()
	var trees_before: Array = block_script.block_serialization_trees.duplicate()
	var context_changes := [0]
	context.changed.connect(func(): context_changes[0] += 1)

	panel.on_editor_resource_saved(fixture["resource"])
	assert_string_contains(fixture["label"].text, "edited by hand")
	assert_eq(panel.mark_unsaved_calls, 0)
	assert_eq(panel.undo_redo_stub.create_count, 0)
	assert_eq(context_changes[0], 0)
	assert_eq(FileAccess.get_file_as_string(path), edited)
	assert_eq(block_script.generated_script, inline_before)
	assert_eq(block_script.generated_script_body_hash, hash_before)
	assert_eq(block_script.managed_function_baselines, baselines_before)
	assert_eq(block_script.block_serialization_trees, trees_before)
	_free_status_refresh_fixture(fixture)


func test_editor_plugin_connects_resource_saved_to_status_refresh() -> void:
	var plugin_text := FileAccess.get_file_as_string(
		"res://addons/block_code/block_code_plugin.gd"
	)
	assert_string_contains(plugin_text, "resource_saved.connect(_on_resource_saved)")
	assert_string_contains(plugin_text, "main_panel.on_editor_resource_saved(resource)")


func test_selection_change_and_clear_updates_buttons_and_status() -> void:
	var panel = DiscoverabilityPanelProbe.new()
	var context := BlockEditorContext.new()
	var sync_btn := Button.new()
	var delete_btn := Button.new()
	var open_gen_btn := Button.new()
	var show_fs_btn := Button.new()
	var status_label := Label.new()
	panel._context = context
	panel._sync_from_gdscript_button = sync_btn
	panel._delete_node_button = delete_btn
	panel._open_generated_script_button = open_gen_btn
	panel._show_in_filesystem_button = show_fs_btn
	panel._generated_status_label = status_label

	var valid_path := TEST_ROOT + "player_root_ui_blocks.gd"
	_write_text(valid_path, Identity.make_source("extends Node2D\n", SCENE_PATH + "::."))
	var setup := _make_node_with_block_code(SCENE_PATH, "Player", valid_path, SCENE_PATH + "::.")
	context.block_code_node = setup[1]
	panel._update_attached_script_ui()
	assert_true(open_gen_btn.visible)
	assert_false(open_gen_btn.disabled)
	assert_true(show_fs_btn.visible)
	assert_false(show_fs_btn.disabled)
	assert_string_contains(status_label.text, "player_root_ui_blocks.gd")

	# Simulate deletion / deselection
	context.block_code_node = null
	panel._update_attached_script_ui()
	assert_false(open_gen_btn.visible)
	assert_true(open_gen_btn.disabled)
	assert_false(show_fs_btn.visible)
	assert_true(show_fs_btn.disabled)
	assert_eq(status_label.text, "")

	setup[0].free()
	sync_btn.free()
	delete_btn.free()
	open_gen_btn.free()
	show_fs_btn.free()
	status_label.free()
	panel.free()
