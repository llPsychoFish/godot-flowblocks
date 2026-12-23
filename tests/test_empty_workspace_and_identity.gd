extends GutTest

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Planner = preload("res://addons/block_code/script_coexistence/script_inheritance_planner.gd")
const Applier = preload("res://addons/block_code/script_coexistence/script_coexistence_applier.gd")
const Store = preload("res://addons/block_code/script_coexistence/generated_script_store.gd")
const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const BlockScriptSerializationScript = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const BlockSerialization = preload("res://addons/block_code/serialization/block_serialization.gd")
const BlockSerializationTree = preload("res://addons/block_code/serialization/block_serialization_tree.gd")
const Types = preload("res://addons/block_code/types/types.gd")
const MainPanelScript = preload("res://addons/block_code/ui/main_panel.gd")

const TEST_ROOT := "user://empty_workspace_identity_tests/"
const SCENE_PATH := "res://tests/ewi_player_scene.tscn"
const OUTER_SCENE_PATH := "res://tests/ewi_main_scene.tscn"


class FakeEditorUndoRedo:
	extends RefCounted
	const _NO_ARG := &"__flowblocks_no_arg__"
	var _ur := UndoRedo.new()

	func create_action(name: String, merge_mode := UndoRedo.MERGE_DISABLE, _context: Object = null) -> void:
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

	func commit_action(_execute: bool = true) -> void:
		_ur.commit_action(_execute)

	func undo() -> void:
		_ur.undo()

	func redo() -> void:
		_ur.redo()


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


func _entry_def(name: StringName, code_template: String, signal_name: String = "") -> BlockDefinition:
	var d := BlockDefinition.new()
	d.name = name
	d.type = Types.BlockType.ENTRY
	d.code_template = code_template
	d.signal_name = signal_name
	return d


func _stmt_def(code_template: String) -> BlockDefinition:
	var d := BlockDefinition.new()
	d.name = &"test_stmt"
	d.type = Types.BlockType.STATEMENT
	d.code_template = code_template
	return d


func _ast_with_entries(entries: Array) -> ASTList:
	var list := ASTList.new()
	for entry in entries:
		var ast := BlockAST.new()
		ast.root = BlockAST.ASTNode.new()
		ast.root.data = _entry_def(entry["name"], entry["template"], entry.get("signal_name", ""))
		for stmt_code in entry.get("stmts", []):
			var node := BlockAST.ASTNode.new()
			node.data = _stmt_def(stmt_code)
			ast.root.children.append(node)
		list.append(ast, Vector2.ZERO)
	return list


func _new_default_block_script(inherits_class: String = "CharacterBody2D") -> BlockScriptSerialization:
	var res: BlockScriptSerialization = load(
		"res://addons/block_code/serialization/default_block_script.tres"
	).duplicate(true)
	res.script_inherits = inherits_class
	res.generated_script = res.generated_script.replace("INHERIT_DEFAULT", inherits_class)
	return res


func _make_player_with_script(user_path: String, source: String) -> Array:
	_write_text(user_path, source)
	var user_script = ResourceLoader.load(user_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var player := CharacterBody2D.new()
	player.name = "Player"
	player.scene_file_path = SCENE_PATH
	player.set_script(user_script)
	var block_script := _new_default_block_script("CharacterBody2D")
	block_script.version = 1
	var block_code := BlockCode.new()
	block_code.name = "BlockCode"
	block_code.block_script = block_script
	player.add_child(block_code)
	block_code.owner = player
	return [player, block_code, block_script]


func _gen_path(name: String) -> String:
	return TEST_ROOT + "gen/" + name + "_blocks.gd"


# =============================================================================
# PART 1: Source-ID consistency & instanced scene ownership
# =============================================================================


func test_instanced_scene_preserves_own_source_id_at_runtime() -> void:
	var user_path := TEST_ROOT + "p1_instanced_player.gd"
	var setup := _make_player_with_script(
		user_path,
		"extends CharacterBody2D\nvar log: Array[String] = []\nfunc _ready() -> void:\n\tlog.append(\"PLAYER ready\")\n"
	)
	var player: CharacterBody2D = setup[0]
	var block_code: BlockCode = setup[1]
	var block_script: BlockScriptSerialization = setup[2]
	var gen_path := _gen_path("p1_instanced")

	var ast_with_ready := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK ready\")"]}
	])
	var commit_res: Dictionary = Applier.commit_editor(
		block_code, block_script, ast_with_ready, SCENE_PATH, false, TEST_ROOT, gen_path
	)
	assert_true(commit_res["ok"], str(commit_res.get("errors", [])))
	var expected_id := "%s::." % SCENE_PATH
	assert_eq(str(commit_res["plan"]["source_id"]), expected_id)

	# Remove the initial When Starting event and regenerate empty workspace
	var empty_ast := ASTList.new()
	var commit_empty: Dictionary = Applier.commit_editor(
		block_code, block_script, empty_ast, SCENE_PATH, false, TEST_ROOT, gen_path
	)
	assert_true(commit_empty["ok"], str(commit_empty.get("errors", [])))
	assert_eq(str(commit_empty["plan"]["source_id"]), expected_id)

	# Instance the Player scene inside an outer Main scene (mirrors real runtime!)
	var main := Node.new()
	main.name = "Main"
	main.scene_file_path = OUTER_SCENE_PATH
	main.add_child(player)
	player.owner = main

	# Planner must resolve source_id to the Player scene, NOT Main!
	var runtime_plan: Dictionary = Planner.plan_for_node(player, block_script, "")
	assert_true(runtime_plan["ok"], str(runtime_plan.get("errors", [])))
	assert_eq(str(runtime_plan["scene_path"]), SCENE_PATH)
	assert_eq(str(runtime_plan["node_path"]), ".")
	assert_eq(str(runtime_plan["source_id"]), expected_id)

	var apply_res: Dictionary = Applier.apply_runtime(block_code, "", TEST_ROOT)
	assert_true(apply_res["ok"], str(apply_res.get("errors", [])))

	player.call("_ready")
	assert_eq(player.get("log"), ["PLAYER ready"])
	main.free()


func test_child_inside_instanced_scene_resolves_to_owning_scene_id() -> void:
	var main := Node.new()
	main.name = "Main"
	main.scene_file_path = OUTER_SCENE_PATH
	var player := CharacterBody2D.new()
	player.name = "Player"
	player.scene_file_path = SCENE_PATH
	main.add_child(player)
	player.owner = main
	var weapon := Node2D.new()
	weapon.name = "Weapon"
	player.add_child(weapon)
	weapon.owner = player

	var block_script := _new_default_block_script("Node2D")
	block_script.version = 1
	var plan: Dictionary = Planner.plan_for_node(weapon, block_script, "")
	assert_true(plan["ok"], str(plan.get("errors", [])))
	assert_eq(str(plan["scene_path"]), SCENE_PATH)
	assert_eq(str(plan["node_path"]), "Weapon")
	assert_eq(str(plan["source_id"]), "%s::Weapon" % SCENE_PATH)
	main.free()


func test_genuinely_mismatched_source_id_is_still_rejected_with_clear_diagnostic() -> void:
	var user_path := TEST_ROOT + "p1_mismatch_player.gd"
	var setup := _make_player_with_script(
		user_path,
		"extends CharacterBody2D\nvar log: Array[String] = []\n"
	)
	var player: CharacterBody2D = setup[0]
	var block_code: BlockCode = setup[1]
	var block_script: BlockScriptSerialization = setup[2]
	var gen_path := _gen_path("p1_mismatch")

	var commit_res: Dictionary = Applier.commit_editor(
		block_code, block_script, ASTList.new(), SCENE_PATH, false, TEST_ROOT, gen_path
	)
	assert_true(commit_res["ok"], str(commit_res.get("errors", [])))

	# Overwrite generated file header with a DIFFERENT scene's source_id
	var foreign_source := Identity.make_source(
		"extends \"%s\"\n" % user_path, "res://scenes/other.tscn::."
	)
	_write_text(gen_path, foreign_source)

	var apply_res: Dictionary = Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)
	assert_false(apply_res["ok"], "Mismatched source_id must still be rejected")
	assert_eq(str(apply_res["error_code"]), "source_id_mismatch")
	assert_string_contains(str(apply_res["error_text"]), "res://scenes/other.tscn::.")
	assert_string_contains(str(apply_res["error_text"]), "%s::." % SCENE_PATH)
	player.free()


func test_repeated_edits_and_undo_redo_preserve_source_id() -> void:
	var user_path := TEST_ROOT + "p1_edits_player.gd"
	var setup := _make_player_with_script(
		user_path,
		"extends CharacterBody2D\nvar log: Array[String] = []\nfunc _ready() -> void:\n\tlog.append(\"USER\")\n"
	)
	var player: CharacterBody2D = setup[0]
	var block_code: BlockCode = setup[1]
	var block_script: BlockScriptSerialization = setup[2]
	var gen_path := _gen_path("p1_edits")
	var expected_id := "%s::." % SCENE_PATH
	var ur := FakeEditorUndoRedo.new()

	var r1: Dictionary = Applier.commit_editor_with_undo(
		block_code, block_script, ASTList.new(), SCENE_PATH, ur, false, TEST_ROOT, gen_path
	)
	assert_true(r1["ok"], str(r1.get("errors", [])))
	assert_eq(str(Store.read(gen_path)["source_id"]), expected_id)

	var r2: Dictionary = Applier.commit_editor_with_undo(
		block_code,
		block_script,
		_ast_with_entries([
			{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK\")"]}
		]),
		SCENE_PATH,
		ur,
		false,
		TEST_ROOT,
		gen_path
	)
	assert_true(r2["ok"], str(r2.get("errors", [])))
	assert_eq(str(Store.read(gen_path)["source_id"]), expected_id)

	ur.undo()
	assert_eq(str(Store.read(gen_path)["source_id"]), expected_id)
	ur.redo()
	assert_eq(str(Store.read(gen_path)["source_id"]), expected_id)
	player.free()


# =============================================================================
# PART 2: New workspaces start empty & backward compatibility
# =============================================================================


func test_default_block_script_starts_completely_empty() -> void:
	var res := _new_default_block_script("CharacterBody2D")
	assert_eq(res.block_serialization_trees.size(), 0, "New workspace must have zero block trees")
	assert_eq(res.variables.size(), 0, "New workspace must have zero variables")
	var ast := res.generate_ast_list()
	assert_eq(ast.get_top_level_nodes_of_type(Types.BlockType.ENTRY).size(), 0)


func test_empty_workspace_persists_across_save_and_reload() -> void:
	var res := _new_default_block_script("Node2D")
	var res_path := TEST_ROOT + "saved_empty.tres"
	assert_eq(ResourceSaver.save(res, res_path), OK)
	var reloaded: BlockScriptSerialization = ResourceLoader.load(
		res_path, "", ResourceLoader.CACHE_MODE_IGNORE
	)
	assert_not_null(reloaded)
	assert_eq(reloaded.block_serialization_trees.size(), 0)


func test_existing_saved_workspace_retains_events() -> void:
	var tree := BlockSerializationTree.new()
	var ready_block := BlockSerialization.new()
	ready_block.name = &"ready"
	tree.root = ready_block
	var res := BlockScriptSerializationScript.new("Node2D", [tree], [], "", 1)
	var res_path := TEST_ROOT + "saved_with_ready.tres"
	assert_eq(ResourceSaver.save(res, res_path), OK)
	var reloaded: BlockScriptSerialization = ResourceLoader.load(
		res_path, "", ResourceLoader.CACHE_MODE_IGNORE
	)
	assert_eq(reloaded.block_serialization_trees.size(), 1)
	assert_eq(reloaded.block_serialization_trees[0].root.name, &"ready")


func test_empty_workspace_with_handwritten_script_runs_existing_lifecycles_once() -> void:
	var user_path := TEST_ROOT + "p2_empty_user.gd"
	var setup := _make_player_with_script(
		user_path,
		"extends CharacterBody2D\n"
		+ "var log: Array[String] = []\n"
		+ "var speed: int = 200\n"
		+ "func _ready() -> void:\n"
		+ "\tlog.append(\"READY\")\n"
		+ "func _process(delta) -> void:\n"
		+ "\tlog.append(\"PROCESS\")\n"
		+ "func _physics_process(delta) -> void:\n"
		+ "\tlog.append(\"PHYSICS\")\n"
		+ "func custom_method() -> String:\n"
		+ "\treturn \"ok\"\n"
	)
	var player: CharacterBody2D = setup[0]
	var block_code: BlockCode = setup[1]
	var block_script: BlockScriptSerialization = setup[2]
	var gen_path := _gen_path("p2_empty")

	var commit_res: Dictionary = Applier.commit_editor(
		block_code, block_script, ASTList.new(), SCENE_PATH, false, TEST_ROOT, gen_path
	)
	assert_true(commit_res["ok"], str(commit_res.get("errors", [])))
	var gen_source := FileAccess.get_file_as_string(gen_path)
	assert_false(gen_source.contains("func _ready"), "Empty workspace must not emit _ready wrapper")
	assert_false(gen_source.contains("func _process"), "Empty workspace must not emit _process wrapper")
	assert_false(gen_source.contains("func _physics_process"), "Empty workspace must not emit _physics_process wrapper")

	player.call("_ready")
	player.call("_process", 0.016)
	player.call("_physics_process", 0.016)
	assert_eq(player.get("log"), ["READY", "PROCESS", "PHYSICS"])
	assert_eq(player.call("custom_method"), "ok")
	assert_eq(player.get("speed"), 200)
	player.free()


func test_add_and_remove_visual_events_does_not_break_or_duplicate_user_methods() -> void:
	var user_path := TEST_ROOT + "p2_toggle_user.gd"
	var setup := _make_player_with_script(
		user_path,
		"extends CharacterBody2D\n"
		+ "var log: Array[String] = []\n"
		+ "func _ready() -> void:\n"
		+ "\tlog.append(\"USER_READY\")\n"
		+ "func _process(delta) -> void:\n"
		+ "\tlog.append(\"USER_PROC\")\n"
		+ "func _physics_process(delta) -> void:\n"
		+ "\tlog.append(\"USER_PHYS\")\n"
	)
	var player: CharacterBody2D = setup[0]
	var block_code: BlockCode = setup[1]
	var block_script: BlockScriptSerialization = setup[2]
	var gen_path := _gen_path("p2_toggle")

	# Add all three visual lifecycle events
	var full_ast := _ast_with_entries([
		{"name": &"ready", "template": "func _ready():", "stmts": ["log.append(\"BLOCK_READY\")"]},
		{"name": &"process", "template": "func _process(delta):", "stmts": ["log.append(\"BLOCK_PROC\")"]},
		{"name": &"physics_process", "template": "func _physics_process(delta):", "stmts": ["log.append(\"BLOCK_PHYS\")"]},
	])
	assert_true(Applier.commit_editor(
		block_code, block_script, full_ast, SCENE_PATH, false, TEST_ROOT, gen_path
	)["ok"])
	assert_true(Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)["ok"])

	# In format v2, BlockCode drives *_blocks hooks alongside the user's own
	# lifecycle methods so neither side overrides or duplicates the other.
	player.call("_ready")
	player.call("_ready_blocks")
	player.call("_process", 0.016)
	player.call("_process_blocks", 0.016)
	player.call("_physics_process", 0.016)
	player.call("_physics_process_blocks", 0.016)
	var log_with_blocks: Array = player.get("log")
	assert_eq(log_with_blocks.count("USER_READY"), 1)
	assert_eq(log_with_blocks.count("BLOCK_READY"), 1)
	assert_eq(log_with_blocks.count("USER_PROC"), 1)
	assert_eq(log_with_blocks.count("BLOCK_PROC"), 1)
	assert_eq(log_with_blocks.count("USER_PHYS"), 1)
	assert_eq(log_with_blocks.count("BLOCK_PHYS"), 1)

	# Remove all visual lifecycle events -> block hooks disappear and user methods still execute once
	assert_true(Applier.commit_editor(
		block_code, block_script, ASTList.new(), SCENE_PATH, false, TEST_ROOT, gen_path
	)["ok"])
	assert_true(Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)["ok"])
	assert_false(player.has_method("_ready_blocks"))
	assert_false(player.has_method("_process_blocks"))
	assert_false(player.has_method("_physics_process_blocks"))
	player.set("log", [] as Array[String])
	player.call("_ready")
	player.call("_process", 0.016)
	player.call("_physics_process", 0.016)
	assert_eq(player.get("log"), ["USER_READY", "USER_PROC", "USER_PHYS"])
	player.free()


# =============================================================================
# PART 3: Root node transform preservation
# =============================================================================


func test_flowblocks_never_modifies_target_transform() -> void:
	var user_path := TEST_ROOT + "p3_transform_player.gd"
	var setup := _make_player_with_script(
		user_path,
		"extends CharacterBody2D\n@export var speed: int = 100\n"
	)
	var player: CharacterBody2D = setup[0]
	var block_code: BlockCode = setup[1]
	var block_script: BlockScriptSerialization = setup[2]
	var expected_pos := Vector2(123.5, -45.25)
	var expected_rot := 0.75
	var expected_scale := Vector2(1.5, 2.0)
	player.position = expected_pos
	player.rotation = expected_rot
	player.scale = expected_scale
	var expected_transform := player.transform

	var gen_path := _gen_path("p3_transform")
	assert_true(Applier.commit_editor(
		block_code, block_script, ASTList.new(), SCENE_PATH, false, TEST_ROOT, gen_path
	)["ok"])
	assert_eq(player.transform, expected_transform)

	assert_true(Applier.apply_runtime(block_code, SCENE_PATH, TEST_ROOT)["ok"])
	assert_eq(player.transform, expected_transform)

	var panel = MainPanelScript.new()
	var ur := FakeEditorUndoRedo.new()
	panel.call("_delete_block_code_with_undo", block_code, ur)
	assert_eq(player.transform, expected_transform)
	assert_eq(str(player.get_script().resource_path), user_path)

	ur.undo()
	assert_eq(player.transform, expected_transform)
	assert_eq(str(player.get_script().resource_path), gen_path)

	ur.redo()
	assert_eq(player.transform, expected_transform)
	assert_eq(str(player.get_script().resource_path), user_path)

	panel.free()
	player.free()
