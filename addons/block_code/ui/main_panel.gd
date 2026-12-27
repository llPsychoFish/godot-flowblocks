@tool
extends Control

signal script_window_requested(script: String)

const BlockCanvas = preload("res://addons/block_code/ui/block_canvas/block_canvas.gd")
const BlockCodePlugin = preload("res://addons/block_code/block_code_plugin.gd")
const BlocksCatalog = preload("res://addons/block_code/code_generation/blocks_catalog.gd")
const DragManager = preload("res://addons/block_code/drag_manager/drag_manager.gd")
const Picker = preload("res://addons/block_code/ui/picker/picker.gd")
const TitleBar = preload("res://addons/block_code/ui/title_bar/title_bar.gd")
const TxUtils := preload("res://addons/block_code/translation/utils.gd")
const VariableDefinition = preload("res://addons/block_code/code_generation/variable_definition.gd")
const ScriptInheritancePlanner = preload("res://addons/block_code/script_coexistence/script_inheritance_planner.gd")
const ScriptCoexistenceApplier = preload("res://addons/block_code/script_coexistence/script_coexistence_applier.gd")
const ScriptCoexistenceMigration = preload("res://addons/block_code/script_coexistence/script_coexistence_migration.gd")
const GeneratedScriptIdentity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const GeneratedScriptStore = preload("res://addons/block_code/script_coexistence/generated_script_store.gd")
const ScriptSyncWorkflow = preload("res://addons/block_code/script_sync/script_sync_workflow.gd")
const ScriptAdoptionPreflight = preload("res://addons/block_code/script_adoption/script_adoption_preflight.gd")
const ScriptAdoptionDialog = preload("res://addons/block_code/ui/script_adoption_dialog.gd")

@onready var _context := BlockEditorContext.get_default()

@onready var _picker: Picker = %Picker
@onready var _block_canvas: BlockCanvas = %BlockCanvas
@onready var _drag_manager: DragManager = %DragManager
@onready var _title_bar: TitleBar = %TitleBar
@onready var _delete_node_button: Button = %DeleteNodeButton
@onready var _sync_from_gdscript_button: Button = %SyncFromGDScriptButton
@onready var _review_adoption_button: Button = %ReviewAdoptionButton
@onready var _editor_inspector: EditorInspector = EditorInterface.get_inspector()
@onready var _picker_split: HSplitContainer = %PickerSplit
@onready var _collapse_button: Button = %CollapseButton
@onready var _generated_status_label: Label = %GeneratedStatusLabel
@onready var _open_user_script_button: Button = %OpenUserScriptButton
@onready var _open_generated_script_button: Button = %OpenGeneratedScriptButton
@onready var _show_in_filesystem_button: Button = %ShowInFileSystemButton

@onready var _icon_delete := EditorInterface.get_editor_theme().get_icon("Remove", "EditorIcons")
@onready var _icon_collapse := EditorInterface.get_editor_theme().get_icon("Back", "EditorIcons")
@onready var _icon_expand := EditorInterface.get_editor_theme().get_icon("Forward", "EditorIcons")

const Constants = preload("res://addons/block_code/ui/constants.gd")
const EXPERIMENTAL_SETTING := "flowblocks/experimental"

var _block_code_nodes: Array
var _collapsed: bool = false
var _save_sync_in_progress: bool = false
var _save_requested_during_sync: bool = false
var _pre_save_retry_pending: bool = false
var _pre_save_confirmation_pending: bool = false

var undo_redo: EditorUndoRedoManager:
	set(value):
		if undo_redo:
			undo_redo.version_changed.disconnect(_on_undo_redo_version_changed)
		undo_redo = value
		if undo_redo:
			undo_redo.version_changed.connect(_on_undo_redo_version_changed)


func _init():
	TxUtils.set_block_translation_domain(self)


func _ready():
	_context.changed.connect(_on_context_changed)

	_picker.block_picked.connect(_drag_manager.copy_picked_block_and_drag)
	_picker.variable_created.connect(_create_variable)
	_picker.variables_deleted.connect(_delete_variables)
	_block_canvas.reconnect_block.connect(_drag_manager.connect_block_canvas_signals)
	_drag_manager.block_dropped.connect(save_script)
	_drag_manager.block_modified.connect(save_script)

	if not _delete_node_button.icon:
		_delete_node_button.icon = _icon_delete
	if not _collapse_button.icon:
		_collapse_button.icon = _icon_collapse
	_on_context_changed()


func _on_undo_redo_version_changed():
	_context.force_update()


func _on_show_script_button_pressed():
	var script: String = _block_canvas.generate_script_from_current_window()

	script_window_requested.emit(script)


func _on_sync_from_gdscript_button_pressed():
	if not _is_sync_entry_available():
		return
	var scene_node = EditorInterface.get_edited_scene_root()
	var scene_path: String = scene_node.scene_file_path if scene_node != null else ""
	var result: Dictionary = ScriptSyncWorkflow.apply_sync(
		_context.block_code_node, scene_path
	)
	if not bool(result.get("ok", false)):
		_show_sync_result(result)
		return
	var dialog := ConfirmationDialog.new()
	dialog.title = "Sync from GDScript"
	dialog.dialog_text = _sync_preview_message(result)
	dialog.ok_button_text = "Apply"
	dialog.cancel_button_text = "Cancel"
	dialog.confirmed.connect(_confirm_sync_from_gdscript.bind(_context.block_code_node, scene_path))
	dialog.canceled.connect(dialog.queue_free)
	EditorInterface.popup_dialog_centered(dialog)


func _confirm_sync_from_gdscript(block_code_node, scene_path: String):
	var result: Dictionary = ScriptSyncWorkflow.apply_sync_commit(
		block_code_node,
		scene_path,
		undo_redo,
		{"require_confirmation": true, "confirmed": true}
	)
	if not bool(result.get("ok", false)):
		_show_sync_result(result)
		return
	EditorInterface.mark_scene_as_unsaved()
	_context.force_update()
	if _block_canvas != null and _block_canvas.has_method("reload_ui_from_ast_list"):
		_block_canvas._load_block_script(block_code_node.block_script)


func _sync_preview_message(result: Dictionary) -> String:
	var matched := int(result.get("matched_blocks", 0))
	var raw_code := int(result.get("raw_code_blocks", 0))
	var problems := int(result.get("unrecognized_members", []).size())
	var lines: Array[String] = []
	lines.append("%d blocks recognized, %d kept as raw code, %d problems" % [matched, raw_code, problems])
	var status := str(result.get("status", ""))
	if status == ScriptSyncWorkflow.STATUS_NO_CHANGES or status == ScriptSyncWorkflow.STATUS_ALREADY_ALIGNED:
		lines.append("The blocks and the generated script already match.")
	elif status == ScriptSyncWorkflow.STATUS_READY_FOR_IMPORT:
		lines.append("Your saved GDScript edits will replace the visual-owned blocks.")
		lines.append(
			"Undo restores the previous blocks and generated file, including manual edits in that file."
		)
	return "\n".join(lines)


static func generated_edit_indicator(block_script) -> String:
	if block_script == null:
		return ""
	var path := str(block_script.get("generated_script_path"))
	if path.is_empty():
		return ""
	var info: Dictionary = GeneratedScriptStore.read(path)
	if not bool(info.get("exists", false)):
		return ""
	if int(info.get("version", 0)) == 1:
		return ScriptSyncWorkflow.format_version_message(1)
	if bool(info.get("user_modified", false)):
		return "Generated script was edited by hand. Sync from GDScript to apply."
	return ""


func _refresh_generated_status() -> void:
	if _generated_status_label == null:
		return
	var block_script = _context.block_script
	var indicator := generated_edit_indicator(block_script)
	var status := attached_script_status(block_script, indicator)
	_generated_status_label.text = status
	_generated_status_label.visible = not status.is_empty()


## Refreshes only the generated-script UI state. This reads the saved file and
## changes labels and tooltips. It does not touch the workspace, undo history,
## or the scene dirty state.
func refresh_generated_status() -> void:
	_update_sync_button_state()
	_refresh_generated_status()
	_update_attached_script_ui()


func on_editor_resource_saved(resource: Resource) -> void:
	if resource == null:
		return
	var saved_path := str(resource.resource_path)
	if saved_path.is_empty():
		return
	if _context == null or _context.block_script == null:
		return
	var generated_path := str(_context.block_script.get("generated_script_path"))
	if generated_path.is_empty() or saved_path != generated_path:
		return
	refresh_generated_status()


func _is_sync_entry_available_with_status() -> bool:
	return _is_sync_entry_available()


func _on_review_adoption_button_pressed():
	if not _is_adoption_entry_available():
		return
	var scene_node = EditorInterface.get_edited_scene_root()
	var scene_path: String = scene_node.scene_file_path if scene_node != null else ""
	var result: Dictionary = ScriptAdoptionPreflight.analyze(
		_context.block_code_node, scene_path
	)
	_show_adoption_report(result)


func _show_adoption_report(preflight_result: Dictionary) -> AcceptDialog:
	var dialog = ScriptAdoptionDialog.new()
	dialog.setup(preflight_result)
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)
	EditorInterface.popup_dialog_centered(dialog)
	return dialog


func _show_sync_result(result: Dictionary) -> void:
	var dialog := AcceptDialog.new()
	dialog.title = "Sync from GDScript"
	dialog.dialog_text = _sync_result_message(result) if not bool(result.get("ok", false)) else _sync_preview_message(result)
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)
	EditorInterface.popup_dialog_centered(dialog)


func _sync_result_message(result: Dictionary) -> String:
	if not bool(result.get("ok", false)):
		var messages: Array[String] = []
		for error in result.get("errors", []):
			if error is Dictionary:
				messages.append(str(error.get("message", "")))
			else:
				messages.append(str(error))
		if messages.is_empty():
			messages.append(str(result.get("error_text", "Could not prepare synchronization.")))
		return "\n".join(messages)

	var comparison: Dictionary = result.get("comparison", {})
	var summary: Dictionary = comparison.get("summary", {})
	var lines: Array[String] = []
	match str(result.get("status", "")):
		ScriptSyncWorkflow.STATUS_READY_FOR_IMPORT:
			lines.append("Saved GDScript changes were found.")
		ScriptSyncWorkflow.STATUS_REQUIRES_REVIEW:
			lines.append("The saved GDScript and the blocks contain conflicting changes. Review is required before import.")
		ScriptSyncWorkflow.STATUS_VISUAL_ONLY_CHANGES:
			lines.append("Only block changes were found. No saved GDScript changes need import.")
		ScriptSyncWorkflow.STATUS_ALREADY_ALIGNED:
			lines.append("Both sides are already aligned. No import is needed.")
		ScriptSyncWorkflow.STATUS_NO_MANAGED_FUNCTIONS:
			lines.append("No managed FlowBlocks functions were found.")
		_:
			lines.append("No changes were found.")
	lines.append(
		"Managed functions: %d | Script changes: %d | Block changes: %d | Conflicts: %d"
		% [
			int(summary.get("total_functions", 0)),
			int(summary.get("script_only_changed_count", 0))
			+ int(summary.get("script_only_added_count", 0))
			+ int(summary.get("script_only_removed_count", 0)),
			int(summary.get("visual_only_changed_count", 0))
			+ int(summary.get("visual_only_added_count", 0))
			+ int(summary.get("visual_only_removed_count", 0)),
			int(summary.get("conflict_count", 0)),
		]
	)
	return "\n".join(lines)


func _on_delete_node_button_pressed():
	var scene_root = EditorInterface.get_edited_scene_root()

	if not scene_root:
		return

	if not _context.block_code_node:
		return

	var dialog = ConfirmationDialog.new()
	dialog.dialog_text = _build_delete_dialog_text(_context.block_code_node)
	EditorInterface.popup_dialog_centered(dialog)
	dialog.connect("confirmed", _on_delete_dialog_confirmed.bind(_context.block_code_node))


func _build_delete_dialog_text(block_code_node: BlockCode) -> String:
	var parent_node = block_code_node.get_parent()
	var parent_name := str(parent_node.name) if parent_node != null else ""
	var text_format: String = 'Delete block code ("{node}") for "{parent}"?'
	var text := text_format.format({"node": block_code_node.name, "parent": parent_name})
	if parent_node != null:
		var parent_script = parent_node.get_script()
		if (
			parent_script != null
			and not GeneratedScriptIdentity.is_generated_script(parent_script)
		):
			var generated_base = GeneratedScriptIdentity.top_generated_script(parent_script)
			if generated_base != null:
				var gen_path := str(generated_base.resource_path)
				if gen_path.is_empty() and block_code_node.block_script != null:
					gen_path = str(block_code_node.block_script.generated_script_path)
				text += (
					"\n\nWarning: \"%s\" has a handwritten script that extends the generated script"
					+ " (\"%s\"). Deleting this BlockCode node will NOT detach your script or delete"
					+ " the generated file, so the block code WILL KEEP RUNNING until you change"
					+ " your script's extends line."
				) % [parent_name, gen_path]
	return text


func _on_advanced_checkbox_toggled(is_advanced: bool):
	_picker.set_advanced(is_advanced)
	_picker.reload_blocks()


func _on_delete_dialog_confirmed(block_code_node: BlockCode):
	_delete_block_code_with_undo(block_code_node, undo_redo)


func _delete_block_code_with_undo(block_code_node: BlockCode, target_undo_redo) -> void:
	var parent_node = block_code_node.get_parent()

	if not parent_node:
		return

	var block_script = block_code_node.block_script
	var previous_script = parent_node.get_script()

	target_undo_redo.create_action("Delete %s's block code script" % parent_node.name, UndoRedo.MERGE_DISABLE, parent_node)
	target_undo_redo.add_do_property(block_code_node, "owner", null)
	target_undo_redo.add_do_method(parent_node, "remove_child", block_code_node)
	target_undo_redo.add_undo_method(parent_node, "add_child", block_code_node)
	target_undo_redo.add_undo_property(block_code_node, "owner", block_code_node.owner)
	target_undo_redo.add_undo_reference(block_code_node)

	# Only detach when the FlowBlocks-generated script itself is on top
	# (VISUAL_ON_TOP or DIRECT). Leave USER_EXTENDS_GENERATED and unrelated
	# handwritten scripts attached. Never delete the generated file here.
	if previous_script != null and GeneratedScriptIdentity.is_generated_script(previous_script):
		var restore_script = previous_script.get_base_script()
		if restore_script == null and block_script != null:
			var base_path := str(block_script.generated_base_script_path)
			if not base_path.is_empty():
				var loaded = ResourceLoader.load(base_path, "", ResourceLoader.CACHE_MODE_IGNORE)
				if loaded != null:
					restore_script = loaded
		var saved_properties: Dictionary = ScriptCoexistenceApplier._snapshot_script_properties(parent_node)
		target_undo_redo.add_do_method(parent_node, "set_script", restore_script)
		target_undo_redo.add_do_method(
			ScriptCoexistenceApplier, "_restore_script_properties", parent_node, saved_properties
		)
		target_undo_redo.add_undo_method(parent_node, "set_script", previous_script)
		target_undo_redo.add_undo_method(
			ScriptCoexistenceApplier, "_restore_script_properties", parent_node, saved_properties
		)

	target_undo_redo.commit_action()


func _try_migration():
	var version: int = _context.block_script.version
	if version == Constants.CURRENT_DATA_VERSION:
		# No migration needed.
		return
	push_warning("Migration not implemented from %d to %d" % [version, Constants.CURRENT_DATA_VERSION])


func switch_block_code_node(block_code_node: BlockCode):
	BlocksCatalog.setup()

	var block_script := block_code_node.block_script if block_code_node != null else null
	var object_script := block_script.load_object_script() if block_script != null else null

	if object_script and object_script.has_method("setup_custom_blocks"):
		object_script.setup_custom_blocks()

	if block_script:
		block_script.initialize()

	_context.block_code_node = block_code_node


func _on_context_changed():
	_delete_node_button.disabled = _context.block_code_node == null
	_update_sync_button_state()
	_update_adoption_button_state()
	_refresh_generated_status()
	_update_attached_script_ui()
	if _context.block_code_node != null:
		_try_migration()


func _update_sync_button_state() -> void:
	if _sync_from_gdscript_button != null:
		_sync_from_gdscript_button.disabled = not _is_sync_entry_available()
		var indicator := generated_edit_indicator(_context.block_script)
		_sync_from_gdscript_button.tooltip_text = indicator


func _update_attached_script_ui() -> void:
	var block_script = _context.block_script
	var base_path := ""
	if block_script != null:
		base_path = str(block_script.generated_base_script_path)
	if _open_user_script_button != null:
		_open_user_script_button.visible = not base_path.is_empty()
		_open_user_script_button.disabled = base_path.is_empty()
	var inspection := inspect_generated_script(_context.block_code_node, block_script)
	if _open_generated_script_button != null:
		var has_path := not str(inspection["path"]).is_empty()
		_open_generated_script_button.visible = has_path
		_open_generated_script_button.disabled = not bool(inspection["can_open"])
		_open_generated_script_button.tooltip_text = str(inspection["message"])
	if _show_in_filesystem_button != null:
		var has_path := not str(inspection["path"]).is_empty()
		_show_in_filesystem_button.visible = has_path
		_show_in_filesystem_button.disabled = not bool(inspection["can_show_in_filesystem"])
		_show_in_filesystem_button.tooltip_text = str(inspection["message"])
	if _generated_status_label != null:
		var indicator := generated_edit_indicator(block_script)
		var status := attached_script_status(block_script, indicator)
		var insp_status := str(inspection["status"])
		if insp_status in ["missing", "invalid", "source_id_mismatch"]:
			status = str(inspection["message"])
		elif status.is_empty() and insp_status in ["ok", "user_modified"]:
			status = "Generated script: %s" % str(inspection["file_name"])
		elif not status.is_empty() and not str(inspection["file_name"]).is_empty():
			status = "%s (%s)" % [status, str(inspection["file_name"])]
		_generated_status_label.text = status
		_generated_status_label.visible = not status.is_empty()


static func inspect_generated_script(
	block_code_node, block_script, scene_path: String = ""
) -> Dictionary:
	var result := {
		"ok": false,
		"status": "none",
		"path": "",
		"file_name": "",
		"expected_source_id": "",
		"actual_source_id": "",
		"user_modified": false,
		"can_open": false,
		"can_show_in_filesystem": false,
		"message": "No generated script has been created yet.",
	}
	if block_script == null:
		return result
	var path := str(block_script.get("generated_script_path")).strip_edges()
	if path.is_empty():
		return result
	result["path"] = path
	result["file_name"] = path.get_file()
	if not FileAccess.file_exists(path):
		result["status"] = "missing"
		result["message"] = "Generated script is missing: %s" % path
		return result
	var info: Dictionary = GeneratedScriptStore.read(path)
	if (
		not bool(info.get("is_generated", false))
		or not bool(info.get("valid_header", false))
		or not bool(info.get("supported", false))
	):
		result["status"] = "invalid"
		result["message"] = "Generated script is invalid or unsupported: %s" % path
		return result
	var actual_source_id := str(info.get("source_id", ""))
	result["actual_source_id"] = actual_source_id
	var expected_source_id := ""
	if block_code_node != null and block_code_node.get_parent() != null:
		var plan: Dictionary = ScriptInheritancePlanner.plan_for_node(
			block_code_node.get_parent(), block_script, scene_path
		)
		expected_source_id = str(plan.get("source_id", ""))
	result["expected_source_id"] = expected_source_id
	if not expected_source_id.is_empty() and actual_source_id != expected_source_id:
		result["status"] = "source_id_mismatch"
		result["message"] = (
			"Generated script source ID '%s' does not match expected '%s' for '%s'. "
			+ "Refusing to open or select as this BlockCode's generated script."
		) % [actual_source_id, expected_source_id, path]
		return result
	var is_modified := bool(info.get("user_modified", false))
	result["ok"] = true
	result["user_modified"] = is_modified
	result["can_open"] = true
	result["can_show_in_filesystem"] = true
	if is_modified:
		result["status"] = "user_modified"
		result["message"] = "Generated script was edited by hand. Sync from GDScript to apply."
	else:
		result["status"] = "ok"
		result["message"] = path
	return result


func _on_open_user_script_button_pressed() -> void:
	var script = _context.block_script
	if script == null:
		return
	var path := str(script.generated_base_script_path)
	if not path.is_empty():
		EditorInterface.edit_resource(load(path))


func _on_open_generated_script_button_pressed() -> void:
	var scene_node = EditorInterface.get_edited_scene_root()
	var scene_path: String = scene_node.scene_file_path if scene_node != null else ""
	var inspection := inspect_generated_script(
		_context.block_code_node, _context.block_script, scene_path
	)
	if not bool(inspection["can_open"]):
		_show_attach_message("Open Generated Script", str(inspection["message"]))
		return
	var path := str(inspection["path"])
	var resource = load(path)
	if resource == null:
		_show_attach_message("Open Generated Script", "Could not load generated script: %s" % path)
		return
	if resource is Script and EditorInterface.has_method("edit_script"):
		EditorInterface.edit_script(resource)
	else:
		EditorInterface.edit_resource(resource)


func _on_show_in_filesystem_button_pressed() -> void:
	var scene_node = EditorInterface.get_edited_scene_root()
	var scene_path: String = scene_node.scene_file_path if scene_node != null else ""
	var inspection := inspect_generated_script(
		_context.block_code_node, _context.block_script, scene_path
	)
	if not bool(inspection["can_show_in_filesystem"]):
		_show_attach_message("Show in FileSystem", str(inspection["message"]))
		return
	EditorInterface.select_file(str(inspection["path"]))


func _is_sync_entry_available() -> bool:
	if _context.block_code_node == null:
		return false
	return BlockCodePlugin.is_block_code_editable(_context.block_code_node)


func _update_adoption_button_state() -> void:
	if _review_adoption_button != null:
		_review_adoption_button.visible = is_experimental_enabled()
		_review_adoption_button.disabled = not _is_adoption_entry_available()


static func is_experimental_enabled() -> bool:
	return bool(ProjectSettings.get_setting(EXPERIMENTAL_SETTING, false))


func _is_adoption_entry_available() -> bool:
	if _context.block_code_node == null:
		return false
	return BlockCodePlugin.is_block_code_editable(_context.block_code_node)


func _get_edited_scene_root_for_save() -> Node:
	if EditorInterface.has_method("get_edited_scene_root"):
		return EditorInterface.get_edited_scene_root()
	return null


func _scene_path_for_save() -> String:
	var scene_node := _get_edited_scene_root_for_save()
	return scene_node.scene_file_path if scene_node != null else ""


func _is_block_code_editable_for_save() -> bool:
	if _context == null or _context.block_code_node == null:
		return false
	if not EditorInterface.has_method("get_edited_scene_root"):
		return false
	return BlockCodePlugin.is_block_code_editable(_context.block_code_node)


func _mark_scene_as_unsaved_safe() -> void:
	if EditorInterface.has_method("mark_scene_as_unsaved"):
		EditorInterface.mark_scene_as_unsaved()


func _popup_dialog_centered_safe(dialog: Window) -> void:
	if EditorInterface.has_method("popup_dialog_centered"):
		EditorInterface.popup_dialog_centered(dialog)
	else:
		dialog.queue_free()


func _get_undo_redo_for_save() -> Variant:
	return undo_redo


func save_script():
	if _save_sync_in_progress:
		_save_requested_during_sync = true
		return
	if _context == null or _context.block_code_node == null:
		print("No script loaded to save.")
		return
	if not _is_block_code_editable_for_save():
		print("Block code for {node} is not editable.".format({"node": _context.block_code_node}))
		return
	_commit_current_visual_state(false)


## Synchronizes pending visual edits before Godot saves the edited scene.
## Called from EditorPlugin._apply_changes(). Modal reporting is deferred until
## after the save hook returns.
func sync_pending_changes_before_save() -> void:
	if _context == null or _context.block_code_node == null:
		return
	if _context.block_script == null:
		return
	if not _is_block_code_editable_for_save():
		return
	if _save_sync_in_progress:
		_save_requested_during_sync = true
		return

	_save_sync_in_progress = true
	_save_requested_during_sync = false
	var flushed := false
	if _block_canvas != null and _block_canvas.has_method("flush_pending_edits"):
		flushed = bool(_block_canvas.flush_pending_edits())
	var should_commit := flushed or _save_requested_during_sync or _pre_save_retry_pending
	_save_requested_during_sync = false
	if should_commit:
		_commit_current_visual_state(true)
	_save_sync_in_progress = false


func _commit_current_visual_state(pre_save: bool) -> void:
	var block_code_node = _context.block_code_node
	var block_script: BlockScriptSerialization = _context.block_script
	if block_code_node == null or block_script == null:
		return
	var ast_list = _block_canvas.generate_ast_list_from_current_window()
	var scene_path := _scene_path_for_save()
	if ScriptInheritancePlanner.is_legacy(block_script):
		_migrate_legacy_script(block_code_node, block_script, ast_list, scene_path, pre_save)
		return
	var result: Dictionary = ScriptCoexistenceApplier.commit_editor_with_undo(
		block_code_node, block_script, ast_list, scene_path, _get_undo_redo_for_save(), false
	)
	_handle_coexistence_save_result(
		block_code_node, block_script, ast_list, scene_path, result, pre_save
	)


func _handle_coexistence_save_result(
	block_code_node: BlockCode,
	block_script: BlockScriptSerialization,
	ast_list,
	scene_path: String,
	result: Dictionary,
	pre_save: bool = false
) -> void:
	if bool(result.get("needs_confirmation", false)):
		_handle_confirmation_needed(
			block_code_node,
			block_script,
			ast_list,
			scene_path,
			str(result.get("error_text", "The generated script contains manual edits. Replace it and keep a backup?")),
			false,
			pre_save
		)
		return
	if not bool(result.get("ok", false)):
		_handle_save_failure(result, pre_save)
		return
	_handle_save_success(pre_save)


func _handle_confirmation_needed(
	block_code_node: BlockCode,
	block_script: BlockScriptSerialization,
	ast_list,
	scene_path: String,
	message: String,
	force_migration: bool,
	pre_save: bool
) -> void:
	_pre_save_retry_pending = true
	if pre_save:
		call_deferred("_mark_scene_as_unsaved_safe")
		if _pre_save_confirmation_pending:
			return
		_pre_save_confirmation_pending = true
		call_deferred(
			"_show_replace_confirmation",
			block_code_node,
			block_script,
			ast_list,
			scene_path,
			message,
			force_migration
		)
	else:
		_show_replace_confirmation(
			block_code_node,
			block_script,
			ast_list,
			scene_path,
			message,
			force_migration
		)


func _show_replace_confirmation(
	block_code_node: BlockCode,
	block_script: BlockScriptSerialization,
	ast_list,
	scene_path: String,
	message: String,
	force_migration: bool
) -> void:
	var dialog = ConfirmationDialog.new()
	dialog.dialog_text = message
	_popup_dialog_centered_safe(dialog)
	dialog.confirmed.connect(
		_confirm_replace_generated_script.bind(
			block_code_node, block_script, ast_list, scene_path, force_migration
		)
	)
	dialog.canceled.connect(_on_replace_confirmation_canceled.bind(dialog))


func _on_replace_confirmation_canceled(dialog: Window) -> void:
	_pre_save_confirmation_pending = false
	dialog.queue_free()


func _handle_save_failure(result: Dictionary, pre_save: bool) -> void:
	_pre_save_retry_pending = true
	if pre_save:
		call_deferred("_show_save_errors", result)
		call_deferred("_mark_scene_as_unsaved_safe")
	else:
		_show_save_errors(result)


func _handle_save_success(pre_save: bool) -> void:
	_pre_save_retry_pending = false
	_pre_save_confirmation_pending = false
	if not pre_save:
		_mark_scene_as_unsaved_safe()


func _confirm_replace_generated_script(
	block_code_node: BlockCode,
	block_script: BlockScriptSerialization,
	ast_list,
	scene_path: String,
	force_migration: bool = false
) -> void:
	_pre_save_confirmation_pending = false
	var result: Dictionary = ScriptCoexistenceApplier.commit_editor_with_undo(
		block_code_node, block_script, ast_list, scene_path, _get_undo_redo_for_save(), true, GeneratedScriptIdentity.GENERATED_ROOT, "", force_migration
	)
	if bool(result.get("ok", false)):
		_pre_save_retry_pending = false
		_mark_scene_as_unsaved_safe()
	else:
		_pre_save_retry_pending = true
		_show_save_errors(result)


func _show_save_errors(result: Dictionary) -> void:
	var messages: Array[String] = []
	for error in result.get("errors", []):
		var message := humanize_save_error(error)
		if not message.is_empty():
			messages.append(message)
	if messages.is_empty():
		messages.append(str(result.get("error_text", "Could not save block script.")))
	var dialog = AcceptDialog.new()
	dialog.title = "FlowBlocks Save Failed"
	dialog.dialog_text = "\n".join(messages)
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)
	_popup_dialog_centered_safe(dialog)


func _migrate_legacy_script(
	block_code_node: BlockCode,
	block_script: BlockScriptSerialization,
	ast_list,
	scene_path: String,
	pre_save: bool = false
) -> void:
	var unsafe := ScriptCoexistenceMigration.detect_unsafe_state(
		block_code_node, block_script, scene_path
	)
	if not bool(unsafe.get("ok", true)):
		var result := {
			"ok": false,
			"errors": unsafe.get("errors", []),
			"error_text": str(unsafe.get("errors", [""]).front()) if unsafe.get("errors", []).size() > 0 else "Unsafe migration state.",
		}
		_handle_save_failure(result, pre_save)
		return
	var migration_result: Dictionary = ScriptCoexistenceMigration.migrate_on_save(
		block_code_node,
		block_script,
		ast_list,
		scene_path,
		_get_undo_redo_for_save(),
		false
	)
	if bool(migration_result.get("needs_confirmation", false)):
		_handle_confirmation_needed(
			block_code_node,
			block_script,
			ast_list,
			scene_path,
			str(migration_result.get("error_text", "The generated file contains manual edits. Replace it and keep a backup?")),
			true,
			pre_save
		)
		return
	if bool(migration_result.get("ok", false)):
		_handle_save_success(pre_save)
	else:
		_handle_save_failure(migration_result, pre_save)


func _save_legacy_script(block_script: BlockScriptSerialization, scene_node: Node) -> void:
	var resource_path_split = block_script.resource_path.split("::", true, 1)
	var resource_scene = resource_path_split[0]

	undo_redo.create_action("Modify %s's block code script" % _context.parent_node.name, UndoRedo.MERGE_DISABLE, _context.block_code_node)

	if resource_scene and resource_scene != scene_node.scene_file_path:
		# This resource is from another scene. Since the user is changing it
		# here, we'll make a copy for this scene rather than changing it in the
		# other scene file.
		undo_redo.add_undo_property(_context.block_code_node, "block_script", _context.block_script)
		block_script = block_script.duplicate(true)
		undo_redo.add_do_property(_context.block_code_node, "block_script", block_script)

	undo_redo.add_undo_property(block_script, "block_serialization_trees", block_script.block_serialization_trees)
	_block_canvas.rebuild_ast_list()
	_block_canvas.rebuild_block_serialization_trees()
	undo_redo.add_do_property(block_script, "block_serialization_trees", block_script.block_serialization_trees)

	var generated_script = _block_canvas.generate_script_from_current_window()
	if generated_script != block_script.generated_script:
		undo_redo.add_undo_property(block_script, "generated_script", block_script.generated_script)
		undo_redo.add_do_property(block_script, "generated_script", generated_script)

	block_script.version = Constants.CURRENT_DATA_VERSION

	undo_redo.commit_action()


func _input(event):
	if event is InputEventMouseButton:
		var mouse_event: InputEventMouseButton = event as InputEventMouseButton
		if mouse_event.button_index == MOUSE_BUTTON_LEFT:
			if mouse_event.pressed:
				# Release focus
				var focused_node := get_viewport().gui_get_focus_owner()
				if focused_node:
					focused_node.release_focus()
			else:
				_drag_manager.drag_ended()

	if event is InputEventKey:
		if Input.is_key_pressed(KEY_CTRL) and event.pressed and event.keycode == KEY_BACKSLASH:
			_collapse_button.button_pressed = not _collapse_button.button_pressed
			toggle_collapse()


func _print_generated_script():
	var script: String = _block_canvas.generate_script_from_current_window()

	print(script)
	print("Debug script! (not saved)")


func toggle_collapse():
	_collapsed = not _collapsed

	_collapse_button.icon = _icon_expand if _collapsed else _icon_collapse
	_picker.set_collapsed(_collapsed)
	_picker_split.collapsed = _collapsed


func _on_collapse_button_pressed():
	toggle_collapse()


static func attach_preflight(edited_node: Node, scene_root: Node) -> Dictionary:
	if edited_node == null or scene_root == null:
		return {"ok": false, "code": "missing_node", "message": "Select a node in a saved scene first."}
	if str(scene_root.scene_file_path).is_empty():
		return {
			"ok": false,
			"code": "unsaved_scene",
			"message": "Save the scene before adding FlowBlocks so generated files can be written next to it.",
		}
	var script = edited_node.get_script()
	if script == null:
		return {"ok": true, "code": "ok", "message": ""}
	var script_path := str(script.resource_path)
	if script_path.is_empty():
		return {
			"ok": false,
			"code": "builtin_script",
			"message": "This node uses a built-in script. Save the script to a .gd file first, then add FlowBlocks.",
		}
	if script is GDScript:
		var source := str(script.get_source_code())
		if FileAccess.file_exists(script_path):
			source = FileAccess.get_file_as_string(script_path)
		# Check the attached script itself. A separate copy of a script that has a
		# class_name fails with "hides a global script class".
		var gdscript := script as GDScript
		var previous := gdscript.source_code
		gdscript.source_code = source
		var parse_error := gdscript.reload(true)
		if parse_error != OK:
			gdscript.source_code = previous
			return {
				"ok": false,
				"code": "script_syntax_error",
				"message": "Your script %s has a syntax error. Fix the error before adding FlowBlocks." % script_path,
			}
	return {"ok": true, "code": "ok", "message": ""}


static func attach_info_message(edited_node: Node, scene_path: String) -> String:
	if edited_node == null:
		return ""
	var script = edited_node.get_script()
	if script == null:
		return ""
	var script_path := str(script.resource_path)
	if script_path.is_empty():
		return ""
	var plan: Dictionary = ScriptInheritancePlanner.plan_for_node(edited_node, null, scene_path)
	var generated_path := str(plan.get("generated_script_path", ""))
	if generated_path.is_empty():
		generated_path = GeneratedScriptIdentity.GENERATED_ROOT
	return "Your script %s stays untouched. FlowBlocks will create %s which extends it." % [
		script_path, generated_path
	]


static func attached_script_status(block_script, indicator: String = "") -> String:
	if not indicator.is_empty():
		return indicator
	if block_script == null:
		return ""
	var base_path := str(block_script.get("generated_base_script_path"))
	if base_path.is_empty():
		return ""
	return "Attached to %s" % base_path


static func humanize_save_error(error) -> String:
	if not (error is Dictionary):
		return str(error)
	var code := str(error.get("code", ""))
	var symbol := str(error.get("symbol", ""))
	if code in [
		"variable_collision",
		"method_collision",
		"hook_collision",
		"lifecycle_collision",
		"helper_collision",
	] and not symbol.is_empty():
		return "Your script already defines '%s'. Rename the block variable or method." % symbol
	return str(error.get("message", ""))


func _show_attach_message(title: String, text: String) -> void:
	if text.is_empty():
		return
	var dialog := AcceptDialog.new()
	dialog.title = title
	dialog.dialog_text = text
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)
	EditorInterface.popup_dialog_centered(dialog)


func _on_block_canvas_add_block_code():
	var edited_node: Node = EditorInterface.get_inspector().get_edited_object() as Node
	var scene_root: Node = EditorInterface.get_edited_scene_root()

	if edited_node == null or scene_root == null:
		return
	var preflight := attach_preflight(edited_node, scene_root)
	if not bool(preflight.get("ok", false)):
		_show_attach_message("Add Block Code", str(preflight.get("message", "")))
		return

	var block_code = BlockCode.new()
	block_code.name = "BlockCode"

	undo_redo.create_action("Add block code for %s" % edited_node.name, UndoRedo.MERGE_DISABLE, edited_node)

	undo_redo.add_do_method(edited_node, "add_child", block_code, true)
	undo_redo.add_do_method(self, "_select_node", block_code)
	undo_redo.add_do_property(block_code, "owner", scene_root)
	undo_redo.add_do_property(_context, "block_code_node", block_code)
	undo_redo.add_do_reference(block_code)
	undo_redo.add_undo_method(edited_node, "remove_child", block_code)
	undo_redo.add_undo_property(block_code, "owner", null)

	undo_redo.commit_action()
	var info := attach_info_message(edited_node, scene_root.scene_file_path)
	if not info.is_empty():
		_show_attach_message("Add Block Code", info)


func _select_node(node: Node):
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(node)


func _on_block_canvas_open_scene():
	var edited_node: Node = EditorInterface.get_inspector().get_edited_object() as Node

	if edited_node == null or edited_node.owner == null:
		return

	EditorInterface.open_scene_from_path(edited_node.scene_file_path)


func _on_block_canvas_replace_block_code():
	var edited_node: Node = EditorInterface.get_inspector().get_edited_object() as Node
	var scene_root: Node = EditorInterface.get_edited_scene_root()

	undo_redo.create_action("Replace block code %s" % edited_node.name, UndoRedo.MERGE_DISABLE, scene_root)

	# FIXME: When this is undone, the new state is not correctly shown in the
	#        editor due to an issue in Godot:
	#        <https://github.com/godotengine/godot/issues/45915>
	#        Ideally this should fix itself in a future version of Godot.

	undo_redo.add_do_method(scene_root, "set_editable_instance", edited_node, true)
	undo_redo.add_undo_method(scene_root, "set_editable_instance", edited_node, false)

	undo_redo.commit_action()


func _create_variable(variable: VariableDefinition):
	if _context.block_code_node == null:
		print("No script loaded to add variable to.")
		return

	var block_script: BlockScriptSerialization = _context.block_script

	undo_redo.create_action("Create variable %s in %s's block code script" % [variable.var_name, _context.parent_node.name])
	undo_redo.add_undo_property(_context.block_script, "variables", _context.block_script.variables)

	var new_variables = block_script.variables.duplicate()
	new_variables.append(variable)

	undo_redo.add_do_property(_context.block_script, "variables", new_variables)
	undo_redo.commit_action()

	_picker.reload_blocks()


func _delete_variables(variables_to_delete: Array):
	if _context.block_code_node == null:
		print("No script loaded to delete variables from.")
		return

	var block_script: BlockScriptSerialization = _context.block_script

	undo_redo.create_action("Delete variables %s in %s's block code script" % [variables_to_delete, _context.parent_node.name])
	undo_redo.add_undo_property(_context.block_script, "variables", _context.block_script.variables)

	var new_variables = block_script.variables.duplicate()
	for index in range(new_variables.size() - 1, -1, -1):
		var variable = new_variables[index]
		if variable.var_name in variables_to_delete:
			new_variables.erase(variable)

	undo_redo.add_do_property(_context.block_script, "variables", new_variables)
	undo_redo.commit_action()

	_picker.reload_blocks()
