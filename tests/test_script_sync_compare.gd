extends GutTest

const BlockScriptSerialization = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const ScriptSyncChangeDetector = preload("res://addons/block_code/script_sync/script_sync_change_detector.gd")
const ScriptSyncCompare = preload("res://addons/block_code/script_sync/script_sync_compare.gd")
const ScriptGenerationContext = preload("res://addons/block_code/code_generation/script_generation_context.gd")
const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const Types = preload("res://addons/block_code/types/types.gd")
const PreservedCodeRegion = preload("res://addons/block_code/script_sync/preserved_code_region.gd")
const VariableDefinition = preload("res://addons/block_code/code_generation/variable_definition.gd")


func _function_source(function_name: String, statements: Array) -> String:
	var lines := ["func %s() -> void:" % function_name]
	for statement in statements:
		lines.append("\t" + str(statement))
	return "\n".join(lines)


func _script_source(functions: Array) -> String:
	return "\n\n".join(functions)


func _make_block_script_with_baselines(
	source: String,
	managed_function_names: Array = [],
	managed_hook_names: Array = [],
) -> BlockScriptSerialization:
	var block_script := BlockScriptSerialization.new()
	block_script.generated_script = source
	block_script.managed_function_baselines = ScriptSyncChangeDetector.extract_baselines(
		source,
		managed_function_names,
		managed_hook_names,
	)
	return block_script


func _diagnostic_codes(entry: Dictionary) -> Array:
	var codes: Array = []
	for diagnostic in entry.get("diagnostics", []):
		codes.append(str(diagnostic.get("code", "")))
	return codes


func _single_function_compare(
	baseline_body: Array,
	script_body: Array,
	visual_body: Array,
) -> Dictionary:
	var baseline_source := _function_source("_ready_blocks", baseline_body)
	var script_source := _function_source("_ready_blocks", script_body)
	var visual_source := _function_source("_ready_blocks", visual_body)
	var block_script := _make_block_script_with_baselines(baseline_source, [], ["_ready_blocks"])
	return ScriptSyncCompare.compare(
		script_source,
		visual_source,
		block_script,
		[],
		["_ready_blocks"],
	)


func test_all_five_basic_classifications() -> void:
	var cases := [
		{
			"name": "unchanged",
			"baseline": ["print('base')"],
			"script": ["print('base')"],
			"visual": ["print('base')"],
			"expected": ScriptSyncCompare.CLASS_UNCHANGED,
		},
		{
			"name": "script only changed",
			"baseline": ["print('base')"],
			"script": ["print('script')"],
			"visual": ["print('base')"],
			"expected": ScriptSyncCompare.CLASS_SCRIPT_ONLY_CHANGED,
		},
		{
			"name": "visual only changed",
			"baseline": ["print('base')"],
			"script": ["print('base')"],
			"visual": ["print('visual')"],
			"expected": ScriptSyncCompare.CLASS_VISUAL_ONLY_CHANGED,
		},
		{
			"name": "converged",
			"baseline": ["print('base')"],
			"script": ["print('same')"],
			"visual": ["print('same')"],
			"expected": ScriptSyncCompare.CLASS_CONVERGED,
		},
		{
			"name": "conflict",
			"baseline": ["print('base')"],
			"script": ["print('script')"],
			"visual": ["print('visual')"],
			"expected": ScriptSyncCompare.CLASS_CONFLICT,
		},
	]

	for test_case in cases:
		var result := _single_function_compare(
			test_case["baseline"],
			test_case["script"],
			test_case["visual"],
		)
		assert_true(result["ok"], str(test_case["name"]))
		var entry: Dictionary = result["functions"]["_ready_blocks"]
		assert_eq(entry["classification"], test_case["expected"], str(test_case["name"]))
		assert_eq(entry["function_name"], "_ready_blocks")
		assert_eq(entry["section_id"], "hook:_ready_blocks")
		assert_true(entry["present_in_baseline"])
		assert_true(entry["present_in_script"])
		assert_true(entry["present_in_visual"])
		assert_false(str(entry["baseline_hash"]).is_empty())
		assert_false(str(entry["script_hash"]).is_empty())
		assert_false(str(entry["visual_hash"]).is_empty())
		assert_eq(result["summary"]["total_functions"], 1)
		assert_eq(result["summary"]["has_conflicts"], test_case["expected"] == ScriptSyncCompare.CLASS_CONFLICT)


func test_multiple_functions_with_mixed_classifications() -> void:
	var baseline_source := _script_source([
		_function_source("_ready_blocks", ["print('ready')"]),
		_function_source("keep_me", ["print('base')"]),
		_function_source("script_change", ["print('base')"]),
		_function_source("visual_change", ["print('base')"]),
		_function_source("both_same", ["print('base')"]),
		_function_source("clash", ["print('base')"]),
	])
	var script_source := _script_source([
		_function_source("_ready_blocks", ["print('ready')"]),
		_function_source("keep_me", ["print('base')"]),
		_function_source("script_change", ["print('script')"]),
		_function_source("visual_change", ["print('base')"]),
		_function_source("both_same", ["print('same')"]),
		_function_source("clash", ["print('script')"]),
	])
	var visual_source := _script_source([
		_function_source("_ready_blocks", ["print('ready')"]),
		_function_source("keep_me", ["print('base')"]),
		_function_source("script_change", ["print('base')"]),
		_function_source("visual_change", ["print('visual')"]),
		_function_source("both_same", ["print('same')"]),
		_function_source("clash", ["print('visual')"]),
	])
	var method_names := ["keep_me", "script_change", "visual_change", "both_same", "clash"]
	var block_script := _make_block_script_with_baselines(
		baseline_source, method_names, ["_ready_blocks"]
	)
	var result := ScriptSyncCompare.compare(
		script_source, visual_source, block_script, method_names, ["_ready_blocks"]
	)
	assert_true(result["ok"])
	var functions: Dictionary = result["functions"]
	assert_eq(functions.size(), 6)
	assert_eq(functions["_ready_blocks"]["classification"], ScriptSyncCompare.CLASS_UNCHANGED)
	assert_eq(functions["keep_me"]["classification"], ScriptSyncCompare.CLASS_UNCHANGED)
	assert_eq(functions["script_change"]["classification"], ScriptSyncCompare.CLASS_SCRIPT_ONLY_CHANGED)
	assert_eq(functions["visual_change"]["classification"], ScriptSyncCompare.CLASS_VISUAL_ONLY_CHANGED)
	assert_eq(functions["both_same"]["classification"], ScriptSyncCompare.CLASS_CONVERGED)
	assert_eq(functions["clash"]["classification"], ScriptSyncCompare.CLASS_CONFLICT)
	assert_eq(result["summary"]["unchanged_count"], 2)
	assert_eq(result["summary"]["script_only_changed_count"], 1)
	assert_eq(result["summary"]["visual_only_changed_count"], 1)
	assert_eq(result["summary"]["converged_count"], 1)
	assert_eq(result["summary"]["conflict_count"], 1)
	assert_true(result["summary"]["has_conflicts"])


func test_new_functions_and_unmanaged_functions_are_classified_safely() -> void:
	var baseline_source := _script_source([
		_function_source("_ready_blocks", ["print('ready')"]),
	])
	var script_source := _script_source([
		_function_source("_ready_blocks", ["print('ready')"]),
		_function_source("new_script", ["print('script')"]),
		_function_source("new_same", ["print('same')"]),
		_function_source("new_clash", ["print('script')"]),
		_function_source("unmanaged_helper", ["print('script helper')"]),
	])
	var visual_source := _script_source([
		_function_source("_ready_blocks", ["print('ready')"]),
		_function_source("new_visual", ["print('visual')"]),
		_function_source("new_same", ["print('same')"]),
		_function_source("new_clash", ["print('visual')"]),
		_function_source("unmanaged_helper", ["print('visual helper')"]),
	])
	var method_names := ["new_script", "new_visual", "new_same", "new_clash"]
	var block_script := _make_block_script_with_baselines(
		baseline_source, method_names, ["_ready_blocks"]
	)
	var result := ScriptSyncCompare.compare(
		script_source, visual_source, block_script, method_names, ["_ready_blocks"]
	)
	assert_true(result["ok"])
	var functions: Dictionary = result["functions"]
	assert_false(functions.has("unmanaged_helper"), "Unmanaged functions must be excluded.")
	assert_eq(functions.size(), 5)
	assert_eq(functions["new_script"]["classification"], ScriptSyncCompare.CLASS_SCRIPT_ONLY_ADDED)
	assert_eq(functions["new_visual"]["classification"], ScriptSyncCompare.CLASS_VISUAL_ONLY_ADDED)
	assert_eq(functions["new_same"]["classification"], ScriptSyncCompare.CLASS_CONVERGED)
	assert_eq(functions["new_clash"]["classification"], ScriptSyncCompare.CLASS_CONFLICT)
	assert_eq(_diagnostic_codes(functions["new_script"]), ["baseline_missing", "new_on_script_side"])
	assert_eq(_diagnostic_codes(functions["new_visual"]), ["baseline_missing", "new_on_visual_side"])
	assert_true(_diagnostic_codes(functions["new_same"]).has("new_on_both_sides"))
	assert_true(_diagnostic_codes(functions["new_clash"]).has("new_on_both_sides_different"))
	assert_eq(result["summary"]["script_only_added_count"], 1)
	assert_eq(result["summary"]["visual_only_added_count"], 1)
	assert_eq(result["summary"]["converged_count"], 1)
	assert_eq(result["summary"]["conflict_count"], 1)


func test_removed_functions_and_remove_modify_collisions() -> void:
	var baseline_source := _script_source([
		_function_source("_ready_blocks", ["print('ready')"]),
		_function_source("gone_both", ["print('base')"]),
		_function_source("gone_script", ["print('base')"]),
		_function_source("gone_visual", ["print('base')"]),
		_function_source("gone_script_visual_edited", ["print('base')"]),
		_function_source("gone_visual_script_edited", ["print('base')"]),
	])
	var script_source := _script_source([
		_function_source("_ready_blocks", ["print('ready')"]),
		_function_source("gone_visual", ["print('base')"]),
		_function_source("gone_visual_script_edited", ["print('script edited')"]),
	])
	var visual_source := _script_source([
		_function_source("_ready_blocks", ["print('ready')"]),
		_function_source("gone_script", ["print('base')"]),
		_function_source("gone_script_visual_edited", ["print('visual edited')"]),
	])
	var method_names := [
		"gone_both",
		"gone_script",
		"gone_visual",
		"gone_script_visual_edited",
		"gone_visual_script_edited",
	]
	var block_script := _make_block_script_with_baselines(
		baseline_source, method_names, ["_ready_blocks"]
	)
	var result := ScriptSyncCompare.compare(
		script_source, visual_source, block_script, method_names, ["_ready_blocks"]
	)
	assert_true(result["ok"])
	var functions: Dictionary = result["functions"]
	assert_eq(functions["gone_both"]["classification"], ScriptSyncCompare.CLASS_REMOVED_BOTH)
	assert_eq(functions["gone_script"]["classification"], ScriptSyncCompare.CLASS_SCRIPT_ONLY_REMOVED)
	assert_eq(functions["gone_visual"]["classification"], ScriptSyncCompare.CLASS_VISUAL_ONLY_REMOVED)
	assert_eq(
		functions["gone_script_visual_edited"]["classification"],
		ScriptSyncCompare.CLASS_CONFLICT
	)
	assert_eq(
		functions["gone_visual_script_edited"]["classification"],
		ScriptSyncCompare.CLASS_CONFLICT
	)
	assert_false(functions["gone_both"]["present_in_script"])
	assert_false(functions["gone_both"]["present_in_visual"])
	assert_false(functions["gone_script_visual_edited"]["present_in_script"])
	assert_true(functions["gone_script_visual_edited"]["present_in_visual"])
	assert_true(
		_diagnostic_codes(functions["gone_script_visual_edited"]).has(
			"removed_on_script_modified_on_visual"
		)
	)
	assert_true(
		_diagnostic_codes(functions["gone_visual_script_edited"]).has(
			"modified_on_script_removed_on_visual"
		)
	)
	assert_eq(functions["gone_script"]["section_id"], "method:gone_script")
	assert_eq(result["summary"]["removed_both_count"], 1)
	assert_eq(result["summary"]["script_only_removed_count"], 1)
	assert_eq(result["summary"]["visual_only_removed_count"], 1)
	assert_eq(result["summary"]["conflict_count"], 2)
	assert_true(result["summary"]["has_conflicts"])


func test_missing_and_stale_baselines_are_reported() -> void:
	var baseline_source := _function_source("_ready_blocks", ["print('base')"])
	var block_script := _make_block_script_with_baselines(
		baseline_source, [], ["_ready_blocks"]
	)
	var stale_detected := false
	for baseline in block_script.managed_function_baselines:
		if str(baseline.function_name) == "_ready_blocks":
			baseline.body_hash = "stale-hash"
			stale_detected = true
	assert_true(stale_detected)

	var same_source := _function_source("_ready_blocks", ["print('base')"])
	var stale_result := ScriptSyncCompare.compare(
		same_source, same_source, block_script, [], ["_ready_blocks"]
	)
	var stale_entry: Dictionary = stale_result["functions"]["_ready_blocks"]
	assert_eq(stale_entry["classification"], ScriptSyncCompare.CLASS_UNCHANGED)
	assert_true(_diagnostic_codes(stale_entry).has("baseline_stale"))

	# A stale baseline must not hide a real conflict.
	var script_source := _function_source("_ready_blocks", ["print('script')"])
	var visual_source := _function_source("_ready_blocks", ["print('visual')"])
	var conflict_result := ScriptSyncCompare.compare(
		script_source, visual_source, block_script, [], ["_ready_blocks"]
	)
	var conflict_entry: Dictionary = conflict_result["functions"]["_ready_blocks"]
	assert_eq(conflict_entry["classification"], ScriptSyncCompare.CLASS_CONFLICT)
	assert_true(_diagnostic_codes(conflict_entry).has("baseline_stale"))

	# No baseline: compare the two sides directly and report the missing baseline.
	var empty_block_script := BlockScriptSerialization.new()
	var missing_result := ScriptSyncCompare.compare(
		same_source, same_source, empty_block_script, [], ["_ready_blocks"]
	)
	var missing_entry: Dictionary = missing_result["functions"]["_ready_blocks"]
	assert_eq(missing_entry["classification"], ScriptSyncCompare.CLASS_CONVERGED)
	assert_true(_diagnostic_codes(missing_entry).has("baseline_missing"))


func test_canonicalization_ignores_trailing_newlines_but_detects_real_changes() -> void:
	var baseline_source := _function_source("_ready_blocks", ["print('base')"])
	var block_script := _make_block_script_with_baselines(
		baseline_source, [], ["_ready_blocks"]
	)
	var crlf_script := (
		"func _ready_blocks() -> void:\r\n"
		+ "\tprint('base')\r\n\r\n\r\n"
	)
	var extra_newline_visual := "func _ready_blocks() -> void:\n\tprint('base')\n\n"
	var result := ScriptSyncCompare.compare(
		crlf_script, extra_newline_visual, block_script, [], ["_ready_blocks"]
	)
	var entry: Dictionary = result["functions"]["_ready_blocks"]
	assert_eq(entry["classification"], ScriptSyncCompare.CLASS_UNCHANGED)
	assert_eq(entry["baseline_hash"], entry["script_hash"])
	assert_eq(entry["baseline_hash"], entry["visual_hash"])

	# A meaningful interior change is still a change.
	var changed_script := "func _ready_blocks() -> void:\n\tprint('base')\n\tprint('extra')\n"
	var changed_result := ScriptSyncCompare.compare(
		changed_script, baseline_source, block_script, [], ["_ready_blocks"]
	)
	assert_eq(
		changed_result["functions"]["_ready_blocks"]["classification"],
		ScriptSyncCompare.CLASS_SCRIPT_ONLY_CHANGED
	)

	# The same change on both sides converges even with different line endings.
	var converged_script := "func _ready_blocks() -> void:\n\tprint('same')\n"
	var converged_visual := "func _ready_blocks() -> void:\r\n\tprint('same')\r\n\r\n"
	var converged_result := ScriptSyncCompare.compare(
		converged_script, converged_visual, block_script, [], ["_ready_blocks"]
	)
	assert_eq(
		converged_result["functions"]["_ready_blocks"]["classification"],
		ScriptSyncCompare.CLASS_CONVERGED
	)


func test_empty_managed_function_bodies() -> void:
	var baseline_source := "func empty_method() -> void:\n\tpass"
	var script_source := "func empty_method() -> void:\n\tpass\n\n"
	var visual_source := "func empty_method() -> void:\n\tpass"
	var block_script := _make_block_script_with_baselines(baseline_source, ["empty_method"])
	var result := ScriptSyncCompare.compare(script_source, visual_source, block_script, ["empty_method"])
	var entry: Dictionary = result["functions"]["empty_method"]
	assert_eq(entry["classification"], ScriptSyncCompare.CLASS_UNCHANGED)
	assert_eq(entry["section_id"], "method:empty_method")

	var changed_visual := "func empty_method() -> void:\n\tpass\n\tprint('added')\n"
	var changed_result := ScriptSyncCompare.compare(
		script_source, changed_visual, block_script, ["empty_method"]
	)
	assert_eq(
		changed_result["functions"]["empty_method"]["classification"],
		ScriptSyncCompare.CLASS_VISUAL_ONLY_CHANGED
	)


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


func _visual_ast_list(text: String) -> ASTList:
	var entry := _entry_definition(&"ready", "func _ready():")
	var print_def := _statement_definition(&"print", "print({text})")
	var ast := BlockAST.new()
	ast.root = BlockAST.ASTNode.new()
	ast.root.data = entry
	var print_node := BlockAST.ASTNode.new()
	print_node.data = print_def
	print_node.arguments = {"text": text}
	ast.root.children.append(print_node)
	var ast_list := ASTList.new()
	ast_list.append(ast, Vector2.ZERO)
	return ast_list


func test_comparison_with_workspace_is_read_only() -> void:
	var source_id := "res://tests/phase4e3_scene.tscn::Player"
	var context := ScriptGenerationContext.new("Node2D", false, [], {}, source_id)
	var block_script := BlockScriptSerialization.new("Node2D", [], [], "", 1)
	block_script.update_from_ast_list(_visual_ast_list("Visual"))

	var generated_visual := ScriptSyncCompare.generate_visual_source(block_script, context)
	assert_true(generated_visual["ok"], str(generated_visual.get("errors", [])))
	var baseline_source := str(generated_visual["source"])
	assert_true(baseline_source.contains("print('Visual')"))
	block_script.generated_script = baseline_source
	block_script.generated_script_path = "user://phase4e3_must_not_be_written.gd"
	block_script.generated_script_body_hash = "stored-hash"
	block_script.generated_base_script_path = "res://base.gd"
	block_script.version = 1
	block_script.managed_function_baselines = ScriptSyncChangeDetector.extract_baselines(
		baseline_source, [], ["_ready_blocks"]
	)
	block_script.preserved_regions = [
		PreservedCodeRegion.new("# kept comment\n", "extends", "", 0),
	]
	block_script.variables = [VariableDefinition.new("score", TYPE_INT)]

	# Keep a target with no script; comparison must not attach one.
	var target := Node2D.new()
	var target_script_before = target.get_script()
	var generated_path := block_script.generated_script_path
	var generated_sentinel := "# existing generated file must stay byte identical\n"
	assert_eq(FileAccess.file_exists(generated_path), false)
	var sentinel_file := FileAccess.open(generated_path, FileAccess.WRITE)
	assert_not_null(sentinel_file)
	sentinel_file.store_string(generated_sentinel)
	sentinel_file.close()
	var generated_path_existed_before := FileAccess.file_exists(generated_path)
	var saved_generated_script := block_script.generated_script
	var saved_generated_script_body_hash := block_script.generated_script_body_hash
	var saved_generated_base_script_path := block_script.generated_base_script_path
	var saved_version := block_script.version
	var saved_preserved_region := block_script.preserved_regions[0]
	var saved_preserved_region_id := saved_preserved_region.get_instance_id()
	var saved_variable := block_script.variables[0]
	var saved_variable_id := saved_variable.get_instance_id()
	var saved_trees := block_script.block_serialization_trees
	var saved_tree_id := saved_trees[0].get_instance_id()
	var saved_tree_root := saved_trees[0].root
	var saved_tree_root_name := str(saved_tree_root.name)
	var saved_tree_root_arguments: Dictionary = saved_tree_root.arguments.duplicate(true)
	var saved_trees_size := saved_trees.size()
	var baseline_snapshot: Array = []
	for baseline in block_script.managed_function_baselines:
		baseline_snapshot.append({
			"instance_id": baseline.get_instance_id(),
			"function_name": baseline.function_name,
			"section_id": baseline.section_id,
			"source": baseline.source,
			"body_hash": baseline.body_hash,
			"order": baseline.order,
		})

	var script_source := (
		"extends Node2D\n\n"
		+ "func _ready_blocks() -> void:\n"
		+ "\tprint('Script')\n"
	)
	var result := ScriptSyncCompare.compare_with_workspace(
		script_source, block_script, context, [], ["_ready_blocks"]
	)
	assert_true(result["ok"], str(result.get("errors", [])))
	assert_eq(
		result["functions"]["_ready_blocks"]["classification"],
		ScriptSyncCompare.CLASS_SCRIPT_ONLY_CHANGED
	)

	# Saved script, baseline, workspace trees, target, and files stay untouched.
	assert_eq(block_script.generated_script, saved_generated_script)
	assert_eq(block_script.generated_script_body_hash, saved_generated_script_body_hash)
	assert_eq(block_script.generated_base_script_path, saved_generated_base_script_path)
	assert_eq(block_script.version, saved_version)
	assert_eq(block_script.generated_script_path, generated_path)
	assert_eq(block_script.preserved_regions.size(), 1)
	assert_eq(block_script.preserved_regions[0].get_instance_id(), saved_preserved_region_id)
	assert_eq(block_script.preserved_regions[0].source, "# kept comment\n")
	assert_eq(block_script.variables.size(), 1)
	assert_eq(block_script.variables[0].get_instance_id(), saved_variable_id)
	assert_eq(block_script.variables[0].var_name, "score")
	assert_eq(block_script.variables[0].var_type, TYPE_INT)
	assert_eq(block_script.block_serialization_trees.size(), saved_trees_size)
	assert_eq(
		block_script.block_serialization_trees[0].get_instance_id(),
		saved_tree_id
	)
	assert_eq(str(block_script.block_serialization_trees[0].root.name), saved_tree_root_name)
	assert_eq(
		block_script.block_serialization_trees[0].root.arguments.get("text"),
		saved_tree_root_arguments.get("text")
	)
	assert_eq(block_script.managed_function_baselines.size(), baseline_snapshot.size())
	for index in range(baseline_snapshot.size()):
		var baseline = block_script.managed_function_baselines[index]
		var snapshot: Dictionary = baseline_snapshot[index]
		assert_eq(baseline.get_instance_id(), snapshot["instance_id"])
		assert_eq(baseline.function_name, snapshot["function_name"])
		assert_eq(baseline.section_id, snapshot["section_id"])
		assert_eq(baseline.source, snapshot["source"])
		assert_eq(baseline.body_hash, snapshot["body_hash"])
		assert_eq(baseline.order, snapshot["order"])
	assert_eq(target.get_script(), target_script_before)
	assert_eq(FileAccess.file_exists(generated_path), generated_path_existed_before)
	assert_true(FileAccess.file_exists(generated_path), "The existing script file must remain.")
	assert_eq(FileAccess.get_file_as_string(generated_path), generated_sentinel, "Comparison must not change the script file.")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(generated_path))
	target.free()


func test_repeated_comparison_is_deterministic() -> void:
	var baseline_source := _script_source([
		_function_source("_ready_blocks", ["print('ready')"]),
		_function_source("keep_me", ["print('base')"]),
		_function_source("script_change", ["print('base')"]),
		_function_source("both_same", ["print('base')"]),
		_function_source("clash", ["print('base')"]),
		_function_source("gone_both", ["print('base')"]),
		_function_source("gone_script", ["print('base')"]),
	])
	var script_source := _script_source([
		_function_source("_ready_blocks", ["print('ready')"]),
		_function_source("keep_me", ["print('base')"]),
		_function_source("script_change", ["print('script')"]),
		_function_source("both_same", ["print('same')"]),
		_function_source("clash", ["print('script')"]),
		_function_source("gone_script", ["print('base')"]),
		_function_source("new_script", ["print('new')"]),
	])
	var visual_source := _script_source([
		_function_source("_ready_blocks", ["print('ready')"]),
		_function_source("keep_me", ["print('base')"]),
		_function_source("script_change", ["print('base')"]),
		_function_source("both_same", ["print('same')"]),
		_function_source("clash", ["print('visual')"]),
		_function_source("gone_script", ["print('base')"]),
		_function_source("new_visual", ["print('new')"]),
	])
	var method_names := [
		"keep_me",
		"script_change",
		"both_same",
		"clash",
		"gone_both",
		"gone_script",
		"new_script",
		"new_visual",
	]
	var block_script := _make_block_script_with_baselines(
		baseline_source, method_names, ["_ready_blocks"]
	)
	var first := ScriptSyncCompare.compare(
		script_source, visual_source, block_script, method_names, ["_ready_blocks"]
	)
	var second := ScriptSyncCompare.compare(
		script_source, visual_source, block_script, method_names, ["_ready_blocks"]
	)
	assert_true(first["ok"])
	assert_eq(first["function_order"], second["function_order"])
	assert_eq(first["summary"], second["summary"])
	assert_eq(first["diagnostics"], second["diagnostics"])
	assert_eq(var_to_str(first["functions"]), var_to_str(second["functions"]))
	assert_eq(var_to_str(first), var_to_str(second))
	assert_true(first["function_order"].size() == 9)


func test_visual_source_generation_error_returns_error_without_comparison() -> void:
	var source_id := "res://tests/phase4e3_scene.tscn::Missing"
	var block_script := BlockScriptSerialization.new("Node2D", [], [], "", 1)
	block_script.update_from_ast_list(_visual_ast_list("Visual"))
	# Missing extends target makes coexistence generation fail.
	var bad_context := ScriptGenerationContext.new("", false, [], {}, source_id)
	var result := ScriptSyncCompare.compare_with_workspace(
		"func _ready_blocks() -> void:\n\tpass\n",
		block_script,
		bad_context,
		[],
		["_ready_blocks"],
	)
	assert_false(result["ok"])
	assert_true(result["functions"].is_empty())
	assert_false(result["errors"].is_empty())
	assert_eq(block_script.generated_script, "")
	assert_eq(block_script.managed_function_baselines.size(), 0)


func _move_function_source(with_legacy_blank: bool) -> String:
	var lines := [
		"func _physics_process_blocks(delta) -> void:",
		"\tvar dir = Vector2()",
		"\tdir.x += float(Input.is_key_pressed(OS.find_keycode_from_string(str('D'))))",
		"\tdir.x -= float(Input.is_key_pressed(OS.find_keycode_from_string(str('A'))))",
		"\tdir.y += float(Input.is_key_pressed(OS.find_keycode_from_string(str('S'))))",
		"\tdir.y -= float(Input.is_key_pressed(OS.find_keycode_from_string(str('W'))))",
		"\tdir = dir.normalized()",
		"\tvelocity = dir*(Vector2(100.0, 100.0))",
		"\tmove_and_slide()",
	]
	if with_legacy_blank:
		lines.append("")
	lines.append("\tprint('manual-save-test')")
	return "\n".join(lines) + "\n"


func test_legacy_blank_line_after_newline_template_is_unchanged() -> void:
	var legacy_source := _move_function_source(true)
	var visual_source := _move_function_source(false)
	var block_script := _make_block_script_with_baselines(
		legacy_source, [], ["_physics_process_blocks"]
	)
	var result := ScriptSyncCompare.compare(
		legacy_source,
		visual_source,
		block_script,
		[],
		["_physics_process_blocks"],
	)
	assert_true(result["ok"])
	var entry: Dictionary = result["functions"]["_physics_process_blocks"]
	assert_eq(entry["classification"], ScriptSyncCompare.CLASS_UNCHANGED)
	assert_eq(entry["baseline_hash"], entry["script_hash"])
	assert_eq(entry["baseline_hash"], entry["visual_hash"])
	assert_false(_diagnostic_codes(entry).has("baseline_stale"), str(_diagnostic_codes(entry)))


func test_legacy_blank_line_compat_still_detects_real_edits() -> void:
	var legacy_source := _move_function_source(true)
	var visual_source := _move_function_source(false)
	var block_script := _make_block_script_with_baselines(
		legacy_source, [], ["_physics_process_blocks"]
	)

	# A real code edit is still detected.
	var edited_source := legacy_source.replace("manual-save-test", "hand-edit")
	var edited_result := ScriptSyncCompare.compare(
		edited_source,
		visual_source,
		block_script,
		[],
		["_physics_process_blocks"],
	)
	assert_eq(
		edited_result["functions"]["_physics_process_blocks"]["classification"],
		ScriptSyncCompare.CLASS_SCRIPT_ONLY_CHANGED
	)

	# A blank line that does not come from a legacy newline template stays significant.
	var baseline := _function_source("_ready_blocks", ["print('a')", "print('b')"])
	var script_with_blank := _function_source("_ready_blocks", ["print('a')", "", "print('b')"])
	var plain_block_script := _make_block_script_with_baselines(baseline, [], ["_ready_blocks"])
	var blank_result := ScriptSyncCompare.compare(
		script_with_blank,
		baseline,
		plain_block_script,
		[],
		["_ready_blocks"],
	)
	assert_eq(
		blank_result["functions"]["_ready_blocks"]["classification"],
		ScriptSyncCompare.CLASS_SCRIPT_ONLY_CHANGED
	)


func test_current_generated_script_added_blank_line_is_hand_edit() -> void:
	var current_source := _move_function_source(false)
	var script_with_blank := _move_function_source(true)
	var block_script := _make_block_script_with_baselines(
		current_source, [], ["_physics_process_blocks"]
	)
	var result := ScriptSyncCompare.compare(
		script_with_blank,
		current_source,
		block_script,
		[],
		["_physics_process_blocks"],
	)
	var entry: Dictionary = result["functions"]["_physics_process_blocks"]
	assert_eq(entry["classification"], ScriptSyncCompare.CLASS_SCRIPT_ONLY_CHANGED)


func test_legacy_baseline_only_allows_existing_legacy_artifact() -> void:
	var lines := [
		"func _ready_blocks() -> void:",
		"\tget_tree().change_scene_to_file('res://baseline.tscn')",
		"",
		"\tget_tree().change_scene_to_file('res://other.tscn')",
		"\tprint('manual-save-test')",
	]
	var legacy_source := "\n".join(lines) + "\n"
	var script_with_new_blank := legacy_source.replace(
		"\tget_tree().change_scene_to_file('res://other.tscn')\n",
		"\tget_tree().change_scene_to_file('res://other.tscn')\n\n"
	)
	var visual_source := legacy_source.replace(
		"\tget_tree().change_scene_to_file('res://baseline.tscn')\n\n",
		"\tget_tree().change_scene_to_file('res://baseline.tscn')\n"
	)
	assert_ne(script_with_new_blank, visual_source)
	var block_script := _make_block_script_with_baselines(
		legacy_source, [], ["_ready_blocks"]
	)
	var result := ScriptSyncCompare.compare(
		script_with_new_blank,
		visual_source,
		block_script,
		[],
		["_ready_blocks"],
	)
	assert_eq(
		result["functions"]["_ready_blocks"]["classification"],
		ScriptSyncCompare.CLASS_SCRIPT_ONLY_CHANGED
	)


func test_legacy_compat_preserves_raw_code_blank_lines() -> void:
	var lines := [
		"func _ready_blocks() -> void:",
		"\tvar raw_value = 1",
		"",
		"\tget_tree().change_scene_to_file('res://next.tscn')",
		"",
		"\tprint(raw_value)",
	]
	var legacy_source := "\n".join(lines) + "\n"
	var script_without_raw_blank := legacy_source.replace(
		"\tvar raw_value = 1\n\n",
		"\tvar raw_value = 1\n"
	)
	var visual_source := legacy_source.replace(
		"\tget_tree().change_scene_to_file('res://next.tscn')\n\n",
		"\tget_tree().change_scene_to_file('res://next.tscn')\n"
	)
	assert_ne(script_without_raw_blank, visual_source)
	var block_script := _make_block_script_with_baselines(
		legacy_source, [], ["_ready_blocks"]
	)
	var result := ScriptSyncCompare.compare(
		script_without_raw_blank,
		visual_source,
		block_script,
		[],
		["_ready_blocks"],
	)
	assert_eq(
		result["functions"]["_ready_blocks"]["classification"],
		ScriptSyncCompare.CLASS_SCRIPT_ONLY_CHANGED
	)
