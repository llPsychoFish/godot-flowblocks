extends GutTest

const Preflight = preload("res://addons/block_code/script_adoption/script_adoption_preflight.gd")
const Selection = preload("res://addons/block_code/script_adoption/script_adoption_selection.gd")
const AdoptionDialog = preload("res://addons/block_code/ui/script_adoption_dialog.gd")
const BlockCode = preload("res://addons/block_code/block_code_node/block_code.gd")
const BlockScriptSerialization = preload("res://addons/block_code/serialization/block_script_serialization.gd")

const SCENE_PATH := "res://tests/phase4ea2_scene.tscn"
const USER_ROOT := "user://phase4ea2_selection/"


func before_each() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(USER_ROOT))


func after_each() -> void:
	_remove_user_root()


func _remove_user_root() -> void:
	var absolute := ProjectSettings.globalize_path(USER_ROOT)
	if not DirAccess.dir_exists_absolute(absolute):
		return
	var dir := DirAccess.open(USER_ROOT)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			DirAccess.remove_absolute(ProjectSettings.globalize_path(USER_ROOT + entry))
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(absolute)


func _item(code: String, message: String, severity: String = "error") -> Dictionary:
	return {"code": code, "message": message, "severity": severity}


func _function_entry(
	name: String,
	classification: String,
	reasons: Array = [],
	warnings: Array = [],
	kind: String = "lifecycle",
) -> Dictionary:
	return {
		"name": name,
		"kind": kind,
		"classification": classification,
		"reasons": reasons,
		"warnings": warnings,
		"dispatch": {
			"defined_on_developer_script": true,
			"parent_defines_same_name": false,
			"existing_generated_wrapper": false,
			"has_super_call": false,
			"super_calls": [],
		},
		"conversion": {"ok": true, "coverage_complete": true, "raw_code_node_count": 0},
	}


func _sample_preflight() -> Dictionary:
	var functions := [
		_function_entry("_ready", Preflight.CLASS_ELIGIBLE),
		_function_entry(
			"_physics_process",
			Preflight.CLASS_REVIEW_REQUIRED,
			[_item("explicit_super_call", "The lifecycle function calls super.")]
		),
		_function_entry(
			"_process",
			Preflight.CLASS_BLOCKED,
			[_item("unsupported_statements_require_review", "Unsupported statements need review.")]
		),
		_function_entry(
			"_helper",
			Preflight.CLASS_PRESERVED,
			[_item("custom_function_not_adopted", "Custom functions stay in the base script.")],
			[],
			"custom"
		),
	]
	return {
		"ok": true,
		"read_only": true,
		"status": Preflight.STATUS_REVIEW_REQUIRED,
		"message": "Adoption requires review before any changes can be applied.",
		"error_code": "",
		"error_text": "",
		"errors": [],
		"warnings": [
			_item(
				"reference_scan_limitations",
				"External reference scan is not exhaustive: UID-only references (uid://) are not detected.",
				"warning"
			)
		],
		"blockers": [],
		"review_items": [
			_item("tool_script_requires_review", "The script uses @tool. Copying tool-script behavior needs review.")
		],
		"script": {"path": "res://example/player.gd", "extends": "CharacterBody2D"},
		"inheritance": {"mode_name": "VISUAL_ON_TOP"},
		"analysis": {"parse_ok": true, "coverage_complete": true},
		"functions": functions,
		"function_counts": {
			"total": 4,
			"eligible": 1,
			"preserved": 1,
			"review_required": 1,
			"blocked": 1,
		},
		"declarations": [],
		"script_features": [],
		"references": [],
		"reference_scan": {
			"performed": true,
			"complete": false,
			"scope": "res://",
			"reference_count": 0,
			"limitations": [
				"Reference scan covers project text files under res:// up to 1 MB.",
				"UID-only references (uid://) are not detected. Check them before copying or rewriting scripts.",
			],
		},
		"lifecycle_dispatch": {},
		"proposed_changes": {
			"applied": false,
			"strategy": "copy_on_adopt",
			"original_script": "res://example/player.gd",
			"would_adopt": ["_ready"],
			"would_preserve": ["_helper"],
			"would_require_review": ["_physics_process"],
			"would_be_blocked": ["_process"],
			"actions": [],
		},
	}


func _make_selection(preflight_result: Dictionary):
	var selection = Selection.new()
	selection.setup(preflight_result)
	return selection


func _snapshot_dialog_state(dialog) -> Dictionary:
	return {
		"confirmed": bool(dialog.get_report().get("confirmed", false)),
		"selected": dialog.get_report().get("selected_functions", []).duplicate(),
		"adoption": dialog.get_adoption_text(),
		"report_text": dialog.get_report_text(),
	}


func test_eligible_functions_are_selectable_by_default_but_not_selected() -> void:
	var selection = _make_selection(_sample_preflight())
	assert_true(selection.has_function("_ready"))
	assert_eq(selection.get_functions().size(), 4)
	var ready: Dictionary = selection.get_function("_ready")
	assert_true(ready["selectable_by_default"])
	assert_true(ready["selectable"])
	assert_false(ready["selected"])
	assert_false(selection.can_select("_helper"))
	assert_false(selection.can_select("_process"))
	assert_false(selection.can_select("_physics_process"))
	assert_true(selection.get_selected_names().is_empty())
	assert_false(selection.can_confirm())

	var result: Dictionary = selection.select_function("_ready", true)
	assert_true(result["ok"])
	assert_eq(selection.get_selected_names(), ["_ready"])
	assert_true(selection.can_confirm())
	result = selection.select_function("_ready", false)
	assert_true(result["ok"])
	assert_true(selection.get_selected_names().is_empty())
	assert_false(selection.can_confirm())


func test_review_required_needs_explicit_acknowledgement() -> void:
	var selection = _make_selection(_sample_preflight())
	var result: Dictionary = selection.select_function("_physics_process", true)
	assert_false(result["ok"])
	assert_eq(result["error_code"], "review_not_acknowledged")
	assert_true(selection.get_selected_names().is_empty())

	result = selection.select_function("_ready", true)
	assert_true(result["ok"])
	result = selection.select_function("_physics_process", true)
	assert_false(result["ok"])
	assert_eq(result["error_code"], "review_not_acknowledged")
	assert_eq(selection.get_selected_names(), ["_ready"])

	result = selection.acknowledge_review("_physics_process", true)
	assert_true(result["ok"])
	assert_true(result["review_acknowledged"])
	assert_true(result["selectable"])
	assert_true(selection.can_select("_physics_process"))
	assert_eq(selection.get_selected_names(), ["_ready"])

	result = selection.select_function("_physics_process", true)
	assert_true(result["ok"])
	assert_eq(selection.get_selected_names(), ["_ready", "_physics_process"])

	result = selection.acknowledge_review("_physics_process", false)
	assert_true(result["ok"])
	assert_false(selection.can_select("_physics_process"))
	assert_eq(selection.get_selected_names(), ["_ready"])
	result = selection.select_function("_physics_process", true)
	assert_false(result["ok"])
	assert_eq(result["error_code"], "review_not_acknowledged")

	result = selection.acknowledge_review("_ready", true)
	assert_false(result["ok"])
	assert_eq(result["error_code"], "review_not_required")


func test_blocked_and_preserved_functions_remain_unselectable() -> void:
	var selection = _make_selection(_sample_preflight())
	var blocked_result: Dictionary = selection.select_function("_process", true)
	assert_false(blocked_result["ok"])
	assert_eq(blocked_result["error_code"], "function_blocked")
	assert_false(selection.can_select("_process"))
	var preserved_result: Dictionary = selection.select_function("_helper", true)
	assert_false(preserved_result["ok"])
	assert_eq(preserved_result["error_code"], "function_not_selectable")
	var missing_result: Dictionary = selection.select_function("_missing", true)
	assert_false(missing_result["ok"])
	assert_eq(missing_result["error_code"], "unknown_function")
	assert_true(selection.get_selected_names().is_empty())


func test_confirmation_requires_selection_and_produces_read_only_report() -> void:
	var selection = _make_selection(_sample_preflight())
	var empty_result: Dictionary = selection.confirm_selection()
	assert_false(empty_result["ok"])
	assert_eq(empty_result["error_code"], "no_selection")
	assert_false(selection.build_report()["confirmed"])

	selection.select_function("_ready", true)
	selection.acknowledge_review("_physics_process", true)
	selection.select_function("_physics_process", true)
	var confirm_result: Dictionary = selection.confirm_selection()
	assert_true(confirm_result["ok"])
	assert_eq(confirm_result["error_code"], "")
	var report: Dictionary = confirm_result["report"]
	assert_true(report["read_only"])
	assert_true(report["confirmed"])
	assert_eq(report["stage"], Selection.REPORT_STAGE_SELECTION_CONFIRMED)
	assert_false(report["adoption_applied"])
	assert_eq(report["adoption_status"], Selection.ADOPTION_STATUS_NOT_APPLIED)
	assert_eq(report["selected_functions"], ["_ready", "_physics_process"])
	assert_eq(report["review_acknowledged_functions"], ["_physics_process"])
	assert_eq(report["blocked_functions"], ["_process"])
	assert_eq(report["preserved_functions"], ["_helper"])
	assert_true(report["can_confirm"])
	assert_eq(report["preflight_status"], Preflight.STATUS_REVIEW_REQUIRED)
	assert_eq(report["original_script"], "res://example/player.gd")
	var risk_codes: Array = []
	for risk in report["risks"]:
		risk_codes.append(str(risk.get("code", "")))
	assert_true(risk_codes.has("tool_script_requires_review"))
	assert_true(risk_codes.has("reference_scan_limitations"))
	var limitations_text := " ".join(report["limitations"])
	assert_string_contains(limitations_text, "uid://")

	# Changing the selection resets confirmation; no adoption state exists.
	selection.select_function("_ready", false)
	assert_false(selection.build_report()["confirmed"])
	assert_eq(selection.build_report()["stage"], Selection.REPORT_STAGE_SELECTION)
	assert_false(selection.build_report()["adoption_applied"])


func test_error_preflight_has_no_selectable_or_confirmable_session() -> void:
	var preflight_result := {
		"ok": false,
		"read_only": true,
		"status": Preflight.STATUS_ERROR,
		"message": "The existing script could not be read.",
		"errors": [_item("script_read_failed", "The existing script could not be read.")],
		"blockers": [_item("script_read_failed", "The existing script could not be read.")],
		"warnings": [],
		"review_items": [],
		"functions": [],
	}
	var selection = _make_selection(preflight_result)
	assert_true(selection.get_functions().is_empty())
	assert_false(selection.can_confirm())
	var confirm_result: Dictionary = selection.confirm_selection()
	assert_false(confirm_result["ok"])
	assert_eq(confirm_result["error_code"], "preflight_unavailable")
	var report: Dictionary = confirm_result["report"]
	assert_false(report["ok"])
	assert_true(report["read_only"])
	assert_false(report["adoption_applied"])
	assert_true(report["limitations"].size() > 0)

	var dialog = AdoptionDialog.new()
	dialog.setup(preflight_result)
	var no_functions_note = dialog.find_child("NoFunctionsNote", true, false)
	assert_not_null(no_functions_note)
	assert_string_contains(no_functions_note.text, "No functions are available for selection")
	assert_true(dialog.get_confirm_button().disabled)
	dialog.free()


func test_dialog_exposes_three_stages_and_requires_review_before_selection() -> void:
	var preflight_result := _sample_preflight()
	var preflight_snapshot := JSON.stringify(preflight_result)
	var dialog = AdoptionDialog.new()
	dialog.setup(preflight_result)

	var analysis_text: String = dialog.get_analysis_text()
	assert_string_contains(analysis_text, "Preflight status: review_required")
	assert_string_contains(analysis_text, "res://example/player.gd")
	assert_string_contains(analysis_text, "Functions: 4 total")
	var risks_text: String = dialog.get_risks_text()
	assert_string_contains(risks_text, "Copy-on-adopt")
	assert_string_contains(risks_text, "tool_script_requires_review")
	assert_string_contains(risks_text, "uid://")
	assert_string_contains(dialog.get_adoption_text(), "not started")
	assert_false(dialog.is_adoption_applied())
	assert_true(dialog.get_confirm_button().disabled)

	var ready_select: CheckBox = dialog.get_function_select_checkbox("_ready")
	var physics_select: CheckBox = dialog.get_function_select_checkbox("_physics_process")
	var process_select: CheckBox = dialog.get_function_select_checkbox("_process")
	var helper_select: CheckBox = dialog.get_function_select_checkbox("_helper")
	assert_not_null(ready_select)
	assert_not_null(physics_select)
	assert_not_null(process_select)
	assert_not_null(helper_select)
	assert_false(ready_select.disabled)
	assert_true(physics_select.disabled)
	assert_true(process_select.disabled)
	assert_true(helper_select.disabled)
	assert_false(ready_select.button_pressed)
	assert_false(physics_select.button_pressed)
	assert_null(dialog.get_review_ack_checkbox("_ready"))
	var physics_review: CheckBox = dialog.get_review_ack_checkbox("_physics_process")
	assert_not_null(physics_review)
	assert_false(physics_review.button_pressed)
	assert_null(dialog.get_review_ack_checkbox("_process"))

	physics_review.button_pressed = true
	assert_false(physics_select.disabled)
	assert_false(physics_select.button_pressed)
	assert_true(dialog.get_confirm_button().disabled)

	ready_select.button_pressed = true
	assert_true(dialog.get_confirm_button().disabled == false)
	physics_select.button_pressed = true
	assert_true(dialog.get_confirm_button().disabled == false)
	assert_true(dialog.get_report()["selected_functions"].has("_ready"))
	assert_true(dialog.get_report()["selected_functions"].has("_physics_process"))
	assert_false(dialog.is_adoption_applied())
	assert_eq(dialog.get_report()["adoption_status"], Selection.ADOPTION_STATUS_NOT_APPLIED)

	physics_review.button_pressed = false
	assert_true(physics_select.disabled)
	assert_false(physics_select.button_pressed)
	assert_false(dialog.get_report()["selected_functions"].has("_physics_process"))
	assert_eq(dialog.get_report()["selected_functions"], ["_ready"])

	var emitted_reports: Array = []
	dialog.selection_confirmed.connect(func(report: Dictionary): emitted_reports.append(report))
	dialog.get_confirm_button().pressed.emit()
	assert_eq(emitted_reports.size(), 1)
	assert_true(dialog.get_report()["confirmed"])
	assert_string_contains(dialog.get_adoption_text(), "Selection confirmed")
	assert_string_contains(dialog.get_adoption_text(), "NOT applied")
	assert_string_contains(dialog.get_report_text(), "Adoption applied: no")
	assert_false(dialog.is_adoption_applied())
	assert_eq(JSON.stringify(preflight_result), preflight_snapshot)

	# Deselecting after confirmation resets confirmation and never applies adoption.
	ready_select.button_pressed = false
	assert_false(dialog.get_report()["confirmed"])
	assert_string_contains(dialog.get_adoption_text(), "not started")
	assert_false(dialog.is_adoption_applied())
	assert_true(dialog.get_confirm_button().disabled)
	dialog.free()


func test_dialog_confirm_without_selection_is_rejected() -> void:
	var dialog = AdoptionDialog.new()
	dialog.setup(_sample_preflight())
	var result: Dictionary = dialog._on_confirm_selection_pressed()
	assert_false(result["ok"])
	assert_eq(result["error_code"], "no_selection")
	assert_false(dialog.get_report()["confirmed"])
	assert_false(dialog.is_adoption_applied())
	assert_string_contains(dialog.get_report_text(), "Select at least one")
	dialog.free()


func test_dialog_reopen_resets_selection_and_confirmation() -> void:
	var dialog = AdoptionDialog.new()
	dialog.setup(_sample_preflight())
	dialog.get_function_select_checkbox("_ready").button_pressed = true
	dialog.get_review_ack_checkbox("_physics_process").button_pressed = true
	dialog.get_function_select_checkbox("_physics_process").button_pressed = true
	dialog.get_confirm_button().pressed.emit()
	assert_true(dialog.get_report()["confirmed"])
	assert_eq(dialog.get_report()["selected_functions"], ["_ready", "_physics_process"])
	dialog.hide()

	dialog.setup(_sample_preflight())
	assert_false(dialog.get_report()["confirmed"])
	assert_true(dialog.get_report()["selected_functions"].is_empty())
	assert_true(dialog.get_confirm_button().disabled)
	assert_string_contains(dialog.get_adoption_text(), "not started")
	assert_false(dialog.is_adoption_applied())
	var fresh_ready: CheckBox = dialog.get_function_select_checkbox("_ready")
	var fresh_physics: CheckBox = dialog.get_function_select_checkbox("_physics_process")
	var fresh_review: CheckBox = dialog.get_review_ack_checkbox("_physics_process")
	assert_not_null(fresh_ready)
	assert_false(fresh_ready.button_pressed)
	assert_not_null(fresh_physics)
	assert_false(fresh_physics.button_pressed)
	assert_true(fresh_physics.disabled)
	assert_not_null(fresh_review)
	assert_false(fresh_review.button_pressed)

	# Reopening with a different result must not keep old rows or selections.
	dialog.setup({
		"ok": false,
		"read_only": true,
		"status": Preflight.STATUS_ERROR,
		"message": "The existing script could not be read.",
		"errors": [],
		"blockers": [],
		"warnings": [],
		"review_items": [],
		"functions": [],
	})
	assert_null(dialog.get_function_select_checkbox("_ready"))
	assert_null(dialog.get_function_select_checkbox("_physics_process"))
	assert_true(dialog.get_confirm_button().disabled)
	assert_true(dialog.get_report()["selected_functions"].is_empty())
	assert_false(dialog.is_adoption_applied())
	dialog.free()


func test_real_preflight_selection_and_dialog_are_read_only() -> void:
	var script_path := USER_ROOT + "player.gd"
	var source := (
		"@tool\n"
		+ "extends CharacterBody2D\n\n"
		+ "func _physics_process(delta):\n"
		+ "\tmove_and_slide()\n"
	)
	var file := FileAccess.open(script_path, FileAccess.WRITE)
	assert_not_null(file)
	file.store_string(source)
	file.close()
	var script = ResourceLoader.load(script_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_not_null(script)
	var root := Node.new()
	root.name = "Root"
	var target := CharacterBody2D.new()
	target.name = "Player"
	root.add_child(target)
	target.owner = root
	target.set_script(script)
	var block_script := BlockScriptSerialization.new("CharacterBody2D", [], [], "", 1)
	var block_code = BlockCode.new()
	target.add_child(block_code)
	block_code.block_script = block_script
	var preflight_result: Dictionary = Preflight.analyze(block_code, SCENE_PATH)
	assert_true(preflight_result["ok"])
	assert_eq(preflight_result["status"], Preflight.STATUS_REVIEW_REQUIRED)
	assert_true(preflight_result["reference_scan"]["performed"] == false)
	var limitations_text := " ".join(preflight_result["reference_scan"]["limitations"])
	assert_string_contains(limitations_text, "uid://")
	var warning_codes: Array = []
	for warning in preflight_result["warnings"]:
		warning_codes.append(str(warning.get("code", "")))
	assert_true(warning_codes.has("reference_scan_limitations"))

	var selection = _make_selection(preflight_result)
	assert_true(selection.can_select("_physics_process"))
	assert_true(selection.select_function("_physics_process", true)["ok"])
	var report: Dictionary = selection.build_report()
	assert_eq(report["selected_functions"], ["_physics_process"])
	assert_false(report["adoption_applied"])
	assert_string_contains(" ".join(report["limitations"]), "uid://")

	var dialog = AdoptionDialog.new()
	dialog.setup(preflight_result)
	var select_check: CheckBox = dialog.get_function_select_checkbox("_physics_process")
	assert_false(select_check.disabled)
	select_check.button_pressed = true
	assert_true(dialog.get_confirm_button().disabled == false)
	dialog.get_confirm_button().pressed.emit()
	assert_false(dialog.is_adoption_applied())
	assert_true(dialog.get_report()["confirmed"])
	assert_eq(FileAccess.get_file_as_string(script_path), source)
	assert_eq(block_script.generated_script, "")
	assert_eq(block_script.generated_script_path, "")
	assert_eq(target.get_script(), script)
	assert_eq(target.get_child_count(), 1)
	dialog.free()
	root.free()


class AdoptionPanelProbe:
	extends "res://addons/block_code/ui/main_panel.gd"
	var editable_override: bool = false

	func _is_adoption_entry_available() -> bool:
		return _context.block_code_node != null and editable_override


func test_main_panel_exposes_review_adoption_entry_point() -> void:
	var scene_text := FileAccess.get_file_as_string(
		"res://addons/block_code/ui/main_panel.tscn"
	)
	assert_string_contains(scene_text, 'name="ReviewAdoptionButton"')
	assert_string_contains(scene_text, 'text = "Review Script Adoption"')
	assert_string_contains(
		scene_text,
		'method="_on_review_adoption_button_pressed"'
	)
	var panel_script = load("res://addons/block_code/ui/main_panel.gd")
	assert_not_null(panel_script)
	var panel = panel_script.new()
	assert_true(panel.has_method("_on_review_adoption_button_pressed"))
	assert_true(panel.has_method("_show_adoption_report"))
	assert_true(panel.has_method("_update_adoption_button_state"))
	assert_true(panel.has_method("_is_adoption_entry_available"))
	panel.free()


func test_adoption_button_state_respects_editability() -> void:
	var panel = AdoptionPanelProbe.new()
	var button := Button.new()
	var delete_button := Button.new()
	var context := BlockEditorContext.new()
	panel._context = context
	panel._review_adoption_button = button
	panel._delete_node_button = delete_button
	panel._on_context_changed()
	assert_true(button.disabled)
	context.block_code_node = BlockCode.new()
	panel.editable_override = false
	panel._update_adoption_button_state()
	assert_true(button.disabled, "A non-editable BlockCode must keep the adoption button disabled.")
	panel.editable_override = true
	panel._update_adoption_button_state()
	assert_false(button.disabled, "An editable BlockCode must enable the adoption button.")


func test_adoption_button_hidden_unless_experimental_setting_enabled() -> void:
	var panel = AdoptionPanelProbe.new()
	var button := Button.new()
	panel._context = BlockEditorContext.new()
	panel._review_adoption_button = button
	var had_setting := ProjectSettings.has_setting("flowblocks/experimental")
	var previous = ProjectSettings.get_setting("flowblocks/experimental", false)
	ProjectSettings.set_setting("flowblocks/experimental", false)
	panel._update_adoption_button_state()
	assert_false(button.visible, "The adoption button must be hidden by default.")
	ProjectSettings.set_setting("flowblocks/experimental", true)
	panel._update_adoption_button_state()
	assert_true(button.visible, "The adoption button must show when flowblocks/experimental is true.")
	if had_setting:
		ProjectSettings.set_setting("flowblocks/experimental", previous)
	else:
		ProjectSettings.set_setting("flowblocks/experimental", false)
