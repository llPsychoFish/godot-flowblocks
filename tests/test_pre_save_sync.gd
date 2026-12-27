extends GutTest

const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlocksCatalog = preload("res://addons/block_code/code_generation/blocks_catalog.gd")
const VariableDefinition = preload("res://addons/block_code/code_generation/variable_definition.gd")
const BlockScriptSerialization = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const Applier = preload("res://addons/block_code/script_coexistence/script_coexistence_applier.gd")
const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const BlockCanvasScript = preload("res://addons/block_code/ui/block_canvas/block_canvas.gd")

const SCENE_PATH := "res://tests/pre_save_sync_fixture_scene.tscn"


class PreSavePanelProbe:
	extends "res://addons/block_code/ui/main_panel.gd"
	var scene_path_override: String = ""
	var undo_redo_stub = null
	var mark_unsaved_calls: int = 0
	var save_error_reports: Array = []

	func _is_block_code_editable_for_save() -> bool:
		return _context != null and _context.block_code_node != null

	func _scene_path_for_save() -> String:
		return scene_path_override

	func _get_undo_redo_for_save() -> Variant:
		return undo_redo_stub

	func _mark_scene_as_unsaved_safe() -> void:
		mark_unsaved_calls += 1

	func _show_save_errors(result: Dictionary) -> void:
		save_error_reports.append(result)


class FakeEditorUndoRedo:
	extends RefCounted
	const _NO_ARG := &"__flowblocks_no_arg__"
	var _ur := UndoRedo.new()
	var create_count: int = 0
	var commit_count: int = 0

	func create_action(name: String, merge_mode := UndoRedo.MERGE_DISABLE, _context: Object = null) -> void:
		create_count += 1
		_ur.create_action(name, merge_mode)

	func add_do_property(object: Object, property: StringName, value: Variant) -> void:
		_ur.add_do_property(object, property, value)

	func add_undo_property(object: Object, property: StringName, value: Variant) -> void:
		_ur.add_undo_property(object, property, value)

	func add_do_method(object: Object, method: StringName, arg0 = _NO_ARG, arg1 = _NO_ARG) -> void:
		if not (arg1 is StringName and arg1 == _NO_ARG):
			_ur.add_do_method(Callable(object, method).bind(arg0, arg1))
		elif not (arg0 is StringName and arg0 == _NO_ARG):
			_ur.add_do_method(Callable(object, method).bind(arg0))
		else:
			_ur.add_do_method(Callable(object, method))

	func add_undo_method(object: Object, method: StringName, arg0 = _NO_ARG, arg1 = _NO_ARG) -> void:
		if not (arg1 is StringName and arg1 == _NO_ARG):
			_ur.add_undo_method(Callable(object, method).bind(arg0, arg1))
		elif not (arg0 is StringName and arg0 == _NO_ARG):
			_ur.add_undo_method(Callable(object, method).bind(arg0))
		else:
			_ur.add_undo_method(Callable(object, method))

	func add_undo_reference(object: Object) -> void:
		_ur.add_undo_reference(object)

	func commit_action(execute: bool = true) -> void:
		commit_count += 1
		_ur.commit_action(execute)

	func undo() -> bool:
		return _ur.undo()

	func redo() -> bool:
		return _ur.redo()

	func has_undo() -> bool:
		return _ur.has_undo()

	func has_redo() -> bool:
		return _ur.has_redo()

	func dispose() -> void:
		if _ur != null:
			_ur.free()


func before_each() -> void:
	BlocksCatalog.setup()
	var context = BlockEditorContext.get_default()
	context.block_code_node = null
	_cleanup_generated()


func after_each() -> void:
	var context = BlockEditorContext.get_default()
	context.block_code_node = null
	_cleanup_generated()


func _generated_base_dir() -> String:
	var info: Dictionary = Identity.generated_path_for(SCENE_PATH, NodePath("."))
	return str(info.get("path", "")).get_base_dir()


func _cleanup_generated() -> void:
	var base_dir := _generated_base_dir()
	if base_dir.is_empty():
		return
	_remove_tree(base_dir)
	var dir := base_dir
	while dir not in ["res://", "", "res://tests"]:
		if not _remove_empty_dir(dir):
			break
		dir = dir.get_base_dir()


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


func _remove_empty_dir(path: String) -> bool:
	var abs_path := ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs_path):
		return true
	var dir := DirAccess.open(path)
	if dir == null:
		return false
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry == "." or entry == "..":
		entry = dir.get_next()
	dir.list_dir_end()
	if entry != "":
		return false
	return DirAccess.remove_absolute(abs_path) == OK


func _await_frames(count: int = 2) -> void:
	for _i in range(count):
		await get_tree().process_frame


func _visual_ast_list(text: String) -> ASTList:
	var ready_ast := BlockAST.new()
	ready_ast.root = BlockAST.ASTNode.new()
	ready_ast.root.data = BlocksCatalog.get_block(&"ready")
	var print_node := BlockAST.ASTNode.new()
	print_node.data = BlocksCatalog.get_block(&"print")
	print_node.arguments = {"text": text}
	ready_ast.root.children.append(print_node)
	var ast_list := ASTList.new()
	ast_list.append(ready_ast, Vector2.ZERO)
	return ast_list


func _make_fixture(initial_text: String = "Initial") -> Dictionary:
	var context = BlockEditorContext.get_default()
	var target := Node2D.new()
	target.name = "PreSavePlayer"
	target.scene_file_path = SCENE_PATH
	var block_code := BlockCode.new()
	block_code.name = "BlockCode"
	target.add_child(block_code)
	var block_script := BlockScriptSerialization.new("Node2D", [], [], "", 1)
	block_code.block_script = block_script
	block_script.initialize()

	var commit_result: Dictionary = Applier.commit_editor(
		block_code, block_script, _visual_ast_list(initial_text), SCENE_PATH, false
	)
	assert_true(
		bool(commit_result.get("ok", false)), str(commit_result.get("errors", []))
	)
	var generated_path := str(commit_result.get("path", ""))
	assert_false(generated_path.is_empty())
	assert_true(FileAccess.file_exists(generated_path))
	context.block_code_node = block_code

	var window := Control.new()
	window.name = "PreSaveWindow"
	add_child_autofree(window)

	var ready_block: Block = block_script.instantiate_block(BlocksCatalog.get_block(&"ready"))
	var print_block: Block = block_script.instantiate_block(BlocksCatalog.get_block(&"print"))
	window.add_child(ready_block)
	ready_block.child_snap.add_child(print_block)
	await get_tree().process_frame
	print_block.set_parameter_values({"text": initial_text})

	var canvas = BlockCanvasScript.new()
	canvas._context = context
	canvas._window = window
	canvas._current_ast_list = ASTList.new()

	var panel = PreSavePanelProbe.new()
	panel._context = context
	panel._block_canvas = canvas
	panel.scene_path_override = SCENE_PATH
	var undo_redo := FakeEditorUndoRedo.new()
	panel.undo_redo_stub = undo_redo
	ready_block.modified.connect(panel.save_script)
	print_block.modified.connect(panel.save_script)

	var parameter_input = print_block.template_editor._parameter_inputs_by_name["text"]
	assert_not_null(parameter_input)
	return {
		"target": target,
		"block_code": block_code,
		"block_script": block_script,
		"generated_path": generated_path,
		"initial_source": FileAccess.get_file_as_string(generated_path),
		"window": window,
		"ready_block": ready_block,
		"print_block": print_block,
		"parameter_input": parameter_input,
		"canvas": canvas,
		"panel": panel,
		"undo_redo": undo_redo,
	}


func _free_fixture(fixture: Dictionary) -> void:
	var panel = fixture.get("panel")
	if panel != null and is_instance_valid(panel):
		panel.free()
	var canvas = fixture.get("canvas")
	if canvas != null and is_instance_valid(canvas):
		canvas.free()
	var undo_redo = fixture.get("undo_redo")
	if undo_redo != null:
		undo_redo.dispose()
	var context = BlockEditorContext.get_default()
	if context.block_code_node == fixture.get("block_code"):
		context.block_code_node = null
	var target = fixture.get("target")
	if target != null and is_instance_valid(target):
		target.free()


func _serialized_log_text(fixture: Dictionary) -> String:
	var block_script: BlockScriptSerialization = fixture["block_script"]
	var trees = block_script.block_serialization_trees
	if trees.is_empty() or trees[0].root.children.is_empty():
		return ""
	return str(trees[0].root.children[0].arguments.get("text", ""))


func test_pending_log_text_is_synchronized_before_save() -> void:
	var fixture: Dictionary = await _make_fixture("Initial")
	var generated_path: String = fixture["generated_path"]
	var parameter_input = fixture["parameter_input"]
	var panel = fixture["panel"]
	var undo_redo: FakeEditorUndoRedo = fixture["undo_redo"]

	# Edit the LineEdit without submitting (Enter) or moving focus.
	parameter_input._line_edit.text = "Newest"
	assert_eq(_serialized_log_text(fixture), "Initial")
	assert_false(
		FileAccess.get_file_as_string(generated_path).contains("print('Newest')"),
		"Test setup: generated file must still contain the old text."
	)

	panel.sync_pending_changes_before_save()

	assert_string_contains(FileAccess.get_file_as_string(generated_path), "print('Newest')")
	assert_false(FileAccess.get_file_as_string(generated_path).contains("print('Initial')"))
	assert_string_contains(fixture["block_script"].generated_script, "print('Newest')")
	assert_eq(_serialized_log_text(fixture), "Newest")
	assert_eq(undo_redo.create_count, 1, "Flush must create exactly one undo action.")
	assert_eq(undo_redo.commit_count, 1, "Flush must commit exactly one undo action.")
	assert_false(panel._save_sync_in_progress)
	assert_false(panel._save_requested_during_sync)
	assert_false(panel._pre_save_retry_pending)
	assert_eq(panel.mark_unsaved_calls, 0, "Pre-save success must leave the scene clean for Godot to save.")
	_free_fixture(fixture)


func test_failed_pre_save_sync_preserves_previous_consistent_state() -> void:
	var fixture: Dictionary = await _make_fixture("Initial")
	var generated_path: String = fixture["generated_path"]
	var parameter_input = fixture["parameter_input"]
	var panel = fixture["panel"]
	var block_script: BlockScriptSerialization = fixture["block_script"]
	var undo_redo: FakeEditorUndoRedo = fixture["undo_redo"]

	var source_before: String = fixture["initial_source"]
	var inline_before := block_script.generated_script
	var hash_before := block_script.generated_script_body_hash
	var baseline_count := block_script.managed_function_baselines.size()

	parameter_input._line_edit.text = "FailedNewest"
	# Force generation/collision validation to fail before any write or action.
	block_script.variables = [VariableDefinition.new("_flowblocks_reserved", TYPE_INT)]

	panel.sync_pending_changes_before_save()

	assert_eq(FileAccess.get_file_as_string(generated_path), source_before)
	assert_string_contains(FileAccess.get_file_as_string(generated_path), "print('Initial')")
	assert_eq(_serialized_log_text(fixture), "Initial")
	assert_eq(block_script.generated_script, inline_before)
	assert_eq(block_script.generated_script_body_hash, hash_before)
	assert_eq(block_script.managed_function_baselines.size(), baseline_count)
	assert_eq(undo_redo.create_count, 0, "Failed sync must not create an undo action.")
	assert_eq(undo_redo.commit_count, 0)
	assert_true(panel._pre_save_retry_pending, "Failed sync must remain pending for retry.")
	assert_eq(panel.save_error_reports.size(), 0, "Error dialog must be deferred past the save hook.")
	assert_eq(panel.mark_unsaved_calls, 0, "Unsaved marking must be deferred past the save hook.")

	await _await_frames(2)
	assert_eq(panel.save_error_reports.size(), 1)
	assert_false(bool(panel.save_error_reports[0].get("ok", true)))
	assert_true(panel.mark_unsaved_calls >= 1, "Failed sync must not present the scene as synchronized.")
	assert_eq(parameter_input._line_edit.text, "FailedNewest", "Pending edit must not be discarded.")
	_free_fixture(fixture)


func test_failed_pre_save_sync_can_be_retried_after_fixing_failure() -> void:
	var fixture: Dictionary = await _make_fixture("Initial")
	var generated_path: String = fixture["generated_path"]
	var parameter_input = fixture["parameter_input"]
	var panel = fixture["panel"]
	var block_script: BlockScriptSerialization = fixture["block_script"]
	var undo_redo: FakeEditorUndoRedo = fixture["undo_redo"]
	var original_variables = block_script.variables

	parameter_input._line_edit.text = "RetriedNewest"
	block_script.variables = [VariableDefinition.new("_flowblocks_reserved", TYPE_INT)]
	panel.sync_pending_changes_before_save()

	assert_eq(undo_redo.create_count, 0, "Failed sync must not create an undo action.")
	assert_true(panel._pre_save_retry_pending)
	assert_string_contains(FileAccess.get_file_as_string(generated_path), "print('Initial')")
	assert_eq(_serialized_log_text(fixture), "Initial")

	await _await_frames(2)
	var mark_unsaved_after_failure: int = panel.mark_unsaved_calls
	assert_true(mark_unsaved_after_failure >= 1)

	block_script.variables = original_variables
	panel.sync_pending_changes_before_save()

	assert_string_contains(
		FileAccess.get_file_as_string(generated_path), "print('RetriedNewest')"
	)
	assert_false(FileAccess.get_file_as_string(generated_path).contains("print('Initial')"))
	assert_string_contains(block_script.generated_script, "print('RetriedNewest')")
	assert_eq(_serialized_log_text(fixture), "RetriedNewest")
	assert_eq(parameter_input._line_edit.text, "RetriedNewest")
	assert_eq(undo_redo.create_count, 1, "Retry must create exactly one undo action.")
	assert_eq(undo_redo.commit_count, 1, "Retry must commit exactly one undo action.")
	assert_false(panel._pre_save_retry_pending, "Successful retry must clear retry state.")
	assert_eq(
		panel.mark_unsaved_calls,
		mark_unsaved_after_failure,
		"Successful pre-save retry must not mark the scene unsaved."
	)
	_free_fixture(fixture)


func test_pre_save_sync_undo_redo_restores_and_reapplies_state() -> void:
	var fixture: Dictionary = await _make_fixture("Initial")
	var generated_path: String = fixture["generated_path"]
	var parameter_input = fixture["parameter_input"]
	var panel = fixture["panel"]
	var undo_redo: FakeEditorUndoRedo = fixture["undo_redo"]
	var initial_source: String = fixture["initial_source"]

	parameter_input._line_edit.text = "Newest"
	panel.sync_pending_changes_before_save()
	assert_eq(_serialized_log_text(fixture), "Newest")
	assert_eq(undo_redo.commit_count, 1)

	assert_true(undo_redo.has_undo())
	assert_true(undo_redo.undo())
	assert_eq(_serialized_log_text(fixture), "Initial")
	assert_eq(FileAccess.get_file_as_string(generated_path), initial_source)
	assert_eq(undo_redo.commit_count, 1)

	assert_true(undo_redo.has_redo())
	assert_true(undo_redo.redo())
	assert_eq(_serialized_log_text(fixture), "Newest")
	assert_string_contains(FileAccess.get_file_as_string(generated_path), "print('Newest')")
	assert_eq(undo_redo.commit_count, 1)
	_free_fixture(fixture)


func test_repeated_saves_without_changes_create_no_transactions() -> void:
	var fixture: Dictionary = await _make_fixture("Initial")
	var generated_path: String = fixture["generated_path"]
	var parameter_input = fixture["parameter_input"]
	var panel = fixture["panel"]
	var undo_redo: FakeEditorUndoRedo = fixture["undo_redo"]

	panel.sync_pending_changes_before_save()
	panel.sync_pending_changes_before_save()
	assert_eq(undo_redo.create_count, 0, "A save with no pending edits must not create an action.")
	assert_eq(_serialized_log_text(fixture), "Initial")

	parameter_input._line_edit.text = "Newest"
	panel.sync_pending_changes_before_save()
	assert_eq(undo_redo.commit_count, 1)
	var source_after_save := FileAccess.get_file_as_string(generated_path)
	assert_string_contains(source_after_save, "print('Newest')")

	panel.sync_pending_changes_before_save()
	panel.sync_pending_changes_before_save()
	assert_eq(undo_redo.create_count, 1, "Repeated saves without changes must not create actions.")
	assert_eq(undo_redo.commit_count, 1)
	assert_eq(FileAccess.get_file_as_string(generated_path), source_after_save)
	assert_eq(_serialized_log_text(fixture), "Newest")
	_free_fixture(fixture)
