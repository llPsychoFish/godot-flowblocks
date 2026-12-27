extends GutTest

const BlockScriptSerialization = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const BlockCode = preload("res://addons/block_code/block_code_node/block_code.gd")
const ScriptInheritancePlanner = preload("res://addons/block_code/script_coexistence/script_inheritance_planner.gd")
const ScriptCoexistenceApplier = preload("res://addons/block_code/script_coexistence/script_coexistence_applier.gd")
const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const ScriptSyncChangeDetector = preload("res://addons/block_code/script_sync/script_sync_change_detector.gd")
const ScriptSyncCompare = preload("res://addons/block_code/script_sync/script_sync_compare.gd")
const ScriptSyncWorkflow = preload("res://addons/block_code/script_sync/script_sync_workflow.gd")
const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const BlocksCatalog = preload("res://addons/block_code/code_generation/blocks_catalog.gd")
const Types = preload("res://addons/block_code/types/types.gd")

const GENERATED_PATH := "user://phase4e4_saved_generated.gd"
const SCENE_PATH := "res://tests/phase4e4_scene.tscn"


func _entry_definition(name: StringName, code_template: String) -> BlockDefinition:
	var definition := BlockDefinition.new()
	definition.name = name
	definition.type = Types.BlockType.ENTRY
	definition.code_template = code_template
	return definition


func _statement_definition(name: StringName, code_template: String) -> BlockDefinition:
	var definition := BlockDefinition.new()
	definition.name = name
	definition.type = Types.BlockType.STATEMENT
	definition.code_template = code_template
	return definition


func _visual_ast_list(
	text: String,
	custom_text: String = "",
	with_legacy_block: bool = false,
	with_current_switch_block: bool = false,
) -> ASTList:
	var print_def := _statement_definition(&"print", "print({text})")
	var ast := BlockAST.new()
	ast.root = BlockAST.ASTNode.new()
	ast.root.data = _entry_definition(&"ready", "func _ready():")
	if with_legacy_block or with_current_switch_block:
		var switch_node := BlockAST.ASTNode.new()
		switch_node.data = BlocksCatalog.get_block(&"switch_scene")
		switch_node.arguments = {"file_path": "res://next.tscn"}
		ast.root.children.append(switch_node)
	var print_node := BlockAST.ASTNode.new()
	print_node.data = print_def
	print_node.arguments = {"text": text}
	ast.root.children.append(print_node)
	var ast_list := ASTList.new()
	ast_list.append(ast, Vector2.ZERO)
	if not custom_text.is_empty():
		var custom_ast := BlockAST.new()
		custom_ast.root = BlockAST.ASTNode.new()
		custom_ast.root.data = _entry_definition(&"define_method", "func {method_name}():")
		custom_ast.root.arguments = {"method_name": "custom_action"}
		var custom_print := BlockAST.ASTNode.new()
		custom_print.data = print_def
		custom_print.arguments = {"text": custom_text}
		custom_ast.root.children.append(custom_print)
		ast_list.append(custom_ast, Vector2.ZERO)
	return ast_list


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	assert_not_null(file)
	file.store_string(text)
	file.close()


func _clean_generated_file() -> void:
	if FileAccess.file_exists(GENERATED_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(GENERATED_PATH))


func _make_fixture(
	saved_source_override: String = "",
	visual_after_baseline: String = "",
	with_custom_method: bool = false,
	custom_after_baseline: String = "",
	with_legacy_block: bool = false,
	with_current_switch_block: bool = false,
) -> Dictionary:
	_clean_generated_file()
	if with_legacy_block or with_current_switch_block:
		BlocksCatalog.setup()
	var target := Node2D.new()
	var block_script := BlockScriptSerialization.new("Node2D", [], [], "", 1)
	var initial_custom := "Custom Visual" if with_custom_method else ""
	block_script.update_from_ast_list(
		_visual_ast_list("Visual", initial_custom, with_legacy_block, with_current_switch_block)
	)
	block_script.generated_script_path = GENERATED_PATH
	var block_code = BlockCode.new()
	target.add_child(block_code)
	block_code.block_script = block_script

	var plan: Dictionary = ScriptInheritancePlanner.plan_for_node(
		target, block_script, SCENE_PATH
	)
	assert_true(plan["ok"], str(plan.get("errors", [])))
	var ast_list = block_script.generate_ast_list()
	var context = ScriptCoexistenceApplier.build_generation_context(
		target, block_script, plan, ast_list
	)
	var visual = ScriptSyncCompare.generate_visual_source(block_script, context, ast_list)
	assert_true(visual["ok"], str(visual.get("errors", [])))
	var baseline_source := str(visual["source"])
	if with_legacy_block:
		var parsed_baseline := Identity.parse_header(baseline_source)
		var clean_body := str(parsed_baseline.get("body", ""))
		var legacy_body := clean_body.replace(
			"\tget_tree().change_scene_to_file('res://next.tscn')\n",
			"\tget_tree().change_scene_to_file('res://next.tscn')\n\n"
		)
		assert_ne(legacy_body, clean_body)
		baseline_source = Identity.make_source(
			legacy_body, str(parsed_baseline.get("source_id", ""))
		)
	block_script.generated_script = baseline_source
	var parsed := Identity.parse_header(baseline_source)
	block_script.generated_script_body_hash = str(parsed["body_hash"])
	var managed_names: Array = ["custom_action"] if with_custom_method else []
	block_script.managed_function_baselines = ScriptSyncChangeDetector.extract_baselines(
		baseline_source, managed_names, ["_ready_blocks"]
	)

	if not visual_after_baseline.is_empty() or not custom_after_baseline.is_empty():
		var visual_text := visual_after_baseline if not visual_after_baseline.is_empty() else "Visual"
		var custom_text := custom_after_baseline if not custom_after_baseline.is_empty() else initial_custom
		block_script.update_from_ast_list(
			_visual_ast_list(visual_text, custom_text, with_legacy_block, with_current_switch_block)
		)

	var saved_source := saved_source_override
	if saved_source.is_empty():
		saved_source = baseline_source
	_write_text(GENERATED_PATH, saved_source)
	return {
		"target": target,
		"block_code": block_code,
		"block_script": block_script,
		"saved_source": saved_source,
		"baseline_source": baseline_source,
	}


func _free_fixture(fixture: Dictionary) -> void:
	_clean_generated_file()
	var target: Node = fixture.get("target")
	if target != null:
		target.free()


func test_prepare_sync_no_changes() -> void:
	var fixture := _make_fixture()
	var result: Dictionary = ScriptSyncWorkflow.prepare_sync(
		fixture["block_code"], SCENE_PATH
	)
	assert_true(result["ok"], str(result.get("errors", [])))
	assert_eq(result["status"], ScriptSyncWorkflow.STATUS_NO_CHANGES)
	assert_eq(result["source_origin"], "file")
	assert_eq(result["source_path"], GENERATED_PATH)
	assert_eq(
		result["comparison"]["functions"]["_ready_blocks"]["classification"],
		ScriptSyncCompare.CLASS_UNCHANGED
	)
	_free_fixture(fixture)


func test_prepare_sync_ready_for_import_is_read_only() -> void:
	var fixture := _make_fixture()
	var baseline_source := str(fixture["baseline_source"])
	var script_source := baseline_source.replace("print('Visual')", "print('Script')")
	assert_ne(script_source, baseline_source)
	_write_text(GENERATED_PATH, script_source)

	var block_script: BlockScriptSerialization = fixture["block_script"]
	var target: Node = fixture["target"]
	var saved_generated_script := block_script.generated_script
	var saved_baselines_size := block_script.managed_function_baselines.size()
	var saved_baseline_source := block_script.managed_function_baselines[0].source
	var saved_tree_id := block_script.block_serialization_trees[0].get_instance_id()
	var saved_target_script = target.get_script()
	var saved_file_source := FileAccess.get_file_as_string(GENERATED_PATH)

	var result: Dictionary = ScriptSyncWorkflow.prepare_sync(
		fixture["block_code"], SCENE_PATH
	)
	assert_true(result["ok"], str(result.get("errors", [])))
	assert_eq(result["status"], ScriptSyncWorkflow.STATUS_READY_FOR_IMPORT)
	assert_eq(result["source"], script_source)
	assert_eq(
		result["comparison"]["functions"]["_ready_blocks"]["classification"],
		ScriptSyncCompare.CLASS_SCRIPT_ONLY_CHANGED
	)

	# Preparation never applies an import or changes persistent state.
	assert_eq(block_script.generated_script, saved_generated_script)
	assert_eq(block_script.managed_function_baselines.size(), saved_baselines_size)
	assert_eq(block_script.managed_function_baselines[0].source, saved_baseline_source)
	assert_eq(
		block_script.block_serialization_trees[0].get_instance_id(),
		saved_tree_id
	)
	assert_eq(target.get_script(), saved_target_script)
	assert_eq(FileAccess.get_file_as_string(GENERATED_PATH), saved_file_source)
	_free_fixture(fixture)


func test_prepare_sync_conflict_requires_review() -> void:
	var fixture := _make_fixture("", "Visual Changed")
	var baseline_source := str(fixture["baseline_source"])
	var script_source := baseline_source.replace("print('Visual')", "print('Script')")
	_write_text(GENERATED_PATH, script_source)
	var result: Dictionary = ScriptSyncWorkflow.prepare_sync(
		fixture["block_code"], SCENE_PATH
	)
	assert_true(result["ok"], str(result.get("errors", [])))
	assert_eq(result["status"], ScriptSyncWorkflow.STATUS_REQUIRES_REVIEW)
	assert_eq(
		result["comparison"]["functions"]["_ready_blocks"]["classification"],
		ScriptSyncCompare.CLASS_CONFLICT
	)
	assert_true(result["comparison"]["summary"]["has_conflicts"])
	_free_fixture(fixture)


func test_prepare_sync_visual_only_changes() -> void:
	var fixture := _make_fixture("", "Visual Changed")
	var result: Dictionary = ScriptSyncWorkflow.prepare_sync(
		fixture["block_code"], SCENE_PATH
	)
	assert_true(result["ok"], str(result.get("errors", [])))
	assert_eq(result["status"], ScriptSyncWorkflow.STATUS_VISUAL_ONLY_CHANGES)
	assert_eq(
		result["comparison"]["functions"]["_ready_blocks"]["classification"],
		ScriptSyncCompare.CLASS_VISUAL_ONLY_CHANGED
	)
	_free_fixture(fixture)


func test_prepare_sync_already_aligned_when_both_sides_changed_equally() -> void:
	var fixture := _make_fixture("", "Same Change")
	var baseline_source := str(fixture["baseline_source"])
	var aligned_source := baseline_source.replace("print('Visual')", "print('Same Change')")
	_write_text(GENERATED_PATH, aligned_source)
	var result: Dictionary = ScriptSyncWorkflow.prepare_sync(
		fixture["block_code"], SCENE_PATH
	)
	assert_true(result["ok"], str(result.get("errors", [])))
	assert_eq(result["status"], ScriptSyncWorkflow.STATUS_ALREADY_ALIGNED)
	assert_eq(
		result["comparison"]["functions"]["_ready_blocks"]["classification"],
		ScriptSyncCompare.CLASS_CONVERGED
	)
	_free_fixture(fixture)


func test_prepare_sync_mixed_ready_and_conflict_requires_review() -> void:
	var fixture := _make_fixture("", "", true, "Custom Block Changed")
	var baseline_source := str(fixture["baseline_source"])
	var script_source := baseline_source.replace(
		"print('Visual')", "print('Script')"
	).replace(
		"print('Custom Visual')", "print('Custom Script Changed')"
	)
	assert_ne(script_source, baseline_source)
	_write_text(GENERATED_PATH, script_source)
	var result: Dictionary = ScriptSyncWorkflow.prepare_sync(
		fixture["block_code"], SCENE_PATH
	)
	assert_true(result["ok"], str(result.get("errors", [])))
	var functions: Dictionary = result["comparison"]["functions"]
	assert_eq(functions.size(), 2)
	assert_eq(functions["_ready_blocks"]["classification"], ScriptSyncCompare.CLASS_SCRIPT_ONLY_CHANGED)
	assert_eq(functions["custom_action"]["classification"], ScriptSyncCompare.CLASS_CONFLICT)
	assert_eq(result["status"], ScriptSyncWorkflow.STATUS_REQUIRES_REVIEW)
	assert_true(result["comparison"]["summary"]["has_conflicts"])
	_free_fixture(fixture)


func test_prepare_sync_legacy_generated_blank_line_is_not_a_conflict() -> void:
	var fixture := _make_fixture("", "", false, "", true)
	var result: Dictionary = ScriptSyncWorkflow.prepare_sync(
		fixture["block_code"], SCENE_PATH
	)
	assert_true(result["ok"], str(result.get("errors", [])))
	assert_eq(result["status"], ScriptSyncWorkflow.STATUS_NO_CHANGES)
	var entry: Dictionary = result["comparison"]["functions"]["_ready_blocks"]
	assert_eq(entry["classification"], ScriptSyncCompare.CLASS_UNCHANGED)
	var diagnostic_codes: Array = []
	for diagnostic in entry["diagnostics"]:
		diagnostic_codes.append(str(diagnostic.get("code", "")))
	assert_false(diagnostic_codes.has("baseline_stale"), str(diagnostic_codes))

	var preview: Dictionary = ScriptSyncWorkflow.apply_sync(
		fixture["block_code"], SCENE_PATH, {"managed_root": "user://"}
	)
	assert_true(preview.get("ok", false), str(preview.get("errors", [])))
	assert_ne(str(preview.get("error_code", "")), "visual_changes_pending")
	_free_fixture(fixture)


func test_prepare_sync_legacy_generated_script_still_detects_hand_edit() -> void:
	var fixture := _make_fixture("", "", false, "", true)
	var saved_source := str(fixture["saved_source"])
	var edited := saved_source.replace("print('Visual')", "print('Hand Edit')")
	assert_ne(edited, saved_source)
	_write_text(GENERATED_PATH, edited)
	var result: Dictionary = ScriptSyncWorkflow.prepare_sync(
		fixture["block_code"], SCENE_PATH
	)
	assert_true(result["ok"], str(result.get("errors", [])))
	assert_eq(result["status"], ScriptSyncWorkflow.STATUS_READY_FOR_IMPORT)
	assert_eq(
		result["comparison"]["functions"]["_ready_blocks"]["classification"],
		ScriptSyncCompare.CLASS_SCRIPT_ONLY_CHANGED
	)
	_free_fixture(fixture)


func test_prepare_sync_current_generated_script_added_blank_is_hand_edit() -> void:
	var fixture := _make_fixture("", "", false, "", false, true)
	var saved_source := str(fixture["saved_source"])
	var switch_line := "\tget_tree().change_scene_to_file('res://next.tscn')\n"
	assert_string_contains(saved_source, switch_line + "\tprint('Visual')")
	var edited := saved_source.replace(switch_line, switch_line + "\n")
	assert_ne(edited, saved_source)
	_write_text(GENERATED_PATH, edited)
	var result: Dictionary = ScriptSyncWorkflow.prepare_sync(
		fixture["block_code"], SCENE_PATH
	)
	assert_true(result["ok"], str(result.get("errors", [])))
	assert_eq(result["status"], ScriptSyncWorkflow.STATUS_READY_FOR_IMPORT)
	assert_eq(
		result["comparison"]["functions"]["_ready_blocks"]["classification"],
		ScriptSyncCompare.CLASS_SCRIPT_ONLY_CHANGED
	)
	_free_fixture(fixture)


func test_prepare_sync_missing_or_invalid_generated_file_returns_error() -> void:
	var fixture := _make_fixture()
	var block_script: BlockScriptSerialization = fixture["block_script"]
	# Remove the saved file and clear the inline snapshot so no source exists.
	_clean_generated_file()
	block_script.generated_script = ""
	var missing_result: Dictionary = ScriptSyncWorkflow.prepare_sync(
		fixture["block_code"], SCENE_PATH
	)
	assert_false(missing_result["ok"])
	assert_eq(missing_result["status"], ScriptSyncWorkflow.STATUS_ERROR)
	assert_eq(missing_result["error_code"], "missing_generated_file")
	assert_true(missing_result["comparison"].is_empty())

	# A non-generated saved file is rejected.
	_write_text(GENERATED_PATH, "extends Node2D\n\nfunc _ready():\n\tpass\n")
	var invalid_result: Dictionary = ScriptSyncWorkflow.prepare_sync(
		fixture["block_code"], SCENE_PATH
	)
	assert_false(invalid_result["ok"])
	assert_eq(invalid_result["error_code"], "invalid_generated_file")
	assert_true(invalid_result["comparison"].is_empty())
	_free_fixture(fixture)


func test_prepare_sync_uses_inline_snapshot_when_file_is_missing() -> void:
	var fixture := _make_fixture()
	_clean_generated_file()
	var baseline_source := str(fixture["baseline_source"])
	var result: Dictionary = ScriptSyncWorkflow.prepare_sync(
		fixture["block_code"], SCENE_PATH
	)
	assert_true(result["ok"], str(result.get("errors", [])))
	assert_eq(result["source_origin"], "inline_snapshot")
	assert_eq(result["source"], baseline_source)
	assert_eq(result["status"], ScriptSyncWorkflow.STATUS_NO_CHANGES)
	assert_false(FileAccess.file_exists(GENERATED_PATH))
	_free_fixture(fixture)


func test_prepare_sync_unsaved_scene_returns_error() -> void:
	var fixture := _make_fixture()
	var result: Dictionary = ScriptSyncWorkflow.prepare_sync(fixture["block_code"], "")
	assert_false(result["ok"])
	assert_eq(result["status"], ScriptSyncWorkflow.STATUS_ERROR)
	assert_eq(result["error_code"], "unsaved_scene")
	assert_true(result["comparison"].is_empty())
	_free_fixture(fixture)


class SyncPanelProbe:
	extends "res://addons/block_code/ui/main_panel.gd"
	var editable_override: bool = false

	func _is_sync_entry_available() -> bool:
		return _context.block_code_node != null and editable_override


func test_main_panel_exposes_sync_entry_point() -> void:
	var scene_text := FileAccess.get_file_as_string(
		"res://addons/block_code/ui/main_panel.tscn"
	)
	assert_string_contains(scene_text, 'name="SyncFromGDScriptButton"')
	assert_string_contains(scene_text, 'text = "Sync from GDScript"')
	assert_string_contains(
		scene_text,
		'method="_on_sync_from_gdscript_button_pressed"'
	)
	var panel_script = load("res://addons/block_code/ui/main_panel.gd")
	assert_not_null(panel_script)
	var panel = panel_script.new()
	assert_true(panel.has_method("_on_sync_from_gdscript_button_pressed"))
	assert_true(panel.has_method("_show_sync_result"))
	assert_true(panel.has_method("_update_sync_button_state"))
	panel.free()


func test_sync_button_initial_state_is_disabled_without_context() -> void:
	var panel = SyncPanelProbe.new()
	var button := Button.new()
	var delete_button := Button.new()
	var context := BlockEditorContext.new()
	panel._context = context
	panel._sync_from_gdscript_button = button
	panel._delete_node_button = delete_button
	# _ready() calls _on_context_changed() to set the initial button state.
	panel._on_context_changed()
	assert_true(button.disabled)
	context.block_code_node = BlockCode.new()
	panel._update_sync_button_state()
	assert_true(button.disabled, "A non-editable BlockCode must keep the button disabled.")
	panel.free()
	button.free()
	delete_button.free()


func test_sync_button_enabled_state_respects_editability() -> void:
	var panel = SyncPanelProbe.new()
	var button := Button.new()
	var context := BlockEditorContext.new()
	panel._context = context
	panel._sync_from_gdscript_button = button
	context.block_code_node = BlockCode.new()
	panel.editable_override = false
	panel._update_sync_button_state()
	assert_true(button.disabled, "Non-editable BlockCode must disable the button.")
	panel.editable_override = true
	panel._update_sync_button_state()
	assert_false(button.disabled, "Editable BlockCode must enable the button.")
	panel.free()
	button.free()
