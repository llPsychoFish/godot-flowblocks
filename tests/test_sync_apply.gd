extends GutTest

const BlockScriptSerialization = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const BlockCode = preload("res://addons/block_code/block_code_node/block_code.gd")
const Applier = preload("res://addons/block_code/script_coexistence/script_coexistence_applier.gd")
const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const ScriptSyncWorkflow = preload("res://addons/block_code/script_sync/script_sync_workflow.gd")
const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlocksCatalog = preload("res://addons/block_code/code_generation/blocks_catalog.gd")
const RawCode = preload("res://addons/block_code/script_sync/raw_code.gd")
const Types = preload("res://addons/block_code/types/types.gd")

const TEST_ROOT := "user://sync_apply_tests/"
const SCENE_PATH := "res://tests/sync_apply_scene.tscn"


func before_each() -> void:
	BlocksCatalog.setup()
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
	assert_not_null(file)
	file.store_string(text)
	file.close()


func _read_text(path: String) -> String:
	return FileAccess.get_file_as_string(path)


func _load_fresh(path: String):
	var script = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_not_null(script)
	assert_true(script is GDScript)
	assert_eq(script.reload(), OK)
	return script


func _visual_ast_list(
	text: String = "Visual",
	second: String = "",
	method_text: String = "",
) -> ASTList:
	var ready_ast := BlockAST.new()
	ready_ast.root = BlockAST.ASTNode.new()
	ready_ast.root.data = BlocksCatalog.get_block(&"ready")
	ready_ast.root.children.append(_print_node(text))
	if not second.is_empty():
		ready_ast.root.children.append(_print_node(second))
	var ast_list := ASTList.new()
	ast_list.append(ready_ast, Vector2.ZERO)
	if not method_text.is_empty():
		var method_ast := BlockAST.new()
		method_ast.root = BlockAST.ASTNode.new()
		method_ast.root.data = BlocksCatalog.get_block(&"define_method")
		method_ast.root.arguments = {"method_name": "custom_action"}
		method_ast.root.children.append(_print_node(method_text))
		ast_list.append(method_ast, Vector2(0, 200))
	return ast_list


func _collect_raw_nodes(node, found: Array) -> void:
	if node == null:
		return
	if RawCode.is_raw_code_name(str(node.name)):
		found[0] = true
		assert_string_contains(node.raw_code, "match 1:")
	for child in node.children:
		_collect_raw_nodes(child, found)


func _print_node(text: String) -> BlockAST.ASTNode:
	var node := BlockAST.ASTNode.new()
	node.data = BlocksCatalog.get_block(&"print")
	node.arguments = {"text": text}
	return node


func _make_fixture(
	with_base: bool = false,
	text: String = "Visual",
	second: String = "",
	method_text: String = "",
) -> Dictionary:
	var block_script := BlockScriptSerialization.new("Node2D", [], [], "", 1)
	var ast_list := _visual_ast_list(text, second, method_text)
	block_script.update_from_ast_list(ast_list)
	var root := Node.new()
	root.name = "Root"
	var target := Node2D.new()
	target.name = "Player"
	root.add_child(target)
	target.owner = root
	var base_path := ""
	if with_base:
		base_path = TEST_ROOT + "player.gd"
		_write_text(
			base_path,
			"extends Node2D\n"
			+ "var log: Array[String] = []\n"
			+ "func _ready() -> void:\n"
			+ "\tlog.append(\"USER\")\n"
		)
		target.set_script(_load_fresh(base_path))
	var generated_path := TEST_ROOT + "player_blocks.gd"
	block_script.generated_script_path = generated_path
	var block_code := BlockCode.new()
	block_code.name = "BlockCode"
	target.add_child(block_code)
	block_code.block_script = block_script
	var result: Dictionary = Applier.commit_editor(
		block_code, block_script, ast_list, SCENE_PATH, false, TEST_ROOT, generated_path
	)
	assert_true(result.get("ok", false), str(result.get("errors", [])))
	assert_true(FileAccess.file_exists(generated_path))
	return {
		"root": root,
		"target": target,
		"block_code": block_code,
		"block_script": block_script,
		"ast_list": ast_list,
		"generated_path": generated_path,
		"base_path": base_path,
	}


func _free_fixture(fixture: Dictionary) -> void:
	var root: Node = fixture.get("root")
	if root != null:
		root.free()


func test_round_trip_no_edits_regenerates_byte_identical() -> void:
	var fixture := _make_fixture(false, "Visual", "Stay", "Action")
	var generated_path: String = fixture["generated_path"]
	var original_source := _read_text(generated_path)
	var block_code: BlockCode = fixture["block_code"]

	var preview: Dictionary = ScriptSyncWorkflow.apply_sync(
		block_code, SCENE_PATH, {"managed_root": TEST_ROOT}
	)
	assert_true(preview.get("ok", false), str(preview.get("errors", [])))
	assert_eq(preview.get("raw_code_blocks", -1), 0)
	assert_eq(preview.get("matched_blocks", 0), 3)
	assert_eq(preview.get("unrecognized_members", []), [])

	var undo_redo := UndoRedo.new()
	var result: Dictionary = ScriptSyncWorkflow.apply_sync_commit(
		block_code, SCENE_PATH, undo_redo, {"managed_root": TEST_ROOT}
	)
	assert_true(result.get("ok", false), str(result.get("errors", [])))
	assert_eq(_read_text(generated_path), original_source)
	undo_redo.free()
	_free_fixture(fixture)


func test_edit_one_line_changes_only_that_block() -> void:
	var fixture := _make_fixture(false, "Visual", "Stay", "Action")
	var generated_path: String = fixture["generated_path"]
	var block_script: BlockScriptSerialization = fixture["block_script"]
	var block_code: BlockCode = fixture["block_code"]
	var edited := _read_text(generated_path).replace("print('Visual')", "print('HELLO')")
	assert_ne(edited, _read_text(generated_path))
	_write_text(generated_path, edited)

	var preview: Dictionary = ScriptSyncWorkflow.apply_sync(
		block_code, SCENE_PATH, {"managed_root": TEST_ROOT}
	)
	assert_true(preview.get("ok", false), str(preview.get("errors", [])))
	var ast_list: ASTList = preview["ast_list"]
	assert_eq(ast_list.array.size(), 2)
	var ready_root: BlockAST.ASTNode = ast_list.array[0].ast.root
	assert_eq(ready_root.children.size(), 2)
	assert_eq(ready_root.children[0].arguments.get("text"), "HELLO")
	assert_eq(ready_root.children[1].arguments.get("text"), "Stay")
	var method_root: BlockAST.ASTNode = ast_list.array[1].ast.root
	assert_eq(str(method_root.data.name), "define_method")
	assert_eq(method_root.children[0].arguments.get("text"), "Action")

	var undo_redo := UndoRedo.new()
	var result: Dictionary = ScriptSyncWorkflow.apply_sync_commit(
		block_code, SCENE_PATH, undo_redo, {"managed_root": TEST_ROOT}
	)
	assert_true(result.get("ok", false), str(result.get("errors", [])))
	var source := _read_text(generated_path)
	assert_string_contains(source, "print('HELLO')")
	assert_string_contains(source, "print('Stay')")
	assert_string_contains(source, "print('Action')")
	var trees = block_script.block_serialization_trees
	assert_eq(trees[0].root.children[0].arguments.get("text"), "HELLO")
	assert_eq(trees[0].root.children[1].arguments.get("text"), "Stay")
	assert_eq(trees[1].root.children[0].arguments.get("text"), "Action")
	undo_redo.free()
	_free_fixture(fixture)


func test_unsupported_statement_becomes_raw_code_and_regenerates_exactly() -> void:
	var fixture := _make_fixture(false, "Visual")
	var generated_path: String = fixture["generated_path"]
	var block_code: BlockCode = fixture["block_code"]
	var original := _read_text(generated_path)
	var edited := original.replace(
		"\tprint('Visual')",
		"\tmatch 1:\n\t\t1:\n\t\t\tpass\n\tprint('Visual')"
	)
	assert_ne(edited, original)
	_write_text(generated_path, edited)

	var preview: Dictionary = ScriptSyncWorkflow.apply_sync(
		block_code, SCENE_PATH, {"managed_root": TEST_ROOT}
	)
	assert_true(preview.get("ok", false), str(preview.get("errors", [])))
	assert_eq(preview.get("raw_code_blocks", 0), 1)
	assert_eq(preview.get("matched_blocks", 0), 1)
	var raw_found := false
	for child in preview["ast_list"].array[0].ast.root.children:
		if RawCode.is_raw_code_definition(child.data):
			raw_found = true
			assert_string_contains(child.raw_code, "match 1:")
			assert_string_contains(child.raw_code, "\t1:")
	assert_true(raw_found, "The unsupported statement must become a raw-code block.")

	var undo_redo := UndoRedo.new()
	var result: Dictionary = ScriptSyncWorkflow.apply_sync_commit(
		block_code, SCENE_PATH, undo_redo, {"managed_root": TEST_ROOT}
	)
	assert_true(result.get("ok", false), str(result.get("errors", [])))
	var regenerated := _read_text(generated_path)
	assert_string_contains(regenerated, "\tmatch 1:\n\t\t1:\n\t\t\tpass\n")
	assert_string_contains(regenerated, "print('Visual')")
	var raw_tree_found := [false]
	for tree in fixture["block_script"].block_serialization_trees:
		_collect_raw_nodes(tree.root, raw_tree_found)
	assert_true(raw_tree_found[0], "The raw-code block must be stored in the block script.")
	undo_redo.free()
	_free_fixture(fixture)


func test_undo_after_apply_restores_blocks_and_file() -> void:
	var fixture := _make_fixture(false, "Visual", "Stay")
	var generated_path: String = fixture["generated_path"]
	var block_script: BlockScriptSerialization = fixture["block_script"]
	var block_code: BlockCode = fixture["block_code"]
	var edited := _read_text(generated_path).replace("print('Visual')", "print('HELLO')")
	_write_text(generated_path, edited)

	var undo_redo := UndoRedo.new()
	var result: Dictionary = ScriptSyncWorkflow.apply_sync_commit(
		block_code, SCENE_PATH, undo_redo, {"managed_root": TEST_ROOT}
	)
	assert_true(result.get("ok", false), str(result.get("errors", [])))
	assert_eq(block_script.block_serialization_trees[0].root.children[0].arguments.get("text"), "HELLO")
	assert_true(undo_redo.has_undo())
	assert_true(undo_redo.undo())
	assert_eq(block_script.block_serialization_trees[0].root.children[0].arguments.get("text"), "Visual")
	assert_eq(block_script.block_serialization_trees[0].root.children[1].arguments.get("text"), "Stay")
	assert_eq(_read_text(generated_path), edited)
	assert_true(undo_redo.redo())
	assert_eq(block_script.block_serialization_trees[0].root.children[0].arguments.get("text"), "HELLO")
	assert_string_contains(_read_text(generated_path), "print('HELLO')")
	undo_redo.free()
	_free_fixture(fixture)


func test_handwritten_base_unchanged_and_backup_exists() -> void:
	var fixture := _make_fixture(true, "Visual")
	var generated_path: String = fixture["generated_path"]
	var base_path: String = fixture["base_path"]
	var block_code: BlockCode = fixture["block_code"]
	var base_before := FileAccess.get_file_as_bytes(base_path)
	var edited := _read_text(generated_path).replace("print('Visual')", "print('HELLO')")
	_write_text(generated_path, edited)

	var undo_redo := UndoRedo.new()
	var result: Dictionary = ScriptSyncWorkflow.apply_sync_commit(
		block_code, SCENE_PATH, undo_redo, {"managed_root": TEST_ROOT}
	)
	assert_true(result.get("ok", false), str(result.get("errors", [])))
	assert_eq(FileAccess.get_file_as_bytes(base_path), base_before)
	var backup_path := str(result.get("backup_path", ""))
	assert_false(backup_path.is_empty(), "Apply must report the backup path.")
	assert_true(FileAccess.file_exists(backup_path), "Backup of the edited generated file must exist.")
	assert_eq(_read_text(backup_path), edited)
	assert_string_contains(backup_path, ".bak")
	undo_redo.free()
	_free_fixture(fixture)


func test_refuses_cleanly_on_syntax_error() -> void:
	var fixture := _make_fixture(false, "Visual")
	var generated_path: String = fixture["generated_path"]
	var block_script: BlockScriptSerialization = fixture["block_script"]
	var block_code: BlockCode = fixture["block_code"]
	var original := _read_text(generated_path)
	var broken := original.replace("print('Visual')", "print('Visual")
	_write_text(generated_path, broken)
	var trees_before = block_script.block_serialization_trees
	var source_before := _read_text(generated_path)

	var result: Dictionary = ScriptSyncWorkflow.apply_sync_commit(
		block_code, SCENE_PATH, null, {"managed_root": TEST_ROOT}
	)
	assert_false(result.get("ok", true))
	assert_true(result.get("errors", []).size() > 0)
	assert_eq(_read_text(generated_path), source_before)
	assert_true(block_script.block_serialization_trees == trees_before)
	_free_fixture(fixture)


func test_sync_preview_message_and_edited_indicator() -> void:
	var panel_script = load("res://addons/block_code/ui/main_panel.gd")
	assert_not_null(panel_script)
	var panel = panel_script.new()
	var message: String = panel._sync_preview_message({
		"matched_blocks": 12,
		"raw_code_blocks": 3,
		"unrecognized_members": [],
		"status": ScriptSyncWorkflow.STATUS_READY_FOR_IMPORT,
	})
	assert_string_contains(message, "12 blocks recognized, 3 kept as raw code, 0 problems")
	panel.free()

	var fixture := _make_fixture(false, "Visual")
	var generated_path: String = fixture["generated_path"]
	var block_script: BlockScriptSerialization = fixture["block_script"]
	assert_eq(panel_script.generated_edit_indicator(block_script), "")
	_write_text(generated_path, _read_text(generated_path).replace("print('Visual')", "print('HELLO')"))
	var indicator: String = panel_script.generated_edit_indicator(block_script)
	assert_string_contains(indicator, "edited by hand")
	_free_fixture(fixture)


func test_v1_generated_file_reports_clear_regeneration_steps() -> void:
	var fixture := _make_fixture(false, "Visual")
	var generated_path: String = fixture["generated_path"]
	var block_script: BlockScriptSerialization = fixture["block_script"]
	var block_code: BlockCode = fixture["block_code"]
	var parsed := Identity.parse_header(_read_text(generated_path))
	var v1_source := Identity.make_source(
		str(parsed["body"]), str(parsed["source_id"]), 1
	)
	_write_text(generated_path, v1_source)
	var original := _read_text(generated_path)

	var preview: Dictionary = ScriptSyncWorkflow.apply_sync(
		block_code, SCENE_PATH, {"managed_root": TEST_ROOT}
	)
	assert_false(preview.get("ok", true))
	assert_eq(preview.get("error_code"), "unsupported_format_version")
	var message := str(preview.get("error_text", ""))
	assert_string_contains(message, "format version 1")
	assert_string_contains(message, "format version 2")
	assert_string_contains(message, "regenerate")
	assert_string_contains(message, "save the scene")
	assert_string_contains(message, "Sync from GDScript")

	var committed: Dictionary = ScriptSyncWorkflow.apply_sync_commit(
		block_code, SCENE_PATH, null, {"managed_root": TEST_ROOT}
	)
	assert_false(committed.get("ok", true))
	assert_eq(committed.get("error_code"), "unsupported_format_version")
	assert_eq(_read_text(generated_path), original)

	var panel_script = load("res://addons/block_code/ui/main_panel.gd")
	assert_not_null(panel_script)
	var panel = panel_script.new()
	var indicator: String = panel_script.generated_edit_indicator(block_script)
	assert_string_contains(indicator, "format version 1")
	assert_string_contains(indicator, "regenerate")
	var dialog_text: String = panel._sync_result_message(preview)
	assert_string_contains(dialog_text, "format version 1")
	assert_string_contains(dialog_text, "regenerate")
	panel.free()
	_free_fixture(fixture)


func test_refuses_cleanly_on_unrecognized_top_level_members() -> void:
	var fixture := _make_fixture(false, "Visual")
	var generated_path: String = fixture["generated_path"]
	var block_script: BlockScriptSerialization = fixture["block_script"]
	var block_code: BlockCode = fixture["block_code"]
	var original := _read_text(generated_path)
	var edited := original + "\nfunc extra_helper():\n\tpass\n\nvar extra_value = 1\n"
	_write_text(generated_path, edited)
	var trees_before = block_script.block_serialization_trees

	var preview: Dictionary = ScriptSyncWorkflow.apply_sync(
		block_code, SCENE_PATH, {"managed_root": TEST_ROOT}
	)
	assert_false(preview.get("ok", true))
	assert_eq(preview.get("error_code"), "unrecognized_members")
	var names: Array[String] = []
	for member in preview.get("unrecognized_members", []):
		names.append(str(member.get("name", "")))
	assert_true(names.has("extra_helper"), str(names))
	assert_true(names.has("extra_value"), str(names))

	var result: Dictionary = ScriptSyncWorkflow.apply_sync_commit(
		block_code, SCENE_PATH, null, {"managed_root": TEST_ROOT}
	)
	assert_false(result.get("ok", true))
	assert_eq(_read_text(generated_path), edited)
	assert_true(block_script.block_serialization_trees == trees_before)
	_free_fixture(fixture)
